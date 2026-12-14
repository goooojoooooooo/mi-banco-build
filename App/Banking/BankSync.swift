import Foundation
import MiBancoCore
import Observation
import Security
import UIKit
import UserNotifications

extension Notification.Name {
    /// Un banco actualizó el libro. Distinta de `ledgerDidChange` (avisos e intents): esa puede traer una "llegada"
    /// animada en Inicio; esta nunca.
    static let ledgerDidSyncFromBank = Notification.Name("com.mibanco.ledgerDidSyncFromBank")
}

/// Estado para la pantalla de bancos y el diagnóstico de Ajustes. Este código no presenta nada.
@MainActor @Observable
final class BankSyncStatus {
    static let shared = BankSyncStatus()
    private(set) var running: Set<BankID> = []
    private(set) var lastOutcome: [BankID: SyncOutcome] = [:]
    /// Solo los NOMBRES de las cabeceras PSU requeridas según `GET /aspsps` (diagnóstico seguro en Ajustes).
    private(set) var requiredPSUHeaders: [BankID: [String]] = [:]

    fileprivate func begin(_ bank: BankID) { running.insert(bank) }
    fileprivate func end(_ bank: BankID, _ outcome: SyncOutcome?) {
        running.remove(bank)
        if let outcome { lastOutcome[bank] = outcome }
    }

    func updateRequiredPSUHeaders(_ bank: BankID, _ headers: [String]?) {
        if let headers {
            requiredPSUHeaders[bank] = headers
        } else {
            requiredPSUHeaders.removeValue(forKey: bank)
        }
    }

    func clearRequiredPSUHeaders() {
        requiredPSUHeaders = [:]
        presenceRefused = []
    }

    /// Bancos que no aceptaron como «dueño delante» lo que enviamos (422 o 429 con cabeceras): van por el cupo.
    private(set) var presenceRefused: Set<BankID> = []

    func setPresenceRefused(_ bank: BankID, _ refused: Bool) {
        if refused { presenceRefused.insert(bank) } else { presenceRefused.remove(bank) }
    }

    /// Cómo se pone al día este banco al abrir la app (decide Core con lo que el iPhone puede enviar sin preguntar a nadie).
    func openMode(for bank: BankID) -> BankOpenRefreshMode {
        bankOpenRefreshMode(
            required: requiredPSUHeaders[bank], available: BankSync.localPSUHeaders(),
            presenceRefused: presenceRefused.contains(bank))
    }

    /// Lee del Llavero (y respaldo de la lista en memoria) únicamente los nombres de cabeceras PSU requeridas.
    func reloadRequiredPSUHeaders(cachedASPSPs: [EBASPSP]? = nil) {
        #if DEBUG
        if DemoMode.isActive { return }
        #endif
        var next: [BankID: [String]] = [:]
        var refused: Set<BankID> = []
        for bank in BankID.allCases {
            if let session = (try? KeychainVault.codable(StoredSession.self, for: KeychainVault.session(for: bank))) ?? nil {
                if session.isPresenceRefused(now: Date()) { refused.insert(bank) }
                if let req = session.requiredPSUHeaders {
                    next[bank] = req
                } else if let list = cachedASPSPs,
                          let matched = findASPSP(name: session.aspspName, country: session.aspspCountry, bank: bank, in: list) {
                    next[bank] = matched.requiredPSUHeaders ?? []
                }
            }
        }
        requiredPSUHeaders = next
        presenceRefused = refused
    }
}

