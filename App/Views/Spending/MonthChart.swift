import SwiftUI
import MiBancoCore

/// El gráfico del mes en Gasto: lo gastado acumulado día a día (línea blanca, hasta hoy) sobre el mes anterior entero
/// (línea gris de trazos). Se dibuja solo al entrar: aparecen la rejilla y el mes anterior (0,4 s), la línea del mes se
/// traza de izquierda a derecha (0,9 s), el área bajo ella se funde, y el punto de hoy salta con un anillo que se abre.
/// - Todo a mano (Tirones 2, ronda 2, regla 2): una escala lineal propia (`0…axisDays` × `0…techo`), la rejilla, la
///   línea del mes anterior, la del mes, el área y el punto son formas, y las etiquetas, `Text` a la derecha. Antes Swift
///   Charts ponía la escala, la rejilla y la línea del mes anterior: ~100 ms de la primera apertura de Gasto y otra vez en
///   cada cambio de mes (el bloque del mes lleva `.id(page)`), para dos cosas que se dibujan igual a mano.
/// - Solo se animan el trazo, la opacidad y la escala, con los tiempos del kit (`\.motion`). Con Reducir movimiento sale
///   dibujado de una vez; sin efectos ricos (Reducir o Bajo consumo) no hay anillo.
/// - Con el ojo cerrado, las etiquetas de importe de la rejilla son «•••» y VoiceOver dice «importe oculto». Para
///   VoiceOver es un solo elemento (nada de dentro se expone: ni las etiquetas ni los puntos dirían cada importe).
struct MonthChart: View {
    let series: MonthSeries
    /// "Noviembre" y "Octubre": la leyenda.
    let title: String
    let previousTitle: String

    @Environment(AppPreferences.self) private var preferences
    @Environment(\.motion) private var motion
    @Environment(\.entrance) private var entrance
    /// La entrada por capas en la que el gráfico ya ha empezado a dibujarse; nil = aún no ha empezado nunca.
    @State private var landed: Int?
    /// Cada dibujo lanza el salto del punto de hoy y (con efectos ricos) su anillo.
    @State private var draw = 0

    private static let previousColor = Color(hex: "#5A5A5E")

    var body: some View {
        #if DEBUG
        // `-MiBancoDemoNoChart` (Tirones 2, ronda 2, solo para medir): el mismo hueco sin el gráfico, para saber cuánto
        // del primer dibujo de Gasto es suyo.
        if DemoMode.hidesMonthChart {
            Color.clear.frame(height: 150).accessibilityElement().accessibilityIdentifier("gasto.grafico")
        } else {
            drawn
        }
        #else
        drawn
        #endif
    }

    private nonisolated static let chartHeight: CGFloat = 124

