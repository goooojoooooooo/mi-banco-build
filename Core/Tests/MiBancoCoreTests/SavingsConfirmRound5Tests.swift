import Foundation
import Testing
@testable import MiBancoCore

// Remunerada 2, ronda de arreglos 5: el par pendiente↔apuntado solo es CIERTO si es único en TODA la ventana (el apuntado
// tiene un solo pendiente posible y ese pendiente un solo apuntado posible). Si no, nada se deduce de la identidad («el más
// cercano» no decide): el apuntado toma un resultado solo si todos sus pendientes posibles llevan al mismo y hay bastantes
// para los apuntados del grupo; si no, se pregunta. El pendiente que sigue conserva lo suyo.

private let madrid: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Europe/Madrid")!
    return c
}()

private func nov(_ day: Int, _ hour: Int = 12, _ minute: Int = 0, _ second: Int = 0) -> Date {
    madrid.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute, second: second))!
}

private func pending(_ ref: String, day: Int = 10) -> BankRecord {
    BankRecord(ref: ref, bank: .rev, amountCents: -2_000, timing: .transactionDay(nov(day)), status: .pending,
               merchant: "To Cuenta Remunerada")
}

private func booked(_ ref: String, day: Int = 11) -> BankRecord {
    BankRecord(ref: ref, bank: .rev, amountCents: -2_000, timing: .bookingDay(nov(day)), status: .booked,
               merchant: "To Cuenta Remunerada")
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

private func row(_ l: Ledger, _ ref: String) -> Movement? {
    l.state.movements.first { $0.bankRef == ref }
}

private func asked(_ l: Ledger, now: Date) -> [String?] {
    l.savingsTransfersToConfirm(now: now).map(\.bankRef).sorted { ($0 ?? "") < ($1 ?? "") }
}

private func refs(_ l: Ledger) -> [String?] {
    l.state.movements.map(\.bankRef).sorted { ($0 ?? "") < ($1 ?? "") }
}

private func answer(_ l: Ledger, _ ref: String) -> SavingsTransferAnswer? {
    id(l, ref).flatMap { l.state.savings?.transferAnswers?[$0.uuidString] }
}

private func encodedSavings(_ l: Ledger) -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    return l.state.savings.flatMap { try? encoder.encode($0) }.map { String(decoding: $0, as: UTF8.self) } ?? ""
}

/// Base de 1.000,00 € el día 10 a las 15:00, cubierta por la consulta de después de guardar (15:00:30).
/// `p1` (día 10) se vio a las 13:00: ya estaba en el saldo puesto. `p2` (día 11, mismo importe) es posterior.
private func insideAndLater() -> Ledger {
    var l = Ledger(state: LedgerState())
    reconcile(&l, [pending("p1")], now: nov(10, 13))
    l.setSavings(balanceCents: 100_000, annualRateBasisPoints: nil, now: nov(10, 15))
    l.noteSavingsRefresh(syncedAt: nov(10, 15, 0, 30))
    reconcile(&l, [pending("p1"), pending("p2", day: 11)], now: nov(11, 9))
    return l
}

/// Base el día 10 a las 10:00, sin consulta de después de guardar: lo visto ese día después de la base es dudoso.
private func baseAtTen() -> Ledger {
    var l = Ledger(state: LedgerState())
    l.setSavings(balanceCents: 100_000, annualRateBasisPoints: nil, now: nov(10, 10))
    return l
}

@Suite struct SavingsConfirmRound5Tests {

    // MARK: N1 · el que se va no es el más cercano

