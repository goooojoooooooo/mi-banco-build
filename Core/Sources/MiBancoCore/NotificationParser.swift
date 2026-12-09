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

// Peticiones de código o de aprobación (Integración ronda 5): una palabra de petición solo es una petición dentro de
// un MARCO de petición (`requestLevel`): un número con pinta de código junto a una palabra de código; un imperativo
// de petición o un nombre de código que ABRE una frase; la etiqueta «3D Secure:»; o «pendiente de…». En cualquier
// otro sitio —dentro del nombre de un comercio, como participio («verificado») o como medio («con PIN»)— no es una
// señal y el aviso se lee como si no estuviera. «pendiente»/«pending» a secas no están aquí: un pago pendiente con
// importe se registra como movimiento normal.

/// Imperativos (e infinitivos) de una petición de aprobar.
private let requestVerbs: Set<String> = [
    "confirma", "confirmar", "aprueba", "aprobar", "autoriza", "autorizar", "approve", "confirm", "authorize",
    "authorise", "verifica", "verificar", "verify",
    // Cierre: «Abre la app para aprobarlo».
    "aprobarlo", "aprobarla", "confirmarlo", "confirmarla", "autorizarlo", "autorizarla", "verificarlo", "verificarla",
]
/// «Usa 482913 para…», «Introduce el código…»: solo son una petición si su frase lleva un código o una palabra de código
/// («Usa Revolut Pay» no lo es).
private let useVerbs: Set<String> = ["usa", "use", "introduce", "enter"]
/// Nombres de un código. También vale como palabra de código cualquier palabra que empiece por «verif».
private let codeNouns: Set<String> = ["codigo", "code", "clave", "pin", "otp", "passcode"]
/// Lo que puede ir delante de un nombre de código que abre una frase («Tu código…», «Your code…»).
private let leadingDeterminers: Set<String> = ["tu", "su", "el", "la", "your", "the", "mi", "este", "esta", "this", "un", "una"]
/// Lo que se pide confirmar: tras un imperativo de petición, aunque vaya con mayúscula («Confirm Payment»), no es el
/// nombre de un comercio.
private let requestObjects: Set<String> = [
    "payment", "purchase", "pago", "compra", "transaction", "transaccion", "operacion", "order", "pedido", "identity",
    "identidad", "card", "tarjeta", "code", "codigo", "login", "your", "tu", "the", "el", "la", "now", "ahora",
]
/// Palabras de función: en una línea toda en mayúsculas o toda en minúsculas, lo que sigue a un imperativo de petición
/// es una petición si es una de estas (o un `requestObjects`); si no, puede ser un nombre y queda la duda.
private let functionWords: Set<String> = [
    "el", "la", "los", "las", "lo", "tu", "tus", "su", "sus", "un", "una", "que", "si", "para", "en", "con", "este",
    "esta", "the", "your", "this", "a", "an", "to", "that", "it", "y", "and", "de", "del", "es", "is", "for",
]
/// Tras estas palabras, cuatro cifras son el final de una tarjeta o un número de referencia, no un código.
private let cardEndingWords: Set<String> = [
    "tarjeta", "card", "no", "n", "num", "numero", "number", "ending", "terminada", "acabada", "cuenta", "account", "ref",
    "referencia",
]
private let cardEndingMarks: Set<Character> = ["•", "*", "·", "#", "x", "X", "…"]
/// Las palabras del nombre de la app, que pueden ir delante del texto: ni abren la frase ni son el nombre de un comercio.
private let appNameWords: Set<String> = ["revolut", "imagin", "imaginbank", "trade", "republic", "traderepublic"]

/// Integración ronda 5 (N4): palabras de un aviso que NO es un movimiento hecho. Con una de ellas nada se apunta: el
/// aviso queda sin leer (o se ignora si es un anuncio claro). Futuro, fallo sin negación e información.
private let notDoneWords: Set<String> = [
    "recordatorio", "manana", "proximo", "proxima", "proximos", "proximas", "previsto", "prevista", "previstos",
    "previstas", "vence", "reminder", "upcoming", "scheduled", "due", "unsuccessful", "refused",
    // Cierre: aprobaciones y futuros que no estaban en las listas («necesita tu aprobación», «requiere autenticación»).
    // «autoriz…» NO: «Autorización pendiente: 8,40 € en Café Central» es un pago pendiente de verdad.
    "aprobacion", "approval", "autenticacion", "authentication", "firmar", "necesita", "requiere", "tomorrow",
]
/// Cierre: frases enteras (con sus palabras completas) de lo mismo.
private let notDoneWholePhrases = [
    "pendiente de firma", "needs your", "requires your", "se realizara", "se efectuara", "will be taken", "will be debited",
    "will be collected",
]
/// Cierre (punto 6): «límite» / «limit». Solo impiden apuntar una cifra si van en su frase o en el título («Tu límite de
/// compra es de 500,00 €»); un pie con el límite en otra frase no estropea un pago limpio.
private let limitWords: Set<String> = ["limite", "limites", "limit", "limits"]
/// …y frases (sobre las palabras del aviso unidas por un espacio). Las últimas son fallos dichos con una negación: van
/// aquí para que también cuenten cuando van en otra frase que la cifra («No se ha podido completar. Pago de 12,50 €…»).
private let notDonePhrases = [
    "se cobrara", "se cargara", "will be charged", "sin exito", "programad",
    "no se ha podido", "no se pudo", "no ha podido", "no hemos podido", "no se ha realizado", "no se ha completado",
    "no completad", "not completed", "could not", "couldn t", "unable to", "not processed",
]
/// Sentido contrario: con una de estas raíces el aviso nunca se apunta como PAGO («Pago con tarjeta de 20 € en Zara
/// devuelto»). Si el lector de siempre ya lo lee como ingreso («Te han devuelto 5 €»), sigue siendo un ingreso.
private let reversedStems = ["devuelt", "returned", "refunded", "reembolsad"]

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
let notificationSendWords: Set<String> = personPaymentWords.union(["enviaste", "envio", "send", "sent"])

/// Frases de pago explícitas: ganan a cualquier palabra de ingreso ("recibo de" es una factura, no "recibido").
/// «cargado» se comprueba como palabra entera en `sign(of:)` para no confundirlo con «recargado».
private let explicitPaymentStems = [
    "has pagado", "has enviado", "has gastado", "has transferido", "has retirado",
    "you paid", "you sent", "you spent",
    "recibo de", "pago con tarjeta",
]
private let incomeStems = [
    "has recibido", "recibido", "recibida", "recibiste", "received",
    "te han enviado", "te ha enviado", "te han transferido", "te ha transferido",
    "te han mandado", "te ha mandado", "te han hecho un bizum", "te ha hecho un bizum",
    "paid you", "sent you", "bizum de",
    // Recargas, añadidos de dinero e ingresos propios (Revolut, Trade Republic, imagin…).
    "has anadido", "anadiste", "dinero anadido", "saldo anadido",
    "you added", "you've added", "you\u{2019}ve added", "money added",
    "topped up", "top-up of", "top up of",
    "has recargado", "recargaste", "recarga de",
    "has ingresado", "ingresaste", "has depositado", "depositaste", "deposito de", "deposit of", "deposited",
    "ingreso", "reembolso", "devoluci", "devuelto", "refund", "abono de",
    // Integración ronda 1: los intereses que te paga el banco.
    "pago de intereses", "intereses abonados", "interest paid", "interest earned",
]
/// Palabras de ingreso de nómina: valen solo ENTERAS y fuera del nombre del comercio («Nominalia», «SalaryFinance» no son ingresos).
private let incomeWords: Set<String> = ["nomina", "salario", "salary", "payroll"]
private let genericPaymentStems = [
    "pagado", "pagaste", "gastaste", "enviaste", "transferiste",
    "pago en", "pago pendiente", "autorizacion pendiente",
    "bizum enviado", "transferencia enviada",
    "paid", "paid to ", "sent to ", "compra", "purchase of ", "cargo", "retirada", "retirado", "withdrawn", "withdrawal",
    "spent", "payment",
    // Integración ronda 1: «Pago a Ana 20,00 €». «Pago de» solo con la cifra justo detrás (ver `paymentOfAmount`).
    "pago a ",
]

/// Integración ronda 2 (N4): «pago de» seguido de la cifra («Pago de 20,00 € a Ana») es un pago. «Pago de Ana 20 €»
/// (un nombre delante de la cifra) no dice el sentido: va a revisar, como antes.
nonisolated(unsafe) private let paymentOfAmount = #/pago de\s*(?:€|eur)?\s*\d/#
/// «Added €50.00 to your account» / «Added 50,00 €» (recarga en inglés): solo con la cifra justo detrás para no confundir comercios.
nonisolated(unsafe) private let addedAmount = #/\badded\s*(?:€|eur)?\s*\d/#
/// «Sent €20.00 to Ana» / «Adeudo de 35,00 €» / «Cobro de 9,99 €»: solo con la cifra justo detrás.
nonisolated(unsafe) private let sentOrChargeAmount = #/\b(?:sent|(?:adeudo|cobro)\s+de)\s*(?:€|eur)?\s*\d/#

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
    if explicitPaymentStems.contains(where: { text.contains($0) }) || foldedWords(text).contains("cargado") { return .payment }
    if incomeStems.contains(where: { text.contains($0) }) || text.contains(addedAmount) { return .income }
    let hasIncomeWord = foldedWords(incomeScope ?? text).contains(where: { incomeWords.contains($0) })
    if hasIncomeWord, !incomeWordsLast { return .income }
    if let payOf = text.firstMatch(of: paymentOfAmount) {
        // «Pago de 1.500,00 € de nómina»: la nómina gana. Lo que va tras « en »/« at » es el comercio («… en Nomina Shop»).
        let rest = text[payOf.range.lowerBound...]
        let cut = [" en ", " at "].compactMap { rest.range(of: $0)?.lowerBound }.min() ?? rest.endIndex
        return foldedWords(String(rest[..<cut])).contains(where: { incomeWords.contains($0) }) ? .income : .payment
    }
    if genericPaymentStems.contains(where: { text.contains($0) }) || text.contains(sentOrChargeAmount) { return .payment }
    if hasIncomeWord { return .income }
    return nil
}

