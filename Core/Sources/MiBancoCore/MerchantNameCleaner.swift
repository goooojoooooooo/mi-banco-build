import Foundation

/// Limpia el nombre de un comercio para buscarlo en el directorio y en palabras clave, sin alterar el texto guardado:
/// - quita prefijos de pasarela de pago (`SUMUP *`, `ZTL*`, `ZETTLE_*`, `PAYPAL *`, `SQ *`, `STRIPE*`, `IZ *`, `CRV*`, `GOOGLE *`, `APPLE.COM/BILL`) sin romper `Apple`, `Google` ni `PayPal` cuando van solos;
/// - elimina asteriscos y separadores raros, pasando a minúsculas y sin tildes;
/// - quita formas jurídicas (`SL`, `S.L.`, `SLU`, `SA`, `S.A.`, `SAU`, `SRL`, `SLL`, `SLNE`, `LTD`, `LIMITED`, `GMBH`, `BV`, `SAS`, `INC`, `LLC`, `PLC`, `CORP`, `S.COOP.`);
/// - quita ciudades y provincias españolas y código país (`ES`/`ESP`) al final;
/// - quita números de tienda/sucursal (`1234`, `#42`, `TIENDA 12`, `SUC 05`) y códigos de referencia al final, sin romper marcas con número (`100 Montaditos`, `O2`, `Todo a 100`);
/// - quita el número de tienda delante con guion (`777 - PcComponentes`, `777-PcComponentes`; no `7-Eleven`) y el `www.`
///   del principio, y escribe entera la farmacia abreviada (`Fcia`, `Fcia.`, y `Farm.` delante de un nombre).
/// Los centros comerciales y calles («Plenilunio», «Gran Via») NO se pelan aquí: solo cuentan tras una cadena
/// (`isShopTail`), para no quitárselos a «Hotel Gran Via».
public func cleanMerchantName(_ raw: String) -> String {
    cleanedMerchantTokens(raw).cleaned.joined(separator: " ")
}

/// Las palabras del nombre limpio y las mismas ANTES de pelar lo del final (ciudad, número de tienda):
/// `"MP**DIA 18145 GETAFE"` -> (`[dia]`, `[dia, 18145, getafe]`). La segunda dice qué iba tras una cadena (ver
/// `shopContextDomain(unpeeled:)`). Se calcula UNA vez por movimiento (`spendingCategory`).
func cleanedMerchantTokens(_ raw: String) -> (cleaned: [String], unpeeled: [String]) {
    let names = cleanedTokensMemo.value(for: raw) {
        let tokens = cleanedMerchantTokensUncached($0)
        return CleanedMerchantTokens(cleaned: tokens.cleaned, unpeeled: tokens.unpeeled)
    }
    return (names.cleaned, names.unpeeled)
}

private let cleanedTokensMemo = PureMemo<String, CleanedMerchantTokens>(limit: 8_192)

/// Las dos listas de `cleanedMerchantTokens`, como valor `Sendable` para la memoria.
struct CleanedMerchantTokens: Sendable {
    let cleaned: [String]
    let unpeeled: [String]
}

/// `cleanedMerchantTokens` sin memoria (función pura: la memoria solo evita repetir el cálculo).
func cleanedMerchantTokensUncached(_ raw: String) -> (cleaned: [String], unpeeled: [String]) {
    let folded = foldKeepingSeparators(withoutLeadingShopNumber(raw))
    guard !folded.isEmpty else { return ([], []) }

    if let appleResult = stripAppleBillPrefix(folded) {
        if appleResult.isStandaloneApple { return (["apple"], ["apple"]) }
        let tokens = prePeelTokens(from: appleResult.remainder)
        return (peel(tokens), tokens)
    }

    let withoutGateway = prePeelTokens(from: stripGatewayPrefixes(folded))
    let cleaned = peel(withoutGateway)
    if !cleaned.isEmpty { return (cleaned, withoutGateway) }
    let all = prePeelTokens(from: folded)
    return (peel(all), all)
}

