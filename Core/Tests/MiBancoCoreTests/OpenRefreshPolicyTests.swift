import Foundation
import Testing
@testable import MiBancoCore

// Saldo 2: qué pasa con cada banco al abrir la app (o volver a ella), con y sin cabeceras PSU que se puedan cumplir, con
// el cupo de 4 cada 24 h, la separación, la espera tras 429 y la primera apertura del día. Y lo que se le dice al dueño.

private let madrid: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Europe/Madrid")!
    return c
}()

private func at(_ y: Int, _ mo: Int, _ d: Int, _ h: Int = 0, _ mi: Int = 0, _ s: Int = 0) -> Date {
    madrid.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi, second: s))!
}

private func nov(_ d: Int, _ h: Int, _ mi: Int = 0) -> Date { at(2026, 11, d, h, mi) }

/// Conexión con historial ya cargado, la última lectura buena en `ok` y las consultas con cupo en `log`.
private func link(ok: Date? = nil, attempt: Date? = nil, log: [Date] = []) -> BankLinkInfo {
    var l = BankLinkInfo(connectedAt: at(2026, 11, 1), consentValidUntil: at(2027, 5, 19))
    l.historyLoaded = ok != nil
    l.lastSuccessAt = ok
    l.lastAttemptAt = attempt ?? ok
    l.fetchLog = log
    return l
}

private func fetches(_ d: SyncDecision) -> Bool {
    if case .fetch = d { return true }
    return false
}

private func open(_ l: BankLinkInfo, _ now: Date, psu: Bool = false) -> SyncDecision {
    SyncPolicy.decide(l, trigger: .appOpen, now: now, calendar: madrid, hasPSUHeaders: psu)
}

// MARK: - Con cabeceras que el banco acepta: se actualiza al abrir

@Suite struct OpenWithPresenceTests {
    @Test func returningAfter120SecondsRefreshesEvenWithTheDailyQuotaFull() {
        let l = link(ok: nov(20, 11, 58), log: [nov(20, 8), nov(20, 9), nov(20, 10), nov(20, 11)])
        #expect(fetches(open(l, nov(20, 12), psu: true)))
        #expect(open(l, nov(20, 11, 59), psu: true) == .skip(.fresh))
    }

    @Test func backoffAfter429BlocksTheOpenToo() {
        let l = link(ok: nov(20, 8)).recordingFailure(.rateLimited, at: nov(20, 9))
        #expect(open(l, nov(20, 12), psu: true) == .skip(.waiting(until: nov(20, 15))))
        #expect(open(l, nov(20, 12), psu: false) == .skip(.waiting(until: nov(20, 15))))
        #expect(fetches(open(l, nov(20, 15), psu: true)))
    }
}

// MARK: - Sin cabeceras que se puedan cumplir: cupo de 4 cada 24 h repartido en horas de estar despierto

@Suite struct OpenWithDailyQuotaTests {
    @Test func proposedNumbers() {
        #expect(SyncPolicy.perDay == 4)
        #expect(SyncPolicy.wakingStartHour == 7)
        #expect(SyncPolicy.wakingEndHour == 23)
        #expect(SyncPolicy.quotaOpenSpacing == 5 * 3600)
        #expect(SyncPolicy.sharedQuotaSlots == 2)
    }

    @Test func firstOpenOfTheDayAlwaysRefreshesWhileTheBankLimitAllows() {
        // Ayer se gastaron 3 consultas (la última a las 22:00); hoy a las 07:40 es la primera apertura del día.
        let l = link(ok: nov(19, 22), log: [nov(19, 12), nov(19, 17), nov(19, 22)])
        #expect(fetches(open(l, nov(20, 7, 40))))
    }

    @Test func firstOpenOfTheDayStillRespectsTheBanksFourPerDay() {
        // Ayer se pulsó «Actualizar» a mano 4 veces por la tarde: el banco no deja más hasta que pasen 24 h.
        let l = link(ok: nov(19, 21), log: [nov(19, 18), nov(19, 19), nov(19, 20), nov(19, 21)])
        #expect(open(l, nov(20, 8)) == .skip(.budgetUsed(nextAt: nov(20, 18))))
    }

