import Foundation
import Testing
@testable import MiBancoCore

// Detalles 2: los menores aplazados de Comercios 3 (N-1 a N-4 y el alias corto con `isShop` verdadero seguido de un
// apellido) y de Saldo 2 (R1: la consulta llegó al banco en cuanto llegan las cabeceras; R2: «mañana» solo si de verdad
// es mañana en el calendario del iPhone). Nombres, textos e importes inventados.

private let madridD2: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Europe/Madrid")!
    return c
}()

private func pagoD2(_ merchant: String, isShop: Bool, mcc: String? = nil, personPayment: Bool? = nil) -> Movement {
    Movement(
        bank: .rev,
        amountCents: -1_995,
        merchant: merchant,
        kind: .payment,
        source: .bank,
        date: madridD2.date(from: DateComponents(year: 2026, month: 11, day: 18, hour: 12))!,
        isShop: isShop,
        personPayment: personPayment,
        merchantCategoryCode: mcc
    )
}

private func categoriaD2(_ movement: Movement) -> SpendingCategory? {
    spendingCategory(of: movement, overrides: [:], subscriptionKeys: [])
}

@Suite struct Detalles2ComerciosTests {

    // MARK: N-1: un número de tienda suelto necesita 2 cifras o más para contar como prueba

    @Test func unaSolaCifraNoEsPruebaDeTienda() {
        for text in ["Zara 2", "Rodilla 1 León", "Zara 3 Toledo", "Game 7"] {
            #expect(categoriaD2(pagoD2(text, isShop: false)) == .sinCategoria, "«\(text)»")
        }
        // Con 2 cifras o más, o con un centro comercial, sigue contando.
        let positivos: [(String, SpendingCategory)] = [
            ("Game 135 Madrid Plenilunio", .compras),
            ("Mp**dia 18145", .supermercado),
            ("BP 28", .transporte),
            ("Zara 2 Plenilunio", .compras),
            ("Game Plenilunio", .compras),
        ]
        for (text, expected) in positivos {
            #expect(categoriaD2(pagoD2(text, isShop: false)) == expected, "«\(text)»")
        }
    }

    // MARK: N-2: «market»/«supermarket» también detrás de otra palabra, sin nada de comer fuera

    @Test func marketDetrasDeOtraPalabra() {
        for text in ["Asia Market", "Euro Market", "Oriental Market", "Bio Supermarket"] {
            #expect(categoriaD2(pagoD2(text, isShop: false)) == .supermercado, "«\(text)»")
            #expect(categoriaD2(pagoD2(text, isShop: true)) == .supermercado, "«\(text)» con isShop")
        }
        let sinCambios: [(String, SpendingCategory)] = [
            ("Time Out Market", .sinCategoria),
            ("Black Market Pub", .sinCategoria),
            ("Fish Market Bar", .comerFuera),
            ("Media Markt Plenilunio", .compras),
            ("Marketing Digital Sl", .sinCategoria),
            ("Marketplace Online", .sinCategoria),
            ("Market Lavenida Apies", .supermercado),
        ]
        for (text, expected) in sinCambios {
            #expect(categoriaD2(pagoD2(text, isShop: false)) == expected, "«\(text)»")
        }
    }

    // MARK: N-3: «Farm.» necesita «Ldo.», «Lda.», «Lcdo.» o un nombre de pila detrás

    @Test func farmSoloConTitular() {
        for text in ["Farm. La Granja", "Farm. El Rancho", "Farm. Del Bosque", "Farm. Fresh"] {
            #expect(categoriaD2(pagoD2(text, isShop: false)) == .sinCategoria, "«\(text)»")
        }
        #expect(cleanMerchantName("Farm. La Granja") == "farm la granja")
        #expect(cleanMerchantName("Farm. El Rancho") == "farm el rancho")
        for text in ["Farm. Ldo. Ruiz", "Farm. Lda. Gómez", "Farm. Lcdo. Pérez", "Farm. Maria Lopez", "FARM. DEL CARMEN"] {
            #expect(categoriaD2(pagoD2(text, isShop: false)) == .salud, "«\(text)»")
        }
        #expect(cleanMerchantName("Farm. Lcdo. Pérez") == "farmacia lcdo perez")
    }

    // MARK: N-4: «Día 15» es una fecha, no la cadena