/// `"777 - Pc Plenilunio"` -> `"Pc Plenilunio"`: un número de tienda delante, separado por un guion con espacios, o de
/// 3 cifras o más pegado al guion (`777-PcComponentes`). Sin guion no se toca (`100 Montaditos`), ni una marca con el
/// número pegado (`7-Eleven`, `1-2-3`).
private func withoutLeadingShopNumber(_ raw: String) -> String {
    let digits = raw.prefix(while: { $0.isASCII && $0.isNumber })
    guard !digits.isEmpty else { return raw }
    let beforeDash = raw.dropFirst(digits.count)
    let afterDigits = beforeDash.drop(while: { $0 == " " })
    guard afterDigits.first == "-" else { return raw }
    let afterDash = afterDigits.dropFirst()
    let rest = afterDash.drop(while: { $0 == " " })
    let spaced = afterDigits.count < beforeDash.count && rest.count < afterDash.count
    guard spaced || digits.count >= 3, !rest.isEmpty else { return raw }
    return String(rest)
}

// MARK: - Plegado y pasarelas

private let cleanerAccentFree: [Character: Character] = [
    "á": "a", "à": "a", "â": "a", "ä": "a", "ã": "a",
    "é": "e", "è": "e", "ê": "e", "ë": "e",
    "í": "i", "ì": "i", "î": "i", "ï": "i",
    "ó": "o", "ò": "o", "ô": "o", "ö": "o", "õ": "o",
    "ú": "u", "ù": "u", "û": "u", "ü": "u",
    "ñ": "n", "ç": "c",
]

/// Minúsculas, sin tildes, sin apóstrofos; conserva `*`, `/`, `_`, `.`, `#` para reconocer pasarelas y siglas con puntos.
private func foldKeepingSeparators(_ raw: String) -> String {
    var out = ""
    out.reserveCapacity(raw.count)
    var lastWasSpace = true
    for ch in raw.lowercased() {
        if ch == "'" || ch == "’" || ch == "`" || ch == "´" { continue }
        let mapped: Character
        if let plain = cleanerAccentFree[ch] {
            mapped = plain
        } else if ch.isASCII && (ch.isLetter || ch.isNumber || ch == "*" || ch == "/" || ch == "_" || ch == "." || ch == "#") {
            mapped = ch
        } else {
            mapped = " "
        }
        if mapped == " " {
            if !lastWasSpace {
                out.append(" ")
                lastWasSpace = true
            }
        } else {
            out.append(mapped)
            lastWasSpace = false
        }
    }
    if out.last == " " { out.removeLast() }
    return out
}

private let appleBillingNoises: Set<String> = ["itunes", "itunes.com", "cork", "dublin", "ie", "ireland", "bill"]

/// `APPLE.COM/BILL` solo (o con `itunes.com`/`cork`/`ie`/referencia) -> `"apple"`;
/// `APPLE.COM/BILL *SPOTIFY` -> `"spotify"`.
private func stripAppleBillPrefix(_ text: String) -> (isStandaloneApple: Bool, remainder: String)? {
    guard text == "apple.com/bill" || text.hasPrefix("apple.com/bill ") || text.hasPrefix("apple.com/bill*") else {
        return nil
    }
    let after = text.dropFirst("apple.com/bill".count)
        .drop(while: { $0 == " " || $0 == "*" || $0 == "_" || $0 == "/" })
    let remainder = String(after)
    if remainder.isEmpty { return (true, "") }
    let words = remainder.split(whereSeparator: { $0 == " " || $0 == "*" || $0 == "_" || $0 == "/" }).map(String.init)
    if words.allSatisfy({ appleBillingNoises.contains($0) || isStoreNumberOrCode($0) }) {
        return (true, "")
    }
    return (false, remainder)
}

