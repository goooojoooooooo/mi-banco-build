import Foundation
import Testing
@testable import MiBancoCore

// Integración de «avisos reales» y «saldo 2»: un aviso de dinero sin importe pide a ESE banco su estado (consulta de
// aviso, sin el dueño delante, por el cupo de 4 cada 24 h móviles), la fila del banco resuelve el aviso sin leer, la
// publicidad se ignora, y los menores m-N5/m-N6.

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

private func decide(_ l: BankLinkInfo, _ trigger: SyncTrigger, _ now: Date, psu: Bool = false) -> SyncDecision {
    SyncPolicy.decide(l, trigger: trigger, now: now, calendar: madrid, localCalendar: madrid, hasPSUHeaders: psu)
}

// MARK: - La regla de la consulta por aviso

@Suite struct NoticeRefreshPolicyTests {
    @Test func theConstantsAreTheRuling() {
        #expect(SyncPolicy.noticeSpacing == 30 * 60)
        #expect(SyncPolicy.perDay == 4)
        #expect(SyncPolicy.automaticCap == 3)
        #expect(QuotaKind.notice.isAutomatic)
        #expect(QuotaKind.notice.rawValue == "notice")
    }

    @Test func aNoticeNeverSendsTheOwnerPresentHeaders() {
        let available = ["Psu-User-Agent": "Onyx/1.0 (iOS 27.0)", "Psu-Accept-Language": "es-ES"]
        #expect(psuHeaders(for: .notice, required: [], available: available) == nil)
        #expect(psuHeaders(for: .notice, required: ["Psu-User-Agent"], available: available) == nil)
        #expect(psuHeaders(for: .appOpen, required: [], available: available) != nil)
    }

    @Test func itIsRecordedAsANoticeQuery() {
        let l = link([(nov(20, 8), .firstOpen)])
        #expect(SyncPolicy.quotaKind(l, trigger: .notice, now: nov(20, 10), localCalendar: madrid) == .notice)
    }

    @Test func withFreeQuotaItFetches() {
        let l = link([(nov(20, 8), .firstOpen)])
        #expect(fetches(decide(l, .notice, nov(20, 10))))
    }

    @Test func evenABankThatTakesTheHeadersGoesByTheQuota() {
        // Con cabeceras aceptadas, abrir la app no tiene tope; un aviso sí (el dueño no está delante).
        let full = link([(nov(20, 8), .firstOpen), (nov(20, 9), .manual), (nov(20, 10), .manual), (nov(20, 11), .manual)])
        #expect(fetches(decide(full, .appOpen, nov(20, 12), psu: true)))
        #expect(decide(full, .notice, nov(20, 12), psu: true) == .skip(.budgetUsed(nextAt: nov(21, 8))))
    }

    @Test func neverMoreThanThreeAutomatic() {
        let l = link([(nov(20, 8), .firstOpen), (nov(20, 12), .open), (nov(20, 16), .open)])
        #expect(decide(l, .notice, nov(20, 18)) == .skip(.budgetUsed(nextAt: nov(21, 8))))
    }

    @Test func oneHundredTwentySecondsSinceTheLastQueryThatReachedTheBank() {
        let l = link(ok: nov(20, 9, 59))
        #expect(decide(l, .notice, nov(20, 10)) == .skip(.fresh))
        #expect(fetches(decide(l, .notice, nov(20, 10, 2))))
    }

    @Test func thirtyMinutesBetweenNoticeQueriesOfTheSameBank() {
        // A las 04:50 (aún es el día de ayer: empieza a las 05:00) y a las 05:10 (ya es hoy): el hueco de las primeras
        // aperturas lo permitiría, pero no han pasado 30 min.
        var l = link(ok: nov(19, 9))
        #expect(fetches(decide(l, .notice, nov(20, 4, 50))))
        l = l.recordingAttempt(at: nov(20, 4, 50), kind: .notice).recordingSuccess(at: nov(20, 4, 50))
        #expect(decide(l, .notice, nov(20, 5, 10)) == .skip(.fresh))
        #expect(decide(l, .notice, nov(20, 5, 19)) == .skip(.fresh))
        #expect(fetches(decide(l, .notice, nov(20, 5, 20))))
    }

