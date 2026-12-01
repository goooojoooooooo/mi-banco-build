import Foundation
import Testing
@testable import MiBancoCore

// Integración, ronda de arreglos 3: el lector de avisos tiene tres salidas cuando hay publicidad de por medio.
// A: se apunta solo una cifra LIMPIA (una frase de «ya pasó» delante, ninguna marca delante y ninguna oferta en su frase;
//    el comercio tras « en »/« at »/« a »/« to » nunca cuenta como marca).
// B: se ignora solo lo que es claramente un anuncio (marca u oferta, sin frase de «ya pasó» libre, sin «cifra en comercio»
//    y sin seguridad ni rechazo).
// C: lo demás es DUDA: queda sin leer, nunca un movimiento.
// D: un rechazo, un código o una petición de confirmar nunca es un movimiento; con palabras de seguridad queda sin leer.
// E: una cifra de 0 nunca es un movimiento (desde la ronda 4, con una frase de «ya pasó» queda sin leer).

private func nov(_ d: Int, _ h: Int) -> Date {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Europe/Madrid")!
    return c.date(from: DateComponents(year: 2026, month: 11, day: d, hour: h))!
}

private func parse(_ body: String) -> ParseResult {
    parseNotification(bank: .rev, title: nil, subtitle: nil, body: body)
}

private func movement(_ body: String) -> ParsedMovement? {
    if case .movement(let m) = parse(body) { return m }
    return nil
}

private func isMovement(_ result: ParseResult) -> Bool {
    if case .movement = result { return true }
    return false
}

// MARK: - A: pagos reales con una marca en el comercio o una oferta unida detrás (NB1)