/// Pasarelas que se reconocen con `*` o `_` detrás (`SUMUP *`, `ZTL*`, `ZETTLE_*`, `PAYPAL *`, `SQ *`, `STRIPE*`, `IZ *`, `CRV*`, `GOOGLE *`,
/// `HP*` y `WL *` de las tiendas de juegos, `MP*`/`MP**`). Solo con el asterisco detrás: «HP Store» o «MP Asesores» no se tocan.
private let starredGateways: [String] = [
    "izettle", "zettle", "square", "stripe", "paypal", "google", "sumup", "ztl", "crv", "sq", "iz", "pp", "hp", "wl", "mp",
]

/// Pasarelas inequívocas que también pueden venir separadas por espacio (tras `cleanBankMerchant`, p. ej. `PAYPAL *1234 FNAC` -> `Paypal Fnac`).
private let spacedGateways: [String] = [
    "izettle ", "zettle ", "stripe ", "paypal ", "sumup ", "ztl ",
]

private func stripGatewayPrefixes(_ text: String) -> String {
    var current = text
    stripping: while true {
        // «www.instant-gaming.com*…»: la web del comercio, sin el «www.».
        if current.hasPrefix("www."), current.count > 4 {
            current = String(current.dropFirst(4))
            continue stripping
        }
        for gw in starredGateways {
            if let rest = dropStarredGateway(gw, from: current), !rest.isEmpty {
                current = rest
                continue stripping
            }
        }
        for gw in spacedGateways where current.hasPrefix(gw) {
            let rest = String(current.dropFirst(gw.count)).trimmingCharacters(in: CharacterSet(charactersIn: " *_/."))
            if !rest.isEmpty {
                current = rest
                continue stripping
            }
        }
        break
    }
    return current
}

private func dropStarredGateway(_ gateway: String, from text: String) -> String? {
    guard text.hasPrefix(gateway) else { return nil }
    var rest = text.dropFirst(gateway.count)
    rest = rest.drop(while: { $0 == " " })
    guard let first = rest.first, first == "*" || first == "_" else { return nil }
    rest = rest.drop(while: { $0 == "*" || $0 == "_" || $0 == " " })
    return String(rest)
}

// MARK: - Tokenización, formas jurídicas, ciudades y códigos de tienda

private func prePeelTokens(from text: String) -> [String] {
    // Eliminamos formas jurídicas con puntos antes de perder los puntos, solo si van tras la primera palabra.
    let withoutDottedLegal = expandAbbreviations(stripInternalDottedLegal(text))
    var tokens = tokenizeASCII(withoutDottedLegal)
    guard !tokens.isEmpty else { return [] }

    // 1. Quitar formas jurídicas inequívocas en posición interior (tras la primera palabra), p. ej. «PRIMARK TIENDAS SLU GRAN VIA MADRID».
    if tokens.count > 1 {
        let first = tokens[0]
        let rest = tokens.dropFirst().filter { !unambiguousInternalLegalTokens.contains($0) }
        tokens = [first] + rest
    }
    return tokens
}

/// Abreviaturas de extracto que se escriben enteras: «Fcia» y «Fcia.» son una farmacia.
private let abbreviations: [String: String] = ["fcia": "farmacia", "fcia.": "farmacia"]

/// «Farm.» solo es una farmacia delante de su titular: un «Ldo.», «Lda.», «Lcdo.», «Dr.», «Dra.» o «Hnos.» («Farm. Ldo. Ruiz») o un nombre de
/// pila, también tras un artículo o preposición («Farm. María López», «Farm. del Carmen»). Los artículos solos no bastan:
/// «Farm. La Granja», «Farm. El Rancho» y «Farm. Fresh» no son farmacias.
private let pharmacistMarkers: Set<String> = ["ldo", "lda", "ldos", "ldas", "lcdo", "lcda", "dr", "dra", "hnos", "hermanos"]

