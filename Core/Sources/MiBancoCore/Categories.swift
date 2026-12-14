import Foundation

/// Categorías de gasto (ver spec de los planes 3 y 4, §2.3).
public enum SpendingCategory: String, Codable, CaseIterable, Sendable {
    case supermercado, comerFuera, transporte, compras, casa, suscripciones, ocio, viajes, salud, personas, efectivo, sinCategoria

    public var displayName: String {
        switch self {
        case .supermercado: "Supermercado"
        case .comerFuera: "Comer fuera"
        case .transporte: "Transporte"
        case .compras: "Compras"
        case .casa: "Casa y facturas"
        case .suscripciones: "Suscripciones"
        case .ocio: "Ocio"
        case .viajes: "Viajes"
        // El identificador sigue siendo `salud` (lo guardado no cambia); el título incluye barberías y peluquerías.
        case .salud: "Salud y cuidado"
        case .personas: "Personas"
        case .efectivo: "Efectivo"
        case .sinCategoria: "Sin categoría"
        }
    }

    public var symbolName: String {
        switch self {
        case .supermercado: "cart"
        case .comerFuera: "fork.knife"
        case .transporte: "car"
        case .compras: "bag"
        case .casa: "house"
        case .suscripciones: "repeat"
        case .ocio: "ticket"
        case .viajes: "airplane"
        case .salud: "cross.case"
        case .personas: "person.2"
        case .efectivo: "banknote"
        case .sinCategoria: "circle.dashed"
        }
    }
}

private struct KeywordRule: Sendable {
    let words: [String]
    let category: SpendingCategory
}

/// Palabras clave -> categoría. Una regla casa si todas sus palabras aparecen seguidas y enteras en el comercio.
/// Se escriben como quedan tras `normalizeMerchant` (minúsculas, sin tildes, «ñ» -> «n»). A igual número de palabras gana
/// la lista que va antes. Fuera a propósito: «china»/«chino» solas (nombres y apodos), «taller» solo (también son
/// clases), «24 horas» (le quitaría la farmacia o el parking a «Farmacia 24 horas»), «envio» (mensajerías) y «pub»
/// (abreviatura de «público» en conceptos: «TASA ADMON PUB»). Barberías, peluquerías y estéticas van a «Salud y
/// cuidado» (`.salud`); «barber» y «unas» solo en expresiones de tienda («Royal Barber», «Salón de uñas»).
/// Expresiones de cuidado personal (`.salud`, `careShopWords`): en un pago a una persona no cuentan, como las de un local
/// («Bizum a Ana Peluquería» es una amiga). Una sola fuente para `keywordRules` y `careShopWords`.
private let careShopEntries: [String] = [
    "barberia", "barbershop", "peluqueria", "peluqueros", "estetica", "manicura",
    "barber shop", "barber studio", "barber club", "royal barber", "kings barber", "the barber",
    "classic barber", "urban barber", "vintage barber", "gentlemen barber", "old barber",
    "salon de unas", "centro de unas", "estudio de unas",
]

