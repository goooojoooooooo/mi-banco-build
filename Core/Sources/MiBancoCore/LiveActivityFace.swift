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
    /// Filas extra para la pantalla bloqueada (hasta 2): gasto de hoy, total en cuentas o compras del mes.
    /// Con el ojo cerrado nunca llevan ningún dígito ni ningún nombre de persona o comercio dudoso.
    public let extraLines: [ExpandedAlertLine]
    /// Pie compacto de una línea para la Isla Dinámica expandida («Hoy 42,10 € · En tus cuentas 3.774,75 €»).
    public let islandFooter: String?
    /// Resumen hablado para VoiceOver de los datos extra (sin dígitos con el ojo cerrado).
    public let spokenExtras: String

    public init(
        bank: String,
        merchant: String?,
        isIncome: Bool,
        lastAmountCents: Int?,
        balanceCents: Int?,
        hasBalance: Bool?,
        hidden: Bool,
        person: Bool = false,
        totalCents: Int? = nil,
        hasMultipleBalances: Bool? = nil,
        todaySpentCents: Int? = nil,
        hasTodaySpent: Bool? = nil,
        monthCount: Int? = nil,
        monthCents: Int? = nil,
        shop: Bool? = nil
    ) {
        let name = merchant?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let kind: MovementKind = isIncome ? .income : .payment
        if person && (hidden || name.isEmpty) {
            // Una persona con el ojo cerrado: nunca su nombre (plan-1, avisos reales).
            headline = personHeadline(kind: kind)
        } else if hidden && name.contains(where: \.isNumber) {
            // SEC-06: con el ojo cerrado ningún dígito, tampoco dentro del nombre de una tienda.
            headline = isIncome ? "Ingreso" : "Pago"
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

        // Extras de pantalla bloqueada e Isla Dinámica: misma regla de privacidad que `expandedAlertExtras`.
        let counterparty: AlertCounterparty = person ? .person : (shop == true ? .shop : .unnamed)
        let hasToday = ((todaySpentCents ?? 0) > 0) || (hasTodaySpent == true)
        let hasMulti = hasMultipleBalances == true || (totalCents != nil && balanceCents != nil && totalCents != balanceCents)
        let mask = AmountMask.text(negative: false, showsPlus: false)

        var extras: [ExpandedAlertLine] = []
        var compactParts: [String] = []
        var spokenParts: [String] = []

        if hidden {
            if hasToday {
                extras.append(ExpandedAlertLine(label: "Hoy has gastado", value: mask))
                compactParts.append("Hoy \(mask)")
                spokenParts.append("Hoy has gastado importe oculto")
            }
            if hasMulti {
                extras.append(ExpandedAlertLine(label: "En tus cuentas", value: mask))
                compactParts.append("Total \(mask)")
                spokenParts.append("En tus cuentas importe oculto")
            }
            if extras.count < 2, counterparty == .shop, let count = monthCount, count > 0 {
                let times = count == 1 ? "una compra" : "varias compras"
                extras.append(ExpandedAlertLine(label: "Este mes en este comercio", value: "\(times) · \(mask)"))
                if compactParts.isEmpty { compactParts.append("Este mes: \(times)") }
                spokenParts.append("Este mes en este comercio, \(times), importe oculto")
            }
        } else {
            if let today = todaySpentCents, today > 0 {
                let formatted = formatEUR(today)
                extras.append(ExpandedAlertLine(label: "Hoy has gastado", value: formatted))
                compactParts.append("Hoy \(formatted)")
                spokenParts.append("Hoy has gastado \(formatted)")
            }
            if hasMulti, let total = totalCents {
                let formatted = formatEUR(total)
                extras.append(ExpandedAlertLine(label: "En tus cuentas", value: formatted))
                compactParts.append("Total \(formatted)")
                spokenParts.append("En tus cuentas \(formatted)")
            }
            let canShowHistory = counterparty == .shop || (counterparty == .unnamed && !name.isEmpty)
            if extras.count < 2, canShowHistory, let count = monthCount, count > 0 {
                let place = name.isEmpty ? "este comercio" : name
                let times = count == 1 ? "1 compra" : "\(count) compras"
                let value = monthCents.map { "\(times) · \(formatEUR($0))" } ?? times
                extras.append(ExpandedAlertLine(label: "Este mes en \(place)", value: value))
                if compactParts.isEmpty { compactParts.append("\(times) este mes") }
                spokenParts.append("Este mes en \(place), \(value)")
            }
        }

        extraLines = Array(extras.prefix(2))
        islandFooter = compactParts.isEmpty ? nil : compactParts.prefix(2).joined(separator: " · ")
        spokenExtras = spokenParts.isEmpty ? "" : " " + spokenParts.joined(separator: ". ") + "."
    }

    /// La actividad tiene algo que enseñar: es de un banco que la app conoce. Si no (un estado de otra versión o roto),
    /// la app la termina en vez de dejar en la pantalla bloqueada una actividad sin sentido.
    public static func isShowable(bank: String) -> Bool { BankID(rawValue: bank) != nil }
}
