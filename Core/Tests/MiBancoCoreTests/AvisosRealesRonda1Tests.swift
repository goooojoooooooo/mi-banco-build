import Foundation
import Testing
@testable import MiBancoCore

// Avisos reales, ronda 1: avisos de dinero sin importe (nunca se pierden), el nombre de una persona con el ojo cerrado,
// el reparto de la alerta entre aviso local y Live Activity, comercio que no es una hora ni la app, reembolsos de
// empresas y todas las formas en que Atajos puede pasar el aviso. Nombres e importes inventados.
@Suite struct AvisosRealesRonda1Tests {
    private let t0 = Date(timeIntervalSinceReferenceDate: 1_800_000_000)

    private func movement(_ input: IngestInput?) -> ParsedMovement? {
        guard case let .notification(bank, title, subtitle, body)? = input else { return nil }
        guard case let .movement(m) = parseNotification(bank: bank, title: title, subtitle: subtitle, body: body) else { return nil }
        return m
    }

    // MARK: I-1 — Movimiento sin importe

    @Test func soloElCuerpoConBancoFijadoSeGuardaSinLeerDeEseBanco() {
        let body = "Lucía Prados te ha enviado dinero. Pulsa para ver los detalles"
        var ledger = Ledger()
        ledger.setBalance(.rev, cents: 10_000, now: t0 - 60)
        let pass = ledger.passQuickNotice(body, bank: .rev, now: t0)
        #expect(pass.outcome == .unreadWithoutAmount(bank: .rev))
        #expect(pass.result == .noAmount)
        #expect(ledger.state.unread.count == 1)
        #expect(ledger.state.unread.first?.bank == .rev)
        #expect(ledger.state.movements.isEmpty)
        #expect(ledger.balance(.rev)?.cents == 10_000)
        #expect(ledger.state.quickNoticeLog?["rev"] == QuickNoticeSighting(date: t0, result: .noAmount))
        #expect(quickNoticeResultText(.noAmount) == "sin importe: guardado para revisarlo")
    }