    @Test func withTodaysFirstOpenPendingItCountsItForTomorrowToo() {
        // Sin abrir aún hoy: una por aviso cabe (la primera apertura de hoy tendrá hueco y la de mañana también, aunque
        // la de hoy se haga tarde). Una segunda hoy ya no: mañana a las 05:00 seguirían esta, la segunda y la de hoy.
        var l = link(ok: nov(19, 9))
        #expect(fetches(decide(l, .notice, nov(20, 9))))
        l = l.recordingAttempt(at: nov(20, 9), kind: .notice).recordingSuccess(at: nov(20, 9))
        #expect(decide(l, .notice, nov(20, 10)) == .skip(.budgetUsed(nextAt: nov(21, 5))))
        // La primera apertura de hoy, aunque sea a las 22:00, consulta; y la de mañana a las 05:30 también.
        #expect(fetches(decide(l, .appOpen, nov(20, 22))))
        l = l.recordingAttempt(at: nov(20, 22), kind: .firstOpen).recordingSuccess(at: nov(20, 22))
        #expect(fetches(decide(l, .appOpen, nov(21, 5, 30))))
    }

    @Test func beforeTodaysFirstOpenItLeavesItsSlot() {
        // Dos por aviso antes de abrir hoy: la tercera dejaría la primera apertura sin hueco automático.
        let l = link([(nov(20, 6), .notice), (nov(20, 6, 40), .notice)])
        if case .skip(.budgetUsed) = decide(l, .notice, nov(20, 7, 30)) {} else {
            Issue.record("la tercera por aviso antes de la primera apertura no debía consultar")
        }
        // La primera apertura sí encuentra hueco.
        #expect(fetches(decide(l, .appOpen, nov(20, 7, 45))))
        #expect(SyncPolicy.quotaKind(l, trigger: .appOpen, now: nov(20, 7, 45), localCalendar: madrid) == .firstOpen)
    }

    @Test func afterTheFirstOpenItLeavesTomorrowMorningsSlot() {
        // Hoy: primera a las 08:00 y otra a las 12:00. A las 05:00 de mañana seguirán las dos: una por aviso ahora
        // dejaría la primera apertura de mañana sin hueco automático.
        let l = link([(nov(20, 8), .firstOpen), (nov(20, 12), .open)])
        #expect(decide(l, .notice, nov(20, 13)) == .skip(.budgetUsed(nextAt: nov(21, 5))))
        // Con solo la primera de hoy, sí cabe una por aviso…
        let one = link([(nov(20, 8), .firstOpen)])
        #expect(fetches(decide(one, .notice, nov(20, 13))))
        let after = one.recordingAttempt(at: nov(20, 13), kind: .notice).recordingSuccess(at: nov(20, 13))
        // …y la primera apertura de mañana a las 06:00 sigue teniendo hueco.
        #expect(fetches(decide(after, .appOpen, nov(21, 6))))
        #expect(SyncPolicy.quotaKind(after, trigger: .appOpen, now: nov(21, 6), localCalendar: madrid) == .firstOpen)
        // Pero una segunda por aviso hoy ya no.
        #expect(decide(after, .notice, nov(20, 14)) == .skip(.budgetUsed(nextAt: nov(21, 5))))
    }

    @Test func entriesThatExpireBeforeTomorrowMorningDoNotCount() {
        // Las de ayer a las 04:00 ya no cuentan a las 05:00 de mañana… pero las de hoy sí.
        let l = link([(nov(19, 23), .notice), (nov(20, 4), .notice), (nov(20, 8), .firstOpen)])
        // Ahora cuentan 3 automáticas en 24 h: tope.
        #expect(decide(l, .notice, nov(20, 22)) == .skip(.budgetUsed(nextAt: nov(20, 23))))
        // A las 23:30 la de las 23:00 de ayer ya caducó: quedan la de las 04:00 y la primera; a las 05:00 de mañana solo
        // la primera (la de las 04:00 caduca justo a las 04:00): cabe.
        #expect(fetches(decide(l, .notice, nov(20, 23, 30))))
    }

