import Foundation

/// Los textos de la Live Activity en la pantalla bloqueada (y en la Dynamic Island), sacados del estado de la actividad.
/// Ninguno sale vacío: sin comercio, «Pago» o «Ingreso» (con una persona, «Pago a una persona» / «Ingreso de una
/// persona», sin su nombre); sin cifra o con el ojo cerrado, la máscara; sin saldo
/// configurado, «Saldo sin configurar». Con el ojo cerrado no hay ningún dígito.
public struct LiveActivityFace: Equatable, Sendable {
    /// Lo que pasó: el comercio o, si no hay, «Pago»/«Ingreso».
    public let headline: String
    /// El importe con signo («−12,50 €»), o su máscara.
    public let amount: String
    /// Lo que queda en ese banco, su máscara, o «Saldo sin configurar».
    public let balance: String
    public let bankName: String
    /// Hay saldo (aunque vaya enmascarado): se dice «Te quedan … en Banco».
    public let showsBalance: Bool

    public init(bank: String, merchant: String?, isIncome: Bool, lastAmountCents: Int?, balanceCents: Int?,
                hasBalance: Bool?, hidden: Bool, person: Bool = false) {
        let name = merchant?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let kind: MovementKind = isIncome ? .income : .payment
        if person && (hidden || name.isEmpty) {
            // Una persona con el ojo cerrado: nunca su nombre (plan-1, avisos reales).
            headline = personHeadline(kind: kind)
        } else {
            headline = name.isEmpty ? (isIncome ? "Ingreso" : "Pago") : name
        }
        let negative = lastAmountCents.map { $0 < 0 } ?? !isIncome
        let positive = lastAmountCents.map { $0 > 0 } ?? isIncome
        if !hidden, let cents = lastAmountCents {
            amount = (cents < 0 ? "−" : "+") + formatEUR(abs(cents))
        } else {
            amount = AmountMask.text(negative: negative, showsPlus: positive)
        }
        showsBalance = balanceCents != nil || (hasBalance ?? false)
        if !showsBalance {
            balance = "Saldo sin configurar"
        } else if !hidden, let cents = balanceCents {
            balance = formatEUR(cents)
        } else {
            balance = AmountMask.text(negative: false, showsPlus: false)
        }
        bankName = BankID(rawValue: bank)?.displayName ?? bank
    }

    /// La actividad tiene algo que enseñar: es de un banco que la app conoce. Si no (un estado de otra versión o roto),
    /// la app la termina en vez de dejar en la pantalla bloqueada una actividad sin sentido.
    public static func isShowable(bank: String) -> Bool { BankID(rawValue: bank) != nil }
}