    @Test func diaConUnNumeroPequenoEsUnaFecha() {
        for text in ["Día 15", "Día 15 Madrid", "Dia 3"] {
            #expect(categoriaD2(pagoD2(text, isShop: false)) == .sinCategoria, "«\(text)»")
            #expect(categoriaD2(pagoD2(text, isShop: true)) != .supermercado, "«\(text)» con isShop")
            #expect(merchantDomain(for: text, isShop: true) == nil, "«\(text)»")
        }
        for text in ["DIA 18145", "Mp**dia 18145", "DIA Madrid 4521", "DIA 18145 ALCORCON"] {
            #expect(categoriaD2(pagoD2(text, isShop: false)) == .supermercado, "«\(text)»")
            #expect(categoriaD2(pagoD2(text, isShop: true)) == .supermercado, "«\(text)» con isShop")
        }
        #expect(merchantDomain(for: "DIA % 0452 MADRID", isShop: true) == "dia.es")
    }

    // MARK: Alias corto con `isShop` verdadero y un apellido detrás

    @Test func aliasCortoConApellidoNoEsLaCadena() {
        for text in ["Zara López", "Mango García", "Zara Toledo García", "Mango Lopez 12", "Game Juan"] {
            #expect(merchantDomain(for: text, isShop: true) == nil, "«\(text)»")
            #expect(categoriaD2(pagoD2(text, isShop: true)) == .sinCategoria, "«\(text)»")
        }
        // Con código de comercio, manda el código.
        #expect(categoriaD2(pagoD2("Zara López", isShop: true, mcc: "5651")) == .compras)
        // Los pagos con tarjeta de verdad siguen casando.
        let tiendas: [(String, String)] = [
            ("ZARA", "zara.com"),
            ("Zara", "zara.com"),
            ("ZARA 3521 MADRID", "zara.com"),
            ("ZARA ES 1234 MADRID", "zara.com"),
            ("Zara Home", "zara.com"),
            ("Zara Gran Via 2", "zara.com"),
            ("MANGO PARQUESUR", "mango.com"),
            ("JYSK DBL IBERIA SLU VALENCIA", "jysk.es"),
            ("IKEA IBERICA SA SAN SEBASTIAN DE LOS REYES", "ikea.com"),
            ("Uber *Trip HELP.UBER.COM", "uber.com"),
        ]
        for (text, domain) in tiendas {
            #expect(merchantDomain(for: text, isShop: true) == domain, "«\(text)»")
        }
        #expect(categoriaD2(pagoD2("ZARA 3521 MADRID", isShop: true)) == .compras)
        // «TIGER LA VAGUADA»: el directorio no la casa por el «la» (como antes); la categoría sale de la cadena con su
        // centro comercial detrás.
        #expect(categoriaD2(pagoD2("TIGER LA VAGUADA", isShop: true)) == .compras)
    }

    @Test func elBancoNoHaceTiendaAUnaPersonaConNombreDeMarca() {
        let rows = ["ZARA LOPEZ", "ZARA"].enumerated().map { i, name in
            EBTransaction(
                transactionAmount: EBAmount(currency: "EUR", amount: "15.00"),
                creditDebitIndicator: "DBIT",
                status: .book,
                entryReference: "d2-\(i)",
                transactionDate: "2026-11-18",
                creditor: EBParty(name: name)
            )
        }
        let records = bankRecords(from: rows, bank: .rev, calendar: madridD2)
        #expect(records.count == 2)
        #expect(records.first?.isShop == false)
        #expect(records.last?.isShop == true)
    }

    @Test func conElOjoCerradoUnaPersonaConNombreDeMarcaSigueOculta() throws {
        let now = madridD2.date(from: DateComponents(year: 2026, month: 11, day: 18, hour: 12))!
        var ledger = Ledger()
        let person = ledger.ingest(.notification(bank: .rev, title: "Zara López", subtitle: nil, body: "Has pagado 12,50 €"),
                                   now: now)
        guard case .stored(let p) = person else { Issue.record("esperaba .stored"); return }
        #expect(!p.isShop)
        #expect(lockScreenMerchant(for: p, hidden: true) == nil)
        #expect(lockScreenCounterparty(for: p) != .shop("Zara López"))

        var other = Ledger()
        let shop = other.ingest(.notification(bank: .rev, title: "ZARA", subtitle: nil, body: "Has pagado 19,95 €"),
                                now: now)
        guard case .stored(let s) = shop else { Issue.record("esperaba .stored"); return }
        #expect(s.isShop)
        #expect(lockScreenMerchant(for: s, hidden: true) == "ZARA")
    }
}

