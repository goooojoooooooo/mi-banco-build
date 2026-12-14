import Foundation
import MiBancoCore

/// Lo que comparten los dos intents: registrar, avisar y mostrar la Live Activity.
enum IngestRunner {
    private struct Snapshot: Sendable {
        var outcome: IngestOutcome
        var before: Int?
        var beforeEstimated: Bool
        var after: Int?
        var afterEstimated: Bool
        var total: Int?
        var balances: [String: Int]
        /// El libro ya guardado: reglas de avisos, silenciados y lo que calculan los avisos extra.
        var state: LedgerState
        /// El banco de lo que se apuntó (nil: sin banco, o no se apuntó nada).
        var bank: BankID?
    }

    /// Si el almacén falla, lanza el error para que Atajos lo muestre.
    static func run(_ input: IngestInput) async throws {
        try await run { ledger, now in (input, ledger.ingest(input, now: now)) }
    }

    /// «Pasar aviso a Onyx»: lo que pase Atajos (o nada) y el banco elegido en «Banco» (nil = detectar). Además de
    /// apuntarlo, deja en «Últimos avisos» cuándo llegó y qué se hizo (también si llegó vacío o sin banco).
    static func runQuickNotice(_ raw: String?, bank pinned: BankID?) async throws {
        try await run { ledger, now in
            let pass = ledger.passQuickNotice(raw, bank: pinned, now: now)
            return (pass.input, pass.outcome ?? .ignored)
        }
    }

    /// Cuánto puede tardar, como mucho, la consulta que pide un aviso sin importe (la acción de Atajos tiene unos 30 s).
    static let noticeRefreshTimeout: Duration = .seconds(20)

    /// Integración: llegó un aviso de dinero de `bank` sin importe (guardado sin leer, saldo sin tocar; el «Tienes avisos
    /// por revisar» ya salió). Se pide a ESE banco su estado sin el dueño delante (`SyncTrigger.notice`: sin cabeceras
    /// PSU, por el cupo, con su separación; decide `SyncPolicy`), con un tope de tiempo. Nunca lanza: la acción no falla
    /// por esto. Si la fila del banco llega, el aviso deja de estar «por revisar» (`applyBankFetch`) y sale el aviso de
    /// siempre de Onyx para ese movimiento (las reglas del ojo, las de siempre).
    static func movementWithoutAmount(bank: BankID) async {
        await BankingCredentials.ensureReadyFlagWarmed()
        guard BankSync.isEnabled else { return }
        let store = SharedStore.make()
        // Sin el primer desbloqueo tras reiniciar no se puede leer el libro (ni el Llavero): no se hace nada y el aviso
        // queda sin leer.
        guard let before = try? store.load(), before.links[bank] != nil else { return }
        let outcome = await boundedNoticeRefresh(bank: bank)
        // El «Tienes avisos por revisar» ya resuelto lo quita `BankSync` (en cualquier consulta).
        guard case .updated? = outcome, let after = try? store.load(),
              let fetchedAt = after.links[bank]?.lastSuccessAt else { return }
        let found = noticeRefreshAnnouncements(before: before, after: after, bank: bank, fetchedAt: fetchedAt,
                                               calendar: bankingCalendar)
        guard !found.isEmpty else { return }
        let ledgerAfter = Ledger(state: after)
        let previous = Ledger(state: before).balance(bank)
        let current = ledgerAfter.balance(bank)
        var balances: [String: Int] = [:]
        for b in BankID.allCases { if let c = ledgerAfter.balance(b)?.cents { balances[b.rawValue] = c } }
        for m in found {
            await announce(m, state: after, before: previous?.cents, after: current?.cents,
                           afterEstimated: current?.estimated ?? false, total: ledgerAfter.total(now: Date()),
                           balances: balances)
        }
    }

    /// La consulta del aviso, con tope de tiempo ESTRICTO: la consulta va en su propia tarea y solo se espera por ella
    /// hasta `noticeRefreshTimeout`; entonces se cancela (lo que ya llegó al banco queda anotado en el cupo; una
    /// cancelación no se anota como fallo) y se sigue sin resultado, sin esperar a que termine de cancelarse.
    private static func boundedNoticeRefresh(bank: BankID) async -> SyncOutcome? {
        let work = Task { await BankSync.shared.refresh(trigger: .notice, only: bank, isUnlocked: false)[bank] }
        return await withCheckedContinuation { (continuation: CheckedContinuation<SyncOutcome?, Never>) in
            let once = ResumeOnce(continuation)
            let timer = Task {
                try? await Task.sleep(for: IngestRunner.noticeRefreshTimeout)
                guard !Task.isCancelled else { return }
                work.cancel()
                once.resume(nil)
            }
            Task {
                let outcome = await work.value
                timer.cancel()
                once.resume(outcome)
            }
        }
    }

    private static func bank(of input: IngestInput?) -> BankID? {
        switch input {
        case .notification(let b, _, _, _)?, .wallet(let b, _, _)?: b
        case .unattributedNotice?, nil: nil
        }
    }

