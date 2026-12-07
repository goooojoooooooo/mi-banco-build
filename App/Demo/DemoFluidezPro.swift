#if DEBUG
import Foundation
import SwiftUI

/// Banderas y sonda DEBUG de Fluidez pro (`-MiBancoDemoFluidezProbe`, `-MiBancoDemoFastMinuteTick`).
/// Nunca existen en Release y, sin la bandera, no registran ni publican nada.
extension DemoMode {
    /// `-MiBancoDemoFluidezProbe`: publica `perf-fluidez` con recuentos estructurales para las pruebas de Fluidez pro.
    static let exposesFluidezProbe: Bool = isActive && arguments.contains("-MiBancoDemoFluidezProbe")

    /// `-MiBancoDemoFastMinuteTick`: el reloj por minuto de `BankLinkView` y `CardBack` dispara cada 2 s en la demo
    /// para comprobar en CI que solo se reevalúa la línea de estado y no la pantalla entera.
    static let fastMinuteTick: Bool = isActive && arguments.contains("-MiBancoDemoFastMinuteTick")
}

/// Reloj de minutos para `TimelineView`: en la app real (y sin bandera), siempre `.everyMinute`.
enum MinuteSchedule {
    static var intervalSeconds: TimeInterval? {
        DemoMode.fastMinuteTick ? 2 : nil
    }
}

/// Sonda estructural de Fluidez pro: cuenta montajes de la pila del banco, evaluaciones de pestañas ocultas,
/// evaluaciones de `BankLinkView` frente a su línea de estado y llamadas al calendario en `body` / `onAppear`.
@MainActor @Observable final class FluidezProbe {
    static let shared = FluidezProbe()

    private(set) var bankStackMounts = 0
    private(set) var hiddenGasto = 0
    private(set) var hiddenAvisos = 0
    private(set) var hiddenAjustes = 0
    private(set) var bankBodies = 0
    private(set) var bankStatusLines = 0
    private(set) var upcomingInBody = 0
    private(set) var moveMoneyInOnAppear = 0
    private(set) var fluidityLinkActive = 0
    /// Sube solo cuando se pide la lectura o cambian los contadores (nunca en el arranque normal sin bandera).
    private(set) var summary = ""

    private init() {
        if DemoMode.exposesFluidezProbe { publish() }
    }

    private func publish() {
        guard DemoMode.exposesFluidezProbe else { return }
        summary = [
            "pilaBanco=\(bankStackMounts)",
            "ocultaGasto=\(hiddenGasto)",
            "ocultaAvisos=\(hiddenAvisos)",
            "ocultaAjustes=\(hiddenAjustes)",
            "bancoCuerpos=\(bankBodies)",
            "bancoEstado=\(bankStatusLines)",
            "calendarioBody=\(upcomingInBody)",
            "moverOnAppear=\(moveMoneyInOnAppear)",
            "fluidezEnlace=\(fluidityLinkActive)",
        ].joined(separator: ";")
    }

    func noteBankStackMount() {
        guard DemoMode.exposesFluidezProbe else { return }
        bankStackMounts += 1
        publish()
    }

    func noteHiddenTab(_ tab: String) {
        guard DemoMode.exposesFluidezProbe else { return }
        // Aplazado al siguiente turno del actor principal para nunca mutar estado observable dentro de `body`.
        Task { @MainActor in
            switch tab {
            case "gasto": self.hiddenGasto += 1
            case "avisos": self.hiddenAvisos += 1
            case "ajustes": self.hiddenAjustes += 1
            default: break
            }
            self.publish()
        }
    }

    func noteBankBody() {
        guard DemoMode.exposesFluidezProbe else { return }
        Task { @MainActor in
            self.bankBodies += 1
            self.publish()
        }
    }

    func noteBankStatusLine() {
        guard DemoMode.exposesFluidezProbe else { return }
        Task { @MainActor in
            self.bankStatusLines += 1
            self.publish()
        }
    }

    func noteUpcomingInBody() {
        guard DemoMode.exposesFluidezProbe else { return }
        Task { @MainActor in
            self.upcomingInBody += 1
            self.publish()
        }
    }

    func noteMoveMoneyInOnAppear() {
        guard DemoMode.exposesFluidezProbe else { return }
        moveMoneyInOnAppear += 1
        publish()
    }

    func setFluidityLinkActive(_ active: Bool) {
        guard DemoMode.exposesFluidezProbe else { return }
        let next = active ? 1 : 0
        if fluidityLinkActive != next {
            fluidityLinkActive = next
            publish()
        }
    }
}

struct FluidezProbeElement: View {
    var body: some View {
        if DemoMode.exposesFluidezProbe {
            Color.clear
                .frame(width: 1, height: 1)
                .accessibilityElement()
                .accessibilityIdentifier("perf-fluidez")
                .accessibilityValue(FluidezProbe.shared.summary)
                .allowsHitTesting(false)
        }
    }
}
#endif