private let keywordRules: [KeywordRule] = {
    let lists: [(SpendingCategory, [String])] = [
        (.supermercado, ["super", "supermercado", "mercado", "alimentacion", "fruteria", "carniceria", "panaderia",
                         // Tiendas de comida del barrio (la pastelería y la confitería, como la panadería: se compra para casa).
                         "ultramarinos", "verduleria", "charcuteria", "pescaderia", "horno", "colmado", "tienda de barrio",
                         "minimarket", "mini market", "minimercado", "hipermercado", "polleria", "pasteleria", "confiteria",
                         "frutas",
                         // «MARKET LAVENIDA», «SUPERMARKET LOS ANGELES»: palabra entera, como «mercado» («Marketing» no).
                         "market", "supermarket"]),
        (.comerFuera, ["bar", "restaurante", "cafe", "cafeteria", "pizzeria", "burger", "kebab", "taberna", "cerveceria",
                       "just eat", "uber eats", "deliveroo",
                       // Hostelería de barrio (la heladería, la churrería y la chocolatería: se toma allí).
                       "tasca", "meson", "bodega", "bodegon", "asador", "marisqueria", "heladeria", "churreria",
                       "chocolateria", "hamburgueseria", "wok", "sushi", "ramen", "tapas", "taperia", "bocateria",
                       "sidreria", "vermuteria", "gastrobar", "restaurant", "trattoria", "cocteleria",
                       "chiringuito", "cantina", "comidas", "comida rapida", "braseria", "creperia", "arroceria",
                       "pulperia", "freiduria", "bistro", "comida china",
                       // «Asador Horno de Leña», «Pizzería Horno de Leña»: no es una panadería.
                       "horno de lena"]),
        (.transporte, ["gasolinera", "parking", "aparcamiento", "taxi", "metro", "emt", "bus", "peaje", "cabify", "uber",
                       "autoescuela", "taller mecanico", "neumaticos", "itv"]),
        (.casa, ["luz", "recibo luz", "recibo de luz", "factura luz", "factura de luz", "agua", "iberdrola", "endesa",
                 "naturgy", "alquiler", "comunidad", "seguro", "seguros",
                 "movistar", "vodafone", "fibra", "lavanderia", "tintoreria"]),
        (.salud, ["farmacia", "farmacias", "clinica", "dentista", "optica", "hospital", "fisio", "fisioterapia",
                  "herbolario", "parafarmacia", "parafarmacias", "botica", "ortopedia", "veterinario", "veterinaria"]
                  // Cuidado personal (`careShopEntries`). «barber» y «unas» solas no: «Barber» es apellido y «unas»,
                  // artículo («Unas Entradas»). Solo en expresiones de tienda; «Uñas» con «ñ», ver `hasNailWord`.
                  + careShopEntries),
        (.viajes, ["hotel", "hostal", "airbnb", "booking", "vueling", "iberia", "ryanair", "aeropuerto"]),
        (.ocio, ["cine", "teatro", "concierto", "entradas", "gimnasio", "gym", "museo"]),
        (.efectivo, ["cajero", "retirada", "atm", "reintegro"]),
        // Tiendas de todo tipo: la última lista, así «Bar La Moda» sigue siendo un bar.
        (.compras, ["bazar", "super bazar", "tienda china", "multiprecio", "multiprecios", "todo a 100",
                    "todo a cien", "ferreteria", "papeleria", "libreria", "estanco", "tabacos", "drogueria", "perfumeria",
                    "zapateria", "calzados", "merceria", "jugueteria", "floristeria", "electronica", "moda", "modas",
                    "boutique", "joyeria", "relojeria", "regalos",
                    // Tiendas de cartas coleccionables («MAGIC TCG»; pegado al nombre, ver `gluedKeywordSuffixes`).
                    "tcg",
                    // Tiendas físicas de Apple: sin entrada propia en el directorio (no hay dominio propio que dar).
                    "apple store", "apple retail"]),
    ]
    return makeKeywordRules(chainLineLists + lists)
}()

/// Líneas de negocio de una cadena del directorio con otra categoría que la de la cadena: la gasolinera de un súper, la
/// luz y el gas de una petrolera. No tienen dominio propio (nunca se inventa uno): el movimiento lleva el logo de la cadena
/// y esta regla le da la categoría, por encima de la entrada del directorio (ver `spendingCategory`). Son también palabras
/// clave de siempre, de varias palabras, así que se miran antes que las de una.
private let chainLineLists: [(SpendingCategory, [String])] = [
    (.transporte, ["carrefour gasolinera", "carrefour gasolineras", "gasolinera carrefour", "gasolineras carrefour",
                   "carrefour e s", "e s carrefour", "carrefour estacion de servicio", "carrefour estacion servicio",
                   "estacion de servicio carrefour", "estacion servicio carrefour", "carrefour combustible",
                   "alcampo gasolinera", "alcampo gasolineras", "gasolinera alcampo", "gasolineras alcampo",
                   "alcampo e s", "e s alcampo", "alcampo estacion de servicio", "alcampo estacion servicio",
                   "estacion de servicio alcampo", "estacion servicio alcampo", "alcampo combustible"]),
    // «Repsol Comercializadora de Electricidad y Gas»: la luz y el gas de casa, no la gasolinera («REPSOL ESTACION …»).
    (.casa, ["repsol luz", "repsol electricidad", "repsol gas", "repsol comercializadora"]),
    // «WL *STEAM PURCHASE»: una compra en la tienda de Steam (un juego), no una suscripción.
    (.compras, ["steam purchase"]),
    // «UBER ONE»: la cuota de socio de Uber, no un viaje.
    (.suscripciones, ["uber one"]),
]

