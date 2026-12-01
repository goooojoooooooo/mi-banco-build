import Foundation
import Testing
@testable import MiBancoCore

// Avisos reales, ronda 3: la señal de tienda usa el `isShop` del propio movimiento (nombres de pila como «Max» o «Zara»
// no son tiendas), «operación pendiente» solo ignora sin importe, los avisos sin importe se guardan solo si dicen que se
// movió dinero, y las suscripciones siguen la misma regla con el ojo cerrado. Nombres e importes inventados.
@Suite struct AvisosRealesRonda3Tests {
    private let t0 = Date(timeIntervalSinceReferenceDate: 1_800_000_000)

    private func stored(_ raw: String, balance: Int? = nil) -> (Movement, LedgerState)? {
        var ledger = Ledger()
        if let balance { ledger.setBalance(.rev, cents: balance, now: t0 - 60) }
        guard case .stored(let m)? = ledger.passQuickNotice(raw, bank: .rev, now: t0).outcome else { return nil }
        return (m, ledger.state)
    }

    // MARK: N-1 — Nombres de pila que el directorio confunde con tiendas

    @Test func nombresDePilaNoSonTiendas() throws {
        let (max, _) = try #require(stored("Has recibido 20 € de Max Schmidt"))
        #expect(max.merchant == "Max Schmidt")
        #expect(lockScreenCounterparty(for: max) == .unnamed)
        #expect(alertText(for: max, balance: nil, estimated: false, hidden: true).title == "Ingreso")
        #expect(lockScreenMerchant(for: max, hidden: true) == nil)
        let info = movementNotificationUserInfo(movement: max, balances: [:], previousBalance: nil, estimated: false,
                                                merchantMonth: nil, todaySpentCents: nil, hidden: true)
        #expect(info["merchant"] == nil)

        let (zara, _) = try #require(stored("Has pagado 20 € a Zara López"))
        #expect(lockScreenCounterparty(for: zara) == .unnamed)
        #expect(alertText(for: zara, balance: nil, estimated: false, hidden: true).title == "Pago")
        #expect(lockScreenMerchant(for: zara, hidden: true) == nil)

        // Un título «Max» con el importe en el cuerpo: tampoco.
        let (title, _) = try #require(stored("Max\nHas recibido 20 €"))
        #expect(alertText(for: title, balance: nil, estimated: false, hidden: true).title == "Ingreso")

        // Una compra con tarjeta en Zara (el aviso dice « en »): sí lleva el nombre.
        let (shop, _) = try #require(stored("Has pagado 12,40 € en Zara"))
        #expect(shop.isShop)
        #expect(lockScreenCounterparty(for: shop) == .shop("Zara"))
        #expect(alertText(for: shop, balance: nil, estimated: false, hidden: true).title == "Pago en Zara")
        #expect(lockScreenMerchant(for: shop, hidden: true) == "Zara")
        // Una tienda conocida sin ambigüedad, sin « en »: también.
        let known = Movement(bank: .rev, amountCents: -1_250, merchant: "Mercadona", kind: .payment, source: .notification,
                             date: t0)
        #expect(lockScreenCounterparty(for: known) == .shop("Mercadona"))
    }

