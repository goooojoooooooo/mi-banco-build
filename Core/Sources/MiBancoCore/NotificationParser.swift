import Foundation

public enum MovementKind: String, Codable, Sendable { case payment, income }

public struct ParsedMovement: Equatable, Sendable {
    public let kind: MovementKind
    public let amountCents: Int
    public let merchant: String?
    /// Saldo que el propio banco escribe en el aviso; nil si no lo trae.
    public let reportedBalanceCents: Int?
    /// true solo si es un PAGO en una tienda: el comercio va tras " en "/" at " ("Has pagado 12,50 € en Mercadona"),
    /// o es el título de un pago con tarjeta sin destinatario. Falso para ingresos, envíos ("a Laura"), "de Carlos"
    /// y sin comercio. Es la señal positiva que permite buscar su logo en internet.
    public let merchantIsShop: Bool
    /// true solo si es un PAGO que el aviso dice que es un envío a alguien (Bizum, transferencia, «has enviado»): la
    /// señal de pago a persona (`Movement.personPayment`), aunque el comercio guardado sea solo «Ana».
    public let personPayment: Bool
    /// true si el aviso dice «pendiente»/«pending» (un pago retenido que luego llega como cargo: ver `Ledger.ingest`).
    public let isPending: Bool

    public init(kind: MovementKind, amountCents: Int, merchant: String?, reportedBalanceCents: Int? = nil,
                merchantIsShop: Bool = false, personPayment: Bool = false, isPending: Bool = false) {
        self.kind = kind
        self.amountCents = amountCents
        self.merchant = merchant
        self.reportedBalanceCents = reportedBalanceCents
        self.merchantIsShop = merchantIsShop
        self.personPayment = personPayment
        self.isPending = isPending
    }
}

public enum ParseResult: Equatable, Sendable {
    case movement(ParsedMovement)
    /// Sin importe, rechazado, código o aprobación pendiente: no es un movimiento y no se guarda nada.
    case ignore
    /// Hay un importe pero no se sabe si es pago o ingreso, o no está en euros.
    case unreadable
    /// Dice que se movió dinero («te ha enviado dinero», «has pagado en…») pero no trae importe: no se puede apuntar,
    /// pero tampoco se tira (se guarda sin leer).
    case noAmount
}

private func fold(_ s: String) -> String {
    s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
}

/// Palabras enteras que indican que el aviso no es un movimiento hecho (código/OTP, 3-D Secure, aprobación, fallo).
/// «pendiente»/«pending» NO están aquí: un pago pendiente con importe se registra como movimiento normal; solo se
/// ignoran las solicitudes de aprobación/confirmación pendientes o los avisos pendientes sin importe.
private let ignoredWords: Set<Substring> = [
    "code", "codigo", "otp",
    "confirma", "confirmar", "aprueba", "aprobar", "autoriza", "autorizar",
    "approve", "confirm", "failed",
]

/// Frases de aprobación o verificación pendiente (no son un pago realizado).
private let ignoredPhrases = [
    "pendiente de aprob", "pendiente de confirm", "pendiente de autoriz", "pendiente de verific",
    "pending approval", "pending confirmation", "pending authorization", "pending verification",
    "awaiting approval", "awaiting confirmation", "awaiting authorization",
]

/// Raíces de rechazo, fallo, fondos insuficientes o autorización caducada.
private let ignoredStems = ["rechaz", "deneg", "declin", "fallid", "insuficien", "insufficient", "caducad", "expirad", "expired"]

/// Palabras enteras de un envío a otra persona en el cuerpo de un aviso: las de `personPaymentWords` más las que en un
/// aviso hablan de la operación («envío realizado», «enviaste», «sent»). También vale cualquier palabra que empiece
/// por "transfer". Se normalizan con `foldedWords`, como las del comercio.
let notificationSendWords: Set<String> = personPaymentWords.union(["enviaste", "envio", "envios", "send", "sent"])

/// Frases de pago explícitas: ganan a cualquier palabra de ingreso ("recibo de" es una factura, no "recibido").
private let explicitPaymentStems = ["has pagado", "has enviado", "recibo de", "cargado", "pago con tarjeta"]
private let incomeStems = [
    "has recibido", "recibido", "recibida", "recibiste", "received", "te han enviado", "te ha enviado", "bizum de",
    "ingreso", "reembolso", "devoluci", "devuelto", "refund", "abono de",
    // Integración ronda 1: los intereses que te paga el banco.
    "pago de intereses", "intereses abonados", "interest paid", "interest earned",
]
/// Palabras de ingreso de nómina: valen solo ENTERAS y fuera del nombre del comercio («Nominalia», «SalaryFinance» no son ingresos).
private let incomeWords: Set<String> = ["nomina", "salario", "salary", "payroll"]
private let genericPaymentStems = [
    "pagado", "pagaste", "pago en", "pago pendiente", "autorizacion pendiente",
    "paid", "compra", "cargo", "retirada", "retirado", "spent", "payment",
    // Integración ronda 1: «Pago a Ana 20,00 €». «Pago de» solo con la cifra justo detrás (ver `paymentOfAmount`).
    "pago a ",
]

