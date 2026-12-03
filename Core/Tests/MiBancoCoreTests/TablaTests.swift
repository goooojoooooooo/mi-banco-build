import Foundation
import Testing
@testable import MiBancoCore

// «Tabla» de comercios: la lista de lo aplazado. Palabras de prueba atadas a SU marca («CONSUM S COOP V», «ALSA BUS»,
// «STEAM GAMES»), la gasolinera «BP ESTACION DE SERVICIO», «pay» fuera de la tabla, «UBER ONE» como cuota, el lector
// de tarjetas «SUMUP *» y las barberías, peluquerías y estéticas en «Salud y cuidado». Nunca una persona en una
// categoría de tienda: cada regla nueva lleva su prueba con un nombre al lado, con el ojo cerrado y con un comercio
// que no cambia. Nombres e importes inventados.

private let madridT: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Europe/Madrid")!
    return c
}()

private let nowT = madridT.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 12))!

private func pagoT(_ merchant: String, isShop: Bool, mcc: String? = nil, personPayment: Bool? = nil) -> Movement {
    Movement(bank: .rev, amountCents: -1_995, merchant: merchant, kind: .payment, source: .bank, date: nowT,
             isShop: isShop, personPayment: personPayment, merchantCategoryCode: mcc)
}

private func categoriaT(_ movement: Movement) -> SpendingCategory? {
    spendingCategory(of: movement, overrides: [:], subscriptionKeys: [])
}

/// Lo que guarda la app de un aviso de pago con este título (sin « en »), o nil si no lo guarda.
private func avisoT(_ title: String) -> Movement? {
    var ledger = Ledger()
    guard case .stored(let m) = ledger.ingest(.notification(bank: .rev, title: title, subtitle: nil,
                                                            body: "Has pagado 12,50 €"), now: nowT) else { return nil }
    return m
}

@Suite struct TablaTests {

    // MARK: Regresión: comercios que ya tienen categoría la conservan (antes y después)

    /// Tomados de las pruebas de hoy (Comercios 3, Detalles 2, comercios de barrio). Valen con `isShop` falso y verdadero.
    static let regresion: [(text: String, expected: SpendingCategory)] = [
        ("Game 135 Madrid Plenilunio", .compras),
        ("Hp*gamivo", .compras),
        ("www.instant-gaming.com*Du", .compras),
        ("Wl *steam Purchase", .compras),
        ("Blizzard Entertainment Ir", .compras),
        ("Patreon* Membersh", .suscripciones),
        ("Sumup *bobaktcg S.l.", .compras),
        ("Fcia Valor Benito", .salud),
        ("Mp**dia 18145", .supermercado),
        ("App Crtm", .transporte),
        ("Zala Ndo Pay", .compras),
        ("Zalando Pay", .compras),
        ("Market Lavenida Apies", .supermercado),
        ("GAME 135 MADRID", .compras),
        ("GAME XANADU", .compras),
        ("Game Stores Iberia Sl", .compras),
        ("777 - PcComponentes Plenilunio", .compras),
        ("PC COMPONENTES 0012 MURCIA", .compras),
        ("MP*DIA 4421 GETAFE", .supermercado),
        ("DIA 18145 ALCORCON", .supermercado),
        ("ZARA 4521 MADRID", .compras),
        ("MANGO PARQUESUR", .compras),
        ("IKEA 406 SAN SEBASTIAN DE LOS REYES", .compras),
        ("TIGER LA VAGUADA", .compras),
        ("Zara Gran Via 2", .compras),
        ("Decathlon Plenilunio", .compras),
        ("FARM. DEL CARMEN", .salud),
        ("FCIA. LDA. RUIZ", .salud),
        ("SUPERMARKET LOS ANGELES", .supermercado),
        ("ALIMENTACION HERMANOS LOPEZ", .supermercado),
        ("SUMUP *CAFETERIA LA PLAZA", .comerFuera),
        ("ZETTLE_*CHURRERIA SAN GINES", .comerFuera),
        ("PAYPAL *ZALANDO", .compras),
        ("CRTM RECARGA ABONO", .transporte),
        ("SUMUP *MAGIC TCG", .compras),
        ("ZARA.COM", .compras),
        ("MANGO OUTLET", .compras),
        ("TEMU.COM", .compras),
        ("DIA EXPRESS", .supermercado),
        ("BP ESTACION 123", .transporte),
        ("UBER EATS", .comerFuera),
        ("O2 ONLINE", .casa),
        ("EL RINCON DE PEPE BAR", .comerFuera),
        ("Taberna La Concha", .comerFuera),
        ("BAZAR CHEN", .compras),
        ("Tintorería Express", .casa),
        ("Farmacia 24 Horas", .salud),
        ("Parking 24 Horas", .transporte),
        ("Mango Bar", .comerFuera),
        ("Hotel Gran Via", .viajes),
        ("Media Markt Plenilunio", .compras),
        ("Farm. Maria Lopez", .salud),
        // Ronda 1 (I-1): el artículo «unas» no quita la categoría que ya tenía el comercio.
        ("Unas Entradas", .ocio),
        ("Hotel Unas Vistas", .viajes),
    ]

