import Foundation
import Testing
@testable import MiBancoCore

// Avisos reales: el aviso de Revolut tal como llega al iPhone, el parámetro «Banco» de «Pasar aviso a Onyx», el registro
// de lo último que llegó (sin cifras ni texto) y el aviso de prueba único. Nombres e importes inventados.
@Suite struct AvisosRealesTests {
    private let t0 = Date(timeIntervalSinceReferenceDate: 1_800_000_000)

    private var utc: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    /// El aviso de dinero recibido de Revolut, en todas las formas en que Atajos puede pasarlo como texto.
    private let incomeVariants = [
        "Has recibido 35 €\nLucía Prados te ha enviado dinero. Pulsa para ver los detalles",
        "Lucía Prados te ha enviado dinero. Pulsa para ver los detalles\nHas recibido 35 €",
        "Has recibido 35 € Lucía Prados te ha enviado dinero. Pulsa para ver los detalles",
        "Has recibido 35 €. Lucía Prados te ha enviado dinero. Pulsa para ver los detalles",
        "Lucía Prados te ha enviado dinero. Pulsa para ver los detalles Has recibido 35 €",
        "Has recibido 35 €\r\n\r\nLucía Prados te ha enviado dinero.\nPulsa para ver los detalles",
    ]

    /// Las mismas, con el nombre de la app delante (algunas versiones de iOS lo añaden).
    private let prefixedIncomeVariants = [
        "Revolut\nHas recibido 35 €\nLucía Prados te ha enviado dinero. Pulsa para ver los detalles",
        "Revolut: Has recibido 35 €\nLucía Prados te ha enviado dinero. Pulsa para ver los detalles",
        "Revolut Has recibido 35 € Lucía Prados te ha enviado dinero. Pulsa para ver los detalles",
        "Revolut\nLucía Prados te ha enviado dinero. Pulsa para ver los detalles\nHas recibido 35 €",
        "Revolut Lucía Prados te ha enviado dinero. Pulsa para ver los detalles Has recibido 35 €",
    ]

    private func movement(_ input: IngestInput?) -> ParsedMovement? {
        guard case let .notification(bank, title, subtitle, body)? = input else { return nil }
        guard case let .movement(m) = parseNotification(bank: bank, title: title, subtitle: subtitle, body: body) else { return nil }
        return m
    }

    // MARK: Formato real de Revolut (punto 3)

    @Test func ingresoRealDeRevolutConBancoFijado() {
        for raw in incomeVariants + prefixedIncomeVariants {
            let input = parseQuickNotice(raw, bank: .rev)
            guard case let .notification(bank, _, _, _)? = input else {
                Issue.record("No es un aviso de banco: \(raw.debugDescription)")
                continue
            }
            #expect(bank == .rev, "\(raw.debugDescription)")
            let m = movement(input)
            #expect(m?.kind == .income, "\(raw.debugDescription)")
            #expect(m?.amountCents == 3_500, "\(raw.debugDescription)")
            #expect(m?.merchant == "Lucía Prados", "\(raw.debugDescription)")
            #expect(m?.personPayment == true, "\(raw.debugDescription)")
            #expect(m?.merchantIsShop == false, "\(raw.debugDescription)")
        }
    }

    @Test func ingresoRealDeRevolutConNombreDeLaAppSeDetecta() {
        for raw in prefixedIncomeVariants {
            let input = parseQuickNotice(raw)
            guard case let .notification(bank, _, _, _)? = input else {
                Issue.record("No se detectó Revolut: \(raw.debugDescription)")
                continue
            }
            #expect(bank == .rev)
            #expect(movement(input)?.merchant == "Lucía Prados", "\(raw.debugDescription)")
            #expect(movement(input)?.kind == .income, "\(raw.debugDescription)")
        }
    }

    @Test func ingresoSinPistasYDetectarQuedaSinIdentificar() {
        for raw in incomeVariants {
            guard case .unattributedNotice? = parseQuickNotice(raw) else {
                Issue.record("Sin banco fijado ni pistas debía quedar sin identificar: \(raw.debugDescription)")
                continue
            }
        }
    }