/// Lo que va delante del comercio en un texto plegado (se corta en el primer « en »/« at »): ahí se buscan las palabras
/// de ingreso de nómina.
private func incomeScope(of head: String) -> String {
    [" en ", " at "].compactMap { head.range(of: $0)?.lowerBound }.min().map { String(head[..<$0]) } ?? head
}

/// shortcut: reglas iguales para los tres bancos (`bank` no se usa aún); separar por banco solo si un aviso real lo exige.
public func parseNotification(bank: BankID, title: String?, subtitle: String?, body: String?) -> ParseResult {
    func split(_ s: String?) -> [String] {
        (s ?? "").split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }
    let titleLines = split(title)
    let titleCount = titleLines.count
    let lines = titleLines + split(subtitle) + split(body)
    let folded = lines.map(fold)

    let everything = folded.joined(separator: "\n")
    // Palabras enteras: "Barcode" no es un código y "confirmado" no es una petición de confirmar.
    let words = everything.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
    let security = foldedHasSecurityWording(everything)
    // Un rechazo, un código o una petición de aprobar nunca es un movimiento (regla 7). Ronda 5: una palabra de petición
    // solo cuenta dentro de un marco de petición (`requestLevel`); fuera de él el aviso se lee como si no estuviera.
    // - Marco de petición o rechazo (2): con palabras de seguridad queda sin leer; sin ellas se ignora, salvo la duda,
    //   que queda sin leer y nunca tirada: un verbo de «ya pasó» gobierna una cifra («Has pagado 12 € en Zara. Verifica
    //   tu saldo»), o un nombre gobierna una cifra en una frase sin rechazo ni petición y el rechazo o la petición va en
    //   otra frase del cuerpo. Bajo un título de petición sigue siendo una petición («Compra de 20 € en Amazon» bajo
    //   «Confirma tu compra»).
    // - Duda (1): un imperativo de petición en mitad de una frase («Tap to verify…») o un nombre de código que abre la
    //   frase sin ningún código en el aviso («Clave de Sol» puede ser un comercio). Con una cifra queda sin leer.
    let scanned: [String] = lines.map(scanLine)
    let anyCode = scanned.contains { line in promoPieces(line).contains(where: hasCodeNumber) }
    let levels: [Int] = zip(folded, scanned).map { f, s in foldedIsDeclined(f) ? 2 : requestLevel(s, anyCode: anyCode) }
    if levels.contains(where: { $0 > 0 }) {
        let hasAmount = everything.matches(of: wideAmountPattern).contains { (wideAmountCents(everything[$0.range]) ?? 0) != 0 }
        guard levels.contains(2) else {
            if hasAmount { return .unreadable }
            return security || hasUnambiguousHappenedPhrase(scanned, anyCode: anyCode) ? .noAmount : .ignore
        }
        if security { return hasAmount ? .unreadable : .noAmount }
        let bodyWording = levels[titleCount...].contains(2)
        for line in lines {
            for match in line.matches(of: amountPattern) {
                guard (parseAmountToCents(line[match.range]) ?? 0) != 0 else { continue }
                let context = amountContext(in: line, range: match.range)
                guard let governed = governing(context.head) else { continue }
                if governed.verb { return .unreadable }
                let sentence: String = context.rawHead + context.amount + context.rawTail
                if foldedIsDeclined(fold(sentence)) || requestLevel(scanLine(sentence), anyCode: anyCode) > 0 { continue }
                if bodyWording { return .unreadable }
            }
        }
        // Cierre (m-e): una petición no ignora un aviso que dice sin ambigüedad que algo ya pasó («Has recibido una
        // transferencia. Verifica el importe en la app»): queda sin leer, con cifra o, sin ella, para el banco. Un
        // rechazo sigue como siempre.
        if !folded.contains(where: foldedIsDeclined), hasUnambiguousHappenedPhrase(scanned, anyCode: anyCode) {
            return hasAmount ? .unreadable : .noAmount
        }
        return .ignore
    }
    // Un aviso corriente y limpio (sin publicidad, sin negación, sin anulación, sin palabras de seguridad y sin palabras
    // de un aviso que no es un movimiento hecho) se lee como siempre. Con cualquiera de esas señales solo se apunta una
    // cifra que pasa las reglas de `recordableAmount`; lo demás queda sin leer o, si es un anuncio claro, se ignora.
    let promo = foldedHasPromoSignal(everything)
    let cancelled = cancelStems.contains(where: { everything.contains($0) })
    // Ronda 5 (N4): con una palabra de futuro, de fallo o de información, nada se apunta.
    let blocked = isNotADoneMovement(scanned)
    let strict = blocked || promo || cancelled || security || foldedHasNegation(everything)
        || attemptStems.contains(where: { everything.contains($0) }) || hasLimitWording(scanned)
    let titleText: String = folded[..<titleCount].joined(separator: "\n")
    var sawAmount = false
    var zeroGoverned = false

    var payment: (index: Int, line: String, cents: Int, range: Range<String.Index>)?
    var strictKind: MovementKind?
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
        // "5,40 € (6,00 USD)" vale; "$5.00" o "5,00 USD" solos no se cuentan como euros.
        let foreign = containsForeignAmount(line)
        let found = firstMovementAmount(in: line, foreign: foreign, strict: strict, blocked: blocked,
                                        titleText: index >= titleCount ? titleText : "", sawAmount: &sawAmount,
                                        zeroGoverned: &zeroGoverned)
        if let found {
            payment = (index, line, found.cents, found.range)
            strictKind = found.kind
        } else if foreign {
            sawForeignAmount = true
        }
    }
    guard let pay = payment else {
        if sawForeignAmount { return .unreadable }
        // Sin importe (iOS pudo pasar solo el cuerpo): no es un movimiento, pero si dice que se movió dinero no se tira
        // (sin leer). Solo el saldo, una operación pendiente sin cifra o publicidad: se ignora.
        let onlyBalance = balance != nil && signCandidates.isEmpty
        if onlyBalance || everything.contains("operacion pendiente") { return .ignore }
        let counted: [String] = signCandidates.map { lines[$0] }
        if sawAmount || (strict && counted.contains(where: { !wideAmounts(in: fold($0)).isEmpty })) {
            // Integración ronda 4 (invariante 1): con una cifra, solo se ignoran el anuncio claro y la cifra de 0 gobernada.
            // Lo demás queda sin leer: una cifra fuera de una oferta, una frase de «ya pasó» o palabras de seguridad.
            if security { return .unreadable }
            // Una frase de «ya pasó» gobierna una cifra de 0 y no hay ninguna otra cifra (una verificación de tarjeta de
            // 0 €): no cambia el saldo, así que se ignora.
            if hasOnlyGovernedZero(counted) { return .ignore }
            if promo, isClearAdvertisement(counted) { return .ignore }
            return .unreadable
        }
        // Seguridad sin cifra: sin leer (sin cifra, para ese banco).
        if security { return .noAmount }
        // Sin cifra: un anuncio sin ninguna frase de «ya pasó» libre se ignora; lo demás, como siempre.
        if promo, !hasFreeMovementPhrase(lines.map(frameText).joined(separator: "\n")) { return .ignore }
        return foldedSaysMoneyMoved(everything) ? .noAmount : .ignore
    }

    // El signo sale de la línea del importe; si no dice nada, de las demás líneas que no son saldo.
    // El título solo cuenta si es la línea del importe. Con alguna señal en el aviso (`strict`), el sentido ya salió de
    // la frase de la cifra: «Te han regalado 10 €: úsalos en tu próxima compra» no es un pago por «compra».
    let others = signCandidates
        .filter { $0 != pay.index && $0 >= titleCount }
        .map { folded[$0] }
        .joined(separator: "\n")
    let beforeAmount = fold(String(pay.line[..<pay.range.lowerBound]))
    guard let kind = strictKind ?? sign(of: folded[pay.index], incomeScope: incomeScope(of: beforeAmount))
        ?? sign(of: others, incomeWordsLast: true) else { return .unreadable }
    // Ronda 5 (N4): con una palabra de sentido contrario («Pago con tarjeta de 20 € en Zara devuelto») nunca es un pago.
    if kind == .payment, hasReversedWording(scanned) { return .unreadable }

    // Un envío a alguien (en cualquier línea del aviso, sin contar el título) nunca es una compra en tienda.
    let bodyWords = foldedWords(lines[titleCount...].joined(separator: "\n"))
    let isTransfer = bodyWords.contains { word in
        notificationSendWords.contains(word) || word.hasPrefix("transfer")
    }

    var merchant: String?
    var isShop = false
    let after = String(pay.line[pay.range.upperBound...])
    let hit = [" at ", " en ", " a ", " de ", " to ", " from "]
        .compactMap { word in after.range(of: word, options: .caseInsensitive).map { (word, $0) } }
        .min { $0.1.lowerBound < $1.1.lowerBound }
    if let hit {
        var m = after[hit.1.upperBound...]
        if let stop = m.range(of: ". ") { m = m[..<stop.lowerBound] }
        // Integración ronda 2: tampoco sigue tras una raya, «!», «?», «;» o «…», ni en « y consigue…» (la oferta).
        if let stop = m.firstIndex(where: { $0 != ":" && sentenceBreaks.contains($0) }) { m = m[..<stop] }
        // Integración ronda 4: con alguna señal en el aviso, tampoco sigue en « y » + otra cifra («Zara y has
        // conseguido 2 €…»).
        if let offer = merchantOfferCut(m, amountEnds: strict) { m = m[..<offer] }
        let name = m.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ".")))
        merchant = name.isEmpty ? nil : name
        isShop = merchant != nil && kind == .payment && !isTransfer && (hit.0 == " en " || hit.0 == " at ")
    }
    if merchant == nil, let t = title?.trimmingCharacters(in: .whitespaces), !t.isEmpty, firstAmount(in: t) == nil,
       !isAppOrTimeLine(t) {
        merchant = t
        // Título de un pago con tarjeta ("Mercadona" + "Has pagado 12,50 €"): tienda solo si el directorio la conoce.
        // Un título puede ser una persona ("Aitziber Zubizarreta", «Max Schmidt»): de un título nunca se adivina una web.
        // Integración (m-N5) y unión con plan-1: el directorio ya no casa una persona con nombre de marca («Zara López»,
        // «Mango García»): un alias corto solo casa solo o con lo de una tienda detrás («ZARA», «ZARA.COM», «MANGO
        // OUTLET»). Por eso el título se mira como compra en tienda, sin pedir además una pista de tarjeta en el texto.
        isShop = kind == .payment && hit == nil && !isTransfer && merchantDomain(for: t, isShop: true) != nil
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

/// Frases con las que un aviso dice que alguien te ha mandado dinero («Lucía Prados te ha enviado dinero», «Alex sent you €20»).
private let senderPhrases = ["te ha enviado", "te ha mandado", "te ha transferido", "te ha hecho un bizum", "sent you", "paid you"]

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
    guard !rest.hasPrefix("dinero"), !rest.hasPrefix("money") else { return false }
    for article in ["un ", "una ", "el ", "la ", "tu ", "su ", "a ", "an ", "the ", "your "] where rest.hasPrefix(article) {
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

// MARK: - Publicidad, duda y seguridad (Integración ronda 4)
//
// Dos errores no se aceptan: apuntar un movimiento que no ocurrió (o con otra cifra) y tirar uno real sin rastro. Lo que
// se acepta es dejar más avisos sin leer. Por eso la salida segura es la de por defecto.
//
// Invariante 1 — solo se IGNORA:
//   a. el anuncio claro (`isClearAdvertisement`): ninguna frase de «ya pasó» libre (antes de la primera marca de su
//      trozo) y cada cifra dentro de una oferta (una marca DELANTE, en su frase); o sin cifra y sin palabras de seguridad;
//   b. un rechazo, un código o una petición de aprobar sin palabras de seguridad (y sin la duda de `parseNotification`);
//   c. lo que ya se ignoraba sin cifra y sin decir que se movió dinero.
//
// Invariante 2 — con alguna señal en el aviso (publicidad, negación, anulación, intento o seguridad) solo se APUNTA la
// cifra que pasa `recordableAmount`:
//   1. una frase de «ya pasó» la gobierna (`governing`): verbo o nombre, relleno corto y la cifra;
//   2. la cifra apuntada es esa (también con otra moneda en la línea);
//   3. ninguna marca delante en su frase, salvo una etiqueta antes de «:» al principio («Gana Fitness: pago de 25 €»);
//   4. ninguna marca detrás en su cláusula (hasta « y »/« and »), sin contar el nombre del comercio;
//   5. una frase ambigua («compra de», que se lee igual que un anuncio en imperativo) solo con comercio tras « en »/« at »
//      y sin ninguna marca en toda su frase;
//   6. ninguna negación, anulación ni intento en su frase (ni en el título);
//   7. no es un código ni una petición de aprobar;
//   8. la cifra no es 0. Si una frase de «ya pasó» gobierna una cifra de 0 y no hay otra cifra, el aviso se IGNORA.
// Si algo falla y hay una frase de «ya pasó» o una cifra fuera de una oferta, queda SIN LEER.
// Un aviso sin ninguna señal se lee como siempre.
//
// Ronda 5: una palabra de petición solo cuenta en un marco de petición (`requestLevel`); la mayúscula inicial solo dice
// qué es un nombre en texto con mayúsculas y minúsculas (`isMixedCase`); una etiqueta que es solo una marca no es un
// nombre (`labelHasNameWord`); con una palabra de un aviso que no es un movimiento hecho (futuro, fallo, información)
// nada se apunta (`isNotADoneMovement`), y con una de sentido contrario nunca es un pago (`hasReversedWording`).

/// Integración (iii): palabras que abren una frase de publicidad (imperativo o infinitivo).
private let promoSentenceOpeners: Set<String> = [
    "gana", "consigue", "descubre", "prueba", "invita", "activa", "haz", "recibe", "paga", "hacer",
    "earn", "get", "try", "discover", "invite",
    // Integración ronda 4.
    "obten",
]
/// Marcas de publicidad u oferta: palabras enteras en cualquier sitio de la frase (fuera del nombre del comercio).
private let promoWords: Set<String> = [
    "gana", "ganar", "ganas", "gane", "consigue", "conseguir", "consigues", "llevate", "haz", "activa", "invita",
    "invitando", "descubre", "aprovecha", "earn", "get", "win", "hasta", "cuando",
    // Integración ronda 3: ofertas que cambian lo que significa la cifra.
    "proxima", "proximo", "proximas", "proximos", "next", "cada", "every", "primera", "primer", "first", "cupon",
    "coupon", "voucher", "gift", "off",
    // Integración ronda 4.
    "oferta", "ofertas", "gratis", "invitar", "obten",
]
/// …y frases de oferta o condición en cualquier sitio de la frase.
private let promoPhrases = [
    "nueva forma", "ahora puedes", "te puede interesar", "sin comisiones", "now you can",
    "con cada", "en tu primera", "en tu primer ", "por cada", "when you", "for every", "up to",
    // Integración ronda 3.
    "o mas", "tus compras", "your purchases", "al mes", "per month", "/mes", "te devolvemos", "cashback del",
    "de descuento", "de regalo", "regal", "de vuelta", "te da ",
    // Integración ronda 4.
    "black friday",
]
/// Una condición («si», «if») solo es marca si su frase lleva un «%» («Si pagas con tarjeta, te devolvemos el 2 %»).
private let conditionalWords: Set<String> = ["si", "if"]
/// «desde 2,99 €», «from €5»: un precio, no un movimiento.
nonisolated(unsafe) private let offerFromAmount = #/(?:desde|from)\s*(?:€|eur)?\s*\d/#

/// Palabras de seguridad. Un aviso con ellas nunca es publicidad ni se ignora (queda sin leer), pero tampoco convierte en
/// pago un rechazo o un código. «no autorizad» vuelve a estar (ronda 4, m4): un aviso real tirado sin rastro es peor que
/// un anuncio en «por revisar».
private let securityPhrases = [
    "no reconoces", "no reconocid", "no has sido tu", "no fuiste tu", "no eres tu", "sospechos", "no autorizad",
    "if you don't recogni", "if you don\u{2019}t recogni", "if you do not recogni", "wasn't you", "wasn\u{2019}t you",
    "was not you", "suspicious", "unrecogni",
]

/// ¿Dice el aviso (ya plegado) algo de seguridad («Si no reconoces este pago…», «¿No has sido tú?», «pago sospechoso»)?
func foldedHasSecurityWording(_ folded: String) -> Bool {
    securityPhrases.contains { folded.contains($0) }
}

/// El texto plegado sin sus frases de seguridad: la negación de «si no reconoces este pago» no niega el pago de otra frase.
private func maskingSecurityWording(_ folded: String) -> String {
    var out = folded
    for phrase in securityPhrases { out = out.replacingOccurrences(of: phrase, with: " ") }
    return out
}

/// Palabras de negación (enteras). Con una en la frase de la cifra (o en el título) esa cifra no se apunta: «…no se ha
/// realizado», «…was not completed». También vale «n't» («couldn't», «wasn't»). En otra frase del aviso no bloquea
/// (ronda 5): un pie como «No se aplican comisiones» o «Not you?» no estropea un pago limpio.
private let negationWords: Set<String> = ["no", "not", "never", "nunca", "jamas", "unable", "cannot", "nor", "tampoco"]

private func foldedHasNegation(_ raw: String) -> Bool {
    let folded: String = raw.replacing(numberAbbreviationPattern, with: " ")
    if folded.contains("n't") || folded.contains("n\u{2019}t") { return true }
    return folded.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).contains { negationWords.contains(String($0)) }
}

/// Raíces de una anulación o una devolución del cargo (el saldo pudo cambiar): en la frase de la cifra (o en el título)
/// impiden apuntarla. «cancelad», «anulad», «revert», «reversed» y sus formas («cancelación», «anulación»). «Cancela tu
/// tarjeta» no cuenta (`foldedHasCancellation`).
private let cancelStems = ["cancel", "anul", "revert", "revers", "retroce"]
/// Raíces de un intento o un bloqueo: en la frase de la cifra (o en el título) impiden apuntarla. En otra frase no, porque
/// un aviso real de pago puede decir «…bloquea tu tarjeta».
private let attemptStems = ["bloque", "blocked", "intento", "attempt"]

/// «no. 1234», «no 1234»: una abreviatura de número, no una negación.
nonisolated(unsafe) private let numberAbbreviationPattern = #/\bno\.?\s*(?=\d)/#
/// «Cancela tu tarjeta», «cancel your card», «anular la tarjeta»: no anula el movimiento.
nonisolated(unsafe) private let cardCancelPattern = #/(?:cancel|anul)\w*\s+(?:tu|su|la|your|the)\s+(?:tarjeta|card)/#

/// ¿Dice el texto plegado que el movimiento se anuló o se devolvió el cargo?
private func foldedHasCancellation(_ folded: String) -> Bool {
    let text: String = folded.replacing(cardCancelPattern, with: " ")
    return cancelStems.contains(where: { text.contains($0) })
}

/// ¿Lleva la etiqueta (plegada, lo que va antes de «:») alguna palabra que es un NOMBRE? «gana fitness» y «get juice» sí.
/// Una palabra no es un nombre si es una marca de oferta, si empieza por la raíz de una («regalo», «regalos»,
/// «regalamos» por «regal»), si es el nombre de la app o si tiene una o dos letras. Las frases de oferta se quitan con
/// lo que lleven pegado detrás («black fridays»). «consigue», «oferta», «regalo» y «black fridays» son un encabezado de
/// oferta, y lo que sigue nunca se apunta (ronda 5, N2; cierre, I-4).
private func labelHasNameWord(_ label: String) -> Bool {
    var text = label
    var stems: [String] = []
    for phrase in promoPhrases {
        let trimmed = phrase.trimmingCharacters(in: .whitespaces)
        guard trimmed.contains(" ") else {
            if !trimmed.contains("/") { stems.append(trimmed) }
            continue
        }
        while let found = text.range(of: trimmed) {
            let end = text[found.upperBound...].firstIndex(where: { !$0.isLetter && !$0.isNumber }) ?? text.endIndex
            text.replaceSubrange(found.lowerBound..<end, with: " ")
        }
    }
    for word in text.split(whereSeparator: { !$0.isLetter && !$0.isNumber }) {
        let w = String(word)
        if w.count <= 2 || appNameWords.contains(w) { continue }
        if promoWords.contains(where: { w.hasPrefix($0) }) || promoSentenceOpeners.contains(where: { w.hasPrefix($0) })
            || stems.contains(where: { w.hasPrefix($0) }) { continue }
        return true
    }
    return false
}

/// Frases fuertes de un movimiento ya hecho. En el aviso, si van antes de la primera marca de su trozo, impiden darlo
/// por anuncio.
private let strongMovementPhrases = [
    "has recibido", "te ha enviado", "te han", "has pagado", "has enviado", "has gastado", "has transferido", "has retirado",
    "has anadido", "anadiste", "you added", "topped up", "has recargado", "recarga de", "has ingresado", "ingresaste",
    "has depositado", "deposito de", "deposit of", "deposited",
    "realizad", "recibid", "abonad", "cargad",
    "received", "paid you", "sent you", "you paid", "you sent", "you spent",
    "pago con tarjeta", "enviad", "pagad", "cobrad", "retirad", "spent",
    "recibo de", "cargado", "recibida", "recibiste", "bizum de", "ingreso", "reembolso", "devoluci", "devuelto", "refund",
    "abono de", "pago de intereses", "intereses abonados", "interest paid", "interest earned",
    // Integración ronda 3.
    "tu pago de", "pagado", "paid", "payment of", "card payment of", "compra con tarjeta de",
]
/// Auxiliares del pasado («has ganado», «te hemos regalado»): también cuentan como frase de «ya pasó» para no ignorar.
private let happenedAuxiliaries: Set<String> = ["has", "han", "hemos"]
/// Palabras de condición: justo delante de un verbo de «ya pasó» lo convierten en parte de una oferta («when you have
/// spent €50», «si has gastado 50 €»).
private let conditionWords: Set<String> = ["when", "whenever", "once", "after", "if", "cuando", "si", "tras", "despues"]
/// «pago de 20 €», «compra de 30 €» (la cifra justo detrás).
nonisolated(unsafe) private let movementOfAmount = #/(?:pago|compra) de\s*(?:€|eur)?\s*\d/#

/// Verbos de «ya pasó» que gobiernan la cifra que llevan detrás («Has pagado 12 €», «Bizum recibido: 20 €»).
private let governingVerbs: Set<String> = [
    "pagado", "pagaste", "paid", "spent", "gastado", "gastaste", "enviado", "enviaste", "sent", "cargado", "cobrado",
    "retirado", "realizado", "realizada", "recibido", "recibida", "recibiste", "received", "devuelto", "abonado", "abonada",
    "abonados", "ingresado", "ingresaste", "transferido", "transferiste", "mandado", "refunded", "charged", "withdrawn",
    "anadido", "anadiste", "added", "recargado", "recargaste", "depositado", "depositaste", "deposited",
]
/// Nombres que gobiernan la cifra que llevan detrás («Pago de 20 €», «Reembolso de 12,50 €», «Payment of €9.99»).
private let governingNouns: Set<String> = [
    "pago", "payment", "compra", "purchase", "reembolso", "devolucion", "refund", "ingreso", "abono", "retirada", "cargo",
    "adeudo", "cobro", "withdrawal", "deposito",
]
/// Los nombres AMBIGUOS: «compra» es también el imperativo de «comprar» y «purchase» es también un verbo, así que
/// «Compra de 30 € y gana 5 €» se lee igual que un anuncio. «pago» y «payment» no lo son (el imperativo es «paga»/«pay»).
private let ambiguousNouns: Set<String> = ["compra", "purchase"]
/// Relleno que puede ir entre la frase de «ya pasó» y la cifra («un pago de», «con tu tarjeta», «a payment of»).
private let governingFillers: Set<String> = [
    "un", "una", "el", "la", "de", "del", "of", "a", "an", "the", "por", "for", "con", "with", "tu", "your", "you",
    "tarjeta", "card", "pendiente", "pending", "intereses", "importe", "total", "bizum", "transferencia", "transfer",
]
/// Auxiliares y pronombres que van delante del verbo y son parte de su frase («has pagado», «te ha enviado», «you paid»).
private let governingAuxiliaries: Set<String> = [
    "has", "ha", "han", "he", "hemos", "te", "se", "nos", "le", "you", "ve", "have", "we", "tu", "your",
]
/// Lo único que puede haber, además de palabras, entre la frase de «ya pasó» y la cifra.
private let governingSeparators: Set<Character> = [" ", "\u{00A0}", ":", "·", "+", "-", "−", "("]

/// Tras estas palabras va el comercio o el destinatario…
private let payeeLeads = [" en ", " at ", " a ", " to "]
/// …y tras estas, quien paga un ingreso, solo si lo siguiente empieza por mayúscula o cifra («de Win Ltd», no «de regalo»).
private let incomePayeeLeads = [" de ", " from "]
/// Determinantes: «10 € en tu próxima compra» no es una cifra en un comercio.
private let determinerWords: Set<String> = [
    "tu", "tus", "su", "sus", "your", "the", "el", "la", "los", "las", "un", "una", "unos", "unas", "cada", "every",
    "todas", "todos", "mi", "mis", "more", "mas",
]
/// Donde acaba el comercio.
private let payeeStops: Set<Character> = [",", ".", ";", ":", "!", "?", "—", "–", "…", "(", ")", "\n"]

/// Signos que cortan un trozo (el punto solo si va seguido de un espacio: «12.50» no corta), también las rayas.
private let sentenceBreaks: Set<Character> = ["!", "?", "¡", "¿", ";", ":", "…", "—", "–"]
/// Signos que cortan la FRASE de una cifra. «:» y «!» no: «Consigue: 10 €» y «¡Aprovecha! 10 €» son una sola oferta.
private let sentenceCuts: Set<Character> = ["?", "¿", ";", "…", "—", "–"]

/// Abreviaturas de «número»: tras ellas, un «. » seguido de una cifra no corta la frase («card no. 1234»).
private let numberAbbreviations: Set<String> = ["no", "n", "num", "nr"]

/// Los «. » de un texto que cortan frase.
private func sentenceDots(_ text: String) -> [Range<String.Index>] {
    var dots: [Range<String.Index>] = []
    var from = text.startIndex
    while let dot = text.range(of: ". ", range: from..<text.endIndex) {
        from = dot.upperBound
        let before = fold(String(text[..<dot.lowerBound])).split(whereSeparator: { !$0.isLetter && !$0.isNumber }).last
        let next = text[dot.upperBound...].first
        if let before, numberAbbreviations.contains(String(before)), let next, next.isNumber { continue }
        dots.append(dot)
    }
    return dots
}

/// Dónde empieza la última frase de `text` (lo que va delante de una cifra).
private func sentenceStart(_ text: String) -> String.Index {
    var start = text.startIndex
    if let i = text.lastIndex(where: { $0.isNewline || sentenceCuts.contains($0) }) { start = text.index(after: i) }
    if let dot = sentenceDots(text).last, dot.upperBound > start { start = dot.upperBound }
    return start
}

/// Dónde acaba la primera frase de `text` (lo que va detrás de una cifra).
private func sentenceEnd(_ text: String) -> String.Index {
    var end = text.endIndex
    if let i = text.firstIndex(where: { $0.isNewline || sentenceCuts.contains($0) }) { end = i }
    if let dot = sentenceDots(text).first, dot.lowerBound < end { end = dot.lowerBound }
    return end
}

/// ¿Lleva la línea mayúsculas Y minúsculas? Solo entonces la mayúscula inicial dice qué es un nombre (ronda 5): en una
/// línea toda en mayúsculas o toda en minúsculas no dice nada.
private func isMixedCase(_ line: String) -> Bool {
    line.contains(where: { $0.isLowercase }) && line.contains(where: { $0.isUppercase })
}

/// Los rangos de las palabras (letras y cifras seguidas) de un texto.
private func wordRanges(_ text: String) -> [Range<String.Index>] {
    var ranges: [Range<String.Index>] = []
    var index = text.startIndex
    while index < text.endIndex {
        guard text[index].isLetter || text[index].isNumber else {
            index = text.index(after: index)
            continue
        }
        let end = text[index...].firstIndex(where: { !$0.isLetter && !$0.isNumber }) ?? text.endIndex
        ranges.append(index..<end)
        index = end
    }
    return ranges
}

/// Dónde empieza la primera marca de publicidad del texto (plegado), o nil.
private func promoOffset(_ text: String) -> String.Index? {
    var found: [String.Index] = []
    let hasPercent = text.contains("%")
    for range in wordRanges(text) {
        let word = String(text[range])
        if promoWords.contains(word) || (hasPercent && conditionalWords.contains(word)) {
            found.append(range.lowerBound)
            break
        }
    }
    for phrase in promoPhrases {
        if let r = text.range(of: phrase) { found.append(r.lowerBound) }
    }
    if let m = text.firstMatch(of: offerFromAmount) { found.append(m.range.lowerBound) }
    if opensWithPromo(Substring(text)) { found.append(text.startIndex) }
    return found.min()
}

/// La primera palabra de un texto plegado, sin contar el nombre de la app delante.
private func firstWordAfterAppName(_ sentence: Substring) -> String? {
    var words = sentence.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
    while let first = words.first, appNamePrefixes.contains(first) || first == "republic" || first == "trade" {
        words.removeFirst()
    }
    return words.first
}

/// La frase empieza por una palabra de publicidad («Gana…», «Invita…»), sin contar el nombre de la app delante.
private func opensWithPromo(_ sentence: Substring) -> Bool {
    firstWordAfterAppName(sentence).map { promoSentenceOpeners.contains($0) } ?? false
}

/// Los trozos de un texto plegado: cortados por saltos de línea, `sentenceBreaks` y «. ».
private func promoPieces(_ folded: String) -> [String] {
    var parts: [String] = []
    var current = ""
    let chars = Array(folded)
    for (i, c) in chars.enumerated() {
        if c.isNewline || sentenceBreaks.contains(c) {
            parts.append(current)
            current = ""
        } else if c == ".", i + 1 < chars.count, chars[i + 1] == " " {
            parts.append(current)
            current = ""
        } else {
            current.append(c)
        }
    }
    parts.append(current)
    return parts.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
}

/// ¿Hay publicidad u oferta en el aviso (plegado)? Sin ella (y sin negación, anulación ni seguridad) se lee como siempre.
private func foldedHasPromoSignal(_ folded: String) -> Bool {
    if folded.contains(#/%\s*tae/#) { return true }
    return promoPieces(folded).contains { promoOffset($0) != nil }
}

/// La línea plegada con las palabras de oferta que son parte de un NOMBRE tapadas: una palabra de oferta seguida de una
/// palabra con mayúscula inicial («Gana Fitness», «Get Juice», «Oferta Total»). Solo se usa para decidir qué se IGNORA:
/// «Get Juice €4.50» no es una cifra dentro de una oferta, así que no se tira.
private func frameText(_ line: String) -> String {
    let ranges = wordRanges(line)
    let mixed = isMixedCase(line)
    var out = ""
    var position = line.startIndex
    for (k, range) in ranges.enumerated() {
        out.append(contentsOf: line[position..<range.lowerBound])
        position = range.upperBound
        var named = false
        if k + 1 < ranges.count {
            let next = ranges[k + 1]
            let gap = line[range.upperBound..<next.lowerBound]
            named = gap.allSatisfy({ $0 == " " || $0 == "\u{00A0}" }) && (mixed ? line[next.lowerBound].isUppercase : line[next.lowerBound].isLetter)
        }
        let word = fold(String(line[range]))
        if named, promoWords.contains(word) || promoSentenceOpeners.contains(word) {
            out.append("_")
        } else {
            out.append(contentsOf: line[range])
        }
    }
    out.append(contentsOf: line[position...])
    return fold(out)
}

/// ¿Dice algún trozo (de un texto pasado por `frameText`) que el dinero ya se movió ANTES de su primera marca?
private func hasFreeMovementPhrase(_ framed: String) -> Bool {
    for piece in promoPieces(framed) {
        let part: String = promoOffset(piece).map { String(piece[..<$0]) } ?? piece
        if strongMovementPhrases.contains(where: { part.contains($0) }) || part.contains(movementOfAmount) { return true }
        if foldedSaysMoneyMoved(part) { return true }
        if part.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).contains(where: { happenedAuxiliaries.contains(String($0)) }) {
            return true
        }
    }
    return false
}

/// Las cifras de una línea plegada (con el patrón que también lee «eur»), sin las tasas («2,25 %»).
private func wideAmounts(in folded: String) -> [Range<String.Index>] {
    var ranges: [Range<String.Index>] = []
    for match in folded.matches(of: wideAmountPattern) {
        guard wideAmountCents(folded[match.range]) != nil else { continue }
        if folded[match.range.upperBound...].trimmingCharacters(in: .whitespaces).hasPrefix("%") { continue }
        ranges.append(match.range)
    }
    return ranges
}

/// ¿Hay una «cifra en comercio» («€12.50 at Tesco», «12,50 € en Zara»)? Nunca se ignora.
private func foldedHasAmountAtShop(_ folded: String) -> Bool {
    folded.matches(of: wideAmountPattern).contains { match in
        let after = folded[match.range.upperBound...].drop(while: { $0 == " " || $0 == "\u{00A0}" })
        guard after.hasPrefix("en ") || after.hasPrefix("at ") else { return false }
        let rest = after.dropFirst(3).drop(while: { $0 == " " })
        guard let first = rest.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).first,
              rest.first.map({ $0.isLetter || $0.isNumber }) ?? false else { return false }
        return !determinerWords.contains(String(first))
    }
}

