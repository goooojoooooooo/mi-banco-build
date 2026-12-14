import Synchronization
import SwiftUI
import UIKit
import UserNotifications

/// Ronda 1 (I-1): si ESTE proceso sabe ahora que la pantalla se graba, se duplica o se comparte. Lo escribe
/// `AppPreferences.screenCaptured` (que alimenta `ScreenCaptureWatcher` con la escena de la app) y lo leen, desde
/// cualquier hilo, quienes componen lo que sale fuera de las vistas: el texto y la carga de los avisos y la Live Activity
/// (`AlertPoster.eyeClosed`) y si un aviso con la app delante sale como banner (`ForegroundPresenter`). Solo en memoria:
/// nunca se guarda, y un proceso que no tiene la escena delante (un intent que arranca la app en segundo plano) no lo sabe
/// y lo deja en «no».
enum ScreenCapture {
    private static let state = Mutex(false)

    static var isActive: Bool {
        get { state.withLock { $0 } }
        set { state.withLock { $0 = newValue } }
    }
}

/// C-4: si el bloqueo de la app está delante ahora mismo. Lo escribe la carcasa (`AppShellView`, con `shell.showsLock`)
/// y lo lee `ForegroundPresenter` para no sacar un banner con importes por encima del bloqueo. Empieza en «sí»: hasta
/// que la carcasa lo diga, un aviso nunca sale como banner.
@MainActor @Observable
final class LockPresence {
    static let shared = LockPresence()
    var showsLock = true
}

/// C-6: mira si la escena se está grabando, duplicando o compartiendo (`UITraitCollection.sceneCaptureState`, iOS 17+)
/// y se lo cuenta a las preferencias (`AppPreferences.screenCaptured`): mientras dure, todo se dibuja con el ojo
/// cerrado sin tocar el ojo guardado. Es una vista UIKit de tamaño cero que solo despierta cuando cambia ese rasgo:
/// sin grabación no cuesta nada. En la demo (DEBUG), `-MiBancoDemoCapture` simula la grabación.
struct ScreenCaptureWatcher: View {
    let preferences: AppPreferences

    var body: some View {
        content
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private var content: some View {
        #if DEBUG
        if DemoMode.simulatesCapture {
            Color.clear.task {
                report(true)
                guard let seconds = DemoMode.captureEndsSeconds else { return }
                try? await Task.sleep(for: .seconds(seconds))
                report(false)
            }
        } else {
            CaptureTraitReader(report: report)
        }
        #else
        CaptureTraitReader(report: report)
        #endif
    }

    private func report(_ captured: Bool) {
        // Solo si cambia: escribir el mismo valor también avisaría a todas las vistas que leen el ojo.
        if preferences.screenCaptured != captured { preferences.screenCaptured = captured }
    }
}

private struct CaptureTraitReader: UIViewRepresentable {
    let report: (Bool) -> Void

    func makeUIView(context: Context) -> CaptureTraitView {
        let view = CaptureTraitView()
        view.report = report
        return view
    }

    func updateUIView(_ view: CaptureTraitView, context: Context) {
        view.report = report
    }
}

private final class CaptureTraitView: UIView {
    var report: ((Bool) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        registerForTraitChanges([UITraitSceneCaptureState.self]) { (view: CaptureTraitView, _: UITraitCollection) in
            view.send()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        Task { @MainActor [weak self] in
            self?.send()
        }
    }

    private func send() {
        guard window != nil else { return }
        report?(traitCollection.sceneCaptureState == .active)
    }
}

#if DEBUG
/// La sonda de seguridad pro (`-MiBancoDemoSecurityProbe`, identificador `security-probe`): si un aviso con la app delante
/// saldría como banner ahora mismo (C-4) y el ojo guardado y el efectivo (C-6).
struct SecurityProbeView: View {
    @Environment(AppPreferences.self) private var preferences

    var body: some View {
        let banner = ForegroundPresenter.presentationOptions().contains(.banner)
        let word = { (closed: Bool) in closed ? "cerrado" : "abierto" }
        Color.clear
            .frame(width: 1, height: 1)
            .accessibilityElement()
            .accessibilityIdentifier("security-probe")
            .accessibilityValue("avisoBanner=\(banner ? "si" : "no");ojoGuardado=\(word(preferences.ownerPrivateMode));ojo=\(word(preferences.privateMode))")
            .allowsHitTesting(false)
    }
}

/// Unión Nyx + seguridad (I-1), `-MiBancoDemoCaptureSwitch`: un botón dentro de la hoja de Nyx que empieza o acaba una
/// grabación simulada con la hoja abierta. No escribe las preferencias: cambia el rasgo `sceneCaptureState` de la escena
/// (`traitOverrides`), así que el cambio recorre el mismo camino que una grabación de verdad (`CaptureTraitView` →
/// `ScreenCaptureWatcher` → ojo efectivo). Su valor dice lo que ha llegado a la hoja.
/// Asistente y ojo (m-2): al acabar, QUITA el override (no lo deja en «inactiva»), así el rasgo real de la escena vuelve a
/// mandar y una grabación de verdad posterior se sigue viendo. No se combina con `-MiBancoDemoCapture`: esa bandera
/// simula la grabación sin el lector del rasgo (`ScreenCaptureWatcher`), así que con las dos este botón no cambia nada.
struct DemoCaptureSwitch: View {
    @Environment(AppPreferences.self) private var preferences

    var body: some View {
        Button {
            let start = !preferences.screenCaptured
            for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
                if start {
                    scene.traitOverrides.sceneCaptureState = .active
                } else {
                    scene.traitOverrides.remove(UITraitSceneCaptureState.self)
                }
            }
        } label: {
            Text(preferences.screenCaptured ? "REC" : "rec")
                .font(.caption2)
                .foregroundStyle(Theme.label3)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("demo-capture-switch")
        .accessibilityValue("grabando=\(preferences.screenCaptured ? "si" : "no");ojo=\(preferences.privateMode ? "cerrado" : "abierto")")
    }
}
#endif
