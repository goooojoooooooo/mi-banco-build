import Foundation
import Testing
@testable import MiBancoCore

// Detalles 2, ronda 1: la regla precisa del alias corto sin código de comercio (MCC). Detrás del alias, sobre las
// palabras SIN pelar: prueba (número de 2 cifras o más, centro comercial, palabra de canal o línea de la marca),
// neutra (ciudad, país, forma jurídica, una cifra) o persona (un nombre de pila o cualquier otra palabra sin cifra).
// Casa sin nada detrás, o sin ninguna palabra de persona y con al menos una prueba. «Día 15» con tilde o en minúsculas
// es una fecha; «DIA 15» es el súper. Nombres e importes inventados.

private let madridR1: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Europe/Madrid")!
    return c
}()

private let nowR1 = madridR1.date(from: DateComponents(year: 2026, month: 11, day: 18, hour: 12))!

private func pagoR1(_ merchant: String, isShop: Bool, mcc: String? = nil) -> Movement {
    Movement(bank: .rev, amountCents: -1_995, merchant: merchant, kind: .payment, source: .bank, date: nowR1,
             isShop: isShop, merchantCategoryCode: mcc)
}

private func categoriaR1(_ movement: Movement) -> SpendingCategory? {
    spendingCategory(of: movement, overrides: [:], subscriptionKeys: [])
}

@Suite struct Detalles2Ronda1Tests {

    static let tiendas: [(text: String, domain: String)] = [
        ("ZARA", "zara.com"),
        ("ZARA 3521 MADRID", "zara.com"),
        ("ZARA.COM", "zara.com"),
        ("MANGO OUTLET", "mango.com"),
        ("TEMU.COM", "temu.com"),
        ("DIA EXPRESS", "dia.es"),
        ("BP ESTACION 123", "bp.com"),
        // «UBER ONE» (una cuota, Suscripciones) y «APPLE PAY» («pay» ya no es prueba): ver `TablaTests`.
        ("UBER EATS", "ubereats.com"),
        ("O2 ONLINE", "o2online.es"),
        ("TIGER LA VAGUADA", "flyingtiger.com"),
    ]

    static let personas = [
        "Zara López", "Mango García", "Zara León", "Mango Soria", "Zara Toledo", "Zara 2", "Game Juan", "ZARA MADRID",
        "Zara Online López",
    ]

    @Test func lasTiendasCasanConCualquierIsShop() {
        for (text, domain) in Self.tiendas {
            #expect(merchantDomain(for: text, isShop: true) == domain, "«\(text)»")
            let category = directoryCategory(forDomain: domain)
            #expect(categoriaR1(pagoR1(text, isShop: true)) == category, "«\(text)» con isShop")
            // Sin `isShop`: la regla sin señal (necesita algo detrás y nunca da una suscripción).
            let alone = text == "ZARA"
            let expected = (alone || category == .suscripciones) ? SpendingCategory.sinCategoria : category
            #expect(categoriaR1(pagoR1(text, isShop: false)) == expected, "«\(text)» sin isShop")
        }
    }

    @Test func lasPersonasNoCasanConNingunIsShop() {
        for text in Self.personas {
            #expect(merchantDomain(for: text, isShop: true) == nil, "«\(text)»")
            #expect(merchantDomain(for: text, isShop: false) == nil, "«\(text)»")
            #expect(categoriaR1(pagoR1(text, isShop: true)) == .sinCategoria, "«\(text)» con isShop")
            #expect(categoriaR1(pagoR1(text, isShop: false)) == .sinCategoria, "«\(text)» sin isShop")
        }
        // Con código de comercio, como antes: manda el código.
        #expect(categoriaR1(pagoR1("Zara León", isShop: true, mcc: "5651")) == .compras)
        #expect(merchantDomain(for: "Zara", isShop: false) == nil)
    }

    @Test func elBancoGuardaElIsShopCorrecto() {
        let names = ["ZARA.COM", "TEMU.COM", "MANGO OUTLET", "DIA EXPRESS", "Zara León", "Zara 2", "ZARA MADRID", "Zara López"]
        let shops: Set<String> = ["ZARA.COM", "TEMU.COM", "MANGO OUTLET", "DIA EXPRESS"]
        let rows = names.enumerated().map { i, name in
            EBTransaction(
                transactionAmount: EBAmount(currency: "EUR", amount: "15.00"),
                creditDebitIndicator: "DBIT",
                status: .book,
                entryReference: "r1-\(i)",
                transactionDate: "2026-11-18",
                creditor: EBParty(name: name)
            )
        }
        let records = bankRecords(from: rows, bank: .rev, calendar: madridR1)
        #expect(records.count == names.count)
        for (record, name) in zip(records, names) {
            #expect(record.isShop == shops.contains(name), "«\(name)»")
        }
    }

