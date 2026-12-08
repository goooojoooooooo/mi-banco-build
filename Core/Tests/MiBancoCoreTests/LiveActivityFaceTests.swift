import Foundation
import Testing
@testable import MiBancoCore

/// Pantallas: la Live Activity de la pantalla bloqueada nunca se queda sin contenido, en ninguno de sus estados.
@Suite struct LiveActivityFaceTests {
    private func hasDigit(_ text: String) -> Bool { text.contains { $0.isNumber } }

    private func assertNothingEmpty(_ face: LiveActivityFace) {
        #expect(!face.headline.isEmpty)
        #expect(!face.amount.isEmpty)
        #expect(!face.balance.isEmpty)
        #expect(!face.bankName.isEmpty)
    }

    @Test func normalStateShowsTheFigures() {
        let face = LiveActivityFace(bank: "rev", merchant: "Prueba", isIncome: false, lastAmountCents: -1250,
                                    balanceCents: 32_770, hasBalance: nil, hidden: false)
        assertNothingEmpty(face)
        #expect(face.headline == "Prueba")
        #expect(face.amount.hasPrefix("−") && face.amount.contains("12,50"))
        #expect(face.balance.contains("327,70"))
        #expect(face.bankName == "Revolut")
        #expect(face.showsBalance)
    }

    /// Con el ojo cerrado: las máscaras, nunca un dígito (y sigue habiendo algo que leer).
    @Test func closedEyeShowsTheMasksAndNoDigit() {
        let withFigures = LiveActivityFace(bank: "rev", merchant: "Prueba", isIncome: false, lastAmountCents: -1250,
                                           balanceCents: 32_770, hasBalance: nil, hidden: true)
        let scrubbed = LiveActivityFace(bank: "rev", merchant: "Prueba", isIncome: false, lastAmountCents: nil,
                                        balanceCents: nil, hasBalance: true, hidden: true)
        for face in [withFigures, scrubbed] {
            assertNothingEmpty(face)
            #expect(!hasDigit(face.amount), "importe: \(face.amount)")
            #expect(!hasDigit(face.balance), "saldo: \(face.balance)")
            #expect(face.amount.hasPrefix("−"))
            #expect(face.showsBalance)
        }
    }

    /// Sin comercio, sin cifras y sin saldo (o con un comercio en blanco): textos de relleno, nunca vacíos.
    @Test func emptyStateStillHasContent() {
        for merchant in [nil, "", "   "] as [String?] {
            let face = LiveActivityFace(bank: "ima", merchant: merchant, isIncome: true, lastAmountCents: nil,
                                        balanceCents: nil, hasBalance: nil, hidden: false)
            assertNothingEmpty(face)
            #expect(face.headline == "Ingreso")
            #expect(face.amount.hasPrefix("+"))
            #expect(face.balance == "Saldo sin configurar")
            #expect(!face.showsBalance)
        }
        let payment = LiveActivityFace(bank: "tr", merchant: nil, isIncome: false, lastAmountCents: nil,
                                       balanceCents: nil, hasBalance: false, hidden: true)
        #expect(payment.headline == "Pago")
    }

    /// Una persona con el ojo cerrado (regla de plan-1): «Pago a una persona» / «Ingreso de una persona», nunca su
    /// nombre ni un importe; aunque el estado traiga un nombre.
    @Test func personWithTheEyeClosedIsNeverNamed() {
        let paid = LiveActivityFace(bank: "rev", merchant: nil, isIncome: false, lastAmountCents: nil, balanceCents: nil,
                                    hasBalance: true, hidden: true, person: true)
        #expect(paid.headline == "Pago a una persona")
        #expect(!hasDigit(paid.amount) && !hasDigit(paid.balance))
        let received = LiveActivityFace(bank: "ima", merchant: "Nombre Inventado", isIncome: true, lastAmountCents: nil,
                                        balanceCents: nil, hasBalance: nil, hidden: true, person: true)
        #expect(received.headline == "Ingreso de una persona")
        let open = LiveActivityFace(bank: "ima", merchant: "Nombre Inventado", isIncome: true, lastAmountCents: 2_000,
                                    balanceCents: nil, hasBalance: nil, hidden: false, person: true)
        #expect(open.headline == "Nombre Inventado", "con el ojo abierto, el nombre como siempre")
    }