    @Test func losComerciosDeHoyConservanSuCategoria() {
        #expect(Self.regresion.count >= 40)
        for (text, expected) in Self.regresion {
            #expect(categoriaT(pagoT(text, isShop: false)) == expected, "«\(text)» sin isShop")
            #expect(categoriaT(pagoT(text, isShop: true)) == expected, "«\(text)» con isShop")
        }
    }

    // MARK: 1. Palabras de prueba atadas a su marca

    static let marcas: [(text: String, domain: String)] = [
        ("CONSUM S COOP V", "consum.es"),
        ("CONSUM SCOOP V VALENCIA", "consum.es"),
        ("CONSUM S.COOP.V. VALENCIA", "consum.es"),
        ("H&M HENNES & MAURITZ", "hm.com"),
        ("HM HENNES MAURITZ", "hm.com"),
        ("H&M HENNES & MAURITZ SL", "hm.com"),
        ("PRIMOR PERFUMERIAS", "primor.eu"),
        ("PRIMOR PERFUMERIA", "primor.eu"),
        ("ALSA BUS", "alsa.es"),
        ("ALSA AUTOBUSES", "alsa.es"),
        ("SHELL KM 12", "shell.es"),
        ("DIA MAXI", "dia.es"),
        ("STEAM GAMES", "steampowered.com"),
    ]

    @Test func lasPalabrasDeSuMarcaPruebanLaTienda() {
        for (text, domain) in Self.marcas {
            #expect(merchantDomain(for: text, isShop: true) == domain, "«\(text)»")
            #expect(categoriaT(pagoT(text, isShop: true)) == directoryCategory(forDomain: domain), "«\(text)» con isShop")
        }
        // Sin `isShop` (filas antiguas), la regla sin señal también las reconoce (nunca una suscripción).
        for text in ["CONSUM S COOP V", "CONSUM S.COOP.V. VALENCIA", "H&M HENNES & MAURITZ", "PRIMOR PERFUMERIAS",
                     "ALSA BUS", "ALSA AUTOBUSES", "SHELL KM 12", "DIA MAXI"] {
            let domain = Self.marcas.first { $0.text == text }!.domain
            #expect(categoriaT(pagoT(text, isShop: false)) == directoryCategory(forDomain: domain), "«\(text)» sin isShop")
        }
        #expect(categoriaT(pagoT("STEAM GAMES", isShop: false)) == .sinCategoria)
    }

    @Test func lasPalabrasDeUnaMarcaNoValenParaOtra() {
        // Atadas a su marca, no globales: detrás de otro alias corto siguen siendo una palabra de persona.
        for text in ["Zara Games", "Zara Km", "Tiger Maxi", "Mango Hennes", "Game Autobuses", "Zara S Coop V",
                     "Mango Perfumeria", "Mango Bus"] {
            #expect(merchantDomain(for: text, isShop: true) == nil, "«\(text)»")
            #expect(merchantDomain(for: text, isShop: false) == nil, "«\(text)»")
        }
        for text in ["Zara Games", "Zara Km", "Tiger Maxi", "Mango Hennes", "Game Autobuses", "Zara S Coop V"] {
            #expect(categoriaT(pagoT(text, isShop: true)) == .sinCategoria, "«\(text)»")
        }
    }

