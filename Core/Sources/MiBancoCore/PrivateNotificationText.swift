import Foundation

// Avisos con el ojo cerrado (decisión del dueño: «Sí, ocultarlos»): si el modo privado está activado cuando la app
// compone un aviso, su texto plegado (pantalla de bloqueo, centro de avisos, alerta de la Live Activity) no lleva ningún
// importe ni saldo. Dice lo mínimo: qué ha pasado y dónde. Con el ojo abierto, el texto de siempre, sin cambiar una letra.
// Sin puntos de máscara dentro del texto del sistema: se quita la cifra y la frase que solo la llevaba a ella.

/// true si la contraparte es una persona: un envío a alguien o un ingreso que alguien te ha enviado (el aviso lo marcó,
/// o el texto lo dice: «Bizum de Carlos», «Transferencia de Ana»), nunca una tienda ni una cuenta propia.
public func hasPersonCounterparty(_ m: Movement) -> Bool {
    guard m.kind == .income else { return isPersonPayment(m) }
    guard !m.isShop, !mentionsOwnAccount(m.merchant) else { return false }
    return m.personPayment == true || saysPersonPayment(m.merchant)
}

/// Lo que se puede decir de la contraparte encima del bloqueo con el ojo cerrado.
public enum LockScreenCounterparty: Equatable, Sendable {
    /// Una tienda (señal positiva): con su nombre.
    case shop(String)
    /// Una persona: «… una persona», sin su nombre.
    case person
    /// Ni tienda ni persona segura (o sin nombre): «Pago» / «Ingreso» a secas.
    case unnamed
}

/// Quién es la contraparte para la pantalla bloqueada (una sola regla para el aviso, la vista ampliada, la Live
/// Activity y los avisos extra): el nombre solo con señal positiva de tienda (el aviso dice « en »/« at », o el
/// directorio la conoce); persona conocida → «una persona»; lo demás, sin nombre. Solo cambia lo que se ve con el ojo
/// cerrado: ni la categoría ni lo guardado.
public func lockScreenCounterparty(for m: Movement) -> LockScreenCounterparty {
    if hasPersonCounterparty(m) { return .person }
    guard let merchant = m.merchant, !merchant.trimmingCharacters(in: .whitespaces).isEmpty else { return .unnamed }
    // Con el `isShop` del propio movimiento: sin « en », los alias ambiguos del directorio («Max», «Zara»…) pueden
    // ser una persona y no cuentan como tienda.
    if m.isShop || merchantDomain(for: merchant, isShop: m.isShop) != nil { return .shop(merchant) }
    return .unnamed
}

/// El titular neutro de un movimiento con una persona, sin su nombre.
public func personHeadline(kind: MovementKind) -> String {
    kind == .income ? "Ingreso de una persona" : "Pago a una persona"
}

/// El comercio que puede verse encima del bloqueo (aviso, vista ampliada y Live Activity): con el ojo cerrado, solo
/// el de una tienda (`lockScreenCounterparty`) y sin cifras (SEC-06: «100 Montaditos», «O2», «MERCADONA 4521»...).
public func lockScreenMerchant(for m: Movement, hidden: Bool) -> String? {
    guard hidden else { return m.merchant }
    if case .shop(let name) = lockScreenCounterparty(for: m), !name.contains(where: \.isNumber) { return name }
    return nil
}

/// El aviso de un movimiento. Ojo abierto: `alertText` tal cual. Ojo cerrado (`lockScreenCounterparty`): una tienda,
/// «Pago en Mercadona»; una persona, «Ingreso de una persona» / «Pago a una persona»; lo demás, «Pago» / «Ingreso». De
/// cuerpo, solo el banco («Revolut»). Si el comercio lleva cifras (un teléfono, una referencia), sale sin él.
public func alertText(for m: Movement, balance: Int?, estimated: Bool, hidden: Bool) -> (title: String, body: String) {
    guard hidden else { return alertText(for: m, balance: balance, estimated: estimated) }
    let neutral = m.kind == .payment ? "Pago" : "Ingreso"
    switch lockScreenCounterparty(for: m) {
    case .person:
        return (personHeadline(kind: m.kind), m.bank.displayName)
    case .unnamed:
        return (neutral, m.bank.displayName)
    case .shop(let name):
        let title = m.kind == .payment ? "Pago en \(name)" : "Ingreso de \(name)"
        return withoutDigits((title, m.bank.displayName), else: (neutral, m.bank.displayName))
    }
}

/// El aviso de una idea (`immediateAlerts`). Ojo abierto: su título y su detalle de siempre. Ojo cerrado: la misma idea
/// sin cifras, compuesta desde sus campos (comercio, banco, `facts`), nunca analizando el título; el detalle que solo
/// daba la cifra desaparece. Última red: si aun así queda un dígito (un comercio con cifras), sale el texto neutro del
/// tipo, sin el comercio.
public func notificationText(for insight: Insight, hidden: Bool) -> (title: String, body: String) {
    guard hidden else { return (insight.title, insight.detail ?? "") }
    return withoutDigits(closedText(for: insight), else: neutralText(for: insight))
}

