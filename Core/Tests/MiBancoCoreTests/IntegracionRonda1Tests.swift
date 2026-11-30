import Foundation
import Testing
@testable import MiBancoCore

// Integración, ronda de arreglos 1: la consulta por aviso nunca le cuesta al dueño su primera apertura (I1), el camino
// sin límite (bancos que aceptan la presencia del dueño) deja hasta 3 por aviso, la publicidad nunca tira un importe real
// (I2), y la resolución del aviso sin sentido.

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

private func decide(_ l: BankLinkInfo, _ trigger: SyncTrigger, _ now: Date, presence: Bool = false) -> SyncDecision {
    SyncPolicy.decide(l, trigger: trigger, now: now, calendar: madrid, localCalendar: madrid, presenceAccepted: presence)
}

private func record(_ l: BankLinkInfo, _ trigger: SyncTrigger, _ t: Date) -> BankLinkInfo {
    let kind = SyncPolicy.quotaKind(l, trigger: trigger, now: t, localCalendar: madrid)
    return l.recordingAttempt(at: t, kind: kind).recordingSuccess(at: t)
}

private struct Seeded {
    var state: UInt64
    mutating func next(_ upper: Int) -> Int {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Int((state >> 33) % UInt64(upper))
    }
}

// MARK: - I1: el aviso ocupa el hueco de una apertura de la tarde, nunca el de la mañana

@Suite struct NoticeMorningReserveTests {
    @Test func anOpenAfterANoticeLeavesTomorrowsFirstOpen() {
        // La variante B de la revisión: 08:00 primera, 09:00 por aviso; la apertura de las 13:00 ya no consulta.
        let withNotice = link([(nov(20, 8), .firstOpen), (nov(20, 9), .notice)])
        #expect(decide(withNotice, .appOpen, nov(20, 13)) == .skip(.budgetUsed(nextAt: nov(21, 5))))
        // Y mañana a las 07:30 la primera apertura consulta.
        #expect(fetches(decide(withNotice, .appOpen, nov(21, 7, 30))))
        // Sin el aviso, la de las 13:00 consulta como siempre.
        #expect(fetches(decide(link([(nov(20, 8), .firstOpen)]), .appOpen, nov(20, 13))))
    }

    @Test func onceTheNoticeLeavesTheWindowOpensAreAsBefore() {
        // El aviso de ayer a las 12:00 ya caducó a las 12:00 de hoy: la apertura de las 13:00 sigue la regla de siempre.
        let l = link([(nov(19, 12), .notice), (nov(20, 8), .firstOpen)])
        #expect(fetches(decide(l, .appOpen, nov(20, 13))))
        // Con él aún dentro pero sin llegar a mañana a las 05:00, la reserva solo cuenta lo que sigue entonces: cabe.
        let early = link([(nov(19, 12, 30), .notice), (nov(20, 7), .firstOpen)])
        #expect(fetches(decide(early, .appOpen, nov(20, 12, 1))))
    }

    @Test func backgroundBeforeTheFirstOpenWithANoticeKeepsBothMornings() {
        // Aviso ayer a las 10:00, nada más: a las 07:00 el segundo plano cabe (hoy queda hueco y mañana también).
        let l = link([(nov(19, 10), .notice)])
        #expect(fetches(decide(l, .background, nov(20, 7))))
    }

