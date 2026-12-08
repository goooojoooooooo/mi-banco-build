import UserNotifications
import MiBancoCore

/// Sin delegado, iOS no muestra avisos con la app en primer plano. También recibe el toque en un aviso
/// y se lo pasa a `AlertRouter` (Inicio con la hoja del movimiento, o la pestaña Avisos).
final class ForegroundPresenter: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    /// El centro guarda su delegado con referencia débil.
    static let shared = ForegroundPresenter()

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        if notification.request.content.categoryIdentifier == NyxNotifier.category {
            return []
        }
        return await Self.presentationOptions()
    }

    /// C-4: con el bloqueo de la app delante, el aviso va a la lista y suena como siempre, pero sin banner: nada con
    /// importes por encima del bloqueo. Ronda 1 (I-1): igual mientras la app sabe que la pantalla se graba o se duplica,
    /// para que el banner no quede en la grabación. Sin bloqueo ni grabación, como siempre.
    @MainActor
    static func presentationOptions() -> UNNotificationPresentationOptions {
        LockPresence.shared.showsLock || ScreenCapture.isActive ? [.list, .sound] : [.banner, .list, .sound]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier
            || response.actionIdentifier == AlertActionID.openMovement else { return }
        let route = AlertRoute(userInfo: response.notification.request.content.userInfo)
        await MainActor.run { AlertRouter.shared.open(route) }
    }
}