    @Test func theFourthStaysForTheOwner() {
        // Una a mano y dos automáticas de hoy: a las 05:00 de mañana seguirán 3 en total; con otra serían 4 y la primera
        // apertura de mañana no tendría sitio.
        let l = link([(nov(20, 8), .firstOpen), (nov(20, 9), .manual), (nov(20, 10), .manual)])
        #expect(decide(l, .notice, nov(20, 11)) == .skip(.budgetUsed(nextAt: nov(21, 5))))
    }

    @Test func the429BackoffWins() {
        let l = link([(nov(20, 8), .firstOpen)]).recordingFailure(.rateLimited, at: nov(20, 9))
        #expect(decide(l, .notice, nov(20, 12)) == .skip(.waiting(until: nov(20, 15))))
        #expect(fetches(decide(l, .notice, nov(20, 15))))
    }

    @Test func expiredConsentOrNoLinkNeverFetch() {
        var l = link([(nov(20, 8), .firstOpen)])
        l.consentValidUntil = nov(20, 9)
        #expect(decide(l, .notice, nov(20, 10)) == .skip(.consentExpired))
        #expect(SyncPolicy.decide(nil, trigger: .notice, now: nov(20, 10), calendar: madrid) == .skip(.notConnected))
    }

    @Test func offlineQueriesDoNotSpendTheSpacing() {
        // Una consulta por aviso que no llegó al banco (sin red) se olvida: la siguiente no espera 30 min.
        var l = link(ok: nov(19, 9))
        l = l.recordingAttempt(at: nov(20, 10), kind: .notice).recordingUnreachedAttempt(at: nov(20, 10))
        #expect(fetches(decide(l, .notice, nov(20, 10, 5))))
    }

    @Test func backgroundBeforeTheFirstOpenNeverTakesTheLastAutomatic() {
        // Dos por aviso ayer por la mañana; a las 07:00 hay 20 h sin consultas, pero el segundo plano se quedaría con la
        // tercera automática antes de la primera apertura.
        let l = link([(nov(19, 10), .notice), (nov(19, 10, 40), .notice)])
        #expect(decide(l, .background, nov(20, 7)) == .skip(.budgetUsed(nextAt: nov(20, 10))))
        #expect(fetches(decide(l, .appOpen, nov(20, 7, 30))))
        // Con la primera apertura ya hecha, el segundo plano sigue su regla de siempre.
        let opened = link([(nov(19, 10), .notice), (nov(20, 7, 30), .firstOpen)])
        #expect(decide(opened, .background, nov(20, 9)) == .skip(.fresh))
    }
}

// MARK: - Semanas simuladas

@Suite struct NoticeRefreshWeekTests {
    private struct Seeded {
        var state: UInt64
        mutating func next(_ upper: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((state >> 33) % UInt64(upper))
        }
    }