/// Invariante 1a: ¿es claramente un anuncio? Hay marca u oferta, ninguna palabra de seguridad, ninguna frase de «ya pasó»
/// libre, ningún verbo de «ya pasó» que gobierne una cifra, ninguna «cifra en comercio» y cada cifra va dentro de una
/// oferta (una marca delante, en su frase).
/// `lines`: las líneas del aviso, sin plegar.
func isClearAdvertisement(_ lines: [String]) -> Bool {
    let plain: [String] = lines.map(fold)
    let joined: String = plain.joined(separator: "\n")
    guard foldedHasPromoSignal(joined), !foldedHasSecurityWording(joined) else { return false }
    let framed: [String] = lines.map(frameText)
    if hasFreeMovementPhrase(framed.joined(separator: "\n")) { return false }
    for line in lines {
        // Un verbo de «ya pasó» que gobierna una cifra («… y has pagado 12,50 €») nunca se ignora, vaya donde vaya,
        // salvo justo tras una condición («Earn €5 when you have spent €50»).
        for match in line.matches(of: wideAmountPattern) {
            guard wideAmountCents(line[match.range]) != nil else { continue }
            let head: String = amountContext(in: line, range: match.range).head
            guard let governed = governing(head), governed.verb else { continue }
            let before = head[..<governed.start].split(whereSeparator: { !$0.isLetter && !$0.isNumber }).suffix(3)
            if !before.contains(where: { conditionWords.contains(String($0)) }) { return false }
        }
    }
    for (p, f) in zip(plain, framed) {
        if foldedHasAmountAtShop(p) { return false }
        for range in wideAmounts(in: f) {
            let before = String(f[..<range.lowerBound])
            if promoOffset(String(before[sentenceStart(before)...])) == nil { return false }
        }
    }
    return true
}

