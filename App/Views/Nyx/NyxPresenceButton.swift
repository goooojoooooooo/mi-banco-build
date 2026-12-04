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
    /// Ronda 1 (segunda retomada) y ronda 2: esta pestaña enseña AHORA el botón de Nyx (lo decide `RootView`: solo la
    /// pestaña que se ve, sin hoja, bloqueo, guía, velo ni banco encima). Solo cambia si se ve el círculo: la franja
    /// guarda siempre su sitio (ronda 2, I-3), así que enseñarlo u ocultarlo nunca mueve la lista.
    @Entry var showsNyxDock = false
    /// Ronda 2 (I-3): la raíz ya pinta su propio negro hasta abajo (Inicio: `TabBarFade`); la franja no pinta otro.
    @Entry var nyxDockDrawsBackground = true
}

extension View {
    /// La franja del botón de Nyx al pie de la raíz de una pestaña (DENTRO de su `NavigationStack`, para que su lista
    /// deje el hueco y el botón quede encima de todo lo de la pestaña).
    func nyxDockInset() -> some View { modifier(NyxDockInset()) }
}

private struct NyxDockInset: ViewModifier {
    @Environment(\.showsNyxDock) private var shows
    @Environment(\.nyxDockDrawsBackground) private var drawsBackground
    @Environment(AppPreferences.self) private var preferences

    func body(content: Content) -> some View {
        content.safeAreaInset(edge: .bottom, spacing: 0) {
            // Ronda 2 (I-1): el fin del arranque o del fundido del bloqueo (`shellSettled`) solo lo lee la franja.
            NyxDock(newCount: NyxState.shared.newCount, hidden: preferences.privateMode,
                    buttonVisible: shows && NyxState.shared.shellSettled,
                    drawsBackground: drawsBackground,
                    onTap: { NyxState.shared.dockTapCount += 1 })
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
                            // Tirones 2, ronda 2 (regla 7): el latido es algo que se mueve (en reposo, escala 1).
                            let _ = ScreenMotion.note(.animation, when: scale != 1.0)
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
    /// Ronda 2 (I-3): el círculo se ve y se toca; si no, la franja guarda su sitio (nada se mueve) y el círculo no
    /// existe para VoiceOver.
    let buttonVisible: Bool
    /// Ronda 2 (m-2): el negro de la franja llega hasta abajo del todo (detrás de la barra de cristal, encogida o no):
    /// entre la franja y la barra nunca asoma una fila.
    let drawsBackground: Bool
    let onTap: () -> Void

    @Environment(\.motion) private var motion

    /// Aire por encima y por debajo del círculo dentro de la franja.
    static let verticalPadding: CGFloat = 8

    var body: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            // El hueco del círculo siempre mide lo mismo; el círculo solo existe cuando se ve (así no queda un botón
            // invisible al alcance de VoiceOver ni de las pruebas).
            ZStack {
                if buttonVisible {
                    NyxPresenceButton(newCount: newCount, hidden: hidden, onTap: onTap)
                        .transition(.opacity)
                }
            }
            .frame(width: 52, height: 52)
            .animation(motion.fade, value: buttonVisible)
        }
        .padding(.trailing, 16)
        .padding(.vertical, Self.verticalPadding)
        .background(alignment: .top) {
            Group {
                if drawsBackground {
                    VStack(spacing: 0) {
                        // Borde fundido: las filas se desvanecen al entrar en la franja.
                        LinearGradient(colors: [Theme.canvas.opacity(0), Theme.canvas], startPoint: .top, endPoint: .bottom)
                            .frame(height: Self.verticalPadding)
                        Theme.canvas
                    }
                } else {
                    // Ronda 3 (N-1): en Inicio el negro lo pinta `TabBarFade` (que no se toca); la franja pone aquí una
                    // capa transparente, sin nada que ver ni animar (un solo fundido), solo para recibir los toques.
                    Color.clear
                }
            }
            // Opaca también a los toques, en todas las pestañas: un toque o un deslizamiento en la franja (y en el hueco
            // junto a la barra encogida) nunca cae en una fila escondida debajo.
            .contentShape(Rectangle())
            .ignoresSafeArea(edges: .bottom)
            .modifier(DockBandAccessibility())
        }
        #if DEBUG
        // Solo pruebas (ronda 2, I-3 y m-2): un punto de 1 pt en la esquina de la franja que dice dónde está (se vea o no
        // el círculo) y hasta dónde llega su negro. Es un punto y no un rectángulo para no cambiar qué se puede tocar
        // según XCUITest (un elemento grande encima de las filas las daría por no tocables). Separado por «;»: con comas
        // («0,805,…») parecía un importe con decimales y las pruebas del ojo cerrado lo daban por cifra a la vista.
        .background(alignment: .topLeading) {
            if DemoMode.isActive {
                GeometryReader { geo in
                    let frame = geo.frame(in: .global)
                    let bandBottom = drawsBackground ? frame.maxY + geo.safeAreaInsets.bottom : frame.maxY
                    Color.clear
                        .frame(width: 1, height: 1)
                        .accessibilityElement()
                        .accessibilityIdentifier("nyx-dock-slot")
                        .accessibilityValue("\(Int(frame.minX));\(Int(frame.minY));\(Int(frame.maxX));\(Int(frame.maxY));\(Int(bandBottom));\(drawsBackground ? 1 : 0)")
                }
            }
        }
        #endif
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("nyx-dock")
    }
}

/// El negro de la franja no existe para VoiceOver. Solo en la demo (DEBUG) es un elemento sin texto, para que XCUITest
/// vea que tapa lo de debajo y no dé por tocable una fila escondida detrás (ronda 2, m-2).
private struct DockBandAccessibility: ViewModifier {
    func body(content: Content) -> some View {
        #if DEBUG
        if DemoMode.isActive {
            content
                .accessibilityElement()
                .accessibilityIdentifier("nyx-dock-band")
        } else {
            content.accessibilityHidden(true)
        }
        #else
        content.accessibilityHidden(true)
        #endif
    }
}