    @Test func bookedRowOfTheOlderPendingIsAskedNeverSilentlyCounted() {
        // `b1` (apuntado de `p1`, día de apunte 11) llega cuando `p1` deja de venir y `p2` (día 11, más cercano) sigue.
        // Dos pendientes posibles con resultados distintos: se pregunta. `p2` sigue contando por sí mismo.
        var l = insideAndLater()
        #expect(moved(l, now: nov(11, 10)) == 2_000)
        reconcile(&l, [pending("p2", day: 11), booked("b1")], now: nov(11, 18))
        #expect(refs(l) == ["b1", "p2"])
        #expect(asked(l, now: nov(11, 20)) == ["b1"])
        #expect(moved(l, now: nov(11, 20)) == 2_000)
        // `p2` se apunta al día siguiente: par cierto (`b1` ya recibió lo suyo), cambio en el sitio. El saldo no se infla.
        let later = id(l, "p2")
        reconcile(&l, [booked("b1"), booked("b2", day: 12)], now: nov(12, 9))
        #expect(refs(l) == ["b1", "b2"])
        #expect(id(l, "b2") == later)
        #expect(moved(l, now: nov(12, 20)) == 2_000)
        #expect(asked(l, now: nov(12, 20)) == ["b1"])
        l.answerSavingsTransfer(id: id(l, "b1")!, alreadyIncluded: true)
        #expect(moved(l, now: nov(12, 20)) == 2_000)
        #expect(asked(l, now: nov(12, 20)).isEmpty)
    }

    @Test func explicitAnswersAreNeverOverriddenByTheOtherPending() {
        // `p1` «No, súmalo» (día 10), `p2` «Sí, ya estaba» (día 11). Llega `b1` cuando `p1` se va y `p2` sigue: no hereda
        // el «ya estaba» de `p2` ni se lleva el «súmalo» por identidad: se pregunta. La respuesta de `p2` sigue intacta.
        var l = baseAtTen()
        reconcile(&l, [pending("p1")], now: nov(10, 16))
        l.answerSavingsTransfer(id: id(l, "p1")!, alreadyIncluded: false)
        reconcile(&l, [pending("p1"), pending("p2", day: 11)], now: nov(11, 9))
        l.answerSavingsTransfer(id: id(l, "p2")!, alreadyIncluded: true)
        #expect(moved(l, now: nov(11, 10)) == 2_000)
        reconcile(&l, [pending("p2", day: 11), booked("b1")], now: nov(11, 18))
        #expect(asked(l, now: nov(11, 20)) == ["b1"])
        #expect(answer(l, "b1") == nil)
        #expect(answer(l, "p2") == .alreadyIncluded)
        #expect(moved(l, now: nov(11, 20)) == 0)
        l.answerSavingsTransfer(id: id(l, "b1")!, alreadyIncluded: false)
        #expect(moved(l, now: nov(11, 20)) == 2_000)
        // `p2` se apunta: par cierto, sigue con su «ya estaba». Un traspaso contado, ni dos ni ninguno.
        reconcile(&l, [booked("b1"), booked("b2", day: 12)], now: nov(12, 9))
        #expect(refs(l) == ["b1", "b2"])
        #expect(answer(l, "b2") == .alreadyIncluded)
        #expect(answer(l, "b1") == .add)
        #expect(moved(l, now: nov(12, 20)) == 2_000)
        #expect(asked(l, now: nov(12, 20)).isEmpty)
    }

    // MARK: Mismo resultado en todo el grupo

    @Test func twoExplicitAddsBookingTogetherBothCountWithoutAskingAgain() {
        var l = baseAtTen()
        reconcile(&l, [pending("p1"), pending("p2")], now: nov(10, 13))
        l.answerSavingsTransfer(id: id(l, "p1")!, alreadyIncluded: false)
        l.answerSavingsTransfer(id: id(l, "p2")!, alreadyIncluded: false)
        #expect(moved(l, now: nov(10, 20)) == 4_000)
        reconcile(&l, [booked("b1"), booked("b2")], now: nov(11, 9))
        #expect(refs(l) == ["b1", "b2"])
        #expect(moved(l, now: nov(11, 20)) == 4_000)
        #expect(asked(l, now: nov(11, 20)).isEmpty)
        #expect(answer(l, "b1") == .add)
        #expect(answer(l, "b2") == .add)
        #expect(l.state.savings?.waitingTransfers == nil)
    }

