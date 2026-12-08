import Foundation
import Testing
@testable import MiBancoCore

/// Pantallas, ronda 2: lo que añade la vista ampliada del aviso, por tipo de contraparte y ojo.
@Suite struct ExpandedAlertExtrasTests {
    private func text(_ lines: [ExpandedAlertLine]) -> String {
        lines.map { "\($0.label) · \($0.value)" }.joined(separator: " | ")
    }

    private func extras(_ who: AlertCounterparty, name: String? = "Tienda Inventada", hidden: Bool,
                        count: Int? = 3) -> String {
        text(expandedAlertExtras(counterparty: who, shopName: name, hidden: hidden, monthCount: count,
                                 monthCents: hidden ? nil : 3_750, todaySpent: hidden ? nil : 4_210, hasTodaySpent: true))
    }

    @Test func shopWithTheEyeOpenNamesItAndCounts() {
        let t = extras(.shop, hidden: false)
        #expect(t.contains("Este mes en Tienda Inventada"))
        #expect(t.contains("3 compras") && t.contains("37,50"))
        #expect(t.contains("Hoy has gastado") && t.contains("42,10"))
    }

    @Test func shopWithTheEyeClosedHasNoDigitNorName() {
        let t = extras(.shop, hidden: true)
        #expect(t.contains("Este mes en este comercio"))
        #expect(t.contains("varias compras"))
        #expect(!t.contains("Tienda Inventada"))
        #expect(!t.contains { $0.isNumber }, "con el ojo cerrado, ningún dígito: \(t)")
        #expect(extras(.shop, hidden: true, count: 1).contains("una compra"))
    }