private let chainLineRules: [KeywordRule] = makeKeywordRules(chainLineLists)

private func makeKeywordRules(_ lists: [(SpendingCategory, [String])]) -> [KeywordRule] {
    var rules: [KeywordRule] = []
    for (category, list) in lists {
        for entry in list { rules.append(KeywordRule(words: entry.split(separator: " ").map(String.init), category: category)) }
    }
    // Las reglas de varias palabras se miran antes que las de una ("uber eats" antes que "uber"); a igual número, la que
    // va antes en la lista.
    return rules.enumerated().sorted { a, b in
        a.element.words.count != b.element.words.count ? a.element.words.count > b.element.words.count : a.offset < b.offset
    }.map(\.element)
}

/// La categoría de una línea de negocio de la cadena («CARREFOUR GASOLINERA» -> transporte); nil si no hay. `tokens`:
/// el nombre limpio.
private func chainLineCategory(tokens: [String]) -> SpendingCategory? {
    chainLineMemo.value(for: tokens, compute: chainLineCategoryUncached)
}

private let chainLineMemo = PureMemo<[String], SpendingCategory?>(limit: 8_192)

private func chainLineCategoryUncached(tokens: [String]) -> SpendingCategory? {
    guard !tokens.isEmpty else { return nil }
    return chainLineRules.first { containsRun(tokens, $0.words) }?.category
}

private func containsRun(_ tokens: [String], _ words: [String]) -> Bool {
    guard !words.isEmpty, words.count <= tokens.count else { return false }
    for start in 0...(tokens.count - words.count) where Array(tokens[start..<(start + words.count)]) == words {
        return true
    }
    return false
}

/// Finales de palabra que bastan aunque vayan pegados al nombre de la tienda («SUMUP *BOBAKTCG»): «tcg» (juego de cartas
/// coleccionables). Ninguna palabra española o inglesa acaba así.
private let gluedKeywordSuffixes: [(suffix: String, category: SpendingCategory)] = [("tcg", .compras)]

/// Palabras de Supermercado que solo valen sin nada de comer fuera en el nombre: «Market Lavenida», «Asia Market»,
/// «Bio Supermarket» sí; «Time Out Market», «Black Market Pub», «Market Bar» no.
private let eatingOutSensitiveWords: Set<String> = ["market", "supermarket"]

/// Palabras de comer fuera que no son palabra clave por sí solas («pub»: ver `keywordRules`) pero quitan el «market».
private let eatingOutHints: Set<String> = ["pub", "food", "foods", "street", "gastro"]

/// Mercados que no son de comida para casa: «Black Market», «Night Market», «Flea Market», «Christmas Market».
private let nonGroceryMarketWords: Set<String> = ["black", "night", "flea", "christmas", "navidad"]

/// Lo mismo, de varias palabras: «Time Out Market» es un mercado de restaurantes.
private let eatingOutHintRuns: [[String]] = [["time", "out"]]

private let eatingOutRules: [KeywordRule] = keywordRules.filter { $0.category == .comerFuera }

/// Palabras de cuidado personal (derivadas de `careShopEntries`): en un pago a una persona no cuentan, como las de
/// un local («Bizum a Ana Peluquería» es una amiga).
private let careShopWords: Set<String> = Set(
    careShopEntries.flatMap { $0.split(separator: " ").map(String.init) }
).subtracting(["de", "the", "shop", "studio", "club", "royal", "kings", "classic", "urban", "vintage", "gentlemen", "old", "salon", "centro", "estudio"])

/// true si el texto ORIGINAL lleva la palabra «uñas» escrita con «ñ» («Uñas Bonitas», «UÑAS GLAM»): una tienda de
/// manicura. Sin la «ñ» («Unas Entradas», «Unas Cañas») es el artículo y no cuenta.
func hasNailWord(_ text: String) -> Bool {
    text.lowercased().split(whereSeparator: { !$0.isLetter }).contains { $0 == "uñas" }
}

