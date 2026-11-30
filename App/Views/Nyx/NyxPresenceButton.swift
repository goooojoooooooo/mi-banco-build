import SwiftUI
import MiBancoCore

/// Preferencia ascendente para ocultar el botón flotante de Nyx en pantallas con botones fijos abajo (p. ej. la guía).
struct NyxButtonHiddenPreferenceKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        value = value || nextValue()
    }
}

extension EnvironmentValues {
    @Entry var nyxButtonHidden = false
}

extension View {
    /// Oculta el botón flotante de Nyx mientras esta pantalla está en pantalla (sube hasta `RootView`).
    func nyxButtonHidden(_ hidden: Bool = true) -> some View {
        self
            .preference(key: NyxButtonHiddenPreferenceKey.self, value: hidden)
            .environment(\.nyxButtonHidden, hidden)
    }
}

/// Botón flotante de presencia de Nyx (diseño §6.9, §6.12 y §6.13):
/// círculo negro de 52 pt con borde de titanio y la marca de Nyx; punto de novedades con un solo latido (1 → 1,08 → 1)
/// al aumentar `newCount` (con Reducir movimiento, fundido de 0,2 s sin latido).
struct NyxPresenceButton: View {
    let newCount: Int
    let hidden: Bool
    let onTap: () -> Void

    /// Distancia del botón al borde inferior de las pestañas (encima de la barra).
    static let bottomOffset: CGFloat = 84
    /// Ronda 1 (I-6): lo que el botón ocupa por encima de la zona segura de abajo (su alto, más aire), que las listas
    /// dejan libre al final para que ningún control quede debajo del círculo.
    /// Con la barra de pestañas encogida (iOS 26) la zona segura de abajo casi desaparece, así que el hueco cubre el
    /// botón entero (84 + 52 pt) más aire.
    static let contentFootprint: CGFloat = 140

    @Environment(\.motion) private var motion
    @State private var pulseTrigger = 0

    private var accessibilityValueText: String {
        guard newCount > 0 else { return "" }
        if hidden {
            return "cosas nuevas"
        }
        return newCount == 1 ? "1 cosa nueva" : "\(newCount) cosas nuevas"
    }

    private func pulseIfNew(_ count: Int) {
        let state = NyxState.shared
        if count > state.lastPulsedCount && !motion.reduce {
            pulseTrigger += 1
        }
        state.lastPulsedCount = count
    }

    var body: some View {
        Button(action: onTap) {
            ZStack(alignment: .topTrailing) {
                Circle()
                    .fill(MarkPalette.body)
                    .overlay {
                        Circle()
                            .strokeBorder(MarkPalette.edge, lineWidth: 1)
                    }
                    .overlay {
                        WaveShape()
                            .stroke(
                                MarkPalette.wave,
                                style: StrokeStyle(lineWidth: 2.3, lineCap: .round, lineJoin: .round)
                            )
                            .frame(width: 28, height: 28)
                    }
                    .frame(width: 52, height: 52)
                    .shadow(color: .black.opacity(0.45), radius: 10, y: 4)

                if newCount > 0 {
                    Circle()
                        .fill(Theme.label)
                        .frame(width: 11, height: 11)
                        .overlay {
                            Circle()
                                .stroke(Theme.canvas, lineWidth: 2)
                        }
                        .offset(x: -1, y: 1)
                        .keyframeAnimator(initialValue: 1.0, trigger: motion.reduce ? 0 : pulseTrigger) { content, scale in
                            content.scaleEffect(scale)
                        } keyframes: { _ in
                            KeyframeTrack {
                                CubicKeyframe(1.08, duration: motion.seconds(0.14))
                                CubicKeyframe(1.0, duration: motion.seconds(0.20))
                            }
                        }
                        .transition(.opacity)
                        .accessibilityHidden(true)
                }
            }
            .frame(width: 52, height: 52)
            .contentShape(Circle())
        }
        .buttonStyle(.pressable)
        .animation(motion.fade, value: newCount > 0)
        // Ronda 1 (m-2): un solo latido por cada subida del recuento, aunque el botón desaparezca y vuelva (al cerrar
        // una hoja, al desbloquear...): el último recuento que latió vive en `NyxState`.
        .onAppear { pulseIfNew(newCount) }
        .onChange(of: newCount) { _, current in pulseIfNew(current) }
        .accessibilityIdentifier("nyx-button")
        .accessibilityLabel(assistantName)
        .accessibilityValue(accessibilityValueText)
        .accessibilityHint("Pregúntale o mira lo que ha visto")
        .accessibilityInputLabels([assistantName, "Asistente"])
    }
}