    /// Aperturas, avisos, segundo plano cada hora y pulsaciones a mano: nunca más de 4 en 24 h ni más de 3 automáticas.
    @Test(arguments: [UInt64(3), 11, 64, 2027, 31_337])
    func aMixedWeekNeverPassesTheBankLimit(seed: UInt64) {
        var rng = Seeded(state: seed)
        var l = link(ok: nov(9, 21))
        var events: [(Date, SyncTrigger)] = []
        for day in 10...16 {
            for _ in 0..<(2 + rng.next(10)) { events.append((nov(day, 5 + rng.next(19), rng.next(60)), .appOpen)) }
            for _ in 0..<rng.next(9) { events.append((nov(day, rng.next(24), rng.next(60)), .notice)) }
            for h in 0..<24 { events.append((nov(day, h, 20), .background)) }
            for _ in 0..<rng.next(3) { events.append((nov(day, 8 + rng.next(15), rng.next(60)), .manual)) }
        }
        events.sort { $0.0 < $1.0 }
        var reached: [(Date, QuotaKind)] = []
        var noticeQueries = 0
        for (t, trigger) in events {
            let decision = decide(l, trigger, t)
            guard fetches(decision) else { continue }
            let kind = SyncPolicy.quotaKind(l, trigger: trigger, now: t, localCalendar: madrid)
            if kind == .notice { noticeQueries += 1 }
            l = l.recordingAttempt(at: t, kind: kind).recordingSuccess(at: t)
            reached.append((t, kind))
            let window = reached.filter { t.timeIntervalSince($0.0) < 86_400 }
            #expect(window.count <= 4, "más de 4 en 24 h a \(t)")
            #expect(window.filter { $0.1 != .manual }.count <= 3, "más de 3 automáticas en 24 h a \(t)")
            let notices = reached.filter { $0.1 == .notice && t.timeIntervalSince($0.0) < SyncPolicy.noticeSpacing }
            #expect(notices.count <= 1, "dos consultas por aviso en 30 min a \(t)")
        }
        #expect(reached.contains { madrid.component(.day, from: $0.0) == 16 })
        _ = noticeQueries
    }

    /// Sin pulsaciones a mano: muchos avisos, segundo plano cada hora y una apertura al día a una hora cualquiera desde
    /// las 05:00. La primera apertura de cada día siempre consulta (salvo los 120 s tras otra consulta), y los avisos sí
    /// consultan algunas veces.
    @Test(arguments: [UInt64(5), 8, 13, 21, 34])
    func theFirstOpenAlwaysKeepsItsSlot(seed: UInt64) {
        var rng = Seeded(state: seed)
        var l = link(ok: nov(9, 21))
        var events: [(Date, SyncTrigger)] = []
        for day in 10...16 {
            events.append((nov(day, 5 + rng.next(18), rng.next(60)), .appOpen))
            for _ in 0..<(3 + rng.next(10)) { events.append((nov(day, rng.next(24), rng.next(60)), .notice)) }
            for h in 0..<24 { events.append((nov(day, h, 50), .background)) }
        }
        events.sort { $0.0 < $1.0 }
        var noticeQueries = 0
        for (t, trigger) in events {
            let decision = decide(l, trigger, t)
            let kind = SyncPolicy.quotaKind(l, trigger: trigger, now: t, localCalendar: madrid)
            if trigger == .appOpen {
                let since = l.lastReachedBank(now: t).map { t.timeIntervalSince($0) } ?? .infinity
                if since >= SyncPolicy.userPresentSpacing {
                    #expect(fetches(decision), "la primera apertura de \(t) debía consultar")
                }
            }
            guard fetches(decision) else { continue }
            if kind == .notice { noticeQueries += 1 }
            l = l.recordingAttempt(at: t, kind: kind).recordingSuccess(at: t)
            let window = l.quotaWindow(now: t)
            #expect(window.count <= 4)
            #expect(window.filter { $0.kind.isAutomatic }.count <= 3)
        }
        #expect(noticeQueries > 0)
    }
}

// MARK: - La fila del banco resuelve el aviso sin importe

private func record(_ ref: String, cents: Int, bank: BankID = .rev, day: Date) -> BankRecord {
    BankRecord(ref: ref, bank: bank, amountCents: cents, timing: .bookingDay(day), status: .booked, merchant: "Lucía Prados")
}

private func connected() -> Ledger {
    Ledger(state: LedgerState(links: [.rev: link(ok: nov(19, 9)), .ima: link(ok: nov(19, 9))]))
}

private let amountless = "Lucía Prados te ha enviado dinero. Pulsa para ver los detalles"

