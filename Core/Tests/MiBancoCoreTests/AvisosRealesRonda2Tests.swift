import Foundation
import Testing
@testable import MiBancoCore

// Avisos reales, ronda 2: con el ojo cerrado el nombre de la contraparte solo sale si es una tienda (en todos los
// avisos y en la Live Activity), reembolsos de empresas solo justo tras la frase, avisos de un banco conocido que no se
// pueden apuntar (sin leer, nunca ignorados) y una sola alerta aunque la actividad termine entre medias. Nombres
// e importes inventados.
@Suite struct AvisosRealesRonda2Tests {
    private let t0 = Date(timeIntervalSinceReferenceDate: 1_800_000_000)

    /// El movimiento que Onyx apuntaría con ese texto (banco Revolut fijado).
    private func stored(_ raw: String) -> Movement? {
        var ledger = Ledger()
        guard case .stored(let m)? = ledger.passQuickNotice(raw, bank: .rev, now: t0).outcome else { return nil }
        return m
    }

    // MARK: Regla única del ojo cerrado (B-1, B-4)

    @Test func soloLasTiendasLlevanNombreConElOjoCerrado() throws {
        // B-1: ingresos «de <nombre>» sin la frase de envío.
        for raw in ["Has recibido 35,00 € de Carlos", "Has recibido una transferencia de 20 € de Ana López"] {
            let m = try #require(stored(raw), "\(raw)")
            #expect(lockScreenCounterparty(for: m) == .unnamed, "\(raw)")
            let closed = alertText(for: m, balance: 10_000, estimated: true, hidden: true)
            #expect(closed.title == "Ingreso", "\(raw): \(closed.title)")
            #expect(!closed.title.contains("Carlos") && !closed.title.contains("Ana"))
            #expect(lockScreenMerchant(for: m, hidden: true) == nil)
            // Con el ojo abierto, como siempre (y lo guardado no cambia).
            #expect(lockScreenMerchant(for: m, hidden: false) == m.merchant)
            #expect(m.merchant != nil)
        }
        // B-4: «Has pagado 20 € a Luis».
        let luis = try #require(stored("Has pagado 20 € a Luis"))
        #expect(luis.merchant == "Luis")
        #expect(alertText(for: luis, balance: nil, estimated: false, hidden: true).title == "Pago")
        // Persona: «… una persona».
        let person = try #require(stored("Has recibido 35 €\nLucía Prados te ha enviado dinero"))
        #expect(lockScreenCounterparty(for: person) == .person)
        #expect(alertText(for: person, balance: nil, estimated: false, hidden: true).title == "Ingreso de una persona")
        // Tienda con señal (en el aviso o en el directorio): con su nombre.
        let shop = try #require(stored("Has pagado 12,40 € en Panadería Sol"))
        #expect(lockScreenCounterparty(for: shop) == .shop("Panadería Sol"))
        #expect(alertText(for: shop, balance: nil, estimated: false, hidden: true).title == "Pago en Panadería Sol")
        let known = Movement(bank: .rev, amountCents: -1_250, merchant: "Mercadona", kind: .payment, source: .notification,
                             date: t0)
        #expect(lockScreenCounterparty(for: known) == .shop("Mercadona"))
        // Sin nombre: «Pago» / «Ingreso».
        let none = Movement(bank: .rev, amountCents: 500, merchant: nil, kind: .income, source: .notification, date: t0)
        #expect(lockScreenCounterparty(for: none) == .unnamed)
        #expect(alertText(for: none, balance: nil, estimated: false, hidden: true).title == "Ingreso")
    }

    @Test func vistaAmpliadaSinNombreSalvoTiendas() throws {
        let m = try #require(stored("Has recibido 35,00 € de Carlos"))
        let closed = movementNotificationUserInfo(movement: m, balances: [:], previousBalance: nil, estimated: false,
                                                  merchantMonth: nil, todaySpentCents: nil, hidden: true)
        #expect(closed["merchant"] == nil)
        #expect(closed["person"] == nil)
        let open = movementNotificationUserInfo(movement: m, balances: [:], previousBalance: nil, estimated: false,
                                                merchantMonth: nil, todaySpentCents: nil, hidden: false)
        #expect(open["merchant"] as? String == "Carlos")
        let shop = try #require(stored("Has pagado 12,40 € en Panadería Sol"))
        let shopClosed = movementNotificationUserInfo(movement: shop, balances: [:], previousBalance: nil, estimated: false,
                                                      merchantMonth: nil, todaySpentCents: nil, hidden: true)
        #expect(shopClosed["merchant"] as? String == "Panadería Sol")
    }

