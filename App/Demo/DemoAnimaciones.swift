#if DEBUG
import SwiftUI

// Banderas y sonda de la ronda «Animaciones que aportan» (vídeos). Solo DEBUG: en Release no existe nada de esto.
// Cada bandera usa `DemoMode.arguments` (`DemoMode.swift` no se toca).
extension DemoMode {
    /// `-MiBancoDemoAnimProbe`: publica la sonda `animaciones-probe` (recuentos, nunca importes ni textos).
    static var exposesAnimProbe: Bool { isActive && arguments.contains("-MiBancoDemoAnimProbe") }

    /// `-MiBancoDemoAnimNoInsights`: Avisos sin novedades (el vacío con su sello).
    static var animHidesInsights: Bool { isActive && arguments.contains("-MiBancoDemoAnimNoInsights") }

    /// `-MiBancoDemoAnimNothingNew`: la vista previa de extracto de la demo (`-MiBancoDemoImport`) trae solo filas que se
    /// ignoran: «Nada nuevo que importar».
    static var animNothingNewStatement: Bool { isActive && arguments.contains("-MiBancoDemoAnimNothingNew") }

    /// Un extracto de Revolut con dos filas que no se importan (otro producto y otra divisa): sin movimientos ni saldo.
    static func nothingNewRevolutStatementData() -> Data {
        let header = "Type,Product,Started Date,Completed Date,Description,Amount,Fee,Currency,State,Balance"
        let rows = [
            "Card Payment,Savings,2026-10-01 10:00:00,2026-10-01 10:00:00,Vault,-5.00,0.00,EUR,COMPLETED,10.00",
            "Card Payment,Current,2026-10-02 10:00:00,2026-10-02 10:00:00,Shop US,-3.00,0.00,USD,COMPLETED,1.00",
        ]
        return Data((([header] + rows).joined(separator: "\n") + "\n").utf8)
    }
}

/// Solo DEBUG: lo que han hecho las animaciones de esta ronda, para que las pruebas de toque lo lean. Solo cuenta.
@MainActor @Observable final class AnimProbe {
    static let shared = AnimProbe()

    /// Veces que la cifra de la remunerada en Ajustes ha cambiado a la vista (rueda).
    var savingsRolls = 0
    /// Veces que la fila de la remunerada ha trazado su ✓ tras guardar un saldo nuevo en la hoja.
    var savingsChecks = 0
    /// Veces que el sello de Avisos vacío se ha trazado.
    var sealDraws = 0
    /// Veces que «Nada nuevo que importar» ha trazado su ✓.
    var nothingNewChecks = 0
    /// Veces que un botón con `PressableButtonStyle` o `RowPressStyle` se ha hundido (respuesta al toque).
    var presses = 0

    var summary: String {
        [
            "remuneradaRuedas=\(savingsRolls)", "remuneradaChecks=\(savingsChecks)", "sello=\(sealDraws)",
            "nadaNuevo=\(nothingNewChecks)", "pulsaciones=\(presses)",
        ].joined(separator: ";")
    }
}

/// Solo DEBUG y solo con la sonda: cuenta cada vez que un estilo de pulsación del kit se hunde. Sin la bandera no añade
/// nada a la vista.
struct PressProbeHook: ViewModifier {
    let pressed: Bool

    @ViewBuilder func body(content: Content) -> some View {
        if DemoMode.exposesAnimProbe {
            content.onChange(of: pressed) { _, now in
                if now { AnimProbe.shared.presses += 1 }
            }
        } else {
            content
        }
    }
}

/// El elemento invisible que publica `AnimProbe.summary` (identificador `animaciones-probe`), solo con la bandera. Puede
/// haber varios montados (uno por pantalla): todos dicen lo mismo.
struct AnimProbeView: View {
    var body: some View {
        if DemoMode.exposesAnimProbe {
            Color.clear
                .frame(width: 1, height: 1)
                .accessibilityElement()
                .accessibilityIdentifier("animaciones-probe")
                .accessibilityValue(AnimProbe.shared.summary)
                .allowsHitTesting(false)
        }
    }
}
#endif