@Suite struct AmountlessNoticeResolutionTests {
    @Test func theBankRowResolvesTheNoticeEndToEnd() {
        var ledger = connected()
        let outcome = ledger.ingest(.notification(bank: .rev, title: nil, subtitle: nil, body: amountless), now: nov(20, 12))
        #expect(outcome == .unreadWithoutAmount(bank: .rev))
        #expect(ledger.state.unread.count == 1)
        let before = ledger.state
        let applied = ledger.applyBankFetch(
            bank: .rev, records: [record("r1", cents: 3_500, day: nov(20, 12))], balance: nil, dateFrom: nov(13, 0),
            complete: true, fetchedAt: nov(20, 12, 1), calendar: bankingCalendar)
        #expect(applied?.report.added == 1)
        #expect(ledger.state.unread.isEmpty)
        let found = noticeRefreshAnnouncements(before: before, after: ledger.state, bank: .rev, fetchedAt: nov(20, 12, 1),
                                               calendar: bankingCalendar)
        #expect(found.map(\.amountCents) == [3_500])
        #expect(found.first?.source == .bank)
    }

    @Test func aRowInTheOtherDirectionDoesNotResolveIt() {
        var ledger = connected()
        _ = ledger.ingest(.notification(bank: .rev, title: nil, subtitle: nil, body: amountless), now: nov(20, 12))
        _ = ledger.applyBankFetch(
            bank: .rev, records: [record("r1", cents: -1_250, day: nov(20, 12))], balance: nil, dateFrom: nov(13, 0),
            complete: true, fetchedAt: nov(20, 12, 1), calendar: bankingCalendar)
        #expect(ledger.state.unread.count == 1)
    }

    @Test func aNoticeWithoutDirectionTakesEitherKind() {
        var ledger = connected()
        _ = ledger.ingest(.notification(bank: .rev, title: nil, subtitle: nil, body: "Te han cobrado la cuota"), now: nov(20, 12))
        #expect(ledger.state.unread.count == 1)
        _ = ledger.applyBankFetch(
            bank: .rev, records: [record("r1", cents: -1_250, day: nov(20, 12))], balance: nil, dateFrom: nov(13, 0),
            complete: true, fetchedAt: nov(20, 12, 1), calendar: bankingCalendar)
        #expect(ledger.state.unread.isEmpty)
    }

    @Test func onlyTheSameBankAndOnlyNewRows() {
        var ledger = connected()
        _ = ledger.ingest(.notification(bank: .ima, title: nil, subtitle: nil, body: amountless), now: nov(20, 12))
        _ = ledger.applyBankFetch(
            bank: .rev, records: [record("r1", cents: 3_500, day: nov(20, 12))], balance: nil, dateFrom: nov(13, 0),
            complete: true, fetchedAt: nov(20, 12, 1), calendar: bankingCalendar)
        #expect(ledger.state.unread.count == 1)
        // La misma fila otra vez (ya estaba): no es nueva y no resuelve el aviso de Revolut que llega después.
        _ = ledger.ingest(.notification(bank: .rev, title: nil, subtitle: nil, body: amountless), now: nov(20, 13))
        _ = ledger.applyBankFetch(
            bank: .rev, records: [record("r1", cents: 3_500, day: nov(20, 12))], balance: nil, dateFrom: nov(13, 0),
            complete: true, fetchedAt: nov(20, 13, 1), calendar: bankingCalendar)
        #expect(ledger.state.unread.contains { $0.bank == .rev })
    }

