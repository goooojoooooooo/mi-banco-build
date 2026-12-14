import Foundation
import Observation
import SwiftUI
import UIKit
import MiBancoCore

extension Notification.Name {
    /// Los intents la publican tras guardar en el almacén; el modelo recarga al recibirla.
    static let ledgerDidChange = Notification.Name("com.mibanco.ledgerDidChange")
    // `ledgerDidSyncFromBank` (consulta a un banco) vive en `App/Banking/BankSync.swift`.
}

/// Un movimiento nuevo que acaba de llegar con la app abierta: dispara la coreografía de Inicio (la tarjeta se desliza,
/// las cifras ruedan, la fila se asienta), la háptica y el aviso de VoiceOver.
/// No cambia al recargar al volver a la app, al borrar ni al cambiar un saldo.
struct Arrival: Equatable, Sendable {
    let id: UUID
    let bank: BankID
    let isIncome: Bool
    let title: String
    let amountCents: Int
}

/// Vista previa de un extracto CSV antes de aplicarlo al libro (Plan 2, tarea 12).
struct ImportPreview: Equatable, Hashable, Sendable, Identifiable {
    let id = UUID()
    let statement: ParsedStatement
    let report: ReconcileReport
    var tradeRepublicRows: [TradeRepublicRow] = []
    var tradeRepublicInvestmentsFailed: Bool = false

