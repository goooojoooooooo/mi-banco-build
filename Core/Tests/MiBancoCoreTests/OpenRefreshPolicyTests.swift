import Foundation
import Testing
@testable import MiBancoCore

// Saldo 2 (ronda 1): qué pasa con cada banco al abrir la app (o volver a ella), con y sin cabeceras PSU que se puedan
// cumplir. Bancos «limitados»: 4 consultas sin el dueño delante cada 24 h MÓVILES; una de las 4 se guarda para «Actualizar
// ahora» (lo automático nunca pasa de 3); la primera apertura del día (desde las 05:00, hora del iPhone) consulta si hay
// hueco automático; las demás aperturas, con 4 h desde la última consulta que llegó al banco; el segundo plano, solo si
// en 20 h no llegó ninguna y de 07:00 a 23:00. Y lo que se le dice al dueño.

private func calendar(_ tz: String) -> Calendar {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: tz)!
    return c
}

private let madrid = calendar("Europe/Madrid")

private func at(_ y: Int, _ mo: Int, _ d: Int, _ h: Int = 0, _ mi: Int = 0, _ s: Int = 0) -> Date {
    madrid.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi, second: s))!
}

private func nov(_ d: Int, _ h: Int, _ mi: Int = 0) -> Date { at(2026, 11, d, h, mi) }

/// Conexión con historial cargado y estas consultas (que llegaron al banco) en las últimas 24 h.
private func link(_ entries: [(Date, QuotaKind)] = [], ok: Date? = nil) -> BankLinkInfo {
    var l = BankLinkInfo(connectedAt: at(2026, 11, 1), consentValidUntil: at(2027, 5, 19))
    for (t, kind) in entries.sorted(by: { $0.0 < $1.0 }) {
        l = l.recordingAttempt(at: t, kind: kind).recordingSuccess(at: t)
    }
    if let ok { l.lastSuccessAt = ok }
    l.historyLoaded = true
    return l
}

private func fetches(_ d: SyncDecision?) -> Bool {
    if case .fetch? = d { return true }
    return false
}

private func decide(
    _ l: BankLinkInfo, _ trigger: SyncTrigger, _ now: Date, psu: Bool = false, local: Calendar = madrid
) -> SyncDecision {
    SyncPolicy.decide(l, trigger: trigger, now: now, calendar: madrid, localCalendar: local, hasPSUHeaders: psu)
}

// MARK: - Con cabeceras que el banco acepta: se actualiza al abrir

@Suite struct OpenWithPresenceTests {
    @Test func returningAfter120SecondsRefreshesEvenWithTheDailyQuotaFull() {
        let l = link([(nov(20, 8), .firstOpen), (nov(20, 9), .manual), (nov(20, 10), .manual), (nov(20, 11, 58), .open)])
        #expect(fetches(decide(l, .appOpen, nov(20, 12), psu: true)))
        #expect(decide(l, .appOpen, nov(20, 11, 59), psu: true) == .skip(.fresh))
    }

    @Test func backoffAfter429BlocksEverything() {
        let l = link([(nov(20, 8), .firstOpen)]).recordingFailure(.rateLimited, at: nov(20, 9))
        for trigger in [SyncTrigger.appOpen, .manual, .background] {
            for psu in [false, true] {
                #expect(decide(l, trigger, nov(20, 12), psu: psu) == .skip(.waiting(until: nov(20, 15))))
            }
        }
        #expect(fetches(decide(l, .appOpen, nov(20, 15), psu: true)))
    }

    @Test func aFutureDatedLastAttemptDoesNotStallForever() {
        var l = link([(nov(20, 8), .firstOpen)])
        l.lastAttemptAt = nov(23, 8)  // reloj adelantado tres días y luego corregido
        #expect(fetches(decide(l, .appOpen, nov(20, 12), psu: true)))
    }
}

// MARK: - Bancos limitados: el reparto

@Suite struct LimitedPathRulesTests {
    @Test func numbers() {
        #expect(SyncPolicy.perDay == 4)
        #expect(SyncPolicy.automaticCap == 3)
        #expect(SyncPolicy.quotaDayStartHour == 5)
        #expect(SyncPolicy.quotaOpenSpacing == 4 * 3600)
        #expect(SyncPolicy.backgroundQuietSpan == 20 * 3600)
        #expect(SyncPolicy.backgroundStartHour == 7)
        #expect(SyncPolicy.backgroundEndHour == 23)
    }

