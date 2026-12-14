import ActivityKit
import AppIntents
import Foundation

/// Cierra la Live Activity de Onyx al instante desde la Isla Dinámica expandida o la pantalla bloqueada sin abrir la app
/// ni tocar el libro de movimientos. Solo termina las actividades locales en curso.
struct DismissLiveActivityIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Quitar actividad de Onyx"
    static let description = IntentDescription("Oculta la actividad en directo de la Isla Dinámica y la pantalla bloqueada.")
    static let openAppWhenRun = false
    static let isDiscoverable = false
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    func perform() async throws -> some IntentResult {
        for activity in Activity<MovementActivityAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        CFNotificationCenterPostNotification(
            center,
            CFNotificationName(MovementActivityAttributes.didEndDarwinName as CFString),
            nil,
            nil,
            true
        )
        return .result()
    }
}
