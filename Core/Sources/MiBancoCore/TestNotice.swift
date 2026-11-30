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

/// La Live Activity se actualiza sin alerta propia: el aviso local ya suena y queda en la lista. Con alerta, el mismo
/// texto podía salir dos veces.
public let liveActivityPlaysAlert = false