    @Test func manualUsesTheReservedFourthSlotWith120Seconds() {
        let three = link([(nov(20, 8), .firstOpen), (nov(20, 12), .open), (nov(20, 16), .open)])
        #expect(fetches(decide(three, .manual, nov(20, 16, 2))))
        #expect(decide(three, .manual, nov(20, 16, 1)) == .skip(.fresh))
        let four = link([(nov(20, 8), .firstOpen), (nov(20, 12), .open), (nov(20, 16), .open), (nov(20, 17), .manual)])
        #expect(decide(four, .manual, nov(20, 20)) == .skip(.budgetUsed(nextAt: nov(21, 8))))
    }

    @Test func automaticNeverTakesTheFourthSlot() {
        let l = link([(nov(20, 8), .firstOpen), (nov(20, 12), .open), (nov(20, 16), .open)])
        #expect(decide(l, .appOpen, nov(20, 20, 5)) == .skip(.budgetUsed(nextAt: nov(21, 8))))
        #expect(decide(l, .background, nov(21, 7, 30)) == .skip(.budgetUsed(nextAt: nov(21, 8))))
        #expect(fetches(decide(l, .manual, nov(20, 20, 5))))
    }

    // Ronda 2 (O1): lo de a mano no deja sin consultas a lo automático; solo cuenta para el tope de 4.
    @Test func manualPressesDoNotStarveTheAutomaticOnes() {
        let three = link([(nov(20, 9), .manual), (nov(20, 10), .manual), (nov(20, 11), .manual)])
        #expect(fetches(decide(three, .appOpen, nov(20, 16))))
        #expect(SyncPolicy.quotaKind(three, trigger: .appOpen, now: nov(20, 16), localCalendar: madrid) == .firstOpen)
        let four = three.recordingAttempt(at: nov(20, 16), kind: .firstOpen).recordingSuccess(at: nov(20, 16))
        #expect(decide(four, .appOpen, nov(20, 20, 30)) == .skip(.budgetUsed(nextAt: nov(21, 9))))
        #expect(decide(four, .manual, nov(20, 20, 30)) == .skip(.budgetUsed(nextAt: nov(21, 9))))
        // Dos a mano y una apertura: la siguiente apertura (4 h después) aún cabe.
        let mixed = link([(nov(20, 8), .firstOpen), (nov(20, 9), .manual), (nov(20, 10), .manual)])
        #expect(fetches(decide(mixed, .appOpen, nov(20, 14))))
    }

    // Ronda 2 (O2): «tras conectar» no tiene tope (solo pasa cuando el dueño conecta), pero se anota como a mano.
    @Test func afterConnectIsUncappedButRecordedAsManual() {
        let full = link([(nov(20, 8), .firstOpen), (nov(20, 12), .open), (nov(20, 16), .open), (nov(20, 17), .manual)])
        #expect(fetches(decide(full, .afterConnect, nov(20, 18))))
        #expect(SyncPolicy.quotaKind(full, trigger: .afterConnect, now: nov(20, 18), localCalendar: madrid) == .manual)
        let connected = link([(nov(20, 8), .manual)])
        #expect(connected.quotaWindow(now: nov(20, 9)).map(\.kind) == [.manual])
        #expect(fetches(decide(connected, .appOpen, nov(20, 9))))  // la primera apertura del día sigue libre
    }

    @Test func theComplaintCase() {
        // Primera del día a las 07:30, otra a las 12:30; llegan 20 € a las 16:00.
        let l = link([(nov(20, 7, 30), .firstOpen), (nov(20, 12, 30), .open)])
        #expect(decide(l, .appOpen, nov(20, 16, 5)) == .skip(.fresh))
        #expect(fetches(decide(l, .appOpen, nov(20, 16, 35))))
        #expect(SyncPolicy.quotaKind(l, trigger: .appOpen, now: nov(20, 16, 35), localCalendar: madrid) == .open)
    }

    @Test func backgroundBeforeTheFirstOpenDoesNotTakeIt() {
        // La simulación de la revisión: segundo plano a las 07:15 y luego el dueño abre a las 08:00.
        var l = link(ok: nov(19, 9))
        #expect(fetches(decide(l, .background, nov(20, 7, 15))))
        #expect(SyncPolicy.quotaKind(l, trigger: .background, now: nov(20, 7, 15), localCalendar: madrid) == .background)
        l = l.recordingAttempt(at: nov(20, 7, 15), kind: .background).recordingSuccess(at: nov(20, 7, 15))
        // El de las 11:00 ya no: llegó una consulta hace menos de 20 h.
        #expect(decide(l, .background, nov(20, 11)) == .skip(.fresh))
        #expect(fetches(decide(l, .appOpen, nov(20, 8))))
        #expect(SyncPolicy.quotaKind(l, trigger: .appOpen, now: nov(20, 8), localCalendar: madrid) == .firstOpen)
    }