    @Test func tooLateOrTooOldRowsDoNotResolveIt() {
        var late = connected()
        _ = late.ingest(.notification(bank: .rev, title: nil, subtitle: nil, body: amountless), now: nov(18, 12))
        _ = late.applyBankFetch(
            bank: .rev, records: [record("r1", cents: 3_500, day: nov(20, 12))], balance: nil, dateFrom: nov(13, 0),
            complete: true, fetchedAt: nov(20, 12, 1), calendar: bankingCalendar)
        #expect(late.state.unread.count == 1)  // más de 24 h después del aviso
        var old = connected()
        _ = old.ingest(.notification(bank: .rev, title: nil, subtitle: nil, body: amountless), now: nov(20, 12))
        _ = old.applyBankFetch(
            bank: .rev, records: [record("r0", cents: 3_500, day: nov(15, 12))], balance: nil, dateFrom: nov(13, 0),
            complete: true, fetchedAt: nov(20, 12, 1), calendar: bankingCalendar)
        #expect(old.state.unread.count == 1)  // fila de hace 5 días: no es la del aviso
    }

    @Test func oneRowResolvesOneNoticeAndCatchUpRowsAreNotAnnounced() {
        var ledger = connected()
        _ = ledger.ingest(.notification(bank: .rev, title: nil, subtitle: nil, body: amountless), now: nov(20, 12))
        _ = ledger.ingest(.notification(bank: .rev, title: nil, subtitle: nil, body: "Bizum recibido"), now: nov(20, 12, 10))
        #expect(ledger.state.unread.count == 2)
        let before = ledger.state
        _ = ledger.applyBankFetch(
            bank: .rev,
            records: [record("old", cents: 900, day: nov(14, 12)), record("r1", cents: 3_500, day: nov(20, 12))],
            balance: nil, dateFrom: nov(13, 0), complete: true, fetchedAt: nov(20, 12, 20), calendar: bankingCalendar)
        #expect(ledger.state.unread.count == 1)
        #expect(ledger.state.unread.first?.text == "Bizum recibido")
        let found = noticeRefreshAnnouncements(before: before, after: ledger.state, bank: .rev, fetchedAt: nov(20, 12, 20),
                                               calendar: bankingCalendar)
        #expect(found.map(\.amountCents) == [3_500])
    }

    @Test func noticesWithAnAmountOrWithoutBankAreNeverResolved() {
        let unreadable = UnreadNotice(bank: .rev, text: "Operación de 12,50 €", date: nov(20, 12))
        let noBank = UnreadNotice(bank: nil, text: amountless, date: nov(20, 12))
        #expect(!isAmountlessMoneyNotice(unreadable))
        #expect(!isAmountlessMoneyNotice(noBank))
        #expect(isAmountlessMoneyNotice(UnreadNotice(bank: .rev, text: amountless, date: nov(20, 12))))
        var ledger = Ledger(state: LedgerState(unread: [unreadable, noBank], links: [.rev: link(ok: nov(19, 9))]))
        _ = ledger.applyBankFetch(
            bank: .rev, records: [record("r1", cents: -1_250, day: nov(20, 12)), record("r2", cents: 3_500, day: nov(20, 12))],
            balance: nil, dateFrom: nov(13, 0), complete: true, fetchedAt: nov(20, 12, 1), calendar: bankingCalendar)
        #expect(ledger.state.unread.count == 2)
    }
}

// MARK: - Publicidad (punto iii) y raíces que faltaban (m-N6)

@Suite struct PromotionalNoticeTests {
    private func parse(_ body: String, title: String? = nil) -> ParseResult {
        parseNotification(bank: .rev, title: title, subtitle: nil, body: body)
    }

    @Test(arguments: [
        "Nueva forma de hacer transferencias",
        "Te puede interesar: cuentas para tus hijos",
        "Recibe tu nómina en Revolut y gana 50 €",
        "Haz tus compras con tu tarjeta virtual",
        "Earn interest daily",
        "Get paid early",
        "Hasta un 2,25 % TAE en tu cuenta",
        "Gana hasta un 2,25% TAE",
        "Invita y gana 50 €",
        "Sin comisiones en tus pagos en el extranjero",
        "Revolut: Descubre la nueva tarjeta de metal",
    ])
    func promotionsAreIgnored(text: String) {
        #expect(parse(text) == .ignore, "\(text)")
        #expect(!textSaysMoneyMoved(text), "\(text)")
    }

