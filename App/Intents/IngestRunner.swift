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

    /// Punto de enganche: llegó un aviso de dinero de `bank` sin importe (guardado sin leer, saldo sin tocar). Aquí se
    /// pedirá a ese banco sus datos al día (lo conecta el controlador al unir con `App/Banking`); hoy no hace nada más.
    static func movementWithoutAmount(bank: BankID) async {}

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
        // Si la app está abierta, Home se recarga con esto.
        NotificationCenter.default.post(name: .ledgerDidChange, object: nil)
        switch snap.outcome {
        case .stored(let m), .merged(let m):
            // Un registro del banco que se fusiona con su aviso no avisó antes: se trata como uno nuevo.
            let now = Date()
            let calendar = Calendar.current
            let ledger = Ledger(state: snap.state)
            // Traspasos y capturados sin confirmar: no son gasto de hoy ni del comercio (calculado una vez).
            let transfers = spendingExclusions(in: snap.state, now: now)
            // "Cada movimiento" apagado o comercio silenciado: el movimiento queda guardado (e Inicio se actualiza),
            // pero ni aviso básico ni Live Activity.
            if snap.state.alertSettings.everyMovement && !ledger.isMuted(merchant: m.merchant) {
                // Una sola alerta: si ya hay una actividad en pantalla, alerta ella y el aviso local va pasivo.
                let plan = movementAlertPlan(isTest: false, activityAlreadyShowing: LiveActivityController.isShowing)
                let month = m.merchant.map { merchantHistory(for: $0, in: snap.state.movements, now: now, calendar: calendar, notSpending: transfers) }
                // Primero la actividad: si al final no alertó (terminó entre medias), el aviso local suena normal.
                var activityAlerted = false
                if plan.showsActivity {
                    activityAlerted = await LiveActivityController.show(
                        movement: m, balance: snap.after, estimated: snap.afterEstimated, total: snap.total,
                        alert: plan.activityAlert) == .alerted
                }
                await AlertPoster.post(movement: m, balance: snap.after, estimated: snap.afterEstimated,
                                       balances: snap.balances, previousBalance: snap.before,
                                       merchantMonth: m.kind == .payment ? month : nil,
                                       todaySpentCents: spentToday(in: snap.state.movements, now: now, calendar: calendar, notSpending: transfers),
                                       passive: plan.localPassive(activityAlerted: activityAlerted))
            }
            // Avisos extra (saldo bajo, pago grande, duplicado...), uno por idea y nunca repetidos.
            let instantAlerts = immediateAlerts(afterStoring: m, in: snap.state, now: now, calendar: calendar, notSpending: transfers)
            let publishedInsights = await InsightNotifier.post(instantAlerts)
            _ = await NyxEngine.shared.run(.notice(movementID: m.id, instantInsightIDs: publishedInsights))
            await AlertScheduler.reschedule(for: snap.state, now: now, calendar: calendar)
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
}