    @Test func fifteenOpensAfterTwoBackgroundTriesGetThreeAutomaticQueries() {
        var l = link(ok: nov(19, 9))
        var got: [(Date, QuotaKind)] = []
        var events: [(Date, SyncTrigger)] = [(nov(20, 7, 15), .background), (nov(20, 11), .background)]
        for h in 8...22 { events.append((nov(20, h, 10), .appOpen)) }
        events.sort { $0.0 < $1.0 }
        for (t, trigger) in events where fetches(decide(l, trigger, t)) {
            let kind = SyncPolicy.quotaKind(l, trigger: trigger, now: t, localCalendar: madrid)
            got.append((t, kind))
            l = l.recordingAttempt(at: t, kind: kind).recordingSuccess(at: t)
        }
        #expect(got.map(\.0) == [nov(20, 7, 15), nov(20, 8, 10), nov(20, 12, 10)])
        #expect(got.map(\.1) == [.background, .firstOpen, .open])
        // Queda la cuarta para «Actualizar ahora».
        #expect(fetches(decide(l, .manual, nov(20, 20))))
    }

    @Test func aTypicalDayGetsMorningMiddayAndAfternoon() {
        var l = link(ok: nov(19, 20))
        var times: [Date] = []
        for (h, m) in [(8, 0), (9, 30), (11, 0), (12, 5), (14, 0), (16, 10), (18, 0), (21, 0)] {
            let t = nov(20, h, m)
            if fetches(decide(l, .appOpen, t)) {
                times.append(t)
                l = l.recordingAttempt(at: t, kind: SyncPolicy.quotaKind(l, trigger: .appOpen, now: t, localCalendar: madrid))
                    .recordingSuccess(at: t)
            }
        }
        #expect(times == [nov(20, 8), nov(20, 12, 5), nov(20, 16, 10)])
    }

    @Test func theDayStartsAtFiveLocalTime() {
        let l = link([(nov(19, 9), .firstOpen), (nov(20, 3), .open)])
        // A las 04:00 sigue siendo el día 19: primera ya hecha y solo 1 h desde la última.
        #expect(decide(l, .appOpen, nov(20, 4)) == .skip(.fresh))
        // A las 05:00 empieza el día 20: primera apertura.
        #expect(fetches(decide(l, .appOpen, nov(20, 5))))
        #expect(SyncPolicy.quotaKind(l, trigger: .appOpen, now: nov(20, 5), localCalendar: madrid) == .firstOpen)
    }

    @Test func theFirstOpenHasNoSpacingButTheDebounce() {
        let l = link([(nov(20, 7, 59), .manual)])
        #expect(decide(l, .appOpen, nov(20, 8)) == .skip(.fresh))
        #expect(fetches(decide(l, .appOpen, nov(20, 8, 2))))
    }

    @Test func backgroundOnlyAfterTwentyQuietHoursAndOnlyByDay() {
        let l = link([(nov(19, 13), .firstOpen)])
        #expect(decide(l, .background, nov(20, 8)) == .skip(.fresh))
        #expect(fetches(decide(l, .background, nov(20, 9))))
        let quiet = link(ok: nov(15, 9))
        #expect(decide(quiet, .background, nov(20, 6)) == .skip(.budgetUsed(nextAt: nov(20, 7))))
        #expect(decide(quiet, .background, nov(20, 23)) == .skip(.budgetUsed(nextAt: nov(21, 7))))
        #expect(fetches(decide(quiet, .background, nov(20, 7))))
    }

    @Test func returningOftenNeverLoops() {
        var l = link([(nov(20, 8), .firstOpen)])
        var fetched = 0
        var t = nov(20, 8, 2)
        while t < nov(20, 12) {
            if fetches(decide(l, .appOpen, t)) {
                fetched += 1
                l = l.recordingAttempt(at: t, kind: .open)
            }
            t = t.addingTimeInterval(120)
        }
        #expect(fetched == 0)
    }

    @Test func aQueryThatNeverReachedTheBankConsumesNothing() {
        let before = link(ok: nov(19, 20))
        let tried = before.recordingAttempt(at: nov(20, 8), kind: .firstOpen)
        #expect(tried.quotaWindow(now: nov(20, 8)).count == 1)
        let offline = tried.recordingFailure(.offline, at: nov(20, 8)).recordingUnreachedAttempt(at: nov(20, 8))
        #expect(offline.quotaWindow(now: nov(20, 8, 3)).isEmpty)
        #expect(offline.fetchLog.isEmpty)
        // Al volver la red, la primera apertura del día sigue pendiente: consulta enseguida.
        #expect(fetches(decide(offline, .appOpen, nov(20, 8, 3))))
        #expect(SyncPolicy.quotaKind(offline, trigger: .appOpen, now: nov(20, 8, 3), localCalendar: madrid) == .firstOpen)
    }

