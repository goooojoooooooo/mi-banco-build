import Foundation

/// Cómo se pone al día un banco cuando el dueño abre la app (o vuelve a ella).
public enum BankOpenRefreshMode: Equatable, Sendable {
    /// El banco acepta las cabeceras que el iPhone puede dar sin preguntar a nadie: se consulta al abrir (120 s mínimo).
    case onOpen
    /// El banco pide algo que Onyx no envía (la IP) o no aceptó las cabeceras: va por el cupo de 4 cada 24 h.
    case dailyQuota
    /// Aún no se sabe qué pide el banco (`GET /aspsps` pendiente).
    case unknown
}

extension SyncPolicy {
    /// Hora (Madrid) en que empieza el día a efectos del cupo: la primera apertura desde esta hora siempre consulta.
    public static let wakingStartHour = 7
    /// Hora (Madrid) desde la que el segundo plano ya no gasta consultas hasta `wakingStartHour`.
    public static let wakingEndHour = 23
    /// Sin cabeceras aceptadas, entre una consulta y la siguiente apertura que no sea la primera del día.
    public static let quotaOpenSpacing: TimeInterval = 18_000
    /// Consultas de las 4 que pueden gastar el segundo plano y las aperturas que no son la primera del día.
    public static let sharedQuotaSlots = 2

    /// Stub (rojo).
    public static func nextQuotaOpenRefresh(_ link: BankLinkInfo?, now: Date, calendar: Calendar) -> Date? { nil }
}

/// Stub (rojo).
public func bankOpenRefreshMode(required: [String]?, available: [String: String], presenceRefused: Bool) -> BankOpenRefreshMode {
    .unknown
}

/// Stub (rojo).
public func marksPresenceRefused(_ error: Error, sentWithPSU: Bool) -> Bool { false }

/// Stub (rojo).
public func bankOpenRefreshNote(link: BankLinkInfo?, mode: BankOpenRefreshMode, now: Date, calendar: Calendar) -> String? {
    nil
}