    /// Varias aperturas al día, avisos al azar y segundo plano cada hora (sin pulsaciones a mano): la primera apertura de
    /// cada día consulta siempre que habría consultado sin ningún aviso (salvo si otra consulta llegó al banco hace menos
    /// de 120 s: los datos ya son de ese momento). Y nunca más de 4 en 24 h ni más de 3 automáticas.
    @Test(arguments: [UInt64(2), 17, 101, 4242, 65_537, 9, 31])
    func theFirstOpenIsServedAsWithoutNotices(seed: UInt64) {
        var rng = Seeded(state: seed)
        var events: [(Date, SyncTrigger)] = []
        var firstOpenOfDay: [Int: Date] = [:]
        for day in 10...17 {
            var opens: [Date] = []
            for _ in 0..<(2 + rng.next(4)) { opens.append(nov(day, 5 + rng.next(18), rng.next(60))) }
            firstOpenOfDay[day] = opens.min()
            events += opens.map { ($0, .appOpen) }
            for _ in 0..<(1 + rng.next(8)) { events.append((nov(day, rng.next(24), rng.next(60)), .notice)) }
            for h in 0..<24 { events.append((nov(day, h, 50), .background)) }
        }
        events.sort { $0.0 < $1.0 }

        func run(_ list: [(Date, SyncTrigger)]) -> (served: [Int: Bool], fresh: [Int: Bool], notices: Int) {
            var l = link(ok: nov(9, 21))
            var served: [Int: Bool] = [:]
            var fresh: [Int: Bool] = [:]
            var notices = 0
            var reached: [(Date, QuotaKind)] = []
            for (t, trigger) in list {
                let day = madrid.component(.day, from: t)
                let decision = decide(l, trigger, t)
                if trigger == .appOpen, firstOpenOfDay[day] == t {
                    served[day] = fetches(decision)
                    let since = l.lastReachedBank(now: t).map { t.timeIntervalSince($0) } ?? .infinity
                    fresh[day] = since < SyncPolicy.userPresentSpacing
                }
                guard fetches(decision) else { continue }
                let kind = SyncPolicy.quotaKind(l, trigger: trigger, now: t, localCalendar: madrid)
                if kind == .notice { notices += 1 }
                l = l.recordingAttempt(at: t, kind: kind).recordingSuccess(at: t)
                reached.append((t, kind))
                let window = reached.filter { t.timeIntervalSince($0.0) < 86_400 }
                #expect(window.count <= 4, "más de 4 en 24 h a \(t)")
                #expect(window.filter { $0.1 != .manual }.count <= 3, "más de 3 automáticas en 24 h a \(t)")
            }
            return (served, fresh, notices)
        }

        let with = run(events)
        let without = run(events.filter { $0.1 != .notice })
        for day in 11...17 where without.served[day] == true {
            #expect(with.served[day] == true || with.fresh[day] == true,
                    "la primera apertura del día \(day) consultaba sin avisos y con avisos no")
        }
        #expect(with.notices > 0)
    }

    @Test func aManualPressAfterANoticeMayTakeTheOwnersOwnSlot() {
        // 08:00 primera, 09:00 por aviso, 10:00 y 11:00 a mano: las 4 siguen dentro mañana a las 07:30. La cuarta es del
        // dueño y la usó él: la primera apertura de mañana espera a las 08:00. Es lo acordado.
        let l = link([(nov(20, 8), .firstOpen), (nov(20, 9), .notice), (nov(20, 10), .manual), (nov(20, 11), .manual)])
        #expect(decide(l, .appOpen, nov(21, 7, 30)) == .skip(.budgetUsed(nextAt: nov(21, 8))))
        // La pulsación a mano no es la primera apertura: tras ella, la primera de hoy sigue pendiente.
        let pressed = link([(nov(20, 9), .manual)])
        #expect(SyncPolicy.quotaKind(pressed, trigger: .appOpen, now: nov(20, 12), localCalendar: madrid) == .firstOpen)
    }

    /// Lo mismo con pulsaciones a mano. Una pulsación nunca cuenta como «primera apertura servida» (solo se mira la
    /// apertura); y si en las 24 h antes de la primera apertura hubo una pulsación a mano, esa apertura queda fuera de la
    /// comparación (la cuarta es del dueño: si la gastó él tras un aviso, puede quitar el hueco de la mañana).
    @Test(arguments: [UInt64(6), 23, 808, 1_234])
    func withManualPressesOnlyTheOwnersSlotIsAtStake(seed: UInt64) {
        var rng = Seeded(state: seed)
        var events: [(Date, SyncTrigger)] = []
        var firstOpenOfDay: [Int: Date] = [:]
        for day in 10...17 {
            var opens: [Date] = []
            for _ in 0..<(2 + rng.next(4)) { opens.append(nov(day, 5 + rng.next(18), rng.next(60))) }
            firstOpenOfDay[day] = opens.min()
            events += opens.map { ($0, .appOpen) }
            for _ in 0..<(1 + rng.next(8)) { events.append((nov(day, rng.next(24), rng.next(60)), .notice)) }
            for _ in 0..<rng.next(3) { events.append((nov(day, 8 + rng.next(15), rng.next(60)), .manual)) }
            for h in 0..<24 { events.append((nov(day, h, 50), .background)) }
        }
        events.sort { $0.0 < $1.0 }

        func run(_ list: [(Date, SyncTrigger)]) -> (served: [Int: Bool], exempt: [Int: Bool]) {
            var l = link(ok: nov(9, 21))
            var served: [Int: Bool] = [:]
            var exempt: [Int: Bool] = [:]
            var reached: [(Date, QuotaKind)] = []
            for (t, trigger) in list {
                let day = madrid.component(.day, from: t)
                let decision = decide(l, trigger, t)
                if trigger == .appOpen, firstOpenOfDay[day] == t {
                    served[day] = fetches(decision)
                    let since = l.lastReachedBank(now: t).map { t.timeIntervalSince($0) } ?? .infinity
                    let manualBefore = reached.contains { $0.1 == .manual && t.timeIntervalSince($0.0) < 86_400 }
                    exempt[day] = since < SyncPolicy.userPresentSpacing || manualBefore
                }
                guard fetches(decision) else { continue }
                let kind = SyncPolicy.quotaKind(l, trigger: trigger, now: t, localCalendar: madrid)
                l = l.recordingAttempt(at: t, kind: kind).recordingSuccess(at: t)
                reached.append((t, kind))
                let window = reached.filter { t.timeIntervalSince($0.0) < 86_400 }
                #expect(window.count <= 4, "más de 4 en 24 h a \(t)")
                #expect(window.filter { $0.1 != .manual }.count <= 3, "más de 3 automáticas en 24 h a \(t)")
            }
            return (served, exempt)
        }

        let with = run(events)
        let without = run(events.filter { $0.1 != .notice })
        for day in 11...17 where without.served[day] == true && with.exempt[day] != true {
            #expect(with.served[day] == true, "la primera apertura del día \(day) consultaba sin avisos y con avisos no")
        }
    }
}

