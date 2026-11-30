import SwiftUI
import MiBancoCore

/// C6 / C8: la tarjeta del abanico vuela hasta la cabecera de la pantalla de su banco (momento 2 del vídeo del dueño).
///
/// Va en `RootView`, por encima de las pestañas y de la pantalla del banco abierta sobre Inicio, y por debajo de la hoja
/// única y del bloqueo (otras capas). Cuando el abanico apunta un vuelo (`CardFlight.request`), la capa:
/// 1. pone `landed = false` (la cabecera del banco espera) y dibuja, en el mismo instante, una copia de la tarjeta
///    tocada justo donde estaba (su material, su rótulo —logo y nombre— y su saldo, como en el abanico);
/// 2. en cuanto la cabecera apunta su sitio vuela SOLO con transformaciones (nada cambia de tamaño en cada
///    fotograma): se desplaza hasta que su rótulo cae exactamente sobre el de la cabecera, siguiéndolo mientras este hace
///    su propia entrada (los dos marcos medidos,
///    `CardFlight.labelSources` y `labelDestination`), se eleva 20 pt a mitad de camino, se inclina 9° hacia atrás y gira
///    apenas 6° × (0,6 + 0,4·D) (D = lo lejos que va, 0…1); el logo crece de 26 a 28 pt, el de la cabecera. Su saldo
///    pequeño se apaga entre el 55 % y el 85 % del vuelo: nunca está a la vez que el saldo grande de la cabecera;
/// 3. al aterrizar: `landed = true` y fundido cruzado con `motion.fade`: la cabecera entra mientras la copia se va, con
///    los dos rótulos en el mismo sitio (se leen como uno). Nunca un fotograma sin tarjeta ni cabecera.
/// La cara de la tarjeta se ve en TODO el vuelo. Si la cabecera no apunta su sitio a tiempo, la copia se funde donde
/// está y la cabecera aparece igual. Con Reducir movimiento no hay vuelo: la pantalla del banco entra con un fundido.
/// Se cancela al bloquear, al salir de primer plano o si se abre la hoja única (`cancel`). El saldo de la copia sigue
/// al ojo (máscara con el ojo cerrado), como en el abanico.
struct CardFlightLayer: View {
    let flight: CardFlight
    /// Ya no se puede volar (bloqueo, fuera de primer plano, hoja abierta): se deja todo como si hubiera aterrizado.
    let blocked: Bool

    @Environment(\.motion) private var motion
    @State private var current: CardFlight.Request?
    /// Cuánto se desplaza la copia para posar su rótulo sobre el de la cabecera (cero mientras no se sabe).
    @State private var travel: CGPoint = .zero
    @State private var distance: CGFloat = 0
    @State private var progress: CGFloat = 0
    @State private var fading = false
    @State private var run = 0

    /// El muelle del vuelo: 0,62 s con un rebote de 0,16.
    static let spring = SpringSpec(response: 0.62, dampingFraction: 0.84)
    /// Cuánto espera a que la cabecera apunte su sitio antes de rendirse (s, a nivel Equilibrado).
    static let destinationPatience = 0.6