    @Test func personNeverSaysShopNorPurchases() {
        for hidden in [false, true] {
            let t = extras(.person, name: "Nombre Inventado", hidden: hidden)
            #expect(!t.contains("comercio") && !t.contains("compra"), "persona (ojo cerrado: \(hidden)): \(t)")
            #expect(!t.contains("Nombre Inventado"))
            if hidden { #expect(!t.contains { $0.isNumber }) }
        }
    }

    @Test func unknownCounterpartyNeverSaysShopNorPurchases() {
        for hidden in [false, true] {
            let t = extras(.unnamed, name: nil, hidden: hidden)
            #expect(!t.contains("comercio") && !t.contains("compra"), "sin saber (ojo cerrado: \(hidden)): \(t)")
            if hidden { #expect(!t.contains { $0.isNumber }) }
        }
    }

    /// Ronda 3 (R-4): con el ojo ABIERTO, una contraparte con nombre sin señal de tienda (que no es una persona) vuelve a
    /// tener su historial; con el ojo CERRADO, no (el nombre solo con una señal de tienda).
    @Test func namedCounterpartyWithoutShopSignalHasItsHistoryOnlyWithTheEyeOpen() {
        let open = extras(.unnamed, name: "Sitio Inventado", hidden: false)
        #expect(open.contains("Este mes en Sitio Inventado"), "ojo abierto: \(open)")
        #expect(open.contains("3 compras") && open.contains("37,50"), "ojo abierto: \(open)")
        let closed = extras(.unnamed, name: "Sitio Inventado", hidden: true)
        #expect(!closed.contains("Sitio Inventado") && !closed.contains("comercio") && !closed.contains("compra"),
                "ojo cerrado: \(closed)")
        #expect(!closed.contains { $0.isNumber }, "ojo cerrado: \(closed)")
        #expect(extras(.unnamed, name: "Sitio Inventado", hidden: false, count: 1).contains("1 compra"))
    }

    /// Un nombre en blanco no es una contraparte: sin historial con ningún ojo.
    @Test func blankNameWithoutShopSignalHasNoHistory() {
        for hidden in [false, true] {
            let t = extras(.unnamed, name: "   ", hidden: hidden)
            #expect(!t.contains("comercio") && !t.contains("compra"), "ojo cerrado = \(hidden): \(t)")
        }
    }

    @Test func nothingToAddIsEmpty() {
        let lines = expandedAlertExtras(counterparty: .person, shopName: nil, hidden: true, monthCount: 3, monthCents: nil,
                                        todaySpent: nil, hasTodaySpent: false)
        #expect(lines.isEmpty)
    }

    /// El tipo viaja en el aviso con el ojo abierto y cerrado, y es la regla de la pantalla bloqueada.
    @Test func counterpartyTravelsInTheNoticeWithBothEyes() {
        var shop = Movement(bank: .rev, amountCents: -1250, merchant: "Tienda Inventada", kind: .payment,
                            source: .notification, date: .now)
        shop.isShop = true
        var person = Movement(bank: .rev, amountCents: -1250, merchant: "Nombre Inventado", kind: .payment,
                              source: .notification, date: .now)
        person.personPayment = true
        let unnamed = Movement(bank: .rev, amountCents: -1250, merchant: nil, kind: .payment, source: .notification,
                               date: .now)
        for hidden in [false, true] {
            for (m, want) in [(shop, "shop"), (person, "person"), (unnamed, "unnamed")] {
                let info = movementNotificationUserInfo(movement: m, balances: [:], previousBalance: nil, estimated: false,
                                                        merchantMonth: nil, todaySpentCents: nil, hidden: hidden)
                #expect(info[AlertCounterparty.key] as? String == want, "\(want), ojo cerrado: \(hidden)")
            }
        }
    }

    @Test func multipleBalancesAddTotalLineOnlyWhenMoreThanOneBank() {
        let openMulti = expandedAlertExtras(counterparty: .shop, shopName: "Mercadona", hidden: false,
                                            monthCount: 2, monthCents: 2_500, todaySpent: 1_250, hasTodaySpent: true,
                                            totalCents: 377_475, hasMultipleBalances: true)
        let openText = text(openMulti)
        #expect(openText.contains("En tus cuentas") && openText.contains("3.774,75"))

        let closedMulti = expandedAlertExtras(counterparty: .shop, shopName: "Mercadona", hidden: true,
                                              monthCount: 2, monthCents: nil, todaySpent: nil, hasTodaySpent: true,
                                              totalCents: nil, hasMultipleBalances: true)
        let closedText = text(closedMulti)
        #expect(closedText.contains("En tus cuentas"))
        #expect(!closedText.contains { $0.isNumber }, "con el ojo cerrado, ningún dígito: \(closedText)")

        let singleBank = expandedAlertExtras(counterparty: .shop, shopName: "Mercadona", hidden: false,
                                             monthCount: 1, monthCents: 1_250, todaySpent: 1_250, hasTodaySpent: true,
                                             totalCents: 32_770, hasMultipleBalances: false)
        #expect(!text(singleBank).contains("En tus cuentas"), "con un solo banco no repite el saldo del cuerpo")
    }

    @Test func closedEyeUserInfoFlagsMultipleBalancesWithoutDigits() {
        let m = Movement(bank: .rev, amountCents: -500, merchant: "Tienda", kind: .payment,
                         source: .notification, date: .now, isShop: true)
        let multi = movementNotificationUserInfo(movement: m, balances: ["rev": 10_000, "ima": 20_000],
                                                 previousBalance: nil, estimated: false,
                                                 merchantMonth: nil, todaySpentCents: 500, hidden: true)
        #expect(multi["balances"] == nil)
        #expect(multi["hasMultipleBalances"] as? Bool == true)

        let single = movementNotificationUserInfo(movement: m, balances: ["rev": 10_000],
                                                  previousBalance: nil, estimated: false,
                                                  merchantMonth: nil, todaySpentCents: 500, hidden: true)
        #expect(single["hasMultipleBalances"] == nil)
        #expect(AlertActionID.openMovement == "OPEN_MOVEMENT")
    }

    @Test func testNoticeSampleExtrasUsesRealSpendOrFallback() {
        let empty = TestNotice.sampleExtras(todaySpentCents: 0)
        #expect(empty.merchantMonth.countThisMonth == 1)
        #expect(empty.merchantMonth.totalThisMonthCents == 1)
        #expect(empty.todaySpentCents == 1)

        let withReal = TestNotice.sampleExtras(todaySpentCents: 4_250)
        #expect(withReal.todaySpentCents == 4_250)
    }
}