@Suite struct CleanAmountTests {
    @Test(arguments: [
        ("Pago de 20,00 € a Ana y consigue 5 €", 2_000, "Ana"),
        ("Pago de 20,00 € con Bizum a Ana y gana 5 €", 2_000, "Ana"),
        ("Pago de 25,00 € en Gana Fitness", 2_500, "Gana Fitness"),
        ("Pago de 4,50 € en Cafetería Cuando Quieras", 450, "Cafetería Cuando Quieras"),
        ("Compra con tarjeta de 12,50 € en Hasta Luego Bar", 1_250, "Hasta Luego Bar"),
        ("Tu pago de 12,50 € en Get Fit", 1_250, "Get Fit"),
        ("Paid €4.50 at Get Juice", 450, "Get Juice"),
        ("Card payment of €12.50 at Win Win Pizza", 1_250, "Win Win Pizza"),
        ("Payment of €9.99 to Up To Date", 999, nil),
        ("Has pagado 50 € y gana hasta 100 €", 5_000, nil),
        ("Has pagado 12,50 € en Mercadona — gana hasta 5 € invitando", 1_250, "Mercadona"),
        ("Pago con tarjeta de 12,50 € en Zara y consigue un 5 % de descuento", 1_250, "Zara"),
    ] as [(String, Int, String?)])
    func aRealPaymentIsRecorded(text: String, cents: Int, merchant: String?) throws {
        let m = try #require(movement(text), "\(text)")
        #expect(m.kind == .payment, "\(text)")
        #expect(m.amountCents == cents, "\(text)")
        if let merchant { #expect(m.merchant == merchant, "\(text)") }
    }

    @Test func aBareAmountAtAShopIsNeverIgnored() {
        let result = parse("€4.50 at Get Juice")
        #expect(result != .ignore)
        if case .movement(let m) = result { #expect(m.kind == .payment) }
    }

    @Test func refundsAndIncomeStillRecorded() throws {
        let refund = try #require(movement("Reembolso de 12,50 € en Zara. Gana 5 € invitando"))
        #expect(refund.kind == .income)
        #expect(refund.amountCents == 1_250)
        let cashback = try #require(movement("Has recibido 2,00 € de cashback"))
        #expect(cashback.kind == .income)
        #expect(cashback.amountCents == 200)
    }

    @Test func thousandsAndBalanceStillRead() throws {
        #expect(try #require(movement("Has pagado 1.234 € en Ikea")).amountCents == 123_400)
        #expect(try #require(movement("Has pagado 1.234,50 € en Ikea. Saldo 3.000,00 €")).amountCents == 123_450)
    }
}

// MARK: - B: anuncios claros, con la marca en un encabezado o una oferta (NB3)

@Suite struct ClearAdvertisementTests {
    @Test(arguments: [
        "Consigue: 10 € en tu próxima compra de 30 €",
        "¡Aprovecha! 10 € de descuento en tu próxima compra de 30 €",
        "Black Friday: 10 € en tu próxima compra de 50 €",
        "Oferta: 10 € de regalo en compras de 50 €",
        "Te devolvemos el 5 % de tus compras de más de 30 €",
    ])
    func anAdvertisementIsIgnored(text: String) {
        #expect(parse(text) == .ignore, "\(text)")
        #expect(!textSaysMoneyMoved(text), "\(text)")
        var ledger = Ledger()
        let pass = ledger.passQuickNotice(text, bank: .rev, now: nov(20, 10))
        #expect(pass.result == .ignored, "\(text)")
        #expect(ledger.state.unread.isEmpty, "\(text)")
        #expect(ledger.state.movements.isEmpty, "\(text)")
    }

    @Test(arguments: ["Compra de 50 € o más y te devolvemos 5 €", "Tu compra de 50 € te da 5 € de vuelta"])
    func anOfferAroundAPurchaseIsNeverAPayment(text: String) {
        #expect(!isMovement(parse(text)), "\(text)")
        var ledger = Ledger()
        _ = ledger.passQuickNotice(text, bank: .rev, now: nov(20, 10))
        #expect(ledger.state.movements.isEmpty, "\(text)")
    }
}

// MARK: - C: la duda queda sin leer

@Suite struct DoubtIsKeptUnreadTests {
    @Test(arguments: [
        "Has recibido 5 € de regalo si pagas antes del domingo",
        "Has recibido un cupón de 5 €",
        "Te han regalado 10 €: úsalos en tu próxima compra",
        "Has ganado 10 € de bienvenida",
        "Cashback de 2,00 € abonado",
        "Bono de bienvenida de 10,00 € abonado",
        "Trade Republic: Interés de 3,12 € abonado (2 % anual)",
        "Activa la protección contra pagos sospechosos por 2,99 €",
        // Ronda 4 (m4): «no autorizados» vuelve a ser una palabra de seguridad, así que este anuncio ya no se ignora.
        "Protege tus compras de pagos no autorizados por 2,99 € al mes",
    ])
    func aDoubtfulNoticeIsUnreadNotAMovement(text: String) {
        #expect(parse(text) == .unreadable, "\(text)")
        var ledger = Ledger()
        let pass = ledger.passQuickNotice(text, bank: .rev, now: nov(20, 10))
        #expect(pass.result == .unread, "\(text)")
        #expect(ledger.state.movements.isEmpty, "\(text)")
    }
}

// MARK: - D: rechazos y códigos (NB2) · E: cifra 0

@Suite struct NegativeOutcomeTests {
    @Test(arguments: [
        "Pago de 20 € denegado. Si no reconoces este intento, bloquea la tarjeta",
        "Payment of €20.00 declined. If this wasn't you, freeze your card",
        "Pago de 20 € rechazado por fondos insuficientes. ¿No has sido tú? Llámanos",
        "Hemos rechazado un pago de 20 €. Si no has sido tú llama",
        "Código de verificación para tu compra de 20,00 €. Si no has sido tú, no lo compartas",
        "Your code for €20.00 at Amazon is 123456. If this wasn't you, ignore",
    ])
    func aDeclinedPaymentOrACodeWithSecurityWordingIsUnread(text: String) {
        #expect(parse(text) == .unreadable, "\(text)")
        var ledger = Ledger()
        let pass = ledger.passQuickNotice(text, bank: .rev, now: nov(20, 10))
        #expect(pass.result == .unread, "\(text)")
        #expect(ledger.state.movements.isEmpty, "\(text)")
    }

    @Test func withoutSecurityWordingItIsIgnoredAsBefore() {
        #expect(parse("Pago de 20 € denegado") == .ignore)
        #expect(parse("Tu código es 123456") == .ignore)
    }

    @Test func aZeroAmountIsNeverAMovement() {
        // Ronda 4: con una frase de «ya pasó» delante, una cifra de 0 queda sin leer (nunca un movimiento y nunca tirado).
        // Antes se ignoraba.
        #expect(parse("Pago con tarjeta: 0 € de comisión en el extranjero") == .unreadable)
        #expect(parse("Has pagado 0,00 € en Zara") == .unreadable)
    }
}
