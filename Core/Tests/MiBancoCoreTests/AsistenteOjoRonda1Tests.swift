import Foundation
import Testing
@testable import MiBancoCore

// Asistente y ojo, ronda de arreglos 1. En la hoja de Nyx, con el ojo cerrado, la contraparte se decide con la MISMA regla
// que la pantalla de bloqueo (`lockScreenCounterparty`): una tienda conserva su nombre; una persona, «… una persona»; un
// nombre suelto sin señal de tienda ni de persona (`.unnamed`), la frase neutra («Pago» / «Ingreso» con su banco), sin el
// nombre. Vale para las respuestas, el resumen (también «Ojo con esto») y las tarjetas «Te puede interesar» (C1).
// Nombres e importes inventados.

private let cal: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Europe/Madrid")!
    c.locale = Locale(identifier: "es_ES")
    return c
}()

private func at(_ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
    cal.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
}

private let now = at(11, 20, 12)
private let hiddenWords = ["Ana", "Inventada", "Pedro", "Inventado"]

/// Una persona (el aviso lo marcó).
private func person(_ cents: Int, _ name: String, _ date: Date) -> Movement {
    Movement(bank: .rev, amountCents: cents, merchant: name, kind: cents < 0 ? .payment : .income, source: .notification,
             date: date, isShop: false, personPayment: true)
}

/// Un nombre suelto: ni tienda ni persona segura (`.unnamed`).
private func bare(_ cents: Int, _ name: String, _ date: Date) -> Movement {
    Movement(bank: .rev, amountCents: cents, merchant: name, kind: cents < 0 ? .payment : .income, source: .notification,
             date: date, isShop: false)
}

/// Una tienda (el aviso dijo « en »).
private func shop(_ cents: Int, _ name: String, _ date: Date) -> Movement {
    Movement(bank: .rev, amountCents: cents, merchant: name, kind: cents < 0 ? .payment : .income, source: .notification,
             date: date, isShop: cents < 0)
}

private func state(_ movements: [Movement], rev: Int = 500_000) -> LedgerState {
    var s = LedgerState()
    s.balances[.rev] = ManualBalance(cents: rev, setAt: now, origin: .manual)
    s.balances[.ima] = ManualBalance(cents: 900_000, setAt: now, origin: .manual)
    s.movements = movements
    return s
}

private func answer(_ intent: AssistantIntent, _ s: LedgerState) -> AssistantAnswer {
    answerIntent(intent, state: s, portfolio: nil, book: AccountBook(), now: now, calendar: cal)
}

private func open(_ line: BriefingLine) -> String { render(line.shownParts(hidden: false), .plain) }
private func closed(_ line: BriefingLine) -> String { render(line.shownParts(hidden: true), .plain) }
private func names(_ text: String) -> Bool { hiddenWords.contains { text.contains($0) } }

/// Con el ojo cerrado ninguna línea dice el nombre, y la que lo decía abierta no lleva ninguna cifra. Devuelve cuántas
/// líneas lo decían con el ojo abierto.
@discardableResult
private func expectHidden(_ a: AssistantAnswer, _ label: String) -> Int {
    var named = 0
    for line in a.lines {
        let c = closed(line)
        #expect(!names(c), "\(label): nombre con el ojo cerrado: \(c)")
        if names(open(line)) {
            named += 1
            #expect(!c.contains { $0.isNumber }, "\(label): cifra en la variante cerrada: \(c)")
        }
    }
    #expect(!names(spokenAssistantAnswer(a, privateMode: true)), "\(label): la voz dice el nombre")
    return named
}

// MARK: - Tarjetas «Te puede interesar»

private func cards(_ s: LedgerState) -> [InterestCard] {
    interestCards(state: s, portfolio: nil, book: AccountBook(), now: now, calendar: cal)
}

private func cardOpen(_ c: InterestCard) -> String { render(c.parts, .plain) }
private func cardClosed(_ c: InterestCard) -> String {
    render(shownBriefingParts(c.parts, closed: c.closedParts, hidden: true), .plain)
}