private func keywordRuleApplies(_ rule: KeywordRule, to tokens: [String]) -> Bool {
    guard containsRun(tokens, rule.words) else { return false }
    guard rule.words.count == 1, eatingOutSensitiveWords.contains(rule.words[0]) else { return true }
    return !tokens.contains(where: { eatingOutHints.contains($0) || nonGroceryMarketWords.contains($0) })
        && !eatingOutHintRuns.contains(where: { containsRun(tokens, $0) })
        && !eatingOutRules.contains(where: { containsRun(tokens, $0.words) })
}

/// Categoría por palabras enteras del nombre limpio del comercio ("Bar Manolo" -> comer fuera); nil si ninguna casa.
public func keywordCategory(for merchant: String) -> SpendingCategory? {
    keywordCategory(tokens: cleanedMerchantTokens(merchant).cleaned)
}

/// Igual, con el nombre limpio ya calculado.
func keywordCategory(tokens: [String]) -> SpendingCategory? {
    keywordMemo.value(for: tokens, compute: keywordCategoryUncached)
}

private let keywordMemo = PureMemo<[String], SpendingCategory?>(limit: 8_192)

/// `keywordCategory(tokens:)` sin memoria (prueba cada regla contra el nombre limpio).
func keywordCategoryUncached(tokens: [String]) -> SpendingCategory? {
    guard !tokens.isEmpty else { return nil }
    if let byWord = keywordRules.first(where: { keywordRuleApplies($0, to: tokens) })?.category { return byWord }
    for glued in gluedKeywordSuffixes
    where tokens.contains(where: { $0.count > glued.suffix.count && $0.hasSuffix(glued.suffix) }) {
        return glued.category
    }
    return nil
}

/// Las categorías de CONCEPTOS y facturas: en un pago a una persona, su palabra manda («TRANSFERENCIA ALQUILER» es la
/// casa, «Transfer Aeropuerto» un viaje). Las demás (locales: comer fuera, supermercado, compras, ocio) no: «Bizum a
/// Juan Horno» es un amigo.
private let conceptCategories: Set<SpendingCategory> = [.casa, .viajes, .transporte, .salud, .efectivo]

/// Palabras de concepto que también son nombres de pila: en un pago a una persona no cuentan («Bizum a Mari Luz»).
private let conceptWordsThatAreNames: Set<String> = ["luz"]

/// La palabra clave de concepto o factura del comercio, para un pago a una persona; nil si no hay.
func conceptKeywordCategory(for merchant: String) -> SpendingCategory? {
    conceptKeywordMemo.value(for: merchant, compute: conceptKeywordCategoryUncached)
}

private let conceptKeywordMemo = PureMemo<String, SpendingCategory?>(limit: 8_192)

private func conceptKeywordCategoryUncached(for merchant: String) -> SpendingCategory? {
    let tokens = foldedWords(merchant)
    guard !tokens.isEmpty else { return nil }
    return keywordRules.first { rule in
        conceptCategories.contains(rule.category)
            && !(rule.words.count == 1 && conceptWordsThatAreNames.contains(rule.words[0]))
            && !rule.words.contains(where: { careShopWords.contains($0) })
            && containsRun(tokens, rule.words)
    }?.category
}