    var body: some View {
        ZStack {
            if let current {
                CardFlyer(bank: current.bank, card: current.card, cents: current.cents,
                          labelOffset: Self.labelOffset(in: current))
                    .frame(width: current.source.width, height: current.source.height)
                    .modifier(CardFlightEffect(progress: progress, travel: travel, distance: distance, fading: fading))
                    .position(x: current.source.midX, y: current.source.midY)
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

    /// Lo lejos que va (0…1): la distancia recorrida respecto al alto de la pantalla.
    static func reach(_ travel: CGPoint) -> CGFloat {
        min(1, hypot(travel.x, travel.y) / 800)
    }

    /// Dónde está el rótulo dentro de la tarjeta tocada (lo midió el abanico; si no, el sitio de la maqueta: 20 pt del
    /// borde y la fila de 34 pt que empieza a 16 pt, con el logo de 26 pt centrado).
    static func labelOffset(in request: CardFlight.Request) -> CGPoint {
        guard let label = request.labelSource else { return CGPoint(x: 20, y: 20) }
        return CGPoint(x: label.minX - request.source.minX, y: label.minY - request.source.minY)
    }

    /// El desplazamiento que posa el rótulo de la copia sobre el de la cabecera.
    private func travelToHeader(for request: CardFlight.Request) -> CGPoint? {
        let to = flight.labelDestination?.origin ?? flight.destination?.origin
        guard let to else { return nil }
        let offset = Self.labelOffset(in: request)
        return CGPoint(x: to.x - (request.source.minX + offset.x), y: to.y - (request.source.minY + offset.y))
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
        // La copia se dibuja YA, encima de la tarjeta tocada: así sigue a la vista cuando el abanico se va y la pantalla
        // del banco aún no ha apuntado su cabecera.
        current = request
        #if DEBUG
        PantallasProbe.shared.beginFlight()
        #endif
        travel = .zero
        distance = 0
        progress = 0
        fading = false
        run += 1
    }

    private func fly() async {
        guard let request = current else { return }
        // Espera a que la cabecera del banco esté puesta y apunte su sitio.
        let deadline = Date().addingTimeInterval(motion.seconds(Self.destinationPatience))
        while flight.destination == nil, Date() < deadline {
            try? await Task.sleep(for: .milliseconds(16))
            if Task.isCancelled { return }
        }
        var first = flight.destination == nil ? nil : travelToHeader(for: request)
        #if DEBUG
        if DemoMode.flightIgnoresDestination { first = nil }
        #endif
        guard let first else {
            // Sin cabecera a la que ir: la copia se funde donde está y la cabecera (si llega) aparece igual.
            withAnimation(motion.fade) { fading = true }
            try? await Task.sleep(for: .seconds(motion.fadeDuration))
            land(onHeader: false)
            clear()
            return
        }
        travel = first
        distance = Self.reach(first)
        let spec = MotionMath.scaled(Self.spring, level: motion.level, timeMultiplier: motion.timeMultiplier)
        withAnimation(.spring(response: spec.response, dampingFraction: spec.dampingFraction)) { progress = 1 }
        // Mientras vuela, sigue al rótulo de la cabecera: la cabecera hace su propia entrada (sube unos puntos) y la copia
        // tiene que posarse donde el rótulo ACABA, no donde estaba al despegar. `travel` no se anima: el avance del muelle
        // lo multiplica, así que cada ajuste es de una fracción de punto por fotograma. Aterriza cuando el muelle se ha
        // posado (una pausa que lee `\.motion`; la `completion` de una animación puede llegar al instante).
        // A 1,25 × la respuesta el muelle está a menos de un punto: los dos rótulos coinciden al empezar el fundido (a 1 ×
        // quedaban casi 2 pt, medido en la sonda `desfaseRotulo`).
        let end = Date().addingTimeInterval(spec.response * 1.25)
        while Date() < end {
            try? await Task.sleep(for: .milliseconds(16))
            if Task.isCancelled { return }
            if let now = travelToHeader(for: request), abs(now.x - travel.x) > 0.25 || abs(now.y - travel.y) > 0.25 {
                travel = now
            }
        }
        if let now = travelToHeader(for: request) { travel = now }
        // Fundido cruzado con los dos rótulos en el mismo sitio: la cabecera entra mientras la copia se va.
        withAnimation(motion.fade) {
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
        // Al empezar el fundido de llegada: qué banco, cuánto separa el rótulo de la copia (donde está dibujado) del de
        // la cabecera, y cuánto se ve aún el saldo pequeño de la copia (el mismo cálculo con que se dibuja).
        if onHeader {
            PantallasProbe.shared.recordLanding(bank: current?.bank, labelDestination: flight.labelDestination,
                                                destination: flight.destination)
        }
        #endif
    }

    /// Quita la copia (ya fundida).
    private func clear() {
        current = nil
        travel = .zero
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

/// La copia que vuela: la misma tarjeta del abanico, de su mismo tamaño (no cambia en el vuelo). Su rótulo va donde lo
/// tenía la tarjeta tocada; el logo crece de 26 a 28 pt (escala, no tamaño) y el nombre se corre lo mismo, para caer
/// igual que el rótulo de la cabecera. El saldo pequeño se apaga antes de llegar.
private struct CardFlyer: View {
    let bank: BankID
    let card: AccountCard
    let cents: Int?
    let labelOffset: CGPoint

    @Environment(\.cardFlightProgress) private var progress
    @Environment(\.cardFlightTravelLength) private var travelLength
    @Environment(\.cardFlightFading) private var fading

    /// El saldo pequeño: entero hasta el 55 % del vuelo, apagado del todo al 85 %.
    static func balanceOpacity(at k: CGFloat) -> Double {
        #if DEBUG
        if DemoMode.oldFlightBalance { return 1 }
        #endif
        return Double(max(0, min(1, (0.85 - k) / 0.30)))
    }

    /// El rótulo: siempre a la vista (`-MiBancoDemoOldFlightFace`, solo DEBUG: el defecto de antes, apagado al 34 %).
    static func labelOpacity(at k: CGFloat) -> Double {
        #if DEBUG
        if DemoMode.oldFlightFace { return Double(max(0, min(1, 1 - k / 0.34))) }
        #endif
        return 1
    }

    var body: some View {
        let k = min(max(progress, 0), 1)
        let label = Self.labelOpacity(at: progress)
        let _ = probe(label, balance: Self.balanceOpacity(at: progress))
        ZStack(alignment: .topLeading) {
            CardSurface(material: card.material, moves: false)
            if let cents {
                HStack {
                    Spacer(minLength: 0)
                    MaskedAmountText(formatEUR(cents), masked: maskedEUR(cents, sign: false))
                        .titan(.cardTitle)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                .foregroundStyle(Theme.label)
                .frame(height: 34)
                .padding(.horizontal, 20)
                .padding(.top, 16)
                .opacity(Self.balanceOpacity(at: progress))
            }
            HStack(spacing: 10) {
                BankLogo(bank: bank, size: 26)
                    .scaleEffect(1 + 2 / 26 * k, anchor: .topLeading)
                Text(card.spokenName)
                    .titan(.cardTitle)
                    .foregroundStyle(Theme.label)
                    .lineLimit(1)
                    .offset(x: 2 * k, y: k)
            }
            .fixedSize()
            .modifier(CopyLabelProbe())
            .offset(x: labelOffset.x, y: labelOffset.y)
            .opacity(label)
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .modifier(CopyCardProbe())
    }

    /// Solo DEBUG (demo): apunta cada fotograma dibujado de la copia con la opacidad de su rótulo.
    private func probe(_ labelOpacity: Double, balance: Double) -> Bool {
        #if DEBUG
        if DemoMode.isActive {
            PantallasProbe.shared.recordFlightFrame(labelOpacity: labelOpacity, balanceOpacity: balance,
                                                    remaining: (1 - min(progress, 1)) * travelLength, fading: fading)
        }
        #endif
        return true
    }
}

extension EnvironmentValues {
    /// Lo avanzado del vuelo para la copia que vuela (puede pasar un poco de 1 con el rebote del muelle).
    @Entry var cardFlightProgress: CGFloat = 0
    /// La copia se está fundiendo al aterrizar.
    @Entry var cardFlightFading = false
    /// Lo que recorre la copia (pt), para saber cuánto le queda.
    @Entry var cardFlightTravelLength: CGFloat = 0
}

/// El vuelo de la copia, solo con transformaciones: se desplaza `travel` × el avance del muelle, sube 20 pt a mitad de
/// camino, se inclina hacia atrás y gira apenas en el plano. Solo se anima el avance: `travel` puede ajustarse en pleno
/// vuelo (sigue al rótulo de la cabecera) sin cortar el muelle.
private struct CardFlightEffect: ViewModifier, Animatable {
    var progress: CGFloat
    let travel: CGPoint
    let distance: CGFloat
    let fading: Bool

    nonisolated var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let k = min(max(progress, 0), 1.15)
        let arc = sin(.pi * min(k, 1))
        let spin = 6 * (0.6 + 0.4 * distance) * arc
        content
            .environment(\.cardFlightProgress, k)
            .environment(\.cardFlightFading, fading)
            .environment(\.cardFlightTravelLength, hypot(travel.x, travel.y))
            .rotation3DEffect(.degrees(9 * arc), axis: (x: 1, y: 0, z: 0), perspective: 0.5)
            .rotationEffect(.degrees(spin))
            .offset(x: travel.x * k, y: travel.y * k - 20 * arc)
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

/// Solo DEBUG (demo): apunta dónde está dibujada la tarjeta de la copia, para medir al posarse si queda centrada sobre
/// la cabecera. En Release no hace nada.
private struct CopyCardProbe: ViewModifier {
    func body(content: Content) -> some View {
        #if DEBUG
        if DemoMode.isActive {
            content.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                PantallasProbe.shared.copyCardFrame = $0
            }
        } else {
            content
        }
        #else
        content
        #endif
    }
}
