import SwiftUI
import UIKit
import UserNotifications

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
        send()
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
#endif