    @Test func promotionsAreLoggedAsNotAMovement() {
        var ledger = Ledger()
        let pinned = ledger.passQuickNotice("Recibe tu nómina en Revolut y gana 50 €", bank: .rev, now: nov(20, 10))
        #expect(pinned.result == .ignored)
        let detect = ledger.passQuickNotice("Revolut\nHasta un 2,25 % TAE", bank: nil, now: nov(20, 10, 5))
        #expect(detect.result == .ignored)
        #expect(ledger.state.unread.isEmpty)
        #expect(ledger.state.movements.isEmpty)
    }

    @Test(arguments: [
        "Te han cobrado la cuota",
        "Cobro de Netflix",
        "Domiciliación pagada",
        "Factura pagada",
        "Adeudo por domiciliación",
        "Cash withdrawal",
        "Purchase at Panadería Sol",
        "Money added",
        "Dinero añadido",
    ])
    func theMissingRootsAreKept(text: String) {
        #expect(parse(text) == .noAmount, "\(text)")
        #expect(textSaysMoneyMoved(text), "\(text)")
    }

    @Test func coberturaIsNotACharge() {
        #expect(parse("Mejora tu cobertura móvil") == .ignore)
    }

    @Test func realWordingsAreStillRecorded() {
        let revolut = parse("Lucía Prados te ha enviado dinero. Pulsa para ver los detalles", title: "Has recibido 35,00 €")
        if case .movement(let m) = revolut {
            #expect(m.kind == .income)
            #expect(m.amountCents == 3_500)
        } else {
            Issue.record("el ingreso real de Revolut debía apuntarse")
        }
        if case .movement(let m) = parse("Has pagado 12,50 € en Mercadona") {
            #expect(m.kind == .payment)
            #expect(m.merchantIsShop)
        } else {
            Issue.record("el pago con importe debía apuntarse")
        }
        for text in ["Bizum recibido", "Pago de intereses", "Intereses abonados", "Te han hecho una transferencia",
                     "Pedro sent you money", "Pago realizado", "Has recibido una transferencia"] {
            #expect(parse(text) == .noAmount, "\(text)")
        }
        // Un ingreso real que además lleva publicidad sigue siendo un ingreso.
        if case .movement(let m) = parse("Has recibido 20,00 € de Ana. Invita a tus amigos y gana 50 €") {
            #expect(m.amountCents == 2_000)
        } else {
            Issue.record("un ingreso con publicidad detrás debía apuntarse")
        }
    }
}

// MARK: - m-N5: el título de un pago es una persona

@Suite struct TitleShopSignalTests {
    @Test func aPersonsNameAsTitleIsNotAShop() {
        for title in ["Max Schmidt", "Zara López"] {
            guard case .movement(let m) = parseNotification(bank: .rev, title: title, subtitle: nil, body: "Has pagado 20,00 €") else {
                Issue.record("debía apuntarse")
                continue
            }
            #expect(!m.merchantIsShop, "\(title)")
            let movement = Movement(bank: .rev, amountCents: -m.amountCents, merchant: m.merchant, kind: .payment,
                                    source: .notification, date: nov(20, 10), isShop: m.merchantIsShop)
            #expect(lockScreenCounterparty(for: movement) == .unnamed, "\(title)")
        }
    }

    @Test func aCardPaymentTitledWithAShopStillResolves() {
        guard case .movement(let zara) = parseNotification(
            bank: .rev, title: "Zara", subtitle: nil, body: "Pago con tarjeta de 20,00 €") else {
            Issue.record("debía apuntarse")
            return
        }
        #expect(zara.merchantIsShop)
        #expect(zara.merchant == "Zara")
        guard case .movement(let mercadona) = parseNotification(
            bank: .rev, title: "Mercadona", subtitle: nil, body: "Has pagado 12,50 €") else {
            Issue.record("debía apuntarse")
            return
        }
        #expect(mercadona.merchantIsShop)
    }
}