    @Test func theDayStartsAtSevenSoAnOpenAtTwoInTheMorningIsNotTheFirst() {
        let l = link(ok: nov(19, 23), log: [nov(19, 23)])
        // A las 02:00 sigue siendo «ayer» (desde las 07:00): 3 h desde la última lectura, menos de 5 h.
        #expect(open(l, nov(20, 2)) == .skip(.fresh))
        // A las 07:00 empieza el día: primera apertura.
        #expect(fetches(open(l, nov(20, 7))))
    }

    @Test func firstOpenIsNotRepeatedIfTodaysQueryAlreadyHappened() {
        // Hoy ya se consultó a las 07:30 (en segundo plano o al abrir) y falló sin espera: no se reintenta en bucle.
        let l = link(ok: nov(19, 22), attempt: nov(20, 7, 30), log: [nov(20, 7, 30)])
        #expect(open(l, nov(20, 7, 35)) == .skip(.fresh))
        #expect(open(l, nov(20, 12, 29)) == .skip(.fresh))
        #expect(fetches(open(l, nov(20, 12, 30))))
    }

    @Test func laterOpensWaitFiveHoursSinceTheLastQuery() {
        let l = link(ok: nov(20, 8), log: [nov(20, 8)])
        #expect(open(l, nov(20, 12, 59)) == .skip(.fresh))
        #expect(fetches(open(l, nov(20, 13))))
    }

    @Test func laterOpensNeverTakeTheTwoSlotsKeptForTheFirstOpens() {
        // 08:00 (primera del día) y 13:00: ya van dos en 24 h. La de las 18:00 no se hace: deja sitio a la de mañana.
        let l = link(ok: nov(20, 13), log: [nov(20, 8), nov(20, 13)])
        #expect(open(l, nov(20, 18)) == .skip(.budgetUsed(nextAt: nov(21, 8))))
        // Mañana a las 07:00, primera apertura del día: sí.
        #expect(fetches(open(l, nov(21, 7))))
    }

    @Test func returningSoonAfterAQuotaRefreshDoesNothingAndNeverLoops() {
        var l = link(ok: nov(20, 8), log: [nov(20, 8)])
        var fetched = 0
        var t = nov(20, 8, 2)
        // Volver a la app cada 2 min durante 4 h: ninguna consulta más.
        while t < nov(20, 12) {
            if fetches(open(l, t)) {
                fetched += 1
                l = l.recordingAttempt(at: t)
            }
            t = t.addingTimeInterval(120)
        }
        #expect(fetched == 0)
    }

    @Test func manualRefreshStillUsesTheWholeQuotaWith120Seconds() {
        let l = link(ok: nov(20, 13), log: [nov(20, 8), nov(20, 13)])
        #expect(fetches(SyncPolicy.decide(l, trigger: .manual, now: nov(20, 13, 2), calendar: madrid)))
        #expect(SyncPolicy.decide(l, trigger: .manual, now: nov(20, 13, 1), calendar: madrid) == .skip(.fresh))
    }
}

// MARK: - Segundo plano: solo de día y sin tocar lo que se guarda para el dueño

@Suite struct BackgroundQuotaTests {
    private func bg(_ l: BankLinkInfo, _ now: Date) -> SyncDecision {
        SyncPolicy.decide(l, trigger: .background, now: now, calendar: madrid)
    }

    @Test func neverAtNight() {
        let l = link(ok: nov(19, 15), log: [nov(19, 15)])
        #expect(bg(l, nov(20, 3)) == .skip(.budgetUsed(nextAt: nov(20, 7))))
        #expect(bg(l, nov(19, 23)) == .skip(.budgetUsed(nextAt: nov(20, 7))))
        #expect(fetches(bg(l, nov(20, 7))))
    }

