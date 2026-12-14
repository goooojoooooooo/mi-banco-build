import Foundation
@preconcurrency import UserNotifications
import MiBancoCore

/// Sin delegado, iOS no muestra avisos con la app en primer plano. También recibe el toque en un aviso
/// (o en su acción «Ver movimiento») y se lo pasa a `AlertRouter` (Inicio con la hoja del movimiento, o la pestaña Avisos).
/// Usa las variantes con `completionHandler` en el hilo principal en lugar de `async` para que el puente de Swift 6
/// nunca invoque el `completionHandler` de UIKit desde el pool cooperativo al pulsar «Ver movimiento».
final class ForegroundPresenter: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    /// El centro guarda su delegado con referencia débil.
    static let shared = ForegroundPresenter()

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        let finish = CompletionBox(completionHandler)
        if notification.request.content.categoryIdentifier == NyxNotifier.category {
            Self.runOnMain { finish.call([]) }
            return
        }
        Self.runOnMain {
            let options = MainActor.assumeIsolated { Self.presentationOptions() }
            finish.call(options)
        }
    }

    /// C-4: con el bloqueo de la app delante, el aviso va a la lista y suena como siempre, pero sin banner: nada con
    /// importes por encima del bloqueo. Ronda 1 (I-1): igual mientras la app sabe que la pantalla se graba o se duplica,
    /// para que el banner no quede en la grabación. Sin bloqueo ni grabación, como siempre.
    @MainActor
    static func presentationOptions() -> UNNotificationPresentationOptions {
        LockPresence.shared.showsLock || ScreenCapture.isActive ? [.list, .sound] : [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let finish = CompletionBox(completionHandler)
        let actionID = response.actionIdentifier
        let request = response.notification.request
        let isMovementCategory = request.content.categoryIdentifier == AlertPoster.category
        let isTest = request.identifier == TestNotice.identifier
        let route: AlertRoute? = (actionID == UNNotificationDefaultActionIdentifier
            || actionID == AlertActionID.openMovement)
            ? AlertRoute(userInfo: request.content.userInfo, isTest: isTest)
            : nil
        if isMovementCategory {
            // Tocar el aviso, pulsar «Ver movimiento» o descartarlo deslizando quita también la Isla Dinámica al instante.
            Task { await LiveActivityController.endAll() }
        }
        Self.runOnMain {
            if let route {
                MainActor.assumeIsolated { AlertRouter.shared.open(route) }
            }
            finish.call()
        }
    }

    private nonisolated static func runOnMain(_ work: @escaping @Sendable () -> Void) {
        if Thread.isMainThread {
            work()
        } else {
            DispatchQueue.main.async(execute: work)
        }
    }
}

/// Envuelve el `completionHandler` de Objective-C (no marcado `Sendable`) para ejecutarlo siempre en el hilo principal.
private struct CompletionBox<Handler>: @unchecked Sendable {
    let call: Handler
    init(_ call: Handler) { self.call = call }
}
