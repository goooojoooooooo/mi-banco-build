import SwiftUI
import MiBancoCore

/// C6 (IB): el aviso dentro de la app cuando llega un movimiento estando en otra pestaña (prototipo `bannerDrop`).
///
/// Cae desde 160 pt por encima con el muelle `release`; a los 0,95 s se despliega hacia abajo (se destapa, recortado
/// desde arriba: no cambia el tamaño de nada) y enseña «Te quedan», que rueda, y dos acciones; a los 3,4 s se recoge y
/// a los 3,65 s sube y se va. Con Reducir movimiento: aparece entero (desplegado) con un fundido, sin cortina ni
/// recorrido, y se funde a los 3,2 s. Al aparecer, VoiceOver lo anuncia (lo mismo que dice su cabecera). Los tiempos son pausas de la interfaz (`motion.pause`: siguen la cámara lenta de las
/// grabaciones).
///
/// NUNCA es una hoja: va dentro de `RootView`, que está debajo del bloqueo y de la tapa; existe solo mientras
/// `ShellState.shownBanner` lo dice (se quita al bloquear y al salir de primer plano). Con el ojo cerrado, sus
/// importes son máscaras (`RollingAmount` lee el ojo). Tocarlo abre la misma hoja que la fila del movimiento.
struct InAppBanner: View {
    let arrival: Arrival
    /// «Te quedan»: el saldo de esa cuenta tras el movimiento (nil si no se conoce: entonces no se despliega esa línea).
    let left: Int?
    let onOpen: () -> Void
    /// «No es mío»: true si se ha guardado (el aviso se va). Si falla, el aviso se queda, vibra el error y VoiceOver
    /// lo dice: nunca falla en silencio.
    let onNotMine: () -> Bool
    let onFinished: () -> Void

    @Environment(\.motion) private var motion
    @Environment(AppPreferences.self) private var preferences: AppPreferences?
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var dropped = false
    @State private var errorTick = 0
    @State private var open: CGFloat = 0
    /// N-2: los botones de abajo reciben toques solo cuando el despliegue ha TERMINADO (y dejan de recibirlos en cuanto
    /// empieza a recogerse): nunca se toca lo que la máscara aún tapa.
    @State private var actionsLive = false
    @State private var leftRevealed = false
    @State private var headHeight: CGFloat = 0
    @State private var fullHeight: CGFloat = 0