    @Test func legacyLogEntriesWithoutKindCountAsAutomatic() {
        var l = link(ok: nov(20, 12))
        l.fetchLog = [nov(20, 8), nov(20, 10), nov(20, 12)]
        l.quotaLog = nil
        #expect(decide(l, .appOpen, nov(20, 17)) == .skip(.budgetUsed(nextAt: nov(21, 8))))
        #expect(fetches(decide(l, .manual, nov(20, 17))))
    }

    @Test func redecideForManualUsesTheLimitedRules() {
        let full = link([(nov(20, 8), .firstOpen), (nov(20, 9), .manual), (nov(20, 10), .manual), (nov(20, 11), .manual)])
        #expect(SyncPolicy.redecideIfPSUDropped(full, trigger: .manual, now: nov(20, 12), calendar: madrid,
                                                localCalendar: madrid, plannedWithPSU: true, actualWithPSU: false)
            == .skip(.budgetUsed(nextAt: nov(21, 8))))
        let recent = link([(nov(20, 11, 59), .manual)])
        #expect(SyncPolicy.redecideIfPSUDropped(recent, trigger: .manual, now: nov(20, 12), calendar: madrid,
                                                localCalendar: madrid, plannedWithPSU: true, actualWithPSU: false)
            == .skip(.fresh))
        #expect(fetches(SyncPolicy.redecideIfPSUDropped(recent, trigger: .manual, now: nov(20, 12, 1), calendar: madrid,
                                                        localCalendar: madrid, plannedWithPSU: true, actualWithPSU: false)))
    }
}

// MARK: - Relojes y zonas horarias

@Suite struct LimitedPathClockTests {
    @Test func entriesFarInTheFutureAreIgnored() {
        // Se anotaron con el reloj adelantado dos días y luego se corrigió: no paran nada para siempre.
        let l = link([(nov(22, 8), .firstOpen), (nov(22, 12), .open), (nov(22, 16), .open)], ok: nov(19, 20))
        #expect(fetches(decide(l, .appOpen, nov(20, 8))))
    }

    @Test func entriesSlightlyInTheFutureStillCountAndThenExpire() {
        // El reloj se atrasó 3 h: las tres consultas «de dentro de un rato» siguen contando (no se pasa del tope)…
        let l = link([(nov(20, 9), .firstOpen), (nov(20, 10), .open), (nov(20, 11), .manual)])
        let back = nov(20, 8)
        #expect(!fetches(decide(l, .appOpen, back)))
        #expect(fetches(decide(l, .manual, back)) || decide(l, .manual, back) == .skip(.fresh))
        // …y al pasar 24 h de verdad vuelve a consultar.
        #expect(fetches(decide(l, .appOpen, nov(21, 9, 1))))
    }

    @Test func aWeekWithATimeZoneChangeAndClockJumpsNeverPassesTheCaps() {
        let tokyo = calendar("Asia/Tokyo")
        var l = link(ok: nov(9, 22))
        var reached: [(Date, QuotaKind)] = []
        var clockOffset: TimeInterval = 0
        var t = nov(10, 0)
        while t < nov(17, 0) {
            let day = madrid.component(.day, from: t)
            let local = day >= 13 ? tokyo : madrid
            // El día 14 a mediodía el reloj se adelanta 2 h; el 15 a mediodía vuelve a su hora.
            if t == nov(14, 12) { clockOffset = 7200 }
            if t == nov(15, 12) { clockOffset = 0 }
            let shown = t.addingTimeInterval(clockOffset)
            let hour = madrid.component(.hour, from: t)
            let trigger: SyncTrigger = hour % 3 == 0 ? .background : (hour % 7 == 0 ? .manual : .appOpen)
            let decision = SyncPolicy.decide(l, trigger: trigger, now: shown, calendar: madrid, localCalendar: local)
            if fetches(decision) {
                let kind = SyncPolicy.quotaKind(l, trigger: trigger, now: shown, localCalendar: local)
                l = l.recordingAttempt(at: shown, kind: kind).recordingSuccess(at: shown)
                // Se cuenta con la hora que ve el iPhone (un adelanto del reloj no se puede detectar; un atraso sí:
                // las consultas «del futuro» siguen contando).
                reached.append((shown, kind))
                let window = reached.filter { shown.timeIntervalSince($0.0) < 86_400 }
                #expect(window.count <= 4, "más de 4 en 24 h a \(shown)")
                #expect(window.filter { $0.1 != .manual }.count <= 3, "más de 3 automáticas en 24 h a \(t)")
            }
            t = t.addingTimeInterval(1800)
        }
        // No se queda parado: hay consultas el último día.
        #expect(reached.contains { madrid.component(.day, from: $0.0) == 16 })
    }