/// Consulta los bancos conectados (movimientos y saldo) y lo concilia en el libro. Solo lectura.
/// Una sola consulta a la vez en toda la app (al abrir, en segundo plano, a mano o tras conectar): una segunda llamada
/// mientras hay una en marcha no arranca otra; si era "tras conectar", queda apuntada y se hace al terminar la actual.
/// Las decisiones (qué bancos, cuándo, el problema de un fallo) son de Core; aquí solo se ejecutan.
/// Nunca publica avisos: no usa ningún tipo que publique notificaciones (solo quita un «por revisar» ya resuelto).
actor BankSync {
    static let shared = BankSync()

    private var running = false
    private var queuedAfterConnect: [BankID: Bool] = [:]
    private var runningTrigger: SyncTrigger?
    private var queuedOpen = false
    /// m5: el `GET /aspsps` del diagnóstico de Ajustes se intenta una sola vez por ejecución de la app.
    private var prefetchTried = false
    nonisolated static var isEnabled: Bool {
        #if DEBUG
        if DemoMode.isActive { return false }
        #endif
        return BankingCredentials.cachedIsReady
    }

    /// Cabeceras PSU construidas solo con datos locales no identificativos del iPhone (sin modelo de hardware,
    /// sin UDID, sin nombre del teléfono y sin consultar ningún servicio externo).
    nonisolated static func localPSUHeaders() -> [String: String] {
        let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let osVersion = os.patchVersion > 0
            ? "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
            : "\(os.majorVersion).\(os.minorVersion)"
        return buildLocalPSUHeaders(
            appName: AppIdentity.displayName,
            appVersion: appVersion,
            osVersion: osVersion,
            preferredLanguage: Locale.preferredLanguages.first
        )
    }

    /// Al abrir la app: solo si ya se superó el bloqueo y está de verdad en primer plano EN ESTE MOMENTO
    /// (se lee el estado vivo, no el de cuando se pidió).
    /// Saldo 2: la fase de escena de SwiftUI y `applicationState` no cambian en el mismo instante (arranque en frío, vuelta
    /// del Face ID): si aún no está `.active`, se espera un poco (hasta 3 s) en vez de perder la consulta. Si la app se va
    /// a segundo plano mientras tanto, no se hace.
    /// Ronda 1 (m1): en cada vuelta de la espera se vuelve a mirar también el bloqueo.
    @MainActor
    static func refreshOnOpen(isUnlocked: Bool) {
        isUnlockedNow = isUnlocked
        guard isUnlocked else { return }
        Task { @MainActor in
            var waited = 0
            while !BankSync.ownerIsPresent {
                guard BankSync.isUnlockedNow, UIApplication.shared.applicationState == .inactive, waited < 12,
                      !Task.isCancelled else {
                    return
                }
                try? await Task.sleep(for: .milliseconds(250))
                waited += 1
            }
            _ = await BankSync.shared.refresh(trigger: .appOpen, isUnlocked: true)
        }
    }

    /// Lo último que dijo la carcasa sobre el bloqueo (`MiBancoApp` lo pone al cambiar). Sin bloqueo activado, `true`.
    @MainActor static var isUnlockedNow = false

    /// El dueño está delante AHORA: app en primer plano y bloqueo superado.
    @MainActor static var ownerIsPresent: Bool {
        isUnlockedNow && UIApplication.shared.applicationState == .active
    }

    /// La carcasa avisa de que se ha puesto el bloqueo o la app se va a segundo plano: fuera la apertura apuntada.
    @MainActor
    static func ownerLeft() {
        isUnlockedNow = false
        Task { await BankSync.shared.dropQueuedOpen() }
    }

    func dropQueuedOpen() { queuedOpen = false }

    /// Integración ronda 2 (N2): entrega lo apuntado que la tarea en marcha ya no va a hacer a una tarea nueva (sin la
    /// cancelación de la consulta del aviso). Primero los «tras conectar», luego la apertura; si al llegar hay otra
    /// consulta en marcha, `refresh` lo vuelve a apuntar en ella.
    private func handOverQueued() {
        let afterConnect = queuedAfterConnect.sorted { $0.key.rawValue < $1.key.rawValue }
        let open = queuedOpen
        queuedAfterConnect = [:]
        queuedOpen = false
        guard !afterConnect.isEmpty || open else { return }
        Task {
            for (bank, unlocked) in afterConnect {
                _ = await self.refresh(trigger: .afterConnect, only: bank, isUnlocked: unlocked)
            }
            if open, await MainActor.run(body: { BankSync.ownerIsPresent }) {
                _ = await self.refresh(trigger: .appOpen, isUnlocked: true)
            }
        }
    }

    /// Remunerada 2 ronda 4: hay una consulta en marcha, de cualquier banco (quien la necesite después espera a que acabe).
    var isBusy: Bool { running }

    /// Un banco se conectó, renovó o desconectó: se rehacen los avisos de caducidad y, si sigue conectado, se consulta.
    func linkDidChange(_ bank: BankID?, isUnlocked: Bool = true) async {
        await rescheduleReminders()
        guard let bank else { return }
        _ = await refresh(trigger: .afterConnect, only: bank, isUnlocked: isUnlocked)
    }

    func refresh(trigger: SyncTrigger, only bank: BankID? = nil, isUnlocked: Bool = true) async -> [BankID: SyncOutcome] {
        #if DEBUG
        IdleWarmup.noteSideEffect(.refresh)
        #endif
        await BankingCredentials.ensureReadyFlagWarmed()
        guard Self.isEnabled else { return [:] }
        let banks = bank.map { [$0] } ?? BankID.allCases
        // Integración ronda 1: la consulta de un aviso va con tope de tiempo y puede cancelarse; una apertura o un «tras
        // conectar» que llegan mientras tanto no se apuntan dentro de ella (se perderían con el corte): esperan a que
        // termine (como mucho 30 s) y se hacen en su propia tarea.
        if running, runningTrigger == .notice, trigger == .appOpen || trigger == .afterConnect {
            var waited = 0
            while running, waited < 120, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                waited += 1
            }
        }
        if running {
            if trigger == .afterConnect {
                for b in banks { queuedAfterConnect[b] = (queuedAfterConnect[b] ?? false) || isUnlocked }
            }
            // Saldo 2: abrir la app mientras va una consulta de segundo plano (o tras conectar) no se pierde: se hace
            // al terminar esa, ya con el dueño delante. Dos aperturas seguidas no se apuntan (la segunda no aportaría).
            if trigger == .appOpen, isUnlocked, bank == nil, runningTrigger != .appOpen, runningTrigger != .manual {
                queuedOpen = true
            }
            return Dictionary(uniqueKeysWithValues: banks.map { ($0, SyncOutcome.skipped(.fresh)) })
        }
        running = true
        runningTrigger = trigger
        defer {
            running = false
            runningTrigger = nil
        }

        var results = await runBanks(banks, trigger: trigger, isUnlocked: isUnlocked)
        // Lo que pidieron "tras conectar" mientras tanto, ya sin nadie más en marcha.
        // Uno a uno: si esta tarea se cancela, lo que queda sigue apuntado y se entrega al final (abajo).
        while !Task.isCancelled, let next = queuedAfterConnect.sorted(by: { $0.key.rawValue < $1.key.rawValue }).first {
            queuedAfterConnect[next.key] = nil
            results.merge(await runBanks([next.key], trigger: .afterConnect, isUnlocked: next.value)) { _, new in new }
        }
        // La apertura que llegó mientras tanto: una sola (`queuedOpen` es un sí o no) y solo si el dueño sigue delante
        // (primer plano y sin bloqueo); si se fue, `ownerLeft` la quitó y `runBanks` lo vuelve a comprobar.
        if queuedOpen, !Task.isCancelled {
            queuedOpen = false
            runningTrigger = .appOpen
            results.merge(await runBanks(BankID.allCases, trigger: .appOpen, isUnlocked: true)) { _, new in new }
        }
        await rescheduleReminders()
        // Integración ronda 2 (N2): lo que siga apuntado (esta tarea era la consulta de un aviso y saltó su tope de 20 s,
        // o llegó durante la última espera) nunca se pierde: va a una tarea nueva, que no es la cancelada. Se hace tras
        // el último `await`, así nada puede apuntarse entre esta entrega y el final. La apertura vuelve a exigir al dueño
        // delante (primer plano y sin bloqueo) en `runBanks`; «tras conectar» conserva su `isUnlocked`.
        handOverQueued()
        return results
    }

    /// Para el diagnóstico de Ajustes: si algún banco conectado todavía no tiene `requiredPSUHeaders` leído
    /// (sesión guardada antes de L1), consulta `GET /aspsps` una sola vez y guarda los nombres requeridos.
    func prefetchMissingRequiredPSUHeaders() async {
        await BankingCredentials.ensureReadyFlagWarmed()
        guard Self.isEnabled, !prefetchTried else { return }
        prefetchTried = true
        let links = (try? SharedStore.make().load().links) ?? [:]
        var aspspCache: [String: [EBASPSP]] = [:]
        for bank in BankID.allCases where links[bank] != nil {
            if Task.isCancelled { break }
            guard let session = (try? KeychainVault.codable(StoredSession.self, for: KeychainVault.session(for: bank))) ?? nil else {
                continue
            }
            if let existing = session.requiredPSUHeaders {
                await BankSyncStatus.shared.updateRequiredPSUHeaders(bank, existing)
                continue
            }
            _ = await fetchAndStoreRequiredPSUHeaders(for: bank, session: session, aspspCache: &aspspCache, forceNetwork: false)
        }
    }

    // MARK: - Interno

    private func runBanks(_ banks: [BankID], trigger: SyncTrigger, isUnlocked: Bool) async -> [BankID: SyncOutcome] {
        let store = SharedStore.make()
        var results: [BankID: SyncOutcome] = [:]
        let loaded = (try? store.load()) ?? LedgerState()
        var links = loaded.links
        let calendar = bankingCalendar
        // La hora del iPhone: con ella empieza el día de los bancos limitados (05:00) y la franja del segundo plano.
        let local = Calendar.autoupdatingCurrent

        // Ronda 1 (I3): una apertura (también la apuntada) solo consulta con el dueño delante AHORA; nada de red antes.
        if trigger == .appOpen, !(await MainActor.run { BankSync.ownerIsPresent }) { return [:] }

        // En segundo plano y por un aviso (Integración: el dueño no está delante) NUNCA se construyen ni se envían
        // cabeceras PSU; con usuario presente, solo en primer plano y con el bloqueo superado.
        let availablePSU: [String: String]
        if trigger == .background || trigger == .notice {
            availablePSU = [:]
        } else {
            let active = await MainActor.run { UIApplication.shared.applicationState == .active }
            availablePSU = (active && isUnlocked) ? Self.localPSUHeaders() : [:]
        }

        var aspspCache: [String: [EBASPSP]] = [:]
        var psuByBank: [BankID: [String: String]] = [:]
        if !availablePSU.isEmpty {
            let now = Date()
            for bank in banks {
                if Task.isCancelled { break }
                guard let link = links[bank] else { continue }
                let blockedEarly = now >= link.consentValidUntil
                    || link.problem == .consentExpired
                    || link.problem == .keyRejected
                    || (link.backoffUntil.map { $0 > now } ?? false)
                guard !blockedEarly else { continue }
                if let resolved = await resolvePSUHeaders(
                    for: bank, trigger: trigger, availablePSU: availablePSU, aspspCache: &aspspCache) {
                    psuByBank[bank] = resolved
                }
            }
        }
        let hasPSUByBank = Dictionary(uniqueKeysWithValues: banks.map { ($0, psuByBank[$0] != nil) })
        // Integración ronda 1: sin el dueño (aviso, segundo plano), ¿acepta el banco su presencia cuando abre la app? Sus
        // aperturas no gastan del cupo y lo de sin el dueño se reparte distinto (`SyncPolicy`). Las consultas siguen
        // saliendo sin cabeceras.
        var presenceAccepted: [BankID: Bool] = [:]
        if trigger == .notice || trigger == .background {
            let available = Self.localPSUHeaders()
            for bank in banks where links[bank] != nil {
                guard let session = (try? KeychainVault.codable(StoredSession.self, for: KeychainVault.session(for: bank))) ?? nil
                else { continue }
                presenceAccepted[bank] = bankOpenRefreshMode(
                    required: session.requiredPSUHeaders, available: available,
                    presenceRefused: session.isPresenceRefused(now: Date())) == .onOpen
            }
        }

        let plans = banksToFetch(
            links: links.filter { banks.contains($0.key) }, trigger: trigger, now: Date(), calendar: calendar, localCalendar: local,
            oldestPending: oldestPending(in: loaded, calendar: calendar),
            hasPSUHeaders: hasPSUByBank, presenceAccepted: presenceAccepted)
        let planned = Dictionary(uniqueKeysWithValues: plans.map { ($0.bank, $0) })

        for bank in banks {
            if Task.isCancelled { break }
            let bankPSU = psuByBank[bank]
            // Un banco que falla nunca frena a los demás: cada uno devuelve su propio resultado.
            guard planned[bank] != nil else {
                if case let .skip(reason) = SyncPolicy.decide(
                    links[bank], trigger: trigger, now: Date(), calendar: calendar, localCalendar: local,
                    hasPSUHeaders: bankPSU != nil, presenceAccepted: presenceAccepted[bank] ?? false) {
                    results[bank] = .skipped(reason)
                }
                continue
            }
            // El libro puede haber cambiado mientras iban los bancos anteriores: se decide otra vez con lo vivo.
            let live = (try? store.load()) ?? loaded
            links = live.links
            let decision = SyncPolicy.decide(
                links[bank], trigger: trigger, now: Date(), calendar: calendar, localCalendar: local,
                oldestPending: Ledger(state: live).oldestPendingBankRow(bank, now: Date(), calendar: calendar),
                hasPSUHeaders: bankPSU != nil, presenceAccepted: presenceAccepted[bank] ?? false)
            guard case let .fetch(dateFrom, strategy) = decision else {
                if case let .skip(reason) = decision { results[bank] = .skipped(reason) }
                continue
            }
            await BankSyncStatus.shared.begin(bank)
            let outcome = await sync(
                bank, trigger: trigger, dateFrom: dateFrom, strategy: strategy,
                psuHeaders: bankPSU, availablePSU: availablePSU, store: store, calendar: calendar)
            await BankSyncStatus.shared.end(bank, outcome)
            if let outcome { results[bank] = outcome }
        }
        return results
    }

    private func resolvePSUHeaders(
        for bank: BankID,
        trigger: SyncTrigger,
        availablePSU: [String: String],
        aspspCache: inout [String: [EBASPSP]]
    ) async -> [String: String]? {
        guard trigger != .background, trigger != .notice, !availablePSU.isEmpty else { return nil }
        guard let session = (try? KeychainVault.codable(StoredSession.self, for: KeychainVault.session(for: bank))) ?? nil else {
            return nil
        }
        guard !session.isPresenceRefused(now: Date()) else { return nil }
        let required: [String]?
        if let stored = session.requiredPSUHeaders {
            required = stored
            await BankSyncStatus.shared.updateRequiredPSUHeaders(bank, stored)
        } else {
            required = await fetchAndStoreRequiredPSUHeaders(
                for: bank, session: session, aspspCache: &aspspCache, forceNetwork: false)
        }
        // Si no se han podido confirmar las cabeceras requeridas del banco, no arriesgamos un 422: seguimos sin PSU.
        guard let required else { return nil }
        return psuHeaders(for: trigger, required: required, available: availablePSU)
    }

    private func fetchAndStoreRequiredPSUHeaders(
        for bank: BankID,
        session: StoredSession,
        aspspCache: inout [String: [EBASPSP]],
        forceNetwork: Bool,
        persist: Bool = true
    ) async -> [String]? {
        let countryKey = session.aspspCountry.uppercased()
        var list: [EBASPSP]?
        if !forceNetwork {
            if let inRun = aspspCache[countryKey] {
                list = inRun
            } else if countryKey == BankingConstants.country.uppercased(),
                      let cached = await MainActor.run(body: { BankConnector.shared.cachedASPSPs }) {
                list = cached
                aspspCache[countryKey] = cached
            }
        }
        if list == nil {
            guard let client = try? BankingCredentials.client(),
                  let fetched = try? await client.aspsps(country: session.aspspCountry) else {
                return nil
            }
            list = fetched
            aspspCache[countryKey] = fetched
            if countryKey == BankingConstants.country.uppercased() {
                await BankConnector.shared.cacheASPSPs(fetched)
            }
        }
        guard let list,
              let matched = findASPSP(name: session.aspspName, country: session.aspspCountry, bank: bank, in: list) else {
            return nil
        }
        let resolved = matched.requiredPSUHeaders ?? []
        if persist {
            await updateStoredSession(bank, expectedSessionID: session.sessionID) { $0.requiredPSUHeaders = resolved }
        }
        await BankSyncStatus.shared.updateRequiredPSUHeaders(bank, resolved)
        return resolved
    }

    /// Cambia la sesión guardada en el Llavero (mismo elemento, campos opcionales) solo si sigue siendo la misma sesión.
    /// m3/n1: la lectura, la comparación y la escritura van juntas en el `MainActor`, donde también escribe
    /// `BankConnector` al (re)conectar: una reconexión no puede colarse en medio y quedar pisada por la sesión vieja.
    /// Devuelve la sesión ya cambiada, o `nil` si no se tocó (otra sesión o sin sesión).
    @discardableResult
    private func updateStoredSession(
        _ bank: BankID, expectedSessionID: String, _ change: @escaping @Sendable (inout StoredSession) -> Void
    ) async -> StoredSession? {
        await MainActor.run {
            let item = KeychainVault.session(for: bank)
            guard var current = (try? KeychainVault.codable(StoredSession.self, for: item)) ?? nil,
                  current.sessionID == expectedSessionID else { return nil }
            change(&current)
            guard (try? KeychainVault.setCodable(current, for: item)) != nil else { return nil }
            return current
        }
    }

    /// Anota en la sesión del Llavero un 429 del banco recibido con cabeceras PSU (`StoredSession.recordingPSURateLimit`):
    /// al segundo en 24 h el banco pasa a limitado 7 días. El estado en memoria solo cambia si la sesión era la misma (m6).
    private func recordPSURateLimitStrike(for bank: BankID, expectedSessionID: String, at: Date) async {
        let updated = await updateStoredSession(bank, expectedSessionID: expectedSessionID) {
            $0 = $0.recordingPSURateLimit(at: at)
        }
        if let updated, updated.isPresenceRefused(now: at) {
            await BankSyncStatus.shared.setPresenceRefused(bank, true)
        }
    }

    /// `nil` = cancelada: ni éxito ni fallo, no se anota nada más y el banco no aparece en el resultado.
    private func sync(
        _ bank: BankID,
        trigger: SyncTrigger,
        dateFrom: Date,
        strategy: TransactionStrategy,
        psuHeaders activePSU: [String: String]?,
        availablePSU: [String: String],
        store: FileStore,
        calendar: Calendar
    ) async -> SyncOutcome? {
        // 0. Sesión y cliente ANTES de anotar nada: un fallo local (Llavero sin desbloquear tras reiniciar, credenciales
        // ilegibles) no gasta uno de los intentos del día, no pone espera ni aparece como fallo del banco.
        var stored: StoredSession?
        do {
            stored = try KeychainVault.codable(StoredSession.self, for: KeychainVault.session(for: bank))
        } catch {
            // Solo el Llavero aún bloqueado tras reiniciar es pasajero; un dato ilegible o cualquier otro error se trata
            // como sesión que falta (se anota y se avisa de que hay que renovar), no se calla para siempre.
            if !recordsSessionReadFailure(Self.sessionReadFailure(error)) { return nil }
            stored = nil
        }
        let client: EnableBankingClient
        // Ronda 2 (N1): cada consulta va por su propio `ReachRecorder`, que apunta si pudo llegar al banco.
        let reach = ReachRecorder(URLSessionTransport())
        do { client = try BankingCredentials.client(transport: reach) } catch { return nil }
        guard let session = stored else {
            // Hay conexión en el libro pero no sesión en el Llavero (otro dispositivo, copia restaurada): hay que renovar.
            return await recordFailure(bank, BankingClientError.api(.consentExpired, code: nil), startedSession: nil,
                                       attemptAt: Date(), store: store)
        }

        // Revalidamos las cabeceras PSU contra la sesión viva (por si hubo una reconexión entre medias).
        let effectivePSU: [String: String]?
        if let activePSU, !session.isPresenceRefused(now: Date()), let required = session.requiredPSUHeaders {
            effectivePSU = psuHeaders(for: trigger, required: required, available: activePSU)
        } else {
            effectivePSU = nil
        }

        // 1. El intento queda anotado antes de llamar (solo cuenta para el cupo diario de 4/24 h si va sin cabeceras PSU).
        let attemptAt = Date()
        let linkBeforeAttempt: BankLinkInfo?
        var dateFrom = dateFrom
        var strategy = strategy
        do {
            let prepared = try store.update { ledger -> (link: BankLinkInfo, skip: SkipReason?, plan: (Date, TransactionStrategy)?)? in
                guard let link = ledger.state.links[bank] else { return nil }
                // Si la petición va a salir sin cabeceras PSU aunque se planificó con ellas, se decide otra vez como banco
                // limitado (tope de 4/24 h, 3 automáticas, primera apertura o 4 h) y se carga a ese límite.
                let redo = SyncPolicy.redecideIfPSUDropped(
                    link, trigger: trigger, now: attemptAt, calendar: calendar, localCalendar: Calendar.autoupdatingCurrent,
                    oldestPending: Ledger(state: ledger.state).oldestPendingBankRow(bank, now: attemptAt, calendar: calendar),
                    plannedWithPSU: activePSU != nil, actualWithPSU: effectivePSU != nil)
                var plan: (Date, TransactionStrategy)?
                switch redo {
                case .skip(let reason)?: return (link, reason, nil)
                case .fetch(let from, let how)?: plan = (from, how)
                case nil: break
                }
                let kind = SyncPolicy.quotaKind(link, trigger: trigger, now: attemptAt, localCalendar: .autoupdatingCurrent)
                ledger.setLink(bank, link.recordingAttempt(
                    at: attemptAt, countsTowardDailyBudget: effectivePSU == nil, kind: kind))
                return (link, nil, plan)
            }
            if let skip = prepared?.skip { return .skipped(skip) }
            if let plan = prepared?.plan { (dateFrom, strategy) = plan }
            linkBeforeAttempt = prepared?.link
        } catch {
            // Un fallo de disco no es del banco: sin resultado.
            return nil
        }
        guard let linkBeforeAttempt else { return .skipped(.notConnected) }

        do {
            return try await performFetchAndApply(
                bank: bank, session: session, client: client, dateFrom: dateFrom, strategy: strategy,
                psuHeaders: effectivePSU, store: store, calendar: calendar)
        } catch {
            // Una cancelación (caducó la tarea de fondo, la app se va) o un fallo local (disco) no son un fallo del
            // banco: no se anotan. Si no llegó a salir a la red, se devuelve el hueco del cupo diario.
            if error is CancellationError || Task.isCancelled || !isBankFailure(error) {
                if !(await reach.mayHaveReachedBank) {
                    let liveSession = (try? KeychainVault.codable(StoredSession.self, for: KeychainVault.session(for: bank))) ?? nil
                    if liveSession?.sessionID == session.sessionID {
                        _ = try? store.update { ledger in
                            guard let current = ledger.state.links[bank] else { return }
                            ledger.setLink(bank, current.recordingUnreachedAttempt(at: attemptAt))
                        }
                    }
                }
                return nil
            }
            if effectivePSU != nil, isPSUHeaderRejection(error) {
                return await handlePSURejection(
                    bank: bank, trigger: trigger, session: session, client: client,
                    linkBeforeAttempt: linkBeforeAttempt, availablePSU: availablePSU,
                    store: store, calendar: calendar)
            }
            // Saldo 2 ronda 1 (I4): un 429 del propio banco a una consulta que SÍ llevaba cabeceras se anota; el segundo
            // en menos de 24 h dice que el banco las cuenta igual en su límite y pasa a limitado 7 días (Ajustes lo dice).
            if countsAsPSURateLimitStrike(error, sentWithPSU: effectivePSU != nil) {
                await recordPSURateLimitStrike(for: bank, expectedSessionID: session.sessionID, at: Date())
            }
            return await recordFailure(bank, error, startedSession: session.sessionID, attemptAt: attemptAt, store: store,
                                       reachedBank: await reach.mayHaveReachedBank)
        }
    }

    private func performFetchAndApply(
        bank: BankID,
        session: StoredSession,
        client: EnableBankingClient,
        dateFrom: Date,
        strategy: TransactionStrategy,
        psuHeaders: [String: String]?,
        store: FileStore,
        calendar: Calendar
    ) async throws -> SyncOutcome {
        let from = bankDateParameter(dateFrom, calendar: calendar)
        // 2 y 3. Saldos y movimientos de cada cuenta. Todo se reúne antes de tocar el libro.
        var balances: [[EBBalance]] = []
        var transactions: [EBTransaction] = []
        var complete = true
        for uid in session.accountUIDs {
            balances.append(try await client.balances(accountUID: uid, psuHeaders: psuHeaders))
            let fetch = try await client.fetchTransactions(
                accountUID: uid, dateFrom: from, strategy: strategy, psuHeaders: psuHeaders)
            transactions += fetch.transactions
            complete = complete && fetch.complete
        }
        try Task.checkCancellation()

        // Un solo instante para la consulta: hora de importación de las filas y de la lectura del saldo.
        let fetchedAt = Date()
        let records = bankRecords(from: transactions, bank: bank, calendar: calendar)
        let reading = combineBalanceReadings(balances.map { chooseBalanceReading($0, fetchedAt: fetchedAt) })

        // 5. Una sola escritura (sin puntos de suspensión dentro): movimientos, saldo y éxito juntos.
        let written = try store.update { ledger -> (applied: BankFetchApplied?, noneLeft: Bool) in
            let applied = ledger.applyBankFetch(
                bank: bank, records: records, balance: reading, dateFrom: dateFrom, complete: complete,
                fetchedAt: fetchedAt, calendar: calendar)
            return (applied, !ledger.state.unread.contains { $0.bank == bank })
        }
        guard let applied = written.applied else { return .skipped(.notConnected) }
        // Integración ronda 1: la consulta (al abrir, a mano, en segundo plano o por un aviso) resolvió los avisos sin
        // importe de este banco y no queda nada suyo por revisar: fuera el «Tienes avisos por revisar» ya entregado.
        if applied.resolvedNotices > 0, written.noneLeft {
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [unreadNoticeIdentifier(bank: bank)])
        }
        // 6. Aviso al modelo del libro (en este proceso y entre procesos): recarga sin llegada animada, sin sonido ni vibración.
        LedgerDarwinSignal.notifySync()
        return .updated(added: applied.report.added)
    }

    /// Ante un 422 (`PSU_HEADER_NOT_PROVIDED` / `PSU_HEADER_INVALID`) en una consulta con cabeceras PSU:
    /// refresca `required_psu_headers` de `GET /aspsps` (o los invalida si no se pueden leer) para no repetir el 422
    /// en bucle y, si el cupo sin cabeceras PSU lo permite, hace un único reintento limpio sin cabeceras PSU.
    private func handlePSURejection(
        bank: BankID,
        trigger: SyncTrigger,
        session: StoredSession,
        client: EnableBankingClient,
        linkBeforeAttempt: BankLinkInfo,
        availablePSU: [String: String],
        store: FileStore,
        calendar: Calendar
    ) async -> SyncOutcome? {
        var freshCache: [String: [EBASPSP]] = [:]
        let refreshed = await fetchAndStoreRequiredPSUHeaders(
            for: bank, session: session, aspspCache: &freshCache, forceNetwork: true, persist: false)
        // n1: una sola escritura en el Llavero con la lista nueva (o «sin comprobar») y, si hace falta, la marca.
        let stillSatisfiable = refreshed.map { psuHeaders(for: trigger, required: $0, available: availablePSU) != nil }
        let markRefused = stillSatisfiable ?? true
        let rejectedAt = Date()
        let written = await updateStoredSession(bank, expectedSessionID: session.sessionID) { stored in
            stored.requiredPSUHeaders = refreshed
            if markRefused { stored.psuRejectedAt = rejectedAt }
        }
        guard written != nil else { return nil }  // otra sesión entre medias: nada de esta consulta se anota
        if refreshed == nil { await BankSyncStatus.shared.updateRequiredPSUHeaders(bank, nil) }
        if markRefused { await BankSyncStatus.shared.setPresenceRefused(bank, true) }
        let liveSession = (try? KeychainVault.codable(StoredSession.self, for: KeychainVault.session(for: bank))) ?? nil
        guard liveSession?.sessionID == session.sessionID else { return nil }
        let liveState = (try? store.load()) ?? LedgerState()
        guard liveState.links[bank] != nil else { return .skipped(.notConnected) }

        let now = Date()
        let fallbackDecision = SyncPolicy.decide(
            linkBeforeAttempt,
            trigger: trigger,
            now: now,
            calendar: calendar,
            localCalendar: .autoupdatingCurrent,
            oldestPending: Ledger(state: liveState).oldestPendingBankRow(bank, now: now, calendar: calendar),
            hasPSUHeaders: false
        )
        guard case let .fetch(fallbackDateFrom, fallbackStrategy) = fallbackDecision else {
            if case let .skip(reason) = fallbackDecision { return .skipped(reason) }
            return nil
        }

        let fallbackAttemptAt = Date()
        let stillConnected: Bool
        do {
            stillConnected = try store.update { ledger -> Bool in
                guard let link = ledger.state.links[bank] else { return false }
                let kind = SyncPolicy.quotaKind(
                    linkBeforeAttempt, trigger: trigger, now: fallbackAttemptAt, localCalendar: .autoupdatingCurrent)
                ledger.setLink(bank, link.recordingAttempt(at: fallbackAttemptAt, countsTowardDailyBudget: true, kind: kind))
                return true
            }
        } catch {
            return nil
        }
        guard stillConnected else { return .skipped(.notConnected) }

        // El reintento es otra consulta: su propio `ReachRecorder` (el 422 de antes sí tuvo respuesta).
        let fallbackReach = ReachRecorder(URLSessionTransport())
        guard let fallbackClient = try? BankingCredentials.client(transport: fallbackReach) else { return nil }
        do {
            return try await performFetchAndApply(
                bank: bank, session: session, client: fallbackClient, dateFrom: fallbackDateFrom, strategy: fallbackStrategy,
                psuHeaders: nil, store: store, calendar: calendar)
        } catch {
            if error is CancellationError || Task.isCancelled || !isBankFailure(error) {
                if !(await fallbackReach.mayHaveReachedBank) {
                    let liveSession = (try? KeychainVault.codable(StoredSession.self, for: KeychainVault.session(for: bank))) ?? nil
                    if liveSession?.sessionID == session.sessionID {
                        _ = try? store.update { ledger in
                            guard let current = ledger.state.links[bank] else { return }
                            ledger.setLink(bank, current.recordingUnreachedAttempt(at: fallbackAttemptAt))
                        }
                    }
                }
                return nil
            }
            return await recordFailure(
                bank, error, startedSession: session.sessionID, attemptAt: fallbackAttemptAt, store: store,
                reachedBank: await fallbackReach.mayHaveReachedBank)
        }
    }

    private func oldestPending(in state: LedgerState, calendar: Calendar) -> [BankID: Date] {
        let ledger = Ledger(state: state)
        let now = Date()
        var out: [BankID: Date] = [:]
        for bank in BankID.allCases {
            if let date = ledger.oldestPendingBankRow(bank, now: now, calendar: calendar) { out[bank] = date }
        }
        return out
    }

    private static func sessionReadFailure(_ error: Error) -> SessionReadFailure {
        if let keychain = error as? KeychainError, case .status(let code) = keychain, code == errSecInteractionNotAllowed {
            return .deviceLocked
        }
        return .unreadable
    }

    /// Si mientras tanto hubo una reconexión o renovación, el fallo es de la sesión vieja: no se anota, no se borra la
    /// sesión nueva del Llavero y no hay resultado (decide Core: `syncFailureAction`).
    private func recordFailure(
        _ bank: BankID, _ error: Error, startedSession: String?, attemptAt: Date, store: FileStore,
        reachedBank: Bool = true
    ) async -> SyncOutcome? {
        let problem = syncProblem(for: error)
        let current = (try? KeychainVault.codable(StoredSession.self, for: KeychainVault.session(for: bank))) ?? nil
        let action = (try? store.update { ledger -> SyncFailureAction in
            let action = syncFailureAction(
                problem: problem, startedSessionID: startedSession, currentSessionID: current?.sessionID,
                link: ledger.state.links[bank], attemptAt: attemptAt)
            if case .record = action, let link = ledger.state.links[bank] {
                // Ronda 2 (N1): solo se olvida (no gasta ni cuenta para la separación) si nunca salió del iPhone.
                let failed = link.applying(.failure(error), at: Date())
                ledger.setLink(bank, reachedBank ? failed : failed.recordingUnreachedAttempt(at: attemptAt))
            }
            return action
        }) ?? .drop
        guard case let .record(deleteSession) = action else { return nil }
        if deleteSession {
            // Se vuelve a leer justo antes de borrar: solo se borra la sesión con la que arrancó esta consulta (o una
            // ilegible si no había ninguna); una reconexión en medio dejó otra y esa no se toca.
            let nowID = ((try? KeychainVault.codable(StoredSession.self, for: KeychainVault.session(for: bank))) ?? nil)?.sessionID
            if nowID == startedSession { try? KeychainVault.delete(KeychainVault.session(for: bank)) }
        }
        NotificationCenter.default.post(name: .ledgerDidSyncFromBank, object: nil)
        return .failed(problem)
    }

    private func rescheduleReminders() async {
        let links = (try? SharedStore.make().load().links) ?? [:]
        await BankReminders.reschedule(links: links)
    }
}
