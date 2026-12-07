#if DEBUG
import SwiftUI

// Banderas y sonda de la ronda «Animaciones que aportan» (vídeos). Solo DEBUG: en Release no existe nada de esto.
// Cada bandera usa `DemoMode.arguments` (`DemoMode.swift` no se toca).
extension DemoMode {
    /// `-MiBancoDemoAnimProbe`: publica la sonda `animaciones-probe` (recuentos, nunca importes ni textos). Se lee en el
    /// cuerpo de cada botón con estilo de pulsación (`PressProbeHook`): se calcula una sola vez al arrancar, como las
    /// banderas que se leen en caliente en `DemoMode.swift` (`forcesReduceMotion`), y no en cada evaluación.
    static let exposesAnimProbe: Bool = isActive && arguments.contains("-MiBancoDemoAnimProbe")

    /// `-MiBancoDemoAnimNoInsights`: Avisos sin novedades (el vacío con su sello).
    /// Se lee en el cuerpo de Avisos: una sola vez al arrancar.
    static let animHidesInsights: Bool = isActive && arguments.contains("-MiBancoDemoAnimNoInsights")

    /// `-MiBancoDemoNyxVoiceLevel`: el oyente de la demo hace como que el dueño habla (2 s callado y luego sílabas) y
    /// esa voz pasa por el mismo medidor de nivel que la de verdad.
    static var nyxDemoVoiceLevel: Bool { isActive && arguments.contains("-MiBancoDemoNyxVoiceLevel") }

    /// `-MiBancoDemoAnimNothingNew`: la vista previa de extracto de la demo (`-MiBancoDemoImport`) trae solo filas que se
    /// ignoran: «Nada nuevo que importar».
    /// `-MiBancoDemoAnimBankArrival <s>`: s segundos después de abrir la pantalla de un banco llega un movimiento por el
    /// camino de siempre (`demoSimulateArrival`: un pago de Cartera a imagin; con `-MiBancoDemoArrivalIncome`, un ingreso
    /// en Revolut). Una sola vez por pantalla montada.
    static var animBankArrivalAfter: Double? {
        guard isActive else { return nil }
        return value(after: "-MiBancoDemoAnimBankArrival").flatMap(Double.init)
    }

    /// `-MiBancoDemoAnimBankArrivalDocked` (con la anterior): el movimiento espera además a que la hoja esté acoplada (el
    /// título pequeño a la vista) y llega 1 s después.
    static var animBankArrivalWhenDocked: Bool { isActive && arguments.contains("-MiBancoDemoAnimBankArrivalDocked") }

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
    /// Nyx escuchando: niveles de voz publicados, el último nivel (dos decimales), el más alto desde el último cero y
    /// cuántas veces se ha puesto a cero.
    var voicePublishes = 0
    var voiceLevel = 0.0
    var voicePeak = 0.0
    var voiceResets = 0
    /// La pantalla de un banco: llegadas vistas a la vista, filas montadas como nuevas, fondos apagados tras el momento y
    /// cambios del saldo del título pequeño mientras se ve.
    var bankArrivals = 0
    var bankFreshRows = 0
    var bankFreshFaded = 0
    var bankMiniRolls = 0
    /// La hoja de Nyx: el borde de arriba de la barra de abajo y el desplazamiento de la lista (puntos, redondeados). Solo
    /// con la sonda.
    var nyxBar = 0
    /// Veces que han aparecido las barras compactas de la escucha (junto al micrófono).
    var listeningWaves = 0
    var nyxOffset = 0

    func nyxBarTop(_ top: CGFloat) {
        guard DemoMode.exposesAnimProbe, top.isFinite else { return }
        let value = Int(top.rounded())
        if value != nyxBar { nyxBar = value }
    }

    func nyxListOffset(_ offset: CGFloat) {
        guard DemoMode.exposesAnimProbe, offset.isFinite else { return }
        let value = Int(offset.rounded())
        if value != nyxOffset { nyxOffset = value }
    }

    /// La llegada de `-MiBancoDemoAnimBankArrival` ya está pedida (una por arranque, aunque se vuelva a abrir el banco).
    @ObservationIgnored var bankArrivalScheduled = false
    /// Veces que se ha calculado el cuerpo de la hoja de Nyx (no se observa: se lee con lo demás).
    @ObservationIgnored var sheetBodies = 0

    func voicePublished(_ level: Double) {
        voicePublishes += 1
        voiceLevel = level
        voicePeak = max(voicePeak, level)
    }

    func voiceReset() {
        voiceResets += 1
        voiceLevel = 0
    }

    var summary: String {
        [
            "remuneradaRuedas=\(savingsRolls)", "remuneradaChecks=\(savingsChecks)", "sello=\(sealDraws)",
            "nadaNuevo=\(nothingNewChecks)", "pulsaciones=\(presses)",
            "nivelesVoz=\(voicePublishes)", "nivelVoz=\(String(format: "%.2f", voiceLevel))",
            "picoVoz=\(String(format: "%.2f", voicePeak))", "cerosVoz=\(voiceResets)", "cuerposHoja=\(sheetBodies)",
            "bancoLlegadas=\(bankArrivals)", "bancoNuevas=\(bankFreshRows)", "bancoApagadas=\(bankFreshFaded)",
            "bancoTituloRuedas=\(bankMiniRolls)", "barraNyx=\(nyxBar)", "listaNyx=\(nyxOffset)", "ondasEscucha=\(listeningWaves)",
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