    @Test func twoAlreadyIncludedBookingTogetherStayExcluded() {
        // Uno de antes de la base (implícito) y otro respondido «Sí, ya estaba»: mismo resultado, los dos apuntados fuera.
        var l = Ledger(state: LedgerState())
        reconcile(&l, [pending("p1")], now: nov(10, 9))
        l.setSavings(balanceCents: 100_000, annualRateBasisPoints: nil, now: nov(10, 10))
        reconcile(&l, [pending("p1"), pending("p2")], now: nov(10, 13))
        l.answerSavingsTransfer(id: id(l, "p2")!, alreadyIncluded: true)
        reconcile(&l, [booked("b1"), booked("b2")], now: nov(11, 9))
        #expect(refs(l) == ["b1", "b2"])
        #expect(moved(l, now: nov(11, 20)) == 0)
        #expect(asked(l, now: nov(11, 20)).isEmpty)
        #expect(answer(l, "b1") == .alreadyIncluded)
        #expect(answer(l, "b2") == .alreadyIncluded)
    }

    // MARK: Tres filas

    @Test func twoPendingAddsAndOneBookedRowTheRemainingPendingKeepsItsOwn() {
        // Dos «súmalo» y un solo apuntado, que llega cuando uno se va: el apuntado cuenta (mismo resultado, 1 ≤ 2) y el
        // pendiente que sigue también, por sí mismo: dos traspasos, dos contados.
        var l = baseAtTen()
        reconcile(&l, [pending("p1"), pending("p2")], now: nov(10, 13))
        l.answerSavingsTransfer(id: id(l, "p1")!, alreadyIncluded: false)
        l.answerSavingsTransfer(id: id(l, "p2")!, alreadyIncluded: false)
        reconcile(&l, [pending("p2"), booked("b1")], now: nov(11, 9))
        #expect(refs(l) == ["b1", "p2"])
        #expect(answer(l, "b1") == .add)
        #expect(moved(l, now: nov(11, 20)) == 4_000)
        #expect(asked(l, now: nov(11, 20)).isEmpty)
        // El otro se apunta después: par cierto, sigue contando una vez.
        reconcile(&l, [booked("b1"), booked("b2", day: 12)], now: nov(12, 9))
        #expect(moved(l, now: nov(12, 20)) == 4_000)
        #expect(asked(l, now: nov(12, 20)).isEmpty)
    }

    // MARK: Cierre · el apuntado espera mientras todos sus pendientes posibles siguen

    @Test func bookedRowWaitsHiddenWhileAllItsPendingRowsStay() {
        // Traspasos iguales los días 11 y 12, posteriores a la base, los dos contando. Llega `b11` (apunte del día 12, cabe
        // para los dos) y los dos pendientes siguen: ellos ya llevan la cuenta, así que `b11` no cuenta, no se pregunta ni
        // se decide. El saldo se queda en dos traspasos, no tres.
        var l = baseAtTen()
        l.noteSavingsRefresh(syncedAt: nov(10, 10, 0, 30))
        reconcile(&l, [pending("p11", day: 11)], now: nov(11, 9))
        reconcile(&l, [pending("p11", day: 11), pending("p12", day: 12)], now: nov(12, 9))
        #expect(moved(l, now: nov(12, 10)) == 4_000)
        reconcile(&l, [pending("p11", day: 11), pending("p12", day: 12), booked("b11", day: 12)], now: nov(12, 18))
        #expect(refs(l) == ["b11", "p11", "p12"])
        #expect(moved(l, now: nov(12, 20)) == 4_000)
        #expect(asked(l, now: nov(12, 20)).isEmpty)
        #expect(answer(l, "b11") == nil)
        #expect(!encodedSavings(l).contains("settledTransferIDs"))
        // Se va `p11`: ahora se decide `b11` con la regla del grupo (los dos posteriores: cuenta por su fecha).
        reconcile(&l, [pending("p12", day: 12), booked("b11", day: 12)], now: nov(13, 9))
        #expect(refs(l) == ["b11", "p12"])
        #expect(moved(l, now: nov(13, 10)) == 4_000)
        #expect(asked(l, now: nov(13, 10)).isEmpty)
        // `p12` se apunta con un solo candidato: par cierto, cambio en el sitio. Sigue en dos traspasos.
        let later = id(l, "p12")
        reconcile(&l, [booked("b11", day: 12), booked("b12", day: 13)], now: nov(13, 18))
        #expect(refs(l) == ["b11", "b12"])
        #expect(id(l, "b12") == later)
        #expect(moved(l, now: nov(13, 20)) == 4_000)
        #expect(asked(l, now: nov(13, 20)).isEmpty)
        #expect(!encodedSavings(l).contains("settledTransferIDs"))
    }