/// Una cifra de una línea con su frase: lo de delante desde el corte anterior y lo de detrás hasta el siguiente.
private struct AmountContext {
    /// true si la frase de la cifra empieza donde empieza la línea.
    let startsLine: Bool
    /// Lo de delante, en su frase (sin plegar).
    let rawHead: String
    /// Lo de delante plegado y sin los importes en otra moneda («Has pagado 4,50 £ (5,20 €)»).
    let head: String
    /// Lo de detrás hasta el fin de la frase (sin plegar).
    let rawTail: String
    /// Lo de detrás hasta « y »/« and » (sin plegar): la cláusula de la cifra.
    let clause: String
    /// Lo que sigue a la cláusula en la frase (sin plegar).
    let rest: String
    /// La cifra, tal cual.
    let amount: String
}

private func amountContext(in line: String, range: Range<String.Index>) -> AmountContext {
    let before = String(line[..<range.lowerBound])
    let after = String(line[range.upperBound...])
    let start = sentenceStart(before)
    let rawHead = String(before[start...])
    let rawTail = String(after[..<sentenceEnd(after)])
    var clauseEnd = rawTail.endIndex
    for joint in [" y ", " and "] {
        if let r = rawTail.range(of: joint, options: .caseInsensitive), r.lowerBound < clauseEnd { clauseEnd = r.lowerBound }
    }
    let head: String = fold(rawHead.replacing(foreignAmountPattern, with: ""))
    return AmountContext(startsLine: start == before.startIndex, rawHead: rawHead, head: head, rawTail: rawTail,
                         clause: String(rawTail[..<clauseEnd]), rest: String(rawTail[clauseEnd...]),
                         amount: String(line[range]))
}

