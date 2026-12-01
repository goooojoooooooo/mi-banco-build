import Foundation
import Testing
@testable import MiBancoCore

// Remunerada 2, ronda de arreglos 3: por la lista de espera nada se decide en silencio («ya estaba» llega como duda), la
// lista no empareja un apuntado cuyo pendiente está presente o se emparejó en la misma consulta, y la consulta de después
// de guardar cuenta como automática en un banco limitado (nunca gasta la que se guarda para «Actualizar ahora»).

private let madrid: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Europe/Madrid")!
    return c
}()

private func nov(_ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
    madrid.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
}

private func record(_ ref: String, _ timing: RecordTiming, status: BankStatus, cents: Int = -2_000) -> BankRecord {
    BankRecord(ref: ref, bank: .rev, amountCents: cents, timing: timing, status: status, merchant: "To Cuenta Remunerada")
}

private func reconcile(_ l: inout Ledger, _ records: [BankRecord], now: Date) {
    _ = l.reconcile(records, bank: .rev, channel: .bank, coverage: DateInterval(start: nov(1, 0), end: now), now: now,
                    calendar: madrid)
}

private func moved(_ l: Ledger, now: Date) -> Int? {
    l.savingsBalance(now: now).map { $0.cents - 100_000 }
}

private func id(_ l: Ledger, _ ref: String) -> UUID? {
    l.state.movements.first { $0.bankRef == ref }?.id
}

@Suite struct SavingsConfirmRound3Tests {

    // MARK: Nueva rotura 1 · la lista de espera

    @Test func cancelledTransferRedoneWithTheSameAmountCountsTheNewOne() {
        // P1 (pendiente del día 9, visto antes de poner la base: ya estaba dentro) se cancela. El dueño pone la base el
        // día 10 a las 10:00 y la consulta de después de guardar la cubre (10:01). Por la tarde rehace el traspaso: P2. Al día
        // siguiente P1 y P2 desaparecen y llega B2 con otra clave. Ronda 5 (regla del controlador): los dos caben en la
        // ventana de B2 y llevan a resultados distintos, así que ya no decide «el más cercano»: B2 queda por confirmar. El
        // «ya estaba» de P1 no se lo lleva en silencio, y al responder «No, súmalo» el nuevo cuenta.
        var l = Ledger(state: LedgerState())
        reconcile(&l, [record("p1", .transactionDay(nov(9)), status: .pending)], now: nov(9, 20))
        l.setSavings(balanceCents: 100_000, annualRateBasisPoints: nil, now: nov(10, 10))
        l.noteSavingsRefresh(syncedAt: nov(10, 10, 1))
        reconcile(&l, [record("p1", .transactionDay(nov(9)), status: .pending),
                       record("p2", .transactionDay(nov(10)), status: .pending)], now: nov(10, 15))
        #expect(moved(l, now: nov(10, 20)) == 2_000)
        reconcile(&l, [record("b2", .bookingDay(nov(11)), status: .booked)], now: nov(11, 9))
        #expect(l.state.movements.map(\.bankRef) == ["b2"])
        #expect(moved(l, now: nov(11, 20)) == 0)
        #expect(l.savingsTransfersToConfirm(now: nov(11, 20)).map(\.bankRef) == ["b2"])
        // Y una consulta más tarde no lo cambia.
        reconcile(&l, [record("b2", .bookingDay(nov(11)), status: .booked)], now: nov(11, 14))
        #expect(l.savingsTransfersToConfirm(now: nov(11, 20)).map(\.bankRef) == ["b2"])
        if let doubtful = l.savingsTransfersToConfirm(now: nov(11, 20)).first {
            l.answerSavingsTransfer(id: doubtful.id, alreadyIncluded: false)
        }
        #expect(moved(l, now: nov(11, 20)) == 2_000)
    }

    @Test func implicitAlreadyIncludedThroughTheWaitingListIsAsked() {
        // P1 visto antes de la base (ya estaba, sin preguntar) desaparece sin apuntado; días después llega un apuntado del
        // mismo importe: se pregunta, no se da por incluido en silencio.
        var l = Ledger(state: LedgerState())
        reconcile(&l, [record("p1", .transactionDay(nov(10)), status: .pending)], now: nov(10, 9))
        l.setSavings(balanceCents: 100_000, annualRateBasisPoints: nil, now: nov(10, 10))
        reconcile(&l, [], now: nov(10, 14))
        reconcile(&l, [record("b9", .bookingDay(nov(12)), status: .booked)], now: nov(12, 9))
        #expect(l.savingsTransfersToConfirm(now: nov(12, 20)).map(\.bankRef) == ["b9"])
        #expect(moved(l, now: nov(12, 20)) == 0)
    }

