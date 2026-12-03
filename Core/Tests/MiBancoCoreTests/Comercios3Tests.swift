import Foundation
import Testing
@testable import MiBancoCore

// Comercios 3: textos de extracto reales sin código de comercio (MCC), con `isShop` falso o verdadero según lo dé el
// banco. Prefijos de pasarela («HP*», «WL *», «MP*»), centros comerciales y números de tienda detrás de una cadena,
// abreviaturas de farmacia y palabras generales («market», «tcg»). Todos los textos son inventados o genéricos.

private let madrid3: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Europe/Madrid")!
    return c
}()

private func pago(_ merchant: String, isShop: Bool, personPayment: Bool? = nil) -> Movement {
    Movement(
        bank: .rev,
        amountCents: -2_495,
        merchant: merchant,
        kind: .payment,
        source: .bank,
        date: madrid3.date(from: DateComponents(year: 2026, month: 11, day: 18, hour: 12))!,
        isShop: isShop,
        personPayment: personPayment
    )
}

private func categoria(_ movement: Movement) -> SpendingCategory? {
    spendingCategory(of: movement, overrides: [:], subscriptionKeys: [])
}

@Suite struct Comercios3Tests {

    // MARK: Textos que deben tener categoría sin MCC, tanto con `isShop` falso como verdadero

    static let conCategoria: [(text: String, expected: SpendingCategory)] = [
        // Los textos del iPhone del dueño (cuentas de Revolut enlazadas por el banco).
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
        // Más textos de extracto españoles de la misma forma.
        ("GAME 135 MADRID", .compras),
        ("Game Plenilunio", .compras),
        ("GAME XANADU", .compras),
        ("Game Stores Iberia Sl", .compras),
        ("777 - PcComponentes Plenilunio", .compras),
        ("PC COMPONENTES 0012 MURCIA", .compras),
        ("HP*INSTANT-GAMING", .compras),
        ("WWW.GAMIVO.COM", .compras),
        ("Steam Purchase", .compras),
        ("BLIZZARD ENTERTAINMENT", .compras),
        ("PATREON MEMBERSHIP", .suscripciones),
        ("MP*DIA 4421 GETAFE", .supermercado),
        ("DIA 18145 ALCORCON", .supermercado),
        ("ZARA 4521 MADRID", .compras),
        ("MANGO PARQUESUR", .compras),
        ("IKEA 406 SAN SEBASTIAN DE LOS REYES", .compras),
        ("TIGER LA VAGUADA", .compras),
        ("Zara Gran Via 2", .compras),
        ("Primark Gran Via 2", .compras),
        ("Decathlon Plenilunio", .compras),
        ("FARM. DEL CARMEN", .salud),
        ("FCIA. LDA. RUIZ", .salud),
        ("FARMACIA LDO GARCIA 24H", .salud),
        ("SUPERMARKET LOS ANGELES", .supermercado),
        ("MARKET FRESH VALDEMORO", .supermercado),
        ("ALIMENTACION HERMANOS LOPEZ", .supermercado),
        ("SUMUP *CAFETERIA LA PLAZA", .comerFuera),
        ("ZETTLE_*CHURRERIA SAN GINES", .comerFuera),
        ("PAYPAL *ZALANDO", .compras),
        ("CRTM RECARGA ABONO", .transporte),
        ("SUMUP *MAGIC TCG", .compras),
    ]

    @Test func textosRealesSinMCCTienenCategoria() {
        #expect(Self.conCategoria.count >= 13 + 25)
        for (text, expected) in Self.conCategoria {
            // Filas antiguas o sin parecido a una marca: `isShop` falso, sin MCC y sin señal de persona.
            #expect(categoria(pago(text, isShop: false)) == expected, "«\(text)» sin isShop")
            // Filas que el banco marcó como tienda.
            #expect(categoria(pago(text, isShop: true)) == expected, "«\(text)» con isShop")
        }
    }

    // MARK: Casos negativos: personas, nombres y palabras parecidas

