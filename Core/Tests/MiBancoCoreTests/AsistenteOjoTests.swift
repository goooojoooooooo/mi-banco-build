import Foundation
import Testing
@testable import MiBancoCore

// Asistente y ojo: con el ojo cerrado (o la pantalla grabándose) ninguna respuesta general del asistente enseña el nombre
// de una PERSONA, ni en pantalla, ni en VoiceOver, ni en la voz. Cada línea que nombra a una persona lleva su variante
// cerrada (sin el nombre y sin cifras) y la elige la misma pieza de siempre (`BriefingLine.shownParts`). Las tiendas
// conservan su nombre. Nombres e importes inventados.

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
private let personWords = ["Ana", "Inventada", "Luis", "Inventado", "Pedro"]

private func person(_ cents: Int, _ name: String, _ date: Date) -> Movement {
    Movement(bank: .rev, amountCents: cents, merchant: name, kind: cents < 0 ? .payment : .income, source: .notification,
             date: date, isShop: false, personPayment: true)
}

private func shop(_ cents: Int, _ name: String, _ date: Date) -> Movement {
    Movement(bank: .rev, amountCents: cents, merchant: name, kind: cents < 0 ? .payment : .income, source: .notification,
             date: date, isShop: cents < 0)
}

/// Este mes: un ingreso de una persona y un pago a una persona (las dos en las últimas 24 horas), una tienda y una nómina.
private func monthState() -> LedgerState {
    var state = LedgerState()
    state.balances[.rev] = ManualBalance(cents: 500_000, setAt: now, origin: .manual)
    state.movements = [
        person(60_000, "Ana Inventada", at(11, 19, 20)),
        person(-45_000, "Ana Inventada", at(11, 19, 21)),
        shop(-12_345, "Mercadona", at(11, 17)),
        shop(150_000, "Nómina ACME", at(11, 2)),
    ]
    return state
}

/// Recurrentes: un pago mensual a una persona (y Spotify), un ingreso mensual de otra persona, y poco saldo en Revolut
/// para que el próximo pago a la persona no quepa.
private func recurringState() -> LedgerState {
    var state = LedgerState()
    state.balances[.rev] = ManualBalance(cents: 10_000, setAt: now, origin: .manual)
    state.balances[.ima] = ManualBalance(cents: 900_000, setAt: now, origin: .manual)
    state.movements = [
        person(-45_000, "Ana Inventada", at(9, 22)),
        person(-45_000, "Ana Inventada", at(10, 22)),
        shop(-1_099, "Spotify", at(9, 22)),
        shop(-1_099, "Spotify", at(10, 22)),
        person(60_000, "Luis Inventado", at(9, 25)),
        person(60_000, "Luis Inventado", at(10, 25)),
    ]
    return state
}

private func answer(_ intent: AssistantIntent, _ state: LedgerState) -> AssistantAnswer {
    answerIntent(intent, state: state, portfolio: nil, book: AccountBook(), now: now, calendar: cal)
}

private func open(_ line: BriefingLine) -> String { render(line.shownParts(hidden: false), .plain) }
private func closed(_ line: BriefingLine) -> String { render(line.shownParts(hidden: true), .plain) }
private func namesPerson(_ text: String) -> Bool { personWords.contains { text.contains($0) } }

/// La regla, para todas las líneas de una respuesta: con el ojo cerrado ninguna nombra a la persona, y la que la nombraba
/// con el ojo abierto no lleva tampoco ninguna cifra (ni importe, ni fecha, ni recuento). Lo mismo en la voz. Devuelve
/// cuántas líneas nombraban a la persona con el ojo abierto (para que cada prueba compruebe que mira algo de verdad).
@discardableResult
private func expectNoPersonClosed(_ a: AssistantAnswer, _ label: String) -> Int {
    var named = 0
    for line in a.lines {
        let closedText = closed(line)
        #expect(!namesPerson(closedText), "\(label): nombre con el ojo cerrado: \(closedText)")
        // Lo que dibuja y lee VoiceOver pasa además por la máscara de siempre.
        #expect(!namesPerson(render(line.shownParts(hidden: true), .masked)), "\(label): \(closedText)")
        if namesPerson(open(line)) {
            named += 1
            #expect(!closedText.contains { $0.isNumber }, "\(label): cifra en la variante cerrada: \(closedText)")
        }
    }
    let spoken = spokenAssistantAnswer(a, privateMode: true)
    #expect(!namesPerson(spoken), "\(label): la voz dice el nombre: \(spoken)")
    return named
}