/// Integración ronda 2 (N4): «pago de» seguido de la cifra («Pago de 20,00 € a Ana») es un pago. «Pago de Ana 20 €»
/// (un nombre delante de la cifra) no dice el sentido: va a revisar, como antes.
nonisolated(unsafe) private let paymentOfAmount = #/pago de\s*(?:€|eur)?\s*\d/#

/// Prefijos que anuncian una línea de saldo disponible (se comparan tras quitar emojis/símbolos iniciales).
private let balancePrefixes = [
    "saldo disponible", "saldo", "balance disponible", "balance",
    "disponible", "available balance", "available", "remaining balance", "te quedan",
]

/// Quita emojis, símbolos, puntuación y espacios iniciales de una línea plegada para reconocer prefijos de saldo
/// aunque lleven un icono delante (p. ej. «💰 Available balance: €120.40» o «💳 Saldo disponible: 120,40 €»).
private func strippingLeadingNonAlphanumerics(_ s: String) -> Substring {
    s.drop(while: { !$0.isLetter && !$0.isNumber })
}

/// Signo según el texto (ya plegado), o nil si no dice nada.
/// `incomeScope`: el trozo donde buscar las palabras de ingreso (en la línea del importe, lo que va ANTES del importe; el
/// comercio va detrás, y se corta también en el primer « en »/« at »). nil = el texto entero.
/// `incomeWordsLast`: en las demás líneas (donde puede estar el nombre del comercio) las palabras de ingreso van tras las
/// raíces de pago genérico.
private func sign(of text: String, incomeScope: String? = nil, incomeWordsLast: Bool = false) -> MovementKind? {
    if explicitPaymentStems.contains(where: { text.contains($0) }) { return .payment }
    if incomeStems.contains(where: { text.contains($0) }) { return .income }
    let hasIncomeWord = foldedWords(incomeScope ?? text).contains(where: { incomeWords.contains($0) })
    if hasIncomeWord, !incomeWordsLast { return .income }
    if let payOf = text.firstMatch(of: paymentOfAmount) {
        // «Pago de 1.500,00 € de nómina»: la nómina gana. Lo que va tras « en »/« at » es el comercio («… en Nomina Shop»).
        let rest = text[payOf.range.lowerBound...]
        let cut = [" en ", " at "].compactMap { rest.range(of: $0)?.lowerBound }.min() ?? rest.endIndex
        return foldedWords(String(rest[..<cut])).contains(where: { incomeWords.contains($0) }) ? .income : .payment
    }
    if genericPaymentStems.contains(where: { text.contains($0) }) { return .payment }
    if hasIncomeWord { return .income }
    return nil
}

/// Importe marcado como euros (junto a `€`/`EUR`): para las líneas que también mencionan otra moneda.
private func explicitEuroAmount(in text: String) -> (cents: Int, range: Range<String.Index>)? {
    let n = #"\d+(?:[.,]\d+)*"#
    let sp = "[ \u{00A0}\u{202F}]?"
    let pattern = "(?:€|EUR)" + sp + n + "|" + n + sp + "(?:€|EUR)"
    guard let match = text.firstMatch(of: try! Regex(pattern)),
          let cents = parseAmountToCents(text[match.range]) else { return nil }
    return (cents, match.range)
}