    static func == (a: ImportPreview, b: ImportPreview) -> Bool {
        a.statement == b.statement
            && a.report == b.report
            && a.tradeRepublicRows == b.tradeRepublicRows
            && a.tradeRepublicInvestmentsFailed == b.tradeRepublicInvestmentsFailed
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

/// Qué pantalla pidió una escritura aparte (`mutateAside`), para avisar justo a la que toca si falla en disco (I-1).
enum AsideEditTag: Equatable, Sendable {
    case budget(BudgetScope, draft: String)
    case category(UUID)
    case ownTransfer(UUID)
}

/// Aviso observable de una escritura aparte que falló en disco: lleva número único para que `.onChange` dispare siempre.
struct AsideSaveFailure: Equatable, Sendable {
    let id: Int
    let tag: AsideEditTag
}

/// Fluidez pro (punto 2): porción que lee la pestaña Avisos; solo se publica si cambia de verdad.
struct AlertsSlice: Equatable, Sendable {
    var insights: [Insight] = []
    var alertSettings = AlertSettings()
    var mutedList: [MutedMerchant] = []
}

/// Fluidez pro (punto 2): porción que lee la pestaña Ajustes; solo se publica si cambia de verdad.
struct SettingsSlice: Equatable, Sendable {
    var balances: [BankID: BalanceInfo] = [:]
    var savings: SavingsBalance? = nil
    var savingsToConfirm: [Movement] = []
    var links: [BankID: BankLinkInfo] = [:]
}

@MainActor @Observable
final class LedgerModel {
    /// Tirones 2, ronda 2 (punto 4): `state` y `snapshot` se observan como siempre, y al cambiar dejan al día lo único
    /// que lee Inicio (`homeSnapshot`, `homeLinks`, `movementCount`), que solo se publica si de verdad cambia. Así un
    /// cambio que Inicio no enseña (un presupuesto, un aviso) no vuelve a evaluar Inicio, oculto en otra pestaña.
    @ObservationIgnored private var stateValue = LedgerState()
    @ObservationIgnored private var snapshotValue = LedgerSnapshot()
    private(set) var state: LedgerState {
        get {
            access(keyPath: \.state)
            return stateValue
        }
        set {
            withMutation(keyPath: \.state) { stateValue = newValue }
            refreshStateInputs()
        }
    }
    private(set) var arrival: Arrival?
    /// Se reconstruye solo cuando `state` cambia (ver `publish`).
    private(set) var snapshot: LedgerSnapshot {
        get {
            access(keyPath: \.snapshot)
            return snapshotValue
        }
        set {
            withMutation(keyPath: \.snapshot) { snapshotValue = newValue }
            refreshHomeSnapshot()
        }
    }
    /// Lo que lee Inicio de la instantánea: la última, pero solo AVISA a quien la lee si cambió algo de lo que Inicio
    /// enseña (`LedgerSnapshot.sameForHome`); si no, se cambia en silencio (mismos datos para Inicio).
    @ObservationIgnored private var homeSnapshotValue = LedgerSnapshot()
    private(set) var homeSnapshot: LedgerSnapshot {
        get {
            access(keyPath: \.homeSnapshot)
            return homeSnapshotValue
        }
        set {
            withMutation(keyPath: \.homeSnapshot) { homeSnapshotValue = newValue }
        }
    }
    /// Sube cada vez que se avisa de un `homeSnapshot` nuevo: una comparación hecha aparte vale si no ha cambiado.
    @ObservationIgnored private var homeVersion = 0
    /// Lo que ya se sabe (comparado aparte, fuera del hilo principal) de la próxima instantánea que se asigne: con qué
    /// `homeVersion` se comparó y si era igual para Inicio. Comparar dos libros enteros en el hilo principal costaba
    /// ~100 ms con el libro grande.
    @ObservationIgnored private var nextHomeVerdict: (version: Int, same: Bool)?
    /// Los avisos (la insignia de Avisos): lo único de la instantánea que lee `RootView` al evaluarse.
    private(set) var warningIDs: [String] = []
    /// Las conexiones de los bancos (las tarjetas de Inicio) y cuántos movimientos hay (la llegada de Inicio).
    private(set) var homeLinks: [BankID: BankLinkInfo] = [:]
    private(set) var movementCount = 0
    /// Fluidez pro (punto 7): generación barata de `state` para no comparar el libro entero en `.onChange`.
    private(set) var stateGeneration = 0
    /// Fluidez pro (punto 2): porciones por pestaña (como `homeSnapshot`), actualizadas siempre en memoria pero
    /// notificadas vía `Observation` únicamente cuando esa pestaña está visible en su raíz. Así ningún callback
    /// residual de `withObservationTracking` vuelve a evaluar una pestaña oculta; al volverse visible lee el valor
    /// ya actualizado en el mismo fotograma (cero fotogramas viejos).
    @ObservationIgnored private var spendingSnapshotValue = LedgerSnapshot()
    @ObservationIgnored private var alertsSliceValue = AlertsSlice()
    @ObservationIgnored private var settingsSliceValue = SettingsSlice()
    @ObservationIgnored private var spendingTabSelected = false
    @ObservationIgnored private var spendingAtRoot = true
    @ObservationIgnored private var alertsTabSelected = false
    @ObservationIgnored private var settingsTabSelected = false
    @ObservationIgnored private var settingsAtRoot = true

    private var spendingTabVisible: Bool { spendingTabSelected && spendingAtRoot }
    private var alertsTabVisible: Bool { alertsTabSelected }
    private var settingsTabVisible: Bool { settingsTabSelected && settingsAtRoot }

    private(set) var spendingSnapshot: LedgerSnapshot {
        get {
            access(keyPath: \.spendingSnapshot)
            return spendingSnapshotValue
        }
        set {
            withMutation(keyPath: \.spendingSnapshot) { spendingSnapshotValue = newValue }
        }
    }
    private(set) var alertsSlice: AlertsSlice {
        get {
            access(keyPath: \.alertsSlice)
            return alertsSliceValue
        }
        set {
            withMutation(keyPath: \.alertsSlice) { alertsSliceValue = newValue }
        }
    }
    private(set) var settingsSlice: SettingsSlice {
        get {
            access(keyPath: \.settingsSlice)
            return settingsSliceValue
        }
        set {
            withMutation(keyPath: \.settingsSlice) { settingsSliceValue = newValue }
        }
    }

    func setTabVisibility(spending: Bool, alerts: Bool, settings: Bool) {
        spendingTabSelected = spending
        alertsTabSelected = alerts
        settingsTabSelected = settings
    }

    func setSpendingAtRoot(_ atRoot: Bool) { spendingAtRoot = atRoot }
    func setAlertsVisible(_ visible: Bool) { alertsTabSelected = visible }
    func setSettingsAtRoot(_ atRoot: Bool) { settingsAtRoot = atRoot }

    /// Lecturas sin registrar observación: para tareas fuera de `body` y pestañas ocultas (Fluidez pro, puntos 2 y 7).
    func peekState() -> LedgerState { stateValue }
    func peekSpendingSnapshot() -> LedgerSnapshot { snapshotValue }
    func peekAlertsSlice() -> AlertsSlice {
        AlertsSlice(insights: snapshotValue.insights, alertSettings: snapshotValue.alertSettings, mutedList: snapshotValue.mutedList)
    }
    func peekSettingsSlice() -> SettingsSlice {
        SettingsSlice(balances: snapshotValue.balances, savings: snapshotValue.savings,
                      savingsToConfirm: snapshotValue.savingsToConfirm, links: stateValue.links)
    }
    /// Traspasos preparados con «Mover dinero» pendientes o recién confirmados (nunca llevan IBAN).
    private(set) var pendingMoves: [PendingMove] = []
    private(set) var pendingMoveStates: [UUID: MoveState] = [:]
    private let store: FileStore
    /// Tirones 2, ronda 2 (punto 5): todo lo que se lee y escribe del libro va por una sola cola en serie; los cambios del
    /// dueño más frecuentes se escriben en ella aparte (`mutateAside`), sin parar el hilo principal.
    private let writer: LedgerWriteQueue
    /// Qué escritura aparte se publica al acabar (solo la del último cambio pedido).
    @ObservationIgnored private var landing = StoreWriteLanding()
    /// Escrituras aparte que fallaron (se vuelve a lo guardado). Lo leen las pantallas para decir «No se pudo guardar».
    private(set) var asideSaveFailures = 0
    private(set) var lastAsideSaveFailure: AsideSaveFailure?
    /// Tareas de segundo plano de iOS abiertas mientras se escribe cada cambio aparte (C-2).
    @ObservationIgnored private var asideWriteTasks: [Int: UIBackgroundTaskIdentifier] = [:]
    @ObservationIgnored private var backgroundDrainTaskID: UIBackgroundTaskIdentifier = .invalid
    @ObservationIgnored private nonisolated(unsafe) var observer: Task<Void, Never>?
    @ObservationIgnored private nonisolated(unsafe) var syncObserver: Task<Void, Never>?
    /// Publicación aplazada de una llegada; cualquier publicación posterior la deja sin efecto.
    @ObservationIgnored private var staged: Task<Void, Never>?
    /// Estado ya en vuelo para una llegada animada (evita re-escalonar el mismo cambio si llega un aviso repetido).
    @ObservationIgnored private var stagedState: LedgerState?
    @ObservationIgnored private var doneMoveTimers: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var resolvingMoves = false
    /// La instantánea de la llegada que se está haciendo aparte (se cancela con su llegada, ronda 1 m1).
    @ObservationIgnored private var stagedBuild: Task<LedgerSnapshot, Never>?
    /// Tirones 2 (punto 4): la instantánea entera de un cambio del dueño, que se hace aparte (ver `publishEdit`).
    @ObservationIgnored private var editBuild: Task<Void, Never>?
    /// Qué relecturas hechas aparte se pueden publicar (ronda 1, C1): ver `ReloadGate`.
    @ObservationIgnored private var gate = ReloadGate()
    /// Una relectura ya lista que espera a que acabe la entrada de Inicio para publicarse.
    @ObservationIgnored private var parkedRead: BackgroundReload?
    /// Hasta cuándo se monta Inicio: hasta entonces no se publica ninguna relectura hecha aparte.
    @ObservationIgnored private var quietUntil: ContinuousClock.Instant?
    /// Presupuestos escritos que no se entienden («abc»): se quedan (solo en memoria) para enseñarlos con su error al
    /// volver a la pantalla, en vez de perderse sin decir nada.
    @ObservationIgnored var budgetDrafts: [BudgetScope: String] = [:]
    private static let onboardingDoneKey = "onboardingDone"
    /// Una vez arrancada la bienvenida de primera ejecución, sigue activa durante los 3 pasos aunque el paso 1 guarde saldos.
    private(set) var onboardingSessionActive = false
    /// false si la lectura inicial del libro falló (U56): se reevalúa en el primer `reload()` que lea bien.
    @ObservationIgnored private var startupLoadSucceeded = false
    #if DEBUG
    /// Demo: lo que "escribiría el intent en el almacén"; `reload` lo recoge como si lo leyera de disco.
    @ObservationIgnored private var demoIncoming: LedgerState?
    /// Demo (`-MiBancoDemoOpenSync`): el «almacén» de la demo, en JSON, como `ledger.json` en el iPhone.
    @ObservationIgnored private var demoStore: Data?
    @ObservationIgnored private var demoOpenSimulated = false
    #endif

    /// Tanto en demo como en Release la bienvenida sigue únicamente `onboardingSessionActive` (U48, U56).
    var needsOnboarding: Bool {
        onboardingSessionActive
    }

    func finishOnboarding() {
        onboardingSessionActive = false
        #if DEBUG
        if DemoMode.isActive {
            publish(state)
            return
        }
        #endif
        UserDefaults.standard.set(true, forKey: Self.onboardingDoneKey)
        publish(state)
    }

    init() {
        store = SharedStore.make()
        writer = LedgerWriteQueue(store: store)
        #if DEBUG
        if DemoMode.isActive {
            let demoState = DemoMode.state()
            state = demoState
            if DemoMode.simulatesOpenSync { demoStore = try? JSONEncoder().encode(demoState) }
            if DemoMode.startsWithYesterdaysSnapshot {
                // Tirones 2 (`-MiBancoDemoNewDay`): la instantánea que tendría en memoria la app que vuelve pasada la
                // medianoche. Como en el iPhone, la relectura empieza al volver, con el bloqueo aún puesto
                // (`sceneWillEnterForeground`); con `-MiBancoDemoNewDay tarde`, no empieza hasta el desbloqueo.
                snapshot = buildSnapshotOnMain(demoState, now: DemoMode.now.addingTimeInterval(-86_400))
            } else {
                snapshot = buildSnapshotOnMain(demoState)
            }
            let decision = onboardingDecision(
                load: .success(demoState),
                onboardingDone: DemoMode.onboardingStep == nil
            )
            startupLoadSucceeded = true
            onboardingSessionActive = decision.startSession
            resolvePendingMoves()
        } else {
            loadInitialFromStore()
        }
        #else
        loadInitialFromStore()
        #endif
        #if DEBUG
        if !DemoMode.isActive {
            LedgerDarwinSignal.installObserver()
        }
        #else
        LedgerDarwinSignal.installObserver()
        #endif
        observer = Task { [weak self] in
            for await _ in NotificationCenter.default.notifications(named: .ledgerDidChange) {
                guard let model = self else { break }
                model.reloadAfterIngest()
            }
        }
        // Una consulta al banco recarga sin llegada animada, sin sonido ni vibración.
        syncObserver = Task { [weak self] in
            for await _ in NotificationCenter.default.notifications(named: .ledgerDidSyncFromBank) {
                guard let model = self else { break }
                model.reloadAfterSync()
            }
        }
    }

    deinit {
        observer?.cancel()
        syncObserver?.cancel()
    }

    /// El «ahora» del libro: el reloj (en la demo, `-MiBancoDemoToday` puede fijarlo para probar otros días).
    private var clock: Date {
        #if DEBUG
        if DemoMode.isActive { return DemoMode.now }
        #endif
        return Date()
    }

    /// La instantánea de `state`, calculada aquí mismo (en el hilo principal).
    private func buildSnapshotOnMain(_ state: LedgerState, now: Date? = nil, caller: String = #function) -> LedgerSnapshot {
        #if DEBUG
        let signpost = PerfProbe.signposter.beginInterval("Instantánea")
        let start = CACurrentMediaTime()
        defer {
            let ms = (CACurrentMediaTime() - start) * 1_000
            // Quién la pidió (sin paréntesis: la sonda separa con comas).
            PerfProbe.shared.recordBuild(mainMs: ms, totalMs: ms, kind: "principal:" + caller.prefix { $0 != "(" })
            PerfProbe.signposter.endInterval("Instantánea", signpost)
        }
        #endif
        return LedgerSnapshot(state: state, now: now ?? clock, cachedASPSPs: BankConnector.shared.cachedASPSPs)
    }

    /// La escena vuelve a primer plano (también tras desbloquear): se relee el libro del almacén, fuera del hilo
    /// principal (ver `requestReload`).
    func sceneDidBecomeActive() {
        requestReload(ReloadRequest(scene: true))
    }

    /// La app sale de segundo plano (aún inactiva: el bloqueo, Face ID). La relectura empieza YA, aparte, para tenerla
    /// lista antes del montaje de Inicio (ronda 1, I1).
    func sceneWillEnterForeground() {
        requestReload(ReloadRequest(scene: true))
    }

    /// Justo antes de que Inicio se monte (desbloqueo o arranque). Lo que ya se ha leído aparte se publica AHORA, antes de
    /// la entrada; y si ha cambiado el día y no hay nada listo, la instantánea del día se rehace aquí (Inicio aún no se
    /// ve): nunca se monta con el «Hoy», el gasto de hoy o los intereses de ayer.
    func prepareForEntrance() {
        if let parked = parkedRead {
            parkedRead = nil
            finishRead(parked)
        }
        if !Calendar.current.isDate(snapshot.day, inSameDayAs: clock), staged == nil {
            snapshot = buildSnapshotOnMain(state)
            start(gate.published())
        }
        #if DEBUG
        PerfProbe.shared.mountedToday = Calendar.current.isDate(snapshot.day, inSameDayAs: clock)
        #endif
    }

    /// Inicio se está montando: lo que se lea aparte mientras tanto se publica cuando acabe la entrada (`seconds`; 0 con
    /// Reducir movimiento o solo fundidos), de una vez, salvo que cambie el día.
    func holdBackgroundUpdates(for seconds: Double) {
        guard seconds > 0 else { return }
        let until = ContinuousClock.now + .milliseconds(Int(seconds * 1_000))
        quietUntil = max(quietUntil ?? until, until)
    }

    /// Tirones 2, ronda 2: la entrada por capas de Inicio ya terminó (la construcción adelantada espera a eso). Se lee en
    /// una acción (no en un `body`).
    var homeEntranceOver: Bool {
        guard let quietUntil else { return true }
        return ContinuousClock.now >= quietUntil
    }

    /// Deja al día lo que lee Inicio, solo si cambia (ver `homeSnapshot`).
    private func refreshHomeSnapshot() {
        let verdict = nextHomeVerdict
        nextHomeVerdict = nil
        let same: Bool
        if let verdict, verdict.version == homeVersion {
            same = verdict.same
        } else {
            #if DEBUG
            let compareStart = CACurrentMediaTime()
            #endif
            same = snapshotValue.sameForHome(as: homeSnapshotValue)
            #if DEBUG
            PerfProbe.shared.noteHomeCompare(ms: (CACurrentMediaTime() - compareStart) * 1_000)
            #endif
        }
        if same {
            // Lo mismo para Inicio: sin avisar (y compartiendo memoria con la nueva, la próxima comparación es corta).
            homeSnapshotValue = snapshotValue
        } else {
            homeSnapshot = snapshotValue
            homeVersion += 1
        }
        if snapshotValue.warningInsightIDs != warningIDs { warningIDs = snapshotValue.warningInsightIDs }
        if !spendingTabVisible || snapshotValue.sameForSpending(as: spendingSnapshotValue) {
            spendingSnapshotValue = snapshotValue
        } else {
            spendingSnapshot = snapshotValue
        }
        let nextAlerts = peekAlertsSlice()
        if !alertsTabVisible || nextAlerts == alertsSliceValue {
            alertsSliceValue = nextAlerts
        } else {
            alertsSlice = nextAlerts
        }
        let nextSettings = peekSettingsSlice()
        if !settingsTabVisible || nextSettings == settingsSliceValue {
            settingsSliceValue = nextSettings
        } else {
            settingsSlice = nextSettings
        }
    }

    private func refreshStateInputs() {
        stateGeneration += 1
        if stateValue.links != homeLinks { homeLinks = stateValue.links }
        if stateValue.movements.count != movementCount { movementCount = stateValue.movements.count }
        let nextSettings = peekSettingsSlice()
        if !settingsTabVisible || nextSettings == settingsSliceValue {
            settingsSliceValue = nextSettings
        } else {
            settingsSlice = nextSettings
        }
    }

    /// Para comparar aparte la instantánea que se está haciendo con lo que ve Inicio ahora.
    private var homeBaseline: (snapshot: LedgerSnapshot, version: Int) { (homeSnapshotValue, homeVersion) }

    #if DEBUG
    /// Tirones 2, ronda 2 (`-MiBancoDemoStoreTiming`): lo que costaría este cambio en el iPhone con el almacén de verdad:
    /// un `FileStore` en una carpeta temporal con el libro de antes del cambio (escrito sin medir) y `store.update` con el
    /// mismo cambio, en el hilo principal y medido (leer, decodificar, cambiar, codificar y escribir `ledger.json`).
    private func timeRealStore(before: LedgerState, _ body: (inout Ledger) -> Void) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("medida-almacen", isDirectory: true)
        let timed = FileStore(directory: directory)
        guard (try? timed.save(before)) != nil else { return }
        let start = CACurrentMediaTime()
        _ = try? timed.update { ledger in body(&ledger) }
        PerfProbe.shared.noteStore(ms: (CACurrentMediaTime() - start) * 1_000)
    }

    /// Lo mismo con la escritura aparte (`mutateAside`): en el hilo principal solo queda pedirla (`almacenPedirMs`); lo que
    /// tarda la cola, aparte (`almacenAparteMs`). El libro de antes se pone en la cola, también aparte y sin medir.
    private func timeRealStoreAside(before: LedgerState, _ body: @escaping @Sendable (inout Ledger) -> Void) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("medida-almacen-aparte", isDirectory: true)
        let timed = Self.timedWriter ?? LedgerWriteQueue(store: FileStore(directory: directory))
        Self.timedWriter = timed
        let started = StoreTimingBox()
        timed.enqueue({ ledger in ledger = Ledger(state: before) }) { _ in started.mark() }
        let start = CACurrentMediaTime()
        timed.enqueue(body) { _ in
            let asideMs = started.msSinceMark()
            Task { @MainActor in PerfProbe.shared.noteStoreAside(ms: asideMs) }
        }
        PerfProbe.shared.noteStoreAsk(ms: (CACurrentMediaTime() - start) * 1_000)
    }