    @Test func elIngresoSubeElSaldoDeRevolutYElAvisoDiceTienes() {
        for raw in incomeVariants {
            var ledger = Ledger()
            ledger.setBalance(.rev, cents: 10_000, now: t0 - 60)
            let pass = ledger.passQuickNotice(raw, bank: .rev, now: t0)
            guard case .stored(let m)? = pass.outcome else {
                Issue.record("No se apuntó el ingreso: \(raw.debugDescription)")
                continue
            }
            #expect(m.kind == .income)
            #expect(m.amountCents == 3_500)
            #expect(m.merchant == "Lucía Prados")
            #expect(m.personPayment == true)
            #expect(m.isShop == false)
            #expect(ledger.balance(.rev)?.cents == 13_500)
            let text = alertText(for: m, balance: ledger.balance(.rev)?.cents, estimated: true)
            #expect(text.title == "Has recibido \(formatEUR(3_500)): Lucía Prados")
            #expect(text.body == "Te quedan unos \(formatEUR(13_500)) en Revolut")
            // Con el ojo cerrado, sin cifras.
            let hidden = alertText(for: m, balance: 13_500, estimated: true, hidden: true)
            #expect(!hidden.title.contains("35") && !hidden.body.contains("135"))
            #expect(pass.result == .recorded)
            #expect(guideStatus(.revolut, in: ledger.state, now: t0, calendar: utc) == .working(since: t0, last: t0))
        }
    }

    @Test func pagosYEnviosEnEspanolDeRevolut() {
        let shop = "Has pagado 12,40 € en Panadería Sol\nPulsa para ver los detalles"
        let shopMove = movement(parseQuickNotice(shop, bank: .rev))
        #expect(shopMove?.kind == .payment)
        #expect(shopMove?.amountCents == 1_240)
        #expect(shopMove?.merchant == "Panadería Sol")
        #expect(shopMove?.merchantIsShop == true)
        #expect(shopMove?.personPayment == false)

        for raw in ["Has enviado 15 € a Marta Gil\nPulsa para ver los detalles",
                    "Has enviado 15 € a Marta Gil. Pulsa para ver los detalles",
                    "Has enviado 15 €\nA Marta Gil"] {
            let m = movement(parseQuickNotice(raw, bank: .rev))
            #expect(m?.kind == .payment, "\(raw.debugDescription)")
            #expect(m?.amountCents == 1_500, "\(raw.debugDescription)")
            #expect(m?.personPayment == true, "\(raw.debugDescription)")
            #expect(m?.merchantIsShop == false, "\(raw.debugDescription)")
        }
        #expect(movement(parseQuickNotice("Has enviado 15 € a Marta Gil", bank: .rev))?.merchant == "Marta Gil")

        // Pago a una persona que te envía (frase de envío) en la misma línea que el importe: sigue siendo ingreso.
        let one = movement(parseQuickNotice("Pedro Ruiz te ha enviado 8,50 €", bank: .rev))
        #expect(one?.kind == .income)
        #expect(one?.amountCents == 850)
        #expect(one?.merchant == "Pedro Ruiz")
    }

    // MARK: Parámetro «Banco» (punto 2)

    @Test func bancoFijadoUsaEseBancoSinDetectar() {
        let generic = "Has pagado 12,40 € en Panadería Sol"
        for bank in BankID.allCases {
            guard case let .notification(got, _, _, _)? = parseQuickNotice(generic, bank: bank) else {
                Issue.record("Con banco fijado debía ser un aviso de \(bank)")
                continue
            }
            #expect(got == bank)
        }
        // Detectar sin pistas: como hoy, sin identificar.
        guard case .unattributedNotice? = parseQuickNotice(generic, bank: nil) else {
            Issue.record("Detectar sin pistas debía quedar sin identificar")
            return
        }
        // El banco fijado manda aunque el texto nombre otra app delante (la automatización es de esa app).
        guard case let .notification(pinned, _, _, _)? = parseQuickNotice("Trade Republic\n\(generic)", bank: .rev) else {
            Issue.record("Con banco fijado debía ser un aviso")
            return
        }
        #expect(pinned == .rev)
        // Una cabecera de app sola, sin nada más, sigue sin ser nada.
        #expect(parseQuickNotice("Revolut", bank: .rev) == nil)
        #expect(parseQuickNotice("   ", bank: .rev) == nil)
    }

    @Test func bancoFijadoMarcaSuGuiaYNoOtra() {
        var ledger = Ledger()
        _ = ledger.passQuickNotice("Has pagado 12,40 € en Panadería Sol", bank: .tr, now: t0)
        #expect(guideStatus(.tradeRepublic, in: ledger.state, now: t0, calendar: utc) == .working(since: t0, last: t0))
        #expect(guideStatus(.revolut, in: ledger.state, now: t0, calendar: utc) == .notYet)
        #expect(ledger.state.movements.first?.bank == .tr)
    }