/// shortcut: reglas iguales para los tres bancos (`bank` no se usa aún); separar por banco solo si un aviso real lo exige.
public func parseNotification(bank: BankID, title: String?, subtitle: String?, body: String?) -> ParseResult {
    func split(_ s: String?) -> [String] {
        (s ?? "").split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }
    let titleLines = split(title)
    let lines = titleLines + split(subtitle) + split(body)
    let folded = lines.map(fold)

    let everything = folded.joined(separator: "\n")
    // Palabras enteras: "Barcode" no es un código y "confirmado" no es una petición de confirmar.
    let words = everything.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
    let security = foldedHasSecurityWording(everything)
    let negative = ignoredStems.contains(where: { everything.contains($0) })
        || ignoredPhrases.contains(where: { everything.contains($0) })
        || words.contains(where: { ignoredWords.contains($0) })
    // Integración ronda 3 (D): un rechazo, un código o una petición de confirmar nunca es un movimiento. Con palabras de
    // seguridad («Si no reconoces…», «¿No has sido tú?») queda sin leer para que el dueño lo vea; sin ellas, se ignora.
    if negative {
        guard security else { return .ignore }
        let hasAmount = everything.matches(of: amountPattern).contains { (parseAmountToCents(everything[$0.range]) ?? 0) != 0 }
        return hasAmount ? .unreadable : .noAmount
    }
    // Integración ronda 3: con publicidad u oferta en el aviso, solo vale una cifra limpia (A).
    let promo = foldedHasPromoSignal(everything)
    var sawAmount = false
    var sawNonZero = false

    var payment: (index: Int, line: String, cents: Int, range: Range<String.Index>)?
    var balance: Int?
    var sawForeignAmount = false
    var signCandidates: [Int] = []
    for (index, (line, f)) in zip(lines, folded).enumerated() {
        if f.contains("gastado hoy") || f.contains("spent today") { continue }
        let balanceHead = strippingLeadingNonAlphanumerics(f)
        if balancePrefixes.contains(where: { balanceHead.hasPrefix($0) }) {
            if balance == nil, !containsForeignAmount(line) { balance = firstAmount(in: line)?.cents }
            continue
        }
        signCandidates.append(index)
        guard payment == nil else { continue }
        if containsForeignAmount(line) {
            // "5,40 € (6,00 USD)" vale; "$5.00" o "5,00 USD" solos no se cuentan como euros.
            if let a = explicitEuroAmount(in: line), a.cents != 0 {
                payment = (index, line, a.cents, a.range)
            } else {
                sawForeignAmount = true
            }
        } else if let a = firstMovementAmount(in: line, promo: promo, sawAmount: &sawAmount, sawNonZero: &sawNonZero) {
            payment = (index, line, a.cents, a.range)
        }
    }
    guard let pay = payment else {
        if sawForeignAmount { return .unreadable }
        // Sin importe (iOS pudo pasar solo el cuerpo): no es un movimiento, pero si dice que se movió dinero no se tira
        // (sin leer). Solo el saldo, una operación pendiente sin cifra o publicidad: se ignora.
        let onlyBalance = balance != nil && signCandidates.isEmpty
        if onlyBalance || everything.contains("operacion pendiente") { return .ignore }
        // Integración ronda 3 (E): solo cifras de 0 («0 € de comisión»): no es un movimiento.
        if sawAmount, !sawNonZero { return security ? .unreadable : .ignore }
        // Seguridad sin cifra que valga: sin leer (sin cifra, para ese banco).
        if security { return sawNonZero ? .unreadable : .noAmount }
        if promo {
            // B: un anuncio claro se ignora. C: lo demás es duda y queda sin leer (con consulta al banco solo si no trae
            // cifra y dice que se movió dinero, como siempre).
            if foldedIsClearAdvertisement(everything) { return .ignore }
            if sawNonZero { return .unreadable }
            return foldedSaysMoneyMoved(everything) ? .noAmount : .unreadable
        }
        if sawNonZero { return .unreadable }
        return foldedSaysMoneyMoved(everything) ? .noAmount : .ignore
    }

    // El signo sale de la línea del importe; si no dice nada, de las demás líneas que no son saldo.
    // El título solo cuenta si es la línea del importe.
    let titleCount = titleLines.count
    let others = signCandidates
        .filter { $0 != pay.index && $0 >= titleCount }
        .map { folded[$0] }
        .joined(separator: "\n")
    let beforeAmount = fold(String(pay.line[..<pay.range.lowerBound]))
    let incomeScope = [" en ", " at "].compactMap { beforeAmount.range(of: $0)?.lowerBound }.min()
        .map { String(beforeAmount[..<$0]) } ?? beforeAmount
    // Integración ronda 3: con publicidad en el aviso, el sentido sale primero de la frase de la cifra (sin la oferta unida
    // detrás): «Te han regalado 10 €: úsalos en tu próxima compra» no es un pago por «compra».
    var promoKind: MovementKind?
    if promo {
        let sentence = amountSentence(in: pay.line, range: pay.range)
        let scope = [" en ", " at "].compactMap { sentence.head.range(of: $0)?.lowerBound }.min()
            .map { String(sentence.head[..<$0]) } ?? sentence.head
        let text: String = sentence.head + fold(String(pay.line[pay.range])) + sentence.tail
        promoKind = sign(of: text, incomeScope: scope)
    }
    guard let kind = promoKind ?? sign(of: folded[pay.index], incomeScope: incomeScope)
        ?? sign(of: others, incomeWordsLast: true) else { return .unreadable }

    // Un envío a alguien (en cualquier línea del aviso, sin contar el título) nunca es una compra en tienda.
    let bodyWords = foldedWords(lines[titleCount...].joined(separator: "\n"))
    let isTransfer = bodyWords.contains { word in
        notificationSendWords.contains(word) || word.hasPrefix("transfer")
    }

    var merchant: String?
    var isShop = false
    let after = String(pay.line[pay.range.upperBound...])
    let hit = [" at ", " en ", " a ", " de "]
        .compactMap { word in after.range(of: word, options: .caseInsensitive).map { (word, $0) } }
        .min { $0.1.lowerBound < $1.1.lowerBound }
    if let hit {
        var m = after[hit.1.upperBound...]
        if let stop = m.range(of: ". ") { m = m[..<stop.lowerBound] }
        // Integración ronda 2: tampoco sigue tras una raya, «!», «?», «;» o «…», ni en « y consigue…» (la oferta).
        if let stop = m.firstIndex(where: { $0 != ":" && sentenceBreaks.contains($0) }) { m = m[..<stop] }
        if let offer = merchantOfferCut(m) { m = m[..<offer] }
        let name = m.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ".")))
        merchant = name.isEmpty ? nil : name
        isShop = merchant != nil && kind == .payment && !isTransfer && (hit.0 == " en " || hit.0 == " at ")
    }
    if merchant == nil, let t = title?.trimmingCharacters(in: .whitespaces), !t.isEmpty, firstAmount(in: t) == nil,
       !isAppOrTimeLine(t) {
        merchant = t
        // Título de un pago con tarjeta ("Mercadona" + "Has pagado 12,50 €"): tienda solo si el directorio la conoce.
        // Un título puede ser una persona ("Aitziber Zubizarreta", «Max Schmidt»): de un título nunca se adivina una web.
        // Integración (m-N5): sin pista de tarjeta o compra en el texto, solo valen los nombres que no son también de
        // persona (alias no ambiguos); con ella («Pago con tarjeta» + título «Zara»), también los ambiguos.
        let cardEvidence = bodyWords.contains { cardEvidenceWords.contains($0) }
        isShop = kind == .payment && hit == nil && !isTransfer && merchantDomain(for: t, isShop: cardEvidence) != nil
    }

    // «Lucía Prados te ha enviado dinero» (el aviso real de Revolut, en cualquier línea y orden): quien envía es una
    // persona y es la contraparte del ingreso.
    var fromPerson = false
    if kind == .income, let sender = senderName(in: lines, amountLine: pay.index, amountRange: pay.range) {
        merchant = sender.name
        isShop = false
        // «te ha enviado un reembolso/una devolución»: es una empresa, no una persona.
        fromPerson = sender.isPerson
    }

    // Pagar CON Bizum o transferencia EN un comercio («… con Bizum en Bar Pepe») no es pagar a una persona.
    let paidAtShop = hit.map { $0.0 == " en " || $0.0 == " at " } ?? false
    let personPayment = (kind == .payment && isTransfer && !paidAtShop && !mentionsOwnAccount(merchant)) || fromPerson
    return .movement(ParsedMovement(kind: kind, amountCents: pay.cents, merchant: merchant, reportedBalanceCents: balance,
                                    merchantIsShop: isShop, personPayment: personPayment,
                                    isPending: words.contains { $0 == "pendiente" || $0 == "pending" }))
}

