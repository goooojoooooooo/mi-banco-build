import Foundation
import Testing
@testable import MiBancoCore

// Integración, ronda de arreglos 2: la publicidad se decide por frase y nunca se apunta como pago (N1), «pago de» solo
// es un pago con la cifra justo detrás (N4) y la regla (a) también vale para la apertura que pasa a ser la primera
// del día cuando la primera saltó por los 120 s (N3).

private var madrid: Calendar {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Europe/Madrid")!
    return c
}

private func nov(_ d: Int, _ h: Int, _ mi: Int = 0) -> Date {
    madrid.date(from: DateComponents(year: 2026, month: 11, day: d, hour: h, minute: mi))!
}

private func parse(_ body: String, title: String? = nil) -> ParseResult {
    parseNotification(bank: .rev, title: title, subtitle: nil, body: body)
}

private func movement(_ body: String) -> ParsedMovement? {
    if case .movement(let m) = parse(body) { return m }
    return nil
}

// MARK: - N1: la publicidad, por frase

@Suite struct PromotionBySentenceTests {
    @Test(arguments: [
        "Consigue 10 € en tu primera compra de 20 €",
        "Gana 5 € con cada pago con tarjeta de 20 €",
        "Gana 5 € con cada pago con tarjeta de 20 € o más",
        "Haz tu compra de 50 € y gana 5 €",
        "Gana hasta 100 € en tu compra de un móvil",
        "Earn €5 when you have spent €50",
        "Activa el pago con tarjeta en tu móvil",
    ])
    func advertisementsAreIgnoredWithoutReviewOrQuery(text: String) {
        #expect(parse(text) == .ignore, "\(text)")
        #expect(!textSaysMoneyMoved(text), "\(text)")
        var ledger = Ledger()
        let pass = ledger.passQuickNotice(text, bank: .rev, now: nov(20, 10))
        #expect(pass.result == .ignored, "\(text)")
        #expect(pass.outcome != .unreadWithoutAmount(bank: .rev), "\(text)")
        #expect(ledger.state.unread.isEmpty, "\(text)")
        #expect(ledger.state.movements.isEmpty, "\(text)")
    }

    @Test(arguments: ["Gana 10 € — Pago de 20,00 € a Ana", "Revolut: Gana 10 € – Pago de 20,00 € a Ana"])
    func aDashCutsTheSentence(text: String) throws {
        let m = try #require(movement(text), "\(text)")
        #expect(m.kind == .payment)
        #expect(m.amountCents == 2_000)
        #expect(m.merchant == "Ana")
    }

    @Test func theEarlierRealCasesStillPass() throws {
        let zara = try #require(movement("Pago con tarjeta de 12,50 € en Zara. Sin comisiones en el extranjero"))
        #expect(zara.kind == .payment)
        #expect(zara.amountCents == 1_250)
        #expect(zara.merchant == "Zara")
        let amazon = try #require(movement("Compra de 30,00 € en Amazon. Activa Revolut Pay para pagar más rápido"))
        #expect(amazon.kind == .payment)
        #expect(amazon.amountCents == 3_000)
        let ana = try #require(movement("Pago de 20,00 € a Ana. Invita a tus amigos y gana 50 €"))
        #expect(ana.kind == .payment)
        #expect(ana.amountCents == 2_000)
        #expect(ana.merchant == "Ana")
        let interest = try #require(movement("Pago de intereses de 3,12 € (2,25 % TAE)"))
        #expect(interest.kind == .income)
        #expect(interest.amountCents == 312)
        let paid = try #require(movement("Has pagado 50 €… gana hasta 100 €"))
        #expect(paid.kind == .payment)
        #expect(paid.amountCents == 5_000)
    }

    @Test func interestWithARateIsNeverAPayment() throws {
        // Sin frase de «ya pasó»: queda sin leer (hay importe, no se sabe el sentido), nunca un pago.
        #expect(parse("Intereses 3,12 € al 2 %") == .unreadable)
        var ledger = Ledger()
        let pass = ledger.passQuickNotice("Intereses 3,12 € al 2 %", bank: .rev, now: nov(20, 10))
        #expect(pass.result == .unread)
        #expect(ledger.state.movements.isEmpty)
        // Con ella, ingreso de 3,12 €.
        let paid = try #require(movement("Intereses abonados 3,12 € al 2 %"))
        #expect(paid.kind == .income)
        #expect(paid.amountCents == 312)
    }

    @Test func amountlessRealNoticesAreKept() {
        for text in ["Pago con tarjeta en Zara. Sin comisiones en el extranjero", "Transferencia enviada. Invita a tus amigos"] {
            #expect(parse(text) == .noAmount, "\(text)")
        }
    }
}

// MARK: - N4: «pago de» con la cifra justo detrás

@Suite struct PaymentOfAmountTests {
    @Test func aPaymentOfAnAmountIsAPayment() throws {
        let m = try #require(movement("Pago de 20 € a Ana"))
        #expect(m.kind == .payment)
        #expect(m.amountCents == 2_000)
        #expect(m.merchant == "Ana")
    }