/// Un pago mensual de 450 € el 22 (dos meses) con 100 € en Revolut: falta saldo para el del 22 nov.
private func shortfallState(_ make: (Int, String, Date) -> Movement, _ name: String) -> LedgerState {
    state([make(-45_000, name, at(9, 22)), make(-45_000, name, at(10, 22))], rev: 10_000)
}

/// Un pago mensual que sube de 400 € a 450 € hace cinco días.
private func priceChangeState(_ make: (Int, String, Date) -> Movement, _ name: String) -> LedgerState {
    state([make(-40_000, name, at(10, 15)), make(-45_000, name, at(11, 15))])
}

/// Tres pagos de 20 € y uno de 90 € hace dos días (más del triple de lo habitual).
private func unusualState(_ make: (Int, String, Date) -> Movement, _ name: String) -> LedgerState {
    state([make(-2_000, name, at(9, 1)), make(-2_000, name, at(10, 1)), make(-2_000, name, at(11, 1)),
           make(-9_000, name, at(11, 18))])
}

@Suite struct AsistenteOjoTarjetasTests {
    @Test(arguments: [("persona", true), ("sin nombre seguro", false)])
    func lasTresTarjetasNoNombranConElOjoCerrado(caso: String, isPerson: Bool) {
        let make: (Int, String, Date) -> Movement
        if isPerson { make = person } else { make = bare }
        let name = isPerson ? "Ana Inventada" : "Pedro Inventado"
        let cases: [(AssistantTopic, LedgerState)] = [(.shortfall, shortfallState(make, name)),
                                                      (.subscriptionPriceChange, priceChangeState(make, name)),
                                                      (.unusualPayment, unusualState(make, name))]
        for (topic, s) in cases {
            let card = cards(s).first { $0.topic == topic }
            #expect(card != nil, "\(caso): falta la tarjeta \(topic)")
            guard let card else { continue }
            #expect(cardOpen(card).contains(name), "\(caso) \(topic): con el ojo abierto, el nombre: \(cardOpen(card))")
            let c = cardClosed(card)
            #expect(!names(c), "\(caso) \(topic): nombre con el ojo cerrado: \(c)")
            #expect(!c.contains { $0.isNumber }, "\(caso) \(topic): cifra con el ojo cerrado: \(c)")
            #expect(!names(card.title), "\(caso) \(topic): el título nombra: \(card.title)")
        }
    }

    @Test func lasTarjetasDeUnaTiendaConservanElNombre() {
        let cases: [(AssistantTopic, LedgerState)] = [(.shortfall, shortfallState(shop, "Netflix")),
                                                      (.subscriptionPriceChange, priceChangeState(shop, "Netflix")),
                                                      (.unusualPayment, unusualState(shop, "Mercadona"))]
        for (topic, s) in cases {
            let card = cards(s).first { $0.topic == topic }
            #expect(card != nil, "Falta la tarjeta \(topic)")
            guard let card else { continue }
            let name = topic == .unusualPayment ? "Mercadona" : "Netflix"
            #expect(cardClosed(card).contains(name), "\(topic): la tienda pierde su nombre: \(cardClosed(card))")
            #expect(card.closedParts == nil)
        }
    }

    @Test func lasFrasesCerradasDeLasTarjetas() {
        func text(_ s: LedgerState, _ topic: AssistantTopic) -> String? {
            cards(s).first { $0.topic == topic }.map(cardClosed)
        }
        #expect(text(shortfallState(person, "Ana Inventada"), .shortfall)
            == "Viene un pago a una persona en Revolut y el saldo no llega.")
        #expect(text(shortfallState(bare, "Pedro Inventado"), .shortfall) == "Viene un pago en Revolut y el saldo no llega.")
        #expect(text(priceChangeState(person, "Ana Inventada"), .subscriptionPriceChange)
            == "Un pago mensual a una persona ha subido de precio.")
        #expect(text(priceChangeState(bare, "Pedro Inventado"), .subscriptionPriceChange) == "Una suscripción ha subido de precio.")
        #expect(text(unusualState(person, "Ana Inventada"), .unusualPayment) == "Un pago a una persona más alto de lo habitual.")
        #expect(text(unusualState(bare, "Pedro Inventado"), .unusualPayment) == "Un pago más alto de lo habitual.")
    }
}