/// Frases con las que un aviso dice que alguien te ha mandado dinero («Lucía Prados te ha enviado dinero»).
private let senderPhrases = ["te ha enviado", "te ha mandado", "te ha transferido", "te ha hecho un bizum"]

/// Nombres de las apps que pueden ir delante del texto (si iOS los añade): no son parte del nombre de quien envía.
private let appNamePrefixes = ["trade republic", "traderepublic", "imaginbank", "imagin", "revolut"]

private let senderTrim = CharacterSet.whitespaces.union(CharacterSet(charactersIn: ".,:;·-—–|•"))

/// Quien envía el dinero: lo que va delante de «te ha enviado» en su línea (si el importe va antes en esa misma línea,
/// lo que hay entre el importe y la frase), sin el nombre de la app ni signos sueltos. nil si no lo dice.
private func senderName(in lines: [String], amountLine: Int, amountRange: Range<String.Index>) -> (name: String, isPerson: Bool)? {
    for (index, line) in lines.enumerated() {
        let found = senderPhrases.lazy
            .compactMap { line.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) }
            .first
        guard let phrase = found else { continue }
        var start = line.startIndex
        if index == amountLine, amountRange.upperBound <= phrase.lowerBound { start = amountRange.upperBound }
        var name = line[start..<phrase.lowerBound].trimmingCharacters(in: senderTrim)
        let folded = fold(name)
        for app in appNamePrefixes where folded.hasPrefix(app) {
            let rest = name.dropFirst(app.count)
            // Solo una palabra entera: «Revolution Bar» no empieza por la app.
            guard rest.first.map({ !$0.isLetter && !$0.isNumber }) ?? true else { continue }
            name = rest.trimmingCharacters(in: senderTrim)
            break
        }
        guard !name.isEmpty, firstAmount(in: name) == nil else { continue }
        return (name, !isBusinessRefund(phrase: fold(String(line[phrase])), after: fold(String(line[phrase.upperBound...]))))
    }
    return nil
}

/// Lo que una empresa «te ha enviado» (no una persona): reembolsos, devoluciones, abonos y recompensas.
private let businessRefundWords = ["reembolso", "devoluci", "refund", "abono", "cashback", "reintegro", "recompensa"]

/// «<empresa> te ha enviado un reembolso / una devolución»: la palabra va JUSTO detrás de la frase. Nunca con «te ha
/// enviado dinero» ni con un Bizum: «Ana te ha enviado dinero: devolución de la cena» es una persona.
private func isBusinessRefund(phrase: String, after: String) -> Bool {
    guard !phrase.contains("bizum") else { return false }
    var rest = after.trimmingCharacters(in: .whitespaces)
    guard !rest.hasPrefix("dinero") else { return false }
    for article in ["un ", "una ", "el ", "la ", "tu ", "su "] where rest.hasPrefix(article) {
        rest = String(rest.dropFirst(article.count))
        break
    }
    return businessRefundWords.contains { rest.hasPrefix($0) }
}