    @Test func keepsThreeHoursSinceTheLastReading() {
        let l = link(ok: nov(20, 9))
        #expect(bg(l, nov(20, 11, 59)) == .skip(.fresh))
        #expect(fetches(bg(l, nov(20, 12))))
    }

    @Test func onlyUsesTheSharedSlots() {
        let l = link(ok: nov(20, 9), log: [nov(20, 6), nov(20, 9)])
        #expect(bg(l, nov(20, 15)) == .skip(.budgetUsed(nextAt: nov(21, 6))))
    }

    @Test func withPresenceHeadersStillQuota() {
        let l = link(ok: nov(20, 9), log: [nov(20, 6), nov(20, 9)])
        #expect(SyncPolicy.decide(l, trigger: .background, now: nov(20, 15), calendar: madrid, hasPSUHeaders: true)
            == .skip(.budgetUsed(nextAt: nov(21, 6))))
    }
}

// MARK: - Propiedad: una semana de uso normal nunca pasa de 4 en 24 h y la primera apertura del día siempre consulta

@Suite struct QuotaWeekSimulationTests {
    @Test func aWeekWithBackgroundEveryHourAndManyOpens() {
        var l = link(ok: nov(9, 22), log: [])
        let openHours: [(Int, Int)] = [(7, 5), (8, 30), (10, 0), (12, 15), (14, 0), (16, 45), (19, 0), (21, 30), (23, 40)]
        var events: [(Date, SyncTrigger)] = []
        for day in 10...16 {
            for h in 0..<24 { events.append((nov(day, h, 20), .background)) }
            for (h, m) in openHours { events.append((nov(day, h, m), .appOpen)) }
        }
        events.sort { $0.0 < $1.0 }
        var firstOpenFetched: [Int: Bool] = [:]
        for (t, trigger) in events {
            let decision = SyncPolicy.decide(l, trigger: trigger, now: t, calendar: madrid)
            let day = madrid.component(.day, from: t)
            let isFirstOpen = trigger == .appOpen && firstOpenFetched[day] == nil
                && madrid.component(.hour, from: t) >= 7
            if fetches(decision) {
                l = l.recordingAttempt(at: t).recordingSuccess(at: t)
                #expect(l.fetchLog.filter { t.timeIntervalSince($0) < 86_400 }.count <= SyncPolicy.perDay)
            }
            if isFirstOpen { firstOpenFetched[day] = fetches(decision) }
        }
        // Cada día, la primera apertura (07:05, antes que el segundo plano de las 07:20) consulta.
        for day in 10...16 {
            #expect(firstOpenFetched[day] == true, "la primera apertura del día \(day) debía consultar")
        }
    }

    @Test func opensOnlyNeverBlockTheNextMorning() {
        var l = link(ok: nov(9, 22), log: [])
        for day in 10...20 {
            var firstOfDay = true
            for (h, m) in [(7, 10), (9, 0), (12, 30), (15, 0), (18, 0), (20, 0), (22, 30)] {
                let t = nov(day, h, m)
                let decision = SyncPolicy.decide(l, trigger: .appOpen, now: t, calendar: madrid)
                if firstOfDay { #expect(fetches(decision), "la primera apertura del día \(day) debía consultar") }
                firstOfDay = false
                if fetches(decision) { l = l.recordingAttempt(at: t).recordingSuccess(at: t) }
            }
        }
    }
}

// MARK: - Cuándo será la próxima consulta con cupo (para decírselo al dueño)

@Suite struct NextQuotaRefreshTests {
    @Test func laterTodayAfterTheSpacing() {
        let l = link(ok: nov(20, 8), log: [nov(20, 8)])
        #expect(SyncPolicy.nextQuotaOpenRefresh(l, now: nov(20, 9), calendar: madrid) == nov(20, 13))
    }

    @Test func tomorrowAtSevenWhenTheSharedSlotsAreUsed() {
        let l = link(ok: nov(20, 13), log: [nov(20, 8), nov(20, 13)])
        #expect(SyncPolicy.nextQuotaOpenRefresh(l, now: nov(20, 18), calendar: madrid) == nov(21, 7))
    }