/// La idea sin cifras. En las de un movimiento (pago grande, poco habitual, ingreso grande, cobro duplicado), la misma
/// regla que el aviso del movimiento: el nombre solo de una tienda; una persona, «… una persona»; si no, sin nombre
/// (también una idea sin el dato).
private func closedText(for insight: Insight) -> (title: String, body: String) {
    let facts = insight.facts
    func counterpartySuffix(shop: String, person: String) -> String {
        switch facts.counterparty {
        case .shop(let name)?: return "\(shop)\(name)"
        case .person?: return person
        case .unnamed?, nil: return ""
        }
    }
    let paymentSuffix = counterpartySuffix(shop: " en ", person: " a una persona")
    switch insight.kind {
    case .largePayment:
        return ("Pago grande\(paymentSuffix)", "")
    case .unusualPayment:
        return ("Pago poco habitual\(paymentSuffix)", "")
    case .largeIncome:
        return ("Ingreso grande\(counterpartySuffix(shop: " de ", person: " de una persona"))", "")
    case .duplicateCharge:
        return ("Posible cobro duplicado\(paymentSuffix)", duplicateChargeDetail)
    case .subscriptionPriceChange:
        guard let up = facts.up else { return neutralText(for: insight) }
        // La misma regla: el nombre solo de una tienda.
        guard let merchant = subscriptionShopName(insight.merchant, counterparty: facts.counterparty) else {
            return ("Una suscripción ha \(up ? "subido" : "bajado") de precio", "")
        }
        return ("\(merchant) ha \(up ? "subido" : "bajado") de precio", "")
    case .subscriptionUpcoming:
        guard let when = facts.when else { return neutralText(for: insight) }
        guard let merchant = subscriptionShopName(insight.merchant, counterparty: facts.counterparty) else {
            return (upcomingChargeTitle, "")
        }
        return ("\(merchant) se cobra \(when)", "")
    case .lowBalance, .salary, .spendingPace, .weeklyDigest, .budgetWarning, .budgetExceeded:
        return neutralText(for: insight)
    }
}

/// El texto neutro de cada tipo: sin comercio y sin cifras (solo el banco y los campos sin importe de `facts`).
public func neutralText(for insight: Insight) -> (title: String, body: String) {
    let facts = insight.facts
    let scope = facts.budgetScope.map { " \($0)" } ?? ""
    switch insight.kind {
    case .lowBalance:
        return (insight.bank.map { "Saldo bajo en \($0.displayName)" } ?? "Saldo bajo", "")
    case .largePayment:
        return ("Pago grande", "")
    case .unusualPayment:
        return ("Pago poco habitual", "")
    case .salary:
        return ("Has recibido tu nómina", "")
    case .largeIncome:
        return ("Ingreso grande", "")
    case .duplicateCharge:
        return ("Posible cobro duplicado", duplicateChargeDetail)
    case .subscriptionPriceChange:
        return (facts.up.map { "Una suscripción ha \($0 ? "subido" : "bajado") de precio" }
                    ?? "Una suscripción ha cambiado de precio", "")
    case .subscriptionUpcoming:
        return (facts.when.map { "Una suscripción se cobra \($0)" } ?? "Una suscripción se cobra pronto", "")
    case .spendingPace:
        return (facts.up.map { "Vas por \($0 ? "encima" : "debajo") del mes pasado" } ?? "Tu ritmo de gasto ha cambiado", "")
    case .weeklyDigest:
        return weeklyDigestNeutralText
    case .budgetWarning:
        return ("Cerca del límite de tu presupuesto\(scope)", "")
    case .budgetExceeded:
        return ("Te has pasado del presupuesto\(scope)", "")
    }
}

/// La última red: `text` si no lleva ningún dígito; si no, `fallback` (y, si también lo llevara, un aviso genérico).
private func withoutDigits(
    _ text: (title: String, body: String), else fallback: (title: String, body: String)
) -> (title: String, body: String) {
    if !text.title.containsDigit, !text.body.containsDigit { return text }
    if !fallback.title.containsDigit, !fallback.body.containsDigit { return fallback }
    return ("Nuevo aviso", "")
}

/// El resumen semanal sin cifras (el mismo texto que ya llevan los domingos aún sin datos).
public let weeklyDigestNeutralText = (title: "Resumen semanal", body: "Tu resumen semanal está listo")

/// El recordatorio del día antes de cobrarse una suscripción. Ojo cerrado: sin el importe y respetando `counterparty`.
public func subscriptionReminderText(merchant: String, amountCents: Int, bank: BankID, hidden: Bool,
                                     counterparty: LockScreenCounterparty? = nil) -> (title: String, body: String) {
    let body = "En \(bank.displayName)"
    guard hidden else { return ("Mañana se cobra \(merchant): \(formatEUR(amountCents))", body) }
    // Ojo cerrado: el nombre solo de una tienda (el dato de la suscripción o el directorio sin alias ambiguos).
    guard subscriptionShopName(merchant, counterparty: counterparty) != nil else { return (upcomingChargeTitle, body) }
    return withoutDigits(("Mañana se cobra \(merchant)", body), else: ("Mañana se cobra una suscripción", body))
}

/// El resumen semanal programado: ojo abierto, sus cifras; ojo cerrado, el texto neutro.
public func weeklyDigestNotificationText(_ text: (title: String, body: String), hidden: Bool) -> (title: String, body: String) {
    hidden ? weeklyDigestNeutralText : text
}

private extension String {
    var containsDigit: Bool { contains { $0.isNumber } }
}

/// El aviso de un cobro próximo sin nombrar a quién (no es una tienda segura).
let upcomingChargeTitle = "Tienes un cobro próximo"

/// El nombre de una suscripción que puede verse con el ojo cerrado: el de una tienda (el dato del movimiento o, si no
/// lo hay, el directorio sin alias ambiguos); nil si puede ser una persona.
func subscriptionShopName(_ merchant: String?, counterparty: LockScreenCounterparty?) -> String? {
    guard let merchant else { return nil }
    switch counterparty {
    case .shop?: return merchant
    case .person?, .unnamed?: return nil
    case nil: return merchantDomain(for: merchant, isShop: false) != nil ? merchant : nil
    }
}
