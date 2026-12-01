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
    /// Ronda 1 (segunda retomada): esta pestaña enseña ahora la franja con el botón de Nyx (lo decide `RootView`: solo la
    /// pestaña que se ve, y nunca en guía, hojas, bloqueo o arranque).
    @Entry var showsNyxDock = false
}

extension View {
    /// La franja del botón de Nyx al pie de la raíz de una pestaña (DENTRO de su `NavigationStack`, para que su lista
    /// deje el hueco y el botón quede encima de todo lo de la pestaña).
    func nyxDockInset() -> some View { modifier(NyxDockInset()) }
}

private struct NyxDockInset: ViewModifier {
    @Environment(\.showsNyxDock) private var shows
    @Environment(AppPreferences.self) private var preferences

    func body(content: Content) -> some View {
        content.safeAreaInset(edge: .bottom, spacing: 0) {
            if shows {
                NyxDock(newCount: NyxState.shared.newCount, hidden: preferences.privateMode,
                        onTap: { NyxState.shared.dockTapCount += 1 })
                    .transition(.opacity)
            }
        }
    }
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

/// Ronda 1 (segunda retomada): la franja del botón de Nyx al pie de una pestaña. El botón no flota sobre las filas: va en
/// su propia franja opaca (con un borde fundido arriba), así que ninguna fila, importe, marca ni interruptor queda nunca
/// debajo del círculo, a cualquier tamaño de letra, con el ojo cerrado o con Reducir movimiento (no hay recorrido: solo
/// aparece y desaparece con `motion.fade`, que pone `RootView`).
struct NyxDock: View {
    let newCount: Int
    let hidden: Bool
    let onTap: () -> Void

    /// Aire por encima y por debajo del círculo dentro de la franja.
    static let verticalPadding: CGFloat = 8

    var body: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            NyxPresenceButton(newCount: newCount, hidden: hidden, onTap: onTap)
        }
        .padding(.trailing, 16)
        .padding(.vertical, Self.verticalPadding)
        .background(alignment: .top) {
            VStack(spacing: 0) {
                // Borde fundido: las filas se desvanecen al entrar en la franja.
                LinearGradient(colors: [Theme.canvas.opacity(0), Theme.canvas], startPoint: .top, endPoint: .bottom)
                    .frame(height: Self.verticalPadding)
                Theme.canvas
            }
            // Opaca también a los toques: un toque en la franja nunca cae en una fila escondida debajo.
            .contentShape(Rectangle())
            .accessibilityHidden(true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("nyx-dock")
    }
}
