import Foundation
import Testing
@testable import MiBancoCore

// Unión Nyx + seguridad (I-1): lo que Nyx enseña con el ojo cerrado se decide AL DIBUJAR, no al componer la respuesta.
// La respuesta lleva sus dos variantes y una sola pieza (`shownBriefingParts`) elige con el ojo efectivo del momento:
// si la pantalla empieza a grabarse con la respuesta delante, el nombre de una persona y la cifra se van; al acabar,
// vuelven. M-2: los avisos de Nyx son de la lista de categorías sensibles y tienen su texto con previsualizaciones ocultas.

private let cal: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Europe/Madrid")!
    c.locale = Locale(identifier: "es_ES")
    return c
}()

private func nov(_ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
    cal.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
}

private let state = LedgerState(balances: [:], movements: [], unread: [])

private func memoryWithPerson() -> NyxMemory {
    var mem = NyxMemory()
    mem.record(NyxObservation(situation: .largePayment, subject: "persona", priority: .normal, observedAt: nov(20, 9),
                              facts: NyxFacts(merchant: "Lucía Gómez", bank: .rev, cents: 60_000, merchantIsShop: false)),
               delivery: .list, now: nov(20, 9))
    mem.record(NyxObservation(situation: .unusualPayment, subject: "tienda", priority: .normal, observedAt: nov(24, 9),
                              facts: NyxFacts(merchant: "Mercadona", bank: .rev, cents: 7000, usualCents: 2000)),
               delivery: .list, now: nov(24, 9))
    return mem
}

private func seen() -> AssistantAnswer {
    var conv = NyxConversation()
    return nyxAnswer("¿Qué has visto?", conversation: &conv, modelIntent: nil, memory: memoryWithPerson(), health: [],
                     state: state, portfolio: nil, book: AccountBook(),
                     now: nov(24, 12), calendar: cal).answer
}

private let healthObs = [
    NyxObservation(situation: .bankExpiring, subject: "rev|2026-11-27|tarde", priority: .normal, observedAt: nov(24, 12),
                   facts: NyxFacts(bank: .rev, day: nov(27), days: 3)),
]

private func status() -> AssistantAnswer {
    var conv = NyxConversation()
    return nyxAnswer("¿Va todo bien con la app?", conversation: &conv, modelIntent: nil, memory: NyxMemory(),
                     health: healthObs, state: state, portfolio: nil, book: AccountBook(),
                     now: nov(24, 12), calendar: cal).answer
}

private func texts(_ answer: AssistantAnswer, hidden: Bool) -> [String] {
    answer.lines.map { render($0.shownParts(hidden: hidden), .plain) }
}

@Suite struct NyxOjoAlDibujarTests {
    @Test func laRespuestaLlevaLasDosVariantesSinSaberElOjo() {
        // Asistente y ojo (m-1): `nyxAnswer` ya no recibe el ojo (no puede llegar tapada ni destapada); lo que se guarda
        // lleva las dos variantes de la línea de la persona y lo decide el dibujo.
        let person = seen().lines.first { render($0.parts, .plain).contains("Lucía Gómez") }
        #expect(person?.closedParts != nil)
        #expect(person.map { render($0.shownParts(hidden: true), .plain) } == "Pago grande con Revolut.")
    }

    @Test func conElOjoCerradoAlDibujarNoQuedaNiNombreNiCifra() {
        let answer = seen()
        let closed = texts(answer, hidden: true)
        #expect(closed.first == "Esto es lo que he visto desde el viernes:")
        #expect(closed.contains("Pago grande con Revolut."))
        #expect(closed.contains("Un pago en Mercadona más alto de lo habitual."))
        for line in closed {
            #expect(!line.contains("Lucía") && !line.contains("Gómez"), "Nombre con el ojo cerrado: \(line)")
            #expect(!line.contains { $0.isNumber }, "Cifra con el ojo cerrado: \(line)")
        }
        // Y lo mismo por el camino de la máscara de siempre (lo que pinta y lee la hoja).
        for line in answer.lines {
            let masked = render(line.shownParts(hidden: true), .masked)
            #expect(!masked.contains("Lucía") && !masked.contains { $0.isNumber }, "\(masked)")
        }
    }

    @Test func alAbrirElOjoVuelveLoQueSeHabriaVisto() {
        // Preguntado con el ojo cerrado: al abrirlo, el dueño ve el nombre, el importe y la fecha.
        let open = texts(seen(), hidden: false)
        #expect(open.first == "Esto es lo que he visto desde el 20 nov:")
        #expect(open.contains { $0.contains("Lucía Gómez") && $0.contains("600,00") })
        let health = texts(status(), hidden: false)
        #expect(health == texts(status(), hidden: false))
        for line in texts(status(), hidden: true) {
            #expect(!line.contains { $0.isNumber }, "Salud con cifra con el ojo cerrado: \(line)")
        }
    }

    @Test func laVozLeeLaVarianteDelOjoDelMomento() {
        let answer = seen()
        let closed = spokenAssistantAnswer(answer, privateMode: true)
        #expect(!closed.contains("Lucía") && !closed.contains("Gómez"), "\(closed)")
        #expect(!closed.contains { $0.isNumber }, "\(closed)")
        // Lo que se lee con el ojo cerrado son las frases CERRADAS de cada línea (no solo la frase de privacidad): sin
        // variantes cerradas, las líneas llevan importes y la voz se quedaría en «no leo importes».
        #expect(closed.contains("Pago grande con Revolut."), "\(closed)")
        #expect(closed.contains("Un pago en Mercadona más alto de lo habitual."), "\(closed)")
        #expect(!closed.contains("no leo importes"), "\(closed)")
        #expect(spokenAssistantAnswer(answer, privateMode: false).contains("Lucía Gómez"))
    }

    @Test func unaLineaSinVarianteCerradaSeTapaComoSiempre() {
        let line = BriefingLine(id: "x", parts: [.text("Gasto en Mercadona: "), .amount(1250)])
        #expect(line.shownParts(hidden: true) == line.parts)
        #expect(line.shownParts(hidden: false) == line.parts)
        let both = BriefingLine(id: "y", parts: [.text("Pago a Lucía")], closedParts: [.text("Pago a una persona")])
        #expect(shownBriefingParts(both.parts, closed: both.closedParts, hidden: true) == [.text("Pago a una persona")])
        #expect(shownBriefingParts(both.parts, closed: both.closedParts, hidden: false) == [.text("Pago a Lucía")])
    }

    // MARK: - M-2

    @Test func losAvisosDeNyxSonSensiblesYTienenTextoConPrevisualizacionesOcultas() {
        #expect(AlertCategoryID.nyx == "NYX")
        #expect(sensitiveAlertCategories.contains(AlertCategoryID.nyx))
        let delivered = [
            DeliveredAlertDescriptor(identifier: "nyx-1", categoryIdentifier: "NYX"),
            DeliveredAlertDescriptor(identifier: "briefing", categoryIdentifier: "BRIEFING"),
        ]
        #expect(deliveredAlertIdentifiersToRemoveForPrivacy(delivered) == ["nyx-1"])
        let placeholder = hiddenPreviewsPlaceholder(forCategory: AlertCategoryID.nyx)
        #expect(placeholder == "Tengo algo que contarte.")
        #expect(placeholder?.contains { $0.isNumber } == false)
    }
}
