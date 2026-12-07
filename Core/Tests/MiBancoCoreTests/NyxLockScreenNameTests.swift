import Foundation
import Testing
@testable import MiBancoCore

// Unión con plan-1 (regla de la pantalla bloqueada): con el ojo cerrado, Nyx nunca dice el nombre de una persona ni un
// importe, en el aviso del sistema, en el aviso dentro de la app, en la lista ni en los botones. Solo nombra tiendas.

private let cal: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Europe/Madrid")!
    c.locale = Locale(identifier: "es_ES")
    return c
}()

private func nov(_ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
    cal.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
}

private func msg(_ s: NyxSituation, _ f: NyxFacts) -> NyxMessage {
    nyxMessage(for: NyxObservation(situation: s, subject: "t", priority: .normal, observedAt: nov(26), facts: f),
               now: nov(26), calendar: cal)
}

@Suite struct NyxLockScreenNameTests {
    @Test func unPagoGrandeAUnaPersonaNoDiceSuNombreConElOjoCerrado() throws {
        let m = Movement(bank: .rev, amountCents: -60_000, merchant: "Carlos Pérez", kind: .payment,
                         source: .notification, date: nov(26, 10), personPayment: true)
        let state = LedgerState(balances: [:], movements: [m], unread: [])
        let o = try #require(nyxMoneyObservations(state: state, book: AccountBook(), newMovementIDs: [m.id],
                                                  moment: .notice, now: nov(26, 10, 1), calendar: cal)
            .first { $0.situation == .largePayment })
        #expect(o.facts.merchantIsShop == false)
        let message = nyxMessage(for: o, now: nov(26, 10, 1), calendar: cal)
        let notif = nyxNotificationText(message, hidden: true)
        let display = nyxDisplayText(message, hidden: true)
        for text in [notif.title, notif.body, display] + nyxActionTitles(message, hidden: true) {
            #expect(!text.contains("Carlos") && !text.contains("Pérez"), "\(text)")
            #expect(!text.contains { $0.isNumber }, "\(text)")
        }
        // Con el ojo abierto, el nombre sigue saliendo como antes.
        #expect(render(message.open, .plain).contains("Carlos"))
    }

    @Test func unaTiendaSeSigueNombrandoConElOjoCerrado() throws {
        let m = Movement(bank: .rev, amountCents: -60_000, merchant: "Mercadona", kind: .payment,
                         source: .notification, date: nov(26, 10), isShop: true)
        let state = LedgerState(balances: [:], movements: [m], unread: [])
        let o = try #require(nyxMoneyObservations(state: state, book: AccountBook(), newMovementIDs: [m.id],
                                                  moment: .notice, now: nov(26, 10, 1), calendar: cal)
            .first { $0.situation == .largePayment })
        #expect(o.facts.merchantIsShop == true)
        #expect(nyxNotificationText(nyxMessage(for: o, now: nov(26, 10, 1), calendar: cal), hidden: true).body
            == "Pago grande en Mercadona, con Revolut.")
    }

    @Test func sinSenalDeTiendaNoSeNombraEnNingunaSituacion() {
        let id = UUID()
        let facts = NyxFacts(merchant: "Lucía Gómez", bank: .rev, movementID: id, cents: 5000, usualCents: 1000,
                             differenceCents: 100, day: nov(27), merchantIsShop: false)
        for situation in [NyxSituation.unusualPayment, .largePayment, .duplicateCharge, .subscriptionUp,
                          .subscriptionDown, .shortfall, .suggestMute] {
            let m = msg(situation, facts)
            let notif = nyxNotificationText(m, hidden: true)
            let texts = [notif.title, notif.body, nyxDisplayText(m, hidden: true), m.closedTitle, m.closed]
                + nyxActionTitles(m, hidden: true)
            for text in texts {
                #expect(!text.contains("Lucía") && !text.contains("Gómez"), "\(situation): \(text)")
            }
        }
    }

    @Test func entradasAntiguasSoloNombranTiendasDelDirectorio() {
        // Sin el dato (memoria de antes de la unión, o cobros previstos sin movimiento): solo tiendas conocidas.
        #expect(msg(.unusualPayment, NyxFacts(merchant: "Mercadona", bank: .rev, cents: 7000, usualCents: 2000)).closed
            == "Un pago en Mercadona más alto de lo habitual.")
        #expect(msg(.unusualPayment, NyxFacts(merchant: "Lucía Gómez", bank: .rev, cents: 7000, usualCents: 2000)).closed
            == "Un pago más alto de lo habitual.")
        #expect(nyxActionTitle(.muteMerchant("Lucía Gómez"), hidden: true) == "Silenciar este comercio")
        #expect(nyxActionTitle(.muteMerchant("Lucía Gómez"), hidden: false) == "Silenciar Lucía Gómez")
    }

    @Test func losDatosNuevosSeLeenYLosAntiguosTambien() throws {
        let f = NyxFacts(merchant: "Mercadona", merchantIsShop: true)
        let data = try JSONEncoder().encode(f)
        let decoded = try JSONDecoder().decode(NyxFacts.self, from: data)
        #expect(decoded == f)
        let old = try JSONDecoder().decode(NyxFacts.self, from: Data(#"{"merchant":"Mercadona"}"#.utf8))
        #expect(old.merchant == "Mercadona" && old.merchantIsShop == nil)
    }
}