    /// Una actividad de un banco que la app no conoce no tiene nada que enseñar: se termina.
    @Test func onlyKnownBanksAreShowable() {
        for bank in BankID.allCases { #expect(LiveActivityFace.isShowable(bank: bank.rawValue)) }
        #expect(!LiveActivityFace.isShowable(bank: ""))
        #expect(!LiveActivityFace.isShowable(bank: "otro"))
    }

    @Test func extraLinesAndIslandFooterShowTodayTotalAndShopHistory() {
        let face = LiveActivityFace(
            bank: "rev", merchant: "Mercadona", isIncome: false, lastAmountCents: -1_250,
            balanceCents: 32_770, hasBalance: nil, hidden: false,
            totalCents: 377_475, hasMultipleBalances: true,
            todaySpentCents: 4_210, hasTodaySpent: true,
            monthCount: 3, monthCents: 8_940, shop: true
        )
        #expect(face.extraLines.count == 2)
        #expect(face.extraLines[0].label == "Hoy has gastado" && face.extraLines[0].value.contains("42,10"))
        #expect(face.extraLines[1].label == "En tus cuentas" && face.extraLines[1].value.contains("3.774,75"))
        #expect(face.islandFooter?.contains("42,10") == true)
        #expect(face.islandFooter?.contains("3.774,75") == true)
        #expect(face.spokenExtras.contains("Hoy has gastado") && face.spokenExtras.contains("En tus cuentas"))

        let singleBankShop = LiveActivityFace(
            bank: "rev", merchant: "Mercadona", isIncome: false, lastAmountCents: -1_250,
            balanceCents: 32_770, hasBalance: nil, hidden: false,
            totalCents: 32_770, hasMultipleBalances: false,
            todaySpentCents: 1_250, hasTodaySpent: true,
            monthCount: 2, monthCents: 5_000, shop: true
        )
        #expect(singleBankShop.extraLines.count == 2)
        #expect(singleBankShop.extraLines[1].label == "Este mes en Mercadona")
        #expect(singleBankShop.extraLines[1].value.contains("2 compras") && singleBankShop.extraLines[1].value.contains("50,00"))
    }

    @Test func closedEyeExtrasNeverLeakDigitsOrPersonName() {
        let shopClosed = LiveActivityFace(
            bank: "rev", merchant: "Mercadona", isIncome: false, lastAmountCents: nil,
            balanceCents: nil, hasBalance: true, hidden: true,
            totalCents: nil, hasMultipleBalances: true,
            todaySpentCents: nil, hasTodaySpent: true,
            monthCount: 4, monthCents: nil, shop: true
        )
        #expect(shopClosed.extraLines.count == 2)
        for line in shopClosed.extraLines {
            #expect(!hasDigit(line.label) && !hasDigit(line.value), "dígito en extras: \(line)")
        }
        #expect(shopClosed.islandFooter.map { !hasDigit($0) } ?? true)
        #expect(!hasDigit(shopClosed.spokenExtras))

        let personClosed = LiveActivityFace(
            bank: "ima", merchant: "Nombre Inventado", isIncome: false, lastAmountCents: nil,
            balanceCents: nil, hasBalance: true, hidden: true, person: true,
            totalCents: nil, hasMultipleBalances: false,
            todaySpentCents: nil, hasTodaySpent: false,
            monthCount: 5, monthCents: nil, shop: false
        )
        #expect(personClosed.extraLines.isEmpty)
        #expect(personClosed.islandFooter == nil)
        #expect(!personClosed.spokenExtras.contains("Nombre Inventado"))

        let scrubbed = LiveActivityMoneyFields.composed(
            balance: 10_000, amountCents: -500, total: 50_000,
            todaySpentCents: 2_000, monthCents: 7_500, hasMultipleBalances: true, hidden: true
        )
        #expect(scrubbed.balanceCents == nil && scrubbed.lastAmountCents == nil && scrubbed.totalCents == nil)
        #expect(scrubbed.todaySpentCents == nil && scrubbed.monthCents == nil)
        #expect(scrubbed.hasTodaySpent == true && scrubbed.hasMultipleBalances == true)
    }
}