    @Test func unNombreAlLadoDeLaPalabraNoEsLaTienda() {
        let nombres = ["Lucia Games", "Bus Martinez", "Alsa Bus Martinez", "Steam Games Lucia", "Dia Maxi Lopez",
                       "Shell Km Garcia", "Consum S Coop V Lucia", "Hm Hennes Lucia"]
        for text in nombres {
            #expect(merchantDomain(for: text, isShop: true) == nil, "«\(text)»")
            #expect(merchantDomain(for: text, isShop: false) == nil, "«\(text)»")
        }
        for text in ["Lucia Games", "Steam Games Lucia", "Dia Maxi Lopez", "Shell Km Garcia", "Consum S Coop V Lucia",
                     "Hm Hennes Lucia"] {
            #expect(categoriaT(pagoT(text, isShop: false)) == .sinCategoria, "«\(text)»")
            #expect(categoriaT(pagoT(text, isShop: true)) == .sinCategoria, "«\(text)» con isShop")
            #expect(categoriaT(pagoT(text, isShop: false, personPayment: true)) == .personas, "«\(text)» persona")
        }
        // Como hoy: la palabra clave «bus» de siempre (Transporte), sin dominio ni logo de Alsa.
        #expect(categoriaT(pagoT("Bus Martinez", isShop: false)) == .transporte)
    }

    @Test func conElOjoCerradoElNombreNoSeEnsena() {
        // Personas o nombres al lado de una palabra de marca: el aviso no las guarda como tienda y no las enseña.
        for title in ["Lucia Games", "Bus Martinez", "Alsa Bus Martinez", "Steam Games Lucia", "Dia Maxi Lopez",
                      "Consum S Coop V Lucia", "SUMUP *LUCIA MARTIN", "SumUp *Lucia"] {
            guard let m = avisoT(title) else { Issue.record("esperaba .stored para «\(title)»"); continue }
            #expect(!m.isShop, "«\(title)»")
            #expect(lockScreenMerchant(for: m, hidden: true) == nil, "«\(title)»")
            #expect(alertText(for: m, balance: nil, estimated: false, hidden: true).title == "Pago", "«\(title)»")
        }
        // Las tiendas con su palabra: el aviso las guarda como tienda y el ojo cerrado dice dónde.
        for title in ["ALSA BUS", "STEAM GAMES", "DIA MAXI", "CONSUM S COOP V", "PRIMOR PERFUMERIAS",
                      "H&M HENNES & MAURITZ"] {
            guard let m = avisoT(title) else { Issue.record("esperaba .stored para «\(title)»"); continue }
            #expect(m.isShop, "«\(title)»")
            #expect(lockScreenMerchant(for: m, hidden: true) == title, "«\(title)»")
        }
        // Un movimiento sin `isShop` con un nombre al lado: sin nombre encima del bloqueo.
        for text in ["Lucia Games", "Bus Martinez", "SUMUP *LUCIA MARTIN"] {
            #expect(lockScreenCounterparty(for: pagoT(text, isShop: false)) == .unnamed, "«\(text)»")
        }
    }

    // MARK: 2. «BP ESTACION DE SERVICIO»

    @Test func bpEstacionDeServicioEsCombustible() {
        for text in ["BP ESTACION DE SERVICIO", "BP ESTACIÓN DE SERVICIO", "Bp Estación de Servicio",
                     "BP ESTACION DE SERVICIO 1234", "BP ESTACION DE SERVICIO 0457 MADRID"] {
            #expect(merchantDomain(for: text, isShop: true) == "bp.com", "«\(text)»")
            #expect(categoriaT(pagoT(text, isShop: true)) == .transporte, "«\(text)» con isShop")
            #expect(categoriaT(pagoT(text, isShop: false)) == .transporte, "«\(text)» sin isShop")
        }
        // Una persona con «Bp» delante sigue sin ser la gasolinera.
        #expect(merchantDomain(for: "Bp Lucia", isShop: true) == nil)
        #expect(categoriaT(pagoT("Bp Lucia", isShop: true)) == .sinCategoria)
    }

