import Foundation
import Testing
@testable import MiBancoCore

private let cal: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Europe/Madrid")!
    c.locale = Locale(identifier: "es_ES")
    return c
}()

private func nov(_ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
    cal.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
}

@Suite struct NyxRound2Tests {
    /// Ronda 2 (m-6 de la re-revisión B): un movimiento que entra por la consulta al banco de un aviso sin importe y
    /// después se fusiona con un aviso con importe pasa DOS veces por el momento «aviso» con el mismo `movementID`.
    /// La segunda pasada no vuelve a avisar: las observaciones llevan la id del movimiento y la memoria ya las conoce.
    @Test func unMovimientoAnunciadoDosVecesSoloAvisaUnaVez() {
        let id = UUID()
        let fromBank = Movement(id: id, bank: .rev, amountCents: -60_000, merchant: "Mercadona", kind: .payment,
                                source: .bank, date: nov(26, 10), isShop: true)
        var memory = NyxMemory()

        func pass(_ m: Movement, at now: Date) -> [NyxDecision] {
            let state = LedgerState(balances: [:], movements: [m], unread: [])
            let observations = nyxMoneyObservations(state: state, book: AccountBook(), newMovementIDs: [m.id],
                                                    moment: .notice, now: now, calendar: cal,
                                                    publishedInstantAlertIDs: [])
            let decisions = nyxDecide(observations, memory: memory, talk: .whenItMatters, moment: .notice,
                                      appActive: false, mutedMerchants: [], alertSettings: AlertSettings(),
                                      now: now, calendar: cal)
            memory.apply(decisions, now: now)
            return decisions
        }

        let first = pass(fromBank, at: nov(26, 10, 1))
        #expect(first.contains { $0.observation.situation == .largePayment && $0.delivery.interrupts })
        let interruptionsAfterFirst = memory.interruptions.count
        #expect(interruptionsAfterFirst == 1)

        // La fusión con el aviso con importe: el mismo movimiento (misma id), ahora desde el aviso.
        var merged = fromBank
        merged.source = .notification
        let second = pass(merged, at: nov(26, 10, 3))
        #expect(second.isEmpty, "La segunda pasada volvió a decidir: \(second.map(\.observation.id))")
        #expect(memory.interruptions.count == interruptionsAfterFirst)
        #expect(memory.entries.filter { $0.id.hasSuffix(id.uuidString) }.count == 1)
    }
}