    @Test func topesYSaneadoEnElCaminoNuevo() {
        let longName = String(repeating: "N", count: QuickNoticeLimits.rawMaxLength)
        let raw = "Has recibido 35 €\n\(longName) te ha enviado dinero"
        if case let .notification(_, title, _, body)? = parseQuickNotice(raw, bank: .rev) {
            #expect((title?.unicodeScalars.count ?? 0) <= QuickNoticeLimits.fieldMaxLength)
            #expect((body?.unicodeScalars.count ?? 0) <= QuickNoticeLimits.fieldMaxLength)
        }
        var ledger = Ledger()
        _ = ledger.passQuickNotice(raw, bank: .rev, now: t0)
        for m in ledger.state.movements { #expect((m.merchant?.count ?? 0) <= 120) }

        let dirty = "Has recibido 35 €\nLucía\u{202E} Prados\u{200B} te ha enviado dinero\u{0007}"
        #expect(movement(parseQuickNotice(dirty, bank: .rev))?.merchant == "Lucía Prados")
    }

    // MARK: Registro de lo último que llegó (punto 4)

    @Test func registroPorBancoYSinIdentificar() {
        var ledger = Ledger()
        // Apuntado.
        #expect(ledger.passQuickNotice("Has pagado 12,40 € en Panadería Sol", bank: .rev, now: t0).result == .recorded)
        #expect(ledger.state.quickNoticeLog?["rev"] == QuickNoticeSighting(date: t0, result: .recorded))
        // El mismo aviso otra vez enseguida: ya estaba apuntado.
        #expect(ledger.passQuickNotice("Has pagado 12,40 € en Panadería Sol", bank: .rev, now: t0 + 5).result == .alreadyRecorded)
        #expect(ledger.state.movements.count == 1)
        // Un código no es un movimiento.
        #expect(ledger.passQuickNotice("Tu código de verificación es 482913", bank: .tr, now: t0 + 10).result == .ignored)
        #expect(ledger.state.quickNoticeLog?["tr"] == QuickNoticeSighting(date: t0 + 10, result: .ignored))
        // Sin banco y sin pistas: sin identificar (y queda para revisarlo, sin tocar ninguna guía).
        let unknown = ledger.passQuickNotice("Has pagado 9,99 € en Kiosco Mar", bank: nil, now: t0 + 20)
        #expect(unknown.result == .unidentified)
        #expect(ledger.state.quickNoticeLog?["none"] == QuickNoticeSighting(date: t0 + 20, result: .unidentified))
        #expect(ledger.state.unread.count == 1)
        #expect(guideStatus(.revolut, in: ledger.state, now: t0 + 20, calendar: utc) == .working(since: t0, last: t0 + 5))
        // Sin banco, lo que no es un movimiento: ignorado, en la línea sin identificar.
        #expect(ledger.passQuickNotice("Abre la app para ver las novedades", bank: nil, now: t0 + 30).result == .ignored)
        #expect(ledger.state.quickNoticeLog?["none"] == QuickNoticeSighting(date: t0 + 30, result: .ignored))
        // Vacío: con banco fijado, en su línea; sin banco, en la de sin identificar. Nada más cambia.
        let before = ledger.state.movements
        #expect(ledger.passQuickNotice(nil, bank: .ima, now: t0 + 40).result == .empty)
        #expect(ledger.state.quickNoticeLog?["ima"] == QuickNoticeSighting(date: t0 + 40, result: .empty))
        #expect(ledger.passQuickNotice("  \n\u{200B} ", bank: nil, now: t0 + 50).result == .empty)
        #expect(ledger.state.quickNoticeLog?["none"] == QuickNoticeSighting(date: t0 + 50, result: .empty))
        #expect(ledger.state.movements == before)
        #expect(ledger.state.unread.count == 1)
    }

    @Test func avisoSinIdentificarCambiaElRegistro() {
        var ledger = Ledger()
        let pass = ledger.passQuickNotice(incomeVariants[0], bank: nil, now: t0)
        #expect(pass.result == .unidentified)
        #expect(ledger.state.quickNoticeLog?["none"]?.date == t0)
        let rows = quickNoticeLogRows(ledger.state, calendar: utc)
        #expect(rows.last?.detail.hasSuffix("sin identificar") == true)
    }

    @Test func registroSinCifrasNiTexto() throws {
        var ledger = Ledger()
        _ = ledger.passQuickNotice("Has pagado 12,40 € en Panadería Sol", bank: .rev, now: t0)
        _ = ledger.passQuickNotice(incomeVariants[0], bank: nil, now: t0 + 1)
        let data = try JSONEncoder().encode(ledger.state.quickNoticeLog)
        let json = String(decoding: data, as: UTF8.self)
        for leak in ["12", "Panader", "35", "Luc", "Prados", "enviado"] {
            #expect(!json.contains(leak), "\(leak) en \(json)")
        }
        let entry = try JSONSerialization.jsonObject(with: JSONEncoder().encode(QuickNoticeSighting(date: t0, result: .recorded)))
        #expect(Set((entry as? [String: Any])?.keys.map { $0 } ?? []) == ["date", "result"])
    }

    @Test func lineasDelRegistroParaAjustes() {
        var state = LedgerState()
        var rows = quickNoticeLogRows(state, calendar: utc)
        #expect(rows.map(\.id) == ["rev", "ima", "tr", "none"])
        #expect(rows.map(\.title) == ["Revolut", "imagin", "Trade Republic", "Sin identificar"])
        #expect(rows.allSatisfy { $0.detail == "Aún no ha llegado ningún aviso" })

        state.quickNoticeLog = [
            "rev": QuickNoticeSighting(date: t0, result: .recorded),
            "tr": QuickNoticeSighting(date: t0, result: .ignored),
            "ima": QuickNoticeSighting(date: t0, result: .empty),
            "none": QuickNoticeSighting(date: t0, result: .unidentified),
        ]
        rows = quickNoticeLogRows(state, calendar: utc)
        let hour = utc.component(.hour, from: t0)
        let minute = utc.component(.minute, from: t0)
        let when = "\(guideShortDate(t0, calendar: utc)), \(hour < 10 ? "0" : "")\(hour):\(minute < 10 ? "0" : "")\(minute)"
        #expect(rows[0].detail == "Último aviso: \(when) · apuntado")
        #expect(rows[1].detail == "Último aviso: \(when) · vacío")
        #expect(rows[2].detail == "Último aviso: \(when) · ignorado: no era un movimiento")
        #expect(rows[3].detail == "Último aviso: \(when) · sin identificar")
        #expect(quickNoticeResultText(.alreadyRecorded) == "apuntado (ya lo tenía)")
        #expect(quickNoticeResultText(.unread) == "sin entender: guardado para revisarlo")
    }

    @Test func registroCompatibleConLibrosAnteriores() throws {
        // Un libro sin el registro se lee igual, y uno sin registro no lo escribe.
        let plain = try JSONEncoder().encode(LedgerState())
        #expect(!String(decoding: plain, as: UTF8.self).contains("quickNoticeLog"))
        let decoded = try JSONDecoder().decode(LedgerState.self, from: plain)
        #expect(decoded.quickNoticeLog == nil)
        // Un registro estropeado no impide abrir el libro.
        var object = try #require(try JSONSerialization.jsonObject(with: plain) as? [String: Any])
        object["quickNoticeLog"] = ["rev": ["result": "inventado"]]
        let broken = try JSONSerialization.data(withJSONObject: object)
        #expect(try JSONDecoder().decode(LedgerState.self, from: broken).quickNoticeLog == nil)
        // Ida y vuelta.
        var state = LedgerState()
        state.quickNoticeLog = ["rev": QuickNoticeSighting(date: t0, result: .recorded)]
        let again = try JSONDecoder().decode(LedgerState.self, from: JSONEncoder().encode(state))
        #expect(again.quickNoticeLog == state.quickNoticeLog)
    }

    @Test func restaurarUnaCopiaConservaElRegistroDeEsteIPhone() {
        var ledger = Ledger()
        _ = ledger.passQuickNotice("Has pagado 12,40 € en Panadería Sol", bank: .rev, now: t0)
        let local = ledger.state.quickNoticeLog
        ledger.restore(LedgerState())
        #expect(ledger.state.quickNoticeLog == local)
    }

    // MARK: Aviso de prueba único (punto 6)

    @Test func avisoDePruebaUnoSolo() {
        let a = movementNotificationIdentifier(movementID: UUID(), isTest: true)
        let b = movementNotificationIdentifier(movementID: UUID(), isTest: true)
        #expect(a == b)
        #expect(a == TestNotice.identifier)
        let id = UUID()
        #expect(movementNotificationIdentifier(movementID: id, isTest: false) == id.uuidString)
        // La Live Activity no lanza su propia alerta: el aviso local es el único que suena y queda en la lista.
        #expect(liveActivityPlaysAlert == false)
        #expect(TestNotice.merchant == "Prueba")
        #expect(TestNotice.amountCents == -1)
    }
}
