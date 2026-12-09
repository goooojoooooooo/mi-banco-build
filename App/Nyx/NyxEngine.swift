import Foundation
import Observation
import SwiftUI
import MiBancoCore

extension Notification.Name {
    /// El motor de Nyx terminó una pasada y dejó decisiones (p. ej. un `.banner` para enseñar dentro de la app).
    static let nyxDidDecide = Notification.Name("com.mibanco.nyxDidDecide")
}

/// Momento de iOS en el que se despierta el motor de Nyx.
enum NyxMomentInput: Sendable {
    case notice(movementID: UUID, instantInsightIDs: [String] = [])
    case background
    case open(appActive: Bool)
}

/// Estado observable en primer plano de la memoria de Nyx (contador del punto, lista «Lo que he visto» y últimos avisos).
@MainActor @Observable
final class NyxState {
    static let shared = NyxState()
    /// Ronda 1 (segunda retomada): toques del botón de Nyx de la franja (`NyxDock`); `RootView` abre la hoja.
    var dockTapCount = 0
    /// Ronda 2 (I-1): ya acabó el arranque y el fundido del bloqueo. Lo escribe la carcasa (`AppShellView`) y solo lo leen
    /// la franja del botón y el aviso pendiente: nunca pasa por `RootView` (su `==` no lo compara a propósito).
    var shellSettled = false

    private(set) var memory: NyxMemory = NyxMemory()
    var newCount: Int { memory.newCount }
    var entries: [NyxEntry] { memory.entries }
    /// Ronda 1 (I-4): el aviso dentro de la app que decidió el motor y aún no se ha enseñado, con cuándo se decidió.
    /// Solo vive `bannerFreshness` segundos: si la interfaz no puede enseñarlo antes (otra hoja abierta...), se olvida y
    /// en la memoria se queda como «Solo lo apunté». Nunca sale horas después al desbloquear.
    private(set) var pendingBanner: (decision: NyxDecision, decidedAt: Date)?
    static let bannerFreshness: TimeInterval = 20
    /// Ronda 1 (I-2): la app está en primer plano, activa y sin el bloqueo (lo mantiene `RootView`). El motor decide con
    /// esto si lo que llega es un aviso dentro de la app o un aviso del sistema.
    var appOpenAndUnlocked = false
    /// Ronda 1 (m-6): sube al olvidar la memoria; una pasada del motor empezada antes no vuelve a publicar la vieja.
    private(set) var memoryEpoch = 0
    /// Ronda 1 (m-2): el último número de cosas nuevas que ya latió en el botón (nunca se repite el latido).
    var lastPulsedCount = 0
    var guideStepVisibleCount = 0

    #if DEBUG
    private(set) var runs = 0
    private(set) var lastPostedNotification = "-"
    private(set) var lastDeliveries: [String] = []

    var probeSummary: String {
        let situations = memory.entries.map(\.observation.situation.rawValue).joined(separator: ",")
        let deliveries = lastDeliveries.isEmpty
            ? memory.entries.map(\.delivery.rawValue).joined(separator: ",")
            : lastDeliveries.joined(separator: ",")
        return [
            "corridas=\(runs)",
            "nuevas=\(memory.newCount)",
            "total=\(memory.entries.count)",
            "interrupciones=\(memory.interruptions.count)",
            "situaciones=\(situations.isEmpty ? "-" : situations)",
            "entregas=\(deliveries.isEmpty ? "-" : deliveries)",
            "aviso=\(lastPostedNotification)",
            "guardadas=\(memory.entries.isEmpty ? "-" : memory.entries.map(\.delivery.rawValue).joined(separator: ","))",
        ].joined(separator: ";")
    }
    #endif

    private init() {}

    func apply(memory: NyxMemory, decisions: [NyxDecision], posted: [NyxPostedAlert], epoch: Int) {
        guard epoch == memoryEpoch else { return }
        self.memory = memory
        if let banner = decisions.first(where: { $0.delivery == .banner }) {
            self.pendingBanner = (banner, Date())
        }
        #if DEBUG
        runs += 1
        if !decisions.isEmpty {
            lastDeliveries = decisions.map(\.delivery.rawValue)
        }
        if let first = posted.first {
            let combined = "\(first.title) · \(first.body)"
                .replacingOccurrences(of: ";", with: ",")
            lastPostedNotification = combined
        }
        #endif
    }

    func updateMemory(_ memory: NyxMemory) {
        self.memory = memory
    }