    @Test func theLocalDayStartFollowsTheDevice() {
        let newYork = calendar("America/New_York")
        // 05:00 en Nueva York = 11:00 en Madrid.
        let l = link([(nov(20, 9), .firstOpen)])
        #expect(decide(l, .appOpen, nov(20, 10, 30), local: newYork) == .skip(.fresh))
        #expect(fetches(decide(l, .appOpen, nov(20, 11), local: newYork)))
        #expect(SyncPolicy.quotaKind(l, trigger: .appOpen, now: nov(20, 11), localCalendar: newYork) == .firstOpen)
    }
}

// MARK: - Propiedad: una semana con aperturas al azar

@Suite struct LimitedPathRandomWeekTests {
    /// Generador fijo (LCG) para que la prueba sea siempre la misma.
    private struct Seeded {
        var state: UInt64
        mutating func next(_ upper: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((state >> 33) % UInt64(upper))
        }
    }

    @Test(arguments: [UInt64(1), 7, 42, 2026, 99_991])
    func randomWeeks(seed: UInt64) {
        var rng = Seeded(state: seed)
        var l = link(ok: nov(9, 21))
        var events: [(Date, SyncTrigger)] = []
        for day in 10...16 {
            let opens = 4 + rng.next(12)
            for _ in 0..<opens { events.append((nov(day, 6 + rng.next(18), rng.next(60)), .appOpen)) }
            for h in stride(from: 0, to: 24, by: 2) { events.append((nov(day, h, 40), .background)) }
            if rng.next(2) == 0 { events.append((nov(day, 9 + rng.next(14), rng.next(60)), .manual)) }
        }
        events.sort { $0.0 < $1.0 }
        var reached: [(Date, QuotaKind)] = []
        var firstOpenDay: Set<Int> = []
        for (t, trigger) in events {
            let window = reached.filter { t.timeIntervalSince($0.0) < 86_400 }
            let decision = decide(l, trigger, t)
            let kind = SyncPolicy.quotaKind(l, trigger: trigger, now: t, localCalendar: madrid)
            // La primera apertura del día consulta siempre que haya hueco automático.
            if trigger == .appOpen, kind == .firstOpen, window.count < 4, window.filter({ $0.1 != .manual }).count < 3,
               t.timeIntervalSince(window.map(\.0).max() ?? .distantPast) >= 120 {
                #expect(fetches(decision), "la primera apertura de \(t) debía consultar")
            }
            guard fetches(decision) else { continue }
            l = l.recordingAttempt(at: t, kind: kind).recordingSuccess(at: t)
            reached.append((t, kind))
            if kind == .firstOpen { firstOpenDay.insert(madrid.component(.day, from: t.addingTimeInterval(-5 * 3600))) }
            let now = reached.filter { t.timeIntervalSince($0.0) < 86_400 }
            #expect(now.count <= 4)
            #expect(now.filter { $0.1 != .manual }.count <= 3)
        }
        // Todos los días tienen su primera apertura servida.
        #expect(firstOpenDay.isSuperset(of: Set(11...16)), "días sin primera apertura: \(Set(11...16).subtracting(firstOpenDay))")
    }
}

// MARK: - Cuándo consultará la próxima apertura

@Suite struct NextQuotaOpenTests {
    @Test func afterTheFourHours() {
        let l = link([(nov(20, 7, 30), .firstOpen), (nov(20, 12, 30), .open)])
        #expect(SyncPolicy.nextQuotaOpenRefresh(l, now: nov(20, 14), calendar: madrid) == nov(20, 16, 30))
    }

    @Test func whenTheAutomaticSlotsAreUsedItWaitsForTheOldestToExpire() {
        let l = link([(nov(20, 8), .firstOpen), (nov(20, 12), .open), (nov(20, 16), .open)])
        #expect(SyncPolicy.nextQuotaOpenRefresh(l, now: nov(20, 18), calendar: madrid) == nov(21, 8))
    }

    @Test func nowWhenAnOpenWouldQueryRightAway() {
        let l = link(ok: nov(19, 20))
        #expect(SyncPolicy.nextQuotaOpenRefresh(l, now: nov(20, 9), calendar: madrid) == nov(20, 9))
    }

    @Test func nilWhenTheConsentIsOver() {
        var l = link(ok: nov(19, 22))
        l.problem = .consentExpired
        #expect(SyncPolicy.nextQuotaOpenRefresh(l, now: nov(20, 9), calendar: madrid) == nil)
    }
}