    private static var timedWriter: LedgerWriteQueue?

    /// Tirones 2, ronda 2: lo que la construcción adelantada no puede tocar (la generación del libro, los avisos sin
    /// leer y los movimientos). Lo compara la prueba antes y después.
    var warmInertness: String {
        "generacion=\(gate.generation)/sinLeer=\(stateValue.unread.count)/movimientos=\(stateValue.movements.count)"
    }
    #endif

    /// Relee el libro y rehace la instantánea FUERA del hilo principal, y publica las dos cosas a la vez (Tirones: con
    /// meses de historial, rehacerla en el hilo principal en plena entrada de Inicio congelaba fotogramas). Cuándo se lee
    /// y si se puede publicar lo decide `ReloadGate` (Core): una sola lectura a la vez, las peticiones seguidas se juntan y
    /// una lectura que se ha quedado vieja (se publicó otra cosa, o hay una llegada esperando) se tira y se repite.
    /// Hace lo mismo que `reload()` (`scene`) o que la relectura tras una consulta (`afterSync`, que rehace la instantánea
    /// aunque el libro no cambie, como siempre).
    private func requestReload(_ request: ReloadRequest) {
        // Una lectura ya hecha que espera a que acabe la entrada se queda vieja con esta petición: se deja sin publicar y
        // se lee otra vez (una sola publicación al acabar la entrada, ya con todo).
        if parkedRead != nil {
            parkedRead = nil
            start(gate.abandonReadAndRequest(request))
            return
        }
        start(gate.request(request))
    }