    private let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            head
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headHeight = $0 }
            if let left {
                details(left: left)
                    .opacity(Double(min(1, open * 1.4)))
                    // m-1: sus botones solo se tocan desplegado del todo (al recogerse, nada que no se ve recibe toques).
                    .allowsHitTesting(actionsLive)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        // m-1: el fondo no recibe toques (al caer, su parte tapada por la máscara se tragaba los de debajo); solo los
        // botones los reciben, y los de abajo solo desplegados del todo.
        .background { shape.fill(Theme.raised).allowsHitTesting(false) }
        // N-1: lo que SE VE del aviso (relleno, hueco, «Te quedan») para los toques sin hacer nada: no llegan a la fila
        // de debajo. Lo que la máscara tapa, no (la forma de toque se desplaza con la máscara).
        .background(alignment: .top) {
            Color.clear
                .contentShape(shape.offset(y: -hiddenBottom))
                .onTapGesture {}
                .accessibilityHidden(true)
        }
        .overlay(shape.strokeBorder(.white.opacity(0.08), lineWidth: 0.5))
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fullHeight = $0 }
        // Se destapa de arriba abajo: la máscara (con las esquinas del aviso) se desplaza; el aviso no cambia de tamaño.
        .mask(alignment: .top) {
            shape.offset(y: -hiddenBottom)
        }
        .shadow(color: .black.opacity(0.45), radius: 18, y: 8)
        .padding(.horizontal, 10)
        .offset(y: dropped || motion.reduce ? 0 : (typeSize.isAccessibilitySize ? -max(160, headHeight + 48) : -160))
        .opacity(motion.reduce ? (dropped ? 1 : 0) : 1)
        .task { await run() }
        .sensoryFeedback(Haptics.error, trigger: errorTick)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("in-app-banner")
    }

    /// Lo que queda tapado por abajo: todo lo que no es la cabecera, menos lo ya desplegado.
    private var hiddenBottom: CGFloat {
        // Con Reducir movimiento no hay cortina: el aviso aparece entero y solo se funde.
        guard fullHeight > 0, !motion.reduce else { return 0 }
        let extra = max(0, fullHeight - headHeight - 28)
        return extra * (1 - min(max(open, 0), 1))
    }

    private var head: some View {
        let stacked = typeSize.isAccessibilitySize
        return Button(action: onOpen) {
            Group {
                if stacked {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 12) {
                            BankLogo(bank: arrival.bank, size: 34)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(arrival.title)
                                    .titan(.option)
                                    .foregroundStyle(Theme.label)
                                    .lineLimit(2)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text("\(arrival.bank.displayName) · ahora")
                                    .titan(.meta)
                                    .foregroundStyle(Theme.label2)
                                    .lineLimit(2)
                            }
                        }
                        RollingAmount(cents: arrival.amountCents, style: .plain(sign: true))
                            .titan(.option)
                            .foregroundStyle(arrival.isIncome ? Theme.income : Theme.label)
                            .layoutPriority(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    HStack(spacing: 12) {
                        BankLogo(bank: arrival.bank, size: 34)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(arrival.title)
                                .titan(.option)
                                .foregroundStyle(Theme.label)
                                .lineLimit(1)
                            Text("\(arrival.bank.displayName) · ahora")
                                .titan(.meta)
                                .foregroundStyle(Theme.label2)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        RollingAmount(cents: arrival.amountCents, style: .plain(sign: true))
                            .titan(.option)
                            .foregroundStyle(arrival.isIncome ? Theme.income : Theme.label)
                            .layoutPriority(1)
                    }
                }
            }
            .contentShape(Rectangle())
            .frame(minHeight: 44)
        }
        .buttonStyle(.pressable)
        .accessibilityIdentifier("in-app-banner-open")
    }

    private func details(left: Int) -> some View {
        let stacked = typeSize.isAccessibilitySize
        return VStack(alignment: .leading, spacing: 10) {
            Group {
                if stacked {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Te quedan").foregroundStyle(Theme.label2)
                        RollingAmount(cents: left, revealed: leftRevealed)
                            .foregroundStyle(Theme.label)
                            .layoutPriority(1)
                    }
                } else {
                    HStack {
                        Text("Te quedan").foregroundStyle(Theme.label2)
                        Spacer(minLength: 8)
                        RollingAmount(cents: left, revealed: leftRevealed)
                            .foregroundStyle(Theme.label)
                            .layoutPriority(1)
                    }
                }
            }
            .titan(.option)
            if stacked {
                VStack(spacing: 8) {
                    bannerAction("Añadir nota", stacked: true, action: onOpen)
                    bannerAction("No es mío", tint: Theme.warning, stacked: true, action: notMine)
                }
            } else {
                HStack(spacing: 8) {
                    bannerAction("Añadir nota", stacked: false, action: onOpen)
                    bannerAction("No es mío", tint: Theme.warning, stacked: false, action: notMine)
                }
            }
        }
    }

    private func bannerAction(_ title: String, tint: Color = Theme.label, stacked: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .titan(.captionStrong)
                .foregroundStyle(tint)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: stacked)
                .padding(.horizontal, 12)
                .padding(.vertical, stacked ? 8 : 0)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(.white.opacity(0.08), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.pressable)
    }

    // MARK: El guion

    /// Cae; a los 0,95 s se despliega y «Te quedan» rueda; a los 3,4 s se recoge; a los 3,65 s sube y se va. Las
    /// esperas son pausas de la interfaz que leen `\.motion` (cámara lenta de las grabaciones incluida); si el aviso
    /// se quita antes (bloqueo, segundo plano, toque), la tarea se cancela con él.
    private func run() async {
        announce()
        if motion.reduce {
            // Entero y de una vez: el fundido del aviso es el único cambio (sin cortina que se abre).
            leftRevealed = true
            withAnimation(motion.fade) {
                dropped = true
                open = 1
            }
            guard await pause(MotionContext.fadeSeconds) else { return }
            setActions(true)
            guard await pause(3.2 - MotionContext.fadeSeconds) else { return }
            setActions(false)
            withAnimation(motion.fade) { dropped = false }
            guard await pause(0.22) else { return }
            onFinished()
            return
        }
        withAnimation(motion.animation(.release)) { dropped = true }
        guard await pause(0.95) else { return }
        leftRevealed = true
        #if DEBUG
        // Para las pruebas: el despliegue ha EMPEZADO (la máscara aún tapa los botones).
        LaunchProbe.shared.bannerUnfolding = true
        #endif
        withAnimation(motion.animation(.snap), completionCriteria: .logicallyComplete) { open = 1 } completion: {
            setActions(true)
        }
        guard await pause(2.45) else { return }
        setActions(false)
        withAnimation(.easeIn(duration: motion.pause(0.32))) { open = 0 }
        guard await pause(0.25) else { return }
        withAnimation(.easeIn(duration: motion.pause(0.4))) { dropped = false }
        guard await pause(0.4) else { return }
        onFinished()
    }

    /// VoiceOver dice que ha llegado (el título, el banco y el importe, o «importe oculto» con el ojo cerrado).
    private func announce() {
        let hidden = preferences?.privateMode ?? AppPreferences.storedPrivateMode
        let amount = spokenAmount(arrival.amountCents, hidden: hidden)
        AccessibilityNotification.Announcement("\(arrival.title), \(arrival.bank.displayName), \(amount)").post()
    }

    /// «No es mío»: si no se ha podido guardar, el aviso se queda y lo dice (vibración de error y VoiceOver).
    private func notMine() {
        guard !onNotMine() else { return }
        errorTick += 1
        #if DEBUG
        LaunchProbe.shared.notMineFailures += 1
        #endif
        AccessibilityNotification.Announcement("No se ha podido. Inténtalo otra vez.").post()
    }

    private func setActions(_ live: Bool) {
        // Solo se encienden si sigue desplegado (un final tardío del despliegue no los enciende ya recogiéndose).
        actionsLive = live && open > 0.99
        #if DEBUG
        LaunchProbe.shared.bannerActions = actionsLive ? "1" : "0"
        LaunchProbe.shared.bannerUnfolding = false
        #endif
    }

    /// Una pausa de la interfaz (a la cámara lenta de las grabaciones); false si la tarea se canceló.
    private func pause(_ seconds: Double) async -> Bool {
        try? await Task.sleep(for: .seconds(motion.pause(seconds)))
        return !Task.isCancelled
    }
}