    // MARK: 3. «pay» fuera de la tabla

    @Test func applePaySoloNoEsUnaSuscripcion() {
        #expect(merchantDomain(for: "APPLE PAY", isShop: true) == nil)
        for isShop in [false, true] {
            #expect(categoriaT(pagoT("APPLE PAY", isShop: isShop)) == .sinCategoria, "isShop \(isShop)")
        }
        // Lo que estaba bien sigue igual.
        #expect(categoriaT(pagoT("MERCADONA APPLE PAY", isShop: true)) == .supermercado)
        #expect(categoriaT(pagoT("APPLE.COM/BILL", isShop: true)) == .suscripciones)
        #expect(categoriaT(pagoT("APPLE", isShop: true)) == .suscripciones)
        #expect(categoriaT(pagoT("Zalando Pay", isShop: false)) == .compras)
        #expect(categoriaT(pagoT("Zala Ndo Pay", isShop: true)) == .compras)
        // «Apple Lucia Pay» ni «Apple Pay Lucia»: nunca la marca.
        #expect(merchantDomain(for: "APPLE PAY LUCIA", isShop: true) == nil)
    }

    // MARK: 4. «UBER ONE» es una cuota

    @Test func uberOneEsUnaSuscripcion() {
        #expect(merchantDomain(for: "UBER ONE", isShop: true) == "uber.com")
        for isShop in [false, true] {
            #expect(categoriaT(pagoT("UBER ONE", isShop: isShop)) == .suscripciones, "isShop \(isShop)")
            #expect(categoriaT(pagoT("UBER", isShop: isShop)) == .transporte, "isShop \(isShop)")
            #expect(categoriaT(pagoT("UBER TRIP", isShop: isShop)) == .transporte, "isShop \(isShop)")
            #expect(categoriaT(pagoT("UBER *TRIP HELP.UBER.COM", isShop: isShop)) == .transporte, "isShop \(isShop)")
            #expect(categoriaT(pagoT("UBER EATS", isShop: isShop)) == .comerFuera, "isShop \(isShop)")
        }
    }

    // MARK: 5. Lo aplazado de la revisión (N-1, N-2, «Fcia»)

    @Test func unaCifraSolaNoPruebaNada() {
        for text in ["Zara 2", "Game 7", "DIA 3", "Mango 5"] {
            #expect(merchantDomain(for: text, isShop: true) == nil, "«\(text)»")
            for isShop in [false, true] {
                #expect(categoriaT(pagoT(text, isShop: isShop)) == .sinCategoria, "«\(text)» isShop \(isShop)")
            }
        }
        #expect(categoriaT(pagoT("Zara 12", isShop: true)) == .compras)
        #expect(categoriaT(pagoT("Zara 2 Plenilunio", isShop: false)) == .compras)
    }

    @Test func mercadosDeBarrio() {
        for text in ["Asia Market", "Euro Market", "Bio Supermarket"] {
            for isShop in [false, true] {
                #expect(categoriaT(pagoT(text, isShop: isShop)) == .supermercado, "«\(text)» isShop \(isShop)")
            }
        }
        for text in ["Market Bar", "Food Market Restaurante"] {
            #expect(categoriaT(pagoT(text, isShop: false)) == .comerFuera, "«\(text)»")
        }
    }

    @Test func fciaDelanteEsFarmacia() {
        for text in ["Fcia. Central", "Fcia Lopez 24H", "FCIA. CENTRAL", "fcia lopez"] {
            for isShop in [false, true] {
                #expect(categoriaT(pagoT(text, isShop: isShop)) == .salud, "«\(text)» isShop \(isShop)")
            }
        }
        // «Farm.» sin titular sigue igual.
        #expect(categoriaT(pagoT("Farm. La Granja", isShop: false)) == .sinCategoria)
    }

    // MARK: 6. La lista del dueño