/// La frase de «ya pasó» que gobierna una cifra: dónde empieza en `head`, si es ambigua y si es un verbo.
private struct Governing {
    let start: String.Index
    let ambiguous: Bool
    let verb: Bool
}

/// Regla 1: ¿gobierna una frase de «ya pasó» la cifra que sigue a `head` (lo de delante en su frase, plegado)? Desde la
/// cifra hacia atrás solo puede haber relleno corto y, al final, un verbo («has pagado», «recibido:») o un nombre
/// («pago de», «compra con tarjeta de»). «Has recibido una oferta: 10 €» no: «oferta» no es relleno.
private func governing(_ head: String) -> Governing? {
    let ranges = wordRanges(head)
    func onlySeparators(_ from: String.Index, _ to: String.Index) -> Bool {
        head[from..<to].allSatisfy { governingSeparators.contains($0) }
    }
    var end = head.endIndex
    var position = ranges.count - 1
    var fillers = 0
    var sawNoun = false
    var ambiguous = false
    while position >= 0 {
        let range = ranges[position]
        let word = String(head[range])
        guard onlySeparators(range.upperBound, end) else { break }
        if governingVerbs.contains(word) {
            var start = range.lowerBound
            var previous = position - 1
            while previous >= 0, governingAuxiliaries.contains(String(head[ranges[previous]])),
                  onlySeparators(ranges[previous].upperBound, start) {
                start = ranges[previous].lowerBound
                previous -= 1
            }
            return Governing(start: start, ambiguous: false, verb: true)
        }
        let isNoun = governingNouns.contains(word)
        guard isNoun || governingFillers.contains(word), fillers < 6 else { break }
        if isNoun {
            sawNoun = true
            if ambiguousNouns.contains(word) { ambiguous = true }
        }
        fillers += 1
        end = range.lowerBound
        position -= 1
    }
    return sawNoun ? Governing(start: end, ambiguous: ambiguous, verb: false) : nil
}

/// El comercio o destinatario de una cláusula (sin plegar): dónde empieza su enlace, dónde su nombre y dónde acaba.
private struct NoticePayee {
    let leadStart: String.Index
    let nameStart: String.Index
    let end: String.Index
    /// true si va tras « en »/« at » (una tienda).
    let shop: Bool
}

