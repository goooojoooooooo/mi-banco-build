import Foundation
import Testing
@testable import MiBancoCore

// Remunerada 2, ronda de arreglos 1: guardar en el editor no se traga los traspasos por confirmar, la respuesta sigue al
// traspaso cuando Revolut apunta el pendiente con otra clave, lo que trae una consulta tardía se pregunta, el resumen
// cuadra y la pregunta dice de qué traspaso habla.

private let madrid: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Europe/Madrid")!
    return c
}()

private func nov(_ day: Int, _ hour: Int = 12, _ minute: Int = 0, _ second: Int = 0) -> Date {
    madrid.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute, second: second))!
}

private func row(_ cents: Int, _ day: Int, imported: Date, ref: String = UUID().uuidString) -> Movement {
    Movement(bank: .rev, amountCents: cents, merchant: "To Cuenta Remunerada", kind: .payment, source: .bank, date: nov(day),
             bankRef: ref, bankStatus: .booked, importedAt: imported, dayOnly: true, firstSeenStatus: .booked)
}

/// Base de 1.000,00 € el día 10 a las 10:00, sin interés.
private func ledger(_ movements: [Movement] = [], rate: Int? = nil) -> Ledger {
    var l = Ledger(state: LedgerState(movements: movements))
    l.setSavings(balanceCents: 100_000, annualRateBasisPoints: rate, now: nov(10, 10))
    return l
}

private func moved(_ l: Ledger, now: Date = nov(10, 20)) -> Int? {
    l.savingsBalance(now: now).map { $0.cents - 100_000 }
}

private func record(_ ref: String, _ cents: Int, _ timing: RecordTiming, status: BankStatus) -> BankRecord {
    BankRecord(ref: ref, bank: .rev, amountCents: cents, timing: timing, status: status, merchant: "To Cuenta Remunerada")
}

private func reconcile(_ l: inout Ledger, _ records: [BankRecord], now: Date) {
    _ = l.reconcile(records, bank: .rev, channel: .bank, coverage: DateInterval(start: nov(1, 0), end: now), now: now,
                    calendar: madrid)
}

@Suite struct SavingsConfirmRound1Tests {

    // MARK: Crítico 1 · guardar en el editor

    @Test func savingTheSameBalanceKeepsTheBaselineAndTheQuestion() throws {
        let twenty = row(-2_000, 10, imported: nov(10, 10, 40))
        var l = ledger([twenty])
        let other = row(-3_000, 10, imported: nov(10, 10, 50))
        l.state.movements.append(other)
        l.answerSavingsTransfer(id: other.id, alreadyIncluded: false)
        let before = try #require(l.state.savings)
        let shown = try #require(l.savingsBalance(now: nov(10, 20))).cents
        // Guardar sin tocar nada (lo que el editor precarga): ni base nueva ni respuestas perdidas.
        #expect(!l.savingsSaveStartsNewBaseline(balanceCents: shown, now: nov(10, 20)))
        #expect(l.saveSavings(balanceCents: shown, annualRateBasisPoints: nil, now: nov(10, 20)) == false)
        #expect(l.state.savings == before)
        #expect(l.savingsTransfersToConfirm(now: nov(10, 20)).map(\.id) == [twenty.id])
        // Cambiar solo el interés: misma base, mismas respuestas, la pregunta sigue.
        #expect(l.saveSavings(balanceCents: shown, annualRateBasisPoints: 200, now: nov(10, 20)) == false)
        #expect(l.state.savings?.baselineAt == before.baselineAt)
        #expect(l.state.savings?.transferAnswers == before.transferAnswers)
        #expect(l.state.savings?.annualRateBasisPoints == 200)
        #expect(l.savingsTransfersToConfirm(now: nov(10, 20)).map(\.id) == [twenty.id])
    }

    @Test func aNewBalanceIsANewBaselineThatIncludesThePendingTransfers() throws {
        let twenty = row(-2_000, 10, imported: nov(10, 10, 40))
        var l = ledger([twenty])
        #expect(l.savingsSaveStartsNewBaseline(balanceCents: 102_000, now: nov(10, 20)))
        #expect(l.saveSavings(balanceCents: 102_000, annualRateBasisPoints: nil, now: nov(10, 20)) == true)
        #expect(l.state.savings?.baselineAt == nov(10, 20))
        // El saldo nuevo ya los incluye: no se suman ni se preguntan.
        #expect(l.savingsBalance(now: nov(10, 21))?.cents == 102_000)
        #expect(l.savingsTransfersToConfirm(now: nov(10, 21)).isEmpty)
        // Sin remunerada puesta, guardar siempre es una base nueva.
        var empty = Ledger(state: LedgerState())
        #expect(empty.savingsSaveStartsNewBaseline(balanceCents: 1, now: nov(10, 20)))
        #expect(empty.saveSavings(balanceCents: 1, annualRateBasisPoints: nil, now: nov(10, 20)) == true)
    }