    @Test func twoHiddenBookedRowsAndOnePendingLeavingDecideOnlyOne() {
        // Los dos apuntados llegan con los dos pendientes listados (escondidos). Se va `p11`: se decide UN apuntado (el más
        // antiguo), no los dos; el otro sigue con `p12`. Dos traspasos en cada paso, no tres.
        var l = baseAtTen()
        l.noteSavingsRefresh(syncedAt: nov(10, 10, 0, 30))
        reconcile(&l, [pending("p11", day: 11)], now: nov(11, 9))
        reconcile(&l, [pending("p11", day: 11), pending("p12", day: 12)], now: nov(12, 9))
        #expect(moved(l, now: nov(12, 10)) == 4_000)
        reconcile(&l, [pending("p11", day: 11), pending("p12", day: 12), booked("b11", day: 12), booked("b12", day: 13)],
                  now: nov(13, 9))
        #expect(moved(l, now: nov(13, 10)) == 4_000)
        #expect(asked(l, now: nov(13, 10)).isEmpty)
        reconcile(&l, [pending("p12", day: 12), booked("b11", day: 12), booked("b12", day: 13)], now: nov(13, 18))
        #expect(refs(l) == ["b11", "b12", "p12"])
        #expect(moved(l, now: nov(13, 20)) == 4_000)
        #expect(asked(l, now: nov(13, 20)).isEmpty)
        reconcile(&l, [booked("b11", day: 12), booked("b12", day: 13)], now: nov(14, 9))
        #expect(refs(l) == ["b11", "b12"])
        #expect(moved(l, now: nov(14, 20)) == 4_000)
        #expect(asked(l, now: nov(14, 20)).isEmpty)
    }

    @Test func secondBookedRowArrivingWhenOnePendingLeavesIsNotDecidedToo() {
        // `b11` llega con los dos pendientes listados (escondido). Después se va `p11` y llega `b12` a la vez: se decide un
        // solo apuntado; el otro sigue con `p12`. Dos traspasos en cada paso.
        var l = baseAtTen()
        l.noteSavingsRefresh(syncedAt: nov(10, 10, 0, 30))
        reconcile(&l, [pending("p11", day: 11)], now: nov(11, 9))
        reconcile(&l, [pending("p11", day: 11), pending("p12", day: 12)], now: nov(12, 9))
        reconcile(&l, [pending("p11", day: 11), pending("p12", day: 12), booked("b11", day: 12)], now: nov(12, 18))
        #expect(moved(l, now: nov(12, 20)) == 4_000)
        reconcile(&l, [pending("p12", day: 12), booked("b11", day: 12), booked("b12", day: 13)], now: nov(13, 9))
        #expect(refs(l) == ["b11", "b12", "p12"])
        #expect(moved(l, now: nov(13, 10)) == 4_000)
        #expect(asked(l, now: nov(13, 10)).isEmpty)
        reconcile(&l, [booked("b11", day: 12), booked("b12", day: 13)], now: nov(13, 18))
        #expect(refs(l) == ["b11", "b12"])
        #expect(moved(l, now: nov(13, 20)) == 4_000)
        #expect(asked(l, now: nov(13, 20)).isEmpty)
    }