/// Regla 3 (i): lo que va tras « en »/« at »/« a »/« to » después de la cifra es el comercio o el destinatario, también
/// si empieza por un artículo («en La Primera Taberna»). Para quien paga un ingreso vale « de »/« from » si lo siguiente
/// empieza por mayúscula o cifra («de Win Ltd») y la línea no va toda en mayúsculas.
private func payee(in clause: String, line: String) -> NoticePayee? {
    var best: (range: Range<String.Index>, shop: Bool)?
    for lead in payeeLeads {
        guard let r = clause.range(of: lead, options: .caseInsensitive) else { continue }
        if let current = best, current.range.lowerBound <= r.lowerBound { continue }
        best = (r, lead == " en " || lead == " at ")
    }
    let mixed = isMixedCase(line)
    for lead in incomePayeeLeads {
        guard mixed, let r = clause.range(of: lead, options: .caseInsensitive),
              let next = clause[r.upperBound...].first, next.isUppercase || next.isNumber else { continue }
        if let current = best, current.range.lowerBound <= r.lowerBound { continue }
        best = (r, false)
    }
    guard let found = best else { return nil }
    let end = clause[found.range.upperBound...].firstIndex(where: { payeeStops.contains($0) }) ?? clause.endIndex
    return NoticePayee(leadStart: found.range.lowerBound, nameStart: found.range.upperBound, end: end, shop: found.shop)
}

/// Las palabras de un comercio que NO son su nombre. En texto con mayúsculas y minúsculas, las que van en minúscula
/// («Zara con cada compra» → «con cada compra»): el nombre (mayúscula inicial o cifra: «Gana Fitness», «100 Montaditos»)
/// nunca cuenta como marca ni como petición. En una línea toda en mayúsculas o toda en minúsculas la mayúscula no dice
/// nada, así que todo el tramo es el comercio (ronda 5): «PAGO CON TARJETA DE 12,50 EUR EN PIN UP» es un pago.
private func visiblePayeeWords(_ text: Substring, line: String) -> String {
    guard isMixedCase(line) else { return "" }
    return text.split(whereSeparator: { $0.isWhitespace })
        .filter { $0.first?.isLowercase ?? false }
        .joined(separator: " ")
}

/// La cláusula de una cifra sin el nombre de su comercio, y el comercio (si lo hay).
private func hidingPayeeName(_ clause: String, line: String) -> (text: String, payee: NoticePayee?) {
    guard let p = payee(in: clause, line: line) else { return (clause, nil) }
    let kept = visiblePayeeWords(clause[p.nameStart..<p.end], line: line)
    let text: String = String(clause[..<p.nameStart]) + kept + String(clause[p.end...])
    return (text, p)
}

/// Invariante 2, reglas 1 a 6: ¿se puede apuntar esta cifra de la línea? nil si no; si sí, el texto plegado del que sale
/// el sentido (`text`) y lo de delante (`head`, para las palabras de nómina). `titleText`: el título plegado, si la línea
/// no es del título.
private func recordableAmount(in line: String, range: Range<String.Index>, titleText: String) -> (text: String, head: String)? {
    let context = amountContext(in: line, range: range)
    // 1. Una frase de «ya pasó» gobierna la cifra.
    guard let governed = governing(context.head) else { return nil }
    // 3. Ninguna marca delante. Una etiqueta antes de «:» al principio de la línea, sin cifra y con alguna palabra que no
    //    sea una marca, es un nombre y no cuenta si lo que sigue es la frase que gobierna («Gana Fitness: pago de
    //    25,00 €»). Una etiqueta que es solo una marca («Consigue:», «Oferta:») es un encabezado de oferta y sí cuenta.
    var pre = String(context.head[..<governed.start])
    let isLabel = context.startsLine && pre.trimmingCharacters(in: .whitespaces).hasSuffix(":")
        && !pre.contains(wideAmountPattern) && labelHasNameWord(pre)
    if isLabel { pre = "" }
    if promoOffset(pre) != nil { return nil }
    // 4. Ninguna marca detrás en su cláusula, sin contar el nombre del comercio.
    let hidden = hidingPayeeName(context.clause, line: line)
    let region: String = fold(hidden.text)
    if promoOffset(region) != nil { return nil }
    // 5. Una frase ambigua solo con comercio y sin ninguna marca en toda la frase, tampoco tras « y ».
    if governed.ambiguous {
        guard let shop = hidden.payee, shop.shop else { return nil }
        let whole: String = pre + " 0 " + region + " " + fold(context.rest)
        if promoOffset(whole) != nil { return nil }
    }
    // 6. Ninguna negación, anulación ni intento en su frase ni en el título. En el título, la negación de una frase de
    //    seguridad («¿No has sido tú?») no cuenta.
    let sentence: String = fold(context.rawHead + " " + context.amount + " " + context.rawTail)
    if foldedHasNegation(sentence) || foldedHasNegation(maskingSecurityWording(titleText)) { return nil }
    if foldedHasCancellation(sentence) || foldedHasCancellation(titleText) { return nil }
    if attemptStems.contains(where: { sentence.contains($0) || titleText.contains($0) }) { return nil }
    // Cierre (punto 6): «límite» / «limit» en su frase (fuera del nombre del comercio) o en el título.
    let limitScope: String = fold(context.rawHead) + " " + region + " " + fold(context.rest) + " " + titleText
    if limitScope.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).contains(where: { limitWords.contains(String($0)) }) {
        return nil
    }
    // El sentido sale de la frase que gobierna, la cifra y lo que va antes del comercio: el nombre del comercio no cuenta.
    let shown: String = isLabel ? String(context.head[governed.start...]) : context.head
    let beforePayee: String = hidden.payee.map { String(context.clause[..<$0.leadStart]) } ?? context.clause
    let text: String = shown + fold(context.amount) + fold(beforePayee)
    return (text, shown)
}

/// La línea (o la frase), sin plegar y sin el nombre del comercio que sigue a una cifra gobernada: ahí se buscan las
/// peticiones y las palabras de un aviso que no es un movimiento hecho. «Has pagado 12 € en Code Café» no lleva ninguna;
/// «Pago de 20 € en Amazon pendiente de verificar» sí (va en minúscula tras el comercio).
private func scanLine(_ text: String) -> String {
    var out = ""
    var position = text.startIndex
    for match in text.matches(of: wideAmountPattern) {
        let range = match.range
        guard range.lowerBound >= position else { continue }
        let context = amountContext(in: text, range: range)
        guard governing(context.head) != nil, let p = payee(in: context.clause, line: text) else { continue }
        let clause = context.clause
        let nameStart = text.index(range.upperBound, offsetBy: clause.distance(from: clause.startIndex, to: p.nameStart))
        let nameEnd = text.index(range.upperBound, offsetBy: clause.distance(from: clause.startIndex, to: p.end))
        out.append(contentsOf: text[position..<nameStart])
        out.append(visiblePayeeWords(text[nameStart..<nameEnd], line: text))
        position = nameEnd
    }
    out.append(contentsOf: text[position...])
    return out
}

private func isCodeWord(_ word: String) -> Bool {
    codeNouns.contains(word) || word.hasPrefix("verif")
}

/// ¿Lleva el trozo (sin plegar) un número con pinta de código? De 4 a 8 cifras, sin moneda ni decimales, que no es parte
/// de un importe ni el final de una tarjeta («••1234», «tarjeta 1234», «card no. 1234», «terminada en 1234»).
private func hasCodeNumber(_ piece: String) -> Bool {
    !codeNumberSpans(piece).isEmpty
}

/// Dónde están (en caracteres del trozo) los números con pinta de código de `hasCodeNumber`: la misma regla, para poder
/// taparlos (C-5). Cada importe se sustituye por tantos espacios como caracteres tenía, así las posiciones no se mueven.
private func codeNumberSpans(_ piece: String) -> [Range<Int>] {
    let bare: String = piece.replacing(wideAmountPattern) { String(repeating: " ", count: piece[$0.range].count) }
    let chars = Array(bare)
    var spans: [Range<Int>] = []
    var index = 0
    while index < chars.count {
        guard chars[index].isASCII, chars[index].isNumber else {
            index += 1
            continue
        }
        var end = index
        while end < chars.count, chars[end].isASCII, chars[end].isNumber { end += 1 }
        let start = index
        // Código agrupado en dos bloques de 3 cifras («482 913», «482-913»), sin un tercer bloque pegado (teléfonos).
        if end - start == 3,
           end + 3 < chars.count,
           (chars[end] == " " || chars[end] == "\u{00A0}" || chars[end] == "-"),
           chars[end + 1].isASCII, chars[end + 1].isNumber,
           chars[end + 2].isASCII, chars[end + 2].isNumber,
           chars[end + 3].isASCII, chars[end + 3].isNumber,
           (end + 4 == chars.count || !chars[end + 4].isNumber),
           !(end + 5 < chars.count && (chars[end + 4] == " " || chars[end + 4] == "\u{00A0}" || chars[end + 4] == "-") && chars[end + 5].isNumber),
           !(start >= 2 && (chars[start - 1] == " " || chars[start - 1] == "\u{00A0}" || chars[start - 1] == "-") && chars[start - 2].isNumber) {
            end += 4
        }
        index = end
        let digitCount = chars[start..<end].filter(\.isNumber).count
        guard (4...8).contains(digitCount) else { continue }
        // Ni decimales ni miles: nada de «.»/«,» pegado delante, ni detrás seguido de otra cifra.
        if start > 0, chars[start - 1] == "." || chars[start - 1] == "," { continue }
        if end + 1 < chars.count, chars[end] == "." || chars[end] == ",", chars[end + 1].isNumber { continue }
        // Cierre (m-d): ni parte de una fecha o de una hora («01/12/2026», «12:3045»).
        let dateMarks: Set<Character> = ["/", "-", ":"]
        if start >= 2, dateMarks.contains(chars[start - 1]), chars[start - 2].isNumber { continue }
        if end + 1 < chars.count, dateMarks.contains(chars[end]), chars[end + 1].isNumber { continue }
        var before = start
        while before > 0, chars[before - 1] == " " || chars[before - 1] == "\u{00A0}" { before -= 1 }
        if before > 0, cardEndingMarks.contains(chars[before - 1]) { continue }
        let previous = fold(String(chars[..<before])).split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        if let last = previous.last {
            if cardEndingWords.contains(last) { continue }
            if previous.count >= 2, last == "en" || last == "in",
               ["terminada", "acabada", "ending"].contains(previous[previous.count - 2]) { continue }
        }
        spans.append(start..<end)
    }
    return spans
}