/// Lo que puede ir entre «Farm.» y el nombre de pila del titular.
private let pharmacyNameLinks: Set<String> = ["del", "de", "la", "el", "los", "las", "san", "santa", "sta"]

private func expandAbbreviations(_ text: String) -> String {
    guard text.contains("fcia") || text.contains("farm.") else { return text }
    var words = text.split(separator: " ").map(String.init)
    for i in words.indices {
        if let whole = abbreviations[words[i]] {
            words[i] = whole
        } else if words[i] == "farm.", i + 1 < words.count {
            let dots = CharacterSet(charactersIn: ".")
            var j = i + 1
            let next = words[j].trimmingCharacters(in: dots)
            if pharmacistMarkers.contains(next) {
                words[i] = "farmacia"
                continue
            }
            while j < words.count, pharmacyNameLinks.contains(words[j].trimmingCharacters(in: dots)) { j += 1 }
            if j < words.count, firstNames.contains(words[j].trimmingCharacters(in: dots)) { words[i] = "farmacia" }
        }
    }
    return words.joined(separator: " ")
}

private func peel(_ input: [String]) -> [String] {
    var tokens = input
    // 2. Pelar sufijos desde el final en bucle: país, ciudades/provincias, formas jurídicas, etiquetas/números de tienda
    // y códigos de referencia.
    peeling: while tokens.count > 1 {
        // 2a. Código país al final (`ES`, `ESP`).
        if let last = tokens.last, trailingCountryCodes.contains(last) {
            tokens.removeLast()
            continue peeling
        }

        // 2b. Ciudades y provincias españolas de varias palabras al final.
        for place in multiWordSpanishPlaces
        where place.count < tokens.count && tokens.suffix(place.count).elementsEqual(place) {
            tokens.removeLast(place.count)
            continue peeling
        }

        // 2c. Ciudades y provincias españolas de una palabra al final.
        if let last = tokens.last, singleWordSpanishPlaces.contains(last) {
            tokens.removeLast()
            continue peeling
        }

        // 2d. Formas jurídicas al final (de varias palabras o de una palabra, incluida `SA`).
        for suffix in trailingLegalSuffixes where suffix.count < tokens.count && Array(tokens.suffix(suffix.count)) == suffix {
            tokens.removeLast(suffix.count)
            continue peeling
        }

        // 2e. Etiqueta de tienda/sucursal + número o código al final (`TIENDA 12`, `SUC 05`, `REF 9981`).
        if tokens.count > 2,
           storeNumberLabels.contains(tokens[tokens.count - 2]),
           isStoreNumberOrCode(tokens[tokens.count - 1]) {
            tokens.removeLast(2)
            continue peeling
        }

        // 2f. Número de tienda o código de referencia al final, protegiendo «Todo a 100».
        if let last = tokens.last, isStoreNumberOrCode(last) {
            let prev = tokens[tokens.count - 2]
            if last == "100" && prev == "a" { break peeling }
            tokens.removeLast()
            continue peeling
        }

        break
    }

    return tokens
}

/// Palabras de canal o de línea de una marca que, detrás de un alias corto, prueban que es la tienda: «ZARA.COM»,
/// «MANGO OUTLET», «DIA EXPRESS», «BP ESTACION 123», «UBER ONE», «O2 ONLINE». Tabla cerrada. «store» y «shop» no
/// están: son otro negocio («Apple Store» es la tienda física, no la suscripción de apple.com). «pay» tampoco: «APPLE
/// PAY» es el monedero, no un cargo de Apple.
private let shopTailWords: Set<String> = [
    "com", "es", "eu", "net", "online", "web", "app", "internet", "ecommerce", "home", "kids", "man", "woman", "teen",
    "outlet", "express", "city", "go", "one", "plus", "eats", "trip", "rides", "pending", "drive", "fibra",
    "recarga", "estacion", "servicio", "recharge", "order", "market", "gasolinera", "espana", "spain", "iberia",
    "iberica", "copenhagen",
]