@Suite struct AsistenteOjoTests {
    @Test func ingresosDeUnaPersona() {
        let a = answer(.income(month: .current), monthState())
        let line = a.lines.first { open($0).contains("Ana Inventada") }
        #expect(line.map(open)?.contains("600,00") == true, "Con el ojo abierto: el nombre y la cifra")
        #expect(line.map(closed) == "Ingreso de una persona en Revolut.")
        #expect(expectNoPersonClosed(a, "ingresos") == 1)
        // Ronda 1 (regla de la pantalla de bloqueo): la nómina no es una persona, pero tampoco una tienda segura
        // (`.unnamed`): con el ojo cerrado sale sin nombre, con la frase neutra.
        #expect(a.lines.contains { closed($0) == "Ingreso en Revolut." })
        #expect(!a.lines.contains { closed($0).contains("Nómina ACME") })
    }

    @Test func mayoresPagosConUnaPersonaYUnaTienda() {
        let a = answer(.biggestPayments(month: .current), monthState())
        let line = a.lines.first { open($0).contains("Ana Inventada") }
        #expect(line.map(open)?.contains("450,00") == true)
        #expect(line.map(closed) == "Pago a una persona con Revolut.")
        #expect(expectNoPersonClosed(a, "mayores pagos") == 1)
        #expect(a.lines.contains { closed($0).contains("Mercadona") }, "La tienda conserva su nombre")
    }

    @Test func gastoPorElNombreDeUnaPersona() {
        // La pregunta nombra a la persona y la respuesta va por ese nombre: la variante cerrada no lo repite.
        let a = answer(.spending(month: .current, category: nil, merchant: "Ana Inventada", bank: nil), monthState())
        #expect(a.lines.first.map(open)?.contains("Ana Inventada") == true)
        #expect(a.lines.first.map(closed) == "Este mes has hecho pagos a esa persona.")
        #expect(expectNoPersonClosed(a, "gasto en una persona") == 1)

        // Sin pagos ese mes (la frase sin cifra que antes se leía con el nombre).
        let empty = answer(.spending(month: .previous, category: nil, merchant: "Ana Inventada", bank: nil), monthState())
        #expect(empty.lines.first.map(open)?.contains("Ana Inventada") == true)
        #expect(empty.lines.first.map(closed) == "No tienes pagos a esa persona el mes pasado.")
        #expect(expectNoPersonClosed(empty, "sin pagos a una persona") == 1)

        // Un nombre que no está en el libro: no se sabe si es una persona, así que con el ojo cerrado no se repite.
        let unknown = answer(.spending(month: .current, category: nil, merchant: "Pedro Inventado", bank: nil), monthState())
        #expect(unknown.lines.first.map(open)?.contains("Pedro Inventado") == true)
        #expect(unknown.lines.first.map(closed) == "No encuentro pagos a ese nombre.")
        #expect(expectNoPersonClosed(unknown, "nombre desconocido") == 1)
    }

    @Test func gastoEnUnaTiendaConservaElNombre() {
        let a = answer(.spending(month: .current, category: nil, merchant: "Mercadona", bank: nil), monthState())
        #expect(a.lines.first.map(closed)?.contains("Mercadona") == true)
        #expect(a.lines.allSatisfy { $0.closedParts == nil })
    }

    @Test func suscripcionesYProximosCobrosConUnaPersona() {
        let subs = answer(.subscriptions, recurringState())
        #expect(subs.lines.contains { open($0).contains("Ana Inventada") })
        #expect(subs.lines.contains { closed($0) == "Pago mensual a una persona en Revolut." })
        #expect(subs.lines.contains { closed($0).contains("Spotify") }, "La tienda conserva su nombre")
        #expect(expectNoPersonClosed(subs, "suscripciones") == 1)

        // Próximo pago a la persona, falta de saldo por ese pago e ingreso previsto de otra persona.
        let up = answer(.upcomingCharges(bank: nil), recurringState())
        #expect(up.lines.contains { open($0).contains("Ana Inventada") })
        #expect(up.lines.contains { open($0).contains("Luis Inventado") })
        #expect(up.lines.contains { closed($0) == "Próximo pago a una persona en Revolut." })
        #expect(up.lines.contains { closed($0) == "Ingreso previsto de una persona en Revolut." })
        #expect(expectNoPersonClosed(up, "próximos cobros") >= 2)
    }

    @Test func resumenDesdeAyerConUnaPersona() {
        // «¿Qué ha pasado desde ayer?»: las líneas del resumen (entradas, pagos, avisos y consejo).
        let a = answer(.briefingRecap, monthState())
        #expect(expectNoPersonClosed(a, "resumen") >= 2)
        #expect(a.lines.contains { closed($0) == "Ingreso de una persona en Revolut." })
        #expect(a.lines.contains { closed($0) == "Pago a una persona con Revolut." })
    }

    @Test func conElOjoAbiertoLaVozDiceElNombre() {
        let a = answer(.income(month: .current), monthState())
        #expect(spokenAssistantAnswer(a, privateMode: false).contains("Ana Inventada"))
    }
}
