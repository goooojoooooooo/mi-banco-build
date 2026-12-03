import Foundation
import Testing
@testable import MiBancoCore

// Seguridad como en las apps profesionales (estudio C-3, C-5, C-7 y la copia de antes de restaurar). Todos los textos
// son inventados: ningún código, importe, comercio ni persona real.

private let cal: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Europe/Madrid")!
    return c
}()

private func dic(_ day: Int, _ hour: Int = 12) -> Date {
    cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
}

private func tempDirectory() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("seguridad-pro-\(UUID().uuidString)")
}

@Suite struct SeguridadProTests {
    // MARK: - C-5: los códigos de un solo uso no se guardan

    /// Aviso con palabras de seguridad y un código: queda sin leer, pero sin el código.
    @Test func codigoSoloNoSeGuardaTalCual() {
        var ledger = Ledger()
        let body = "Tu código de verificación es 482913. Si no reconoces esta operación, contacta con nosotros."
        _ = ledger.ingest(.notification(bank: .rev, title: "Banco de prueba", subtitle: nil, body: body), now: dic(1))
        #expect(ledger.state.unread.count == 1, "el aviso debe quedar sin leer")
        let text = ledger.state.unread.first?.text ?? ""
        #expect(!text.contains("482913"))
        #expect(text.contains(verificationCodeMask))
        #expect(text.contains("Si no reconoces esta operación"))
    }

    /// Código e importe en el mismo aviso: el código se tapa y el importe sigue tal cual.
    @Test func codigoConImporteConservaElImporte() {
        var ledger = Ledger()
        let body = "Tu código es 482913 para confirmar el pago de 20,00 € en Tienda Inventada. Si no reconoces este pago, llámanos."
        _ = ledger.ingest(.notification(bank: .ima, title: "Banco de prueba", subtitle: nil, body: body), now: dic(1))
        #expect(ledger.state.unread.count == 1, "el aviso debe quedar sin leer")
        let text = ledger.state.unread.first?.text ?? ""
        #expect(!text.contains("482913"))
        #expect(text.contains("20,00 €"))
        #expect(text.contains("Tienda Inventada"))
    }

    /// Sin código en el aviso, ni el importe ni el final de la tarjeta se tocan.
    @Test func importeQueNoEsCodigoSobrevive() {
        var ledger = Ledger()
        let body = "Pago de 1250 € con la tarjeta terminada en 4321. Si no reconoces este pago, llámanos."
        _ = ledger.ingest(.notification(bank: .rev, title: "Confirma tu compra", subtitle: nil, body: body), now: dic(1))
        #expect(ledger.state.unread.count == 1, "el aviso debe quedar sin leer")
        #expect(ledger.state.unread.first?.text == "Confirma tu compra\n" + body)
    }

    /// Un aviso rápido sin banco pasa por el mismo sitio.
    @Test func avisoSinBancoTambienSeTapa() {
        var ledger = Ledger()
        _ = ledger.ingest(.unattributedNotice(text: "Usa el código 7319 para entrar"), now: dic(1))
        let text = ledger.state.unread.first?.text ?? ""
        #expect(!text.contains("7319"))
        #expect(text.contains(verificationCodeMask))
    }

    /// Los textos ya guardados de antes se tapan al leer el libro; los demás quedan igual.
    @Test func textosGuardadosSeTapanAlLeer() throws {
        let withCode = UnreadNotice(bank: .rev, text: "Tu código de verificación es 482913. Si no reconoces esta operación, llámanos.",
                                    date: dic(2))
        let plain = UnreadNotice(bank: .tr, text: "Tienes un aviso por revisar de 15,00 €", date: dic(2))
        let data = try JSONEncoder().encode(LedgerState(unread: [withCode, plain]))
        let read = try JSONDecoder().decode(LedgerState.self, from: data)
        #expect(read.unread.count == 2)
        #expect(read.unread[0].id == withCode.id && read.unread[0].bank == .rev && read.unread[0].date == withCode.date)
        #expect(!read.unread[0].text.contains("482913"))
        #expect(read.unread[0].text.contains(verificationCodeMask))
        #expect(read.unread[1] == plain)
    }

    /// Un libro guardado con la forma de siempre (sin campos nuevos) se sigue leyendo.
    @Test func libroDeAntesSeLeeIgual() throws {
        let json = #"{"balances":[],"movements":[],"unread":[{"id":"5A7E0000-0000-4000-8000-000000000001","bank":"rev","text":"Aviso sin cifras","date":0}]}"#
        let read = try JSONDecoder().decode(LedgerState.self, from: Data(json.utf8))
        #expect(read.unread.first?.text == "Aviso sin cifras")
    }

    // MARK: - C-7: una copia restaurada pasa por el mismo saneado que lo que llega en vivo