    @Test func soloElCuerpoConBancoDetectadoTambien() {
        var ledger = Ledger()
        let pass = ledger.passQuickNotice("Revolut\nLucía Prados te ha enviado dinero. Pulsa para ver los detalles",
                                          bank: nil, now: t0)
        #expect(pass.outcome == .unreadWithoutAmount(bank: .rev))
        #expect(pass.result == .noAmount)
        // Por el intent clásico («Registrar aviso», banco elegido) tampoco se pierde.
        var classic = Ledger()
        let outcome = classic.ingest(.notification(bank: .tr, title: "Has pagado en Kiosco Mar", subtitle: nil, body: nil),
                                     now: t0)
        #expect(outcome == .unreadWithoutAmount(bank: .tr))
        #expect(classic.state.unread.first?.bank == .tr)
        // Repetido enseguida: duplicado, sin otro aviso sin leer.
        #expect(classic.ingest(.notification(bank: .tr, title: "Has pagado en Kiosco Mar", subtitle: nil, body: nil),
                               now: t0 + 5) == .duplicate)
        #expect(classic.state.unread.count == 1)
    }

    @Test func soloElCuerpoConDetectarYSinPistasQuedaSinIdentificar() {
        var ledger = Ledger()
        let pass = ledger.passQuickNotice("Lucía Prados te ha enviado dinero. Pulsa para ver los detalles", bank: nil, now: t0)
        #expect(pass.result == .unidentified)
        #expect(ledger.state.unread.count == 1)
        #expect(ledger.state.unread.first?.bank == nil)
    }

    @Test func frasesDeDineroSinImporte() {
        for text in ["Lucía Prados te ha enviado dinero", "Has recibido una transferencia", "Has recibido un Bizum de Pedro",
                     "Has pagado en Panadería Sol", "Has enviado dinero a Marta Gil", "Pedro Ruiz te ha hecho un Bizum",
                     "You received money from Lucía", "You paid at Panadería Sol",
                     // Ronda 2: todo lo que no es un código, una aprobación o un rechazo (el banco se conoce).
                     "Abre la app para ver las novedades", "Lucía te ha enviado un mensaje", "Has recibido un mensaje nuevo"] {
            #expect(parseNotification(bank: .rev, title: nil, subtitle: nil, body: text) == .noAmount, "\(text)")
        }
        // Códigos, aprobaciones, rechazos y avisos que no hablan de dinero: siguen ignorados.
        for text in ["Tu código es 482913", "Confirma el pago en la app", "Has pagado en Kiosco Mar: pago rechazado",
                     "Pago pendiente de aprobación"] {
            #expect(parseNotification(bank: .rev, title: nil, subtitle: nil, body: text) == .ignore, "\(text)")
        }
        var ledger = Ledger()
        #expect(ledger.passQuickNotice("Tu código es 482913", bank: .rev, now: t0).result == .ignored)
        #expect(ledger.state.unread.isEmpty)
    }

    // MARK: I-2 — El nombre de una persona con el ojo cerrado

    private func move(_ kind: MovementKind, _ cents: Int, _ merchant: String?, person: Bool? = nil, shop: Bool = false) -> Movement {
        Movement(bank: .rev, amountCents: cents, merchant: merchant, kind: kind, source: .notification, date: t0,
                 isShop: shop, personPayment: person)
    }

    @Test func ojoCerradoSinNombreDePersona() {
        let income = move(.income, 3_500, "Lucía Prados", person: true)
        let hiddenIncome = alertText(for: income, balance: 13_500, estimated: true, hidden: true)
        #expect(hiddenIncome.title == "Ingreso de una persona")
        #expect(!hiddenIncome.title.contains("Lucía") && !hiddenIncome.body.contains("Lucía"))
        let sent = move(.payment, -1_500, "Marta Gil", person: true)
        #expect(alertText(for: sent, balance: nil, estimated: false, hidden: true).title == "Pago a una persona")
        let bizum = move(.payment, -1_500, "Bizum a Marta")
        #expect(alertText(for: bizum, balance: nil, estimated: false, hidden: true).title == "Pago a una persona")
        // Ojo abierto: como siempre, con el nombre.
        #expect(alertText(for: income, balance: 13_500, estimated: true, hidden: false).title.contains("Lucía Prados"))
        // Tiendas: como hoy (el comercio sí sale con el ojo cerrado).
        let shop = move(.payment, -1_240, "Panadería Sol", shop: true)
        #expect(alertText(for: shop, balance: nil, estimated: false, hidden: true).title == "Pago en Panadería Sol")
        // Un ingreso de una empresa (reembolso) no es una persona.
        let refund = move(.income, 1_800, "Zapatería Norte")
        // Ronda 2: sin señal de tienda, sin nombre.
        #expect(alertText(for: refund, balance: nil, estimated: false, hidden: true).title == "Ingreso")
    }

    @Test func liveActivityYVistaAmpliadaSinNombreDePersona() {
        let income = move(.income, 3_500, "Lucía Prados", person: true)
        #expect(hasPersonCounterparty(income))
        #expect(lockScreenMerchant(for: income, hidden: true) == nil)
        #expect(lockScreenMerchant(for: income, hidden: false) == "Lucía Prados")
        let shop = move(.payment, -1_240, "Panadería Sol", shop: true)
        #expect(!hasPersonCounterparty(shop))
        #expect(lockScreenMerchant(for: shop, hidden: true) == "Panadería Sol")
        #expect(personHeadline(kind: .income) == "Ingreso de una persona")
        #expect(personHeadline(kind: .payment) == "Pago a una persona")

        let closed = movementNotificationUserInfo(movement: income, balances: ["rev": 13_500], previousBalance: 10_000,
                                                  estimated: true, merchantMonth: nil, todaySpentCents: nil, hidden: true)
        #expect(closed["merchant"] == nil)
        #expect(closed["person"] as? Bool == true)
        let open = movementNotificationUserInfo(movement: income, balances: ["rev": 13_500], previousBalance: 10_000,
                                                estimated: true, merchantMonth: nil, todaySpentCents: nil, hidden: false)
        #expect(open["merchant"] as? String == "Lucía Prados")
    }

    // MARK: m-1 / m-3 — Una sola alerta

    @Test func repartoDeLaAlerta() {
        // Prueba: solo el aviso local (ni Live Activity ni su alerta: el mismo movimiento no sale dos veces).
        #expect(movementAlertPlan(isTest: true, activityAlreadyShowing: false)
            == MovementAlertPlan(localPassive: false, showsActivity: false, activityAlert: false))
        #expect(movementAlertPlan(isTest: true, activityAlreadyShowing: true)
            == MovementAlertPlan(localPassive: false, showsActivity: false, activityAlert: false))
        // Real con una actividad ya en pantalla: alerta la actividad y el aviso local queda pasivo (sin segundo sonido).
        #expect(movementAlertPlan(isTest: false, activityAlreadyShowing: true)
            == MovementAlertPlan(localPassive: true, showsActivity: true, activityAlert: true))
        // Real sin actividad: como siempre (se crea la actividad sin alerta y el aviso local suena).
        #expect(movementAlertPlan(isTest: false, activityAlreadyShowing: false)
            == MovementAlertPlan(localPassive: false, showsActivity: true, activityAlert: false))
    }

    // MARK: m-4 — El comercio no es una hora ni el nombre de la app

    @Test func comercioNoEsHoraNiCabecera() {
        for raw in ["Revolut ahora\nHas pagado 12,50 €", "Revolut · ahora\nHas pagado 12,50 €", "13:52\nHas pagado 12,50 €",
                    "hace 2 min\nHas pagado 12,50 €", "Revolut\nahora\nHas pagado 12,50 €", "now\nHas pagado 12,50 €"] {
            let m = movement(parseQuickNotice(raw, bank: .rev))
            #expect(m?.amountCents == 1_250, "\(raw.debugDescription)")
            #expect(m?.merchant == nil, "\(raw.debugDescription): \(String(describing: m?.merchant))")
        }
        #expect(movement(parseQuickNotice("Mercadona\nHas pagado 12,50 €", bank: .rev))?.merchant == "Mercadona")
    }

    // MARK: m-6 — Reembolsos de empresas

    @Test func reembolsoDeUnaEmpresaNoEsUnaPersona() {
        for raw in ["Zapatería Norte te ha enviado un reembolso de 18 €", "Has recibido 18 €\nZapatería Norte te ha enviado una devolución",
                    "Zapatería Norte te ha enviado un refund de 18 €"] {
            let m = movement(parseQuickNotice(raw, bank: .rev))
            #expect(m?.kind == .income, "\(raw)")
            #expect(m?.amountCents == 1_800, "\(raw)")
            #expect(m?.merchant == "Zapatería Norte", "\(raw)")
            #expect(m?.personPayment == false, "\(raw)")
        }
        #expect(movement(parseQuickNotice("Lucía Prados te ha enviado 35 €", bank: .rev))?.personPayment == true)
    }

    // MARK: m-7 — Todas las formas

    @Test func formasParcialesYUnidas() {
        let title = movement(parseQuickNotice("Has recibido 35 €", bank: .rev))
        #expect(title?.kind == .income)
        #expect(title?.amountCents == 3_500)
        #expect(title?.merchant == nil)

        let joined = [
            "Has recibido 35 € - Lucía Prados te ha enviado dinero. Pulsa para ver los detalles",
            "Has recibido 35 €: Lucía Prados te ha enviado dinero. Pulsa para ver los detalles",
            "Has recibido 35 €\nLucía Prados te ha enviado dinero. Pulsa para ver los detalles",
            "Has recibido 35 € Lucía Prados te ha enviado dinero. Pulsa para ver los detalles",
            "Lucía Prados te ha enviado dinero. Pulsa para ver los detalles - Has recibido 35 €",
            "Lucía Prados te ha enviado dinero. Pulsa para ver los detalles: Has recibido 35 €",
            "Revolut · ahora\nHas recibido 35 €\nLucía Prados te ha enviado dinero. Pulsa para ver los detalles",
            "13:52\nHas recibido 35 €\nLucía Prados te ha enviado dinero. Pulsa para ver los detalles",
            "Revolut\nHas recibido 35 € - Lucía Prados te ha enviado dinero. Pulsa para ver los detalles",
        ]
        for raw in joined {
            let m = movement(parseQuickNotice(raw, bank: .rev))
            #expect(m?.kind == .income, "\(raw.debugDescription)")
            #expect(m?.amountCents == 3_500, "\(raw.debugDescription)")
            #expect(m?.merchant == "Lucía Prados", "\(raw.debugDescription): \(String(describing: m?.merchant))")
            #expect(m?.personPayment == true, "\(raw.debugDescription)")
        }
        // Con el nombre de la app delante y «Detectar»: se detecta Revolut.
        guard case let .notification(bank, _, _, _)? = parseQuickNotice(joined[8]) else {
            Issue.record("No se detectó Revolut")
            return
        }
        #expect(bank == .rev)
        // Vacío.
        var ledger = Ledger()
        #expect(ledger.passQuickNotice("", bank: .rev, now: t0).result == .empty)
        #expect(ledger.passQuickNotice("Revolut · ", bank: .rev, now: t0).result == .empty)
    }
}
