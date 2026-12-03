import Foundation

/// Estado de la conexión de un banco. Solo lo que se puede mostrar: nunca ids de sesión, cuentas, IBAN ni claves
/// (eso vive en el Llavero).
public struct BankLinkInfo: Codable, Equatable, Sendable {
    public var connectedAt: Date
    public var consentValidUntil: Date
    public var lastAttemptAt: Date?
    public var lastSuccessAt: Date?
    public var problem: SyncProblem?
    public var backoffUntil: Date?
    /// Instantes de las últimas consultas al banco (para respetar su límite diario).
    public var fetchLog: [Date]
    public var historyLoaded: Bool
    /// Saldo 2: las mismas consultas de `fetchLog`, con qué las pidió (primera apertura del día, apertura, segundo plano
    /// o a mano). Opcional: un libro antiguo no lo tiene y sus entradas se cuentan como automáticas.
    public var quotaLog: [QuotaEntry]?

    public init(connectedAt: Date, consentValidUntil: Date) {
        self.connectedAt = connectedAt
        self.consentValidUntil = consentValidUntil
        self.lastAttemptAt = nil
        self.lastSuccessAt = nil
        self.problem = nil
        self.backoffUntil = nil
        self.fetchLog = []
        self.historyLoaded = false
        self.quotaLog = nil
    }
}

/// Qué pidió una consulta que gasta del límite diario del banco.
public enum QuotaKind: String, Codable, Sendable {
    /// La primera apertura de la app del día (desde las 05:00, hora del iPhone).
    case firstOpen
    /// Otra apertura (o vuelta a la app).
    case open
    /// La tarea de segundo plano.
    case background
    /// «Actualizar ahora», tirar hacia abajo o la consulta justo después de conectar: el dueño la pidió.
    case manual
    /// Integración: un aviso de dinero sin importe pidió poner ese banco al día (sin el dueño delante). Es automática.
    /// Una versión anterior de la app que no lo conozca lo lee como apertura (también automática).
    case notice

    /// Las automáticas no pueden pasar de 3 en 24 h: la cuarta queda para el dueño.
    public var isAutomatic: Bool { self != .manual }
}

/// Una consulta que llegó al banco y gastó una de sus 4 diarias.
public struct QuotaEntry: Codable, Equatable, Sendable {
    public var at: Date
    public var kind: QuotaKind

    public init(at: Date, kind: QuotaKind) {
        self.at = at
        self.kind = kind
    }

    enum CodingKeys: String, CodingKey { case at, kind }

    /// Un tipo que esta versión no conoce (escrito por una versión más nueva) se cuenta como apertura: automática, así
    /// nunca deja más consultas de la cuenta.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        at = try c.decode(Date.self, forKey: .at)
        kind = QuotaKind(rawValue: (try? c.decode(String.self, forKey: .kind)) ?? "") ?? .open
    }
}