    @Test func whenTheFourAreUsedItWaitsForTheOldestToExpire() {
        let l = link(ok: nov(19, 21), log: [nov(19, 18), nov(19, 19), nov(19, 20), nov(19, 21)])
        #expect(SyncPolicy.nextQuotaOpenRefresh(l, now: nov(20, 8), calendar: madrid) == nov(20, 18))
    }

    @Test func nowWhenAnOpenWouldRefreshRightAway() {
        let l = link(ok: nov(19, 22), log: [])
        #expect(SyncPolicy.nextQuotaOpenRefresh(l, now: nov(20, 9), calendar: madrid) == nov(20, 9))
    }

    @Test func nilWhenTheConsentIsOver() {
        var l = link(ok: nov(19, 22))
        l.problem = .consentExpired
        #expect(SyncPolicy.nextQuotaOpenRefresh(l, now: nov(20, 9), calendar: madrid) == nil)
    }
}

// MARK: - Cómo se actualiza cada banco al abrir (según lo que pide y lo que el iPhone puede dar sin preguntar a nadie)

@Suite struct OpenRefreshModeTests {
    private let local = ["Psu-User-Agent": "Onyx/1.0 (iOS 26.1)", "Psu-Accept-language": "es-ES"]

    @Test func modes() {
        #expect(bankOpenRefreshMode(required: nil, available: local, presenceRefused: false) == .unknown)
        #expect(bankOpenRefreshMode(required: [], available: local, presenceRefused: false) == .onOpen)
        #expect(bankOpenRefreshMode(required: ["Psu-User-Agent"], available: local, presenceRefused: false) == .onOpen)
        #expect(bankOpenRefreshMode(required: ["Psu-Ip-Address"], available: local, presenceRefused: false) == .dailyQuota)
        #expect(bankOpenRefreshMode(required: ["Psu-User-Agent", "Psu-Ip-Address"], available: local,
                                    presenceRefused: false) == .dailyQuota)
        #expect(bankOpenRefreshMode(required: [], available: local, presenceRefused: true) == .dailyQuota)
        #expect(bankOpenRefreshMode(required: [], available: [:], presenceRefused: false) == .dailyQuota)
    }

    @Test func whatMarksTheBankAsNotAcceptingPresence() {
        let rejected = BankingClientError.api(.unknown, code: "PSU_HEADER_NOT_PROVIDED")
        let limited = BankingClientError.api(.rateLimited, code: "ASPSP_RATE_LIMIT_EXCEEDED")
        #expect(marksPresenceRefused(rejected, sentWithPSU: true))
        #expect(marksPresenceRefused(limited, sentWithPSU: true))
        #expect(!marksPresenceRefused(limited, sentWithPSU: false))
        #expect(!marksPresenceRefused(BankingClientError.offline, sentWithPSU: true))
        #expect(!marksPresenceRefused(BankingClientError.api(.bankUnavailable, code: "ASPSP_ERROR"), sentWithPSU: true))
    }
}

// MARK: - Lo que se le dice al dueño junto a cada banco

@Suite struct OpenRefreshNoteTests {
    private func note(_ l: BankLinkInfo?, _ mode: BankOpenRefreshMode, _ now: Date) -> String? {
        bankOpenRefreshNote(link: l, mode: mode, now: now, calendar: madrid)
    }

    @Test func onOpen() {
        #expect(note(link(ok: nov(20, 8)), .onOpen, nov(20, 9)) == "Se actualiza al abrir la app")
    }

