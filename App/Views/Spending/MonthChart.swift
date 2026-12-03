import SwiftUI
import MiBancoCore
#if DEBUG
// Solo DEBUG y solo para la prueba de que se ve igual (`-MiBancoDemoChartReference`): el gráfico de antes, con Swift
// Charts. La app no lo usa: en Release ni se enlaza.
import Charts
#endif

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

    @ViewBuilder private var drawn: some View {
        let hidden = preferences.privateMode
        VStack(alignment: .leading, spacing: 8) {
            chart(hidden: hidden)
                .frame(height: 124)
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

    private func chart(hidden: Bool) -> some View {
        #if DEBUG
        if DemoMode.chartReference {
            return AnyView(chartsReference(hidden: hidden))
        }
        return AnyView(handDrawn(hidden: hidden))
        #else
        return handDrawn(hidden: hidden)
        #endif
    }

    /// La escala, la rejilla, el mes anterior y las etiquetas, a mano; encima, lo del mes (`month`).
    private func handDrawn(hidden: Bool) -> some View {
        let top = max(series.topCents + series.topCents / 8, 100)
        let ticks = series.axisTicks()
        return HStack(alignment: .top, spacing: ticks.isEmpty ? 0 : Self.labelGap) {
            GeometryReader { geo in
                let scale = ChartScale(size: geo.size, days: series.axisDays, top: top)
                ZStack(alignment: .topLeading) {
                    ForEach(ticks, id: \.self) { tick in
                        GridLine(y: scale.y(tick))
                            .stroke(Theme.separator, style: StrokeStyle(lineWidth: 0.5))
                    }
                    MonthLine(points: series.previous.map(scale.point))
                        .stroke(Self.previousColor, style: StrokeStyle(lineWidth: 1.4, lineCap: .round, dash: [3, 4]))
                    month(points: series.current.map(scale.point), floor: geo.size.height)
                }
                .chartProbe("plot")
            }
            if !ticks.isEmpty {
                // La columna de etiquetas: tan ancha como la más ancha; cada una centrada en su línea.
                ZStack(alignment: .topLeading) {
                    Color.clear.frame(width: 0)
                    ForEach(ticks, id: \.self) { tick in
                        Text(hidden ? "•••" : formatEURWhole(tick))
                            .font(.caption2)
                            .foregroundStyle(Theme.label3)
                            .fixedSize()
                            .chartProbe("etiqueta\(tick)")
                            .alignmentGuide(.top) { d in d.height / 2 - ChartScale.y(tick, height: 124, top: top) }
                    }
                }
                .frame(height: 124, alignment: .topLeading)
            }
        }
        .coordinateSpace(.named(ChartScale.space))
        .opacity(on ? 1 : 0)
        .animation(draws(.easeOut(duration: motion.seconds(0.4))), value: on)
    }

    #if DEBUG
    /// Solo DEBUG (`-MiBancoDemoChartReference`): el gráfico de antes, con Swift Charts, para comprobar que se ve igual.
    private func chartsReference(hidden: Bool) -> some View {
        let top = max(series.topCents + series.topCents / 8, 100)
        return Chart {
            ForEach(series.previous) { point in
                LineMark(x: .value("Día", point.day), y: .value("Gasto", point.cents))
            }
            .foregroundStyle(Self.previousColor)
            .lineStyle(StrokeStyle(lineWidth: 1.4, lineCap: .round, dash: [3, 4]))
            // Los puntos de Charts dirían cada importe: no existen para la accesibilidad (el gráfico se lee entero).
            .accessibilityHidden(true)
        }
        .chartXScale(domain: 0...series.axisDays)
        .chartYScale(domain: 0...top)
        .chartXAxis(.hidden)
        .chartYAxis {
            AxisMarks(position: .trailing, values: series.axisTicks()) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                    .foregroundStyle(Theme.separator)
                AxisValueLabel {
                    if let cents = value.as(Int.self) {
                        Text(hidden ? "•••" : formatEURWhole(cents))
                            .font(.caption2)
                            .foregroundStyle(Theme.label3)
                            .chartProbe("etiqueta\(cents)")
                    }
                }
            }
        }
        .chartLegend(.hidden)
        .chartOverlay { proxy in
            GeometryReader { geo in
                if let anchor = proxy.plotFrame {
                    let frame = geo[anchor]
                    let points = series.current.compactMap { point in
                        proxy.position(for: (x: point.day, y: point.cents))
                            .map { CGPoint(x: frame.minX + $0.x, y: frame.minY + $0.y) }
                    }
                    month(points: points, floor: frame.maxY)
                    Color.clear.frame(width: frame.width, height: frame.height).position(x: frame.midX, y: frame.midY)
                        .chartProbe("plot")
                }
            }
        }
        .coordinateSpace(.named(ChartScale.space))
        .opacity(on ? 1 : 0)
        .animation(draws(.easeOut(duration: motion.seconds(0.4))), value: on)
    }
    #endif

    /// La línea del mes, su área y el punto de hoy (puntos ya en coordenadas del dibujo; `floor`, su suelo).
    @ViewBuilder private func month(points: [CGPoint], floor: CGFloat) -> some View {
        if points.count > 1, let end = points.last {
            ZStack {
                MonthArea(points: points, floor: floor)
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
                        let _ = ScreenMotion.note(.animation)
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
                    .position(end)
                // El punto de hoy: invisible hasta que llega la línea (1 s) y entonces salta de 0,2 a 1 con rebote. Va
                // por fotogramas clave (como el anillo) y no con un muelle implícito: un muelle que se repite antes
                // de haberse asentado se funde con el anterior y el punto se quedaba a la vista desde el principio.
                // En reposo (y con Reducir movimiento, que no lanza nada) está entero y a la vista.
                Circle()
                    .fill(Theme.label)
                    .frame(width: 6.4, height: 6.4)
                    .keyframeAnimator(initialValue: DotPop(), trigger: draw) { content, value in
                        let _ = ScreenMotion.note(.animation)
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
                    .position(end)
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
    /// `-MiBancoDemoNoChart`: Gasto sin el gráfico del mes (solo para medir lo que cuesta).
    static var hidesMonthChart: Bool { isActive && arguments.contains("-MiBancoDemoNoChart") }
    /// `-MiBancoDemoChartReference`: el gráfico de antes, con Swift Charts (solo para comprobar que se ve igual).
    static var chartReference: Bool { isActive && arguments.contains("-MiBancoDemoChartReference") }
}

/// Solo DEBUG: dónde quedan el área del dibujo y cada etiqueta, en el espacio del gráfico (`perf-grafico`), para comparar
/// el gráfico a mano con el de Swift Charts.
@MainActor @Observable final class ChartProbe {
    static let shared = ChartProbe()
    var frames: [String: CGRect] = [:]

    var summary: String {
        func r(_ v: CGFloat) -> String { String(format: "%.1f", v) }
        return frames.sorted { $0.key < $1.key }
            .map { "\($0.key)=\(r($0.value.minX)),\(r($0.value.minY)),\(r($0.value.width)),\(r($0.value.height))" }
            .joined(separator: ";")
    }
}

/// Solo DEBUG y solo con `-MiBancoDemoPerfJourneys`: lo que midió `ChartProbe`.
struct PerfChartElement: View {
    var body: some View {
        if DemoMode.measuresJourneys {
            Color.clear
                .frame(width: 1, height: 1)
                .accessibilityElement()
                .accessibilityIdentifier("perf-grafico")
                .accessibilityValue(ChartProbe.shared.summary)
                .allowsHitTesting(false)
        }
    }
}
#endif

extension View {
    /// Solo DEBUG: apunta en `ChartProbe` dónde queda esta pieza del gráfico; en Release no hace nada.
    @ViewBuilder fileprivate func chartProbe(_ key: String) -> some View {
        #if DEBUG
        onGeometryChange(for: CGRect.self) { $0.frame(in: .named(ChartScale.space)) } action: { frame in
            ChartProbe.shared.frames[key] = frame
        }
        #else
        self
        #endif
    }
}

/// La escala del gráfico: días (`0…days`) de izquierda a derecha y céntimos (`0…top`) de abajo arriba.
private struct ChartScale {
    static let space = "grafico"
    let size: CGSize
    let days: Int
    let top: Int

    func x(_ day: Int) -> CGFloat { size.width * CGFloat(day) / CGFloat(max(days, 1)) }
    func y(_ cents: Int) -> CGFloat { Self.y(cents, height: size.height, top: top) }
    func point(_ p: MonthSeriesPoint) -> CGPoint { CGPoint(x: x(p.day), y: y(p.cents)) }

    static func y(_ cents: Int, height: CGFloat, top: Int) -> CGFloat {
        height - height * CGFloat(cents) / CGFloat(max(top, 1))
    }
}

/// Una línea de la rejilla, de lado a lado del dibujo.
private struct GridLine: Shape {
    let y: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: y))
        path.addLine(to: CGPoint(x: rect.maxX, y: y))
        return path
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

/// La línea del mes: une los puntos (ya en coordenadas de la vista) en orden.
private struct MonthLine: Shape {
    let points: [CGPoint]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        for point in points.dropFirst() { path.addLine(to: point) }
        return path
    }
}

/// El área bajo la línea del mes, hasta el suelo del gráfico.
private struct MonthArea: Shape {
    let points: [CGPoint]
    let floor: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard let first = points.first, let last = points.last else { return path }
        path.move(to: CGPoint(x: first.x, y: floor))
        for point in points { path.addLine(to: point) }
        path.addLine(to: CGPoint(x: last.x, y: floor))
        path.closeSubpath()
        return path
    }
}