/// Categoría de un pago; nil para los ingresos. Orden: la del movimiento, la recordada del comercio, las suscripciones
/// reconocidas (entrada de suscripción del directorio, o cobro recurrente salvo que case una cadena del directorio que no es suscripción), el MCC (ISO 18245), el resto del directorio (sobre el nombre limpio; también una
/// cadena de alias corto seguida SOLO de lo de una tienda, con número de tienda o centro comercial) y, después:
/// - en un pago a una persona (solo con prueba, ver `isPersonPayment`): la palabra de concepto o factura si la hay
///   («TRANSFERENCIA ALQUILER» -> casa) y si no, Personas. Las palabras de un local no cuentan: «Bizum a Juan Horno»
///   es un amigo, no una panadería;
/// - en cualquier otro pago: las palabras clave de siempre (sobre el nombre limpio), en su orden de siempre, y por último sin categoría.
/// Un comercio que no se conoce NO es una persona: el bar del barrio cuyo nombre en la tarjeta es el de su dueño va a
/// «Sin categoría» hasta que el dueño lo elija.
public func spendingCategory(of movement: Movement, overrides: [String: SpendingCategory],
                             subscriptionKeys: Set<String>) -> SpendingCategory? {
    guard movement.kind == .payment else { return nil }
    if let own = movement.category { return own }
    let merchant = movement.merchant ?? ""
    let key = normalizeMerchant(merchant)
    if !key.isEmpty, let remembered = overrides[key] { return remembered }
    // Una suscripción reconocida gana al MCC: una entrada de suscripción del directorio, o una clave recurrente
    // detectada. La clave recurrente nunca gana a una cadena conocida que no es suscripción (Movistar, Iberdrola,
    // Basic-Fit): esa entrada del directorio se impone.
    var directoryHit: SpendingCategory?
    // El nombre se limpia UNA vez por llamada (directorio, línea de negocio, cadena tras número de tienda y palabras).
    let names = key.isEmpty ? (cleaned: [String](), unpeeled: [String]()) : cleanedMerchantTokens(merchant)
    // La señal de persona, una sola vez y solo si hace falta.
    var personCache: Bool?
    func personPayment() -> Bool {
        if let personCache { return personCache }
        let value = isPersonPayment(movement)
        personCache = value
        return value
    }
    if !key.isEmpty {
        var found = merchantDomain(for: merchant, cleaned: names.cleaned, unpeeled: names.unpeeled, isShop: movement.isShop,
                                   hasMCC: cleanMCC(movement.merchantCategoryCode) != nil)
        if found == nil { found = shopContextDomain(of: movement, unpeeled: names.unpeeled, personPayment: personPayment) }
        if let domain = found {
            // La línea de negocio de la cadena (su gasolinera, su luz) manda sobre la categoría de la cadena.
            directoryHit = chainLineCategory(tokens: names.cleaned) ?? directoryCategory(forDomain: domain)
            if directoryHit == .suscripciones { return .suscripciones }
        }
        if subscriptionKeys.contains(key) { return directoryHit ?? .suscripciones }
    }
    if let fromMCC = mccCategory(movement.merchantCategoryCode) { return fromMCC }
    if let directoryHit { return directoryHit }
    if personPayment() {
        if !key.isEmpty, let concept = conceptKeywordCategory(for: merchant) { return concept }
        return .personas
    }
    if !key.isEmpty, let byWord = keywordCategory(tokens: names.cleaned) { return byWord }
    // «Uñas …» con «ñ» en el texto original (nunca en un pago a una persona: ese ya ha salido arriba).
    if hasNailWord(merchant) { return .salud }
    return .sinCategoria
}

/// La cadena de alias corto de un movimiento sin MCC y sin señal de persona, si el texto es la cadena con lo de una
/// tienda detrás («GAME 135 MADRID PLENILUNIO», «MP**DIA 18145»): ver `shopContextDomain(unpeeled:)`. Las filas del
/// banco guardan `isShop` del día en que llegaron, así que una fila antigua puede tenerlo falso; con `isShop` verdadero
/// cubre lo que el directorio no casa por llevar detrás «la» de «La Vaguada». La señal de persona se mira primero.
private func shopContextDomain(of movement: Movement, unpeeled: [String], personPayment: () -> Bool) -> String? {
    guard cleanMCC(movement.merchantCategoryCode) == nil, !personPayment() else { return nil }
    return shopContextDomain(unpeeled: unpeeled, raw: movement.merchant ?? "")
}

/// Palabras de un pago A UNA PERSONA: Bizum, transferencia (y la abreviatura «transf» de los extractos), «enviado/a».
/// «envio» solo no (hay mensajerías «Envíos Express»): cuenta como «envío a …». «traspaso» tampoco: en los bancos
/// españoles casi siempre es entre tus cuentas (sigue siendo un concepto genérico). Es LA lista: la del aviso
/// (`notificationSendWords`) y los conceptos genéricos (`genericPayeeWords`) salen de ella.
let personPaymentWords: Set<String> = [
    "bizum", "bizums", "transferencia", "transferencias", "transfer", "transf",
    "enviado", "enviada",
]

