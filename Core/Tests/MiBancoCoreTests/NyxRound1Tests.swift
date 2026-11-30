import Foundation
import Testing
@testable import MiBancoCore

private let cal: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Europe/Madrid")!
    c.locale = Locale(identifier: "es_ES")
    return c
}()

private func date(_ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
    cal.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
}

private func nov(_ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date { date(11, day, hour, minute) }

private func pay(_ cents: Int, _ merchant: String, _ when: Date, bank: BankID = .rev) -> Movement {
    Movement(bank: bank, amountCents: -cents, merchant: merchant, kind: .payment, source: .notification, date: when)
}

private func ob(_ situation: NyxSituation, _ subject: String, _ priority: NyxPriority = .normal,
                at: Date = nov(26, 9)) -> NyxObservation {
    NyxObservation(situation: situation, subject: subject, priority: priority, observedAt: at, facts: NyxFacts())
}

/// Ronda 1 de arreglos de Nyx fase 2 (revisiones A y B).
@Suite struct NyxRound1Tests {
    // MARK: - I-2 (B): ojo cerrado = ninguna cifra

    @Test func ojoCerradoSinHorasNiRecuentosNiDias() {
        #expect(nyxWithoutDigits("Desde ayer a las 22:10 entraron ••• y gastaste ••• en 2 pagos.")
                == "Desde ayer entraron ••• y gastaste ••• en algunos pagos.")
        #expect(nyxWithoutDigits("Domingo 22: Spotify, •••") == "Domingo: Spotify, •••")
        #expect(nyxWithoutDigits("El mes pasado gastaste ••• en Mercadona (3 pagos).")
                == "El mes pasado gastaste ••• en Mercadona (algunos pagos).")
        #expect(nyxWithoutDigits("25 oct · Mercadona · •••") == "En octubre · Mercadona · •••")
        #expect(nyxWithoutDigits("Llevas 1 pago y 1 suscripción.") == "Llevas un pago y una suscripción.")
        #expect(nyxWithoutDigits("Te cobran el 27 de noviembre.") == "Te cobran en noviembre.")
        #expect(nyxWithoutDigits("Hay 2 avisos: Revolut e imagin.") == "Hay algunos avisos: Revolut e imagin.")
    }

    @Test func ojoCerradoNuncaDejaUnDigito() {
        let samples = [
            "Quedan 12 días y vas al 3,5 % del presupuesto.",
            "Último cobro: 03/11/2026, 4 veces este año, 1.624 en total",
            "Faltan −20 para el mínimo y +7 de margen",
            "Semana 48: 9 movimientos",
        ]
        for text in samples {
            let out = nyxWithoutDigits(text)
            #expect(!out.contains(where: { $0.isNumber }), "Quedan cifras en «\(out)»")
            #expect(nyxWithoutDigits(out) == out)
        }
        #expect(nyxWithoutDigits("Nada nuevo desde ayer.") == "Nada nuevo desde ayer.")
    }

    @Test func aperturaYVozConElOjoCerradoSinCifras() {
        let input = BriefingInput(now: nov(26, 9), since: nov(25, 22, 10), isFirst: false, totalCents: 162_475,
                                  payments: [MovementDigest(id: UUID(), bank: .rev, name: "Zara", cents: 4995, date: nov(25, 23)),
                                             MovementDigest(id: UUID(), bank: .rev, name: "Bar", cents: 300, date: nov(26, 8))],
                                  upcoming: [UpcomingCharge(name: "Spotify", bank: .rev, cents: 1099, date: nov(29))])
        for choice in [nil, 1, 2, 3] {
            let u = nyxDailyUpdate(input: input, candidates: [], focusChoice: nil, openingChoice: choice,
                                   seenSinceLastLook: 3, privateMode: true, calendar: cal)
            #expect(!u.opening.contains(where: { $0.isNumber }), "Apertura con cifras: \(u.opening)")
            let spoken = nyxSpokenUpdate(u, input: input, privateMode: true, calendar: cal)
            #expect(!spoken.text.contains(where: { $0.isNumber }), "Voz con cifras: \(spoken.text)")
        }
    }

    // MARK: - I-3 (A): marcar como visto solo lo enseñado

    @Test func marcarVistoSoloLoQueSeEnseno() {
        var memory = NyxMemory()
        memory.record(ob(.salary, "a"), delivery: .list, now: nov(26, 9))
        memory.record(ob(.salary, "b"), delivery: .list, now: nov(26, 9))
        let shown = Set(memory.entries.map(\.id))
        // Mientras la hoja estaba abierta, el motor apuntó otra.
        memory.record(ob(.salary, "c"), delivery: .list, now: nov(26, 10))
        memory.markSeen(shown, now: nov(26, 11))
        #expect(memory.entries.first { $0.id == ob(.salary, "c").id }?.status == .new)
        #expect(memory.entries.filter { $0.status == .seen }.count == 2)
    }

    // MARK: - I-2 / I-4 (A): un aviso dentro de la app solo cuenta si se enseñó

    @Test func avisoEnEsperaNoGastaCupoHastaQueSeEnsena() {
        var memory = NyxMemory()
        let o = ob(.shortfall, "rev|spotify|2026-11-27", .urgent)
        memory.apply([NyxDecision(observation: o, delivery: .banner)], now: nov(26, 9), holdingBanners: true)
        #expect(memory.entries.first?.delivery == .list)
        #expect(memory.interruptions.isEmpty && memory.lastInterruption.isEmpty)

        let confirmed = memory.confirmBanner(o.id, now: nov(26, 9, 1))
        #expect(confirmed)
        #expect(memory.entries.first?.delivery == .banner)
        #expect(memory.interruptions == [nov(26, 9, 1)])
        #expect(memory.lastInterruption[NyxSituation.shortfall.rawValue] == nov(26, 9, 1))
        // Nunca cuenta dos veces, ni algo que no existe.
        let again = memory.confirmBanner(o.id, now: nov(26, 9, 2))
        let unknown = memory.confirmBanner("no-existe", now: nov(26, 9, 2))
        #expect(!again && !unknown)
        #expect(memory.interruptions.count == 1)
    }

    @Test func sinEsperaElAvisoSeApuntaComoAntes() {
        var memory = NyxMemory()
        let o = ob(.shortfall, "x", .urgent)
        memory.apply([NyxDecision(observation: o, delivery: .banner)], now: nov(26, 9))
        #expect(memory.entries.first?.delivery == .banner && memory.interruptions.count == 1)
    }

    @Test func conLaAppAbiertaUnCobroQueLlegaEsUnAvisoDentro() {
        let o = ob(.unusualPayment, "m", .normal)
        let open = nyxDecide([o], memory: NyxMemory(), talk: .whenItMatters, moment: .notice, appActive: true,
                             mutedMerchants: [], alertSettings: AlertSettings(), now: nov(26, 12), calendar: cal)
        #expect(open.first?.delivery == .banner)
        let closed = nyxDecide([o], memory: NyxMemory(), talk: .whenItMatters, moment: .notice, appActive: false,
                               mutedMerchants: [], alertSettings: AlertSettings(), now: nov(26, 12), calendar: cal)
        #expect(closed.first?.delivery == .notification)
    }

    // MARK: - m-1 (A): «Te avisó Avisos» solo si Avisos publicó

    @Test func soloCuentaComoAvisosLoQueAvisosPublico() throws {
        let prior = [pay(2000, "Mercadona", nov(2)), pay(2100, "Mercadona", nov(9)), pay(1900, "Mercadona", nov(16))]
        let new = pay(7000, "Mercadona", nov(26, 10))
        let state = LedgerState(balances: [:], movements: prior + [new], unread: [], alertSettings: AlertSettings(),
                                mutedMerchants: [], categoryOverrides: [:], budgets: Budgets(), links: [:])
        let none = nyxMoneyObservations(state: state, book: AccountBook(), newMovementIDs: [new.id], moment: .notice,
                                        now: nov(26, 10, 1), calendar: cal, publishedInstantAlertIDs: [])
        #expect(try #require(none.first { $0.situation == .unusualPayment }).viaInstantAlert == false)
        let all = nyxMoneyObservations(state: state, book: AccountBook(), newMovementIDs: [new.id], moment: .notice,
                                       now: nov(26, 10, 1), calendar: cal)
        let alertIDs = Set(immediateAlerts(afterStoring: new, in: state, now: nov(26, 10, 1), calendar: cal,
                                           notSpending: spendingExclusions(in: state, now: nov(26, 10, 1))).map(\.id))
        let published = nyxMoneyObservations(state: state, book: AccountBook(), newMovementIDs: [new.id], moment: .notice,
                                             now: nov(26, 10, 1), calendar: cal, publishedInstantAlertIDs: alertIDs)
        #expect(all.first { $0.situation == .unusualPayment }?.viaInstantAlert == true)
        #expect(published == all)
    }

    // MARK: - I-5 (A): la cuenta de una vez da lo mismo que paso a paso

    @Test func laCuentaDeUnaVezEsLaMismaQuePasoAPaso() {
        let budgets = Budgets(monthlyCents: 50_000)
        let state = LedgerState(
            balances: [.rev: ManualBalance(cents: 3000, setAt: nov(26, 9), fromBank: true),
                       .ima: ManualBalance(cents: 100_000, setAt: nov(26, 9), fromBank: true)],
            movements: [pay(1099, "Spotify", date(9, 27)), pay(1099, "Spotify", date(10, 27)),
                         pay(2000, "Mercadona", nov(2)), pay(2100, "Mercadona", nov(9)), pay(7000, "Mercadona", nov(26, 8))],
            unread: [], alertSettings: AlertSettings(), mutedMerchants: [], categoryOverrides: [:], budgets: budgets, links: [:])
        var book = AccountBook()
        book.floors[.rev] = 2500
        var memory = NyxMemory()
        memory.lastLookAt = nov(25, 22)
        memory.record(ob(.salary, "antes", at: nov(25, 9)), delivery: .list, now: nov(25, 9))
        let record = BriefingRecord(shownAt: nov(26, 12), since: nov(25, 9))
        let now = nov(26, 12)

        let once = nyxOpenComputation(state: state, portfolio: nil, book: book, record: record, isFirst: false,
                                      memory: memory, now: now, calendar: cal)

        let input = briefingInput(state: state, portfolio: nil, book: book, record: record, isFirst: false, now: now, calendar: cal)
        let briefing = makeNyxBriefing(input, calendar: cal)
        let current = nyxMoneyObservations(
            state: state, book: book, newMovementIDs: nyxNewMovementIDs(in: state, since: memory.lastLookAt, now: now),
            moment: .open, now: now, calendar: cal
        ) + nyxLearningObservations(memory: memory, alertSettings: state.alertSettings,
                                    mutedMerchants: state.mutedMerchants, now: now, calendar: cal)
        let candidates = nyxFocusCandidates(current: current, memory: memory, briefing: briefing, input: input,
                                            now: now, calendar: cal)
        #expect(once.input == input)
        #expect(once.briefing == briefing)
        #expect(once.observations == current)
        #expect(once.focusCandidates == candidates)
        #expect(!once.observations.isEmpty)

        for privateMode in [false, true] {
            let stepByStep = nyxDailyUpdate(input: input, candidates: candidates, focusChoice: 1, openingChoice: 1,
                                            seenSinceLastLook: 1, privateMode: privateMode, calendar: cal)
            let reused = nyxDailyUpdate(input: once.input, briefing: once.briefing, candidates: once.focusCandidates,
                                        focusChoice: 1, openingChoice: 1, seenSinceLastLook: 1,
                                        privateMode: privateMode, calendar: cal)
            #expect(stepByStep == reused)
        }
    }
}