/// Pruebas que solo valen detrás de SU marca (dominio del directorio), de más a menos palabras: «CONSUM S COOP V»,
/// «H&M HENNES & MAURITZ», «PRIMOR PERFUMERIAS», «ALSA BUS», «SHELL KM 12», «DIA MAXI», «STEAM GAMES». Detrás de otro
/// alias siguen siendo palabras de persona («Zara Games», «Mango Bus»). Tabla cerrada.
private let brandShopTailRuns: [String: [[String]]] = [
    "consum.es": [["s", "coop", "v"], ["scoop", "v"]],
    "hm.com": [["hennes"], ["mauritz"]],
    "primor.eu": [["perfumeria"], ["perfumerias"]],
    "alsa.es": [["bus"], ["autobuses"]],
    "shell.es": [["km"]],
    "dia.es": [["maxi"]],
    "steampowered.com": [["games"]],
]

/// Formas jurídicas que, detrás de un alias corto, prueban que es una empresa: una persona no lleva «S. Coop.» ni «SL».
/// Palabras enteras, de más a menos palabras. Las de puntos («S.L.») y las inequívocas en medio («SLU», «SCOOP») ya las
/// quita `prePeelTokens`: si no queda nada detrás, el alias solo casa; si queda una ciudad («ZARA S.L. MADRID»,
/// «CONSUM SCOOP VALENCIA»), la prueba la da el respaldo sobre `normalizeMerchant` (compra en tienda), que no las quita
/// en medio.
private let shopTailLegalForms: [[String]] = [
    ["s", "l", "u"], ["s", "a", "u"], ["s", "l", "l"], ["s", "a", "s"],
    ["s", "coop"], ["s", "l"], ["s", "a"], ["s", "c"], ["c", "b"], ["b", "v"],
    ["scoop"], ["sl"], ["slu"], ["sa"], ["sau"], ["sll"], ["sc"], ["cb"], ["ltd"], ["gmbh"], ["bv"], ["sas"], ["inc"],
]

/// ¿Es de una tienda lo que va detrás de un alias corto? `tokens`: las palabras SIN pelar que siguen al alias. Cada palabra
/// es:
/// - prueba: un número o código de tienda de 2 cifras o más, un centro comercial («plenilunio», «la vaguada», «gran
///   via»), una palabra de canal o línea de la marca (`shopTailWords`), una forma jurídica (`shopTailLegalForms`) o,
///   detrás de su marca (`domain`), una de las suyas (`brandShopTailRuns`);
/// - neutra: una sola cifra, el país, una ciudad o provincia, otra forma jurídica, una etiqueta de tienda («tienda»,
///   «suc») u otra palabra con cifras;
/// - persona: un nombre de pila o cualquier otra palabra sin cifra («López», «of», «bar»).
/// true si no hay ninguna palabra de persona y hay al menos una prueba: «135 MADRID PLENILUNIO», «.COM», «ES 1234
/// MADRID». «Zara León», «Zara Toledo», «Zara 2» y «ZARA MADRID» no (solo neutras); «Zara López» y «Zara Online López»
/// tampoco. Quien llama mira antes si no hay nada detrás.
func isShopTail(_ tokens: ArraySlice<String>, domain: String? = nil) -> Bool {
    var rest = tokens
    var proof = false
    let brandRuns = domain.flatMap { brandShopTailRuns[$0] } ?? []
    parsing: while let first = rest.first {
        for run in brandRuns where rest.starts(with: run) {
            proof = true
            rest = rest.dropFirst(run.count)
            continue parsing
        }
        for centre in multiWordShoppingCentres where rest.starts(with: centre) {
            proof = true
            rest = rest.dropFirst(centre.count)
            continue parsing
        }
        for place in multiWordSpanishPlaces where rest.starts(with: place) {
            rest = rest.dropFirst(place.count)
            continue parsing
        }
        for legal in shopTailLegalForms where rest.starts(with: legal) {
            proof = true
            rest = rest.dropFirst(legal.count)
            continue parsing
        }
        for legal in trailingLegalSuffixes where rest.starts(with: legal) {
            rest = rest.dropFirst(legal.count)
            continue parsing
        }
        if shoppingCentres.contains(first) || shopTailWords.contains(first) {
            proof = true
        } else if isStoreNumberOrCode(first) {
            // Una sola cifra («Zara 2») no prueba nada, pero tampoco lo descarta («Zara 2 Plenilunio»).
            if first.count >= 2 { proof = true }
        } else if trailingCountryCodes.contains(first) || singleWordSpanishPlaces.contains(first)
                    || storeNumberLabels.contains(first) || first.contains(where: { $0.isNumber }) {
            // Neutra.
        } else {
            return false
        }
        rest = rest.dropFirst()
    }
    return proof
}