    @Test func quotaLaterToday() {
        #expect(note(link(ok: nov(20, 8), log: [nov(20, 8)]), .dailyQuota, nov(20, 9))
            == "Este banco solo deja 4 consultas al día: la próxima, a las 13:00")
    }

    @Test func quotaTomorrow() {
        #expect(note(link(ok: nov(20, 13), log: [nov(20, 8), nov(20, 13)]), .dailyQuota, nov(20, 18))
            == "Este banco solo deja 4 consultas al día: la próxima, mañana a las 07:00")
    }

    @Test func quotaRightAway() {
        #expect(note(link(ok: nov(19, 22)), .dailyQuota, nov(20, 9))
            == "Este banco solo deja 4 consultas al día: la próxima, al volver a la app")
    }

    @Test func theWaitAfter429() {
        let l = link(ok: nov(20, 8)).recordingFailure(.rateLimited, at: nov(20, 1, 28))
        #expect(note(l, .onOpen, nov(20, 2)) == "El banco ha pedido esperar hasta las 07:28")
        #expect(note(l, .dailyQuota, nov(20, 2)) == "El banco ha pedido esperar hasta las 07:28")
        let late = link(ok: nov(20, 8)).recordingFailure(.rateLimited, at: nov(20, 21))
        #expect(note(late, .onOpen, nov(20, 22)) == "El banco ha pedido esperar hasta mañana a las 03:00")
    }

    @Test func theWaitAfterAnUnknownFailure() {
        let l = link(ok: nov(20, 8)).recordingFailure(.unknown, at: nov(20, 9))
        #expect(note(l, .onOpen, nov(20, 10)) == "No se pudo actualizar: lo volvemos a intentar a las 12:00")
        // Sin espera (sin red): se dice el modo de siempre.
        let offline = link(ok: nov(20, 8)).recordingFailure(.offline, at: nov(20, 9))
        #expect(note(offline, .onOpen, nov(20, 10)) == "Se actualiza al abrir la app")
    }

    @Test func nothingWhenUnknownNotConnectedOrToRenew() {
        #expect(note(link(ok: nov(20, 8)), .unknown, nov(20, 9)) == nil)
        #expect(note(nil, .onOpen, nov(20, 9)) == nil)
        var expired = link(ok: nov(20, 8))
        expired.problem = .consentExpired
        #expect(note(expired, .onOpen, nov(20, 9)) == nil)
        var key = link(ok: nov(20, 8))
        key.problem = .keyRejected
        #expect(note(key, .dailyQuota, nov(20, 9)) == nil)
    }

    @Test func noTechnicalWords() {
        let samples = [
            note(link(ok: nov(20, 8)), .onOpen, nov(20, 9)),
            note(link(ok: nov(20, 8), log: [nov(20, 8)]), .dailyQuota, nov(20, 9)),
            note(link(ok: nov(20, 8)).recordingFailure(.rateLimited, at: nov(20, 9)), .onOpen, nov(20, 10)),
        ].compactMap { $0 }
        #expect(samples.count == 3)
        for s in samples {
            for word in ["PSU", "cabecera", "429", "cupo", "API", "header"] {
                #expect(!s.localizedCaseInsensitiveContains(word), "«\(s)» lleva «\(word)»")
            }
        }
    }
}

// MARK: - n2: la nueva decisión cuando la petición sale sin cabeceras, también a mano

@Suite struct RedecideManualTests {
    @Test func manualFallsBackToQuotaAnd120Seconds() {
        let full = link(ok: nov(20, 11), log: [nov(20, 8), nov(20, 9), nov(20, 10), nov(20, 11)])
        #expect(SyncPolicy.redecideIfPSUDropped(full, trigger: .manual, now: nov(20, 12), calendar: madrid,
                                                plannedWithPSU: true, actualWithPSU: false)
            == .skip(.budgetUsed(nextAt: nov(21, 8))))
        let recent = link(ok: nov(20, 11, 59), log: [nov(20, 11, 59)])
        #expect(SyncPolicy.redecideIfPSUDropped(recent, trigger: .manual, now: nov(20, 12), calendar: madrid,
                                                plannedWithPSU: true, actualWithPSU: false) == .skip(.fresh))
        #expect(fetches(SyncPolicy.redecideIfPSUDropped(recent, trigger: .manual, now: nov(20, 12, 1), calendar: madrid,
                                                        plannedWithPSU: true, actualWithPSU: false)!))
    }
}
