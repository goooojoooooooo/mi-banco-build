import MiBancoCore
import SwiftUI

/// B2: las 28 barras que se mueven mientras Nyx lee el resumen en voz alta (prototipo `openSpoken`). Solo se mueven
/// mientras habla: su `TimelineView` está en pausa en cuanto `speaking` es falso, y entonces las barras se quedan bajas
/// y quietas. Con Reducir movimiento, barras quietas a media altura (se ve que habla, sin movimiento). Solo escala
/// vertical de cada barra: nada de maquetación. No tiene nada que leer para VoiceOver (el botón ya dice «Parar»).
///
/// Animaciones (ronda «vídeos»): con `voice` (Nyx escuchando), cada barra llega hasta donde llega la voz del dueño
/// (`VoiceBars.listening`, Core): en silencio, bajas y casi planas; al hablar, el mismo dibujo. Solo esta vista lee el
/// nivel, dentro de su `TimelineView`: quien la coloca no se redibuja con cada nivel.
struct VoiceWave: View {
    let speaking: Bool
    var height: CGFloat = 44
    /// El nivel de la voz mientras Nyx escucha; nil = Onyx habla (el sintetizador no da nivel: el dibujo de siempre).
    var voice: NyxVoiceLevel? = nil
    /// La forma compacta (Nyx escuchando, junto al micrófono) usa menos barras y más finas; hablando, las 28 de siempre.
    var bars: Int = VoiceWave.barCount
    var barWidth: CGFloat = 4
    var spacing: CGFloat = 4
    @Environment(\.motion) private var motion

    static let barCount = 28

    var body: some View {
        // Animaciones M-3: cuando Nyx escucha en silencio (`voice?.isAudible == false`), el TimelineView se pausa.
        let moving = speaking && !motion.reduce && (voice?.isAudible ?? true)
        TimelineView(.animation(paused: !moving)) { context in
            let _ = ScreenMotion.note(.animation, when: moving)
            let t = context.date.timeIntervalSinceReferenceDate / max(motion.timeMultiplier, 0.01)
            let heard = voice?.level
            HStack(spacing: spacing) {
                ForEach(0..<bars, id: \.self) { i in
                    Capsule()
                        .fill(Theme.label2)
                        .frame(width: barWidth, height: height)
                        .scaleEffect(x: 1, y: Self.level(bar: i, time: t, speaking: speaking, reduce: motion.reduce, voice: heard),
                                     anchor: .center)
                }
            }
            .frame(height: height)
        }
        .animation(motion.calmAnimation(.snap), value: speaking)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    /// Altura de la barra `bar` (0…1) en el instante `time`: el mismo dibujo del prototipo (`VoiceBars.shape`, Core:
    /// 0,18 + 0,82·|sin(7,3 t + 0,55 i)·sin(3,1 t + 1,7 i)|), o, escuchando, ese dibujo hasta el nivel de la voz.
    /// Callada, 0,12; con Reducir movimiento, 0,3 (quietas, también escuchando).
    static func level(bar: Int, time: Double, speaking: Bool, reduce: Bool, voice: Double? = nil) -> CGFloat {
        guard speaking else { return CGFloat(VoiceBars.silent) }
        guard !reduce else { return 0.3 }
        if let voice { return CGFloat(VoiceBars.listening(bar: bar, time: time, voice: voice)) }
        return CGFloat(VoiceBars.shape(bar: bar, time: time))
    }
}