    @Test func gameConCentroComercial() {
        for text in ["GAME PLENILUNIO", "GAME LA VAGUADA", "GAME PARQUESUR", "GAME ISLAZUL", "GAME GRAN VIA"] {
            for isShop in [false, true] {
                #expect(categoriaT(pagoT(text, isShop: isShop)) == .compras, "«\(text)» isShop \(isShop)")
            }
        }
    }

    @Test func lasTiendasDeJuegosDelBancoTienenCategoria() {
        let rows: [(creditor: String, expected: SpendingCategory)] = [
            ("GAMIVO", .compras), ("HP*GAMIVO", .compras), ("INSTANT GAMING", .compras), ("STEAM", .suscripciones),
            ("STEAMPOWERED", .suscripciones), ("WL *STEAM PURCHASE", .compras), ("BLIZZARD", .compras),
            ("BATTLE.NET", .compras), ("PATREON* MEMBERSHIP", .suscripciones), ("APP CRTM", .transporte),
            ("CRTM", .transporte),
        ]
        let transactions = rows.enumerated().map { i, row in
            EBTransaction(
                transactionAmount: EBAmount(currency: "EUR", amount: "9.99"),
                creditDebitIndicator: "DBIT",
                status: .book,
                entryReference: "tb-\(i)",
                transactionDate: "2026-12-01",
                creditor: EBParty(name: row.creditor)
            )
        }
        let records = bankRecords(from: transactions, bank: .rev, calendar: madridT)
        #expect(records.count == rows.count)
        var ledger = Ledger()
        _ = ledger.reconcile(records, bank: .rev, channel: .bank, coverage: nil, now: nowT, calendar: madridT)
        for (i, row) in rows.enumerated() {
            let m = ledger.state.movements.first { $0.bankRef == "tb-\(i)" }
            let category = m.flatMap { categoriaT($0) }
            #expect(category == row.expected, "«\(row.creditor)»")
            #expect(category != .sinCategoria, "«\(row.creditor)»")
        }
    }

    @Test func patreonYCrtm() {
        for text in ["Patreon", "PATREON* MEMBERSHIP"] {
            for isShop in [false, true] {
                #expect(categoriaT(pagoT(text, isShop: isShop)) == .suscripciones, "«\(text)» isShop \(isShop)")
            }
        }
        for text in ["App Crtm", "APP CRTM", "CRTM"] {
            for isShop in [false, true] {
                #expect(categoriaT(pagoT(text, isShop: isShop)) == .transporte, "«\(text)» isShop \(isShop)")
            }
        }
    }

    @Test func elLectorDeTarjetasEsUnaTiendaNuncaUnaPersona() {
        // Lo que sigue al prefijo decide la categoría.
        #expect(categoriaT(pagoT("SumUp *Cafeteria Sol", isShop: false)) == .comerFuera)
        #expect(categoriaT(pagoT("SUMUP *ZAPATERIA PASO", isShop: false)) == .compras)
        // Una palabra suelta detrás es un comercio que no se conoce: «Sin categoría», nunca «Personas».
        for text in ["SUMUP *LUCIA MARTIN", "SumUp *Lucia", "SUMUP *KIOSKO"] {
            for isShop in [false, true] {
                #expect(categoriaT(pagoT(text, isShop: isShop)) == .sinCategoria, "«\(text)» isShop \(isShop)")
            }
            #expect(categoriaT(pagoT(text, isShop: false, personPayment: true)) == .sinCategoria, "«\(text)» con marca")
            #expect(!isPersonPayment(pagoT(text, isShop: false, personPayment: true)), "«\(text)»")
        }
        // Sin el prefijo, la señal de persona manda como siempre.
        #expect(categoriaT(pagoT("Lucia Martin", isShop: false, personPayment: true)) == .personas)
        #expect(categoriaT(pagoT("Bizum a Lucia Martin", isShop: false)) == .personas)
    }

    @Test func dejadosAPropositoSinCategoria() {
        #expect(categoriaT(pagoT("777 - Pc Plenilunio", isShop: false)) == .sinCategoria)
        #expect(categoriaT(pagoT("777 - Pc Plenilunio", isShop: true)) == .sinCategoria)
        // Nombre enmascarado en una fila antigua: no se adivina.
        #expect(categoriaT(pagoT("Mp**dia", isShop: false)) == .sinCategoria)
    }