    @Test func bookedRowOfTwoExplicitAddsWaitsWhileBothStay() {
        // Dos «súmalo» y su apuntado llega con los dos pendientes todavía listados: dos traspasos, no tres. Cuando uno se
        // va, el apuntado toma el «súmalo» y el que sigue conserva el suyo.
        var l = baseAtTen()
        reconcile(&l, [pending("p1"), pending("p2")], now: nov(10, 13))
        l.answerSavingsTransfer(id: id(l, "p1")!, alreadyIncluded: false)
        l.answerSavingsTransfer(id: id(l, "p2")!, alreadyIncluded: false)
        reconcile(&l, [pending("p1"), pending("p2"), booked("b1")], now: nov(11, 9))
        #expect(refs(l) == ["b1", "p1", "p2"])
        #expect(moved(l, now: nov(11, 10)) == 4_000)
        #expect(asked(l, now: nov(11, 10)).isEmpty)
        #expect(answer(l, "b1") == nil)
        reconcile(&l, [pending("p2"), booked("b1")], now: nov(11, 18))
        #expect(refs(l) == ["b1", "p2"])
        #expect(answer(l, "b1") == .add)
        #expect(moved(l, now: nov(11, 20)) == 4_000)
        #expect(asked(l, now: nov(11, 20)).isEmpty)
    }

    @Test func twoLaterPendingRowsAndOneBookedRowCountIt() {
        // Dos pendientes claramente posteriores se van y llega un solo apuntado: mismo resultado, cuenta por su fecha.
        var l = baseAtTen()
        l.noteSavingsRefresh(syncedAt: nov(10, 10, 0, 30))
        reconcile(&l, [pending("p1"), pending("p2")], now: nov(10, 13))
        #expect(moved(l, now: nov(10, 20)) == 4_000)
        reconcile(&l, [booked("b1")], now: nov(11, 9))
        #expect(refs(l) == ["b1"])
        #expect(moved(l, now: nov(11, 20)) == 2_000)
        #expect(asked(l, now: nov(11, 20)).isEmpty)
    }

    @Test func onePendingAndTwoBookedRowsAreAsked() {
        // Un pendiente «Sí, ya estaba» y dos apuntados posibles: hay más apuntados que pendientes con ese resultado, así
        // que la respuesta no pasa a ninguno. Se pregunta por los dos.
        var l = baseAtTen()
        reconcile(&l, [pending("p1")], now: nov(10, 13))
        l.answerSavingsTransfer(id: id(l, "p1")!, alreadyIncluded: true)
        reconcile(&l, [booked("b1"), booked("b2")], now: nov(11, 9))
        #expect(refs(l) == ["b1", "b2"])
        #expect(asked(l, now: nov(11, 20)) == ["b1", "b2"])
        #expect(l.state.savings?.transferAnswers == nil)
        #expect(moved(l, now: nov(11, 20)) == 0)
    }

    @Test func oneLaterPendingAndTwoBookedRowsAreAsked() {
        // Lo mismo con un pendiente claramente posterior: dos apuntados para un solo pendiente, se pregunta (regla 2).
        var l = baseAtTen()
        l.noteSavingsRefresh(syncedAt: nov(10, 10, 0, 30))
        reconcile(&l, [pending("p1")], now: nov(10, 13))
        reconcile(&l, [booked("b1"), booked("b2")], now: nov(11, 9))
        #expect(refs(l) == ["b1", "b2"])
        #expect(asked(l, now: nov(11, 20)) == ["b1", "b2"])
        #expect(moved(l, now: nov(11, 20)) == 0)
    }

    // MARK: Par cierto: como siempre