/// C-5: el texto de un aviso antes de guardarlo, con las cifras de cada código de un solo uso tapadas por
/// `verificationCodeMask`. Solo si el aviso nombra un código («código», «clave», «PIN», «OTP», «verificación»…, la misma
/// lista que `isCodeWord`) y solo los números que `hasCodeNumber` toma por código: ni los importes, ni el final de una
/// tarjeta, ni las fechas u horas se tocan. Los trozos se cortan como en `promoPieces`, conservando los separadores.
func maskingVerificationCodes(_ text: String) -> String {
    let words = fold(text).split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
    guard words.contains(where: isCodeWord) else { return text }
    let chars = Array(text)
    var out = ""
    var pieceStart = 0
    var pendingCodeInNextPiece = false
    func flush(_ end: Int) {
        guard pieceStart < end else { return }
        let piece = String(chars[pieceStart..<end])
        let pieceWords = fold(piece).split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        let hasWord = pieceWords.contains(where: isCodeWord)
        let shouldMask = hasWord || pendingCodeInNextPiece
        guard shouldMask else {
            out.append(piece)
            return
        }
        let spans = codeNumberSpans(piece)
        if spans.isEmpty {
            out.append(piece)
            if hasWord {
                pendingCodeInNextPiece = true
            } else if !piece.trimmingCharacters(in: .whitespaces).isEmpty {
                pendingCodeInNextPiece = false
            }
        } else {
            let pieceChars = Array(piece)
            var position = 0
            for span in spans {
                out.append(contentsOf: pieceChars[position..<span.lowerBound])
                out.append(verificationCodeMask)
                position = span.upperBound
            }
            out.append(contentsOf: pieceChars[position...])
            pendingCodeInNextPiece = false
        }
    }
    for (i, c) in chars.enumerated() {
        let breaks = c.isNewline || sentenceBreaks.contains(c) || (c == "." && i + 1 < chars.count && chars[i + 1] == " ")
        guard breaks else { continue }
        flush(i)
        out.append(c)
        pieceStart = i + 1
    }
    flush(chars.count)
    return out
}

/// «3D Secure:» como etiqueta, en cualquier sitio de la línea plegada.
nonisolated(unsafe) private let secureLabelPattern = #/(?:3-?d secure|3ds)\s*:/#

/// Regla 7 (ronda 5): ¿es la línea (pasada por `scanLine`, sin plegar) una petición de código o de aprobación?
/// 0 = no; 1 = duda; 2 = sí. `anyCode`: hay un número con pinta de código en algún sitio del aviso.
/// Es una petición (2) si:
/// - lleva «pendiente de aprobar/confirmar/autorizar/verificar» (`ignoredPhrases`) o la etiqueta «3D Secure:»;
/// - una frase EMPIEZA por un imperativo de petición («Confirma tu compra», «Verify your payment») que no va seguido de
///   un nombre con mayúscula («Verify Ltd» es un comercio; «Confirm Payment» sigue siendo una petición);
/// - una frase empieza por «usa/use/introduce/enter» y lleva un código o una palabra de código;
/// - una frase empieza por un nombre de código («Tu código…», «PIN:») y el aviso trae un código;
/// - un número con pinta de código va en la misma frase que una palabra de código.
/// Es una duda (1) si un nombre de código abre una frase pero el aviso no trae ningún código («Clave de Sol»), si un
/// imperativo de petición va en mitad de una frase («Tap to verify…») o si, en una línea sin mayúsculas y minúsculas
/// mezcladas, no se sabe si lo que sigue al imperativo es un nombre.
/// En texto con mayúsculas y minúsculas, un nombre de código con mayúscula inicial que no abre su frase es parte de un
/// nombre («Compra con tarjeta en PIN UP…») y no cuenta. Un imperativo de petición en mitad de la frase es siempre una
/// duda, lleve o no mayúscula (cierre, I-1).
private func requestLevel(_ line: String, anyCode: Bool) -> Int {
    let foldedLine = fold(line)
    if ignoredPhrases.contains(where: { foldedLine.contains($0) }) { return 2 }
    if foldedLine.contains(secureLabelPattern) { return 2 }
    let mixed = isMixedCase(line)
    var level = 0
    for piece in promoPieces(line) {
        let start = fold(piece).drop(while: { $0.isWhitespace })
        if start.hasPrefix("3d secure") || start.hasPrefix("3-d secure") || start.hasPrefix("3ds") { return 2 }
        let tokens: [String] = wordRanges(piece).map { String(piece[$0]) }
        let words: [String] = tokens.map(fold)
        var first = 0
        while first < words.count, appNameWords.contains(words[first]) { first += 1 }
        func isCapitalised(_ k: Int) -> Bool { tokens[k].first?.isUppercase ?? false }
        // Parte de un nombre: en texto mixto, con mayúscula inicial y sin abrir la frase.
        func isName(_ k: Int) -> Bool { mixed && k > first && isCapitalised(k) }
        // Lo que sigue al que abre la frase es el nombre de un comercio («Verify Ltd», «Code Café», «Pin Up»).
        func merchantFollows(_ k: Int) -> Bool {
            mixed && k + 1 < tokens.count && isCapitalised(k + 1) && !requestObjects.contains(words[k + 1])
        }
        if first < words.count {
            if requestVerbs.contains(words[first]) {
                if merchantFollows(first) {
                    // Un comercio: no es una petición.
                } else if !mixed, first + 1 < words.count, !requestObjects.contains(words[first + 1]),
                          !functionWords.contains(words[first + 1]) {
                    level = max(level, 1)
                } else {
                    return 2
                }
            } else if useVerbs.contains(words[first]) {
                if hasCodeNumber(piece) || words[(first + 1)...].contains(where: isCodeWord) { return 2 }
            } else {
                var noun = first
                while noun < words.count, leadingDeterminers.contains(words[noun]) { noun += 1 }
                if noun < words.count {
                    let word = words[noun]
                    if codeNouns.contains(word) || word.hasPrefix("verificacion") || word.hasPrefix("verification") {
                        if merchantFollows(noun) {
                            // Un comercio.
                        } else if anyCode {
                            return 2
                        } else {
                            level = max(level, 1)
                        }
                    }
                }
            }
        }
        if hasCodeNumber(piece), words.indices.contains(where: { isCodeWord(words[$0]) && !isName($0) }) { return 2 }
        // Cierre (I-1): un imperativo de petición en mitad de la frase es una duda lleve o no mayúscula inicial («Please
        // Approve Payment…»); el nombre de un comercio tras « en » / « at » ya lo tapó `scanLine`.
        if words.indices.contains(where: { $0 > first && requestVerbs.contains(words[$0]) }) {
            level = max(level, 1)
        }
    }
    return level
}

/// Las palabras (plegadas) de una línea pasada por `scanLine`: todas cuentan como señal, lleven o no mayúscula inicial
/// (cierre, I-2: «Payment Unsuccessful», «Pago Devuelto»). El nombre de un comercio tras « en » / « at » después de una
/// cifra gobernada ya lo quitó `scanLine` («Has pagado 5,00 € en Mañana Café» es un pago).
private func signalWords(_ line: String) -> [String] {
    var out: [String] = []
    for piece in promoPieces(line) {
        for range in wordRanges(piece) { out.append(fold(String(piece[range]))) }
    }
    return out
}

/// Ronda 5 (N4): ¿dice el aviso (líneas pasadas por `scanLine`) que el movimiento aún no se ha hecho, que falló o que es
/// solo información? Entonces nada se apunta.
private func isNotADoneMovement(_ scanned: [String]) -> Bool {
    for line in scanned {
        let words = signalWords(line)
        if words.contains(where: { notDoneWords.contains($0) }) { return true }
        let joined: String = words.joined(separator: " ")
        if notDonePhrases.contains(where: { joined.contains($0) }) { return true }
        let padded: String = " " + joined + " "
        if notDoneWholePhrases.contains(where: { padded.contains(" " + $0 + " ") }) { return true }
    }
    return isFailureStatedWithNegation(scanned)
}

/// Cierre (I-5): palabras de haber terminado. Con una negación pegada delante («no autorizada», «not approved», «no se
/// ha efectuado»), en CUALQUIER frase del aviso, el movimiento no se hizo.
private let completionStems = [
    "realizad", "autorizad", "aprobad", "procesad", "efectuad", "complet", "approved", "authorised", "authorized",
    "processed", "successful",
]
/// Lo que puede ir entre la negación y la palabra de terminar («no SE HA efectuado», «was not BEEN processed»).
private let negationGapWords: Set<String> = [
    "se", "ha", "han", "he", "sido", "fue", "ser", "was", "been", "be", "is", "are", "has", "have", "had", "it", "podido",
    "posible", "possible", "to", "yet", "aun", "todavia",
]

/// Las frases de una línea (sin plegar) y si cada una es una pregunta.
private func sentences(of line: String) -> [(text: String, question: Bool)] {
    let dots = Set(sentenceDots(line).map(\.lowerBound))
    var out: [(text: String, question: Bool)] = []
    var current = ""
    var index = line.startIndex
    while index < line.endIndex {
        let c = line[index]
        if c == "?" {
            out.append((current, true))
            current = ""
        } else if c == "!" || c == ";" || c == "…" || c == "—" || c == "–" || c.isNewline || (c == "." && dots.contains(index)) {
            out.append((current, false))
            current = ""
        } else {
            current.append(c)
        }
        index = line.index(after: index)
    }
    out.append((current, false))
    return out.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
}