    @Test func restaurarQuitaBidiYControles() throws {
        var state = LedgerState()
        state.movements = [
            Movement(bank: .rev, amountCents: -1_000, merchant: "Tienda\u{202E}gnp.exe", kind: .payment, source: .notification,
                     date: dic(3), note: "Nota\u{202E} rara\u{0007}", bankMerchant: "TIENDA\u{0007} SA\u{200B}"),
        ]
        state.unread = [UnreadNotice(bank: .ima, text: "Aviso\u{202E} con\u{0000} control", date: dic(3))]
        let file = try decodeBackup(encodeBackup(state, exportedAt: dic(4)))
        let m = try #require(file.ledger.movements.first)
        let forbidden: [Unicode.Scalar] = ["\u{202E}", "\u{0007}", "\u{200B}", "\u{0000}"]
        for text in [m.merchant, m.note, m.bankMerchant, file.ledger.unread.first?.text] {
            let scalars = (text ?? "").unicodeScalars
            #expect(!scalars.contains(where: { forbidden.contains($0) }), "queda un carácter de control o bidi")
        }
        #expect(m.merchant == "Tiendagnp.exe")
        #expect(file.ledger.unread.first?.text == "Aviso con control")
    }

    @Test func restaurarAcotaTextosEnormes() throws {
        var state = LedgerState()
        state.movements = [
            Movement(bank: .rev, amountCents: -1_000, merchant: String(repeating: "a", count: 5_000), kind: .payment,
                     source: .notification, date: dic(3), note: String(repeating: "n", count: 9_000),
                     bankMerchant: String(repeating: "b", count: 5_000)),
        ]
        state.unread = [UnreadNotice(bank: .ima, text: String(repeating: "t", count: 9_000), date: dic(3))]
        let file = try decodeBackup(encodeBackup(state, exportedAt: dic(4)))
        let m = try #require(file.ledger.movements.first)
        #expect((m.merchant ?? "").count <= InputLimits.merchantMaxLength)
        #expect((m.bankMerchant ?? "").count <= InputLimits.merchantMaxLength)
        #expect((m.note ?? "").count <= InputLimits.noticeFieldMaxLength)
        #expect((file.ledger.unread.first?.text ?? "").count <= Ledger.unreadTextLimit)
    }

    @Test func restaurarCopiaLimpiaNoCambiaNada() throws {
        var state = LedgerState()
        state.movements = [
            Movement(bank: .rev, amountCents: -1_250, merchant: "Super Inventado", kind: .payment, source: .notification,
                     date: dic(3), note: "Compra de la semana\nsegunda línea", bankMerchant: "SUPER INVENTADO SL"),
        ]
        state.unread = [UnreadNotice(bank: .tr, text: "Aviso de prueba\ncon dos líneas", date: dic(3))]
        let file = try decodeBackup(encodeBackup(state, exportedAt: dic(4)))
        #expect(file.ledger == state)
    }

    // MARK: - Copia de antes de restaurar: la misma protección que el libro

    @Test func copiaAntesDeRestaurarSeProtegeComoElLibro() throws {
        let dir = tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = FileStore(directory: dir)
        try store.save(LedgerState(unread: [UnreadNotice(bank: .rev, text: "a", date: dic(5))]))
        var protected: [String] = []
        try store.copyCurrent(to: "ledger-antes-de-restaurar.json",
                              copy: { try FileManager.default.copyItem(at: $0, to: $1) },
                              protect: { url in
                                  #expect(FileManager.default.fileExists(atPath: url.path))
                                  protected.append(url.lastPathComponent)
                              })
        #expect(protected.last == "ledger-antes-de-restaurar.json", "la copia final debe quedar protegida")
        // Una segunda copia sustituye a la primera y también se protege.
        try store.copyCurrent(to: "ledger-antes-de-restaurar.json",
                              copy: { try FileManager.default.copyItem(at: $0, to: $1) },
                              protect: { protected.append($0.lastPathComponent) })
        #expect(protected.last == "ledger-antes-de-restaurar.json")
    }

    @Test func copiaQueFallaNoProtegeNada() throws {
        let dir = tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = FileStore(directory: dir)
        try store.save(LedgerState())
        struct Falla: Error {}
        var protected: [String] = []
        #expect(throws: Falla.self) {
            try store.copyCurrent(to: "copia.json", copy: { _, _ in throw Falla() },
                                  protect: { protected.append($0.lastPathComponent) })
        }
        #expect(protected.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("copia.json").path))
    }

    // MARK: - C-3: texto neutro cuando iOS oculta las previsualizaciones

    @Test func textoNeutroEnLasCategoriasConCifras() {
        #expect(hiddenPreviewsPlaceholder(forCategory: AlertCategoryID.movement) == "Nuevo movimiento")
        #expect(hiddenPreviewsPlaceholder(forCategory: AlertCategoryID.insight) == "Nuevo movimiento")
        #expect(hiddenPreviewsPlaceholder(forCategory: "BRIEFING") == nil)
        #expect(hiddenPreviewsPlaceholder(forCategory: "BANK_CONSENT") == nil)
    }
}
