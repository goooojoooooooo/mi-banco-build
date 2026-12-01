import Foundation
import Testing
@testable import MiBancoCore

// Integración, unión con plan-1 (la cuenta remunerada 2). La consulta que sigue a poner el saldo de la remunerada
// (`SyncTrigger.savingsBaseline`) sigue la misma reserva de la mañana que la consulta por aviso (`.notice`): solo se hace
// si deja el hueco de la primera apertura del día (la de hoy, si aún falta, y la de mañana) y nunca gasta la consulta
// que se guarda para el dueño. Las demás reglas de cada lado no cambian: tope de 4 en 24 h móviles, 3 automáticas, y
// la suya de la remunerada (120 s desde la última que llegó al banco y nunca la última automática libre).

private let madrid: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Europe/Madrid")!
    return c
}()

private func nov(_ day: Int, _ hour: Int = 12, _ minute: Int = 0, _ second: Int = 0) -> Date {
    madrid.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute, second: second))!
}

private func limitedLink(_ queries: [(Date, QuotaKind)]) -> BankLinkInfo {
    var link = BankLinkInfo(connectedAt: nov(1), consentValidUntil: nov(30))
    link.historyLoaded = true
    for (at, kind) in queries {
        link = link.recordingAttempt(at: at, kind: kind).recordingSuccess(at: at)
    }
    return link
}

private func decision(_ link: BankLinkInfo, _ trigger: SyncTrigger, at now: Date, psu: Bool = false) -> SyncDecision {
    SyncPolicy.decide(link, trigger: trigger, now: now, calendar: madrid, localCalendar: madrid, hasPSUHeaders: psu)
}

private func fetches(_ link: BankLinkInfo, _ trigger: SyncTrigger, at now: Date, psu: Bool = false) -> Bool {
    if case .fetch = decision(link, trigger, at: now, psu: psu) { return true }
    return false
}

@Suite struct SavingsBaselineMorningReserveTests {
    private let trigger = SyncPolicy.savingsBaselineTrigger

    @Test func itNeverSpendsTheSlotKeptForTheOwner() {
        // Una automática y dos a mano en 24 h: con la de guardar serían 4, y ni el dueño ni la primera apertura de mañana
        // (desde las 05:00, cuando la de las 06:00 aún cuenta) tendrían sitio. Se salta.
        let mixed = limitedLink([(nov(20, 6), .firstOpen), (nov(20, 10), .manual), (nov(20, 14), .manual)])
        #expect(!fetches(mixed, trigger, at: nov(20, 15)))
        if case .skip(.budgetUsed) = decision(mixed, trigger, at: nov(20, 15)) {
        } else {
            Issue.record("La consulta al guardar debía saltarse por cupo")
        }
        // El hueco del dueño sigue libre, y la primera apertura de mañana encuentra el suyo.
        #expect(fetches(mixed, .manual, at: nov(20, 15)))
        #expect(fetches(mixed, .appOpen, at: nov(21, 5, 30)))
    }

    @Test func itLeavesRoomForTodaysFirstOpenWhenItIsStillPending() {
        // Hoy aún no hubo primera apertura (solo una consulta por aviso y una a mano). La de guardar se salta: con ella y
        // con la primera apertura de hoy, la primera de mañana no tendría una automática libre.
        let pending = limitedLink([(nov(20, 6), .notice), (nov(20, 7), .manual)])
        #expect(!fetches(pending, trigger, at: nov(20, 8)))
        #expect(fetches(pending, .appOpen, at: nov(20, 8)))
        // Sin nada en las 24 h sí se hace, y la primera apertura de hoy sigue teniendo sitio después.
        let empty = limitedLink([])
        #expect(fetches(empty, trigger, at: nov(20, 8)))
        let after = empty.recordingAttempt(at: nov(20, 8), kind: SyncPolicy.quotaKind(empty, trigger: trigger, now: nov(20, 8),
                                                                                    localCalendar: madrid))
            .recordingSuccess(at: nov(20, 8))
        #expect(SyncPolicy.quotaKind(after, trigger: .appOpen, now: nov(20, 8, 5), localCalendar: madrid) == .firstOpen)
        #expect(fetches(after, .appOpen, at: nov(20, 8, 5)))
    }