/// Cierre (I-5): ¿dice alguna frase del aviso (líneas pasadas por `scanLine`) que el movimiento NO se hizo, con una
/// negación pegada a una palabra de terminar? «Operación no autorizada», «Not approved», «It wasn't processed», «No se
/// ha efectuado». No cuenta una pregunta ni una condición al dueño («Si no has realizado esta compra, bloquea tu
/// tarjeta», «¿No has realizado esta compra?»): son el pie de seguridad de un pago hecho.
private func isFailureStatedWithNegation(_ scanned: [String]) -> Bool {
    for line in scanned {
        for sentence in sentences(of: line) where !sentence.question {
            var folded: String = fold(sentence.text)
                .replacingOccurrences(of: "n't", with: " not ")
                .replacingOccurrences(of: "n\u{2019}t", with: " not ")
            if folded.contains("¿") { continue }
            folded = folded.replacing(numberAbbreviationPattern, with: " ")
            let words: [String] = folded.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
            for (i, word) in words.enumerated() where negationWords.contains(word) {
                let conditionStart = max(0, i - 4)
                if words[conditionStart..<i].contains(where: { $0 == "si" || $0 == "if" }) { continue }
                var next = i + 1
                var gap = 0
                while next < words.count, negationGapWords.contains(words[next]), gap < 3 {
                    next += 1
                    gap += 1
                }
                if next < words.count, completionStems.contains(where: { words[next].hasPrefix($0) }) { return true }
            }
        }
    }
    return false
}

/// Cierre (punto 6): ¿lleva el aviso «límite» / «limit» fuera del nombre de un comercio? Pasa al camino seguro; solo
/// impide apuntar la cifra si va en su frase o en el título (`recordableAmount`).
private func hasLimitWording(_ scanned: [String]) -> Bool {
    scanned.contains { line in signalWords(line).contains(where: { limitWords.contains($0) }) }
}

/// Cierre (m-e): ¿lleva el aviso (líneas pasadas por `scanLine`) un verbo de «ya pasó» sin ambigüedad («has pagado»,
/// «has recibido», «paid», «received», «pago realizado») fuera de la frase de la petición o del rechazo? Entonces una
/// petición nunca lo ignora: queda sin leer.
private func hasUnambiguousHappenedPhrase(_ scanned: [String], anyCode: Bool) -> Bool {
    for line in scanned {
        for piece in promoPieces(line) {
            let folded = fold(piece)
            if foldedIsDeclined(folded) || requestLevel(piece, anyCode: anyCode) > 0 { continue }
            let words = folded.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            if words.contains(where: { governingVerbs.contains(String($0)) }) { return true }
        }
    }
    return false
}

/// Ronda 5 (N4): ¿lleva el aviso una palabra de sentido contrario («devuelto», «refunded»)? Entonces nunca es un PAGO.
private func hasReversedWording(_ scanned: [String]) -> Bool {
    scanned.contains { line in
        signalWords(line).contains { word in reversedStems.contains(where: { word.hasPrefix($0) }) }
    }
}

/// ¿Dice el texto plegado que el pago se rechazó o falló (el dinero no se movió)?
private func foldedIsDeclined(_ folded: String) -> Bool {
    if ignoredStems.contains(where: { folded.contains($0) }) { return true }
    return folded.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).contains { $0 == "failed" }
}

/// Dónde empieza una oferta pegada al comercio («Zara y consigue un 5 %…»): en « y »/« and » seguido de una palabra de
/// oferta. Con `amountEnds`, también si lo que sigue lleva otra cifra («Zara y has conseguido 2 €»). nil si no hay.
private func merchantOfferCut(_ text: Substring, amountEnds: Bool) -> Substring.Index? {
    var search: Substring.Index = text.startIndex
    while search < text.endIndex {
        let rest: Substring = text[search...]
        let joints: [Range<Substring.Index>] = [" y ", " and "].compactMap { rest.range(of: $0) }
        guard let joint = joints.min(by: { $0.lowerBound < $1.lowerBound }) else { return nil }
        let following: Substring = text[joint.upperBound...]
        let nextWord: String? = following.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .first.map { fold(String($0)) }
        if let nextWord, promoWords.contains(nextWord) || promoSentenceOpeners.contains(nextWord) { return joint.lowerBound }
        if amountEnds, following.contains(wideAmountPattern) { return joint.lowerBound }
        search = joint.upperBound
    }
    return nil
}

/// ¿Son de 0 todas las cifras del aviso y a alguna la gobierna una frase de «ya pasó»? Entonces no hay nada que perder.
/// `lines`: las líneas del aviso que cuentan, sin plegar.
private func hasOnlyGovernedZero(_ lines: [String]) -> Bool {
    var governed = false
    for line in lines {
        for match in line.matches(of: wideAmountPattern) {
            guard let cents = wideAmountCents(line[match.range]) else { continue }
            if fold(String(line[match.range.upperBound...])).trimmingCharacters(in: .whitespaces).hasPrefix("%") { continue }
            if cents != 0 { return false }
            if governing(amountContext(in: line, range: match.range).head) != nil { governed = true }
        }
    }
    return governed
}

/// La primera cifra de la línea que vale como importe del movimiento. Nunca una de 0 ni una tasa («2,25 %»).
/// - `foreign`: la línea lleva otra moneda. Solo vale una cifra marcada como euros que esté en la misma frase que el
///   importe en otra moneda y sin ninguna marca delante («Has pagado 12,50 $ en Amazon. Gana 5 € invitando» no da 5 €).
/// - `strict`: hay alguna señal en el aviso; solo vale una cifra que pasa `recordableAmount`, y su sentido sale de su
///   frase. `blocked`: nada se puede apuntar (el aviso dice que el movimiento aún no se ha hecho, que falló o que es
///   solo información).
/// - `sawAmount`: si la línea tenía alguna cifra (también de 0).
/// - `zeroGoverned`: si una frase de «ya pasó» gobernaba ya una cifra de 0 («Has pagado 0,00 €…»). Tras ella, otra cifra
///   solo vale si también va gobernada: solo cuenta la cifra gobernada.
private func firstMovementAmount(
    in line: String, foreign: Bool, strict: Bool, blocked: Bool, titleText: String, sawAmount: inout Bool,
    zeroGoverned: inout Bool
) -> (cents: Int, range: Range<String.Index>, kind: MovementKind?)? {
    for match in line.matches(of: foreign ? euroAmountPattern : amountPattern) {
        guard let cents = parseAmountToCents(line[match.range]) else { continue }
        let after: String = fold(String(line[match.range.upperBound...]))
        if after.trimmingCharacters(in: .whitespaces).hasPrefix("%") { continue }
        sawAmount = true
        guard cents != 0 else {
            if governing(amountContext(in: line, range: match.range).head) != nil { zeroGoverned = true }
            continue
        }
        if foreign {
            let context = amountContext(in: line, range: match.range)
            let sentence: String = context.rawHead + context.amount + context.rawTail
            guard containsForeignAmount(sentence), promoOffset(fold(context.rawHead)) == nil else { continue }
        }
        guard strict else {
            if zeroGoverned, governing(amountContext(in: line, range: match.range).head) == nil { continue }
            return (cents, match.range, nil)
        }
        if blocked { continue }
        guard let found = recordableAmount(in: line, range: match.range, titleText: titleText),
              let kind = sign(of: found.text, incomeScope: incomeScope(of: found.head)) else { continue }
        return (cents, match.range, kind)
    }
    return nil
}

/// El patrón de importe de `firstAmount` (`Money.swift`), para recorrer todas las cifras de una línea.
nonisolated(unsafe) private let amountPattern: Regex<AnyRegexOutput> = makeAmountPattern(currency: "(?:€|EUR)", bare: true)
/// El mismo patrón, que además lee «eur» en minúscula: para el texto ya plegado (ronda 4, m3).
nonisolated(unsafe) private let wideAmountPattern: Regex<AnyRegexOutput> = makeAmountPattern(currency: "(?:€|EUR|eur)", bare: true)
/// Solo los importes marcados como euros (junto a `€`/`EUR`): para las líneas que también mencionan otra moneda.
nonisolated(unsafe) private let euroAmountPattern: Regex<AnyRegexOutput> = makeAmountPattern(currency: "(?:€|EUR)", bare: false)

private func makeAmountPattern(currency: String, bare: Bool) -> Regex<AnyRegexOutput> {
    // Por partes y con tipo: la cadena en una sola expresión tarda demasiado en el comprobador de tipos de Xcode.
    let n: String = #"\d+(?:[.,]\d+)*"#
    let sp: String = "[ \u{00A0}\u{202F}]?"
    let leading: String = currency + sp + n
    let trailing: String = n + sp + currency
    var parts: [String] = [leading, trailing]
    if bare { parts.append(n + #"[.,]\d{2}(?!\d|[.,]\d)"#) }
    let pattern: String = parts.joined(separator: "|")
    let regex: Regex<AnyRegexOutput> = try! Regex(pattern)
    return regex
}

/// Un importe en otra moneda entero («4,50 £», «$10.00», «6,00 USD»): se quita de lo que va delante de la cifra en euros.
nonisolated(unsafe) private let foreignAmountPattern: Regex<AnyRegexOutput> = {
    let codes: String = "USD|GBP|CHF|JPY|CAD|AUD|SEK|NOK|DKK|PLN|CZK|HUF|RON|MXN|TRY|CNY"
    let symbol: String = "(?:[$£¥₹₺₣]|US\\$|\\b(?:" + codes + ")\\b)"
    let n: String = #"\d+(?:[.,]\d+)*"#
    let sp: String = "[ \u{00A0}\u{202F}]?"
    let pattern: String = symbol + sp + n + "|" + n + sp + symbol
    let regex: Regex<AnyRegexOutput> = try! Regex(pattern)
    return regex
}()

/// Los céntimos de una cifra leída con `wideAmountPattern` (acepta «eur» en minúscula).
private func wideAmountCents(_ raw: Substring) -> Int? {
    parseAmountToCents(Substring(String(raw).uppercased()))
}

/// El sentido que dice un aviso sin importe («has pagado» → pago, «Bizum recibido» → ingreso), o nil si no lo dice.
func amountlessNoticeKind(_ text: String) -> MovementKind? {
    sign(of: fold(text))
}

/// Un aviso sin importe solo se guarda (sin leer) si dice que se movió dinero: pago, ingreso, envío, intereses…
func textSaysMoneyMoved(_ text: String) -> Bool {
    let folded = fold(text)
    if foldedHasSecurityWording(folded) { return true }
    if isClearAdvertisement(text.split(whereSeparator: \.isNewline).map(String.init)) { return false }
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

/// C-5: lo que sustituye a las cifras de un código de un solo uso en un aviso guardado.
public let verificationCodeMask = "••••"