// MARK: - R1: la consulta llegó al banco en cuanto llegan las cabeceras

private struct HeadersThenBodyFails: HTTPTransport {
    let cause: URLError
    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        // Lo que hace el transporte de verdad cuando el cuerpo falla tras recibir las cabeceras.
        throw responseBodyFailure(cause)
    }
}

@Suite struct Detalles2ReachTests {
    private let request = HTTPRequest(method: "GET", url: URL(string: "https://example.invalid/x")!)

    @Test func cabecerasRecibidasYCuerpoSinRedCuenta() async {
        for code in [URLError.Code.notConnectedToInternet, .cannotFindHost, .dataNotAllowed, .timedOut] {
            let recorder = ReachRecorder(HeadersThenBodyFails(cause: URLError(code)))
            do { _ = try await recorder.send(request) } catch {}
            #expect(await recorder.mayHaveReachedBank, "\(code) a mitad del cuerpo cuenta")
        }
    }

    @Test func elFalloDelCuerpoNuncaEsDeLosQueNoSalen() {
        #expect(!errorNeverLeftDevice(responseBodyFailure(URLError(.notConnectedToInternet))))
        #expect(queryReachedBank(answered: false, failure: responseBodyFailure(URLError(.cannotConnectToHost))))
        // La cancelación sigue siendo cancelación.
        #expect((responseBodyFailure(URLError(.cancelled)) as? URLError)?.code == .cancelled)
        #expect(responseBodyFailure(CancellationError()) is CancellationError)
    }

    @Test func sinRedAntesDeLasCabecerasSigueSinContar() async {
        struct NoNetwork: HTTPTransport {
            func send(_ request: HTTPRequest) async throws -> HTTPResponse { throw URLError(.notConnectedToInternet) }
        }
        let recorder = ReachRecorder(NoNetwork())
        do { _ = try await recorder.send(request) } catch {}
        #expect(!(await recorder.mayHaveReachedBank))
    }
}

// MARK: - R2: «mañana» solo si es mañana en el calendario del iPhone

@Suite struct Detalles2NoteTests {
    private func at(_ mo: Int, _ d: Int, _ h: Int, _ mi: Int = 0) -> Date {
        madridD2.date(from: DateComponents(year: 2027, month: mo, day: d, hour: h, minute: mi))!
    }

    private func link(_ entries: [(Date, QuotaKind)]) -> BankLinkInfo {
        var l = BankLinkInfo(connectedAt: at(3, 1, 9), consentValidUntil: at(9, 1, 9))
        for (t, kind) in entries.sorted(by: { $0.0 < $1.0 }) {
            l = l.recordingAttempt(at: t, kind: kind).recordingSuccess(at: t)
        }
        l.historyLoaded = true
        return l
    }

    @Test func laNocheDelCambioDePrimaveraNoDiceManana() {
        // Sábado 27 mar 2027 por la noche: el domingo tiene 23 h, así que 24 h después de las 23:20 es el lunes 00:20.
        let l = link([(at(3, 27, 23, 20), .firstOpen), (at(3, 27, 23, 30), .open), (at(3, 27, 23, 40), .open),
                      (at(3, 27, 23, 50), .manual)])
        let note = bankOpenRefreshNote(link: l, mode: .dailyQuota, now: at(3, 27, 23, 55), calendar: madridD2)
        #expect(note == "Este banco solo deja 4 consultas al día y ya se han hecho las 4. La próxima, "
            + "a partir del lunes a las 00:20, al abrir la app o a mano.")
    }

    @Test func unaNocheNormalSigueDiciendoManana() {
        let l = link([(at(3, 20, 23, 20), .firstOpen), (at(3, 20, 23, 30), .open), (at(3, 20, 23, 40), .open),
                      (at(3, 20, 23, 50), .manual)])
        let note = bankOpenRefreshNote(link: l, mode: .dailyQuota, now: at(3, 20, 23, 55), calendar: madridD2)
        #expect(note == "Este banco solo deja 4 consultas al día y ya se han hecho las 4. La próxima, "
            + "a partir de mañana a las 23:20, al abrir la app o a mano.")
    }
}