    /// El aviso pendiente si aún está fresco; se consume (o se tira si ya no lo está).
    func consumeBannerDecision(now: Date = Date()) -> NyxDecision? {
        guard let pending = pendingBanner else { return nil }
        pendingBanner = nil
        guard now.timeIntervalSince(pending.decidedAt) <= Self.bannerFreshness else { return nil }
        return pending.decision
    }

    /// Al bloquear o salir de primer plano: el aviso que no salió ya no sale.
    func dropPendingBanner() {
        pendingBanner = nil
    }

    /// «Olvidar lo que he aprendido»: la memoria queda vacía y nada en vuelo la vuelve a poner.
    func forget() {
        memoryEpoch += 1
        memory = NyxMemory()
        pendingBanner = nil
        lastPulsedCount = 0
    }

    func reloadFromStore() {
        #if DEBUG
        if DemoMode.isActive {
            if DemoMode.persistsNyxMemory {
                memory = NyxMemoryStore(directory: DemoMode.nyxDemoDirectory).loadRecovering()
            }
            return
        }
        #endif
        // Ronda 1 (m-11): se lee fuera del hilo principal; si mientras tanto llegó una memoria más nueva, gana esa.
        let epoch = memoryEpoch
        let before = memory
        Task {
            let loaded = await Task.detached(priority: .userInitiated) {
                SharedStore.makeNyxMemoryStore().loadRecovering()
            }.value
            guard epoch == self.memoryEpoch, self.memory == before else { return }
            self.memory = loaded
        }
    }
}