/// true si el texto empieza por «día» (con tilde, o «dia» en minúsculas) y un número de 1 o 2 cifras («Día 15», «día 3
/// Madrid»): una fecha escrita como concepto. «DIA 15», «DIA 18145» y «DIA Madrid 4521» son la cadena Dia. `tokens`:
/// las palabras sin pelar; `raw`: el texto original, que conserva la tilde y las mayúsculas.
func startsWithDayOfMonth(_ tokens: [String], raw: String) -> Bool {
    guard tokens.count >= 2, tokens[0] == "dia" else { return false }
    let number = tokens[1]
    guard (1...2).contains(number.count), number.allSatisfy({ $0.isASCII && $0.isNumber }) else { return false }
    guard let word = raw.split(whereSeparator: { $0 == " " }).first else { return false }
    return word.contains("í") || word.contains("Í") || word == "dia"
}

/// Quita formas jurídicas con puntos (`s.l.u.`, `s.a.u.`, `s.l.`, `s.a.`, `s.r.l.`, `s.a.s.`, `b.v.`, `s.coop.`)
/// cuando aparecen como palabra separada después del primer token.
private func stripInternalDottedLegal(_ text: String) -> String {
    let rawWords = text.split(separator: " ").map(String.init)
    guard rawWords.count > 1 else { return text }
    var kept: [String] = [rawWords[0]]
    for word in rawWords.dropFirst() {
        let trimmed = word.trimmingCharacters(in: CharacterSet(charactersIn: "*/_#"))
        if dottedLegalForms.contains(trimmed) { continue }
        kept.append(word)
    }
    return kept.joined(separator: " ")
}

private func tokenizeASCII(_ text: String) -> [String] {
    var tokens: [String] = []
    var current = ""
    for ch in text {
        if ch.isASCII && (ch.isLetter || ch.isNumber) {
            current.append(ch)
        } else if !current.isEmpty {
            tokens.append(current)
            current.removeAll(keepingCapacity: true)
        }
    }
    if !current.isEmpty { tokens.append(current) }
    return tokens
}

/// true si el token parece un número de tienda/sucursal (`1234`, `05`, `42`) o un código de referencia alfanumérico (`p1a2b3c4`, `2k4`, `es93821a`),
/// sin tocar nombres cortos legítimos como `o2`, `ps5`, `3d` o `24h`.
private func isStoreNumberOrCode(_ token: String) -> Bool {
    guard !token.isEmpty else { return false }
    var letters = 0
    var digits = 0
    for ch in token {
        if ch.isASCII && ch.isNumber {
            digits += 1
        } else if ch.isASCII && ch.isLetter {
            letters += 1
        } else {
            return false
        }
    }
    if letters == 0 { return digits > 0 }
    guard digits > 0 else { return false }
    if token == "24h" { return false }
    if token.count >= 5 { return true }
    if let first = token.first, first.isNumber, token.count >= 3 { return true }
    if token.count >= 4, digits >= 2 { return true }
    return false
}