    // MARK: B-2 — Avisos extra

    private func insight(_ kind: InsightKind, _ merchant: String?, _ counterparty: LockScreenCounterparty?) -> Insight {
        Insight(id: "x", kind: kind, severity: .info, title: "Título con 900,00 € de \(merchant ?? "")", detail: nil,
                date: t0, bank: .rev, merchant: merchant, movementID: nil, facts: InsightFacts(counterparty: counterparty))
    }

    @Test func avisosExtraConLaMismaRegla() {
        let cases: [(InsightKind, String, String, String)] = [
            (.largeIncome, "Ingreso grande de Zara", "Ingreso grande de una persona", "Ingreso grande"),
            (.largePayment, "Pago grande en Zara", "Pago grande a una persona", "Pago grande"),
            (.unusualPayment, "Pago poco habitual en Zara", "Pago poco habitual a una persona", "Pago poco habitual"),
            (.duplicateCharge, "Posible cobro duplicado en Zara", "Posible cobro duplicado a una persona",
             "Posible cobro duplicado"),
        ]
        for (kind, shop, person, plain) in cases {
            #expect(notificationText(for: insight(kind, "Zara", .shop("Zara")), hidden: true).title == shop, "\(kind)")
            #expect(notificationText(for: insight(kind, "Lucía Prados", .person), hidden: true).title == person, "\(kind)")
            #expect(notificationText(for: insight(kind, "Carlos", .unnamed), hidden: true).title == plain, "\(kind)")
            // Sin el dato (una idea antigua): sin nombre.
            #expect(notificationText(for: insight(kind, "Carlos", nil), hidden: true).title == plain, "\(kind)")
            // Ojo abierto: el título de siempre.
            #expect(notificationText(for: insight(kind, "Carlos", .unnamed), hidden: false).title.contains("Carlos"))
        }
    }