// MARK: - Camino sin límite: bancos que aceptan la presencia del dueño

@Suite struct NoticeWithPresenceTests {
    @Test func upToThreeNoticeQueriesWithThirtyMinutes() {
        var l = link(ok: nov(19, 9))
        #expect(fetches(decide(l, .notice, nov(20, 8), presence: true)))
        l = record(l, .notice, nov(20, 8))
        #expect(decide(l, .notice, nov(20, 8, 20), presence: true) == .skip(.fresh))
        #expect(fetches(decide(l, .notice, nov(20, 8, 30), presence: true)))
        l = record(l, .notice, nov(20, 8, 30))
        #expect(fetches(decide(l, .notice, nov(20, 9), presence: true)))
        l = record(l, .notice, nov(20, 9))
        #expect(decide(l, .notice, nov(20, 9, 30), presence: true) == .skip(.budgetUsed(nextAt: nov(21, 8))))
        // Por el camino limitado, la segunda del día ya no habría cabido.
        let limited = record(link(ok: nov(19, 9)), .notice, nov(20, 8))
        if case .skip(.budgetUsed) = decide(limited, .notice, nov(20, 8, 30)) {} else {
            Issue.record("por el camino limitado la segunda por aviso del día no debía consultar")
        }
    }

    @Test func oneUnattendedSlotStaysForBackground() {
        // Sin segundo plano en 24 h: con «tras conectar» y dos por aviso, una tercera por aviso dejaría las 4 gastadas.
        let noBackground = link([(nov(20, 7), .manual), (nov(20, 8), .notice), (nov(20, 8, 30), .notice)])
        #expect(decide(noBackground, .notice, nov(20, 9), presence: true) == .skip(.budgetUsed(nextAt: nov(21, 7))))
        // Si el segundo plano ya consultó, la tercera por aviso cabe (4 en total).
        let withBackground = link([(nov(20, 7), .background), (nov(20, 8), .notice), (nov(20, 8, 30), .notice)])
        #expect(fetches(decide(withBackground, .notice, nov(20, 9), presence: true)))
    }