// MARK: - Modo de cada banco y la marca tras dos 429 con cabeceras

@Suite struct PresenceModeAndStrikeTests {
    private let local = ["Psu-User-Agent": "Onyx/1.0 (iOS 26.1)", "Psu-Accept-language": "es-ES"]

    @Test func modes() {
        #expect(bankOpenRefreshMode(required: nil, available: local, presenceRefused: false) == .unknown)
        #expect(bankOpenRefreshMode(required: [], available: local, presenceRefused: false) == .onOpen)
        #expect(bankOpenRefreshMode(required: ["Psu-User-Agent"], available: local, presenceRefused: false) == .onOpen)
        #expect(bankOpenRefreshMode(required: ["Psu-Ip-Address"], available: local, presenceRefused: false) == .dailyQuota)
        #expect(bankOpenRefreshMode(required: [], available: local, presenceRefused: true) == .dailyQuota)
        #expect(bankOpenRefreshMode(required: [], available: [:], presenceRefused: false) == .dailyQuota)
    }

    @Test func onlyTheBanksOwn429WithHeadersIsAStrike() {
        let bank429 = BankingClientError.api(.rateLimited, code: "ASPSP_RATE_LIMIT_EXCEEDED")
        #expect(countsAsPSURateLimitStrike(bank429, sentWithPSU: true))
        #expect(!countsAsPSURateLimitStrike(bank429, sentWithPSU: false))
        #expect(!countsAsPSURateLimitStrike(BankingClientError.api(.rateLimited, code: nil), sentWithPSU: true))
        #expect(!countsAsPSURateLimitStrike(BankingClientError.api(.unknown, code: "PSU_HEADER_NOT_PROVIDED"),
                                            sentWithPSU: true))
        #expect(!countsAsPSURateLimitStrike(BankingClientError.offline, sentWithPSU: true))
    }

    private func session() -> StoredSession {
        StoredSession(sessionID: "s", accountUIDs: ["u"], validUntil: at(2027, 5, 19), aspspName: "Banco",
                      aspspCountry: "ES", requiredPSUHeaders: [])
    }

    @Test func theSecondStrikeWithin24HoursMovesTheBankToTheLimitedPath() {
        let one = session().recordingPSURateLimit(at: nov(20, 9))
        #expect(!one.isPresenceIgnored(now: nov(20, 10)))
        #expect(one.psuRejectedAt == nil)
        let two = one.recordingPSURateLimit(at: nov(21, 8))
        #expect(two.isPresenceIgnored(now: nov(21, 9)))
        #expect(two.psuRejectedAt == nil)  // la marca del 422 no se toca
        #expect(two.isPresenceIgnored(now: nov(28, 7, 59)))
        #expect(!two.isPresenceIgnored(now: nov(28, 8)))  // 7 días
        // Dos 429 separados más de 24 h no bastan.
        let apart = one.recordingPSURateLimit(at: nov(21, 10))
        #expect(!apart.isPresenceIgnored(now: nov(21, 11)))
        // Una marca con fecha muy futura no vale.
        var future = session()
        future.presenceIgnoredAt = nov(25, 9)
        #expect(!future.isPresenceIgnored(now: nov(20, 9)))
    }

    @Test func newFieldsAreBackwardCompatible() throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let legacy = #"{"sessionID":"s","accountUIDs":["u"],"validUntil":"2027-05-19T00:00:00Z","aspspName":"B","aspspCountry":"ES"}"#
        let old = try decoder.decode(StoredSession.self, from: Data(legacy.utf8))
        #expect(old.psuRateLimitedAt == nil && old.presenceIgnoredAt == nil)
        let json = String(decoding: try encoder.encode(old), as: UTF8.self)
        #expect(!json.contains("psuRateLimitedAt") && !json.contains("presenceIgnoredAt"))
        let marked = session().recordingPSURateLimit(at: nov(20, 9)).recordingPSURateLimit(at: nov(20, 10))
        let back = try decoder.decode(StoredSession.self, from: try encoder.encode(marked))
        #expect(back == marked)

        // El libro: una conexión antigua sin `quotaLog` se lee; una entrada de un tipo desconocido no rompe nada.
        let link = #"{"connectedAt":"2026-11-01T00:00:00Z","consentValidUntil":"2027-05-19T00:00:00Z","fetchLog":[],"historyLoaded":true}"#
        let decodedLink = try decoder.decode(BankLinkInfo.self, from: Data(link.utf8))
        #expect(decodedLink.quotaLog == nil)
        let odd = #"{"at":"2026-11-20T08:00:00Z","kind":"algoNuevo"}"#
        #expect(try decoder.decode(QuotaEntry.self, from: Data(odd.utf8)).kind == .open)
    }
}

