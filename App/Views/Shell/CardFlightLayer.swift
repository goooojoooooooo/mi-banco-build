import SwiftUI
import MiBancoCore

/// C6 / C8: la tarjeta del abanico vuela hasta la cabecera de la pantalla de su banco (momento 2 del vídeo del dueño).
///
/// Va en `RootView`, por encima de las pestañas y de la pantalla del banco abierta sobre Inicio, y por debajo de la hoja
/// única y del bloqueo (otras capas). Cuando el abanico apunta un vuelo (`CardFlight.request`), la capa:
/// 1. pone `landed = false` (la cabecera del banco espera) y dibuja, en el mismo instante, una copia de la tarjeta
///    tocada justo donde estaba (su material, su logo, su nombre y su saldo, como en el abanico);
/// 2. en cuanto la cabecera apunta su sitio (`CardFlight.destination`) vuela hasta él: su marco va del de la tarjeta al
///    de la cabecera (con el logo y el nombre llegando encima del logo y el nombre de la cabecera), se eleva 20 pt a
///    mitad de camino, se inclina 9° hacia atrás y gira apenas 6° × (0,6 + 0,4·D) (D = lo lejos que va, 0…1);
/// 3. al aterrizar: `landed = true` y, a la vez, la copia se funde mientras la cabecera entra (un fundido cruzado con
///    `\.motion`): ningún fotograma sin la tarjeta ni sin la cabecera.
/// La cara de la tarjeta se ve en TODO el vuelo (Pantallas: antes se apagaba al 34 % y entraba una cara oscura vacía
/// desde el 44 %; entre medias no se veía nada y después, una tarjeta en blanco).
/// Si la cabecera no apunta su sitio a tiempo, la copia se funde donde está y la cabecera aparece igual.
/// Con Reducir movimiento no hay vuelo: la pantalla del banco entra con un fundido y la cabecera se ve en el acto.
/// Se cancela al bloquear, al salir de primer plano o si se abre la hoja única (`cancel`). El saldo de la copia sigue
/// al ojo (máscara con el ojo cerrado), como en el abanico.
struct CardFlightLayer: View {
    let flight: CardFlight
    /// Ya no se puede volar (bloqueo, fuera de primer plano, hoja abierta): se deja todo como si hubiera aterrizado.
    let blocked: Bool

    @Environment(\.motion) private var motion
    @State private var current: CardFlight.Request?
    @State private var target: CGRect?
    @State private var progress: CGFloat = 0
    @State private var fading = false
    @State private var run = 0

    /// El muelle del vuelo: 0,62 s con un rebote de 0,16.
    static let spring = SpringSpec(response: 0.62, dampingFraction: 0.84)
    /// Cuánto espera a que la cabecera apunte su sitio antes de rendirse (s, a nivel Equilibrado).
    static let destinationPatience = 0.6