    @Test func withRoomItStillRunsAsBefore() {
        // La app se abrió a las 09:00 y el dueño pone el saldo a las 09:05: se hace (120 s, sin esperar las 4 h).
        let one = limitedLink([(nov(20, 9), .firstOpen)])
        #expect(fetches(one, trigger, at: nov(20, 9, 5)))
        #expect(!fetches(one, trigger, at: nov(20, 9, 1, 59)))
        // Con cabeceras PSU (el dueño delante) no pasa por el cupo: solo los 120 s.
        let full = limitedLink([(nov(20, 6), .firstOpen), (nov(20, 10), .manual), (nov(20, 14), .manual)])
        #expect(fetches(full, trigger, at: nov(20, 15), psu: true))
    }

    @Test func aNoticeAndASavingsQueryShareTheAutomaticSlots() {
        // La de guardar se anota como automática (`.open`): una consulta por aviso posterior no se queda con el hueco de
        // la primera apertura de mañana…
        let saved = limitedLink([(nov(20, 9), .firstOpen), (nov(20, 9, 5), .open)])
        #expect(!fetches(saved, .notice, at: nov(20, 12)))
        // …y con una consulta por aviso ya hecha, la de guardar tampoco (sería la última automática libre).
        let noticed = limitedLink([(nov(20, 9), .firstOpen), (nov(20, 10), .notice)])
        #expect(!fetches(noticed, trigger, at: nov(20, 12)))
        // Cada una se anota una sola vez, con su tipo.
        let both = limitedLink([(nov(20, 10), .notice)])
            .recordingAttempt(at: nov(20, 12), kind: SyncPolicy.quotaKind(limitedLink([]), trigger: trigger, now: nov(20, 12),
                                                                        localCalendar: madrid))
        #expect(both.quotaWindow(now: nov(20, 13)).map(\.kind) == [.notice, .open])
    }

    /// Todas las combinaciones de hasta cuatro consultas (de cualquier tipo) entre las 06:00 y las 12:00: siempre que la de
    /// guardar se hace a las 15:00, después siguen teniendo sitio la del dueño, la primera apertura de hoy (si faltaba) y
    /// la primera apertura de mañana; y nunca se pasa de 4 en 24 h ni de 3 automáticas.
    @Test func wheneverItRunsTheFirstOpenAndTheOwnerKeepTheirSlots() {
        let kinds: [QuotaKind?] = [nil, .firstOpen, .open, .background, .manual, .notice]
        let hours = [6, 8, 10, 12]
        var ran = 0
        var skipped = 0
        for a in kinds { for b in kinds { for c in kinds { for d in kinds {
            var queries: [(Date, QuotaKind)] = []
            for (hour, kind) in zip(hours, [a, b, c, d]) {
                if let kind { queries.append((nov(20, hour), kind)) }
            }
            let link = limitedLink(queries)
            let label = queries.map { "\($0.1.rawValue)" }.joined(separator: ",")
            guard fetches(link, trigger, at: nov(20, 15)) else {
                skipped += 1
                continue
            }
            ran += 1
            let kind = SyncPolicy.quotaKind(link, trigger: trigger, now: nov(20, 15), localCalendar: madrid)
            let after = link.recordingAttempt(at: nov(20, 15), kind: kind).recordingSuccess(at: nov(20, 15))
            let window = after.quotaWindow(now: nov(20, 15, 3))
            #expect(window.count <= SyncPolicy.perDay - 1, "\(label)")
            #expect(window.filter { $0.kind.isAutomatic }.count <= SyncPolicy.automaticCap - 1, "\(label)")
            #expect(fetches(after, .manual, at: nov(20, 15, 3)), "\(label)")
            if !queries.contains(where: { $0.1 == .firstOpen }) {
                #expect(fetches(after, .appOpen, at: nov(20, 15, 3)), "\(label)")
            }
            #expect(fetches(after, .appOpen, at: nov(21, 5)), "\(label)")
        } } } }
        // La prueba no pasa en vacío: hay combinaciones en que se hace y en que se salta.
        #expect(ran >= 10)
        #expect(skipped > 200)
    }
}