    static let negativos: [(text: String, isShop: Bool, personPayment: Bool?, expected: SpendingCategory)] = [
        ("Juan Game", false, true, .personas),
        ("Game 135", false, true, .personas),
        ("Transferencia a Juan Game", false, nil, .personas),
        ("Bizum a Ana Dia 15", false, nil, .personas),
        ("Game of Thrones Tour", false, nil, .sinCategoria),
        ("Zara Lopez Garcia", false, nil, .sinCategoria),
        ("Zara Lopez Garcia", false, true, .personas),
        ("Mango Lopez 12", false, nil, .sinCategoria),
        ("Mango Bar", false, nil, .comerFuera),
        ("Gamesa Energia", false, nil, .sinCategoria),
        ("Marketing Digital Sl", false, nil, .sinCategoria),
        ("Farm Studio", false, nil, .sinCategoria),
        ("Steam Cleaning Services", false, nil, .sinCategoria),
        ("Max 24 Horas", false, nil, .sinCategoria),
        // Bazares y tiendas con el nombre de su dueño: sin MCC no se pueden reconocer, pero NO son Personas.
        ("Wang Lei", false, nil, .sinCategoria),
        ("Zhang Wei", true, nil, .sinCategoria),
        // Dejados a propósito (ver el informe): una barbería sin la palabra ni MCC no se reconoce; «Pc» solo no es
        // PcComponentes.
        ("Royal Gentlemen", false, nil, .sinCategoria),
        // Ronda 1 (C-1): personas sin señal con un alias corto delante y un número, una ciudad o un apellido detrás.
        ("Zara 3 López", false, nil, .sinCategoria),
        ("Game 2 Juan", false, nil, .sinCategoria),
        ("Dia Madrid García", false, nil, .sinCategoria),
        ("BP 28 Pedro", false, nil, .sinCategoria),
        ("Zara Toledo García", false, nil, .sinCategoria),
        ("Zara Toledo", false, nil, .sinCategoria),
        ("Rodilla León María", false, nil, .sinCategoria),
        ("Ana Madrid", false, nil, .sinCategoria),
        ("Luis Valencia", false, nil, .sinCategoria),
        ("Zara 3 López", false, true, .personas),
        ("Rodilla León María", false, true, .personas),
        // Ronda 1 (M-1…M-4).
        ("7-Eleven", false, nil, .sinCategoria),
        ("Time Out Market", false, nil, .sinCategoria),
        ("Black Market Pub", false, nil, .sinCategoria),
        ("Fish Market Bar", false, nil, .comerFuera),
        ("Market Bar", false, nil, .comerFuera),
        ("Media Markt Plenilunio", false, nil, .compras),
        ("Farm. Fresh", false, nil, .sinCategoria),
        ("Farm Fresh", false, nil, .sinCategoria),
        ("Farm. Maria Lopez", false, nil, .salud),
        ("Hotel Gran Via", false, nil, .viajes),
        ("777 - Pc Plenilunio", false, nil, .sinCategoria),
    ]

    @Test func negativosNoSeConfunden() {
        #expect(Self.negativos.count >= 10)
        for c in Self.negativos {
            #expect(categoria(pago(c.text, isShop: c.isShop, personPayment: c.personPayment)) == c.expected, "«\(c.text)»")
        }
    }

    // MARK: Limpieza