    var body: some View {
        ZStack {
            if let current, let target {
                CardFlyer(bank: current.bank, card: current.card, cents: current.cents)
                    .modifier(CardFlightEffect(
                        progress: progress, from: current.source, to: target, distance: Self.reach(current.source, target),
                        fading: fading))
                    .opacity(fading ? 0 : 1)
                    .accessibilityHidden(true)
            }
            #if DEBUG
            if DemoMode.isActive { PantallasProbeView() }
            #endif
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .onChange(of: flight.request) { _, request in
            guard let request, current == nil else { return }
            start(request)
        }
        // Ronda 1 (m-7): si la capa se monta con una petición ya puesta (`onChange` no salta), también la atiende.
        .onAppear {
            if let request = flight.request, current == nil { start(request) }
        }
        .onChange(of: blocked) { _, now in if now { cancel() } }
        .task(id: run) { await fly() }
    }

    /// Lo lejos que va (0…1): la distancia entre los centros respecto al alto de la pantalla.
    static func reach(_ from: CGRect, _ to: CGRect) -> CGFloat {
        let d = hypot(to.midX - from.midX, to.midY - from.midY)
        return min(1, d / 800)
    }

    /// Dónde se posa la copia para que su logo y su nombre (dentro, a 20 pt del borde y en una fila de 34 pt que empieza
    /// a 16 pt) caigan sobre el logo y el nombre de la cabecera, que empiezan en la esquina de `destination`.
    static func landing(on destination: CGRect) -> CGRect {
        CGRect(x: destination.minX - 20, y: destination.minY - 19,
               width: destination.width + 40, height: destination.height + 19 + 16)
    }

    private func start(_ request: CardFlight.Request) {
        // Una petición sin marco de origen (la de la demo `-MiBancoDemoFlightRequest`) no vuela: la cabecera espera y
        // aparece por su respaldo, como cuando un vuelo no llega.
        if request.source == .zero, !motion.reduce { return }
        guard !motion.reduce, !blocked else {
            // Sin vuelo: la cabecera no espera. La petición se limpia un momento después (quien abre el banco aún la
            // lee para saberse llamado desde el abanico) y no queda colgada para la próxima vez.
            flight.landed = true
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1))
                if flight.request == request { flight.request = nil }
            }
            return
        }
        flight.landed = false
        current = request
        // La copia se dibuja YA, encima de la tarjeta tocada: así sigue a la vista cuando el abanico se va y la pantalla
        // del banco aún no ha apuntado su cabecera (antes, en ese hueco, no había ni tarjeta ni cabecera).
        target = request.source
        progress = 0
        fading = false
        run += 1
    }

    private func fly() async {
        guard current != nil else { return }
        // Espera a que la cabecera del banco esté puesta y apunte su sitio.
        let deadline = Date().addingTimeInterval(motion.seconds(Self.destinationPatience))
        while flight.destination == nil, Date() < deadline {
            try? await Task.sleep(for: .milliseconds(16))
            if Task.isCancelled { return }
        }
        var destination = flight.destination
        #if DEBUG
        if DemoMode.flightIgnoresDestination { destination = nil }
        #endif
        guard let destination else {
            // Sin cabecera a la que ir: la copia se funde donde está y la cabecera (si llega) aparece igual.
            target = current?.source
            withAnimation(motion.fade) { fading = true }
            try? await Task.sleep(for: .seconds(motion.fadeDuration))
            land(onHeader: false)
            clear()
            return
        }
        target = Self.landing(on: destination)
        let spec = MotionMath.scaled(Self.spring, level: motion.level, timeMultiplier: motion.timeMultiplier)
        withAnimation(.spring(response: spec.response, dampingFraction: spec.dampingFraction)) { progress = 1 }
        // Aterriza cuando el muelle se ha posado (una pausa que lee `\.motion`; la `completion` de una animación puede
        // llegar al instante con la app cargada).
        try? await Task.sleep(for: .seconds(spec.response))
        guard !Task.isCancelled else { return }
        // Fundido cruzado: la cabecera entra mientras la copia se va, con el mismo fundido. Si la cabecera se ha asentado
        // en otro sitio mientras la copia volaba (su entrada sube unos puntos), la copia se desliza hasta él al fundirse:
        // el logo y el nombre de las dos coinciden y no se ven dos nombres desplazados.
        let settled = flight.destination.map(Self.landing(on:)) ?? target
        withAnimation(motion.fade) {
            target = settled
            fading = true
            land(onHeader: true)
        }
        try? await Task.sleep(for: .seconds(motion.fadeDuration))
        guard !Task.isCancelled else { return }
        clear()
    }

    /// `onHeader`: la copia voló hasta el sitio de la cabecera; si no, se fundió donde estaba (respaldo sin destino).
    private func land(onHeader: Bool) {
        flight.landed = true
        flight.request = nil
        #if DEBUG
        // Ronda 1 (I-4): aparte, los aterrizajes en la cabecera y los fundidos sin destino.
        if onHeader {
            LaunchProbe.shared.cardLandings += 1
        } else {
            LaunchProbe.shared.cardFadesWithoutDestination += 1
        }
        PantallasProbe.shared.flightsFinished += 1
        // Al empezar el fundido de llegada: qué banco, cuánto separa el rótulo de la copia del de la cabecera y cuánto se
        // ve aún el saldo pequeño de la copia (aquí, entero: no se apaga antes).
        if onHeader {
            PantallasProbe.shared.recordLanding(bank: current?.bank, labelDestination: flight.labelDestination,
                                                smallBalanceOpacity: 1)
        }
        #endif
    }

    /// Quita la copia (ya fundida).
    private func clear() {
        current = nil
        target = nil
        fading = false
    }

    private func cancel() {
        guard current != nil || flight.request != nil else { return }
        run += 1
        flight.landed = true
        flight.request = nil
        clear()
    }
}

