import Foundation
import MiBancoCore
import Observation
import Synchronization

/// Animaciones (ronda «vídeos»): el nivel de la voz del dueño (0…1) mientras Nyx escucha. Lo escribe `NyxListener` y
/// lo lee SOLO la onda de barras: la hoja no lo lee, así que no se redibuja con cada nivel. Fuera de la escucha vale 0
/// (`NyxListener` lo pone a cero en cada parada). Nunca guarda audio ni lo que se dice: solo un número.
@MainActor @Observable final class NyxVoiceLevel {
    private(set) var level: Double = 0
    /// Animaciones M-3: solo cambia al cruzar silencio ↔ voz, permitiendo pausar `VoiceWave` en silencio sin reevaluar 30×/s.
    private(set) var isAudible = false

    func publish(_ value: Float) {
        let clamped = value.isFinite ? Double(min(1, max(0, value))) : 0
        if clamped != level { level = clamped }
        let audible = clamped > 0.001
        if audible != isAudible { isAudible = audible }
        #if DEBUG
        AnimProbe.shared.voicePublished(level)
        #endif
    }

    func reset() {
        if level != 0 { level = 0 }
        if isAudible { isAudible = false }
        #if DEBUG
        AnimProbe.shared.voiceReset()
        #endif
    }
}

/// El medidor que vive en el hilo de captura: recibe cada búfer del toque que ya existe (`installTap`), calcula su RMS y
/// decide, con `VoiceLevelMeter` (Core), cuándo toca avisar (como mucho 30 veces por segundo). El aviso sale por
/// `onLevel`; quien lo recibe salta al actor principal. Sin bloqueo largo: un `Mutex` alrededor de unos números.
final class VoiceLevelTap: Sendable {
    private let meter = Mutex(VoiceLevelMeter())
    private let onLevel: @Sendable (Float) -> Void

    init(onLevel: @escaping @Sendable (Float) -> Void) {
        self.onLevel = onLevel
    }

    /// Las muestras del primer canal de un búfer, a la hora `time` (s, reloj monótono).
    func feed(_ samples: UnsafeBufferPointer<Float>, at time: Double) {
        let rms = VoiceLevelMeter.rms(samples)
        let publish = meter.withLock { $0.feed(rms: rms, at: time) }
        if let publish { onLevel(publish) }
    }
}