    // MARK: 7. «Salud y cuidado»: barberías, peluquerías y estéticas

    @Test func elTituloCambiaYElIdentificadorNo() throws {
        #expect(SpendingCategory.salud.displayName == "Salud y cuidado")
        #expect(SpendingCategory.salud.rawValue == "salud")
        #expect(SpendingCategory.salud.symbolName == "cross.case")
        struct Guardado: Codable { let c: SpendingCategory }
        let leido = try JSONDecoder().decode(Guardado.self, from: Data(#"{"c":"salud"}"#.utf8))
        #expect(leido.c == .salud)
        let escrito = String(decoding: try JSONEncoder().encode(Guardado(c: .salud)), as: UTF8.self)
        #expect(escrito == #"{"c":"salud"}"#)
    }

    @Test func barberiasPeluqueriasYEsteticas() {
        for text in ["Barbería Kike", "BARBERIA EL CORTE", "Barbershop Royal", "Royal Barber", "Barber Shop Centro",
                     "Peluquería Marisa", "PELUQUEROS UNISEX", "Estética Sol", "Centro de Estetica Luna",
                     "Manicura Express", "Uñas Bonitas", "Salon de Uñas Lucia", "SUMUP *PELUQUERIA ESTILO"] {
            for isShop in [false, true] {
                #expect(categoriaT(pagoT(text, isShop: isShop)) == .salud, "«\(text)» isShop \(isShop)")
            }
        }
        for mcc in ["7230", "7297", "7298"] {
            #expect(mccCategory(mcc) == .salud, "\(mcc)")
            #expect(categoriaT(pagoT("Royal Gentlemen", isShop: true, mcc: mcc)) == .salud, "\(mcc)")
        }
        // Sin palabra ni MCC, como hoy.
        #expect(categoriaT(pagoT("Royal Gentlemen", isShop: false)) == .sinCategoria)
    }

    @Test func unApellidoNoEsUnaBarberiaNiUnaManicura() {
        // «Uñas» y «Barber» también son palabras de un nombre: con un nombre de pila al lado no cuentan.
        for text in ["Lucia Unas", "Unas Garcia Lucia", "Lucia Barber", "Garcia Barber Lucia", "Kike Barber"] {
            #expect(categoriaT(pagoT(text, isShop: false)) == .sinCategoria, "«\(text)»")
            #expect(categoriaT(pagoT(text, isShop: true)) == .sinCategoria, "«\(text)» con isShop")
            #expect(categoriaT(pagoT(text, isShop: false, personPayment: true)) == .personas, "«\(text)» persona")
        }
        // En un pago a una persona, las palabras de un local no cuentan (como «Bizum a Juan Horno»).
        for text in ["Bizum a Ana Peluqueria", "Bizum a Lucia Barber", "Transferencia a Ana Estetica",
                     "Bizum a Lucia Unas"] {
            #expect(categoriaT(pagoT(text, isShop: false)) == .personas, "«\(text)»")
        }
        // Un comercio que ya tenía categoría no cambia.
        #expect(categoriaT(pagoT("Clinica Dental Sol", isShop: false)) == .salud)
        #expect(categoriaT(pagoT("Bar Manolo", isShop: false)) == .comerFuera)
        // Con el ojo cerrado, una barbería sin dominio no enseña el nombre (como cualquier comercio desconocido).
        #expect(lockScreenCounterparty(for: pagoT("Lucia Barber", isShop: false)) == .unnamed)
    }

    // MARK: Ronda 1: «unas» como artículo y «Barber» como apellido

    /// I-1 e I-2: lo que daba cada texto antes de la Tabla (el artículo «unas» y el apellido «Barber» no son una
    /// peluquería), con `isShop` falso y verdadero.
    static let articuloYApellido: [(text: String, expected: SpendingCategory)] = [
        ("Unas Entradas", .ocio),
        ("Unas entradas cine", .ocio),
        ("Hotel Unas Vistas", .viajes),
        ("Unas Cañas", .sinCategoria),
        ("Por Unas Tapas", .comerFuera),
        ("Barber Marti Joan", .sinCategoria),
        ("BARBER GARCIA, PAU", .sinCategoria),
        ("Barber García López", .sinCategoria),
        ("Barber Marti Vicent", .sinCategoria),
        ("Garcia Barber", .sinCategoria),
        ("Pau Barber", .sinCategoria),
        ("Xavi Barber Marti", .sinCategoria),
    ]

    @Test func elArticuloYElApellidoNoSonSaludYCuidado() {
        for (text, expected) in Self.articuloYApellido {
            #expect(categoriaT(pagoT(text, isShop: false)) == expected, "«\(text)» sin isShop")
            #expect(categoriaT(pagoT(text, isShop: true)) == expected, "«\(text)» con isShop")
        }
        // Con señal de persona, la persona.
        for text in ["Barber Marti Joan", "BARBER GARCIA, PAU", "Barber García López", "Garcia Barber"] {
            #expect(categoriaT(pagoT(text, isShop: false, personPayment: true)) == .personas, "«\(text)»")
        }
    }

    /// Las formas de tienda que siguen valiendo.
    static let tiendasDeCuidado = [
        "Royal Barber", "Kings Barber", "The Barber", "Barber Shop Ruzafa", "BARBER SHOP CENTRO", "Barbershop Royal",
        "Barbería El Corte", "Salon de Uñas Bella", "Centro de Unas Bella", "Estudio de Uñas Glam", "Uñas Bonitas",
        "UÑAS GLAM", "Uñas Lucia",
    ]

    @Test func lasTiendasDeCuidadoSiguenSiendoSaludYCuidado() {
        for text in Self.tiendasDeCuidado {
            #expect(categoriaT(pagoT(text, isShop: false)) == .salud, "«\(text)» sin isShop")
            #expect(categoriaT(pagoT(text, isShop: true)) == .salud, "«\(text)» con isShop")
        }
        // En un pago a una persona, ni la palabra ni la «ñ» cuentan.
        for text in ["Bizum a Ana Uñas", "Bizum a Pau Royal Barber", "Transferencia a Joan Barber Shop"] {
            #expect(categoriaT(pagoT(text, isShop: false)) == .personas, "«\(text)»")
        }
    }

    @Test func conElOjoCerradoUnApellidoBarberNoSeEnsena() {
        for title in ["Barber Marti Pau", "BARBER GARCIA, PAU", "Barber Marti Joan"] {
            guard let m = avisoT(title) else { Issue.record("esperaba .stored para «\(title)»"); continue }
            #expect(!m.isShop, "«\(title)»")
            #expect(lockScreenMerchant(for: m, hidden: true) == nil, "«\(title)»")
            #expect(alertText(for: m, balance: nil, estimated: false, hidden: true).title == "Pago", "«\(title)»")
            #expect(categoriaT(m) == .sinCategoria, "«\(title)»")
        }
        #expect(lockScreenCounterparty(for: pagoT("Barber Marti Pau", isShop: false)) == .unnamed)
    }

    // MARK: 8. La cola sin pelar siempre empieza por el nombre limpio

    @Test func elNombreLimpioEsElPrincipioDeLaColaSinPelar() {
        var corpus = Self.regresion.map(\.text) + Self.marcas.map(\.text)
        corpus += ["APPLE.COM/BILL", "APPLE.COM/BILL *SPOTIFY", "Zara León", "Zara López SL", "ZARA S.L. MADRID",
                   "CONSUM SCOOP VALENCIA", "AMZN Mktp ES*2K4", "GOOGLE *Play", "PAYPAL *1234", "Uber BV", "*", "",
                   "BP ESTACION DE SERVICIO 1234", "Mp**dia", "777 - Pc Plenilunio", "1-2-3 Moda", "Todo a 100"]
        for text in corpus {
            let names = cleanedMerchantTokens(text)
            #expect(names.unpeeled.starts(with: names.cleaned), "«\(text)»")
        }
    }
}
