import Foundation
import Testing
@testable import MiBancoCore

// Remunerada 2, ronda de arreglos 2: la DUDA también pasa del pendiente a su apuntado (aunque llegue con otra clave, el
// mismo día o el siguiente, en la misma consulta o en otra posterior), y «Guardar» sin tocar nada nunca pone una base nueva
// aunque haya pasado la medianoche.

private let madrid: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Europe/Madrid")!
    return c
}()

private func nov(_ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
    madrid.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
}

private func record(_ ref: String, _ cents: Int, _ timing: RecordTiming, status: BankStatus) -> BankRecord {
    BankRecord(ref: ref, bank: .rev, amountCents: cents, timing: timing, status: status, merchant: "To Cuenta Remunerada")
}

private func pending(_ day: Int = 10) -> BankRecord { record("p1", -2_000, .transactionDay(nov(day)), status: .pending) }
private func booked(_ timing: RecordTiming = .transactionDay(nov(10))) -> BankRecord {
    record("b1", -2_000, timing, status: .booked)
}

private func reconcile(_ l: inout Ledger, _ records: [BankRecord], now: Date) {
    _ = l.reconcile(records, bank: .rev, channel: .bank, coverage: DateInterval(start: nov(1, 0), end: now), now: now,
                    calendar: madrid)
}

/// Base de 1.000,00 € el día 10 a las 10:00.
private func ledger() -> Ledger {
    var l = Ledger(state: LedgerState())
    l.setSavings(balanceCents: 100_000, annualRateBasisPoints: nil, now: nov(10, 10))
    return l
}

private func moved(_ l: Ledger, now: Date) -> Int? {
    l.savingsBalance(now: now).map { $0.cents - 100_000 }
}

@Suite struct SavingsConfirmRound2Tests {

    // MARK: Nueva 1 · la duda pasa al apuntado

    @Test func lateRetryDoubtFollowsTheBookedRowWithAnotherKey() {
        // El reintento de las 10:02 trae el pendiente: por confirmar. Por la tarde llega el apuntado con otra clave y
        // después el pendiente desaparece: sigue por confirmar y el saldo no cambia hasta que el dueño responde.
        var l = ledger()
        reconcile(&l, [pending()], now: nov(10, 10, 2))
        l.noteSavingsRefresh(syncedAt: nov(10, 10, 2))
        #expect(l.savingsTransfersToConfirm(now: nov(10, 20)).count == 1)
        reconcile(&l, [pending(), booked()], now: nov(10, 14))
        #expect(l.savingsTransfersToConfirm(now: nov(10, 20)).count == 1)
        #expect(moved(l, now: nov(10, 20)) == 0)
        reconcile(&l, [booked()], now: nov(10, 18))
        #expect(l.state.movements.count == 1)
        let asked = l.savingsTransfersToConfirm(now: nov(10, 20))
        #expect(asked.map(\.bankRef) == ["b1"])
        #expect(moved(l, now: nov(10, 20)) == 0)
        // Al día siguiente sigue igual: nunca pasa a «claramente posterior».
        #expect(moved(l, now: nov(11, 20)) == 0)
        l.answerSavingsTransfer(id: asked[0].id, alreadyIncluded: false)
        #expect(moved(l, now: nov(10, 20)) == 2_000)
    }

    @Test func doubtFollowsABookedRowDatedTheNextDayWithoutAnySync() {
        var l = ledger()
        reconcile(&l, [pending()], now: nov(10, 10, 40))
        #expect(l.state.savings?.coveredThrough == nil)
        reconcile(&l, [pending(), booked(.bookingDay(nov(11)))], now: nov(11, 9))
        reconcile(&l, [booked(.bookingDay(nov(11)))], now: nov(11, 12))
        #expect(l.state.movements.count == 1)
        #expect(l.savingsTransfersToConfirm(now: nov(11, 20)).map(\.bankRef) == ["b1"])
        #expect(moved(l, now: nov(11, 20)) == 0)
    }

    // MARK: Nueva 2 · el apuntado llega en una consulta posterior