/// Raíces (ya plegadas) de un movimiento de dinero que `sign(of:)` no reconoce.
private let moneyMovedRoots = [
    "transfer", "bizum", "pago", "interes", "interest", "dividend", "abonad", "te han hecho", "sent you", "realizad",
    "recibid", "received", "paid",
    // Integración (m-N6). «cobr» a secas no: casa con «cobertura».
    "cobrad", "cobro", "pagad", "adeudo", "domicili", "withdraw", "purchase", "added", "anadid",
]

/// Palabras enteras (plegadas) del cuerpo que dicen que el pago fue con tarjeta o una compra: con ellas, el título de un
/// pago puede ser una tienda de alias ambiguo («Zara»).
private let cardEvidenceWords: Set<String> = ["tarjeta", "card", "compra", "purchase", "contactless", "tpv"]

// MARK: - Publicidad, duda y seguridad (Integración ronda 3)
//
// Con publicidad de por medio, el lector tiene tres salidas:
// A. Se apunta solo una cifra LIMPIA (`isCleanAmount`): una frase de «ya pasó» delante en su frase, ninguna marca de
//    publicidad delante y ninguna oferta en su frase hasta « y »/« and ». El comercio o destinatario (tras « en »/« at »/
//    « a »/« to ») nunca cuenta como marca: «Pago de 25,00 € en Gana Fitness» es un pago.
// B. Se ignora solo el anuncio claro (`foldedIsClearAdvertisement`): hay marca u oferta, ninguna frase de «ya pasó»
//    libre (antes de la primera marca de su frase), ninguna «cifra en comercio» y ninguna palabra de seguridad.
// C. Lo demás es duda: queda sin leer, nunca un movimiento.
// Sin ninguna marca ni oferta en el aviso, se lee como siempre.

/// Integración (iii): palabras que abren una frase de publicidad (imperativo o infinitivo).
private let promoSentenceOpeners: Set<String> = [
    "gana", "consigue", "descubre", "prueba", "invita", "activa", "haz", "recibe", "paga", "hacer",
    "earn", "get", "try", "discover", "invite",
]
/// Marcas de publicidad u oferta: palabras enteras en cualquier sitio de la frase (fuera del comercio).
private let promoWords: Set<String> = [
    "gana", "ganar", "ganas", "gane", "consigue", "conseguir", "consigues", "llevate", "haz", "activa", "invita",
    "invitando", "descubre", "aprovecha", "earn", "get", "win", "hasta", "cuando",
    // Integración ronda 3: ofertas que cambian lo que significa la cifra.
    "proxima", "proximo", "proximas", "proximos", "next", "cada", "every", "primera", "primer", "first", "cupon",
    "coupon", "voucher", "gift", "off",
]
/// …y frases de oferta o condición en cualquier sitio de la frase.
private let promoPhrases = [
    "nueva forma", "ahora puedes", "te puede interesar", "sin comisiones", "now you can",
    "con cada", "en tu primera", "en tu primer ", "por cada", "when you", "for every", "up to",
    // Integración ronda 3.
    "o mas", "tus compras", "your purchases", "al mes", "per month", "/mes", "te devolvemos", "cashback del",
    "de descuento", "de regalo", "regal", "de vuelta", "te da ",
]
/// Una condición («si», «if») solo es marca si su frase lleva un «%» («Si pagas con tarjeta, te devolvemos el 2 %»).
private let conditionalWords: Set<String> = ["si", "if"]
/// «desde 2,99 €», «from €5»: un precio, no un movimiento.
nonisolated(unsafe) private let offerFromAmount = #/(?:desde|from)\s*(?:€|eur)?\s*\d/#

/// Palabras de seguridad. Un aviso con ellas nunca es publicidad ni se ignora (queda sin leer), pero tampoco convierte en
/// pago un rechazo o un código.
private let securityPhrases = [
    "no reconoces", "no reconocid", "no has sido tu", "no fuiste tu", "no eres tu", "sospechos",
    "if you don't recogni", "if you don\u{2019}t recogni", "if you do not recogni", "wasn't you", "wasn\u{2019}t you",
    "was not you", "suspicious", "unrecogni",
]

/// ¿Dice el aviso (ya plegado) algo de seguridad («Si no reconoces este pago…», «¿No has sido tú?», «pago sospechoso»)?
func foldedHasSecurityWording(_ folded: String) -> Bool {
    securityPhrases.contains { folded.contains($0) }
}

