import Foundation

// Ojo cerrado en Nyx (encargo de la fase 2, punto 1): ni importes, ni horas, ni recuentos, ni días, ni ninguna otra
// cifra en la puesta al día, el foco, «Lo que he visto», las respuestas, el aviso, VoiceOver ni la voz.
// `nyxWithoutDigits` se aplica a un texto YA enmascarado (los importes ya son «•••»): cambia horas, días y recuentos por
// palabras y, como red final, cualquier cifra que quede por «•••». Nunca devuelve un dígito.

private let nyxMonthNames: [String: String] = [
    "ene": "enero", "enero": "enero", "feb": "febrero", "febrero": "febrero", "mar": "marzo", "marzo": "marzo",
    "abr": "abril", "abril": "abril", "may": "mayo", "mayo": "mayo", "jun": "junio", "junio": "junio",
    "jul": "julio", "julio": "julio", "ago": "agosto", "agosto": "agosto", "sep": "septiembre", "sept": "septiembre",
    "septiembre": "septiembre", "oct": "octubre", "octubre": "octubre", "nov": "noviembre", "noviembre": "noviembre",
    "dic": "diciembre", "diciembre": "diciembre",
]

private let nyxMonthPattern = "enero|febrero|marzo|abril|mayo|junio|julio|agosto|septiembre|octubre|noviembre|diciembre"
    + "|ene|feb|mar|abr|may|jun|jul|ago|sept|sep|oct|nov|dic"
private let nyxWeekdayPattern = "lunes|martes|miércoles|miercoles|jueves|viernes|sábado|sabado|domingo"
private let nyxMasculineSingular = "pago|cobro|movimiento|ingreso|traspaso|aviso|cargo|comercio|mes|día|recibo|banco"
private let nyxFeminineSingular = "cosa|vez|suscripción|compra|devolución|semana|cuenta|transferencia|categoría"
private let nyxMasculinePlural = "pagos|cobros|movimientos|ingresos|traspasos|avisos|cargos|comercios|meses|días|recibos|bancos"
private let nyxFemininePlural = "cosas|veces|suscripciones|compras|devoluciones|semanas|cuentas|transferencias|categorías"

private func nyxReplace(_ text: String, _ pattern: String, _ template: String) -> String {
    text.replacingOccurrences(of: pattern, with: template, options: [.regularExpression, .caseInsensitive])
}

/// Cambia «25 oct» o «el 25 de octubre» por «en octubre» (con el nombre entero del mes).
private func nyxReplaceDayMonth(_ text: String) -> String {
    let pattern = "\\b(?:el\\s+)?(?:día\\s+)?\\d{1,2}(?:\\s+de)?\\s+(\(nyxMonthPattern))\\b\\.?(?:\\s+de\\s+\\d{4})?"
    guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return text }
    var out = text
    let matches = regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
    for match in matches.reversed() {
        guard let whole = Range(match.range, in: out), let monthRange = Range(match.range(at: 1), in: out) else { continue }
        let month = nyxMonthNames[out[monthRange].lowercased()] ?? out[monthRange].lowercased()
        out.replaceSubrange(whole, with: "en \(month)")
    }
    return out
}

/// El mismo texto sin ningún dígito (ojo cerrado en Nyx). Idempotente; un texto sin dígitos no cambia.
public func nyxWithoutDigits(_ text: String) -> String {
    guard text.contains(where: \.isNumber) else { return text }
    var out = text
    // 1. Horas: «a las 22:10», «22:10 h».
    out = nyxReplace(out, "\\s*(?:a\\s+las|a\\s+la|sobre\\s+las|desde\\s+las|hasta\\s+las)?\\s*\\b\\d{1,2}:\\d{2}\\b(?:\\s*h\\b)?", "")
    // 2. Día de la semana con su número: «Domingo 22» → «Domingo».
    out = nyxReplace(out, "\\b(\(nyxWeekdayPattern))\\s+(?:día\\s+)?\\d{1,2}\\b(?:\\s+de\\s+(?:\(nyxMonthPattern))\\b\\.?)?", "$1")
    // 3. Día y mes: «25 oct» → «en octubre».
    out = nyxReplaceDayMonth(out)
    // 4. Un día suelto: «el 22», «el día 22», «día 22» → «ese día».
    out = nyxReplace(out, "\\b(?:el\\s+)?día\\s+\\d{1,2}\\b|\\bel\\s+\\d{1,2}\\b(?![.,:]\\d)", "ese día")
    // 5. Recuentos: «1 pago» → «un pago», «2 pagos» → «algunos pagos».
    out = nyxReplace(out, "\\b1\\s+(\(nyxMasculineSingular))\\b", "un $1")
    out = nyxReplace(out, "\\b1\\s+(\(nyxFeminineSingular))(?=\\W|$)", "una $1")
    out = nyxReplace(out, "\\b\\d+\\s+(\(nyxMasculinePlural))(?=\\W|$)", "algunos $1")
    out = nyxReplace(out, "\\b\\d+\\s+(\(nyxFemininePlural))(?=\\W|$)", "algunas $1")
    // 6. Red final: cualquier cifra que quede (con su signo, decimales y «%» o «€») pasa a «•••».
    out = out.replacingOccurrences(of: "[+\\-\u{2212}]?\\d[\\d.,]*(?:[ \u{00A0}\u{202F}]*(?:%|€))?", with: "•••",
                                   options: .regularExpression)
    out = out.replacingOccurrences(of: "•••(?:[ \u{00A0}\u{202F}]*•••)+", with: "•••", options: .regularExpression)
    // 7. Espacios y signos que quedan sueltos.
    out = out.replacingOccurrences(of: "[ \u{00A0}]{2,}", with: " ", options: .regularExpression)
    out = out.replacingOccurrences(of: " +([,.:;)])", with: "$1", options: .regularExpression)
    out = out.replacingOccurrences(of: "\\( +", with: "(", options: .regularExpression)
    out = out.trimmingCharacters(in: .whitespaces)
    // Si la frase empezaba en mayúscula o con una cifra, sigue empezando en mayúscula.
    if let first = text.trimmingCharacters(in: .whitespaces).first, first.isUppercase || first.isNumber,
       let head = out.first, head.isLowercase {
        out = head.uppercased() + out.dropFirst()
    }
    return out
}