/// Motor de Nyx para los tres momentos de iOS (aviso, segundo plano, abrir la app).
/// Nunca ejecuta el modelo de lenguaje y nunca registra datos.
actor NyxEngine {
    static let shared = NyxEngine()
    static let bannerDecisionsKey = "bannerDecisions"

    #if DEBUG
    private var demoMemory = NyxMemory()
    private var demoResetDone = false
    #endif
    /// Ronda 1 (m-9): una pasada «al abrir» en curso basta; la segunda que llega a la vez (arranque) no repite el trabajo.
    private var openRunInFlight = false
    /// Sube al inicio de `forgetMemory()` para que ninguna pasada reentrante escriba memoria borrada ni avise.
    private var forgetEpoch = 0

    /// Ejecuta una pasada completa de Nyx: carga memoria, fija `firstUseAt` una vez, recoge observaciones desde
    /// `lastLookAt`, decide con `nyxDecide`, publica avisos, actualiza memoria (`lastLookAt = now`) y avisa a la UI.
    @discardableResult
    func run(_ input: NyxMomentInput) async -> [NyxDecision] {
        let isOpen: Bool = if case .open = input { true } else { false }
        if isOpen {
            guard !openRunInFlight else { return [] }
            openRunInFlight = true
        }
        defer { if isOpen { openRunInFlight = false } }
        let now = AppClock.now
        let calendar = DateText.madridCalendar
        let hidden = AlertPoster.eyeClosed
        let localForgetEpoch = forgetEpoch
        // Ronda 1 (I-2): el primer plano de verdad, leído en el actor principal.
        let (appOpen, epoch) = await MainActor.run { (NyxState.shared.appOpenAndUnlocked, NyxState.shared.memoryEpoch) }
        guard forgetEpoch == localForgetEpoch else { return [] }

        #if DEBUG
        if DemoMode.isActive {
            return await runDemo(input, appOpen: appOpen, epoch: epoch, now: now, calendar: calendar, hidden: hidden)
        }
        #endif

        guard let state = try? SharedStore.make().load() else { return [] }
        let book = AccountBookStore.load()
        let prefs = SharedStore.makeAssistantPreferencesStore().loadRecovering()
        let health = await NyxHealthProbe.current()
        guard forgetEpoch == localForgetEpoch else { return [] }
        let memoryStore = SharedStore.makeNyxMemoryStore()

        let outcome: (decisions: [NyxDecision], memory: NyxMemory)
        do {
            outcome = try memoryStore.update { memory in
                Self.evaluate(
                    input: input,
                    appOpen: appOpen,
                    state: state,
                    book: book,
                    prefs: prefs,
                    health: health,
                    memory: &memory,
                    now: now,
                    calendar: calendar
                )
            }
        } catch {
            var fallback = memoryStore.loadRecovering()
            outcome = Self.evaluate(
                input: input,
                appOpen: appOpen,
                state: state,
                book: book,
                prefs: prefs,
                health: health,
                memory: &fallback,
                now: now,
                calendar: calendar
            )
        }

        guard forgetEpoch == localForgetEpoch else { return [] }
        let posted = await NyxNotifier.post(outcome.decisions, hidden: hidden, now: now, calendar: calendar)
        await NyxNotifier.scheduleExpiryReminder(expiresAt: health.appExpiresAt, hidden: hidden, now: now, calendar: calendar)
        guard forgetEpoch == localForgetEpoch else { return [] }
        await publish(memory: outcome.memory, decisions: outcome.decisions, posted: posted, epoch: epoch)
        return outcome.decisions
    }

    /// Ronda 1 (I-3): la única vía de escritura de la memoria desde la interfaz (marcar, ver, confirmar un aviso).
    /// Lee, cambia y guarda bajo la misma coordinación que las pasadas del motor y publica lo guardado.
    @discardableResult
    func updateMemory(_ body: @Sendable (inout NyxMemory) -> Void) async -> NyxMemory? {
        let localForgetEpoch = forgetEpoch
        let epoch = await MainActor.run { NyxState.shared.memoryEpoch }
        guard forgetEpoch == localForgetEpoch else { return nil }
        #if DEBUG
        if DemoMode.isActive && !DemoMode.persistsNyxMemory {
            body(&demoMemory)
            let current = demoMemory
            await MainActor.run { if NyxState.shared.memoryEpoch == epoch { NyxState.shared.updateMemory(current) } }
            return current
        }
        #endif
        guard let saved = try? Self.memoryStore().update({ memory -> NyxMemory in
            body(&memory)
            return memory
        }) else { return nil }
        guard forgetEpoch == localForgetEpoch else { return nil }
        await MainActor.run { if NyxState.shared.memoryEpoch == epoch { NyxState.shared.updateMemory(saved) } }
        return saved
    }

    /// «Olvidar lo que he aprendido»: borra el fichero bajo la misma coordinación. Lanza si no se pudo (ronda 1, m-6).
    func forgetMemory() async throws {
        forgetEpoch &+= 1
        #if DEBUG
        if DemoMode.isActive {
            demoMemory = NyxMemory()
            if DemoMode.persistsNyxMemory { try Self.memoryStore().delete() }
            await MainActor.run { NyxState.shared.forget() }
            return
        }
        #endif
        try Self.memoryStore().delete()
        await MainActor.run { NyxState.shared.forget() }
    }

    /// El aviso dentro de la app se acaba de enseñar: ahora sí cuenta («Te lo dije en la app» y cupo del día).
    func confirmBannerShown(_ id: String) async {
        let now = AppClock.now
        await updateMemory { memory in
            _ = memory.confirmBanner(id, now: now)
        }
    }

    private static func memoryStore() -> NyxMemoryStore {
        #if DEBUG
        if DemoMode.isActive && DemoMode.persistsNyxMemory {
            return NyxMemoryStore(directory: DemoMode.nyxDemoDirectory)
        }
        #endif
        return SharedStore.makeNyxMemoryStore()
    }

    private static func evaluate(
        input: NyxMomentInput,
        appOpen: Bool,
        state: LedgerState,
        book: AccountBook,
        prefs: AssistantPreferences,
        health: NyxAppHealth,
        memory: inout NyxMemory,
        now: Date,
        calendar: Calendar
    ) -> (decisions: [NyxDecision], memory: NyxMemory) {
        if memory.firstUseAt == nil {
            memory.firstUseAt = now
        }

        let moment: NyxMoment
        let appActive: Bool
        let newMovementIDs: [UUID]
        var published: Set<String>?
        switch input {
        case .notice(let movementID, let instantInsightIDs):
            moment = .notice
            // Ronda 1 (I-2): con la app abierta y desbloqueada, lo que llega es un aviso dentro de la app.
            appActive = appOpen
            newMovementIDs = [movementID]
            // Ronda 1 (m-1): «Te avisó Avisos» solo para lo que Avisos publicó de verdad.
            published = Set(instantInsightIDs)
        case .background:
            moment = .background
            appActive = false
            newMovementIDs = nyxNewMovementIDs(in: state, since: memory.lastLookAt, now: now)
        case .open(let active):
            moment = .open
            appActive = active && appOpen
            newMovementIDs = nyxNewMovementIDs(in: state, since: memory.lastLookAt, now: now)
        }

        let moneyObs = nyxMoneyObservations(
            state: state,
            book: book,
            newMovementIDs: newMovementIDs,
            moment: moment,
            now: now,
            calendar: calendar,
            publishedInstantAlertIDs: published
        )
        let healthObs = nyxHealthObservations(
            state: state,
            health: health,
            memory: memory,
            now: now,
            calendar: calendar
        )
        let learningObs = nyxLearningObservations(
            memory: memory,
            alertSettings: state.alertSettings,
            mutedMerchants: state.mutedMerchants,
            now: now,
            calendar: calendar
        )

        let decisions = nyxDecide(
            moneyObs + healthObs + learningObs,
            memory: memory,
            talk: prefs.nyxTalkLevel,
            moment: moment,
            appActive: appActive,
            notificationsAllowed: health.notificationsAllowed == true,
            mutedMerchants: state.mutedMerchants,
            alertSettings: state.alertSettings,
            now: now,
            calendar: calendar
        )

        // Ronda 1 (I-2, I-4): un `.banner` queda en espera (como «Solo lo apunté») hasta que la interfaz lo enseñe.
        memory.apply(decisions, now: now, holdingBanners: true)
        memory.lastLookAt = now
        return (decisions, memory)
    }

    private func publish(memory: NyxMemory, decisions: [NyxDecision], posted: [NyxPostedAlert], epoch: Int) async {
        let banners = decisions.filter { $0.delivery == .banner }
        await MainActor.run {
            NyxState.shared.apply(memory: memory, decisions: decisions, posted: posted, epoch: epoch)
            NotificationCenter.default.post(
                name: .nyxDidDecide,
                object: nil,
                userInfo: [Self.bannerDecisionsKey: banners]
            )
        }
    }

    #if DEBUG
    private func runDemo(
        _ input: NyxMomentInput,
        appOpen: Bool,
        epoch: Int,
        now: Date,
        calendar: Calendar,
        hidden: Bool
    ) async -> [NyxDecision] {
        guard let scenario = DemoMode.nyxScenario else { return [] }
        let state: LedgerState
        let effectiveInput: NyxMomentInput
        switch scenario {
        case .shortfall:
            state = DemoMode.nyxShortfallLedger(now: now, calendar: calendar)
            effectiveInput = input
        case .shortfallBg:
            state = DemoMode.nyxShortfallLedger(now: now, calendar: calendar)
            effectiveInput = .background
        case .banner:
            state = DemoMode.nyxShortfallLedger(now: now, calendar: calendar)
            effectiveInput = .open(appActive: true)
        case .seenList:
            if demoMemory.entries.isEmpty {
                demoMemory = DemoMode.nyxSeenListMemory(state: DemoMode.state(now: now), now: now, calendar: calendar)
            }
            await publish(memory: demoMemory, decisions: [], posted: [], epoch: epoch)
            return []
        case .dailyFocus:
            await publish(memory: demoMemory, decisions: [], posted: [], epoch: epoch)
            return []
        }

        let book = DemoMode.accountBook()
        let prefs = AssistantPreferences()
        let health = DemoMode.nyxHealth

        let outcome: (decisions: [NyxDecision], memory: NyxMemory)
        if DemoMode.persistsNyxMemory {
            let store = NyxMemoryStore(directory: DemoMode.nyxDemoDirectory)
            if DemoMode.resetsNyxMemory && !demoResetDone {
                try? store.delete()
                demoResetDone = true
            }
            do {
                outcome = try store.update { memory in
                    Self.evaluate(
                        input: effectiveInput,
                        appOpen: appOpen,
                        state: state,
                        book: book,
                        prefs: prefs,
                        health: health,
                        memory: &memory,
                        now: now,
                        calendar: calendar
                    )
                }
            } catch {
                var fallback = store.loadRecovering()
                outcome = Self.evaluate(
                    input: effectiveInput,
                    appOpen: appOpen,
                    state: state,
                    book: book,
                    prefs: prefs,
                    health: health,
                    memory: &fallback,
                    now: now,
                    calendar: calendar
                )
            }
        } else {
            outcome = Self.evaluate(
                input: effectiveInput,
                appOpen: appOpen,
                state: state,
                book: book,
                prefs: prefs,
                health: health,
                memory: &demoMemory,
                now: now,
                calendar: calendar
            )
        }

        let posted = await NyxNotifier.post(outcome.decisions, hidden: hidden, now: now, calendar: calendar)
        await publish(memory: outcome.memory, decisions: outcome.decisions, posted: posted, epoch: epoch)
        return outcome.decisions
    }
    #endif
}

#if DEBUG
/// Elemento invisible de pruebas de interfaz para observar el estado del motor de Nyx (`nyx-engine-probe`).
struct NyxEngineProbeView: View {
    var body: some View {
        Color.clear
            .frame(width: 1, height: 1)
            .accessibilityElement()
            .accessibilityIdentifier("nyx-engine-probe")
            .accessibilityValue(NyxState.shared.probeSummary)
            .allowsHitTesting(false)
    }
}
#endif
