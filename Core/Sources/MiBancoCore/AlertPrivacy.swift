import Foundation

/// Descripción mínima de un aviso ya entregado en el Centro de Notificaciones para decidir si se retira al cerrar el ojo.
public struct DeliveredAlertDescriptor: Equatable, Sendable {
    public let identifier: String
    public let categoryIdentifier: String

    public init(identifier: String, categoryIdentifier: String) {
        self.identifier = identifier
        self.categoryIdentifier = categoryIdentifier
    }
}

/// Identificadores compartidos de categorías de avisos que pueden llevar importes o saldos (M-5).
/// Única fuente de verdad entre Core, `AlertPoster` y `InsightNotifier`.
public enum AlertCategoryID {
    public static let movement = "MOVEMENT"
    public static let insight = "INSIGHT"
    /// Los avisos de Nyx (unión Nyx + seguridad, M-2): pueden llevar importes y el nombre de una persona.
    public static let nyx = "NYX"
}

/// Acciones rápidas seguras de los avisos locales (siempre en primer plano, pasando por Face ID; nunca escriben en fondo).
public enum AlertActionID {
    public static let openMovement = "OPEN_MOVEMENT"
}

/// Categorías de avisos locales que pueden llevar importes, saldos o nombres (`MOVEMENT`, `INSIGHT` y `NYX`).
/// `BRIEFING`, `BANK_CONSENT` y los avisos sin leer nunca llevan cifras y se conservan.
public let sensitiveAlertCategories: Set<String> = [AlertCategoryID.movement, AlertCategoryID.insight, AlertCategoryID.nyx]

/// Identificadores de los avisos entregados que deben quitarse del Centro de Notificaciones al activar el modo privado.
public func deliveredAlertIdentifiersToRemoveForPrivacy(
    _ delivered: [DeliveredAlertDescriptor],
    sensitiveCategories: Set<String> = sensitiveAlertCategories
) -> [String] {
    delivered
        .filter { sensitiveCategories.contains($0.categoryIdentifier) }
        .map(\.identifier)
}

/// Efectos de seguridad al cambiar el modo privado (ojo):
/// solo al cerrar el ojo (`false -> true`) se retiran avisos ya entregados con cifras (`SEC-06`)
/// y se detiene de inmediato la lectura en voz alta del resumen (`SEC-13`).
/// Abrir el ojo (`true -> false`) o repetir el mismo estado no dispara ninguno de los dos.
public struct PrivateModeTransitionEffects: Equatable, Sendable {
    public let removeDeliveredSensitiveAlerts: Bool
    public let stopBriefingSpeech: Bool

    public init(removeDeliveredSensitiveAlerts: Bool, stopBriefingSpeech: Bool) {
        self.removeDeliveredSensitiveAlerts = removeDeliveredSensitiveAlerts
        self.stopBriefingSpeech = stopBriefingSpeech
    }

    /// Al volver a primer plano con el ojo ya cerrado también se retiran los avisos con cifras (por si la app murió justo
    /// después de cerrar el ojo, antes de que la retirada se ejecutara). Es idempotente.
    public static func removesDeliveredAlertsOnBecomingActive(eyeClosed: Bool) -> Bool { eyeClosed }

    public static func evaluate(wasHidden: Bool, isHidden: Bool) -> PrivateModeTransitionEffects {
        let justClosed = !wasHidden && isHidden
        return PrivateModeTransitionEffects(
            removeDeliveredSensitiveAlerts: justClosed,
            stopBriefingSpeech: justClosed
        )
    }
}

/// Construye el diccionario `userInfo` de un aviso de movimiento.
/// - Con `hidden == false` (ojo abierto): incluye los campos de siempre sin cambiar ni un byte.
/// - Con `hidden == true` (ojo cerrado): omite `amountCents`, `balances`, `previousBalance`, `monthCents` y `todaySpent`,
///   enviando solo indicadores booleanos de presencia/signo para que la vista ampliada pinte las máscaras correctamente.
public func movementNotificationUserInfo(
    movement m: Movement,
    balances: [String: Int],
    previousBalance: Int?,
    estimated: Bool,
    merchantMonth: MerchantHistory?,
    todaySpentCents: Int?,
    hidden: Bool,
    totalCents: Int? = nil,
    hasMultipleBalances: Bool? = nil,
    routeKey: String = "route",
    routeValue: String = "movement",
    movementIDKey: String = "movementID"
) -> [String: Any] {
    var info: [String: Any] = [
        "bank": m.bank.rawValue,
        "isShop": m.isShop,
        routeKey: routeValue,
        movementIDKey: m.id.uuidString,
        "estimated": estimated,
        SharedPrivacy.key: hidden,
    ]
    if let merchant = lockScreenMerchant(for: m, hidden: hidden) { info["merchant"] = merchant }
    // Pantallas: el TIPO de contraparte (tienda, persona, sin saber), sin nombre, para lo que añade la vista ampliada.
    info[AlertCounterparty.key] = AlertCounterparty(m).rawValue
    // La vista ampliada dice «Ingreso de una persona» / «Pago a una persona» sin el nombre.
    if hidden && hasPersonCounterparty(m) { info["person"] = true }
    if let merchantMonth, merchantMonth.countThisMonth > 0 {
        info["monthCount"] = merchantMonth.countThisMonth
        if !hidden { info["monthCents"] = merchantMonth.totalThisMonthCents }
    }
    let isMulti = hasMultipleBalances ?? (balances.count > 1)
    if hidden {
        info["isIncome"] = m.amountCents > 0
        info["isNegative"] = m.amountCents < 0
        info["hasBalance"] = balances[m.bank.rawValue] != nil
        info["hasTodaySpent"] = (todaySpentCents ?? 0) > 0
        if isMulti { info["hasMultipleBalances"] = true }
    } else {
        info["amountCents"] = m.amountCents
        info["balances"] = balances
        if let previousBalance { info["previousBalance"] = previousBalance }
        if let todaySpentCents { info["todaySpent"] = todaySpentCents }
        if isMulti { info["hasMultipleBalances"] = true }
        if isMulti, let totalCents { info["totalCents"] = totalCents }
    }
    return info
}

