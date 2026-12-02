import SwiftUI
import MiBancoCore

/// C6 / C8: la tarjeta del abanico vuela hasta la cabecera de la pantalla de su banco (momento 2 del vídeo del dueño).
///
/// Va en `RootView`, por encima de las pestañas y de la pantalla del banco abierta sobre Inicio, y por debajo de la hoja
/// única y del bloqueo (otras capas). Cuando el abanico apunta un vuelo (`CardFlight.request`), la capa:
/// 1. pone `landed = false` (la cabecera del banco espera) y dibuja, en el mismo instante, una copia de la tarjeta
///    tocada justo donde estaba (su material, su rótulo —logo y nombre— y su saldo, como en el abanico);
/// 2. en cuanto la cabecera apunta su sitio vuela SOLO con transformaciones (ningún marco cambia en cada fotograma):
///    - la tarjeta se centra sobre la cabecera (que ocupa la columna entera, tenga o no saldo) y se ensancha (escala
///      horizontal, entre 1 y 1,12: nunca se aplasta) hasta quedar a 12 pt por fuera del rótulo de la cabecera a cada
///      lado: posada, es simétrica respecto a la pantalla; sus esquinas se recortan contra la escala y siguen redondas;
///    - su rótulo cae exactamente sobre el de la cabecera (los dos marcos medidos, `CardFlight.labelSources` y
///      `labelDestination`), siguiéndolo mientras la cabecera hace su propia entrada; el logo crece de 26 a 28 pt;
///    - se eleva 20 pt a mitad de camino, se inclina 9° hacia atrás y gira apenas 6° × (0,6 + 0,4·D);
///    - su saldo pequeño se apaga entre el 55 % y el 85 %: nunca a la vez que el saldo grande de la cabecera;
/// 3. en cuanto llega (a menos de 1 pt, lo que dibuja de verdad; `FlightClock`), sin tiempo muerto: `landed = true` y
///    fundido cruzado con `motion.fade`, la cabecera entra mientras la copia se va, con los dos rótulos en el mismo sitio.
///    Mientras se funde ya no pasa de largo (el rebote del muelle se queda en la llegada): ningún rótulo fantasma.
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
    /// A dónde va la copia (nil mientras no se sabe: se queda donde estaba).
    @State private var route: FlightRoute?
    @State private var progress: CGFloat = 0
    @State private var fading = false
    /// Cierre, ronda 3: desde el primer fotograma del fundido la copia se dibuja exactamente al final de su ruta. Cambia
    /// sin animación (el fundido solo anima la opacidad): si fuera con el fundido, la copia se deslizaría todo el
    /// fundido desde donde la pilló el posado (el rebote del muelle) hasta su sitio, y se verían dos rótulos.
    @State private var pinned = false
    @State private var run = 0
    /// Lo que la copia ha DIBUJADO de su avance: el vuelo se posa cuando llega de verdad.
    @State private var clock = FlightClock()

    /// El muelle del vuelo: 0,62 s con un rebote de 0,16.
    static let spring = SpringSpec(response: 0.62, dampingFraction: 0.84)
    /// Cuánto espera a que la cabecera apunte su sitio antes de rendirse (s, a nivel Equilibrado).
    static let destinationPatience = 0.6
    /// Margen de la tarjeta posada por fuera del rótulo de la cabecera, a cada lado (como mucho; nunca fuera de pantalla).
    static let landedInset: CGFloat = 12
    /// La escala horizontal de la tarjeta posada: nunca se aplasta y apenas se ensancha.
    static let landedScale: ClosedRange<CGFloat> = 1...1.12

    var body: some View {
        ZStack {
            if let current {
                let route = route ?? FlightRoute.stay(for: current)
                CardFlyer(bank: current.bank, card: current.card, cents: current.cents, route: route, clock: clock,
                          cardWidth: current.source.width)
                    .frame(width: current.source.width, height: current.source.height)
                    .modifier(CardFlightEffect(progress: progress, travel: route.travel, distance: route.distance,
                                               fading: fading, pinned: pinned))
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
        .modifier(ScreenProbe())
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

    /// La ruta hasta la cabecera con lo medido ahora; nil si la cabecera aún no ha apuntado su sitio.
    private func routeToHeader(for request: CardFlight.Request) -> FlightRoute? {
        guard let header = flight.destination else { return nil }
        return FlightRoute(request: request, header: header, headerLabel: flight.labelDestination)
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
        route = nil
        progress = 0
        fading = false
        pinned = false
        clock.reset()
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
        var first = routeToHeader(for: request)
        #if DEBUG
        if DemoMode.flightIgnoresDestination { first = nil }
        #endif
        guard let first else {
            // Sin cabecera a la que ir: la copia se funde donde está y la cabecera (si llega) aparece igual.
            withAnimation(motion.fade) { fading = true }
            try? await Task.sleep(for: .seconds(motion.fadeDuration))
            land(onHeader: false)
            #if DEBUG
            PantallasProbe.shared.finishLanding()
            #endif
            clear()
            return
        }
        route = first
        let spec = MotionMath.scaled(Self.spring, level: motion.level, timeMultiplier: motion.timeMultiplier)
        withAnimation(.spring(response: spec.response, dampingFraction: spec.dampingFraction)) { progress = 1 }
        #if DEBUG
        // `-MiBancoDemoLandAtTheToleranceEdge`: cuándo empezó el muelle y dónde se decidió posarse (avance y hueco).
        let springStart = Date()
        var edgeLanding: (k: CGFloat, gap: CGFloat)?
        #endif
        // Mientras vuela, sigue a la cabecera (hace su propia entrada y sube unos puntos): la ruta no se anima, el avance
        // del muelle la multiplica, así que cada ajuste es de una fracción de punto por fotograma. Se posa en cuanto lo
        // DIBUJADO ha llegado (`FlightClock.arrived`, con `FlightRoute.labelGap`); el plazo
        // de 1,5 × la respuesta solo es un respaldo por si la copia dejara de dibujarse.
        let backstop = Date().addingTimeInterval(spec.response * 1.5)
        while Date() < backstop {
            try? await Task.sleep(for: .milliseconds(8))
            if Task.isCancelled { return }
            if let now = routeToHeader(for: request), now != route { route = now }
            #if DEBUG
            // `-MiBancoDemoOldLandingWait`: el defecto de la ronda 1, un plazo fijo de 1,25 × la respuesta.
            if DemoMode.oldLandingWait {
                if Date() >= backstop.addingTimeInterval(-spec.response * 0.25) { break }
                continue
            }
            // `-MiBancoDemoLandAtTheToleranceEdge` (cierre, ronda 3, arreglos, I-1): el peor caso que acepta la regla. Se
            // posa pasada la llegada, saliendo de la banda, con el rótulo entre 0,7 y 0,8 pt de su sitio. El avance sale
            // del propio muelle (`springProgress`), no de los fotogramas apuntados: con el simulador lento la copia se
            // redibuja a ~22 Hz a ×10 y la banda de salida (~90 ms) se quedaba a veces sin ningún fotograma
            // (corridas 46877481380 y 46879735953).
            if DemoMode.landsAtTheToleranceEdge {
                let k = Self.springProgress(spec, at: Date().timeIntervalSince(springStart))
                guard let route, k > 1, route.labelGap(at: k) >= Self.landingTolerance - 0.1 else { continue }
                edgeLanding = (k, route.labelGap(at: k))
                break
            }
            // `-MiBancoDemoLandingMissesTheBand`: el bucle no ve los fotogramas de la primera pasada por la banda.
            if DemoMode.landingMissesTheBand, clock.inFirstBandPass { continue }
            #endif
            // Cierre, ronda 3 (arreglos, I-2): se posa en cuanto la copia ha llegado en algún fotograma DIBUJADO
            // (`FlightClock.arrived`, decidido en el propio fotograma: su rótulo a menos de `landingTolerance` de su sitio,
            // o ya cruzada la llegada). Antes el bucle miraba cada 8 ms si el fotograma de ese momento estaba en la banda
            // de ±0,8 pt: si no veía ninguno (con «Expresivo» cruza ~1 pt por fotograma), la copia hacía el rebote entero
            // y se posaba de vuelta, ~0,3 s tarde.
            if clock.arrived { break }
        }
        #if DEBUG
        PantallasProbe.shared.noteLandingRoute(progress: edgeLanding?.k ?? clock.presented, length: route?.length ?? 0,
                                               gap: edgeLanding?.gap ?? clock.arrivalGap)
        // `-MiBancoDemoOldLandingSlide`: el defecto de antes de 99c4f5c (ni se clava ni sigue a la cabecera al fundirse).
        let oldSlide = DemoMode.oldLandingSlide
        #else
        let oldSlide = false
        #endif
        // Cierre, ronda 3: la copia se clava al final de su ruta en este mismo instante, sin animación.
        var instant = Transaction()
        instant.disablesAnimations = true
        if !oldSlide { withTransaction(instant) { pinned = true } }
        // Fundido cruzado con los dos rótulos en el mismo sitio: la cabecera entra mientras la copia se va.
        withAnimation(motion.fade) {
            fading = true
            land(onHeader: true)
        }
        // Cierre, ronda 3: mientras se funde, la ruta sigue al rótulo de la cabecera en cada fotograma (la cabecera aún
        // asienta unas décimas): los dos rótulos coinciden en todo el fundido.
        let fadeEnd = Date().addingTimeInterval(motion.fadeDuration)
        while Date() < fadeEnd {
            try? await Task.sleep(for: .milliseconds(8))
            if Task.isCancelled { break }
            if !oldSlide, let now = routeToHeader(for: request), now != route { route = now }
        }
        #if DEBUG
        PantallasProbe.shared.finishLanding()
        #endif
        guard !Task.isCancelled else { return }
        clear()
    }

    /// Cierre, ronda 3: a qué distancia (pt) del sitio del rótulo de la cabecera puede estar DIBUJADO el de la copia para
    /// posarse. Al posarse la copia se clava en su sitio: el salto es siempre menor que esto.
    static let landingTolerance: CGFloat = 0.8

    #if DEBUG
    /// Solo DEBUG (`-MiBancoDemoLandAtTheToleranceEdge`): el avance del muelle de `spec` (de 0 a 1, sin velocidad
    /// inicial) a los `t` s de empezar, el mismo que anima `.spring(response:dampingFraction:)`.
    static func springProgress(_ spec: SpringSpec, at t: Double) -> CGFloat {
        let omega = 2 * Double.pi / max(spec.response, 0.001)
        let zeta = spec.dampingFraction
        guard zeta < 1 else { return CGFloat(1 - exp(-omega * t) * (1 + omega * t)) }
        let damped = omega * (1 - zeta * zeta).squareRoot()
        let decay = exp(-zeta * omega * t)
        return CGFloat(1 - decay * (cos(damped * t) + zeta * omega / damped * sin(damped * t)))
    }
    #endif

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
        // Al empezar el fundido: qué banco, cuánto se ve el saldo pequeño en el último fotograma dibujado, si la tarjeta
        // queda centrada y cuánto estuvo quieta. Cuánto separa el rótulo de la copia del de la cabecera se mide en el
        // primer fotograma del fundido cruzado (`CopyLabelProbe`), que es cuando se ven los dos; `vuelosAcabados` sube
        // al acabar el fundido (`finishLanding`).
        if onHeader {
            PantallasProbe.shared.recordLanding(bank: current?.bank, labelDestination: flight.labelDestination)
        }
        #endif
    }

    /// Quita la copia (ya fundida).
    private func clear() {
        current = nil
        route = nil
        fading = false
        pinned = false
    }

    private func cancel() {
        guard current != nil || flight.request != nil else { return }
        run += 1
        flight.landed = true
        flight.request = nil
        clear()
    }
}

/// Lo que ha dibujado la copia de su avance (lo apunta su `body` en cada fotograma). Una clase sin observar: apuntarlo
/// no redibuja nada; el vuelo lo lee para posarse cuando la copia llega de verdad.
@MainActor final class FlightClock {
    private(set) var presented: CGFloat = 0
    /// A cuánto (pt) de su sitio está el rótulo en el último fotograma dibujado (`FlightRoute.labelGap`).
    private(set) var gap: CGFloat = .infinity
    /// Cierre, ronda 3 (arreglos, I-2): la copia ya ha llegado en algún fotograma dibujado (se queda así hasta `reset`):
    /// su rótulo a menos de `CardFlightLayer.landingTolerance` de su sitio, o el avance ya en la llegada o pasado (ha
    /// cruzado entre dos fotogramas sin que ninguno cayera en la banda: el salto al clavarse es un paso de fotograma).
    private(set) var arrived = false
    /// A cuánto (pt) de su sitio estaba el rótulo en el fotograma que decidió la llegada.
    private(set) var arrivalGap: CGFloat = .infinity
    #if DEBUG
    /// Solo DEBUG (`-MiBancoDemoLandingMissesTheBand`): el último fotograma dibujado está en la banda de la tolerancia y
    /// aún no ha salido de ella ninguna vez.
    private(set) var inFirstBandPass = false
    private var leftBand = false
    #endif

    /// Lo apunta la copia en cada fotograma que dibuja: su avance `k` y a cuánto (pt) está su rótulo de su sitio.
    func note(_ k: CGFloat, gap: CGFloat) -> Bool {
        presented = k
        self.gap = gap
        let near = gap < CardFlightLayer.landingTolerance
        #if DEBUG
        if DemoMode.isActive {
            let probe = PantallasProbe.shared
            probe.clockNotes += 1
            if k > 1 { probe.clockNotesPast += 1 }
            if k > 1, near { probe.clockNotesPastNear += 1 }
            probe.clockMaxK = max(probe.clockMaxK, k)
        }
        if !near, inFirstBandPass { leftBand = true }
        inFirstBandPass = near && !leftBand
        #endif
        if !arrived, near || k >= 1 {
            arrived = true
            arrivalGap = gap
        }
        return true
    }

    func reset() {
        presented = 0
        gap = .infinity
        arrived = false
        arrivalGap = .infinity
        #if DEBUG
        inFirstBandPass = false
        leftBand = false
        #endif
    }

    /// Lo que le falta (pt) para llegar en una ruta de `length` pt. Cuenta solo lo que falta: el rebote del muelle pasa
    /// de largo menos del 1 % (unos 1,5 pt) y vuelve; esperar a que se calme dejaba la tarjeta quieta casi 0,7 s.
    func remaining(over length: CGFloat) -> CGFloat { max(0, 1 - presented) * max(length, 0) }
}

/// A dónde va la copia: cuánto se desplaza la tarjeta, cuánto se ensancha y dónde acaba su rótulo dentro de ella.
struct FlightRoute: Equatable {
    /// Desplazamiento del centro de la tarjeta.
    var travel: CGPoint
    /// Escala horizontal de la tarjeta al llegar.
    var widthScale: CGFloat
    /// El rótulo, respecto a la esquina de la tarjeta sin escalar: al despegar y al llegar.
    var labelFrom: CGPoint
    var labelTo: CGPoint
    /// Ancho del rótulo de la cabecera (el de la copia se compone igual); nil si no se midió.
    var labelWidth: CGFloat?
    /// Lo lejos que va (0…1) y el recorrido (pt).
    var distance: CGFloat
    var length: CGFloat

    /// Cierre, ronda 3: lo lejos (pt) que está el rótulo DIBUJADO de su sitio final con el avance `k` (antes o pasada la
    /// llegada): el recorrido de la tarjeta, el del rótulo dentro de ella, su pequeño ajuste al despegar y el arco
    /// (`CardFlightEffect` sube la tarjeta `20 × arc`). Es lo que mide la regla del aterrizaje.
    /// Arreglos: pasada la llegada solo sigue la tarjeta (`CardFlyer` recorta su avance a 1: el rótulo ya no se mueve
    /// dentro de ella); antes se contaba también el recorrido interior y el hueco salía más grande que lo dibujado.
    func labelGap(at k: CGFloat) -> CGFloat {
        let rest = 1 - k
        let inside = 1 - min(max(k, 0), 1)
        let dx = travel.x * rest + (labelTo.x - labelFrom.x) * inside + 2 * inside
        let dy = travel.y * rest + inside + 20 * sin(.pi * min(max(k, 0), 1))
        return hypot(dx, dy)
    }

    /// Dónde está el rótulo dentro de la tarjeta tocada (lo midió el abanico; si no, el sitio de la maqueta).
    static func labelOffset(in request: CardFlight.Request) -> CGPoint {
        guard let label = request.labelSource else { return CGPoint(x: 20, y: 20) }
        return CGPoint(x: label.minX - request.source.minX, y: label.minY - request.source.minY)
    }

    /// Quieta, donde estaba (mientras la cabecera no apunta su sitio).
    static func stay(for request: CardFlight.Request) -> FlightRoute {
        let label = labelOffset(in: request)
        return FlightRoute(travel: .zero, widthScale: 1, labelFrom: label, labelTo: label, labelWidth: nil, distance: 0,
                           length: 0)
    }

    /// La tarjeta acaba centrada sobre la cabecera, `CardFlightLayer.landedInset` por fuera de su rótulo a cada lado
    /// (sin salirse de la pantalla); su rótulo, encima del de la cabecera.
    init(request: CardFlight.Request, header: CGRect, headerLabel: CGRect?) {
        let source = request.source
        let from = Self.labelOffset(in: request)
        let label = headerLabel ?? CGRect(x: header.minX, y: header.minY, width: 0, height: 0)
        let inset = min(CardFlightLayer.landedInset, max(0, label.minX - 4))
        let halfWidth = max(header.midX - (label.minX - inset), 1)
        travel = CGPoint(x: header.midX - source.midX, y: label.minY - (source.minY + from.y))
        let scale = (2 * halfWidth) / max(source.width, 1)
        #if DEBUG
        let bounded = !DemoMode.oldLandingSquash
        #else
        let bounded = true
        #endif
        let range = CardFlightLayer.landedScale
        widthScale = bounded ? min(max(scale, range.lowerBound), range.upperBound) : scale
        labelFrom = from
        labelTo = CGPoint(x: label.minX - (source.minX + travel.x), y: from.y)
        labelWidth = headerLabel?.width
        let reach = hypot(travel.x, travel.y)
        distance = min(1, reach / 800)
        length = reach + abs(labelTo.x - labelFrom.x)
    }

    init(travel: CGPoint, widthScale: CGFloat, labelFrom: CGPoint, labelTo: CGPoint, labelWidth: CGFloat?,
         distance: CGFloat, length: CGFloat) {
        self.travel = travel
        self.widthScale = widthScale
        self.labelFrom = labelFrom
        self.labelTo = labelTo
        self.labelWidth = labelWidth
        self.distance = distance
        self.length = length
    }
}

/// La copia que vuela: la misma tarjeta del abanico, de su mismo tamaño de maqueta (no cambia en el vuelo). La tarjeta
/// se ensancha con una escala horizontal; el rótulo y el saldo no se escalan (se desplazan). El rótulo se compone igual
/// que el de la cabecera (logo de 28 pt de maqueta, una línea, mismo ancho): al llegar, los dos son idénticos.
private struct CardFlyer: View {
    let bank: BankID
    let card: AccountCard
    let cents: Int?
    let route: FlightRoute
    let clock: FlightClock
    /// Ancho de maqueta de la tarjeta (el de la tarjeta tocada).
    let cardWidth: CGFloat

    @Environment(\.cardFlightProgress) private var progress
    @Environment(\.cardFlightFading) private var fading

    /// El saldo pequeño: entero hasta el 55 % del vuelo, apagado del todo al 85 %.
    static func balanceOpacity(at k: CGFloat) -> Double {
        #if DEBUG
        if DemoMode.oldFlightBalance { return 1 }
        #endif
        return Double(max(0, min(1, (0.85 - k) / 0.30)))
    }

    /// Solo DEBUG (`-MiBancoDemoLandingLabelShifted`, cierre, ronda 2): un rótulo doble de verdad (la copia se posa 4 pt
    /// por debajo del de la cabecera), para ver en rojo su prueba. En Release, siempre 0.
    static var demoLabelShift: CGFloat {
        #if DEBUG
        DemoMode.landingLabelShifted ? 4 : 0
        #else
        0
        #endif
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
        let balance = Self.balanceOpacity(at: progress)
        let _ = clock.note(progress, gap: route.length > 0 ? route.labelGap(at: progress) : .infinity)
        let _ = probe(label, balance: balance)
        let scale = 1 + (route.widthScale - 1) * k
        let labelAt = CGPoint(x: route.labelFrom.x + (route.labelTo.x - route.labelFrom.x) * k,
                              y: route.labelFrom.y + (route.labelTo.y - route.labelFrom.y) * k + Self.demoLabelShift * k)
        ZStack(alignment: .topLeading) {
            CardSurface(material: card.material, moves: false)
                // Las esquinas se recortan contra la escala horizontal: escaladas, siguen siendo redondas.
                .clipShape(RoundedRectangle(cornerSize: CGSize(width: Theme.Radius.card / max(scale, 0.01),
                                                               height: Theme.Radius.card), style: .continuous))
                .modifier(CopyCardProbe())
                .scaleEffect(x: scale, y: 1, anchor: .center)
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
                // Pegado al borde derecho de la tarjeta mientras se ensancha.
                .offset(x: (scale - 1) * cardWidth / 2)
                .opacity(balance)
            }
            HStack(spacing: 10) {
                // Logo de 28 pt de maqueta, como el de la cabecera; dibujado a 26 al despegar (el del abanico).
                BankLogo(bank: bank, size: 28)
                    .scaleEffect(26 / 28 + (2 / 28) * k, anchor: .topLeading)
                Text(card.spokenName)
                    .titan(.cardTitle)
                    .foregroundStyle(Theme.label)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    // Al despegar, donde lo tenía la tarjeta del abanico (logo de 26): 2 pt antes y 1 pt más arriba.
                    .offset(x: -2 * (1 - k), y: -(1 - k))
            }
            .frame(width: route.labelWidth, alignment: .leading)
            .fixedSize(horizontal: route.labelWidth == nil, vertical: true)
            .modifier(CopyLabelProbe(fading: fading, progress: k))
            .offset(x: labelAt.x, y: labelAt.y)
            .opacity(label)
        }
    }

    /// Solo DEBUG (demo): apunta cada fotograma dibujado de la copia con la opacidad de su rótulo y de su saldo.
    private func probe(_ labelOpacity: Double, balance: Double) -> Bool {
        #if DEBUG
        if DemoMode.isActive {
            // Mientras la copia espera quieta a la cabecera (ruta sin recorrido) no ha «llegado» a ningún sitio: si no,
            // la sonda contaría como tiempo muerto todo el vuelo.
            // Cierre, ronda 3 (arreglos, I-2): ha llegado si su rótulo está a menos de la tolerancia del aterrizaje o si
            // ya ha cruzado la llegada (aunque ningún fotograma cayera a menos de la tolerancia: entonces la copia no
            // debe hacer el rebote entero antes de posarse).
            let arrived = route.length > 0
                && (route.labelGap(at: progress) < CardFlightLayer.landingTolerance || progress >= 1)
            PantallasProbe.shared.recordFlightFrame(labelOpacity: labelOpacity, balanceOpacity: balance,
                                                    arrived: arrived, fading: fading)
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
}

/// El vuelo de la copia, solo con transformaciones: se desplaza `travel` × el avance del muelle, sube 20 pt a mitad de
/// camino, se inclina hacia atrás y gira apenas en el plano. Solo se anima el avance: la ruta puede ajustarse en pleno
/// vuelo (sigue a la cabecera) sin cortar el muelle.
private struct CardFlightEffect: ViewModifier, Animatable {
    var progress: CGFloat
    let travel: CGPoint
    let distance: CGFloat
    let fading: Bool
    /// Cierre, ronda 3: clavada al final de su ruta (desde el primer fotograma del fundido).
    let pinned: Bool

    nonisolated var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        // Al fundirse ya no pasa de largo: el rebote del muelle se queda en la llegada (ningún rótulo fantasma).
        // Cierre, ronda 3: y clavada, exactamente en la llegada, pase lo que pase con el muelle (sin animar el cambio).
        let k = pinned ? 1 : min(max(progress, 0), fading ? 1 : 1.15)
        let arc = sin(.pi * min(k, 1))
        let spin = 6 * (0.6 + 0.4 * distance) * arc
        content
            .environment(\.cardFlightProgress, k)
            .environment(\.cardFlightFading, fading)
            .rotation3DEffect(.degrees(9 * arc), axis: (x: 1, y: 0, z: 0), perspective: 0.5)
            .rotationEffect(.degrees(spin))
            .offset(x: travel.x * k, y: travel.y * k - 20 * arc)
            // Cierre, ronda 3: clavarse no se anima nunca (aunque llegue en la misma actualización que el fundido).
            .animation(nil, value: pinned)
    }
}

/// Solo DEBUG (demo): apunta dónde está dibujado el rótulo (logo y nombre) de la copia, para medir al posarse cuánto
/// se separa del de la cabecera. En Release no hace nada.
private struct CopyLabelProbe: ViewModifier {
    /// La copia se está fundiendo con la cabecera (fundido cruzado al posarse).
    let fading: Bool
    /// El avance del vuelo con que se dibuja este fotograma (para la traza de la ronda 3).
    let progress: CGFloat

    func body(content: Content) -> some View {
        #if DEBUG
        if DemoMode.isActive {
            content.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                PantallasProbe.shared.copyLabelFrame = $0
                // Cierre, ronda 2: el primer sitio del rótulo con el fundido ya empezado es el que se ve sobre la
                // cabecera (antes se medía el último fotograma sin fundir, que aún podía ir en el rebote del muelle).
                if fading { PantallasProbe.shared.noteLandedLabel($0) }
                // Cierre, ronda 3: la traza de los dos rótulos al posarse.
                PantallasProbe.shared.traceCopyLabel($0, progress: progress, fading: fading)
            }
        } else {
            content
        }
        #else
        content
        #endif
    }
}

/// Solo DEBUG (demo): apunta dónde está dibujada la tarjeta de la copia (con su escala), para medir al posarse si queda
/// centrada sobre la cabecera. En Release no hace nada.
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

/// Solo DEBUG (demo): apunta la pantalla (la capa ocupa toda), para medir al posarse si la tarjeta queda centrada en
/// ella. En Release no hace nada.
private struct ScreenProbe: ViewModifier {
    func body(content: Content) -> some View {
        #if DEBUG
        if DemoMode.isActive {
            content.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                PantallasProbe.shared.screenFrame = $0
            }
        } else {
            content
        }
        #else
        content
        #endif
    }
}