// MARK: - Respuestas con un nombre suelto (`.unnamed`)

@Suite struct AsistenteOjoSinNombreSeguroTests {
    private let month = state([
        bare(60_000, "Pedro Inventado", at(11, 19, 20)),
        bare(-45_000, "Pedro Inventado", at(11, 19, 21)),
        shop(-12_345, "Mercadona", at(11, 17)),
    ])

    @Test func ingresosYMayoresPagos() {
        let inc = answer(.income(month: .current), month)
        #expect(inc.lines.contains { closed($0) == "Ingreso en Revolut." })
        #expect(expectHidden(inc, "ingresos") == 1)
        let big = answer(.biggestPayments(month: .current), month)
        #expect(big.lines.contains { closed($0) == "Pago con Revolut." })
        #expect(big.lines.contains { closed($0).contains("Mercadona") }, "La tienda conserva su nombre")
        #expect(expectHidden(big, "mayores pagos") == 1)
    }

    @Test func gastoPorUnNombreSuelto() {
        let a = answer(.spending(month: .current, category: nil, merchant: "Pedro Inventado", bank: nil), month)
        #expect(a.lines.first.map(closed) == "Este mes tienes pagos a ese nombre.")
        #expect(expectHidden(a, "gasto por nombre") == 1)
        let empty = answer(.spending(month: .previous, category: nil, merchant: "Pedro Inventado", bank: nil), month)
        #expect(empty.lines.first.map(closed) == "No tienes pagos a ese nombre el mes pasado.")
        #expect(expectHidden(empty, "sin pagos a un nombre") == 1)
    }

    @Test func suscripcionesProximosCobrosIngresoPrevistoYFaltaDeSaldo() {
        let s = state([
            bare(-45_000, "Pedro Inventado", at(9, 22)), bare(-45_000, "Pedro Inventado", at(10, 22)),
            bare(60_000, "Ana Inventada", at(9, 25)), bare(60_000, "Ana Inventada", at(10, 25)),
        ], rev: 10_000)
        let subs = answer(.subscriptions, s)
        #expect(subs.lines.contains { closed($0) == "Pago mensual en Revolut." })
        #expect(expectHidden(subs, "suscripciones") == 1)
        let up = answer(.upcomingCharges(bank: nil), s)
        #expect(up.lines.contains { closed($0) == "Próximo pago en Revolut." })
        #expect(up.lines.contains { closed($0) == "Ingreso previsto en Revolut." })
        #expect(up.lines.contains { closed($0) == "Viene un pago en Revolut y el saldo no llega." })
        #expect(expectHidden(up, "próximos cobros") >= 3)
    }

    @Test func resumenDesdeAyer() {
        let a = answer(.briefingRecap, month)
        #expect(a.lines.contains { closed($0) == "Ingreso en Revolut." })
        #expect(a.lines.contains { closed($0) == "Pago con Revolut." })
        expectHidden(a, "resumen")
    }