/// Campos monetarios de `MovementActivityAttributes.ContentState` según el ojo:
/// con el ojo cerrado no viaja ninguna cifra (`nil`), solo indicadores de presencia (`hasBalance`, `hasTodaySpent`,
/// `hasMultipleBalances`).
public struct LiveActivityMoneyFields: Equatable, Sendable {
    public var balanceCents: Int?
    public var lastAmountCents: Int?
    public var totalCents: Int?
    public var hasBalance: Bool?
    public var todaySpentCents: Int?
    public var hasTodaySpent: Bool?
    public var monthCents: Int?
    public var hasMultipleBalances: Bool?

    public init(
        balanceCents: Int?,
        lastAmountCents: Int?,
        totalCents: Int?,
        hasBalance: Bool?,
        todaySpentCents: Int? = nil,
        hasTodaySpent: Bool? = nil,
        monthCents: Int? = nil,
        hasMultipleBalances: Bool? = nil
    ) {
        self.balanceCents = balanceCents
        self.lastAmountCents = lastAmountCents
        self.totalCents = totalCents
        self.hasBalance = hasBalance
        self.todaySpentCents = todaySpentCents
        self.hasTodaySpent = hasTodaySpent
        self.monthCents = monthCents
        self.hasMultipleBalances = hasMultipleBalances
    }

    public static func composed(
        balance: Int?,
        amountCents: Int,
        total: Int?,
        todaySpentCents: Int? = nil,
        monthCents: Int? = nil,
        hasMultipleBalances: Bool? = nil,
        hidden: Bool
    ) -> LiveActivityMoneyFields {
        let hasToday = (todaySpentCents ?? 0) > 0
        let hasMulti = hasMultipleBalances == true
        if hidden {
            return LiveActivityMoneyFields(
                balanceCents: nil,
                lastAmountCents: nil,
                totalCents: nil,
                hasBalance: balance != nil,
                todaySpentCents: nil,
                hasTodaySpent: hasToday ? true : nil,
                monthCents: nil,
                hasMultipleBalances: hasMulti ? true : nil
            )
        }
        return LiveActivityMoneyFields(
            balanceCents: balance,
            lastAmountCents: amountCents,
            totalCents: total,
            hasBalance: nil,
            todaySpentCents: hasToday ? todaySpentCents : nil,
            hasTodaySpent: hasToday ? true : nil,
            monthCents: monthCents,
            hasMultipleBalances: hasMulti ? true : nil
        )
    }

    public static func redactedForClosedEye(
        balanceCents: Int?,
        hasBalance: Bool?,
        todaySpentCents: Int? = nil,
        hasTodaySpent: Bool? = nil,
        hasMultipleBalances: Bool? = nil
    ) -> LiveActivityMoneyFields {
        let hasToday = ((todaySpentCents ?? 0) > 0) || (hasTodaySpent == true)
        return LiveActivityMoneyFields(
            balanceCents: nil,
            lastAmountCents: nil,
            totalCents: nil,
            hasBalance: (balanceCents != nil) || (hasBalance ?? false),
            todaySpentCents: nil,
            hasTodaySpent: hasToday ? true : nil,
            monthCents: nil,
            hasMultipleBalances: hasMultipleBalances == true ? true : nil
        )
    }
}

/// C-3: lo que dice el aviso cuando iOS oculta las previsualizaciones (pantalla bloqueada con «Si está desbloqueado» o
/// «Nunca»): solo en las categorías que pueden llevar cifras, sin importe, saldo ni nombre. Las demás no llevan cifras y
/// se quedan con el texto del sistema.
/// Unión Nyx + seguridad (M-2): los de Nyx dicen la frase genérica de Nyx (la misma que su último recurso sin cifras).
public func hiddenPreviewsPlaceholder(forCategory id: String) -> String? {
    guard sensitiveAlertCategories.contains(id) else { return nil }
    return id == AlertCategoryID.nyx ? "Tengo algo que contarte." : "Nuevo movimiento"
}