// MARK: - Tablas de sufijos y lugares

private let dottedLegalForms: Set<String> = [
    "s.l.", "s.l", "s.l.u.", "s.l.u", "s.l.l.", "s.l.l", "s.l.n.e.", "s.l.n.e",
    "s.a.", "s.a", "s.a.u.", "s.a.u", "s.r.l.", "s.r.l", "s.a.s.", "s.a.s",
    "b.v.", "b.v", "c.b.", "c.b", "s.c.p.", "s.c.p", "s.coop.", "s.coop",
]

/// Formas jurídicas inequívocas que pueden borrarse incluso en posición interior (nunca `sa`, que en Baleares es artículo).
private let unambiguousInternalLegalTokens: Set<String> = [
    "sl", "slu", "sll", "slne", "sau", "srl", "sas", "ltd", "limited", "gmbh", "bv", "inc", "llc", "plc", "corp", "sarl", "scoop",
]

private let trailingLegalSuffixes: [[String]] = [
    ["s", "l", "n", "e"],
    ["s", "l", "u"], ["s", "a", "u"], ["s", "l", "l"], ["s", "r", "l"], ["s", "a", "s"], ["s", "c", "p"],
    ["s", "coop"], ["s", "l"], ["s", "a"], ["b", "v"], ["c", "b"],
    ["sl"], ["slu"], ["sll"], ["slne"], ["sa"], ["sau"], ["srl"], ["sas"], ["ltd"], ["limited"],
    ["gmbh"], ["bv"], ["inc"], ["llc"], ["plc"], ["corp"], ["ag"], ["cb"], ["scp"], ["sarl"], ["scoop"],
]

private let trailingCountryCodes: Set<String> = ["es", "esp"]

private let storeNumberLabels: Set<String> = [
    "tienda", "tda", "suc", "sucursal", "num", "nro", "no", "ref", "local", "loc",
]

/// Lugares compuestos (ordenados de más palabras a menos para pelar la forma completa antes que un trozo).
private let multiWordSpanishPlaces: [[String]] = [
    ["san", "sebastian", "de", "los", "reyes"],
    ["las", "palmas", "de", "gran", "canaria"],
    ["san", "cristobal", "de", "la", "laguna"],
    ["san", "bartolome", "de", "tirajana"],
    ["san", "lorenzo", "de", "el", "escorial"],
    ["el", "puerto", "de", "santa", "maria"],
    ["san", "vicente", "del", "raspeig"],
    ["santa", "cruz", "de", "tenerife"],
    ["jerez", "de", "la", "frontera"],
    ["puerto", "de", "santa", "maria"],
    ["castellon", "de", "la", "plana"],
    ["talavera", "de", "la", "reina"],
    ["santiago", "de", "compostela"],
    ["puerto", "del", "rosario"],
    ["el", "prat", "de", "llobregat"],
    ["sant", "cugat", "del", "valles"],
    ["vilanova", "i", "la", "geltru"],
    ["donostia", "san", "sebastian"],
    ["palma", "de", "mallorca"],
    ["alcala", "de", "henares"],
    ["torrejon", "de", "ardoz"],
    ["las", "rozas", "de", "madrid"],
    ["pozuelo", "de", "alarcon"],
    ["boadilla", "del", "monte"],
    ["hospitalet", "de", "llobregat"],
    ["roquetas", "de", "mar"],
    ["molina", "de", "segura"],
    ["comunidad", "de", "madrid"],
    ["castilla", "la", "mancha"],
    ["castilla", "y", "leon"],
    ["san", "sebastian"],
    ["a", "coruna"],
    ["la", "coruna"],
    ["las", "palmas"],
    ["gran", "canaria"],
    ["santa", "cruz"],
    ["ciudad", "real"],
    ["las", "rozas"],
    ["rivas", "vaciamadrid"],
    ["collado", "villalba"],
    ["dos", "hermanas"],
    ["la", "linea"],
    ["el", "ejido"],
    ["san", "fernando"],
    ["la", "laguna"],
    ["l", "hospitalet"],
    ["sant", "cugat"],
    ["santa", "coloma"],
    ["vitoria", "gasteiz"],
    ["la", "rioja"],
    ["pais", "vasco"],
    ["illes", "balears"],
    ["islas", "baleares"],
    ["islas", "canarias"],
    ["el", "prat"],
    ["velez", "malaga"],
    ["torre", "pacheco"],
    ["el", "escorial"],
    ["tres", "cantos"],
]

