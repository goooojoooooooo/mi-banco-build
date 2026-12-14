import ActivityKit
import Foundation
import MiBancoCore
import UIKit

extension Notification.Name {
    static let liveActivityDidEnd = Notification.Name("com.mibanco.liveActivityDidEnd")
}

/// Una sola Live Activity viva, solo local (sin push). Cualquier fallo se ignora: el aviso local ya salió.
/// Seguridad pro (N-2): todas las operaciones pasan por una cola FIFO en serie (`LiveActivityGate`) para que un
/// movimiento, una corrección de saldo y el inicio/fin de una grabación de pantalla nunca se pisen entre sí.
enum LiveActivityController {
    private typealias Live = Activity<MovementActivityAttributes>
    /// Tras 90 s sin interacción pasa a estado atenuado (.stale) si iOS suspendió el proceso antes del auto-cierre.
    private static let staleAfter: TimeInterval = 90
    /// Auto-cierre rápido mientras el proceso siga vivo para no acampar en la Isla Dinámica.
    private static let autoDismissAfter: TimeInterval = 45
    static let testDuration: TimeInterval = 25
    private static let gate = LiveActivityGate()
    @MainActor private static var testActivityID: String?
    @MainActor private static var testDismissTask: Task<Void, Never>?
    @MainActor private static var autoDismissTask: Task<Void, Never>?
    @MainActor private static var backgroundEndTaskID: UIBackgroundTaskIdentifier = .invalid
    @MainActor private static var darwinObserverInstalled = false

    @MainActor
    static func installDidEndObserver() {
        guard !darwinObserverInstalled else { return }
        darwinObserverInstalled = true
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        CFNotificationCenterAddObserver(
            center,
            nil,
            { _, _, _, _, _ in
                DispatchQueue.main.async {
                    LiveActivityController.handleExternalDismiss()
                }
            },
            MovementActivityAttributes.didEndDarwinName as CFString,
            nil,
            .deliverImmediately
        )
    }

    @MainActor
    private static func handleExternalDismiss() {
        testDismissTask?.cancel()
        testDismissTask = nil
        testActivityID = nil
        autoDismissTask?.cancel()
        autoDismissTask = nil
        captureStash.removeAll()
        NotificationCenter.default.post(name: .liveActivityDidEnd, object: nil)
    }

    /// Las que siguen en pantalla. Una actividad caducada (.stale) sigue siendo válida: actualizarla la reactiva.
    private static var live: [Live] {
        Live.activities.filter { $0.activityState == .active || $0.activityState == .stale }
    }

    /// Qué pasó al mostrar un movimiento en la Live Activity.
    enum ShowResult: Equatable, Sendable {
        /// Sin actividad (desactivadas o no se pudo crear).
        case notShown
        /// Creada o actualizada sin alerta propia.
        case shown
        /// Actualizada con su alerta (el aviso local puede ir pasivo).
        case alerted
    }

    /// Resultado de «Probar Isla Dinámica» desde Ajustes › Avisos al instante.
    enum TestResult: Equatable, Sendable {
        /// Activa y desplegada en la Isla Dinámica (se quita sola a los ~25 s).
        case active
        /// «Actividades en directo» está desactivado en Ajustes del iPhone.
        case disabled
        /// iOS no dejó crear la actividad (p. ej. instalada sin extensiones).
        case failed
    }

    @discardableResult
    /// `alert`: la actualización de una actividad que ya estaba en pantalla lleva su propia alerta (y entonces el aviso
    /// local va pasivo: `movementAlertPlan`). Una actividad nueva nunca alerta.
    static func show(
        movement: Movement,
        balance: Int?,
        estimated: Bool,
        total: Int?,
        todaySpentCents: Int? = nil,
        merchantMonth: MerchantHistory? = nil,
        hasMultipleBalances: Bool = false,
        alert: Bool = false
    ) async -> ShowResult {
        let result: ShowResult = await gate.run {
            await cancelTestDismissTimer()
            return await showUnlocked(
                movement: movement,
                balance: balance,
                estimated: estimated,
                total: total,
                todaySpentCents: todaySpentCents,
                merchantMonth: merchantMonth,
                hasMultipleBalances: hasMultipleBalances,
                alert: alert
            )
        }
        if result != .notShown {
            await MainActor.run { scheduleAutoDismiss() }
        }
        return result
    }