    @ViewBuilder private var drawn: some View {
        let hidden = preferences.privateMode
        VStack(alignment: .leading, spacing: 8) {
            handDrawn(hidden: hidden)
                .frame(height: Self.chartHeight)
            HStack(spacing: 14) {
                key(Theme.label, title)
                key(Self.previousColor, previousTitle)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Gráfico del gasto de \(title.lowercased()) frente a \(previousTitle.lowercased())")
        // Lo de este mes va hasta hoy y lo del anterior es el mes ENTERO: se dice, para no comparar cosas distintas.
        .accessibilityValue(hidden
            ? "importe oculto"
            : "\(spokenAmount(series.totalCents, hidden: false)); \(previousTitle.lowercased()) entero: \(spokenAmount(series.previousTotalCents, hidden: false))")
        .accessibilityIdentifier("gasto.grafico")
        .onAppear { start() }
        // Entrada nueva (se entra en la pestaña): el gráfico, que ya está en blanco (`on`), se dibuja otra vez.
        .onChange(of: entrance.token) { _, _ in start() }
    }

    // MARK: Estado del dibujo

    private var replays: Bool { entrance.active && entrance.scope == .assembly }

    /// true = dibujado (o dibujándose); false = en blanco, a la espera de arrancar. Pasa a false sin animación (cada
    /// pieza anima solo el paso a true) y a true con la animación de cada pieza.
    private var on: Bool {
        guard !motion.reduce else { return true }
        guard let landed else { return false }
        return !(replays && landed != entrance.token)
    }

    private func start() {
        guard !motion.reduce else { return }
        landed = entrance.token
        draw += 1
    }

    /// La animación de una pieza al dibujarse; al ponerse en blanco, ninguna.
    private func draws(_ animation: Animation) -> Animation? { on ? animation : nil }

    // MARK: Piezas

    /// Lo que Swift Charts ponía entre el área del dibujo y la columna de etiquetas de la derecha.
    static let labelGap: CGFloat = 4

    /// La escala, la rejilla, el mes anterior y las etiquetas, a mano; encima, lo del mes (`month`).
    private func handDrawn(hidden: Bool) -> some View {
        let top = max(series.topCents + series.topCents / 8, 100)
        let ticks = series.axisTicks()
        return HStack(alignment: .top, spacing: ticks.isEmpty ? 0 : Self.labelGap) {
            // Sin `GeometryReader` (regla 10b): cada forma pone su tamaño en `path(in:)` y el punto de hoy se coloca con
            // `UnitPlacement`; los puntos van en unidades del dibujo (0…1), con la misma escala de antes.
            let scale = ChartScale(days: series.axisDays, top: top)
            ZStack(alignment: .topLeading) {
                ForEach(ticks, id: \.self) { tick in
                    GridLine(unitY: scale.y(tick))
                        .stroke(Theme.separator, style: StrokeStyle(lineWidth: 0.5))
                }
                MonthLine(points: series.previous.map(scale.point))
                    .stroke(Self.previousColor, style: StrokeStyle(lineWidth: 1.4, lineCap: .round, dash: [3, 4]))
                month(points: series.current.map(scale.point))
            }
            if !ticks.isEmpty {
                // La columna de etiquetas: tan ancha como la más ancha; cada una centrada en su línea y acotada al alto
                // del gráfico para que ni se pisen en vertical ni bajen hacia la leyenda con letra grande.
                ChartTicksLayout(unitYs: ticks.map(scale.y)) {
                    ForEach(ticks, id: \.self) { tick in
                        Text(hidden ? "•••" : formatEURWhole(tick))
                            .titan(.meta)
                            .foregroundStyle(Theme.label3)
                            .privacySensitive()
                            .lineLimit(1)
                            .fixedSize()
                    }
                }
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .frame(height: Self.chartHeight)
            }
        }
        .opacity(on ? 1 : 0)
        .animation(draws(.easeOut(duration: motion.seconds(0.4))), value: on)
    }

    /// La línea del mes, su área y el punto de hoy (puntos en unidades del dibujo, 0…1; el suelo es el borde de abajo).
    @ViewBuilder private func month(points: [CGPoint]) -> some View {
        if points.count > 1, let end = points.last {
            ZStack {
                MonthArea(points: points)
                    .fill(LinearGradient(colors: [Theme.label.opacity(0.16), Theme.label.opacity(0)],
                                         startPoint: .top, endPoint: .bottom))
                    .opacity(on ? 1 : 0)
                    .animation(draws(.easeOut(duration: motion.seconds(0.5)).delay(motion.seconds(0.7))), value: on)
                MonthLine(points: points)
                    .trim(from: 0, to: on ? 1 : 0)
                    .stroke(Theme.label, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    .animation(draws(.easeInOut(duration: motion.seconds(0.9)).delay(motion.seconds(0.02))), value: on)
                // El anillo: espera a que la línea llegue (1 s), aparece al 80 % y se abre de 4 a 14 pt de radio.
                Circle()
                    .stroke(Theme.label, lineWidth: 1.2)
                    .frame(width: 8, height: 8)
                    .keyframeAnimator(initialValue: RingPulse(), trigger: motion.richEffects ? draw : 0) { content, value in
                        let _ = ScreenMotion.note(.animation, when: value.opacity > 0)
                        content.scaleEffect(value.scale).opacity(value.opacity)
                    } keyframes: { _ in
                        KeyframeTrack(\.opacity) {
                            LinearKeyframe(0.0, duration: motion.seconds(1.0))
                            MoveKeyframe(0.8)
                            CubicKeyframe(0.0, duration: motion.seconds(0.9))
                        }
                        KeyframeTrack(\.scale) {
                            LinearKeyframe(1.0, duration: motion.seconds(1.0))
                            CubicKeyframe(3.5, duration: motion.seconds(0.9))
                        }
                    }
                    .modifier(UnitPlacement(point: end))
                // El punto de hoy: invisible hasta que llega la línea (1 s) y entonces salta de 0,2 a 1 con rebote. Va
                // por fotogramas clave (como el anillo) y no con un muelle implícito: un muelle que se repite antes
                // de haberse asentado se funde con el anterior y el punto se quedaba a la vista desde el principio.
                // En reposo (y con Reducir movimiento, que no lanza nada) está entero y a la vista.
                Circle()
                    .fill(Theme.label)
                    .frame(width: 6.4, height: 6.4)
                    .keyframeAnimator(initialValue: DotPop(), trigger: draw) { content, value in
                        let _ = ScreenMotion.note(.animation, when: value.scale != 1 || value.opacity != 1)
                        content.scaleEffect(value.scale).opacity(value.opacity)
                    } keyframes: { _ in
                        KeyframeTrack(\.opacity) {
                            MoveKeyframe(0.0)
                            LinearKeyframe(0.0, duration: motion.seconds(1.0))
                            MoveKeyframe(1.0)
                        }
                        KeyframeTrack(\.scale) {
                            MoveKeyframe(0.2)
                            LinearKeyframe(0.2, duration: motion.seconds(1.0))
                            SpringKeyframe(1.0, duration: motion.seconds(0.7),
                                           spring: .bouncy(duration: motion.seconds(0.36), extraBounce: 0.2))
                        }
                    }
                    .modifier(UnitPlacement(point: end))
            }
        }
    }

    private func key(_ color: Color, _ name: String) -> some View {
        HStack(spacing: 6) {
            Capsule().fill(color).frame(width: 12, height: 2)
            Text(name)
                .titan(.caption)
                .foregroundStyle(Theme.label3)
        }
    }
}

#if DEBUG
extension DemoMode {
    /// `-MiBancoDemoNoChart`: Gasto sin el gráfico del mes (solo para medir lo que cuesta). Una vez al arrancar (M-7).
    static let hidesMonthChart: Bool = isActive && arguments.contains("-MiBancoDemoNoChart")
}
#endif

/// La escala del gráfico en unidades del dibujo: días (`0…days`) de 0 a 1 de izquierda a derecha y céntimos
/// (`0…top`) de 1 a 0 de abajo arriba. Cada forma la lleva a su tamaño en `path(in:)`.
private struct ChartScale {
    let days: Int
    let top: Int

    func x(_ day: Int) -> CGFloat { CGFloat(day) / CGFloat(max(days, 1)) }
    func y(_ cents: Int) -> CGFloat { 1 - CGFloat(cents) / CGFloat(max(top, 1)) }
    func point(_ p: MonthSeriesPoint) -> CGPoint { CGPoint(x: x(p.day), y: y(p.cents)) }
}

extension CGRect {
    /// Un punto en unidades (0…1) de este rectángulo, en sus coordenadas.
    fileprivate func at(_ unit: CGPoint) -> CGPoint { CGPoint(x: minX + unit.x * width, y: minY + unit.y * height) }
}

/// Una línea de la rejilla, de lado a lado del dibujo (`unitY`, 0 arriba y 1 abajo).
private struct GridLine: Shape {
    let unitY: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let y = rect.minY + unitY * rect.height
        path.move(to: CGPoint(x: rect.minX, y: y))
        path.addLine(to: CGPoint(x: rect.maxX, y: y))
        return path
    }
}

/// Columna de etiquetas del eje vertical: coloca cada etiqueta centrada en su línea de rejilla (`unitY`), sin desplazarse
/// fuera del alto del gráfico ni empujar el bloque hacia la leyenda inferior.
private struct ChartTicksLayout: Layout {
    let unitYs: [CGFloat]

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
        let height = proposal.height ?? 124
        return CGSize(width: ceil(width), height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (index, subview) in subviews.enumerated() where index < unitYs.count {
            let size = subview.sizeThatFits(.unspecified)
            let half = size.height / 2
            let idealY = bounds.minY + bounds.height * unitYs[index]
            let clampedY = min(max(idealY, bounds.minY + half), bounds.maxY - half)
            subview.place(at: CGPoint(x: bounds.minX, y: clampedY), anchor: .leading, proposal: .unspecified)
        }
    }
}

/// Coloca lo que lleva con su centro en un punto en unidades (0…1) del sitio que se le da (como `.position`, sin
/// `GeometryReader`); ocupa todo ese sitio.
private struct UnitPlacement: ViewModifier {
    let point: CGPoint

    func body(content: Content) -> some View {
        UnitPlacementLayout(point: point) { content }
    }
}

private struct UnitPlacementLayout: Layout {
    let point: CGPoint

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for subview in subviews {
            subview.place(at: bounds.at(point), anchor: .center, proposal: .unspecified)
        }
    }
}

/// Lo que se anima del punto de hoy (en reposo, entero y a la vista).
private struct DotPop {
    var scale = 1.0
    var opacity = 1.0
}

/// Lo que se anima del anillo del punto de hoy.
private struct RingPulse {
    var scale = 1.0
    var opacity = 0.0
}

/// La línea del mes: une los puntos (en unidades del dibujo) en orden.
private struct MonthLine: Shape {
    let points: [CGPoint]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: rect.at(first))
        for point in points.dropFirst() { path.addLine(to: rect.at(point)) }
        return path
    }
}

/// El área bajo la línea del mes, hasta el suelo del gráfico (el borde de abajo).
private struct MonthArea: Shape {
    let points: [CGPoint]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard let first = points.first, let last = points.last else { return path }
        path.move(to: CGPoint(x: rect.at(first).x, y: rect.maxY))
        for point in points { path.addLine(to: rect.at(point)) }
        path.addLine(to: CGPoint(x: rect.at(last).x, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}