/// Centros comerciales que los extractos ponen tras la tienda («GAME 135 MADRID PLENILUNIO»). Lista corta y real. Solo
/// cuentan tras una cadena (`isShopTail`), nunca se pelan de cualquier comercio.
private let shoppingCentres: Set<String> = ["plenilunio", "xanadu", "vaguada", "parquesur", "islazul", "maremagnum"]

/// Centros comerciales de varias palabras («Gran Via 2», «Príncipe Pío»: también son calles, por eso solo tras una cadena).
private let multiWordShoppingCentres: [[String]] = [["la", "vaguada"], ["gran", "via"], ["principe", "pio"]]

private let singleWordSpanishPlaces: Set<String> = [
    // Capitales, provincias y ciudades principales
    "madrid", "barcelona", "valencia", "sevilla", "zaragoza", "malaga", "murcia", "palma", "bilbao", "bilbo",
    "alicante", "alacant", "cordoba", "valladolid", "vigo", "gijon", "xixon", "hospitalet", "vitoria", "gasteiz",
    "coruna", "elche", "elx", "granada", "terrassa", "tarrasa", "badalona", "oviedo", "sabadell", "cartagena",
    "jerez", "mostoles", "pamplona", "iruna", "almeria", "alcala", "fuenlabrada", "leganes", "donostia", "getafe",
    "burgos", "albacete", "santander", "castellon", "castello", "alcorcon", "logrono", "badajoz", "marbella",
    "salamanca", "huelva", "lleida", "lerida", "tarragona", "torrejon", "parla", "mataro", "algeciras", "reus",
    "ourense", "orense", "girona", "gerona", "barakaldo", "lugo", "caceres", "cadiz", "jaen", "guadalajara",
    "toledo", "pontevedra", "palencia", "segovia", "avila", "cuenca", "huesca", "teruel", "soria", "zamora", "leon",
    // Comunidades, islas y ciudades autónomas
    "alava", "araba", "vizcaya", "bizkaia", "guipuzcoa", "gipuzkoa", "navarra", "asturias", "cantabria", "rioja",
    "galicia", "cataluna", "catalunya", "aragon", "andalucia", "extremadura", "canarias", "baleares", "balears",
    "euskadi", "tenerife", "mallorca", "menorca", "ibiza", "eivissa", "lanzarote", "fuerteventura", "ceuta", "melilla",
    // Otros municipios frecuentes en extractos
    "coslada", "alcobendas", "pozuelo", "majadahonda", "valdemoro", "aranjuez", "arganda", "boadilla", "pinto",
    "getxo", "irun", "benidorm", "torrevieja", "orihuela", "gandia", "paterna", "torrent", "sagunto", "fuengirola",
    "torremolinos", "benalmadena", "estepona", "mijas", "roquetas", "lorca", "chiclana", "sanlucar", "linares",
    "motril", "merida", "plasencia", "talavera", "ponferrada", "ferrol", "naron", "viladecans", "castelldefels",
    "cornella", "rubi", "manresa", "granollers", "vilanova", "sitges", "figueres", "blanes", "lloret", "salou",
    "cambrils", "cullera", "denia", "javea", "xabia", "calpe", "altea", "telde", "arona", "adeje", "arrecife",
]