// MARK: - Lo que se le dice al dueño junto a cada banco

@Suite struct OpenRefreshNoteTests {
    private func note(_ l: BankLinkInfo?, _ mode: BankOpenRefreshMode, _ now: Date) -> String? {
        bankOpenRefreshNote(link: l, mode: mode, now: now, calendar: madrid)
    }

    @Test func onOpen() {
        #expect(note(link([(nov(20, 8), .firstOpen)]), .onOpen, nov(20, 9)) == "Se actualiza al abrir la app")
    }

    @Test func limitedLaterToday() {
        #expect(note(link([(nov(20, 7, 30), .firstOpen), (nov(20, 12, 30), .open)]), .dailyQuota, nov(20, 14))
            == "Este banco solo deja 4 consultas al día. Onyx consulta al abrir cada pocas horas; la próxima, a partir de las 16:30. Puedes actualizar a mano cuando quieras.")
    }

    @Test func limitedTomorrow() {
        #expect(note(link([(nov(20, 8), .firstOpen), (nov(20, 12), .open), (nov(20, 16), .open)]), .dailyQuota, nov(20, 18))
            == "Este banco solo deja 4 consultas al día. Onyx consulta al abrir cada pocas horas; la próxima, a partir de mañana a las 08:00. Puedes actualizar a mano cuando quieras.")
    }

    @Test func limitedRightAway() {
        #expect(note(link(ok: nov(19, 20)), .dailyQuota, nov(20, 9))
            == "Este banco solo deja 4 consultas al día. Onyx consulta al abrir cada pocas horas; la próxima, en cuanto vuelvas a abrir la app. Puedes actualizar a mano cuando quieras.")
    }

    @Test func limitedWithTheFourUsed() {
        let l = link([(nov(20, 9), .manual), (nov(20, 10), .firstOpen), (nov(20, 14), .open), (nov(20, 18, 30), .open)])
        #expect(note(l, .dailyQuota, nov(20, 19))
            == "Este banco solo deja 4 consultas al día y ya se han hecho las 4. Podrás actualizar a mano a partir de mañana a las 09:00; al abrir la app, a partir de mañana a las 10:00.")
    }

    @Test func limitedWithTheFourUsedAndBothFreeAtOnce() {
        let l = link([(nov(20, 8), .firstOpen), (nov(20, 12), .open), (nov(20, 16), .open), (nov(20, 17), .manual)])
        #expect(note(l, .dailyQuota, nov(20, 18))
            == "Este banco solo deja 4 consultas al día y ya se han hecho las 4. La próxima, a partir de mañana a las 08:00, al abrir la app o a mano.")
    }

    @Test func nothingWhenWaitingUnknownNotConnectedOrToRenew() {
        let waiting = link([(nov(20, 8), .firstOpen)]).recordingFailure(.rateLimited, at: nov(20, 9))
        #expect(note(waiting, .onOpen, nov(20, 10)) == nil)
        #expect(note(waiting, .dailyQuota, nov(20, 10)) == nil)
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
            note(link([(nov(20, 8), .firstOpen)]), .onOpen, nov(20, 9)),
            note(link([(nov(20, 8), .firstOpen)]), .dailyQuota, nov(20, 9)),
            note(link([(nov(20, 8), .firstOpen), (nov(20, 12), .open), (nov(20, 16), .open), (nov(20, 17), .manual)]),
                 .dailyQuota, nov(20, 18)),
        ].compactMap { $0 }
        #expect(samples.count == 3)
        for s in samples {
            for word in ["PSU", "cabecera", "429", "cupo", "API", "header"] {
                #expect(!s.localizedCaseInsensitiveContains(word), "«\(s)» lleva «\(word)»")
            }
        }
    }
}

// MARK: - Ronda 2 (N1): una consulta solo se olvida si nunca salió del iPhone

private actor ScriptedTransport: HTTPTransport {
    private var script: [Result<HTTPResponse, URLError>]
    init(_ script: [Result<HTTPResponse, URLError>]) { self.script = script }
    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        guard !script.isEmpty else { return HTTPResponse(status: 200, body: Data()) }
        return try script.removeFirst().get()
    }
}

@Suite struct QueryReachTests {
    private let request = HTTPRequest(method: "GET", url: URL(string: "https://example.invalid/x")!)
    private let ok = HTTPResponse(status: 200, body: Data())