/// Frases fuertes de un movimiento ya hecho. Delante de una cifra la hacen limpia; en el aviso, si van antes de la primera
/// marca de su frase, impiden darlo por anuncio.
private let strongMovementPhrases = [
    "has recibido", "te ha enviado", "te han", "has pagado", "has enviado", "realizad", "recibid", "abonad", "cargad",
    "received", "paid you", "sent you", "you paid", "you sent",
    "pago con tarjeta", "enviad", "pagad", "cobrad", "retirad", "spent",
    "recibo de", "cargado", "recibida", "recibiste", "bizum de", "ingreso", "reembolso", "devoluci", "devuelto", "refund",
    "abono de", "pago de intereses", "intereses abonados", "interest paid", "interest earned",
    // Integración ronda 3.
    "tu pago de", "pagado", "paid", "payment of", "card payment of", "compra con tarjeta de",
]
/// «pago de 20 €», «compra de 30 €» (la cifra justo detrás).
nonisolated(unsafe) private let movementOfAmount = #/(?:pago|compra) de\s*(?:€|eur)?\s*\d/#
/// …y lo mismo justo delante de una cifra («Pago de |20 €»).
nonisolated(unsafe) private let movementOfBeforeAmount = #/(?:pago|compra) de\s*(?:€|eur)?\s*$/#

/// Tras estas palabras va el comercio o el destinatario…
private let payeeLeads = [" en ", " at ", " a ", " to "]
/// …salvo que lo siguiente sea un determinante («en tu próxima compra», «a tus amigos»).
private let determinerWords: Set<String> = [
    "tu", "tus", "su", "sus", "your", "the", "el", "la", "los", "las", "un", "una", "unos", "unas", "cada", "every",
    "todas", "todos", "mi", "mis", "more", "mas",
]
/// Donde acaba el comercio.
private let payeeStops: Set<Character> = [",", ".", ";", ":", "!", "?", "—", "–", "…", "(", ")", "\n"]
private let payeeConjunctions = [" y ", " and ", " o ", " or "]

/// Signos que cortan una frase (el punto solo si va seguido de un espacio: «12.50» no corta), también las rayas.
private let sentenceBreaks: Set<Character> = ["!", "?", "¡", "¿", ";", ":", "…", "—", "–"]

/// Quita del texto (plegado) los nombres de comercio o destinatario: tras « en »/« at »/« a »/« to », hasta el siguiente
/// signo o « y »/« o ». Así «Gana Fitness» o «Win Win Pizza» no cuentan como marcas de publicidad.
private func strippingPayees(_ text: String) -> String {
    var out = text
    var fromOffset = 0
    while true {
        let from = out.index(out.startIndex, offsetBy: fromOffset)
        let hits: [Range<String.Index>] = payeeLeads.compactMap { out.range(of: $0, range: from..<out.endIndex) }
        guard let hit = hits.min(by: { $0.lowerBound < $1.lowerBound }) else { return out }
        let start = hit.upperBound
        let startOffset = out.distance(from: out.startIndex, to: start)
        let rest = out[start...]
        let firstWord: String? = rest.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).first.map(String.init)
        let startsWithAmount: Bool = rest.first.map { $0.isNumber || $0 == "€" } ?? true
        guard let firstWord, !startsWithAmount, !determinerWords.contains(firstWord) else {
            fromOffset = startOffset
            continue
        }
        var end = rest.firstIndex(where: { payeeStops.contains($0) }) ?? out.endIndex
        for joint in payeeConjunctions {
            if let r = out.range(of: joint, range: start..<end) { end = r.lowerBound }
        }
        out.removeSubrange(start..<end)
        fromOffset = startOffset
    }
}

/// Dónde empieza la primera marca de publicidad del texto (ya sin comercio), o nil.
private func promoOffset(_ text: String) -> String.Index? {
    var found: [String.Index] = []
    let hasPercent = text.contains("%")
    var index = text.startIndex
    while index < text.endIndex {
        guard text[index].isLetter || text[index].isNumber else {
            index = text.index(after: index)
            continue
        }
        let wordEnd = text[index...].firstIndex(where: { !$0.isLetter && !$0.isNumber }) ?? text.endIndex
        let word = String(text[index..<wordEnd])
        if promoWords.contains(word) || (hasPercent && conditionalWords.contains(word)) {
            found.append(index)
            break
        }
        index = wordEnd
    }
    for phrase in promoPhrases {
        if let r = text.range(of: phrase) { found.append(r.lowerBound) }
    }
    if let m = text.firstMatch(of: offerFromAmount) { found.append(m.range.lowerBound) }
    if opensWithPromo(Substring(text)) { found.append(text.startIndex) }
    return found.min()
}

/// La frase empieza por una palabra de publicidad («Gana…», «Invita…»), sin contar el nombre de la app delante.
private func opensWithPromo(_ sentence: Substring) -> Bool {
    var words = sentence.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
    while let first = words.first, appNamePrefixes.contains(first) || first == "republic" || first == "trade" {
        words.removeFirst()
    }
    return words.first.map { promoSentenceOpeners.contains($0) } ?? false
}