    /// Prueba interactiva desde primer plano («Probar Isla Dinámica»): crea la Live Activity y acto seguido envía un
    /// `update` con `alertConfiguration` para que iOS la despliegue automáticamente en la Isla Dinámica y la enseñe en la
    /// pantalla bloqueada. Respeta el ojo cerrado y se quita sola a los ~25 s.
    static func showTest(
        movement: Movement,
        balance: Int?,
        estimated: Bool,
        total: Int?,
        todaySpentCents: Int?,
        merchantMonth: MerchantHistory?,
        hasMultipleBalances: Bool
    ) async -> TestResult {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return .disabled }
        let createdID: String? = await gate.run {
            await cancelTestDismissTimer()
            let staleDate = Date.now.addingTimeInterval(testDuration + 5)
            let hidden = Self.eyeClosed
            let (text, content) = composeContent(
                movement: movement,
                balance: balance,
                estimated: estimated,
                total: total,
                todaySpentCents: todaySpentCents,
                merchantMonth: merchantMonth,
                hasMultipleBalances: hasMultipleBalances,
                hidden: hidden,
                staleDate: staleDate
            )
            let activity: Live
            if let existing = live.first {
                await existing.update(content)
                for extra in live.dropFirst() { await extra.end(nil, dismissalPolicy: .immediate) }
                activity = existing
            } else {
                guard let fresh = try? Live.request(attributes: MovementActivityAttributes(), content: content, pushType: nil) else {
                    return nil
                }
                activity = fresh
            }
            if hidden, ScreenCapture.isActive {
                let openState = AppPreferences.storedPrivateMode ? nil : composeContent(
                    movement: movement,
                    balance: balance,
                    estimated: estimated,
                    total: total,
                    todaySpentCents: todaySpentCents,
                    merchantMonth: merchantMonth,
                    hasMultipleBalances: hasMultipleBalances,
                    hidden: false,
                    staleDate: staleDate
                ).content.state
                await stashShown(id: activity.id, open: openState, masked: content.state)
            }
            // Breve pausa para que ActivityKit registre la actividad y el `update` con `alertConfiguration` despliegue la isla.
            try? await Task.sleep(for: .milliseconds(320))
            let eyeNow = Self.eyeClosed
            let alertBundle = eyeNow == hidden ? (text, content) : composeContent(
                movement: movement,
                balance: balance,
                estimated: estimated,
                total: total,
                todaySpentCents: todaySpentCents,
                merchantMonth: merchantMonth,
                hasMultipleBalances: hasMultipleBalances,
                hidden: eyeNow,
                staleDate: staleDate
            )
            let config = AlertConfiguration(
                title: LocalizedStringResource(stringLiteral: alertBundle.0.title),
                body: LocalizedStringResource(stringLiteral: alertBundle.0.body),
                sound: .default
            )
            await activity.update(alertBundle.1, alertConfiguration: config)
            await syncEyeUnlocked()
            return activity.id
        }
        guard let createdID else { return .failed }
        await MainActor.run {
            testActivityID = createdID
            testDismissTask?.cancel()
            testDismissTask = Task {
                try? await Task.sleep(for: .seconds(testDuration))
                guard !Task.isCancelled else { return }
                await endTest()
            }
        }
        return .active
    }

    /// Cierra la Live Activity de prueba si sigue activa.
    static func endTest() async {
        await gate.run {
            let targetID = await MainActor.run { () -> String? in
                testDismissTask?.cancel()
                testDismissTask = nil
                let id = testActivityID
                testActivityID = nil
                return id
            }
            guard let targetID else { return }
            for activity in Live.activities where activity.id == targetID {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
            await MainActor.run {
                NotificationCenter.default.post(name: .liveActivityDidEnd, object: nil)
            }
        }
    }

    @MainActor private static func cancelTestDismissTimer() {
        testDismissTask?.cancel()
        testDismissTask = nil
        testActivityID = nil
        autoDismissTask?.cancel()
        autoDismissTask = nil
    }

    @MainActor private static func scheduleAutoDismiss() {
        autoDismissTask?.cancel()
        autoDismissTask = Task {
            try? await Task.sleep(for: .seconds(autoDismissAfter))
            guard !Task.isCancelled else { return }
            await endNonTest()
        }
    }

    private typealias Composed = (text: (title: String, body: String), content: ActivityContent<MovementActivityAttributes.ContentState>)

    private static func composeContent(
        movement: Movement,
        balance: Int?,
        estimated: Bool,
        total: Int?,
        todaySpentCents: Int?,
        merchantMonth: MerchantHistory?,
        hasMultipleBalances: Bool,
        hidden: Bool,
        staleDate: Date
    ) -> Composed {
        let text = alertText(for: movement, balance: balance, estimated: estimated, hidden: hidden)
        let money = LiveActivityMoneyFields.composed(
            balance: balance,
            amountCents: movement.amountCents,
            total: total,
            todaySpentCents: todaySpentCents,
            monthCents: merchantMonth?.totalThisMonthCents,
            hasMultipleBalances: hasMultipleBalances,
            hidden: hidden
        )
        let person = hasPersonCounterparty(movement)
        let shop = isLockScreenShop(movement)
        let monthCount: Int? = if person { nil } else { merchantMonth.flatMap { $0.countThisMonth > 0 ? $0.countThisMonth : nil } }
        let state = MovementActivityAttributes.ContentState(
            bank: movement.bank.rawValue,
            balanceCents: money.balanceCents,
            estimated: estimated,
            lastAmountCents: money.lastAmountCents,
            merchant: lockScreenMerchant(for: movement, hidden: hidden),
            kind: movement.kind.rawValue,
            totalCents: money.totalCents,
            title: text.title,
            logoDomain: person ? nil : movement.logoDomain,
            hidden: hidden,
            hasBalance: money.hasBalance,
            person: person ? true : nil,
            shop: shop,
            todaySpentCents: money.todaySpentCents,
            hasTodaySpent: money.hasTodaySpent,
            monthCount: monthCount,
            monthCents: money.monthCents,
            hasMultipleBalances: money.hasMultipleBalances
        )
        return (text, ActivityContent(state: state, staleDate: staleDate))
    }

    private static func showUnlocked(
        movement: Movement,
        balance: Int?,
        estimated: Bool,
        total: Int?,
        todaySpentCents: Int?,
        merchantMonth: MerchantHistory?,
        hasMultipleBalances: Bool,
        alert: Bool
    ) async -> ShowResult {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return .notShown }

        // La alerta de la Live Activity usa el mismo texto que el aviso: con el ojo cerrado, sin cifras. El texto, el
        // estado y la alerta salen de UNA lectura del ojo.
        let staleDate = Date.now.addingTimeInterval(staleAfter)
        func compose(_ hidden: Bool) -> Composed {
            composeContent(
                movement: movement,
                balance: balance,
                estimated: estimated,
                total: total,
                todaySpentCents: todaySpentCents,
                merchantMonth: merchantMonth,
                hasMultipleBalances: hasMultipleBalances,
                hidden: hidden,
                staleDate: staleDate
            )
        }
        var hidden = Self.eyeClosed
        var (text, content) = compose(hidden)
        // M-2: justo antes de mandarla se vuelve a leer el ojo; si cambió mientras se componía, se recompone.
        func refreshed() {
            let now = Self.eyeClosed
            guard now != hidden else { return }
            hidden = now
            (text, content) = compose(now)
        }

        let current = live
        if let first = current.first {
            refreshed()
            if alert {
                // Despliega la isla e ilumina la pantalla; el aviso local de este movimiento va pasivo (una sola alerta).
                let configuration = AlertConfiguration(
                    title: LocalizedStringResource(stringLiteral: text.title),
                    body: LocalizedStringResource(stringLiteral: text.body),
                    sound: .default)
                await first.update(content, alertConfiguration: configuration)
            } else {
                await first.update(content)
            }
            for extra in current.dropFirst() { await extra.end(nil, dismissalPolicy: .immediate) }
            // Ronda 1 (I-1) y ronda 2 (I-3): grabando, se recuerda la versión con cifras de ESTE movimiento (o ninguna si
            // el ojo del dueño está cerrado) para cuando acabe la grabación.
            if hidden, ScreenCapture.isActive {
                await stashShown(id: first.id, open: AppPreferences.storedPrivateMode ? nil : compose(false).content.state,
                                 masked: content.state)
            }
            // N-4: si el ojo cambió mientras se actualizaba, queda con el de ahora.
            await syncEyeUnlocked()
            return alert ? .alerted : .shown
        } else {
            refreshed()
            guard let created = try? Live.request(attributes: MovementActivityAttributes(), content: content, pushType: nil) else {
                return .notShown
            }
            if hidden, ScreenCapture.isActive {
                await stashShown(id: created.id, open: AppPreferences.storedPrivateMode ? nil : compose(false).content.state,
                                 masked: content.state)
            }
            // N-4: si el ojo se cerró mientras se creaba (y el aviso del cambio ya pasó por las actividades), se corrige.
            await syncEyeUnlocked()
            // Una actividad nueva no alerta: si se pidió alerta (la otra terminó entre medias), el aviso local suena.
            return .shown
        }
    }

    /// Corrección del saldo sin movimiento nuevo (p. ej. un aviso duplicado que trae el saldo del banco):
    /// actualiza en silencio, sin alerta ni sonido, y sin alargar la caducidad. Con el ojo cerrado, nunca guarda cifras.
    static func updateBalance(bank: BankID, balance: Int?, estimated: Bool, total: Int?) async {
        await gate.run {
            let hidden = Self.eyeClosed
            for activity in live {
                var state = activity.content.state
                if hidden {
                    if state.bank == bank.rawValue {
                        state.estimated = estimated
                    }
                    let redacted = LiveActivityMoneyFields.redactedForClosedEye(
                        balanceCents: state.bank == bank.rawValue ? balance : state.balanceCents,
                        hasBalance: state.bank == bank.rawValue ? (balance != nil) : state.hasBalance,
                        todaySpentCents: state.todaySpentCents,
                        hasTodaySpent: state.hasTodaySpent,
                        hasMultipleBalances: state.hasMultipleBalances
                    )
                    state.balanceCents = redacted.balanceCents
                    state.lastAmountCents = redacted.lastAmountCents
                    state.totalCents = redacted.totalCents
                    state.hasBalance = redacted.hasBalance
                    state.todaySpentCents = redacted.todaySpentCents
                    state.hasTodaySpent = redacted.hasTodaySpent
                    state.monthCents = redacted.monthCents
                    state.hasMultipleBalances = redacted.hasMultipleBalances
                    state.hidden = true
                    if state.shop != true || state.merchant?.contains(where: \.isNumber) == true { state.merchant = nil }
                    if let title = title(of: state, hidden: true) { state.title = title }
                } else {
                    state = withFigures(state, bank: bank, balance: balance, estimated: estimated, total: total)
                }
                // Ronda 2 (I-3): grabando, la versión con cifras que se recuerda recibe la misma corrección (aunque el estado
                // con máscaras quede idéntico y no haga falta actualizarlo): al acabar vuelven las cifras de ahora.
                if hidden, ScreenCapture.isActive {
                    await stashUpdated(id: activity.id, masked: state, bank: bank, balance: balance, estimated: estimated,
                                       total: total)
                }
                guard state != activity.content.state else { continue }
                await activity.update(ActivityContent(state: state, staleDate: activity.content.staleDate))
            }
        }
    }

    /// La corrección de saldo con el ojo abierto: el saldo de ese banco y el total, con cifras.
    private static func withFigures(_ state: MovementActivityAttributes.ContentState, bank: BankID, balance: Int?,
                                    estimated: Bool, total: Int?) -> MovementActivityAttributes.ContentState {
        var state = state
        if state.bank == bank.rawValue {
            state.balanceCents = balance
            state.estimated = estimated
            state.hasBalance = nil
        }
        state.totalCents = total
        state.hidden = false
        return state
    }

    /// Ronda 1 (I-1), ronda 2 (I-3): lo que se recuerda mientras se graba y qué vuelve al acabar
    /// (`LiveActivityCaptureStash`, probado en Core). Solo en memoria, nunca en disco.
    @MainActor private static var captureStash = LiveActivityCaptureStash<MovementActivityAttributes.ContentState>()

    @MainActor private static func stashStarted(id: String, open: MovementActivityAttributes.ContentState,
                                                masked: MovementActivityAttributes.ContentState) {
        captureStash.captureStarted(id: id, open: open, masked: masked)
    }

    @MainActor private static func stashShown(id: String, open: MovementActivityAttributes.ContentState?,
                                              masked: MovementActivityAttributes.ContentState) {
        captureStash.shown(id: id, open: open, masked: masked)
    }

    @MainActor private static func stashUpdated(id: String, masked: MovementActivityAttributes.ContentState, bank: BankID,
                                                balance: Int?, estimated: Bool, total: Int?) {
        captureStash.updated(id: id, masked: masked) {
            withFigures($0, bank: bank, balance: balance, estimated: estimated, total: total)
        }
    }

    @MainActor private static func stashEnded(id: String, current: MovementActivityAttributes.ContentState,
                                              eyeClosed: Bool) -> LiveActivityCaptureStash<MovementActivityAttributes.ContentState>.Restore {
        captureStash.captureEnded(id: id, current: current, eyeClosed: eyeClosed)
    }

    @MainActor private static func stashClear() { captureStash.removeAll() }

    /// Ronda 2 (I-3): el dueño cerró el ojo. Cerrar el ojo borra las cifras (SEC-06), también las que se recordaban
    /// durante la grabación: aunque lo vuelva a abrir antes de acabar, no vuelven.
    @MainActor static func ownerClosedEye() { captureStash.ownerClosedEye() }

    /// Ronda 1 (I-1): la pantalla se empieza o se deja de grabar (`AppPreferences.screenCaptured`). Al empezar, cada
    /// actividad pasa en silencio a máscaras (`syncEye` con el ojo efectivo cerrado) y se recuerda su estado con cifras;
    /// al acabar vuelven las cifras de AHORA o ninguna (ronda 2, I-3: nunca unas viejas). El ojo guardado no cambia nunca.
    static func captureChanged(_ captured: Bool) async {
        await gate.run {
            if captured {
                var opens: [String: MovementActivityAttributes.ContentState] = [:]
                for activity in live where activity.content.state.hidden != true {
                    opens[activity.id] = activity.content.state
                }
                await syncEyeUnlocked()
                for activity in live {
                    // Si un movimiento se mostró entre la lectura y el tapado, su entrada (más nueva) no se pisa.
                    if let open = opens[activity.id] { await stashStarted(id: activity.id, open: open, masked: activity.content.state) }
                }
                return
            }
            let eyeNow = eyeClosed
            for activity in live {
                let restore = await stashEnded(id: activity.id, current: activity.content.state, eyeClosed: eyeNow)
                if case .figures(let open) = restore {
                    await activity.update(ActivityContent(state: open, staleDate: activity.content.staleDate))
                }
            }
            await stashClear()
            await syncEyeUnlocked()
        }
    }

    /// Si hay una Live Activity en pantalla (para repartir la alerta de un movimiento: `movementAlertPlan`).
    static var isShowing: Bool { ActivityAuthorizationInfo().areActivitiesEnabled && !live.isEmpty }

    /// I-2: el ojo de la app ahora mismo (el mismo que usan los avisos). Interno solo para la sonda DEBUG.
    static var eyeClosed: Bool { AlertPoster.eyeClosed }

    /// M-2: el título del estado con el ojo `hidden` (el mismo texto que el aviso), recompuesto desde el propio estado.
    /// nil si el estado no se puede leer como movimiento o si con ojo abierto ya no quedan cifras en el estado.
    private static func title(of state: MovementActivityAttributes.ContentState, hidden: Bool) -> String? {
        guard let bank = BankID(rawValue: state.bank), let kind = MovementKind(rawValue: state.kind) else { return nil }
        if !hidden, state.lastAmountCents == nil { return nil }
        let amount = state.lastAmountCents ?? (kind == .payment ? -1 : 1)
        let movement = Movement(bank: bank, amountCents: amount, merchant: state.merchant, kind: kind,
                                source: .notification, date: .now, isShop: state.shop == true, personPayment: state.person)
        return alertText(for: movement, balance: state.balanceCents, estimated: state.estimated, hidden: hidden).title
    }

    /// I-2: el ojo ha cambiado: la Live Activity que esté en pantalla pasa a máscaras (o vuelve a cifras) en silencio,
    /// sin alerta ni sonido y sin alargar su caducidad. Al cerrar el ojo borra también las cifras del estado (SEC-06).
    /// N-4: siempre con el ojo de AHORA (leído aquí, no el del momento en que se pidió).
    static func syncEye() async {
        await gate.run { await syncEyeUnlocked() }
    }

    private static func syncEyeUnlocked() async {
        for activity in live {
            var state = activity.content.state
            // Una actividad de la versión anterior (sin saber si es tienda) puede llevar el nombre de una persona: se cierra.
            if state.shop == nil, state.merchant != nil {
                await activity.end(nil, dismissalPolicy: .immediate)
                continue
            }
            let eyeNow = eyeClosed
            let needsScrub = eyeNow && (state.balanceCents != nil || state.lastAmountCents != nil || state.totalCents != nil
                || state.todaySpentCents != nil || state.monthCents != nil
                || (state.shop != true && state.merchant != nil)
                || state.merchant?.contains(where: \.isNumber) == true)
            let reconciled = SharedPrivacy.reconciled(current: state.hidden, eyeNow: eyeNow)
            guard reconciled != nil || needsScrub else { continue }
            let hidden = reconciled ?? eyeNow
            state.hidden = hidden
            if hidden {
                let redacted = LiveActivityMoneyFields.redactedForClosedEye(
                    balanceCents: state.balanceCents,
                    hasBalance: state.hasBalance,
                    todaySpentCents: state.todaySpentCents,
                    hasTodaySpent: state.hasTodaySpent,
                    hasMultipleBalances: state.hasMultipleBalances
                )
                state.balanceCents = redacted.balanceCents
                state.lastAmountCents = redacted.lastAmountCents
                state.totalCents = redacted.totalCents
                state.hasBalance = redacted.hasBalance
                state.todaySpentCents = redacted.todaySpentCents
                state.hasTodaySpent = redacted.hasTodaySpent
                state.monthCents = redacted.monthCents
                state.hasMultipleBalances = redacted.hasMultipleBalances
                // I-2 (avisos reales) + SEC-06: con el ojo cerrado solo queda el nombre de una tienda sin cifras.
                if state.shop != true || state.merchant?.contains(where: \.isNumber) == true { state.merchant = nil }
            }
            // M-2: el título sigue al ojo (al abrirlo vuelve «Has pagado…» si hay cifra; al cerrarlo, «Pago en…»).
            if let title = title(of: state, hidden: hidden) { state.title = title }
            await activity.update(ActivityContent(state: state, staleDate: activity.content.staleDate))
        }
    }

    /// Cierra las Live Activities de movimientos reales (respetando una prueba manual «Probar Isla Dinámica» en curso).
    static func endNonTest() async {
        await gate.run {
            let keepID = await MainActor.run { () -> String? in
                autoDismissTask?.cancel()
                autoDismissTask = nil
                return testActivityID
            }
            var endedAny = false
            for activity in Live.activities where activity.id != keepID {
                await activity.end(nil, dismissalPolicy: .immediate)
                endedAny = true
            }
            if keepID == nil {
                await stashClear()
            }
            if endedAny && keepID == nil {
                await MainActor.run { NotificationCenter.default.post(name: .liveActivityDidEnd, object: nil) }
            }
        }
    }

    /// Al mandar Onyx a segundo plano: cierra las Live Activities de movimientos reales con una breve tarea de fondo
    /// para que iOS complete el cierre antes de suspender el proceso (respeta una prueba manual en curso).
    @MainActor
    static func endNonTestOnBackground() {
        let keepID = testActivityID
        guard Live.activities.contains(where: { $0.id != keepID }) else { return }
        endBackgroundEndTask(expected: nil)
        let id = UIApplication.shared.beginBackgroundTask(withName: "liveActivity.endBackground") {
            MainActor.assumeIsolated {
                LiveActivityController.endBackgroundEndTask(expected: nil)
            }
        }
        backgroundEndTaskID = id
        Task {
            await endNonTest()
            await MainActor.run {
                LiveActivityController.endBackgroundEndTask(expected: id)
            }
        }
    }

    @MainActor
    private static func endBackgroundEndTask(expected: UIBackgroundTaskIdentifier?) {
        guard backgroundEndTaskID != .invalid else { return }
        if let expected, backgroundEndTaskID != expected { return }
        let id = backgroundEndTaskID
        backgroundEndTaskID = .invalid
        UIApplication.shared.endBackgroundTask(id)
    }

    /// Al cerrar del todo Onyx desde el selector de apps: limpia todas las Live Activities (también la de prueba).
    @MainActor
    static func endAllOnTerminate() {
        guard !Live.activities.isEmpty else { return }
        cancelTestDismissTimer()
        captureStash.removeAll()
        for activity in Live.activities {
            Task { await activity.end(nil, dismissalPolicy: .immediate) }
        }
    }

    /// Cierra todas las Live Activities vivas (p. ej. al tocar la Isla Dinámica, un aviso o restaurar una copia).
    static func endAll() async {
        await gate.run {
            await cancelTestDismissTimer()
            await stashClear()
            for activity in Live.activities {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
            await MainActor.run {
                NotificationCenter.default.post(name: .liveActivityDidEnd, object: nil)
            }
        }
    }

    /// Cierra las actividades caducadas: las que el sistema ya marcó .stale y las .active con staleDate pasada. También
    /// las que no tienen nada que enseñar (un estado de un banco que la app no conoce): nunca se quedan en la pantalla
    /// bloqueada sin sentido.
    static func endStale() async {
        await gate.run {
            let now = Date.now
            for activity in Live.activities {
                let expired: Bool
                switch activity.activityState {
                case .stale: expired = true
                case .active: expired = activity.content.staleDate.map { $0 < now } ?? false
                default: expired = false
                }
                let showable = LiveActivityFace.isShowable(bank: activity.content.state.bank)
                let live = activity.activityState == .active || activity.activityState == .stale
                if expired || (live && !showable) { await activity.end(nil, dismissalPolicy: .immediate) }
            }
        }
    }

    /// true si el movimiento lleva el nombre de una tienda (lo único que puede quedar con el ojo cerrado).
    private static func isLockScreenShop(_ movement: Movement) -> Bool {
        if case .shop = lockScreenCounterparty(for: movement) { return true }
        return false
    }
}

/// Cola FIFO asíncrona (Seguridad pro, N-2): serializa todas las operaciones sobre ActivityKit sin bloquear hilos.
private actor LiveActivityGate {
    private var busy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func run<T: Sendable>(_ operation: @Sendable () async -> T) async -> T {
        if busy {
            await withCheckedContinuation { continuation in
                waiters.append(continuation)
            }
        }
        busy = true
        defer { release() }
        return await operation()
    }

    private func release() {
        if !waiters.isEmpty {
            let next = waiters.removeFirst()
            next.resume()
        } else {
            busy = false
        }
    }
}