    @Test func doubtSurvivesWhenTheBookedRowArrivesInALaterSync() {
        var l = ledger()
        reconcile(&l, [pending()], now: nov(10, 10, 40))
        // El banco deja de dar el pendiente y aún no da el apuntado.
        reconcile(&l, [], now: nov(10, 14))
        #expect(l.state.movements.isEmpty)
        #expect(l.state.savings?.waitingTransfers?.count == 1)
        reconcile(&l, [booked(.bookingDay(nov(11)))], now: nov(11, 9))
        #expect(l.savingsTransfersToConfirm(now: nov(11, 20)).map(\.bankRef) == ["b1"])
        #expect(moved(l, now: nov(11, 20)) == 0)
        // Emparejado: sale de la lista de espera.
        #expect(l.state.savings?.waitingTransfers == nil)
    }

    @Test func answerSurvivesWhenTheBookedRowArrivesInALaterSync() {
        // Ronda 3 (regla del controlador): por la lista de espera el emparejamiento es solo por importe, así que «Sí, ya
        // estaba» llega como DUDA: se vuelve a preguntar, nunca se decide en silencio.
        var l = ledger()
        reconcile(&l, [pending()], now: nov(10, 10, 40))
        l.answerSavingsTransfer(id: l.savingsTransfersToConfirm(now: nov(10, 20))[0].id, alreadyIncluded: true)
        reconcile(&l, [], now: nov(10, 14))
        reconcile(&l, [booked(.bookingDay(nov(12)))], now: nov(12, 9))
        #expect(l.savingsTransfersToConfirm(now: nov(12, 20)).map(\.bankRef) == ["b1"])
        #expect(moved(l, now: nov(12, 20)) == 0)
    }

    @Test func waitingListIsDroppedAfterTenDays() {
        var l = ledger()
        reconcile(&l, [pending()], now: nov(10, 10, 40))
        reconcile(&l, [], now: nov(10, 14))
        // Once días después: ya no espera a nadie. El que llegue se juzga solo (día posterior: suma).
        reconcile(&l, [record("b9", -2_000, .bookingDay(nov(21)), status: .booked)], now: nov(21, 15))
        #expect(l.state.savings?.waitingTransfers == nil)
        #expect(moved(l, now: nov(21, 20)) == 2_000)
    }

    @Test func nothingLeftMeansTheAccountEncodesAsBefore() throws {
        var l = ledger()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let first = try encoder.encode(try #require(l.state.savings))
        reconcile(&l, [pending()], now: nov(10, 10, 40))
        reconcile(&l, [], now: nov(10, 14))
        reconcile(&l, [booked(.bookingDay(nov(11)))], now: nov(11, 9))
        // La duda vive ahora en el apuntado; al borrarlo, la cuenta vuelve a escribirse byte a byte como antes.
        l.deleteMovement(id: l.state.movements[0].id)
        #expect(try encoder.encode(try #require(l.state.savings)) == first)
        #expect(!String(decoding: first, as: UTF8.self).contains("unsureTransferIDs"))
        #expect(!String(decoding: first, as: UTF8.self).contains("waitingTransfers"))
    }

    // MARK: Nueva 3 · medianoche

    @Test func savingUntouchedAcrossMidnightKeepsTheBaseline() throws {
        var l = Ledger(state: LedgerState())
        l.setSavings(balanceCents: 100_000, annualRateBasisPoints: 200, now: nov(10, 10))
        // La hoja se abrió a las 23:59 con lo que se veía; se pulsa «Guardar» a las 00:01, cuando ya hay un día de interés.
        let shown = try #require(l.savingsBalance(now: nov(10, 23, 59))).cents
        #expect(try #require(l.savingsBalance(now: nov(11, 0, 1))).cents != shown)
        #expect(!l.savingsSaveStartsNewBaseline(balanceCents: shown, now: nov(11, 0, 1), shownCents: shown))
        #expect(l.saveSavings(balanceCents: shown, annualRateBasisPoints: 200, now: nov(11, 0, 1), shownCents: shown) == false)
        #expect(l.state.savings?.baselineAt == nov(10, 10))
        // Otro importe sí es una base nueva.
        #expect(l.saveSavings(balanceCents: shown + 1, annualRateBasisPoints: 200, now: nov(11, 0, 1), shownCents: shown) == true)
    }
}
