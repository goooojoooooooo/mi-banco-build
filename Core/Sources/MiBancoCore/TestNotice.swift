import Foundation

/// El aviso de prueba de «Avisos al instante» («Probar aviso»): un pago de mentira de un céntimo, sin tocar el libro.
public enum TestNotice {
    /// Siempre el mismo identificador: un aviso de prueba nuevo SUSTITUYE al anterior en la lista, nunca se suma.
    public static let identifier = "onyx-test-notice"
    public static let merchant = "Prueba"
    public static let amountCents = -1
}

/// El identificador de la petición del aviso de un movimiento: el del movimiento o, para la prueba, siempre el mismo.
public func movementNotificationIdentifier(movementID: UUID, isTest: Bool) -> String {
    isTest ? TestNotice.identifier : movementID.uuidString
}

/// Cómo avisa un movimiento: el aviso local (normal o pasivo, sin sonido ni banner) y la Live Activity (si se muestra
/// y si su actualización lleva alerta propia).
public struct MovementAlertPlan: Equatable, Sendable {
    public let localPassive: Bool
    public let showsActivity: Bool
    public let activityAlert: Bool

    public init(localPassive: Bool, showsActivity: Bool, activityAlert: Bool) {
        self.localPassive = localPassive
        self.showsActivity = showsActivity
        self.activityAlert = activityAlert
    }
}

/// Una sola alerta por movimiento.
public func movementAlertPlan(isTest: Bool, activityAlreadyShowing: Bool) -> MovementAlertPlan {
    MovementAlertPlan(localPassive: false, showsActivity: true, activityAlert: false)
}
