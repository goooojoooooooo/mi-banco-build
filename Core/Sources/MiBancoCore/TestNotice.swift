import Foundation

/// El aviso de prueba de «Avisos al instante» («Probar aviso»): un pago de mentira de un céntimo, sin tocar el libro.
public enum TestNotice {
    /// Siempre el mismo identificador: un aviso de prueba nuevo SUSTITUYE al anterior en la lista, nunca se suma.
    public static let identifier = "onyx-test-notice"
    public static let merchant = "Prueba"
    public static let amountCents = -1

    /// Extras mínimos para que «Probar aviso» y «Probar Isla Dinámica» enseñen de verdad la franja Titanio
    /// («Este mes en Prueba» y «Hoy has gastado») usando el gasto real de hoy si existe (o el propio céntimo de prueba).
    public static func sampleExtras(todaySpentCents: Int) -> (merchantMonth: MerchantHistory, todaySpentCents: Int) {
        let sampleCents = abs(amountCents)
        let history = MerchantHistory(countThisMonth: 1, totalThisMonthCents: sampleCents, countAllTime: 1, firstDate: nil)
        return (history, max(todaySpentCents, sampleCents))
    }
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

    /// Si el aviso local va pasivo sabiendo si la actividad llegó a alertar.
    /// Si la actividad terminó entre medias y no alertó, el aviso local suena normal: el movimiento nunca queda mudo.
    public func localPassive(activityAlerted: Bool) -> Bool { localPassive && activityAlerted }
}

/// Una sola alerta por movimiento.
/// - Prueba: solo el aviso local; sin Live Activity (en la pantalla bloqueada saldría el mismo pago dos veces).
/// - Real con una actividad ya en pantalla: la actualización lleva su alerta (despliega la isla) y el aviso local va
///   pasivo (queda en la lista sin segundo sonido ni segundo banner).
/// - Real sin actividad: se crea la actividad (sin alerta) y el aviso local suena como siempre.
public func movementAlertPlan(isTest: Bool, activityAlreadyShowing: Bool) -> MovementAlertPlan {
    if isTest { return MovementAlertPlan(localPassive: false, showsActivity: false, activityAlert: false) }
    return MovementAlertPlan(localPassive: activityAlreadyShowing, showsActivity: true, activityAlert: activityAlreadyShowing)
}

/// Como mucho un aviso de «avisos por revisar» por banco y hora.
public func shouldPostUnreadNotice(lastPosted: Date?, now: Date) -> Bool {
    guard let lastPosted else { return true }
    // Un reloj que va hacia atrás no lo bloquea para siempre.
    return lastPosted > now || now.timeIntervalSince(lastPosted) >= 3_600
}

/// El identificador del aviso de «avisos por revisar» de un banco (uno nuevo sustituye al anterior).
public func unreadNoticeIdentifier(bank: BankID?) -> String { "unread-\(bank?.rawValue ?? "none")" }

/// El texto del aviso de «avisos por revisar»: sin importes ni nombres.
public func unreadNoticeText(bank: BankID?) -> (title: String, body: String) {
    let from = bank.map { "de \($0.displayName) " } ?? ""
    let unknown = bank == nil ? " (no se sabe de qué banco son)" : ""
    return ("Avisos por revisar", "Tienes avisos \(from)por revisar en \(appDisplayName)\(unknown). Ábrelo para verlos.")
}