    @Test func avisosExtraSinNombreDePila() throws {
        let (pay, state) = try #require(stored("Has pagado 200 € a Zara López", balance: 100_000))
        let large = try #require(immediateAlerts(afterStoring: pay, in: state, now: t0, calendar: .current)
            .first { $0.kind == .largePayment })
        #expect(large.facts.counterparty == .unnamed)
        #expect(notificationText(for: large, hidden: true).title == "Pago grande")
        let (income, incomeState) = try #require(stored("Has recibido 900 € de Max Schmidt", balance: 100_000))
        let big = try #require(immediateAlerts(afterStoring: income, in: incomeState, now: t0, calendar: .current)
            .first { $0.kind == .largeIncome })
        #expect(notificationText(for: big, hidden: true).title == "Ingreso grande")
    }

    // MARK: N-2 — «Operación pendiente» con importe se apunta

    @Test func operacionPendienteConImporteSeApunta() {
        guard case .movement(let m) = parseNotification(bank: .rev, title: nil, subtitle: nil,
                                                        body: "Operación pendiente: compra de 12,50 € en Mercadona") else {
            Issue.record("Debía apuntarse como pago pendiente")
            return
        }
        #expect(m.kind == .payment)
        #expect(m.amountCents == 1_250)
        #expect(m.merchant == "Mercadona")
        #expect(m.isPending)
        #expect(parseNotification(bank: .rev, title: nil, subtitle: nil, body: "Tienes una operación pendiente") == .ignore)
    }

    // MARK: (a) — Sin importe: solo si dice que se movió dinero

    private let moneyWithoutAmount = [
        "Lucía Prados te ha enviado dinero. Pulsa para ver los detalles", "Bizum recibido", "Transferencia recibida",
        "Te han hecho una transferencia", "Pedro te ha pagado", "Compra con tarjeta en Kiosco Mar", "Pago realizado",
        "Cargo en cuenta", "Has recibido un dividendo", "Intereses abonados", "Pago de intereses",
        "You've received money", "Pedro paid you", "Pedro sent you…", "Payment received", "Card payment at Kiosco Mar",
    ]

    private let notMoney = ["Gana un 2 % TAE", "Tu tarjeta ya está activada", "Saldo: 300,00 €", "Nueva función disponible"]

    @Test func sinImporteSeGuardaSoloSiSeMovioDinero() {
        for text in moneyWithoutAmount {
            var ledger = Ledger()
            let pass = ledger.passQuickNotice(text, bank: .tr, now: t0)
            #expect(pass.result == .noAmount, "\(text)")
            #expect(ledger.state.unread.count == 1, "\(text)")
            #expect(textSaysMoneyMoved(text), "\(text)")
            // Con «Detectar» y sin banco tampoco se pierde (sin leer, con banco si el texto lo delata).
            var detect = Ledger()
            let unknown = detect.passQuickNotice(text, bank: nil, now: t0)
            #expect(unknown.result == .unidentified || unknown.result == .noAmount, "\(text): \(unknown.result)")
            #expect(detect.state.unread.count == 1, "\(text)")
        }
        for text in notMoney {
            var ledger = Ledger()
            let pass = ledger.passQuickNotice(text, bank: .tr, now: t0)
            #expect(pass.result == .ignored, "\(text)")
            #expect(ledger.state.unread.isEmpty, "\(text)")
            #expect(!textSaysMoneyMoved(text), "\(text)")
            var detect = Ledger()
            #expect(detect.passQuickNotice(text, bank: nil, now: t0).result == .ignored, "\(text)")
            #expect(detect.state.unread.isEmpty, "\(text)")
        }
        #expect(quickNoticeResultText(.ignored) == "ignorado: no era un movimiento")
        // Solo el saldo: ni sin leer ni saldo nuevo (como antes de esta función).
        var balance = Ledger()
        balance.setBalance(.tr, cents: 10_000, now: t0 - 60)
        #expect(balance.ingest(.notification(bank: .tr, title: nil, subtitle: nil, body: "Saldo disponible: 300,00 €"),
                               now: t0) == .ignored)
        #expect(balance.balance(.tr)?.cents == 10_000)
    }

    // MARK: m-N3 — Suscripciones

    private func sub(_ kind: InsightKind, _ merchant: String, facts: InsightFacts) -> Insight {
        Insight(id: "s", kind: kind, severity: .info, title: "\(merchant) 9,99 €", detail: nil, date: t0, bank: .rev,
                merchant: merchant, movementID: nil, facts: facts)
    }

    @Test func suscripcionesConLaMismaRegla() {
        #expect(notificationText(for: sub(.subscriptionPriceChange, "Luis", facts: InsightFacts(up: true, counterparty: .unnamed)),
                                 hidden: true).title == "Una suscripción ha subido de precio")
        #expect(notificationText(for: sub(.subscriptionPriceChange, "Luis", facts: InsightFacts(up: false, counterparty: .person)),
                                 hidden: true).title == "Una suscripción ha bajado de precio")
        #expect(notificationText(for: sub(.subscriptionPriceChange, "Spotify",
                                          facts: InsightFacts(up: true, counterparty: .shop("Spotify"))),
                                 hidden: true).title == "Spotify ha subido de precio")
        // Sin el dato: el directorio decide (sin alias ambiguos).
        #expect(notificationText(for: sub(.subscriptionUpcoming, "Luis", facts: InsightFacts(when: "mañana")),
                                 hidden: true).title == "Tienes un cobro próximo")
        #expect(notificationText(for: sub(.subscriptionUpcoming, "Max", facts: InsightFacts(when: "mañana")),
                                 hidden: true).title == "Tienes un cobro próximo")
        #expect(notificationText(for: sub(.subscriptionUpcoming, "Netflix", facts: InsightFacts(when: "mañana")),
                                 hidden: true).title == "Netflix se cobra mañana")
        // El recordatorio de la víspera.
        #expect(subscriptionReminderText(merchant: "Luis", amountCents: 50_000, bank: .rev, hidden: true).title
            == "Tienes un cobro próximo")
        #expect(subscriptionReminderText(merchant: "Netflix", amountCents: 1_399, bank: .rev, hidden: true).title
            == "Mañana se cobra Netflix")
        // Ojo abierto: como siempre.
        #expect(subscriptionReminderText(merchant: "Luis", amountCents: 50_000, bank: .rev, hidden: false).title
            .hasPrefix("Mañana se cobra Luis"))
    }

    @Test func elGeneradorDeSuscripcionesPasaLaContraparte() throws {
        let cal = Calendar.current
        func day(_ d: Int) -> Date { cal.date(byAdding: .day, value: d, to: t0)! }
        let rent = [-30, 0].map { Movement(bank: .rev, amountCents: $0 == 0 ? -52_000 : -50_000, merchant: "Luis",
                                            kind: .payment, source: .notification, date: day($0)) }
        let state = LedgerState(movements: rent)
        // m-N7: si el generador dejara de disparar, la prueba falla (no pasa sin comprobar nada).
        let change = try #require(immediateAlerts(afterStoring: rent[1], in: state, now: day(0), calendar: cal)
            .first { $0.kind == .subscriptionPriceChange })
        #expect(change.facts.counterparty == .unnamed)
        #expect(notificationText(for: change, hidden: true).title == "Una suscripción ha subido de precio")
    }
}
