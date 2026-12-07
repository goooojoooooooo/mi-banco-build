import MiBancoCore
import SwiftUI
import UIKit
import UserNotifications

// Seguridad pro: lo que Ajustes y la guía de conexión enseñan para dejar el iPhone como una app de tienda.

// MARK: - C-1: el archivo .pem no se queda en Archivos

/// El original del `.pem` que el dueño eligió en Archivos (quizá en iCloud Drive) no se queda ahí después de guardar la
/// clave en el Llavero. Lo único que se guarda es un booleano: si el dueño ya dijo que lo borró. Nunca la clave, ni su
/// contenido, ni la ruta del archivo.
@MainActor
enum KeyFileCleanup {
    static let acknowledgedKey = "keyFileCleanupAcknowledged"

    #if DEBUG
    /// La demo no toca `UserDefaults.standard`.
    private static var demoAcknowledged = false
    #endif

    static var acknowledged: Bool {
        get {
            #if DEBUG
            if DemoMode.isActive { return demoAcknowledged }
            #endif
            return UserDefaults.standard.bool(forKey: acknowledgedKey)
        }
        set {
            #if DEBUG
            if DemoMode.isActive {
                demoAcknowledged = newValue
                KeyFileReminder.shared.refresh()
                return
            }
            #endif
            UserDefaults.standard.set(newValue, forKey: acknowledgedKey)
            KeyFileReminder.shared.refresh()
        }
    }

    /// Borra el archivo elegido con el acceso que ya dio el selector de archivos (coordinado, como hace Archivos) y
    /// comprueba que ya no está. `false` si iOS no lo deja o sigue ahí: entonces el dueño lo borra a mano.
    nonisolated static func deleteOriginal(_ url: URL) async -> Bool {
        await Task.detached(priority: .userInitiated) {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            var coordinationError: NSError?
            var removed = false
            NSFileCoordinator().coordinate(writingItemAt: url, options: .forDeleting, error: &coordinationError) { target in
                removed = (try? FileManager.default.removeItem(at: target)) != nil
            }
            return coordinationError == nil && removed && !FileManager.default.fileExists(atPath: url.path)
        }.value
    }
}

/// Si Ajustes recuerda borrar el `.pem`: solo con la clave guardada y si el dueño nunca dijo que lo borró. Se decide una
/// vez por arranque (el Llavero no se lee en cada dibujo) y otra vez cuando cambia la respuesta.
@MainActor @Observable
final class KeyFileReminder {
    static let shared = KeyFileReminder()
    private(set) var shown = false

    private init() { refresh() }

    func refresh() {
        #if DEBUG
        if DemoMode.isActive {
            shown = DemoMode.showsKeyFileReminder && !KeyFileCleanup.acknowledged
            return
        }
        #endif
        shown = !KeyFileCleanup.acknowledged && BankingCredentialsReady.shared.ready
    }
}

/// Ajustes › Bancos: un recordatorio, una sola vez, para quien ya conectó antes de que la guía pidiera borrar el `.pem`.
/// No bloquea nada y se quita con «Entendido».
struct KeyFileReminderRow: View {
    private var reminder: KeyFileReminder { KeyFileReminder.shared }

    var body: some View {
        if reminder.shown {
            VStack(alignment: .leading, spacing: 10) {
                Label {
                    Text("Borra el archivo .pem de tu clave")
                        .titan(.option)
                        .foregroundStyle(Theme.label)
                } icon: {
                    Image(systemName: "doc.badge.ellipsis")
                        .foregroundStyle(Theme.warning)
                }
                Text("Tu clave ya está en el Llavero de este iPhone. Si el .pem que descargaste sigue en Archivos (o en iCloud Drive), bórralo y vacíalo también de «Eliminados recientemente».")
                    .titan(.meta)
                    .foregroundStyle(Theme.label2)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    KeyFileCleanup.acknowledged = true
                } label: {
                    Text("Entendido")
                        .titan(.option)
                        .fontWeight(.semibold)
                        .foregroundStyle(Theme.label)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(Theme.raised, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.pressable)
                .accessibilityIdentifier("settings-key-file-reminder-ok")
            }
            .padding(.vertical, 6)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("settings-key-file-reminder")
            .listRowBackground(Theme.grouped)
        }
    }
}

// MARK: - C-3: previsualizaciones en la pantalla bloqueada

/// Cómo tiene el dueño «Mostrar previsualizaciones» para Onyx: solo importa si es «Siempre» con los avisos en la pantalla
/// bloqueada. Se lee al abrir Ajustes y cada vez que la app vuelve a primer plano (quizá viene de cambiarlo).
@MainActor @Observable
final class LockScreenPreviews {
    static let shared = LockScreenPreviews()
    private(set) var always = false

    private init() {
        _ = NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil,
                                                   queue: .main) { _ in
            MainActor.assumeIsolated { LockScreenPreviews.shared.refresh() }
        }
        refresh()
    }

    func refresh() {
        #if DEBUG
        if DemoMode.isActive {
            always = DemoMode.previewsAlways
            return
        }
        #endif
        Task {
            let center = UNUserNotificationCenter.current()
            let previews = await center.notificationSettings().showPreviewsSetting
            let lockScreen = await center.notificationSettings().lockScreenSetting
            always = previews == .always && lockScreen == .enabled
        }
    }
}

/// Ajustes › Avisos: con previsualizaciones «Siempre», una línea que lo explica y el enlace a los ajustes de avisos de
/// Onyx en el iPhone. Sin interruptor propio: lo decide el ajuste del sistema.
struct LockScreenPreviewsRow: View {
    @Environment(\.openURL) private var openURL
    private var previews: LockScreenPreviews { LockScreenPreviews.shared }

    var body: some View {
        if previews.always {
            VStack(alignment: .leading, spacing: 10) {
                Text("Con las previsualizaciones en «Siempre», los importes se leen en la pantalla bloqueada. Mejor «Si está desbloqueado».")
                    .titan(.meta)
                    .foregroundStyle(Theme.label2)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                } label: {
                    Label("Abrir ajustes de avisos", systemImage: "bell.badge")
                        .titan(.option)
                        .foregroundStyle(Theme.label)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.pressable)
                .accessibilityIdentifier("settings-previews-open")
            }
            .padding(.vertical, 6)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("settings-previews-warning")
            .listRowBackground(Theme.grouped)
        }
    }
}