    private func start(_ step: ReloadGate.Step) {
        guard case .read(let request) = step else { return }
        let base = state
        let now = clock
        let day = snapshot.day
        let current = snapshot
        let home = homeBaseline
        let load = backgroundLoader()
        let forceRebuild = request.afterSync
        let aspsps = BankConnector.shared.cachedASPSPs
        Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) { () -> BackgroundReload in
                let loaded = load()
                let changed = loaded.map { $0 != base || !Calendar.current.isDate(day, inSameDayAs: now) } ?? false
                guard changed || forceRebuild else {
                    return BackgroundReload(request: request, loaded: loaded, changed: false)
                }
                let next = changed ? (loaded ?? base) : base
                #if DEBUG
                let signpost = PerfProbe.signposter.beginInterval("Instantánea aparte")
                let start = CACurrentMediaTime()
                #endif
                let built = LedgerSnapshot(state: next, now: now, cachedASPSPs: aspsps)
                // Igual que la que hay (lo normal tras una consulta que solo cambia su hora): no se vuelve a asignar.
                let same = built == current
                let sameForHome = (home.version, built.sameForHome(as: home.snapshot))
                #if DEBUG
                PerfProbe.signposter.endInterval("Instantánea aparte", signpost)
                return BackgroundReload(request: request, loaded: loaded, changed: changed, snapshot: built,
                                        sameSnapshot: same, homeVerdict: sameForHome,
                                        buildMs: (CACurrentMediaTime() - start) * 1_000)
                #else
                return BackgroundReload(request: request, loaded: loaded, changed: changed, snapshot: built,
                                        sameSnapshot: same, homeVerdict: sameForHome)
                #endif
            }.value
            await self?.readCompleted(result)
        }
    }

    /// La lectura está lista. Durante la entrada de Inicio espera a que acabe para publicarse (sin redibujar a mitad), salvo
    /// que haya cambiado el día o que ya no valga (entonces no hay nada que esperar: se tira y se repite).
    private func readCompleted(_ result: BackgroundReload) async {
        let dayChanged = result.snapshot.map { !Calendar.current.isDate($0.day, inSameDayAs: snapshot.day) } ?? false
        let publishesSomething = result.snapshot.map { _ in !result.sameSnapshot || result.changed } ?? false
        let endsIn = quietUntil.map { until -> Double in
            let left = until - ContinuousClock.now
            return Double(left.components.seconds) + Double(left.components.attoseconds) / 1e18
        }
        if gate.waitsForEntrance(publishesSomething: publishesSomething, dayChanged: dayChanged, entranceEndsIn: endsIn) {
            parkedRead = result
            while let until = quietUntil, ContinuousClock.now < until, parkedRead?.id == result.id {
                try? await Task.sleep(until: until, clock: .continuous)
            }
            // `prepareForEntrance` ya la publicó (o la tiró) en su momento.
            guard parkedRead?.id == result.id else { return }
            parkedRead = nil
        }
        finishRead(result)
    }

    /// Publica la lectura si `ReloadGate` dice que sigue siendo la última (sin `await` entre la decisión y la publicación),
    /// y empieza la siguiente si hay algo pedido.
    private func finishRead(_ result: BackgroundReload) {
        let outcome = gate.readFinished()
        if outcome.verdict == .publish {
            #if DEBUG
            let applyStart = CACurrentMediaTime()
            #endif
            if result.request.scene, let loaded = result.loaded, !startupLoadSucceeded {
                noteFirstSuccessfulLoad(loaded)
            }
            if let built = result.snapshot {
                if result.changed, let loaded = result.loaded {
                    state = loaded
                    // Una instantánea igual a la que hay no se vuelve a asignar: asignarla redibuja todo lo que la lee.
                    if !result.sameSnapshot {
                        nextHomeVerdict = result.homeVerdict
                        snapshot = built
                    }
                    reschedule(loaded)
                } else if !result.sameSnapshot {
                    nextHomeVerdict = result.homeVerdict
                    snapshot = built
                }
            }
            resolvePendingMoves()
            #if DEBUG
            if let ms = result.buildMs {
                PerfProbe.shared.recordBuild(mainMs: (CACurrentMediaTime() - applyStart) * 1_000, totalMs: ms,
                                             kind: result.request.afterSync ? "lecturaConsulta" : "lectura")
            }
            #endif
        }
        start(outcome.next)
    }

    /// Cómo se lee el almacén fuera del hilo principal (en la demo, lo que dejó la llegada simulada o su copia en JSON).
    private func backgroundLoader() -> @Sendable () -> LedgerState? {
        #if DEBUG
        if DemoMode.isActive {
            // Con `-MiBancoDemoOpenSync` la demo tiene «almacén»: se lee tal como está AHORA (como `ledger.json`).
            if let data = demoStore {
                // `-MiBancoDemoRaceArrival`: la lectura tarda 0,15 s más (un almacén lento), así la llegada cae siempre
                // en plena lectura y la carrera se ve igual en cada ejecución.
                let slow = DemoMode.racesArrival
                return {
                    if slow { Thread.sleep(forTimeInterval: 0.15) }
                    return try? JSONDecoder().decode(LedgerState.self, from: data)
                }
            }
            if let incoming = demoIncoming {
                demoIncoming = nil
                return { incoming }
            }
            return { nil }
        }
        #endif
        let writer = self.writer
        return { try? writer.load() }
    }

    /// La primera lectura buena tras un arranque que no pudo leer el libro (U56).
    private func noteFirstSuccessfulLoad(_ loaded: LedgerState) {
        startupLoadSucceeded = true
        let done = UserDefaults.standard.bool(forKey: Self.onboardingDoneKey)
        let decision = onboardingDecision(load: .success(loaded), onboardingDone: done)
        if decision.markDone {
            UserDefaults.standard.set(true, forKey: Self.onboardingDoneKey)
        }
        onboardingSessionActive = decision.startSession
    }

    private func loadInitialFromStore() {
        let result = Result { try store.load() }
        let done = UserDefaults.standard.bool(forKey: Self.onboardingDoneKey)
        let decision = onboardingDecision(load: result, onboardingDone: done)
        if case .success(let loaded) = result {
            startupLoadSucceeded = true
            state = loaded
            snapshot = buildSnapshotOnMain(loaded)
            if decision.markDone {
                UserDefaults.standard.set(true, forKey: Self.onboardingDoneKey)
            }
        } else {
            startupLoadSucceeded = false
        }
        onboardingSessionActive = decision.startSession
        resolvePendingMoves()
    }

    /// Si falla la lectura se conserva lo que ya se mostraba.
    func reload() {
        if let loaded = loadNext() {
            if !startupLoadSucceeded {
                noteFirstSuccessfulLoad(loaded)
            }
            if loaded != state || !Calendar.current.isDate(snapshot.day, inSameDayAs: clock) {
                publish(loaded)
                return
            }
        }
        resolvePendingMoves()
    }

    /// Tras una consulta a un banco o cambio de lista ASPSP: rehace el snapshot sin `arrival`.
    /// Se hace aparte y se junta con las demás relecturas seguidas (`requestReload`).
    private func reloadAfterSync() {
        requestReload(ReloadRequest(afterSync: true))
    }

    /// Lo siguiente que hay en el almacén (en la demo, lo que dejó la llegada simulada; si no, nada nuevo).
    private func loadNext() -> LedgerState? {
        #if DEBUG
        if DemoMode.isActive {
            defer { demoIncoming = nil }
            if demoIncoming == nil, let demoStore {
                // `-MiBancoDemoOpenSync`: la demo lee su «almacén» como la app lee `ledger.json`.
                return try? JSONDecoder().decode(LedgerState.self, from: demoStore)
            }
            return demoIncoming
        }
        #endif
        return try? writer.load()
    }

    /// Publica en el hilo principal lo que acaba de leerse del almacén (un cambio del dueño, una relectura síncrona). Deja
    /// sin efecto la llegada que esperaba (ya va en `next`, que se leyó después) y cualquier relectura aparte en marcha.
    private func publish(_ next: LedgerState, caller: String = #function) {
        let step = gate.published()
        cancelStagedArrival()
        editBuild?.cancel()
        editBuild = nil
        #if DEBUG
        // Demo con «almacén» (`-MiBancoDemoOpenSync`): lo publicado queda escrito en él, como en `ledger.json` (ronda 1, m2).
        if demoStore != nil { demoStore = try? JSONEncoder().encode(next) }
        #endif
        state = next
        snapshot = buildSnapshotOnMain(next, caller: caller)
        reschedule(next)
        resolvePendingMoves()
        start(step)
    }

    private func cancelStagedArrival() {
        staged?.cancel()
        staged = nil
        stagedState = nil
        stagedBuild?.cancel()
        stagedBuild = nil
    }

    func addPendingMove(_ move: PendingMove) {
        PendingMoves.add(move)
        resolvePendingMoves()
    }

    func removePendingMove(_ id: UUID) {
        doneMoveTimers[id]?.cancel()
        doneMoveTimers.removeValue(forKey: id)
        PendingMoves.remove(id)
        pendingMoves.removeAll { $0.id == id }
        pendingMoveStates.removeValue(forKey: id)
    }

    /// Resuelve los traspasos pendientes contra `state.movements`: caducados fuera en silencio;
    /// hechos en cuenta propia se marcan como traspaso propio y se retiran tras 6 s.
    /// `now` nil = el reloj del libro (`clock`: en la demo, `-MiBancoDemoToday`).
    func resolvePendingMoves(now: Date? = nil) {
        guard !resolvingMoves else { return }
        let now = now ?? clock
        resolvingMoves = true
        defer { resolvingMoves = false }

        let stored = PendingMoves.all()
        var kept: [PendingMove] = []
        var states: [UUID: MoveState] = [:]
        var claimed = Set<UUID>()
        var ownTransfersToMark: [UUID] = []
        var removedExpired = false

        for move in stored {
            let resolved = moveState(move, movements: state.movements, now: now, claimed: claimed)
            switch resolved {
            case .expired:
                removedExpired = true
                doneMoveTimers[move.id]?.cancel()
                doneMoveTimers.removeValue(forKey: move.id)
            case .waiting:
                kept.append(move)
                states[move.id] = .waiting
            case .done(let movementID):
                claimed.insert(movementID)
                kept.append(move)
                states[move.id] = .done(movementID: movementID)
                if case .own = move.target,
                   let match = state.movements.first(where: { $0.id == movementID }),
                   match.ownTransfer == nil {
                    ownTransfersToMark.append(movementID)
                }
                if doneMoveTimers[move.id] == nil {
                    let moveID = move.id
                    let holdSeconds: Int = {
                        #if DEBUG
                        if DemoMode.isActive && DemoMode.demoPendingMode == "done" { return 30 }
                        #endif
                        return 6
                    }()
                    doneMoveTimers[moveID] = Task { [weak self] in
                        try? await Task.sleep(for: .seconds(holdSeconds))
                        guard !Task.isCancelled, let self else { return }
                        let anim: Animation? = UIAccessibility.isReduceMotionEnabled ? nil : Theme.Motion.quick
                        withAnimation(anim) {
                            self.removePendingMove(moveID)
                        }
                    }
                }
            }
        }

        if removedExpired {
            PendingMoves.save(kept)
        }
        // Solo si cambian: cada escritura vuelve a evaluar a quien los lee (Inicio), aunque sea lo mismo.
        if kept != pendingMoves { pendingMoves = kept }
        if states != pendingMoveStates { pendingMoveStates = states }

        for movementID in ownTransfersToMark {
            try? setOwnTransfer(true, for: movementID)
        }
    }

    /// Resumen semanal y recordatorios de suscripciones: se rehacen con cada cambio del libro (nunca en la demo).
    private func reschedule(_ next: LedgerState) {
        #if DEBUG
        if DemoMode.isActive { return }
        #endif
        Task { await AlertScheduler.reschedule(for: next) }
    }

    /// Solo desde el aviso de los intents. Si entre lo nuevo hay un movimiento que no estaba, es una llegada:
    /// se anuncia ya (Inicio desliza el carrusel hasta su banco) y el estado nuevo se publica un instante después,
    /// dentro de una animación de desaceleración, para que el saldo y el total rueden con la tarjeta ya en su sitio.
    private func reloadAfterIngest() {
        guard let next = loadNext(), next != state, next != stagedState else { return }
        let known = Set(state.movements.map(\.id))
        // Fuera de primer plano (p. ej. un atajo de Apple Pay o aviso corriendo en segundo plano o bloqueado),
        // se publica en el acto sin esperar `arrivalLead`: así iOS no suspende la app a mitad de la llegada ni
        // deja `arrivalStaged` reteniendo la recarga al volver a abrir Onyx.
        let isAppActive: Bool
        #if DEBUG
        isAppActive = DemoMode.isActive || UIApplication.shared.applicationState == .active
        #else
        isAppActive = UIApplication.shared.applicationState == .active
        #endif
        // Solo un aviso o un pago de Cartera con la app activa es una llegada animada; lo demás se publica ya.
        guard isAppActive,
              let newest = next.movements.filter({ !known.contains($0.id) && ($0.source == .notification || $0.source == .wallet) })
                  .max(by: { $0.date < $1.date }),
              abs(newest.date.timeIntervalSinceNow) < 600 else {
            publish(next)
            return
        }
        arrival = Arrival(id: newest.id, bank: newest.bank, isIncome: newest.amountCents > 0,
                          title: newest.displayTitle, amountCents: newest.amountCents)
        cancelStagedArrival()
        stagedState = next
        // Desde aquí ninguna relectura aparte se publica hasta que aterrice la llegada (ronda 1, C1).
        gate.arrivalAnnounced()
        let mine = gate.generation
        // La instantánea nueva se hace aparte mientras la tarjeta se desliza (`arrivalLead`), no en el hilo principal.
        let now = clock
        let aspsps = BankConnector.shared.cachedASPSPs
        let building = Task.detached(priority: .userInitiated) {
            LedgerSnapshot(state: next, now: now, cachedASPSPs: aspsps)
        }
        stagedBuild = building
        staged = Task { [weak self] in
            try? await Task.sleep(for: Theme.Motion.arrivalLead)
            let built = await building.value
            guard let self, !Task.isCancelled, self.gate.generation == mine else { return }
            let animation: Animation? = UIAccessibility.isReduceMotionEnabled ? nil : Theme.Motion.roll
            withAnimation(animation) {
                self.state = next
                // Una llegada cambia lo que enseña Inicio: no hace falta comparar.
                self.nextHomeVerdict = (self.homeVersion, false)
                self.snapshot = built
            }
            self.staged = nil
            self.stagedState = nil
            self.stagedBuild = nil
            let step = self.gate.arrivalLanded()
            self.reschedule(next)
            self.resolvePendingMoves()
            self.start(step)
        }
    }

    #if DEBUG
    /// Demo (`-MiBancoDemoArrival`): ingesta un pago de Apple Pay con el mismo `Ledger.ingest` que los intents,
    /// deja el estado nuevo donde `reload` lo lee y publica `ledgerDidChange`: el resto (detección de la llegada,
    /// coreografía, háptica, aviso de VoiceOver) es el código real.
    /// `income` (`-MiBancoDemoArrivalIncome`): en vez del pago, llega dinero (un aviso de «Has recibido…» de Revolut).
    func demoSimulateArrival(income: Bool = DemoMode.arrivalIsIncome) {
        var ledger = Ledger(state: state)
        let input: IngestInput = income
            ? .notification(bank: .rev, title: nil, subtitle: nil, body: "Has recibido 120,00 € de Carlos")
            : .wallet(bank: .ima, amount: "23,45", merchant: "Carrefour")
        guard case .stored = ledger.ingest(input, now: clock) else { return }
        demoIncoming = ledger.state
        // Con «almacén» de demo, el pago queda escrito en él (como el intent escribe `ledger.json`).
        if demoStore != nil { demoStore = try? JSONEncoder().encode(ledger.state) }
        NotificationCenter.default.post(name: .ledgerDidChange, object: nil)
    }

    /// Demo (`-MiBancoDemoRaceArrival`, ronda 1 C1): a los 2,6 s del montaje (acabadas las relecturas de la apertura) acaba una consulta a un banco (su relectura
    /// aparte lee el almacén SIN el pago) y 50 ms después llega un pago. Al cerrar la sonda se mira si el pago está en el
    /// libro, en la lista y con «Te quedan».
    func demoRaceArrival() {
        guard DemoMode.racesArrival, demoStore != nil else { return }
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(2_600))
            // La consulta escribe el almacén (su hora de consulta): lo que lee la relectura es distinto de lo que se ve.
            if let self, let data = self.demoStore, var synced = try? JSONDecoder().decode(LedgerState.self, from: data) {
                synced.links[.rev]?.lastAttemptAt = self.clock
                synced.links[.rev]?.lastSuccessAt = self.clock
                self.demoStore = try? JSONEncoder().encode(synced)
            }
            NotificationCenter.default.post(name: .ledgerDidSyncFromBank, object: nil)
            try? await Task.sleep(for: .milliseconds(50))
            guard let self else { return }
            self.demoSimulateArrival(income: false)
            try? await Task.sleep(for: .milliseconds(100))
            guard let id = self.arrival?.id else { return }
            PerfProbe.shared.raceCheck = { [weak self] in
                guard let self else { return "-" }
                let inLedger = self.state.movements.contains { $0.id == id }
                let inList = self.snapshot.searchIndex.contains { $0.id == id }
                let left = self.snapshot.balanceAfter[id] != nil
                return [inLedger ? "libro" : "sinLibro", inList ? "lista" : "sinLista", left ? "teQuedan" : "sinTeQuedan"]
                    .joined(separator: ",")
            }
        }
    }
    #endif

    #if DEBUG
    /// Demo (`-MiBancoDemoNewDay`, Tirones 2 punto 5): como en el iPhone al volver pasada la medianoche, la relectura
    /// empieza con el bloqueo aún puesto (`sceneWillEnterForeground`, antes de Face ID). Con `-MiBancoDemoNewDay tarde`,
    /// no: no empieza hasta el desbloqueo. Lo llama la carcasa al aparecer (nunca desde `init`: el `init` de un
    /// `@State` se evalúa dentro del cuerpo de la escena, que observaría lo que lee).
    func demoReturnOnNewDay() {
        guard DemoMode.startsWithYesterdaysSnapshot, DemoMode.value(after: "-MiBancoDemoNewDay") != "tarde" else { return }
        sceneWillEnterForeground()
    }

    /// Demo (`-MiBancoDemoOpenSync`): lo que pasa en el iPhone al desbloquear con bancos conectados. La escena vuelve a
    /// primer plano (`sceneDidBecomeActive`, como `MiBancoApp`) y, mientras Inicio se monta, dos consultas a bancos
    /// escriben el almacén fuera del hilo principal (como el actor `BankSync`) y avisan con `ledgerDidSyncFromBank`.
    func demoSimulateOpen() {
        guard DemoMode.simulatesOpenSync, demoStore != nil, !demoOpenSimulated else { return }
        demoOpenSimulated = true
        sceneDidBecomeActive()
        for delay in [0.3, 0.9] {
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(delay))
                guard let self, let data = self.demoStore else { return }
                let at = self.clock
                self.demoStore = await Task.detached(priority: .utility) {
                    guard var synced = try? JSONDecoder().decode(LedgerState.self, from: data) else { return data }
                    synced.links[.rev]?.lastAttemptAt = at
                    synced.links[.rev]?.lastSuccessAt = at
                    return (try? JSONEncoder().encode(synced)) ?? data
                }.value
                NotificationCenter.default.post(name: .ledgerDidSyncFromBank, object: nil)
            }
        }
    }
    #endif

    #if DEBUG
    /// Demo (`-MiBancoDemoCardMoment staleArrival`): se anuncia la llegada de un ingreso cuyo movimiento no se publica
    /// nunca (como un aviso que sustituye a otro sin cambiar el número de movimientos). Inicio debe dejarla caducar.
    func demoAnnounceUnpublishedArrival() {
        arrival = Arrival(id: UUID(), bank: .rev, isIncome: true, title: "Carlos", amountCents: 12_000)
    }
    #endif

    // MARK: - Cambios (todos pasan por las mutaciones de Core y reconstruyen el snapshot)

    func setBalance(_ bank: BankID, cents: Int) throws {
        try mutate { $0.setBalance(bank, cents: cents, now: Date()) }
    }

    /// Pone o corrige la cuenta remunerada: el saldo de ahora pasa a ser la base (Plan 12).
    /// Remunerada 2: con el mismo saldo que se ve (solo cambia el interés, o nada) se queda la base y sus respuestas.
    /// `shownCents`: la cifra que enseñaba la hoja; se compara con esa (ronda 2: a caballo de la medianoche).
    func setSavings(cents: Int, annualRateBasisPoints: Int?, shownCents: Int? = nil) throws {
        var newBaseline = false
        try mutate {
            newBaseline = $0.saveSavings(balanceCents: cents, annualRateBasisPoints: annualRateBasisPoints, now: clock,
                                         shownCents: shownCents)
        }
        if newBaseline { refreshRevolutForSavingsBase() }
    }

    /// Remunerada 2: respuesta a «¿Este traspaso de hoy ya estaba en el saldo que pusiste?».
    func answerSavingsTransfer(_ id: UUID, alreadyIncluded: Bool) throws {
        try mutate { $0.answerSavingsTransfer(id: id, alreadyIncluded: alreadyIncluded) }
    }

    /// Deja de seguir la cuenta remunerada.
    func removeSavings() throws {
        try mutate { $0.removeSavings() }
    }

    /// Tras poner la base, una consulta a Revolut (si está conectado): lo que traiga ya estaba en el saldo que puso el dueño
    /// (`Ledger.noteSavingsRefresh`), así una fila de solo día del mismo día no se cuenta dos veces. Si ya había una consulta
    /// en marcha, se espera a que acabe (como mucho un minuto). Solo lee: no mueve dinero.
    private func refreshRevolutForSavingsBase() {
        #if DEBUG
        if DemoMode.isActive { return }
        #endif
        guard state.links[.rev] != nil else { return }
        Task { [weak self] in
            // Ronda 4: «ya va una consulta» es CUALQUIER consulta de BankSync (también la de otro banco, o Revolut aún en cola
            // de esa pasada): se espera a que acabe y, si esa pasada no consultó ya Revolut después de poner la base, se hace
            // entonces la de Revolut, una vez. La consulta es AUTOMÁTICA con su propia cuenta
            // (`SyncPolicy.savingsBaselineTrigger`): en un banco limitado nunca gasta la de «Actualizar ahora»; sin hueco no
            // se hace y lo del día de la base se pregunta. Solo con el dueño delante.
            let trigger = SyncPolicy.savingsBaselineTrigger
            await LedgerModel.waitForBankSync()
            if self?.revolutSyncCoversSavingsBase() != true, BankSync.ownerIsPresent {
                var outcome = await BankSync.shared.refresh(trigger: trigger, only: .rev)[.rev]
                // Otra consulta arrancó justo antes (BankSync contesta «reciente» al instante): se espera a esa y se prueba
                // otra vez, en lugar de dejarlo para el reintento.
                if case .skipped(.fresh)? = outcome, await BankSync.shared.isBusy {
                    await LedgerModel.waitForBankSync()
                    if self?.revolutSyncCoversSavingsBase() != true, BankSync.ownerIsPresent {
                        outcome = await BankSync.shared.refresh(trigger: trigger, only: .rev)[.rev]
                    }
                }
                // Remunerada 2: si otra consulta de Revolut acababa de llegar al banco (120 s), se reintenta una vez cuando se
                // pueda, solo con el dueño delante. Lo que traiga una consulta tardía se pregunta.
                if case .skipped(.fresh)? = outcome, self?.revolutSyncCoversSavingsBase() != true {
                    try? await Task.sleep(for: .seconds(SyncPolicy.userPresentSpacing + 1))
                    await LedgerModel.waitForBankSync()
                    if !Task.isCancelled, BankSync.ownerIsPresent, self?.revolutSyncCoversSavingsBase() != true {
                        _ = await BankSync.shared.refresh(trigger: trigger, only: .rev)
                    }
                }
            }
            await LedgerModel.waitForBankSync()
            try? self?.mutate { ledger in
                if let syncedAt = ledger.state.links[.rev]?.lastSuccessAt { ledger.noteSavingsRefresh(syncedAt: syncedAt) }
            }
        }
    }

    /// Espera a que BankSync no tenga ninguna consulta en marcha, de ningún banco. Como mucho un minuto.
    private static func waitForBankSync() async {
        var waited = 0
        while await BankSync.shared.isBusy, waited < 60, !Task.isCancelled {
            try? await Task.sleep(for: .seconds(1))
            waited += 1
        }
    }

    /// ¿La última consulta buena de Revolut es posterior a la base de la remunerada? Lee el libro guardado, donde escribe
    /// BankSync: si una consulta que ya iba acabó después de poner la base, vale esa y no hace falta otra.
    private func revolutSyncCoversSavingsBase() -> Bool {
        guard let saved = try? writer.load(), let base = saved.savings?.baselineAt,
              let syncedAt = saved.links[.rev]?.lastSuccessAt else { return false }
        return syncedAt >= base
    }

    func deleteUnread(_ id: UUID) throws {
        try mutate { $0.removeUnread(id: id) }
    }

    func setNote(_ note: String?, for id: UUID) throws {
        try mutate { $0.setNote(note, for: id) }
    }

    func setFlaggedNotMine(_ flagged: Bool, for id: UUID) throws {
        try mutate { $0.setFlaggedNotMine(flagged, for: id) }
    }

    func setMuted(_ muted: Bool, merchant: String) throws {
        try mutate { $0.setMuted(muted, merchant: merchant) }
    }

    func deleteMovement(_ id: UUID) throws {
        try mutate { $0.deleteMovement(id: id) }
    }

    func updateAlertSettings(_ body: (inout AlertSettings) -> Void) throws {
        try mutate { $0.updateAlertSettings(body) }
    }

    func unmute(_ merchant: MutedMerchant) throws {
        try mutate { $0.setMuted(false, merchant: merchant.raw) }
    }

    /// Categoría de un pago; con `applyToMerchant` se recuerda para todo el comercio. nil devuelve la que decide la app.
    func setCategory(_ category: SpendingCategory?, for id: UUID, applyToMerchant: Bool) throws {
        try mutateAside(tag: .category(id)) { $0.setCategory(category, for: id, applyToMerchant: applyToMerchant) }
    }

    /// «Volver a la categoría automática» (ver `Ledger.resetCategoryToAutomatic`).
    func resetCategory(for id: UUID) throws {
        try mutateAside(tag: .category(id)) { $0.resetCategoryToAutomatic(for: id) }
    }

    /// true si la categoría del pago la eligió el dueño (en el pago o para su comercio).
    func hasChosenCategory(_ id: UUID) -> Bool {
        Ledger(state: state).hasChosenCategory(id)
    }

    /// true si el pago tiene categoría elegida en él mismo (no solo la de su comercio).
    func hasOwnCategory(_ id: UUID) -> Bool {
        Ledger(state: state).hasOwnCategory(id)
    }

    /// true = traspaso entre tus cuentas; false = no lo es (aunque lo parezca); nil = que lo decida la app.
    func setOwnTransfer(_ value: Bool?, for id: UUID) throws {
        try mutateAside(tag: .ownTransfer(id)) { $0.setOwnTransfer(value, for: id) }
    }

    func setMonthlyBudget(_ cents: Int?, draft: String = "") throws {
        try mutateAside(tag: .budget(.month, draft: draft)) { $0.setMonthlyBudget(cents) }
    }

    func setSubscriptionDismissed(_ dismissed: Bool, id: String) throws {
        try mutate { $0.setSubscriptionDismissed(dismissed, id: id) }
    }

    func setBudget(_ cents: Int?, for category: SpendingCategory, draft: String = "") throws {
        try mutateAside(tag: .budget(.category(category), draft: draft)) { $0.setBudget(cents, for: category) }
    }

    func previewImport(_ data: Data, bank: BankID, now: Date? = nil) throws -> ImportPreview {
        let now = now ?? clock
        let cal = DateText.madridCalendar
        let statement = try parseStatement(data, expected: bank, now: now, calendar: cal)
        let report = Ledger(state: state).previewImport(statement, now: now, calendar: cal)
        let trRows: [TradeRepublicRow]
        let trInvestmentsFailed: Bool
        if bank == .tr {
            let rawTable = try? CSVTable.parse(data)
            let table: CSVTable? = {
                if let rawTable, StatementFormat.detect(rawTable) == .tradeRepublic { return rawTable }
                if let skipped = try? CSVTable.parseSkippingPreamble(data, matching: {
                    StatementFormat.detect(CSVTable(headers: $0, rows: [])) == .tradeRepublic
                }) { return skipped }
                return rawTable
            }()
            if let table, let rows = try? parseTradeRepublicExport(table, calendar: cal) {
                trRows = rows
                trInvestmentsFailed = false
            } else {
                trRows = []
                trInvestmentsFailed = true
            }
        } else {
            trRows = []
            trInvestmentsFailed = false
        }
        return ImportPreview(
            statement: statement,
            report: report,
            tradeRepublicRows: trRows,
            tradeRepublicInvestmentsFailed: trInvestmentsFailed
        )
    }

    @discardableResult
    func applyImport(_ preview: ImportPreview, now: Date? = nil) throws -> ReconcileReport {
        let now = now ?? clock
        let cal = DateText.madridCalendar
        #if DEBUG
        if DemoMode.isActive {
            var ledger = Ledger(state: state)
            let report = ledger.importStatement(preview.statement, now: now, calendar: cal)
            publish(ledger.state)
            return report
        }
        #endif
        let report = try writer.update { ledger -> ReconcileReport in
            ledger.importStatement(preview.statement, now: now, calendar: cal)
        }
        reload()
        return report
    }

    /// Restaura una copia: antes guarda lo actual como `ledger-antes-de-restaurar.json`, las dos cosas dentro de una sola
    /// actualización coordinada. Si esa copia falla no se restaura nada y lanza `RestoreError.safetyCopyFailed`.
    func restore(_ file: BackupFile) throws {
        #if DEBUG
        if DemoMode.isActive {
            // Las mismas reglas que en disco (`Ledger.restore`: las conexiones con bancos no salen de la copia).
            var ledger = Ledger(state: state)
            ledger.restore(file.ledger)
            publish(ledger.state)
            restoreCount += 1
            return
        }
        #endif
        writer.drain()
        try store.restoreKeepingCopy(file.ledger, copyName: Self.safetyCopyName)
        // Se publica lo que quedó en disco aunque coincida con lo anterior: así se rehacen siempre el snapshot y los
        // recordatorios (`reschedule`) con los datos restaurados.
        let reloaded: LedgerState
        do { reloaded = try writer.load() } catch { throw RestoreError.reloadFailed }
        publish(reloaded)
        restoreCount += 1
    }

    /// Nombre de la copia que se guarda antes de cada restauración.
    static let safetyCopyName = "ledger-antes-de-restaurar.json"

    /// Sube con cada restauración: Ajustes relee la copia previa.
    private(set) var restoreCount = 0

    /// La copia guardada antes de la última restauración, lista para "Volver a lo de antes" (nil si no hay).
    func previousPreview(portfolioSafetyCopy: Portfolio? = nil) -> RestorePreview? {
        #if DEBUG
        if DemoMode.isActive {
            guard DemoMode.scrollsToBackup else { return nil }
            let demo = DemoMode.demoPreviousPreview(currentCount: state.movements.count)
            return RestorePreview(
                file: BackupFile(exportedAt: demo.file.exportedAt, ledger: demo.file.ledger, portfolio: portfolioSafetyCopy),
                currentCount: demo.currentCount,
                isPrevious: true
            )
        }
        #endif
        guard let info = store.copyInfo(named: Self.safetyCopyName) else { return nil }
        return RestorePreview(file: BackupFile(exportedAt: info.date, ledger: info.state, portfolio: portfolioSafetyCopy),
                              currentCount: state.movements.count, isPrevious: true)
    }

    func movement(_ id: UUID) -> Movement? {
        state.movements.first { $0.id == id }
    }

    /// En la demo, los cambios se quedan en memoria (las capturas nunca escriben en el almacén).
    /// Tirones 2 (punto 4): el cambio se publica con `publishEdit` (lo que se ve, en el acto; la instantánea entera,
    /// aparte). Lo que se guardó es lo que devuelve `store.update`: ya no se vuelve a leer y decodificar `ledger.json`
    /// en el hilo principal para saberlo (`reload()` hacía eso mismo).
    private func mutate(_ body: (inout Ledger) -> Void) throws {
        #if DEBUG
        if DemoMode.isActive {
            let before = state
            var ledger = Ledger(state: state)
            body(&ledger)
            publishEdit(ledger.state)
            if DemoMode.timesStore { timeRealStore(before: before, body) }
            return
        }
        #endif
        let saved = try writer.update { ledger -> LedgerState in
            body(&ledger)
            return ledger.state
        }
        if !startupLoadSucceeded { noteFirstSuccessfulLoad(saved) }
        if saved != state || !Calendar.current.isDate(snapshot.day, inSameDayAs: clock) {
            publishEdit(saved)
        } else {
            resolvePendingMoves()
        }
    }

    /// Tirones 2, ronda 2 (punto 5): los cambios del dueño de las pantallas (categoría, traspaso, presupuestos) se ven en
    /// el acto, como siempre (`publishEdit`, en el mismo fotograma), y se ESCRIBEN aparte: la cola en serie lee
    /// `ledger.json`, aplica el MISMO cambio una sola vez sobre lo que haya guardado (si la extensión de avisos escribió
    /// entre medias, lo guardado lleva las dos cosas) y lo escribe. Al acabar la escritura del último cambio pedido, si lo
    /// guardado no es lo que se ve (escribió la extensión), se relee por la puerta (`ReloadGate`): nunca se publica nada
    /// más viejo que lo que se ve. Si la escritura falla, se vuelve a lo guardado y sube `asideSaveFailures`.
    /// Antes, `store.update` (leer, decodificar, codificar y escribir el libro entero) iba en el hilo principal.
    private func mutateAside(tag: AsideEditTag, _ body: @escaping @Sendable (inout Ledger) -> Void) throws {
        #if DEBUG
        if DemoMode.isActive {
            let before = state
            var ledger = Ledger(state: state)
            body(&ledger)
            publishEdit(ledger.state)
            if DemoMode.timesStore {
                // Antes (en el hilo principal) y ahora (aparte), con el mismo cambio, cada uno en su fichero.
                timeRealStore(before: before, body)
                timeRealStoreAside(before: before, body)
            }
            return
        }
        #endif
        // Sin una lectura buena del libro (U56) no hay nada en memoria sobre lo que adelantar: como siempre.
        guard startupLoadSucceeded else { return try mutate(body) }
        var ledger = Ledger(state: state)
        body(&ledger)
        // C-1 y C-2: la escritura se encola (con tarea de segundo plano) ANTES de `publishEdit`, así cualquier
        // `writer.load()` que lance `start(step)` ve ya este cambio en la cola serie y nunca lee el disco viejo bajo
        // la generación nueva; y si el dueño sale o bloquea justo al guardar, iOS mantiene el proceso hasta escribir.
        let ticket = landing.submit()
        beginAsideWriteTask(ticket: ticket)
        writer.enqueue(body) { result in
            Task { @MainActor [weak self] in self?.asideWriteFinished(ticket, tag: tag, result) }
        }
        publishEdit(ledger.state)
    }

    private func beginAsideWriteTask(ticket: Int) {
        let id = UIApplication.shared.beginBackgroundTask(withName: "libro.escritura.\(ticket)") { [weak self] in
            // N-1: UIKit exige cerrar la tarea síncronamente antes de volver del cierre de expiración (hilo principal).
            self?.endAsideWriteTask(ticket: ticket)
        }
        if id != .invalid { asideWriteTasks[ticket] = id }
    }

    private func endAsideWriteTask(ticket: Int) {
        guard let id = asideWriteTasks.removeValue(forKey: ticket), id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
    }

    /// C-2: al pasar a segundo plano, mantiene vivo el proceso en una cola aparte hasta drenar las escrituras pendientes.
    func flushPendingWritesForBackground() {
        // Si una llegada estaba esperando `arrivalLead` al pasar a fondo, se publica ya para no dejar el saldo atrás.
        if let pending = stagedState { publish(pending) }
        guard landing.hasPending, backgroundDrainTaskID == .invalid else { return }
        let id = UIApplication.shared.beginBackgroundTask(withName: "libro.escritura.fondo") { [weak self] in
            self?.endBackgroundDrainTask(expected: nil)
        }
        guard id != .invalid else { return }
        backgroundDrainTaskID = id
        let writer = self.writer
        Task { [weak self] in
            await Task.detached(priority: .userInitiated) {
                writer.drain()
            }.value
            self?.endBackgroundDrainTask(expected: id)
        }
    }

    private func endBackgroundDrainTask(expected: UIBackgroundTaskIdentifier?) {
        guard backgroundDrainTaskID != .invalid else { return }
        if let expected, backgroundDrainTaskID != expected { return }
        let id = backgroundDrainTaskID
        backgroundDrainTaskID = .invalid
        UIApplication.shared.endBackgroundTask(id)
    }

    /// Terminó una escritura aparte. Solo cuenta la del último cambio pedido (las anteriores van dentro de esa).
    private func asideWriteFinished(_ ticket: Int, tag: AsideEditTag, _ result: Result<LedgerState, Error>) {
        endAsideWriteTask(ticket: ticket)
        switch result {
        case .success(let saved):
            guard landing.finish(ticket) else { return }
            if saved != state { requestReload(ReloadRequest(scene: true)) }
        case .failure:
            asideSaveFailures += 1
            if case .budget(let scope, let draft) = tag {
                budgetDrafts[scope] = draft
            }
            lastAsideSaveFailure = AsideSaveFailure(id: asideSaveFailures, tag: tag)
            // Lo que se ve lleva un cambio que no se guardó: se vuelve a lo guardado.
            guard landing.finish(ticket) || !landing.hasPending else { return }
            requestReload(ReloadRequest(scene: true))
        }
    }

    /// Tirones 2 (punto 4): un cambio del dueño (categoría, nota, «No es mío», traspaso, silenciar, borrar, presupuestos,
    /// avisos, suscripciones, saldos, remunerada) se ve EN EL ACTO y su instantánea entera se rehace fuera del hilo
    /// principal. En el mismo pase que el estado se publica lo que se ve del cambio (`LedgerSnapshot.patchedForEdit`:
    /// la categoría del pago, sus filas, el interruptor tocado), así la fila y la hoja cambian en el mismo fotograma que
    /// el toque; la instantánea entera (totales, Gasto, presupuestos) llega un instante después, por la puerta: solo si
    /// nada más nuevo se ha publicado entre medias (`ReloadGate.editBuildLands`). Antes, `publish` la rehacía entera en el
    /// hilo principal con cada cambio.
    private func publishEdit(_ next: LedgerState) {
        let previous = state
        let (step, token) = gate.editPublished()
        cancelStagedArrival()
        editBuild?.cancel()
        #if DEBUG
        if demoStore != nil { demoStore = try? JSONEncoder().encode(next) }
        let patchStart = CACurrentMediaTime()
        #endif
        let now = clock
        state = next
        let patch = snapshot.patchedForEdit(from: previous, to: next, now: now)
        snapshot = patch.snapshot
        #if DEBUG
        let patchMs = (CACurrentMediaTime() - patchStart) * 1_000
        PerfProbe.shared.journeyMark("cambio")
        #endif
        reschedule(next)
        resolvePendingMoves()
        // M-4: si `resolvePendingMoves()` publicó otro cambio encima, esta instantánea ya nació caducada.
        guard gate.editBuildLands(token) else {
            start(step)
            return
        }
        let aspsps = BankConnector.shared.cachedASPSPs
        let home = homeBaseline
        editBuild = Task { [weak self] in
            #if DEBUG
            let buildStart = CACurrentMediaTime()
            #endif
            let (built, sameForHome, differences) = await Task.detached(priority: .userInitiated) {
                () -> (LedgerSnapshot, Bool, [String]) in
                let built = LedgerSnapshot(state: next, now: now, cachedASPSPs: aspsps)
                // Si es la misma para Inicio que la que ve, aquí aparte (no en el hilo principal).
                let sameForHome = built.sameForHome(as: home.snapshot)
                // Demo: lo adelantado frente a la instantánea entera, aquí aparte (no ocupa el hilo principal).
                #if DEBUG
                return (built, sameForHome, patch.snapshot.patchDifferences(from: built, claims: patch.claims))
                #else
                return (built, sameForHome, [])
                #endif
            }.value
            guard let self, !Task.isCancelled, self.gate.editBuildLands(token) else { return }
            #if DEBUG
            PerfProbe.shared.notePatch(differences)
            PerfProbe.shared.journeyMark("entera")
            let landStart = CACurrentMediaTime()
            #else
            _ = differences
            #endif
            self.nextHomeVerdict = (home.version, sameForHome)
            self.snapshot = built
            self.editBuild = nil
            let after = self.gate.editBuildLanded()
            #if DEBUG
            PerfProbe.shared.recordBuild(mainMs: patchMs + (CACurrentMediaTime() - landStart) * 1_000,
                                         totalMs: (CACurrentMediaTime() - buildStart) * 1_000, kind: "cambio")
            #endif
            self.start(after)
        }
        start(step)
    }
}

#if DEBUG
/// Cuándo empezó la escritura medida (en la cola de la medida).
private final class StoreTimingBox: @unchecked Sendable {
    private let lock = NSLock()
    private var at: CFTimeInterval?

    func mark() {
        lock.lock()
        at = CACurrentMediaTime()
        lock.unlock()
    }

    func msSinceMark() -> Double {
        lock.lock()
        defer { lock.unlock() }
        return at.map { (CACurrentMediaTime() - $0) * 1_000 } ?? -1
    }
}
#endif

/// El resultado de una relectura hecha fuera del hilo principal.
private struct BackgroundReload: Sendable {
    let id = UUID()
    var request: ReloadRequest
    var loaded: LedgerState?
    var changed: Bool
    var snapshot: LedgerSnapshot?
    var sameSnapshot = false
    /// Si la instantánea es la misma para Inicio que la que veía (y con qué `homeVersion` se comparó).
    var homeVerdict: (version: Int, same: Bool)?
    var buildMs: Double?
}