    @Test func singlePairOfDifferentDaysIsStillChangedInPlace() {
        var l = baseAtTen()
        l.noteSavingsRefresh(syncedAt: nov(10, 10, 0, 30))
        reconcile(&l, [pending("p1")], now: nov(10, 13))
        let original = id(l, "p1")
        reconcile(&l, [booked("b1", day: 12)], now: nov(12, 9))
        #expect(refs(l) == ["b1"])
        #expect(id(l, "b1") == original)
        #expect(moved(l, now: nov(12, 20)) == 2_000)
        #expect(asked(l, now: nov(12, 20)).isEmpty)
        #expect(!encodedSavings(l).contains("settledTransferIDs"))
    }

    @Test func sameAmountOnConsecutiveDaysNeverAsksAndNeverMiscounts() {
        // Un traspaso igual cada día, todos posteriores a la base, con una consulta al día: en cada una se va el pendiente de
        // ayer, llega su apuntado y aparece el pendiente de hoy. Nunca hay par cierto (salvo el último), nunca se pregunta y
        // el saldo cuenta siempre cada traspaso una vez.
        var l = baseAtTen()
        l.noteSavingsRefresh(syncedAt: nov(10, 10, 0, 30))
        reconcile(&l, [pending("p1", day: 11)], now: nov(11, 9))
        #expect(moved(l, now: nov(11, 20)) == 2_000)
        reconcile(&l, [booked("b1", day: 12), pending("p2", day: 12)], now: nov(12, 9))
        #expect(refs(l) == ["b1", "p2"])
        #expect(moved(l, now: nov(12, 20)) == 4_000)
        #expect(asked(l, now: nov(12, 20)).isEmpty)
        reconcile(&l, [booked("b1", day: 12), booked("b2", day: 13), pending("p3", day: 13)], now: nov(13, 9))
        #expect(refs(l) == ["b1", "b2", "p3"])
        #expect(moved(l, now: nov(13, 20)) == 6_000)
        #expect(asked(l, now: nov(13, 20)).isEmpty)
        reconcile(&l, [booked("b1", day: 12), booked("b2", day: 13), booked("b3", day: 14)], now: nov(14, 9))
        #expect(refs(l) == ["b1", "b2", "b3"])
        #expect(moved(l, now: nov(14, 20)) == 6_000)
        #expect(asked(l, now: nov(14, 20)).isEmpty)
        // Sin nada pendiente, la cuenta se escribe sin campos de más.
        #expect(!encodedSavings(l).contains("settledTransferIDs"))
        #expect(!encodedSavings(l).contains("unsureTransferIDs"))
        #expect(!encodedSavings(l).contains("transferAnswers"))
    }

    // MARK: N3 · marcas

    @Test func marksFollowOnlyWhenAllCandidatesShareThem() {
        // Dos pendientes «no es mío» con la misma nota se van y llega un apuntado: la marca y la nota pasan.
        var l = baseAtTen()
        l.noteSavingsRefresh(syncedAt: nov(10, 10, 0, 30))
        reconcile(&l, [pending("p1"), pending("p2")], now: nov(10, 13))
        for ref in ["p1", "p2"] {
            l.setFlaggedNotMine(true, for: id(l, ref)!)
            l.setNote("de otro", for: id(l, ref)!)
        }
        reconcile(&l, [booked("b1")], now: nov(11, 9))
        #expect(refs(l) == ["b1"])
        #expect(row(l, "b1")?.flaggedNotMine == true)
        #expect(row(l, "b1")?.note == "de otro")
        #expect(moved(l, now: nov(11, 20)) == 0)
        #expect(asked(l, now: nov(11, 20)).isEmpty)
    }