    @Test func backgroundMayBeTheFourthWithPresence() {
        let l = link([(nov(19, 8), .notice), (nov(19, 8, 30), .notice), (nov(19, 9), .notice)])
        #expect(fetches(decide(l, .background, nov(20, 7), presence: true)))
        #expect(decide(l, .background, nov(20, 7)) == .skip(.budgetUsed(nextAt: nov(20, 8))))
        #expect(decide(l, .background, nov(20, 6), presence: true) == .skip(.budgetUsed(nextAt: nov(20, 7))))
    }

    @Test func theCapsAnd429StillHold() {
        let full = link([(nov(20, 7), .background), (nov(20, 8), .notice), (nov(20, 8, 30), .notice), (nov(20, 9), .notice)])
        #expect(decide(full, .notice, nov(20, 12), presence: true) == .skip(.budgetUsed(nextAt: nov(21, 7))))
        let waiting = link(ok: nov(19, 9)).recordingFailure(.rateLimited, at: nov(20, 9))
        #expect(decide(waiting, .notice, nov(20, 10), presence: true) == .skip(.waiting(until: nov(20, 15))))
    }

    @Test(arguments: [UInt64(1), 77, 555])
    func aWeekOfNoticesNeverPassesTheLimit(seed: UInt64) {
        var rng = Seeded(state: seed)
        var events: [(Date, SyncTrigger)] = []
        for day in 10...16 {
            for _ in 0..<(2 + rng.next(12)) { events.append((nov(day, rng.next(24), rng.next(60)), .notice)) }
            for h in 0..<24 { events.append((nov(day, h, 10), .background)) }
        }
        events.sort { $0.0 < $1.0 }
        var l = link(ok: nov(9, 21))
        var reached: [(Date, QuotaKind)] = []
        for (t, trigger) in events where fetches(decide(l, trigger, t, presence: true)) {
            l = record(l, trigger, t)
            reached.append((t, trigger == .notice ? .notice : .background))
            let window = reached.filter { t.timeIntervalSince($0.0) < 86_400 }
            #expect(window.count <= 4, "más de 4 en 24 h a \(t)")
            #expect(window.filter { $0.1 == .notice }.count <= 3, "más de 3 por aviso en 24 h a \(t)")
            #expect(reached.filter { $0.1 == .notice && t.timeIntervalSince($0.0) < SyncPolicy.noticeSpacing }.count <= 1)
        }
        #expect(reached.filter { $0.1 == .notice }.count > 7)
    }
}

// MARK: - I2: la publicidad nunca tira un movimiento con importe

@Suite struct PromotionalTailTests {
    private func movement(_ body: String) -> ParsedMovement? {
        if case .movement(let m) = parseNotification(bank: .rev, title: nil, subtitle: nil, body: body) { return m }
        return nil
    }

    @Test func aCardPaymentWithAPromoTail() throws {
        let m = try #require(movement("Pago con tarjeta de 12,50 € en Zara. Sin comisiones en el extranjero"))
        #expect(m.kind == .payment)
        #expect(m.amountCents == 1_250)
        #expect(m.merchant == "Zara")
    }

    @Test func aPurchaseWithAnActivateTail() throws {
        let m = try #require(movement("Compra de 30,00 € en Amazon. Activa Revolut Pay para pagar más rápido"))
        #expect(m.kind == .payment)
        #expect(m.amountCents == 3_000)
    }

    @Test func thePromoFigureIsNotTheAmount() throws {
        let m = try #require(movement("Pago de 20,00 € a Ana. Invita a tus amigos y gana 50 €"))
        #expect(m.kind == .payment)
        #expect(m.amountCents == 2_000)
        #expect(m.merchant == "Ana")
    }

    @Test func interestWithItsRate() throws {
        let m = try #require(movement("Pago de intereses de 3,12 € (2,25 % TAE)"))
        #expect(m.kind == .income)
        #expect(m.amountCents == 312)
    }

    @Test func anEnglishPaymentWithAnEarnTailIsNotIgnored() {
        #expect(parseNotification(bank: .rev, title: nil, subtitle: nil, body: "€12.50 at Tesco. Earn 1% cashback") != .ignore)
    }