    @Test func explicitAddIsNeverOverriddenByAStampedAnswer() {
        // P1 «Sí, ya estaba» desaparece sin apuntado (queda en espera). Llega P2 (otro traspaso del mismo importe) y el
        // dueño dice «No, súmalo». Su apuntado B2 llega mientras P2 sigue: la lista de espera no lo toca. Cuando P2 se va,
        // B2 hereda el «súmalo» de P2.
        var l = Ledger(state: LedgerState())
        l.setSavings(balanceCents: 100_000, annualRateBasisPoints: nil, now: nov(10, 10))
        reconcile(&l, [record("p1", .transactionDay(nov(10)), status: .pending)], now: nov(10, 10, 40))
        l.answerSavingsTransfer(id: id(l, "p1")!, alreadyIncluded: true)
        reconcile(&l, [], now: nov(10, 12))
        reconcile(&l, [record("p2", .transactionDay(nov(10)), status: .pending)], now: nov(10, 13))
        l.answerSavingsTransfer(id: id(l, "p2")!, alreadyIncluded: false)
        #expect(moved(l, now: nov(10, 20)) == 2_000)
        reconcile(&l, [record("p2", .transactionDay(nov(10)), status: .pending),
                       record("b2", .bookingDay(nov(11)), status: .booked)], now: nov(11, 9))
        #expect(moved(l, now: nov(11, 20)) == 2_000)
        #expect(l.savingsTransfersToConfirm(now: nov(11, 20)).isEmpty)
        reconcile(&l, [record("b2", .bookingDay(nov(11)), status: .booked)], now: nov(11, 14))
        #expect(l.state.movements.map(\.bankRef) == ["b2"])
        #expect(moved(l, now: nov(11, 20)) == 2_000)
        #expect(l.savingsTransfersToConfirm(now: nov(11, 20)).isEmpty)
        #expect(l.state.savings?.transferAnswers?[id(l, "b2")!.uuidString] == .add)
    }

    @Test func expiredWaitingEntriesArePrunedBeforeTheCap() {
        var account = SavingsAccount(baselineCents: 0, baselineAt: nov(1, 10))
        // 20 entradas viejas (caducadas) y una nueva: la nueva no se pierde por el tope.
        account.waitingTransfers = (0..<20).map { _ in
            SavingsWaitingTransfer(amountCents: -1, date: nov(1), removedAt: nov(2), answer: nil)
        }
        var l = Ledger(state: LedgerState(savings: account))
        reconcile(&l, [record("p1", .transactionDay(nov(20)), status: .pending)], now: nov(20, 9))
        l.answerSavingsTransfer(id: id(l, "p1")!, alreadyIncluded: false)
        reconcile(&l, [], now: nov(20, 12))
        #expect(l.state.savings?.waitingTransfers?.count == 1)
        #expect(l.state.savings?.waitingTransfers?.first?.amountCents == -2_000)
    }

    // MARK: Cupo de Revolut limitado

    @Test func saveTimeSyncIsAnAutomaticQueryOnALimitedBank() {
        // Ronda 4: tiene su propia cuenta automática (ya no es una apertura corriente); nunca es la del dueño.
        #expect(SyncPolicy.savingsBaselineTrigger != .manual)
        var link = BankLinkInfo(connectedAt: nov(1), consentValidUntil: nov(30))
        link.historyLoaded = true
        // Tres automáticas en las últimas 24 h: la que queda es la del dueño («Actualizar ahora»).
        for t in [nov(20, 6), nov(20, 8), nov(20, 10)] {
            link = link.recordingAttempt(at: t, kind: .open).recordingSuccess(at: t)
        }
        let trigger = SyncPolicy.savingsBaselineTrigger
        let saveTime = SyncPolicy.decide(link, trigger: trigger, now: nov(20, 15), calendar: madrid, localCalendar: madrid)
        if case .fetch = saveTime { Issue.record("La consulta al guardar gastó el hueco de «Actualizar ahora»") }
        if case .fetch = SyncPolicy.decide(link, trigger: .manual, now: nov(20, 15), calendar: madrid, localCalendar: madrid) {
        } else {
            Issue.record("El hueco de «Actualizar ahora» debía seguir libre")
        }
        // Y cuando hay hueco automático, se anota como automática.
        #expect(SyncPolicy.quotaKind(link, trigger: trigger, now: nov(20, 15), localCalendar: madrid).isAutomatic)
        // Con cabeceras PSU (el dueño delante): como «Actualizar ahora», 120 s entre consultas, sin tope.
        if case .fetch = SyncPolicy.decide(link, trigger: trigger, now: nov(20, 15), calendar: madrid, localCalendar: madrid,
                                           hasPSUHeaders: true) {
        } else {
            Issue.record("Con cabeceras PSU la consulta al guardar debía hacerse")
        }
    }
}