    @Test func elAvisoGuardaElIsShopCorrectoYElOjoCerradoOcultaALasPersonas() {
        for title in ["TEMU.COM", "ZARA.COM", "MANGO OUTLET"] {
            var ledger = Ledger()
            guard case .stored(let m) = ledger.ingest(.notification(bank: .rev, title: title, subtitle: nil,
                                                                    body: "Has pagado 12,50 €"), now: nowR1) else {
                Issue.record("esperaba .stored para «\(title)»"); continue
            }
            #expect(m.isShop, "«\(title)»")
            #expect(lockScreenMerchant(for: m, hidden: true) == title, "«\(title)»")
        }
        for title in ["Zara López", "Mango García", "Zara León", "Mango Soria", "Zara Toledo", "Game Juan", "ZARA MADRID",
                      "Zara Online López"] {
            var ledger = Ledger()
            guard case .stored(let m) = ledger.ingest(.notification(bank: .rev, title: title, subtitle: nil,
                                                                    body: "Has pagado 12,50 €"), now: nowR1) else {
                Issue.record("esperaba .stored para «\(title)»"); continue
            }
            #expect(!m.isShop, "«\(title)»")
            #expect(lockScreenMerchant(for: m, hidden: true) == nil, "«\(title)»")
        }
    }

    // MARK: Una forma jurídica detrás prueba la tienda; un alias con cifra no es un nombre

    @Test func formaJuridicaDetrasEsPrueba() {
        let tiendas: [(String, String)] = [
            ("CONSUM S COOP VALENCIA", "consum.es"),
            ("CONSUM SCOOP", "consum.es"),
            ("ZARA SA MADRID", "zara.com"),
            ("ZARA S A", "zara.com"),
            ("MANGO SC", "mango.com"),
            ("GAME CB", "game.es"),
            ("ZARA S.L.", "zara.com"),
            ("ZARA SLU", "zara.com"),
        ]
        for (text, domain) in tiendas {
            #expect(merchantDomain(for: text, isShop: true) == domain, "«\(text)»")
        }
        #expect(categoriaR1(pagoR1("CONSUM S COOP VALENCIA", isShop: true)) == .supermercado)
        // Una persona gana aunque haya forma jurídica.
        for text in ["Zara López SL", "Zara López S A", "Mango García SC"] {
            #expect(merchantDomain(for: text, isShop: true) == nil, "«\(text)»")
            #expect(categoriaR1(pagoR1(text, isShop: true)) == .sinCategoria, "«\(text)»")
        }
    }

    @Test func unAliasConCifraNoEsUnNombre() {
        #expect(merchantDomain(for: "O2 MADRID", isShop: true) == "o2online.es")
        #expect(categoriaR1(pagoR1("O2 MADRID", isShop: true)) == .casa)
        // Sin cifra, una ciudad sola sigue sin bastar.
        #expect(merchantDomain(for: "RODILLA MADRID", isShop: true) == nil)
        #expect(merchantDomain(for: "Zara León", isShop: true) == nil)
    }

    // MARK: N-4 con el texto original

    @Test func diaConTildeOEnMinusculasEsFechaYEnMayusculasEsElSuper() {
        for text in ["Día 15", "día 15", "Día 15 Madrid", "dia 3"] {
            #expect(categoriaR1(pagoR1(text, isShop: false)) == .sinCategoria, "«\(text)»")
            #expect(categoriaR1(pagoR1(text, isShop: true)) != .supermercado, "«\(text)» con isShop")
        }
        for text in ["DIA 15", "DIA 15 MADRID"] {
            #expect(categoriaR1(pagoR1(text, isShop: false)) == .supermercado, "«\(text)»")
            #expect(categoriaR1(pagoR1(text, isShop: true)) == .supermercado, "«\(text)» con isShop")
        }
    }

    // MARK: Menores

    @Test func farmConDoctorOHermanos() {
        for text in ["Farm. Dr. Pérez", "Farm. Dra. Gómez", "Farm. Hnos. Ruiz"] {
            #expect(categoriaR1(pagoR1(text, isShop: false)) == .salud, "«\(text)»")
        }
        #expect(categoriaR1(pagoR1("Farm. La Granja", isShop: false)) == .sinCategoria)
    }

    @Test func blackMarketYNightMarketNoSonSuper() {
        for text in ["Black Market", "Night Market"] {
            #expect(categoriaR1(pagoR1(text, isShop: false)) != .supermercado, "«\(text)»")
        }
        #expect(categoriaR1(pagoR1("Asia Market", isShop: false)) == .supermercado)
    }

    @Test func elTopeDeTamanoTambienEsRespondida() async {
        struct TooLarge: HTTPTransport {
            func send(_ request: HTTPRequest) async throws -> HTTPResponse { throw URLError(.dataLengthExceedsMaximum) }
        }
        let recorder = ReachRecorder(TooLarge())
        do { _ = try await recorder.send(HTTPRequest(method: "GET", url: URL(string: "https://example.invalid/x")!)) } catch {}
        #expect(await recorder.answered)
    }
}
