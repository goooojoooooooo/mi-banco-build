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
    // Integración ronda 2: un aviso de seguridad («Si no reconoces este pago, recházalo») nunca se ignora.
    let security = foldedHasSecurityWording(everything)
    if !security, ignoredStems.contains(where: { everything.contains($0) })
        || ignoredPhrases.contains(where: { everything.contains($0) })
        || words.contains(where: { ignoredWords.contains($0) }) { return .ignore }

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
            if let a = explicitEuroAmount(in: line) { payment = (index, line, a.cents, a.range) } else { sawForeignAmount = true }
        } else if let a = firstMovementAmount(in: line, security: security) {
            payment = (index, line, a.cents, a.range)
        }
    }
    guard let pay = payment else {
        if sawForeignAmount { return .unreadable }
        // Sin importe (iOS pudo pasar solo el cuerpo): no es un movimiento, pero si dice que se movió dinero no se tira
        // (sin leer). Solo el saldo, una operación pendiente sin cifra o publicidad: se ignora.
        let onlyBalance = balance != nil && signCandidates.isEmpty
        if onlyBalance || everything.contains("operacion pendiente") { return .ignore }
        // Integración ronda 2: un aviso de seguridad sin importe queda sin leer para ese banco.
        if security { return .noAmount }
        // Integración (iii): publicidad sin un importe de movimiento («Te puede interesar…», «Gana hasta un 2,25 % TAE»,
        // «Recibe tu nómina… y gana 50 €»: esas cifras son de la publicidad). Con un importe real nunca se llega aquí.
        if foldedIsPromotional(everything) { return .ignore }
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
    guard let kind = sign(of: folded[pay.index], incomeScope: incomeScope) ?? sign(of: others, incomeWordsLast: true) else { return .unreadable }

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

/// Integración (iii): marcas de publicidad. Palabras que abren una frase (imperativo o infinitivo).
private let promoSentenceOpeners: Set<String> = [
    "gana", "consigue", "descubre", "prueba", "invita", "activa", "haz", "recibe", "paga", "hacer",
    "earn", "get", "try", "discover", "invite",
]
/// Integración ronda 2 (N1): palabras de oferta en cualquier sitio de la frase (imperativo, condición u «hasta»).
private let promoWords: Set<String> = [
    "gana", "ganar", "ganas", "gane", "consigue", "conseguir", "consigues", "llevate", "haz", "activa", "invita",
    "invitando", "descubre", "aprovecha", "earn", "get", "win", "hasta", "cuando",
]
/// Integración ronda 2: una condición («si», «if») solo es publicidad con una palabra de oferta o un «%» en su frase
/// («Si pagas con tarjeta, te devolvemos el 2 %»); «Si no reconoces este pago de 20 €…» no lo es.
private let conditionalWords: Set<String> = ["si", "if"]
/// Integración ronda 2: palabras de seguridad. Un aviso con ellas nunca es publicidad ni se ignora: con importe y
/// sentido se apunta como siempre; si no, queda sin leer para ese banco.
private let securityPhrases = [
    "no reconoces", "no reconocid", "no has sido tu", "no fuiste tu", "no eres tu", "sospechos", "no autorizad",
    "if you don't recogni", "if you don\u{2019}t recogni", "if you do not recogni", "wasn't you", "wasn\u{2019}t you",
    "was not you", "suspicious", "unrecogni",
]

/// ¿Dice el aviso (ya plegado) algo de seguridad («Si no reconoces este pago…», «¿No has sido tú?», «pago sospechoso»)?
func foldedHasSecurityWording(_ folded: String) -> Bool {
    securityPhrases.contains { folded.contains($0) }
}
/// …y frases en cualquier sitio de la frase (ofertas y condiciones).
private let promoPhrases = [
    "nueva forma", "ahora puedes", "te puede interesar", "sin comisiones", "now you can",
    // Integración ronda 2 (N1).
    "con cada", "en tu primera", "en tu primer ", "por cada", "when you", "for every", "up to",
]
/// Frases fuertes de un movimiento ya hecho. Solo cuentan en una frase sin marca de publicidad.
private let strongMovementPhrases = [
    "has recibido", "te ha enviado", "te han", "has pagado", "has enviado", "realizad", "recibid", "abonad", "cargad",
    "received", "paid you", "sent you", "you paid", "you sent",
    // Integración ronda 1 (I2).
    "pago con tarjeta", "enviad", "pagad", "cobrad", "retirad", "compra de", "spent",
]

/// Signos que cortan una frase (el punto solo si va seguido de un espacio: «12.50» no corta). Integración ronda 2: también
/// las rayas («Gana 10 € — Pago de 20,00 € a Ana»).
private let sentenceBreaks: Set<Character> = ["!", "?", "¡", "¿", ";", ":", "…", "—", "–"]

/// Las frases de un texto ya plegado: por saltos de línea, `sentenceBreaks` y «. ».
private func foldedSentences(_ folded: String) -> [String] {
    let cut: String = folded.replacingOccurrences(of: ". ", with: "\n")
    return cut.split(whereSeparator: { $0.isNewline || sentenceBreaks.contains($0) }).map(String.init)
}

/// Integración ronda 2 (N1): ¿lleva esta frase (plegada) una marca de publicidad? Una palabra de oferta («consigue»,
/// «gana», «haz», «activa», «hasta», «cuando», «si»…), una frase de oferta o condición («con cada», «en tu primera»,
/// «por cada», «when you», «sin comisiones»…) o una palabra de publicidad al empezar («Prueba…», «Recibe tu nómina…»).
private func sentenceIsPromotional(_ sentence: String) -> Bool {
    hasPromoMarker(sentence, sentenceHasPercent: sentence.contains("%")) || opensWithPromo(Substring(sentence))
}

/// ¿Hay en este trozo de frase una marca de publicidad: palabra de oferta, frase de oferta o condición, o «si»/«if» si la
/// frase lleva un «%» (`sentenceHasPercent`)? No mira la primera palabra (eso es `opensWithPromo`).
private func hasPromoMarker(_ text: String, sentenceHasPercent: Bool) -> Bool {
    let words = text.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
    if words.contains(where: { promoWords.contains($0) }) { return true }
    if promoPhrases.contains(where: { text.contains($0) }) { return true }
    return sentenceHasPercent && words.contains(where: { conditionalWords.contains($0) })
}

/// ¿Es publicidad un aviso SIN importe de movimiento (texto ya plegado)? Lo es si alguna frase lleva una marca de
/// publicidad (o «% TAE») y ninguna frase SIN marca dice que el movimiento ya pasó: «Activa el pago con tarjeta en tu
/// móvil» es publicidad; «Pago con tarjeta en Zara. Sin comisiones en el extranjero» no.
func foldedIsPromotional(_ folded: String) -> Bool {
    if foldedHasSecurityWording(folded) { return false }
    let sentences = foldedSentences(folded)
    let marked = sentences.map(sentenceIsPromotional)
    guard marked.contains(true) || folded.contains(#/%\s*tae/#) else { return false }
    let movedWithoutMarker = zip(sentences, marked).contains { sentence, isPromo in
        !isPromo && strongMovementPhrases.contains(where: { sentence.contains($0) })
    }
    return !movedWithoutMarker
}

/// La frase empieza por una palabra de publicidad («Gana…», «Invita…»), sin contar el nombre de la app delante.
private func opensWithPromo(_ sentence: Substring) -> Bool {
    var words = sentence.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
    while let first = words.first, appNamePrefixes.contains(first) || first == "republic" || first == "trade" {
        words.removeFirst()
    }
    return words.first.map { promoSentenceOpeners.contains($0) } ?? false
}

/// Integración ronda 2 (N1): ¿es esta cifra de la publicidad y no del movimiento? Se decide por SU frase (lo que va entre
/// el corte anterior y el siguiente: «. », saltos de línea, «:», «;», «!», «?», «…», rayas) y por su sitio en ella: es de
/// publicidad si va seguida de «%», si hay una marca de publicidad DELANTE («Consigue 10 € en tu primera compra de 20 €»:
/// las dos), o si solo la hay DETRÁS y delante no dice que el dinero ya se movió. «Has pagado 50 € y gana hasta 100 €»
/// → 50 € es real. Lo que va en otra frase no cuenta: «Pago de 20,00 € a Ana. Invita a tus amigos y gana 50 €» → 20,00 €.
private func isPromotionalFigure(in line: String, range: Range<String.Index>) -> Bool {
    let before: String = fold(String(line[..<range.lowerBound]))
    let after: String = fold(String(line[range.upperBound...]))
    if after.trimmingCharacters(in: .whitespaces).hasPrefix("%") { return true }
    var start = before.startIndex
    if let i = before.lastIndex(where: { $0.isNewline || sentenceBreaks.contains($0) }) { start = before.index(after: i) }
    if let dot = before.range(of: ". ", options: .backwards), dot.upperBound > start { start = dot.upperBound }
    let head: String = String(before[start...])
    var end = after.endIndex
    if let i = after.firstIndex(where: { $0.isNewline || sentenceBreaks.contains($0) }) { end = i }
    if let dot = after.range(of: ". "), dot.lowerBound < end { end = dot.lowerBound }
    let tail: String = String(after[..<end])
    let sentenceHasPercent: Bool = head.contains("%") || tail.contains("%")
    // Una marca delante de la cifra (o la frase empieza como publicidad): es de la oferta («Gana 5 € con cada pago con
    // tarjeta de 20 €»: las dos).
    if hasPromoMarker(head, sentenceHasPercent: sentenceHasPercent) || opensWithPromo(Substring(head)) { return true }
    // Una marca solo detrás: es real si antes de la cifra la frase dice que el dinero ya se movió («Has pagado 50 € y gana
    // hasta 100 €» → 50 €; «Pago con tarjeta de 12,50 € en Zara y consigue un 5 % de descuento» → 12,50 €).
    if hasPromoMarker(tail, sentenceHasPercent: sentenceHasPercent) {
        return !strongMovementPhrases.contains(where: { head.contains($0) })
    }
    return false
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

/// El primer importe de la línea que no es una cifra de publicidad (mismo formato que `firstAmount`). «Pago de 20,00 €
/// a Ana. Invita a tus amigos y gana 50 €» → 20,00 €; «Recibe tu nómina en Revolut y gana 50 €» → ninguno.
/// Con palabras de seguridad (`security`) ninguna cifra es de publicidad: vale la primera de la línea.
private func firstMovementAmount(in line: String, security: Bool) -> (cents: Int, range: Range<String.Index>)? {
    for match in line.matches(of: amountPattern) {
        guard let cents = parseAmountToCents(line[match.range]) else { continue }
        if security || !isPromotionalFigure(in: line, range: match.range) { return (cents, match.range) }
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
    return !foldedIsPromotional(folded) && foldedSaysMoneyMoved(folded)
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