    @Test func elResumenDeLaHojaLoQueVieneYElConsejo() {
        // «Lo que viene» y el consejo de falta de saldo del resumen de la hoja (no entran en «desde ayer»).
        typealias Case = (make: (Int, String, Date) -> Movement, name: String, charge: String, expected: String, tip: String)
        let personCase: Case = (person, "Ana Inventada", "Próximo pago a una persona en Revolut.",
                                "Ingreso previsto de una persona en Revolut.",
                                "Viene un pago a una persona en Revolut y el saldo no llega.")
        let bareCase: Case = (bare, "Pedro Inventado", "Próximo pago en Revolut.", "Ingreso previsto en Revolut.",
                              "Viene un pago en Revolut y el saldo no llega.")
        for (make, name, charge, expected, tip) in [personCase, bareCase] {
            // Pago mensual el 22 (el próximo, pasado mañana), ingreso mensual el 25 y un pago de ayer (para que el día no
            // sea tranquilo y salga «Lo que viene» entero).
            let s = state([make(-45_000, name, at(9, 22)), make(-45_000, name, at(10, 22)),
                           make(60_000, name, at(9, 25)), make(60_000, name, at(10, 25)),
                           shop(-1_000, "Mercadona", at(11, 19, 21))], rev: 10_000)
            let input = briefingInput(state: s, portfolio: nil, book: AccountBook(),
                                      record: BriefingRecord(shownAt: now, since: now.addingTimeInterval(-86_400)),
                                      isFirst: false, now: now, calendar: cal)
            let b = makeBriefing(input, calendar: cal)
            let all = b.sections.flatMap(\.lines) + (b.tip.map { [$0] } ?? [])
            #expect(all.contains { closed($0) == charge }, "\(name): \(all.map(closed))")
            #expect(all.contains { closed($0) == expected }, "\(name): \(all.map(closed))")
            #expect(b.tip.map(closed) == tip, "\(name): \(b.tip.map(closed) ?? "sin consejo")")
            for line in all { #expect(!names(closed(line)), "\(name): \(closed(line))") }
        }
    }
}

// MARK: - «Ojo con esto»: el texto cerrado de cada aviso

@Suite struct AsistenteOjoAvisosTests {
    private func recapAttention(_ movements: [Movement]) -> [BriefingLine] {
        answer(.briefingRecap, state(movements)).lines.filter { $0.id.hasPrefix("attention-") }
    }

    @Test func pagoGrande() {
        let p = recapAttention([person(-45_000, "Ana Inventada", at(11, 19, 21))])
        #expect(p.first?.id == "attention-0")
        #expect(p.first.map(open)?.contains("Ana Inventada") == true)
        #expect(p.first.map(closed) == "Pago grande a una persona")
        let u = recapAttention([bare(-45_000, "Pedro Inventado", at(11, 19, 21))])
        #expect(u.first?.id == "attention-0")
        #expect(u.first.map(open)?.contains("Pedro Inventado") == true)
        #expect(u.first.map(closed) == "Pago grande")
        let s = recapAttention([shop(-45_000, "Mercadona", at(11, 19, 21))])
        #expect(s.first.map(closed)?.contains("Mercadona") == true, "La tienda conserva su nombre")
    }

    @Test func posibleCobroDuplicado() {
        let p = recapAttention([person(-5_000, "Ana Inventada", at(11, 19, 21)), person(-5_000, "Ana Inventada", at(11, 19, 21, 3))])
        #expect(p.first?.id == "attention-0")
        #expect(p.first.map(open)?.contains("Ana Inventada") == true)
        #expect(p.first.map(closed) == "Posible cobro duplicado a una persona. Dos cargos iguales en pocos minutos")
        let u = recapAttention([bare(-5_000, "Pedro Inventado", at(11, 19, 21)), bare(-5_000, "Pedro Inventado", at(11, 19, 21, 3))])
        #expect(u.first?.id == "attention-0")
        #expect(u.first.map(closed) == "Posible cobro duplicado. Dos cargos iguales en pocos minutos")
    }

    @Test func elPagoPocoHabitualNoEntraEnOjoConEsto() {
        // Es un aviso informativo (`.info`), no de atención: no sale en «Ojo con esto» (sale como tarjeta, arriba).
        let movements = [person(-2_000, "Ana Inventada", at(9, 1)), person(-2_000, "Ana Inventada", at(10, 1)),
                         person(-2_000, "Ana Inventada", at(11, 1)), person(-9_000, "Ana Inventada", at(11, 19, 21))]
        #expect(recapAttention(movements).isEmpty)
        #expect(insights(for: state(movements), now: now, calendar: cal).contains { $0.kind == .unusualPayment })
    }
}