/// Las frases de un texto plegado (por saltos de línea, `sentenceBreaks` y «. »), sin el comercio, con dónde empieza la
/// primera marca de cada una. Un encabezado con marca cortado por «:» o «!» («Consigue: 10 €…», «¡Aprovecha! 10 €…»)
/// marca la frase siguiente desde el principio.
private func promoSentences(_ folded: String) -> [(stripped: String, promoAt: String.Index?)] {
    var parts: [(text: String, header: Bool)] = []
    var current = ""
    let chars = Array(folded)
    for (i, c) in chars.enumerated() {
        if c.isNewline || sentenceBreaks.contains(c) {
            parts.append((current, c == ":" || c == "!"))
            current = ""
        } else if c == ".", i + 1 < chars.count, chars[i + 1] == " " {
            parts.append((current, false))
            current = ""
        } else {
            current.append(c)
        }
    }
    parts.append((current, false))
    var result: [(stripped: String, promoAt: String.Index?)] = []
    var inherit = false
    for part in parts where !part.text.trimmingCharacters(in: .whitespaces).isEmpty {
        let stripped = strippingPayees(part.text)
        let offset: String.Index? = inherit ? stripped.startIndex : promoOffset(stripped)
        result.append((stripped, offset))
        inherit = part.header && offset != nil
    }
    return result
}

/// ¿Hay publicidad u oferta en el aviso (plegado)? Sin ella, el aviso se lee como siempre.
private func foldedHasPromoSignal(_ folded: String) -> Bool {
    folded.contains(#/%\s*tae/#) || promoSentences(folded).contains { $0.promoAt != nil }
}

/// ¿Dice alguna frase que el dinero ya se movió ANTES de su primera marca de publicidad?
private func foldedHasFreeMovementPhrase(_ folded: String) -> Bool {
    promoSentences(folded).contains { sentence in
        let part: String = sentence.promoAt.map { String(sentence.stripped[..<$0]) } ?? sentence.stripped
        return strongMovementPhrases.contains(where: { part.contains($0) }) || part.contains(movementOfAmount)
    }
}

/// ¿Hay una «cifra en comercio» («€12.50 at Tesco», «12,50 € en Zara»)?
private func foldedHasAmountAtShop(_ folded: String) -> Bool {
    folded.matches(of: amountPattern).contains { match in
        let after = folded[match.range.upperBound...].drop(while: { $0 == " " || $0 == "\u{00A0}" })
        guard after.hasPrefix("en ") || after.hasPrefix("at ") else { return false }
        let rest = after.dropFirst(3).drop(while: { $0 == " " })
        guard let first = rest.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).first,
              rest.first.map({ $0.isLetter || $0.isNumber }) ?? false else { return false }
        return !determinerWords.contains(String(first))
    }
}

/// B: ¿es claramente un anuncio? Marca u oferta, ninguna frase de «ya pasó» libre, ninguna «cifra en comercio» y ninguna
/// palabra de seguridad.
func foldedIsClearAdvertisement(_ folded: String) -> Bool {
    foldedHasPromoSignal(folded) && !foldedHasSecurityWording(folded) && !foldedHasFreeMovementPhrase(folded)
        && !foldedHasAmountAtShop(folded)
}

/// La frase de una cifra (plegada): lo de delante desde el corte anterior, lo de detrás hasta el siguiente corte y antes
/// de « y »/« and » (una oferta unida detrás no cuenta), y si un encabezado con marca («Consigue:», «¡Aprovecha!») va
/// justo antes.
private func amountSentence(in line: String, range: Range<String.Index>) -> (head: String, tail: String, underHeader: Bool) {
    let before: String = fold(String(line[..<range.lowerBound]))
    let after: String = fold(String(line[range.upperBound...]))
    func sentenceStart(_ text: String) -> String.Index {
        var start = text.startIndex
        if let i = text.lastIndex(where: { $0.isNewline || sentenceBreaks.contains($0) }) { start = text.index(after: i) }
        if let dot = text.range(of: ". ", options: .backwards), dot.upperBound > start { start = dot.upperBound }
        return start
    }
    let start = sentenceStart(before)
    let head = String(before[start...])
    var underHeader = false
    if start > before.startIndex {
        let mark = before[before.index(before: start)]
        if mark == ":" || mark == "!" {
            let previous = String(before[..<before.index(before: start)])
            let previousSentence = String(previous[sentenceStart(previous)...])
            underHeader = promoOffset(strippingPayees(previousSentence)) != nil
        }
    }
    var end = after.endIndex
    if let i = after.firstIndex(where: { $0.isNewline || sentenceBreaks.contains($0) }) { end = i }
    if let dot = after.range(of: ". "), dot.lowerBound < end { end = dot.lowerBound }
    var tail = String(after[..<end])
    for joint in [" y ", " and "] {
        if let r = tail.range(of: joint) { tail = String(tail[..<r.lowerBound]) }
    }
    return (head, tail, underHeader)
}