    // MARK: Importante 3 · el par pendiente↔apuntado con otra clave

    @Test func answeredPendingFollowsItsBookedRowSameDay() {
        var l = ledger()
        reconcile(&l, [record("p1", -2_000, .transactionDay(nov(10)), status: .pending)], now: nov(10, 10, 40))
        let pending = l.savingsTransfersToConfirm(now: nov(10, 20))
        #expect(pending.count == 1)
        l.answerSavingsTransfer(id: pending[0].id, alreadyIncluded: false)
        #expect(moved(l) == 2_000)
        // Llega el apuntado con otra clave (el pendiente aún está) y después el pendiente desaparece.
        reconcile(&l, [record("p1", -2_000, .transactionDay(nov(10)), status: .pending),
                       record("b1", -2_000, .transactionDay(nov(10)), status: .booked)], now: nov(10, 15))
        #expect(moved(l) == 2_000)
        reconcile(&l, [record("b1", -2_000, .transactionDay(nov(10)), status: .booked)], now: nov(10, 18))
        #expect(l.state.movements.count == 1)
        #expect(moved(l) == 2_000)
        #expect(l.savingsTransfersToConfirm(now: nov(10, 20)).isEmpty)
        // La respuesta del pendiente borrado no se queda huérfana.
        #expect(l.state.savings?.transferAnswers?.count == 1)
    }

    @Test func alreadyIncludedPendingNeverCountsWhenBookedNextDay() {
        var l = ledger()
        reconcile(&l, [record("p1", -2_000, .transactionDay(nov(10)), status: .pending)], now: nov(10, 10, 40))
        l.answerSavingsTransfer(id: l.savingsTransfersToConfirm(now: nov(10, 20))[0].id, alreadyIncluded: true)
        reconcile(&l, [record("p1", -2_000, .transactionDay(nov(10)), status: .pending),
                       record("b1", -2_000, .bookingDay(nov(11)), status: .booked)], now: nov(11, 9))
        reconcile(&l, [record("b1", -2_000, .bookingDay(nov(11)), status: .booked)], now: nov(11, 12))
        #expect(l.state.movements.count == 1)
        #expect(moved(l, now: nov(11, 20)) == 0)
        #expect(l.savingsTransfersToConfirm(now: nov(11, 20)).isEmpty)
    }

    @Test func pendingInsideTheBaselineKeepsItsBookedRowOut() {
        // El pendiente se vio antes de poner la base (ya estaba dentro); el apuntado llega al día siguiente con otra clave
        // y el pendiente desaparece: sigue sin contar.
        var l = Ledger(state: LedgerState())
        _ = l.reconcile([record("p1", -2_000, .transactionDay(nov(10)), status: .pending)], bank: .rev, channel: .bank,
                        coverage: DateInterval(start: nov(1, 0), end: nov(10, 9)), now: nov(10, 9), calendar: madrid)
        l.setSavings(balanceCents: 100_000, annualRateBasisPoints: nil, now: nov(10, 10))
        reconcile(&l, [record("p1", -2_000, .transactionDay(nov(10)), status: .pending),
                       record("b1", -2_000, .bookingDay(nov(11)), status: .booked)], now: nov(11, 9))
        #expect(moved(l, now: nov(11, 20)) == 0)
        reconcile(&l, [record("b1", -2_000, .bookingDay(nov(11)), status: .booked)], now: nov(11, 12))
        #expect(moved(l, now: nov(11, 20)) == 0)
        #expect(l.savingsTransfersToConfirm(now: nov(11, 20)).isEmpty)
    }