    /// `apply` apunta en el libro y devuelve lo que apuntó (para saber de qué banco era) y cómo salió.
    private static func run(_ apply: (inout Ledger, Date) -> (IngestInput?, IngestOutcome)) async throws {
        let snap = try SharedStore.make().update { ledger -> Snapshot in
            var beforeAll: [BankID: (cents: Int, estimated: Bool)] = [:]
            for b in BankID.allCases { beforeAll[b] = ledger.balance(b) }
            let now = Date()
            let (input, outcome) = apply(&ledger, now)
            let bank = Self.bank(of: input)
            let before = bank.flatMap { beforeAll[$0] }
            let after = bank.flatMap { ledger.balance($0) }
            var balances: [String: Int] = [:]
            for b in BankID.allCases { if let c = ledger.balance(b)?.cents { balances[b.rawValue] = c } }
            return Snapshot(outcome: outcome, before: before?.cents, beforeEstimated: before?.estimated ?? false,
                            after: after?.cents, afterEstimated: after?.estimated ?? false,
                            total: ledger.total(now: now), balances: balances, state: ledger.state, bank: bank)
        }
        let bank = snap.bank
        // Si la app está abierta (en este proceso o en otro), Inicio recarga al instante.
        LedgerDarwinSignal.notifyIngest()
        switch snap.outcome {
        case .stored(let m), .merged(let m):
            // Un registro del banco que se fusiona con su aviso no avisó antes: se trata como uno nuevo.
            await announce(m, state: snap.state, before: snap.before, after: snap.after, afterEstimated: snap.afterEstimated,
                           total: snap.total, balances: snap.balances)
        case .unread:
            await AlertPoster.postUnread(bank: bank)
        case .unreadWithoutAmount(let noticeBank):
            // Sin importes ni nombres: «tienes avisos de <banco> por revisar» (como mucho uno por banco y hora).
            await AlertPoster.postUnread(bank: noticeBank)
            await movementWithoutAmount(bank: noticeBank)
        case .duplicate:
            // Un duplicado puede traer el saldo del banco: se corrige la Live Activity sin avisar ni sonar.
            if let bank, snap.after != snap.before || snap.afterEstimated != snap.beforeEstimated {
                await LiveActivityController.updateBalance(bank: bank, balance: snap.after, estimated: snap.afterEstimated, total: snap.total)
            }
        case .ignored:
            break
        }
    }

    /// El aviso de un movimiento apuntado: el básico (con la Live Activity) y los extra. Lo usan el aviso con importe y la
    /// fila que trajo la consulta pedida por un aviso sin importe.
    private static func announce(
        _ m: Movement, state: LedgerState, before: Int?, after: Int?, afterEstimated: Bool, total: Int?,
        balances: [String: Int]
    ) async {
        let now = Date()
        let calendar = Calendar.current
        let ledger = Ledger(state: state)
        // Traspasos y capturados sin confirmar: no son gasto de hoy ni del comercio (calculado una vez).
        let transfers = spendingExclusions(in: state, now: now)
        // "Cada movimiento" apagado o comercio silenciado: el movimiento queda guardado (e Inicio se actualiza),
        // pero ni aviso básico ni Live Activity.
        if state.alertSettings.everyMovement && !ledger.isMuted(merchant: m.merchant) {
            // Una sola alerta: si ya hay una actividad en pantalla, alerta ella y el aviso local va pasivo.
            let plan = movementAlertPlan(isTest: false, activityAlreadyShowing: LiveActivityController.isShowing)
            let month = m.merchant.map { merchantHistory(for: $0, in: state.movements, now: now, calendar: calendar, notSpending: transfers) }
            let todaySpent = spentToday(in: state.movements, now: now, calendar: calendar, notSpending: transfers)
            let paymentMonth = m.kind == .payment ? month : nil
            let multiBalances = (balances.count + (state.savings != nil ? 1 : 0)) > 1
            // Primero la actividad: si al final no alertó (terminó entre medias), el aviso local suena normal.
            var activityAlerted = false
            if plan.showsActivity {
                activityAlerted = await LiveActivityController.show(
                    movement: m, balance: after, estimated: afterEstimated, total: total,
                    todaySpentCents: todaySpent, merchantMonth: paymentMonth,
                    hasMultipleBalances: multiBalances,
                    alert: plan.activityAlert) == .alerted
            }
            await AlertPoster.post(movement: m, balance: after, estimated: afterEstimated,
                                   balances: balances, previousBalance: before,
                                   totalCents: total, hasMultipleBalances: multiBalances,
                                   merchantMonth: paymentMonth,
                                   todaySpentCents: todaySpent,
                                   passive: plan.localPassive(activityAlerted: activityAlerted))
        }
        // Avisos extra (saldo bajo, pago grande, duplicado...), uno por idea y nunca repetidos.
        let publishedInsights = await InsightNotifier.post(immediateAlerts(afterStoring: m, in: state, now: now, calendar: calendar,
                                                                           notSpending: transfers))
        // Nyx (fase 2): el momento «aviso», con lo que Avisos publicó de verdad (no lo repite).
        _ = await NyxEngine.shared.run(.notice(movementID: m.id, instantInsightIDs: publishedInsights))
        await AlertScheduler.reschedule(for: state, now: now, calendar: calendar)
    }
}

/// Reanuda una continuación una sola vez (la primera de dos tareas que compiten: la consulta o el tope de tiempo).
private final class ResumeOnce<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value, Never>?

    init(_ continuation: CheckedContinuation<Value, Never>) {
        self.continuation = continuation
    }

    func resume(_ value: Value) {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume(returning: value)
    }
}