/// A: ¿es esta cifra LIMPIA? Delante, en su frase, una frase de «ya pasó» («has pagado», «pago de», «tu pago de»,
/// «paid», «payment of», «compra con tarjeta de»…) y ninguna marca de publicidad; y en su frase (hasta « y »/« and »)
/// ninguna oferta. El comercio no cuenta. «Pago de 20,00 € a Ana y consigue 5 €» → 20 €; «Consigue 10 € en tu primera
/// compra de 20 €» → ninguna.
private func isCleanAmount(in line: String, range: Range<String.Index>) -> Bool {
    let sentence = amountSentence(in: line, range: range)
    let strongBefore = strongMovementPhrases.contains(where: { sentence.head.contains($0) })
        || sentence.head.contains(movementOfBeforeAmount)
    guard strongBefore, !sentence.underHeader else { return false }
    if promoOffset(strippingPayees(sentence.head)) != nil { return false }
    let whole: String = sentence.head + " 0 " + sentence.tail
    return promoOffset(strippingPayees(whole)) == nil
}

/// Dónde empieza una oferta pegada al comercio («Zara y consigue un 5 %…»): en « y »/« and » seguido de una palabra de
/// oferta. nil si no hay.
private func merchantOfferCut(_ text: Substring) -> Substring.Index? {
    var search: Substring.Index = text.startIndex
    while search < text.endIndex {
        let rest: Substring = text[search...]
        let joints: [Range<Substring.Index>] = [" y ", " and "].compactMap { rest.range(of: $0) }
        guard let joint = joints.min(by: { $0.lowerBound < $1.lowerBound }) else { return nil }
        let nextWord: String? = text[joint.upperBound...].split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .first.map { fold(String($0)) }
        if let nextWord, promoWords.contains(nextWord) || promoSentenceOpeners.contains(nextWord) { return joint.lowerBound }
        search = joint.upperBound
    }
    return nil
}

/// La primera cifra de la línea que vale como importe del movimiento. Nunca una de 0 (E) ni una seguida de «%». Con
/// publicidad en el aviso (`promo`), solo una cifra limpia (A). `sawAmount` / `sawNonZero`: si la línea tenía cifras.
private func firstMovementAmount(
    in line: String, promo: Bool, sawAmount: inout Bool, sawNonZero: inout Bool
) -> (cents: Int, range: Range<String.Index>)? {
    for match in line.matches(of: amountPattern) {
        guard let cents = parseAmountToCents(line[match.range]) else { continue }
        sawAmount = true
        guard cents != 0 else { continue }
        let after: String = fold(String(line[match.range.upperBound...]))
        if after.trimmingCharacters(in: .whitespaces).hasPrefix("%") { continue }
        sawNonZero = true
        if !promo || isCleanAmount(in: line, range: match.range) { return (cents, match.range) }
    }
    return nil
}

/// El patrón de importe de `firstAmount` (`Money.swift`), para recorrer todas las cifras de una línea.
nonisolated(unsafe) private let amountPattern: Regex<AnyRegexOutput> = {
    // Por partes y con tipo: la cadena en una sola expresión tarda demasiado en el comprobador de tipos de Xcode.
    let n: String = #"\d+(?:[.,]\d+)*"#
    let sp: String = "[ \u{00A0}\u{202F}]?"
    let currency: String = "(?:€|EUR)"
    let leading: String = currency + sp + n
    let trailing: String = n + sp + currency
    let bare: String = n + #"[.,]\d{2}(?!\d|[.,]\d)"#
    let pattern: String = [leading, trailing, bare].joined(separator: "|")
    let regex: Regex<AnyRegexOutput> = try! Regex(pattern)
    return regex
}()

/// El sentido que dice un aviso sin importe («has pagado» → pago, «Bizum recibido» → ingreso), o nil si no lo dice.
func amountlessNoticeKind(_ text: String) -> MovementKind? {
    sign(of: fold(text))
}

/// Un aviso sin importe solo se guarda (sin leer) si dice que se movió dinero: pago, ingreso, envío, intereses…
func textSaysMoneyMoved(_ text: String) -> Bool {
    let folded = fold(text)
    if foldedHasSecurityWording(folded) { return true }
    if foldedIsClearAdvertisement(folded) { return false }
    return foldedSaysMoneyMoved(folded)
}

private func foldedSaysMoneyMoved(_ folded: String) -> Bool {
    sign(of: folded) != nil || moneyMovedRoots.contains { folded.contains($0) }
}

/// Una línea que solo dice la app y/o la hora («Revolut ahora», «ahora», «13:52», «hace 2 min»): nunca es el comercio.
private func isAppOrTimeLine(_ text: String) -> Bool {
    var rest = fold(text).trimmingCharacters(in: senderTrim)
    for app in appNamePrefixes where rest.hasPrefix(app) {
        rest = String(rest.dropFirst(app.count)).trimmingCharacters(in: senderTrim)
        break
    }
    if rest.isEmpty || ["ahora", "now", "justo ahora", "just now", "ayer", "yesterday"].contains(rest) { return true }
    // «13:52», «hace 2 min», «hace 1 h», «2m ago», «5 min»
    let time = #/^(?:\d{1,2}:\d{2}|(?:hace\s+)?\d+\s*(?:s|seg|min|m|h|d)\.?(?:\s+ago)?)$/#
    return rest.wholeMatch(of: time) != nil
}