/// La copia que vuela: la misma tarjeta del abanico (material del banco, logo, nombre y saldo con su máscara), con el
/// logo creciendo de 26 a 28 pt, el tamaño del de la cabecera donde aterriza.
private struct CardFlyer: View {
    let bank: BankID
    let card: AccountCard
    let cents: Int?

    @Environment(\.cardFlightProgress) private var progress

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                HStack(spacing: 10) {
                    BankLogo(bank: bank, size: 26 + 2 * progress)
                    Text(card.spokenName)
                        .titan(.cardTitle)
                        .lineLimit(1)
                }
                .modifier(CopyLabelProbe())
                Spacer(minLength: 8)
                if let cents {
                    MaskedAmountText(formatEUR(cents), masked: maskedEUR(cents, sign: false))
                        .titan(.cardTitle)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
            .frame(minHeight: 34)
            Spacer(minLength: 0)
        }
        .foregroundStyle(Theme.label)
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(CardSurface(material: card.material, moves: false))
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
    }
}

extension EnvironmentValues {
    /// Lo avanzado del vuelo (0…1) para la copia que vuela.
    @Entry var cardFlightProgress: CGFloat = 0
}

/// El vuelo de la copia: su marco va del de origen al de llegada (posición y tamaño; el contenido se recoloca, no se
/// estira), sube 20 pt a mitad de camino, se inclina hacia atrás y gira apenas en el plano.
private struct CardFlightEffect: ViewModifier, Animatable {
    var progress: CGFloat
    let from: CGRect
    var to: CGRect
    let distance: CGFloat
    let fading: Bool

    /// El avance y el marco de llegada: si la cabecera acaba de asentarse en otro sitio, la copia se desliza hasta él
    /// mientras se funde (nunca un salto).
    nonisolated var animatableData: AnimatablePair<CGFloat, CGRect.AnimatableData> {
        get { AnimatablePair(progress, to.animatableData) }
        set {
            progress = newValue.first
            to.animatableData = newValue.second
        }
    }

    func body(content: Content) -> some View {
        let k = min(max(progress, 0), 1.15)
        let arc = sin(.pi * min(k, 1))
        let x = from.midX + (to.midX - from.midX) * k
        let y = from.midY + (to.midY - from.midY) * k - 20 * arc
        let width = max(1, from.width + (to.width - from.width) * k)
        let height = max(1, from.height + (to.height - from.height) * k)
        let spin = 6 * (0.6 + 0.4 * distance) * arc
        // La cara (logo y nombre) se dibuja siempre, a opacidad plena: solo se apaga con el fundido del aterrizaje.
        let _ = probe(1)
        content
            .environment(\.cardFlightProgress, min(k, 1))
            .frame(width: width, height: height)
            .rotation3DEffect(.degrees(9 * arc), axis: (x: 1, y: 0, z: 0), perspective: 0.5)
            .rotationEffect(.degrees(spin))
            .position(x: x, y: y)
    }

    /// Solo DEBUG (demo): apunta cada fotograma dibujado de la copia y si se le ven el logo y el nombre.
    private func probe(_ labelOpacity: Double) -> Bool {
        #if DEBUG
        if DemoMode.isActive { PantallasProbe.shared.recordFlightFrame(labelOpacity: labelOpacity, fading: fading) }
        #endif
        return true
    }
}

/// Solo DEBUG (demo): apunta dónde está dibujado el rótulo (logo y nombre) de la copia, para medir al posarse cuánto
/// se separa del de la cabecera. En Release no hace nada.
private struct CopyLabelProbe: ViewModifier {
    func body(content: Content) -> some View {
        #if DEBUG
        if DemoMode.isActive {
            content.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                PantallasProbe.shared.copyLabelFrame = $0
            }
        } else {
            content
        }
        #else
        content
        #endif
    }
}