/// Palabras de un concepto genérico (Bizum, transferencias, recibos…): el «comercio» no es un comercio, así que elegir una
/// categoría para un pago así no debería aplicarse por defecto a todo lo que lleva ese texto.
private let genericPayeeWords: Set<String> = personPaymentWords.union([
    "traspaso", "traspasos", "recibo", "domiciliacion", "adeudo", "cajero", "retirada", "ingreso", "pago", "pagos", "cargo",
    "devolucion", "comision",
])

/// Palabras de un envío A TI MISMO (bolsillos, huchas, cuentas de ahorro): no es una persona aunque diga «transferencia».
private let ownAccountWords: Set<String> = ["ahorro", "ahorros", "hucha", "huchas", "savings", "vault", "pocket", "bolsillo"]

/// Palabras enteras del texto, normalizadas como los comercios (`normalizeMerchant`: sin mayúsculas ni tildes). Es la
/// única normalización de las palabras clave, del pago a persona, de los conceptos genéricos y del aviso.
func foldedWords(_ text: String) -> [String] {
    normalizeMerchant(text).split(separator: " ").map(String.init)
}

/// Prefijos de lector de tarjetas: el texto que empieza así es el cobro de un comercio («SumUp *Bar Sol», «Zettle *Café», «SQ *Tienda»).
private let cardReaderPrefixes: Set<String> = ["sumup", "zettle", "izettle", "sq", "square"]

/// true si el texto empieza por un prefijo de lector de tarjetas y lleva algo detrás («SUMUP *LUCIA» sí; «Sumup» solo no).
func opensWithCardReader(_ text: String?) -> Bool {
    guard let text else { return false }
    let words = foldedWords(text)
    guard words.count > 1, let first = words.first else { return false }
    return cardReaderPrefixes.contains(first)
}

/// true si el texto habla de una cuenta propia («Traspaso a hucha», «To EUR Savings»).
func mentionsOwnAccount(_ text: String?) -> Bool {
    guard let text else { return false }
    return foldedWords(text).contains { ownAccountWords.contains($0) }
}

/// true si el texto dice que es un pago a una persona («Bizum a Ana», «TRANSF A FAVOR DE…», «Envío a Lucía») y no a
/// una cuenta propia. Lo usan la categoría y el concepto de los registros del banco.
func saysPersonPayment(_ text: String?) -> Bool {
    guard let text else { return false }
    let words = foldedWords(text)
    guard !words.contains(where: { ownAccountWords.contains($0) }) else { return false }
    return words.contains { personPaymentWords.contains($0) } || containsRun(words, ["envio", "a"])
}

/// true si hay prueba de que el pago fue a una persona: no es una compra en tienda (`isShop`) y, o bien una fuente lo
/// marcó (`personPayment`: aviso de envío, código de transferencia del banco, «Transfer» de Revolut), o bien el texto
/// del aviso o del banco lo dice («Bizum a Ana», «Transferencia a Laura», «TRANSF A FAVOR DE…», «Enviado a Juan»,
/// «Envío a Lucía»). Se mira también el nombre que dio el banco al enlazar (`bankMerchant`). Un nombre a secas
/// («Manuel García») no prueba nada.
public func isPersonPayment(_ movement: Movement) -> Bool {
    guard movement.kind == .payment, !movement.isShop else { return false }
    // Un envío a tu hucha o cuenta de ahorro no es una persona, aunque una fuente lo marcara como envío.
    guard !mentionsOwnAccount(movement.merchant), !mentionsOwnAccount(movement.bankMerchant) else { return false }
    // Un cobro por lector de tarjetas («SUMUP *…») es una tienda aunque detrás vaya un nombre suelto.
    guard !opensWithCardReader(movement.merchant), !opensWithCardReader(movement.bankMerchant) else { return false }
    return movement.personPayment == true || saysPersonPayment(movement.merchant) || saysPersonPayment(movement.bankMerchant)
}

/// true si el texto del comercio es un concepto genérico («Bizum a Ana», «Transferencia enviada», «Recibo»): palabra
/// entera, sin mayúsculas ni tildes.
public func isGenericPayee(_ merchant: String?) -> Bool {
    guard let merchant else { return false }
    return foldedWords(merchant).contains { genericPayeeWords.contains($0) }
}