    @Test func elGeneradorPasaLaContraparteALosAvisosExtra() throws {
        var ledger = Ledger()
        ledger.setBalance(.rev, cents: 10_000, now: t0 - 60)
        let pass = ledger.passQuickNotice("Has recibido 900 €\nLucía Prados te ha enviado dinero", bank: .rev, now: t0)
        guard case .stored(let m)? = pass.outcome else {
            Issue.record("No se apuntó el ingreso")
            return
        }
        let alerts = immediateAlerts(afterStoring: m, in: ledger.state, now: t0, calendar: .current)
        let big = try #require(alerts.first { $0.kind == .largeIncome })
        #expect(big.facts.counterparty == .person)
        #expect(notificationText(for: big, hidden: true).title == "Ingreso grande de una persona")

        var other = Ledger()
        other.setBalance(.rev, cents: 100_000, now: t0 - 60)
        guard case .stored(let pay)? = other.passQuickNotice("Has pagado 200 € a Luis", bank: .rev, now: t0).outcome else {
            Issue.record("No se apuntó el pago")
            return
        }
        let large = try #require(immediateAlerts(afterStoring: pay, in: other.state, now: t0, calendar: .current)
            .first { $0.kind == .largePayment })
        #expect(notificationText(for: large, hidden: true).title == "Pago grande")
    }

    // MARK: B-3 — Concepto con «devolución» de una persona

    @Test func conceptoDeDevolucionDeUnaPersonaSigueSiendoPersona() throws {
        for raw in ["Has recibido 35 €\nAna Ruiz te ha enviado dinero: devolución de la cena",
                    "Has recibido 35 € Ana Ruiz te ha enviado dinero - abono entradas",
                    "Has recibido 35 €\nAna Ruiz te ha hecho un Bizum: devolución",
                    "Ana Ruiz te ha enviado 35 € de devolución"] {
            let m = try #require(stored(raw), "\(raw)")
            #expect(m.merchant == "Ana Ruiz", "\(raw): \(String(describing: m.merchant))")
            #expect(m.personPayment == true, "\(raw)")
        }
        // Empresa: la palabra va justo detrás de la frase.
        for raw in ["Zapatería Norte te ha enviado un reembolso de 18 €", "Has recibido 18 €\nZapatería Norte te ha enviado una devolución"] {
            let m = try #require(stored(raw), "\(raw)")
            #expect(m.personPayment == nil, "\(raw)")
        }
    }

    // MARK: I-1 — Regla general

    @Test func conBancoConocidoNadaSeIgnoraSalvoCodigos() {
        for text in ["Bizum recibido", "Transferencia recibida", "Te han devuelto tu compra", "Pedro te ha pagado",
                     "Compra con tarjeta en Kiosco Mar", "Has recibido 20…", "Orden de compra ejecutada",
                     "Payment received"] {
            var ledger = Ledger()
            let pass = ledger.passQuickNotice(text, bank: .tr, now: t0)
            #expect(pass.outcome == .unreadWithoutAmount(bank: .tr), "\(text)")
            #expect(pass.result == .noAmount, "\(text)")
            #expect(ledger.state.unread.first?.bank == .tr, "\(text)")
        }
        // Ronda 3: la publicidad sin importe («Gana un 2 % TAE») también se ignora.
        for text in ["Tu código es 482913", "Confirma el pago en la app", "Pago rechazado", "Tienes una operación pendiente",
                     "Pending verification", "Gana un 2 % TAE"] {
            var ledger = Ledger()
            #expect(ledger.passQuickNotice(text, bank: .tr, now: t0).result == .ignored, "\(text)")
            #expect(ledger.state.unread.isEmpty, "\(text)")
        }
    }

    @Test func conDetectarSinBancoSoloSiHablaDeDinero() {
        for text in ["Bizum recibido", "Transferencia recibida", "Compra con tarjeta en Kiosco Mar", "Pedro te ha pagado"] {
            var ledger = Ledger()
            #expect(ledger.passQuickNotice(text, bank: nil, now: t0).result == .unidentified, "\(text)")
            #expect(ledger.state.unread.count == 1, "\(text)")
        }
        for text in ["Abre la app para ver las novedades", "Gana un 2 % TAE"] {
            var ledger = Ledger()
            #expect(ledger.passQuickNotice(text, bank: nil, now: t0).result == .ignored, "\(text)")
            #expect(ledger.state.unread.isEmpty, "\(text)")
        }
    }

    @Test func avisoDeAvisosPorRevisarComoMucho1PorHora() {
        #expect(shouldPostUnreadNotice(lastPosted: nil, now: t0))
        #expect(!shouldPostUnreadNotice(lastPosted: t0 - 60, now: t0))
        #expect(!shouldPostUnreadNotice(lastPosted: t0 - 3_599, now: t0))
        #expect(shouldPostUnreadNotice(lastPosted: t0 - 3_600, now: t0))
        // Un reloj que va hacia atrás no bloquea para siempre.
        #expect(shouldPostUnreadNotice(lastPosted: t0 + 7_200, now: t0))
        #expect(unreadNoticeIdentifier(bank: .rev) == "unread-rev")
        #expect(unreadNoticeIdentifier(bank: nil) == "unread-none")
        let text = unreadNoticeText(bank: .rev)
        #expect(text.title == "Avisos por revisar")
        #expect(text.body.contains("Revolut"))
        let hasDigit = text.body.contains { $0.isNumber }
        #expect(!hasDigit)
    }

    // MARK: Punto 4 — Alerta si la actividad terminó entre medias

    @Test func siLaActividadNoAlertoElAvisoLocalSuena() {
        let plan = movementAlertPlan(isTest: false, activityAlreadyShowing: true)
        #expect(plan.localPassive(activityAlerted: true))
        #expect(!plan.localPassive(activityAlerted: false))
        let fresh = movementAlertPlan(isTest: false, activityAlreadyShowing: false)
        #expect(!fresh.localPassive(activityAlerted: false))
    }

    @Test func unidoPorEspacioEnOrdenInverso() throws {
        let m = try #require(stored("Lucía Prados te ha enviado dinero. Pulsa para ver los detalles Has recibido 35 €"))
        #expect(m.kind == .income)
        #expect(m.amountCents == 3_500)
        #expect(m.merchant == "Lucía Prados")
        #expect(m.personPayment == true)
    }
}