    @Test func onlyAPromoFigureIsStillIgnored() {
        for text in ["Recibe tu nómina en Revolut y gana 50 €", "Hasta un 2,25 % TAE", "Invita y gana 50 €",
                     "Consigue 10,00 € por cada amigo"] {
            #expect(parseNotification(bank: .rev, title: nil, subtitle: nil, body: text) == .ignore, "\(text)")
        }
    }

    @Test func amountlessWithAStrongPhraseIsKept() {
        for text in ["Pago con tarjeta en Zara. Sin comisiones en el extranjero", "Transferencia enviada. Invita a tus amigos",
                     "Has gastado… Compra de entradas realizada"] {
            #expect(parseNotification(bank: .rev, title: nil, subtitle: nil, body: text) == .noAmount, "\(text)")
        }
    }

    @Test func theLogSaysRecorded() {
        var ledger = Ledger()
        let pass = ledger.passQuickNotice("Pago con tarjeta de 12,50 € en Zara. Sin comisiones en el extranjero",
                                          bank: .rev, now: nov(20, 10))
        #expect(pass.result == .recorded)
        #expect(ledger.state.movements.count == 1)
    }
}

// MARK: - Resolución del aviso sin sentido y aviso en cualquier consulta

private let cal = bankingCalendar

private func row(day: Date, cents: Int, imported: Date) -> Movement {
    Movement(bank: .rev, amountCents: cents, merchant: "Gimnasio Sol", kind: cents < 0 ? .payment : .income, source: .bank,
             date: day, importedAt: imported)
}

@Suite struct AmountlessResolutionRonda1Tests {
    private let unsigned = UnreadNotice(bank: .rev, text: "Te han cobrado la cuota", date: nov(20, 12))

    @Test func anUnsignedNoticeNeedsARowFromItsDaySeenAfterIt() {
        let sameDayAfter = row(day: nov(20, 12), cents: -2_000, imported: nov(20, 12, 5))
        #expect(amountlessNoticePairs(notices: [unsigned], added: [sameDayAfter], bank: .rev, fetchedAt: nov(20, 12, 5),
                                      calendar: cal).count == 1)
        let dayBefore = row(day: nov(19, 12), cents: -2_000, imported: nov(20, 12, 5))
        #expect(amountlessNoticePairs(notices: [unsigned], added: [dayBefore], bank: .rev, fetchedAt: nov(20, 12, 5),
                                      calendar: cal).isEmpty)
        let seenBefore = row(day: nov(20, 9), cents: -2_000, imported: nov(20, 11))
        #expect(amountlessNoticePairs(notices: [unsigned], added: [seenBefore], bank: .rev, fetchedAt: nov(20, 12, 5),
                                      calendar: cal).isEmpty)
    }

    @Test func aSignedNoticeKeepsTheDayBefore() {
        let income = UnreadNotice(bank: .rev, text: "Bizum recibido", date: nov(20, 0, 5))
        let lateNight = row(day: nov(19, 12), cents: 2_000, imported: nov(20, 0, 10))
        #expect(amountlessNoticePairs(notices: [income], added: [lateNight], bank: .rev, fetchedAt: nov(20, 0, 10),
                                      calendar: cal).count == 1)
    }

    @Test func applyReportsTheResolvedNotices() {
        var ledger = Ledger(state: LedgerState(links: [.rev: link(ok: nov(19, 9))]))
        _ = ledger.ingest(.notification(bank: .rev, title: nil, subtitle: nil, body: "Te han cobrado la cuota"), now: nov(20, 12))
        let applied = ledger.applyBankFetch(
            bank: .rev,
            records: [BankRecord(ref: "c1", bank: .rev, amountCents: -2_000, timing: .bookingDay(nov(20, 12)), status: .booked,
                                 merchant: "Gimnasio Sol")],
            balance: nil, dateFrom: nov(13, 0), complete: true, fetchedAt: nov(20, 12, 5), calendar: cal)
        #expect(applied?.resolvedNotices == 1)
        #expect(ledger.state.unread.isEmpty)
        let nothing = ledger.applyBankFetch(
            bank: .rev, records: [], balance: nil, dateFrom: nov(13, 0), complete: false, fetchedAt: nov(20, 13), calendar: cal)
        #expect(nothing?.resolvedNotices == 0)
    }
}
