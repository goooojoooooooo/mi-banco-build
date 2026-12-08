import Foundation

/// Quién es la contraparte de un aviso, para lo que añade la vista ampliada: la misma regla que la pantalla bloqueada
/// (`lockScreenCounterparty`). Viaja en el aviso (`userInfo["counterparty"]`) con el ojo abierto y cerrado: dice solo
/// el TIPO (tienda, persona o sin saber), nunca un nombre.
public enum AlertCounterparty: String, Equatable, Sendable {
    case shop, person, unnamed

    public init(_ m: Movement) {
        switch lockScreenCounterparty(for: m) {
        case .shop: self = .shop
        case .person: self = .person
        case .unnamed: self = .unnamed
        }
    }

    /// La clave en `userInfo`.
    public static let key = "counterparty"
}

/// Una fila de lo que añade la vista ampliada del aviso.
public struct ExpandedAlertLine: Equatable, Sendable {
    public let label: String
    public let value: String

    public init(label: String, value: String) {
        self.label = label
        self.value = value
    }
}

/// Lo que la vista ampliada añade al texto del aviso (que el sistema pone debajo). Nunca repite el importe del pago ni el
/// saldo. Vacío: nada que añadir (la extensión pide 1 pt).
/// - El historial «Este mes en …»:
///   - con el ojo ABIERTO, con una tienda o con cualquier contraparte con nombre que no sea una persona (ronda 3, R-4:
///     sin señal de tienda el texto del aviso ya dice «… en X»): su nombre, el número de compras y lo gastado;
///   - con el ojo CERRADO, solo con una tienda (señal positiva): «este comercio», «una compra» / «varias compras» y la
///     máscara;
///   - con una persona, o sin contraparte, nunca: ni «comercio» ni «compras».
/// - «Hoy has gastado»: la cifra con el ojo abierto, la máscara con el ojo cerrado.
/// - «En tus cuentas»: el total combinado cuando hay más de un banco con saldo (nunca repite el saldo único del cuerpo).
/// Con el ojo cerrado no sale ningún dígito ni ningún nombre.
public func expandedAlertExtras(
    counterparty: AlertCounterparty,
    shopName: String?,
    hidden: Bool,
    monthCount: Int?,
    monthCents: Int?,
    todaySpent: Int?,
    hasTodaySpent: Bool,
    totalCents: Int? = nil,
    hasMultipleBalances: Bool = false
) -> [ExpandedAlertLine] {
    var out: [ExpandedAlertLine] = []
    let mask = AmountMask.text(negative: false, showsPlus: false)
    let name = shopName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let hasHistory = hidden ? counterparty == .shop
                            : counterparty == .shop || (counterparty == .unnamed && !name.isEmpty)
    if hasHistory, let count = monthCount, count > 0 {
        if hidden {
            let times = count == 1 ? "una compra" : "varias compras"
            out.append(ExpandedAlertLine(label: "Este mes en este comercio", value: "\(times) · \(mask)"))
        } else {
            let place = name.isEmpty ? "este comercio" : name
            let times = count == 1 ? "1 compra" : "\(count) compras"
            let value = monthCents.map { "\(times) · \(formatEUR($0))" } ?? times
            out.append(ExpandedAlertLine(label: "Este mes en \(place)", value: value))
        }
    }
    if hidden {
        if hasTodaySpent { out.append(ExpandedAlertLine(label: "Hoy has gastado", value: mask)) }
        if hasMultipleBalances { out.append(ExpandedAlertLine(label: "En tus cuentas", value: mask)) }
    } else {
        if let today = todaySpent, today > 0 {
            out.append(ExpandedAlertLine(label: "Hoy has gastado", value: formatEUR(today)))
        }
        if hasMultipleBalances, let total = totalCents {
            out.append(ExpandedAlertLine(label: "En tus cuentas", value: formatEUR(total)))
        }
    }
    return out
}