    @Test func aPaymentFromAPersonGoesToReview() {
        #expect(parse("Pago de Ana 20,00 €") == .unreadable)
        var ledger = Ledger()
        let pass = ledger.passQuickNotice("Pago de Ana 20,00 €", bank: .rev, now: nov(20, 10))
        #expect(pass.result == .unread)
        #expect(ledger.state.movements.isEmpty)
    }

    @Test(arguments: ["Pago de 1.500,00 € de nómina", "Pago de 1.500 € de nómina", "Pago de nómina 1.500,00 €"])
    func payrollWins(text: String) throws {
        let m = try #require(movement(text), "\(text)")
        #expect(m.kind == .income, "\(text)")
    }

    @Test func aShopNamedLikePayrollIsStillAPayment() throws {
        let m = try #require(movement("Pago de 12,00 € en Nomina Shop"))
        #expect(m.kind == .payment)
    }
}

// MARK: - N3: la apertura que pasa a ser la primera del día

@Suite struct DebouncedFirstOpenTests {
    @Test func theNextOpenIsStillTheFirstAndQueries() {
        var l = BankLinkInfo(connectedAt: nov(1, 0), consentValidUntil: nov(30, 0))
        l.lastSuccessAt = nov(19, 9)
        l.historyLoaded = true
        // 08:00 consulta por aviso; 08:01 la primera apertura salta por los 120 s.
        l = l.recordingAttempt(at: nov(20, 8), kind: .notice).recordingSuccess(at: nov(20, 8))
        let early = SyncPolicy.decide(l, trigger: .appOpen, now: nov(20, 8, 1), calendar: madrid, localCalendar: madrid)
        #expect(early == .skip(.fresh))
        // 09:00: sigue siendo la primera del día y consulta.
        #expect(SyncPolicy.quotaKind(l, trigger: .appOpen, now: nov(20, 9), localCalendar: madrid) == .firstOpen)
        let later = SyncPolicy.decide(l, trigger: .appOpen, now: nov(20, 9), calendar: madrid, localCalendar: madrid)
        if case .fetch = later {} else { Issue.record("la primera apertura tras el salto de 120 s debía consultar") }
    }
}

// MARK: - Ronda 2, continuación: la posición en la frase y los avisos de seguridad

@Suite struct PositionAndSecurityTests {
    @Test func aMovementBeforeTheFirstMarkerIsReal() throws {
        let paid = try #require(movement("Has pagado 50 € y gana hasta 100 €"))
        #expect(paid.kind == .payment)
        #expect(paid.amountCents == 5_000)
        let zara = try #require(movement("Pago con tarjeta de 12,50 € en Zara y consigue un 5 % de descuento"))
        #expect(zara.kind == .payment)
        #expect(zara.amountCents == 1_250)
        #expect(zara.merchant == "Zara")
    }

    @Test(arguments: ["Gana 5 € con cada pago con tarjeta de 20 €", "Consigue 10 € en tu primera compra de 20 €"])
    func anAmountAfterAMarkerIsPromotional(text: String) {
        #expect(parse(text) == .ignore, "\(text)")
    }

    @Test func securityWordingWithAnAmountIsRecorded() throws {
        // Ronda 4: una negación en la frase de la cifra («Si no reconoces este pago de 20,00 €…») impide apuntarla: el
        // aviso queda sin leer, nunca tirado. Antes se apuntaba como pago.
        #expect(parse("Si no reconoces este pago de 20,00 €, llama al banco") == .unreadable)
        let notYou = try #require(movement("¿No has sido tú? Pago de 20,00 € en Tienda Sol"))
        #expect(notYou.kind == .payment)
        #expect(notYou.amountCents == 2_000)
        // Con importe y sin sentido: sin leer, nunca ignorado.
        #expect(parse("Operación no reconocida de 20,00 €") == .unreadable)
    }

    @Test(arguments: [
        "Hemos detectado un pago sospechoso",
        "Operación no reconocida en tu tarjeta",
        "Si no reconoces este pago, recházalo en la app",
        "¿No has sido tú? Revisa tu último movimiento",
        "If you don't recognise this payment, freeze your card",
        "If this wasn't you, contact us",
    ])
    func securityWordingWithoutAnAmountIsKeptForTheBank(text: String) {
        #expect(parse(text) == .noAmount, "\(text)")
        var ledger = Ledger()
        let pass = ledger.passQuickNotice(text, bank: .rev, now: nov(20, 10))
        #expect(pass.outcome == .unreadWithoutAmount(bank: .rev), "\(text)")
        #expect(ledger.state.unread.count == 1, "\(text)")
    }

    @Test func aConditionalIsPromotionalOnlyWithAnOfferOrAPercentage() {
        #expect(parse("Si pagas con tarjeta, te devolvemos el 2 %") == .ignore)
        #expect(parse("Si invitas a un amigo, ganas 10 €") == .ignore)
    }
}