    @Test func answeringTheBookedRowOfAPairStoresBothIDs() {
        let pending = Movement(bank: .rev, amountCents: -2_000, merchant: "To Cuenta Remunerada", kind: .payment, source: .bank,
                               date: nov(10), bankRef: "p1", bankStatus: .pending, importedAt: nov(10, 10, 40), dayOnly: true,
                               firstSeenStatus: .pending)
        let booked = row(-2_000, 10, imported: nov(10, 15), ref: "b1")
        var l = ledger([pending, booked])
        #expect(l.savingsTransfersToConfirm(now: nov(10, 20)).map(\.id) == [booked.id])
        l.answerSavingsTransfer(id: booked.id, alreadyIncluded: true)
        #expect(l.state.savings?.transferAnswers?[pending.id.uuidString] == .alreadyIncluded)
        #expect(l.state.savings?.transferAnswers?[booked.id.uuidString] == .alreadyIncluded)
        // Respuestas de movimientos que ya no están se quitan al responder otra.
        l.state.movements.removeAll { $0.id == pending.id }
        let next = row(-500, 10, imported: nov(10, 16))
        l.state.movements.append(next)
        l.answerSavingsTransfer(id: next.id, alreadyIncluded: false)
        #expect(l.state.savings?.transferAnswers?[pending.id.uuidString] == nil)
    }

    // MARK: Consulta de después de guardar tardía

    @Test func whatALateSaveTimeSyncBringsIsAsked() {
        // La consulta que cubre la base acabó 2 minutos después de ponerla (reintento tras los 120 s): lo que trajo pudo
        // hacerse después de la base. Se pregunta; lo que llega después de ella suma solo.
        let inLateSync = row(-2_000, 10, imported: nov(10, 10, 2))
        let afterIt = row(-700, 10, imported: nov(10, 15))
        var l = ledger([inLateSync, afterIt])
        l.noteSavingsRefresh(syncedAt: nov(10, 10, 2))
        #expect(l.state.savings?.coveredThrough == nov(10, 10, 2))
        #expect(moved(l) == 700)
        #expect(l.savingsTransfersToConfirm(now: nov(10, 20)).map(\.id) == [inLateSync.id])
        // Si acabó dentro de los 60 s, lo que trajo ya estaba dentro (como antes).
        var quick = ledger([row(-2_000, 10, imported: nov(10, 10, 0, 50))])
        quick.noteSavingsRefresh(syncedAt: nov(10, 10, 0, 50))
        #expect(moved(quick) == 0)
        #expect(quick.savingsTransfersToConfirm(now: nov(10, 20)).isEmpty)
    }

    // MARK: Menores

    @Test func summaryChangeCountsPendingTransfersAsLeftRevolut() {
        // Revolut bajó 1.000,00 € y la remunerada aún no los suma (por confirmar): el total bajó de verdad.
        let move = row(-100_000, 10, imported: nov(10, 10, 30))
        var l = Ledger(state: LedgerState(balances: [.rev: ManualBalance(cents: 200_000, setAt: nov(10, 9), origin: .manual)],
                                          movements: [move]))
        l.setSavings(balanceCents: 500_000, annualRateBasisPoints: nil, now: nov(10, 10))
        func change() -> Int {
            briefingInput(state: l.state, portfolio: nil, book: AccountBook(),
                          record: BriefingRecord(shownAt: nov(10, 8), since: nov(10, 8)), isFirst: false,
                          now: nov(10, 20), calendar: madrid).totalChangeCents
        }
        let pendingChange = change()
        l.answerSavingsTransfer(id: move.id, alreadyIncluded: false)
        // Al sumarlo, el traspaso solo cambió de cuenta: el cambio del total sube exactamente lo que se suma.
        #expect(change() - pendingChange == 100_000)
    }

    @Test func questionNamesTheTransfer() {
        let twenty = row(-2_000, 10, imported: nov(10, 10, 40))
        #expect(savingsConfirmQuestion(twenty, baselineAt: nov(10, 10), now: nov(10, 20), hidden: false)
                == "¿El traspaso de 20,00\u{00A0}€ de hoy ya estaba en el saldo que pusiste?")
        #expect(savingsConfirmQuestion(twenty, baselineAt: nov(10, 10), now: nov(10, 20), hidden: true)
                == "¿El traspaso de hoy ya estaba en el saldo que pusiste?")
        #expect(savingsConfirmQuestion(twenty, baselineAt: nov(10, 10), now: nov(12, 9), hidden: false)
                == "¿El traspaso de 20,00\u{00A0}€ del 10 de noviembre ya estaba en el saldo que pusiste?")
        let hiddenOtherDay = savingsConfirmQuestion(twenty, baselineAt: nov(10, 10), now: nov(12, 9), hidden: true)
        #expect(hiddenOtherDay == "¿El traspaso del día en que pusiste el saldo ya estaba en él?")
        #expect(hiddenOtherDay.rangeOfCharacter(from: .decimalDigits) == nil)
    }
}