    @Test(arguments: [
        ("Hp*gamivo", "gamivo"),
        ("Wl *steam Purchase", "steam purchase"),
        ("Mp**dia 18145", "dia"),
        ("MP*DIA 4421 GETAFE", "dia"),
        ("Sumup *bobaktcg S.l.", "bobaktcg"),
        ("WWW.GAMIVO.COM", "gamivo com"),
        // Los centros comerciales y calles («Gran Via») ya no se pelan de cualquier comercio: solo cuentan tras una
        // cadena (ver `shopContextDomain`).
        ("Game 135 Madrid Plenilunio", "game 135 madrid plenilunio"),
        ("TIGER LA VAGUADA", "tiger la vaguada"),
        ("Zara Gran Via 2", "zara gran via"),
        ("Hotel Gran Via", "hotel gran via"),
        ("777 - Pc Plenilunio", "pc plenilunio"),
        ("777 - PcComponentes Plenilunio", "pccomponentes plenilunio"),
        ("777-PcComponentes", "pccomponentes"),
        ("7-Eleven", "7 eleven"),
        ("1-2-3 Moda", "1 2 3 moda"),
        ("Farm. Fresh", "farm fresh"),
        ("Farm. Maria Lopez", "farmacia maria lopez"),
        ("Fcia Valor Benito", "farmacia valor benito"),
        ("FARM. DEL CARMEN", "farmacia del carmen"),
        // Sin romper lo de antes.
        ("100 MONTADITOS SEVILLA", "100 montaditos"),
        ("Plenilunio", "plenilunio"),
        ("Farm Studio", "farm studio"),
    ] as [(String, String)])
    func limpiezaDePasarelasCentrosYAbreviaturas(_ raw: String, _ expected: String) {
        #expect(cleanMerchantName(raw) == expected, "«\(raw)»")
    }

    // MARK: Directorio: dominios reales nuevos y categoría

    @Test func nuevasEntradasDelDirectorio() {
        let expected: [(String, SpendingCategory)] = [
            ("gamivo.com", .compras), ("instant-gaming.com", .compras), ("blizzard.com", .compras),
            ("patreon.com", .suscripciones), ("crtm.es", .transporte),
        ]
        for (domain, category) in expected {
            #expect(merchantDirectoryDomains.contains(domain), "\(domain)")
            #expect(directoryCategory(forDomain: domain) == category, "\(domain)")
        }
        #expect(merchantDomain(for: "Hp*gamivo", isShop: false) == "gamivo.com")
        #expect(merchantDomain(for: "www.instant-gaming.com*Du", isShop: false) == "instant-gaming.com")
        #expect(merchantDomain(for: "Wl *steam Purchase", isShop: false) == "steampowered.com")
        #expect(merchantDomain(for: "Zala Ndo Pay", isShop: false) == "zalando.es")
        #expect(merchantDomain(for: "App Crtm", isShop: false) == "crtm.es")
        // Una compra en la tienda de Steam es Compras; Steam sigue siendo la misma entrada (y su logo).
        #expect(categoria(pago("STEAMPOWERED", isShop: true)) == .suscripciones)
    }

    // MARK: Lo que da el banco: sin MCC, `isShop` sale del nombre

    @Test func filasDelBancoSinMCC() {
        let rows: [(creditor: String, expected: SpendingCategory)] = [
            ("GAME 135 MADRID PLENILUNIO", .compras),
            ("MP**DIA 18145", .supermercado),
            ("HP*GAMIVO", .compras),
            ("WL *STEAM PURCHASE", .compras),
            ("Royal Gentlemen", .sinCategoria),
            ("Wang Lei", .sinCategoria),
        ]
        let transactions = rows.enumerated().map { i, row in
            EBTransaction(
                transactionAmount: EBAmount(currency: "EUR", amount: "12.50"),
                creditDebitIndicator: "DBIT",
                status: .book,
                entryReference: "c3-\(i)",
                transactionDate: "2026-11-18",
                creditor: EBParty(name: row.creditor)
            )
        }
        let records = bankRecords(from: transactions, bank: .rev, calendar: madrid3)
        #expect(records.count == rows.count)
        for record in records {
            #expect(record.merchantCategoryCode == nil)
            #expect(!record.personPayment)
        }
        var ledger = Ledger()
        _ = ledger.reconcile(records, bank: .rev, channel: .bank, coverage: nil,
                             now: madrid3.date(from: DateComponents(year: 2026, month: 11, day: 20, hour: 9))!,
                             calendar: madrid3)
        for (i, row) in rows.enumerated() {
            let m = ledger.state.movements.first { $0.bankRef == "c3-\(i)" }
            #expect(m.flatMap { categoria($0) } == row.expected, "«\(row.creditor)»")
            #expect(m.map { isPersonPayment($0) } == false, "«\(row.creditor)» no es una persona")
        }
    }
}
