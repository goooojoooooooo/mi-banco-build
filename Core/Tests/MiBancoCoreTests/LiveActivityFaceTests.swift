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
}