    @Test func errorsThatNeverLeaveTheIPhone() {
        for code in [URLError.Code.notConnectedToInternet, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed,
                     .internationalRoamingOff, .dataNotAllowed] {
            #expect(errorNeverLeftDevice(URLError(code)), "\(code) no sale del iPhone")
        }
        // En la duda, cuenta: puede haber llegado.
        for code in [URLError.Code.timedOut, .networkConnectionLost, .secureConnectionFailed, .badServerResponse,
                     .cancelled, .unknown] {
            #expect(!errorNeverLeftDevice(URLError(code)), "\(code) puede haber llegado")
        }
        #expect(!errorNeverLeftDevice(BankingClientError.offline))
        #expect(!errorNeverLeftDevice(CancellationError()))
    }

    private func run(_ script: [Result<HTTPResponse, URLError>], requests: Int) async -> Bool {
        let recorder = ReachRecorder(ScriptedTransport(script))
        for _ in 0..<requests {
            do { _ = try await recorder.send(request) } catch { break }
        }
        return await recorder.mayHaveReachedBank
    }

    @Test func balancesAnsweredThenTransactionsTimeOutCounts() async {
        #expect(await run([.success(ok), .failure(URLError(.timedOut))], requests: 2))
    }

    @Test func balancesAnsweredThenNoNetworkStillCounts() async {
        #expect(await run([.success(ok), .failure(URLError(.notConnectedToInternet))], requests: 2))
    }

    @Test func aTimeoutOnTheFirstRequestCounts() async {
        #expect(await run([.failure(URLError(.timedOut))], requests: 2))
    }

    @Test func connectionLostCounts() async {
        #expect(await run([.failure(URLError(.networkConnectionLost))], requests: 2))
    }

    @Test func noNetworkOnTheFirstRequestDoesNotCount() async {
        #expect(!(await run([.failure(URLError(.notConnectedToInternet))], requests: 2)))
        #expect(!(await run([.failure(URLError(.cannotFindHost))], requests: 2)))
    }

    @Test func anHTTPErrorAnswerCounts() async {
        #expect(await run([.success(HTTPResponse(status: 503, body: Data()))], requests: 1))
    }

    @Test func nothingSentYetDoesNotCount() async {
        #expect(!(await run([], requests: 0)))
    }

    @Test func aWeekWithFlakyNetworkNeverPassesFourForTheBank() {
        var rng: UInt64 = 2026
        func roll(_ n: UInt64) -> UInt64 {
            rng = rng &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return (rng >> 33) % n
        }
        var l = link(ok: nov(9, 21))
        var seenByBank: [Date] = []
        var t = nov(10, 6)
        while t < nov(17, 0) {
            let trigger: SyncTrigger = roll(6) == 0 ? .manual : (roll(8) == 0 ? .background : .appOpen)
            if fetches(decide(l, trigger, t)) {
                let kind = SyncPolicy.quotaKind(l, trigger: trigger, now: t, localCalendar: madrid)
                l = l.recordingAttempt(at: t, kind: kind)
                // 0: bien; 1: sin red antes de salir; 2: saldos bien y movimientos con timeout; 3: timeout al empezar.
                switch roll(4) {
                case 0:
                    seenByBank.append(t)
                    l = l.recordingSuccess(at: t)
                case 1:
                    l = l.recordingFailure(.offline, at: t)
                    if !queryReachedBank(answered: false, failure: URLError(.notConnectedToInternet)) {
                        l = l.recordingUnreachedAttempt(at: t)
                    }
                default:
                    seenByBank.append(t)
                    l = l.recordingFailure(.offline, at: t)
                    let answered = roll(2) == 0  // saldos respondidos, o timeout ya en la primera petición
                    if !queryReachedBank(answered: answered, failure: URLError(.timedOut)) {
                        l = l.recordingUnreachedAttempt(at: t)
                    }
                }
                let window = seenByBank.filter { t.timeIntervalSince($0) < 86_400 }
                #expect(window.count <= 4, "el banco vio \(window.count) en 24 h a \(t)")
            }
            t = t.addingTimeInterval(Double(5 + roll(90)) * 60)
        }
        #expect(seenByBank.count > 7)
    }
}

@Suite struct QueryReachedBankRuleTests {
    @Test func cases() {
        #expect(queryReachedBank(answered: false, failure: nil))  // sin fallo: llegó
        #expect(!queryReachedBank(answered: false, failure: URLError(.notConnectedToInternet)))
        #expect(queryReachedBank(answered: true, failure: URLError(.notConnectedToInternet)))
        #expect(queryReachedBank(answered: true, failure: URLError(.timedOut)))
        #expect(queryReachedBank(answered: false, failure: URLError(.timedOut)))
        #expect(queryReachedBank(answered: false, failure: URLError(.networkConnectionLost)))
    }
}