    @Test func aMarkOnOnlyOneCandidateIsNotCarriedAndTheRowIsAsked() {
        var l = baseAtTen()
        l.noteSavingsRefresh(syncedAt: nov(10, 10, 0, 30))
        reconcile(&l, [pending("p1"), pending("p2")], now: nov(10, 13))
        l.setFlaggedNotMine(true, for: id(l, "p1")!)
        l.setNote("de otro", for: id(l, "p1")!)
        #expect(moved(l, now: nov(10, 20)) == 2_000)
        reconcile(&l, [booked("b1")], now: nov(11, 9))
        #expect(refs(l) == ["b1"])
        #expect(row(l, "b1")?.flaggedNotMine == false)
        #expect(row(l, "b1")?.note == nil)
        #expect(asked(l, now: nov(11, 20)) == ["b1"])
        #expect(moved(l, now: nov(11, 20)) == 0)
    }

    @Test func certainPairKeepsItsMarksInPlace() {
        var l = baseAtTen()
        l.noteSavingsRefresh(syncedAt: nov(10, 10, 0, 30))
        reconcile(&l, [pending("p1")], now: nov(10, 13))
        l.setFlaggedNotMine(true, for: id(l, "p1")!)
        reconcile(&l, [booked("b1")], now: nov(11, 9))
        #expect(refs(l) == ["b1"])
        #expect(row(l, "b1")?.flaggedNotMine == true)
        #expect(moved(l, now: nov(11, 20)) == 0)
    }
}

// MARK: - La consulta al guardar nunca se queda la última automática libre

private func limitedLink(_ queries: [(Date, QuotaKind)]) -> BankLinkInfo {
    var link = BankLinkInfo(connectedAt: nov(1), consentValidUntil: nov(30))
    link.historyLoaded = true
    for (at, kind) in queries {
        link = link.recordingAttempt(at: at, kind: kind).recordingSuccess(at: at)
    }
    return link
}

private func fetches(_ link: BankLinkInfo, _ trigger: SyncTrigger, at now: Date) -> Bool {
    if case .fetch = SyncPolicy.decide(link, trigger: trigger, now: now, calendar: madrid, localCalendar: madrid) { return true }
    return false
}

@Suite struct SavingsBaselineReserveTests {
    private let trigger = SyncPolicy.savingsBaselineTrigger

    @Test func itNeverTakesTheLastFreeAutomaticSlot() {
        // Dos automáticas en 24 h: queda UNA automática libre, que es para la próxima primera apertura. La de guardar se
        // salta (lo del día de la base se preguntará); la del dueño y la primera apertura de mañana siguen teniendo sitio.
        let two = limitedLink([(nov(20, 9), .firstOpen), (nov(20, 14), .open)])
        #expect(!fetches(two, trigger, at: nov(20, 18)))
        if case .skip(.budgetUsed) = SyncPolicy.decide(two, trigger: trigger, now: nov(20, 18), calendar: madrid,
                                                       localCalendar: madrid) {
        } else {
            Issue.record("Con dos automáticas debía saltarse por cupo")
        }
        #expect(fetches(two, .manual, at: nov(20, 18)))
        #expect(fetches(two, .appOpen, at: nov(21, 6)))
    }

    @Test func withOneAutomaticQueryItRuns() {
        let one = limitedLink([(nov(20, 9), .firstOpen), (nov(20, 12), .manual)])
        #expect(fetches(one, trigger, at: nov(20, 18)))
        // Y aun con la de guardar anotada (automática), la primera apertura de mañana encuentra sitio.
        let after = one.recordingAttempt(at: nov(20, 18), kind: .open).recordingSuccess(at: nov(20, 18))
        #expect(fetches(after, .appOpen, at: nov(21, 6)))
        #expect(!fetches(after, trigger, at: nov(20, 20)))
    }

    @Test func itStillWaitsTheHundredAndTwentySeconds() {
        let one = limitedLink([(nov(20, 9), .firstOpen)])
        #expect(!fetches(one, trigger, at: nov(20, 9, 1, 59)))
        #expect(fetches(one, trigger, at: nov(20, 9, 2)))
    }
}
