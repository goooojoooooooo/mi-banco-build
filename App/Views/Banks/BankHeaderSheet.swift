import SwiftUI
import MiBancoCore

/// Lo que la hoja de un banco ha subido sobre su cabecera. Lo escribe el desplazamiento y lo leen solo las piezas
/// pequeñas que se mueven con él (cabecera, fondo de la hoja, título pequeño, barra negra): el contenido no se
/// redibuja en cada paso del dedo.
@MainActor @Observable final class BankHeaderScroll {
    /// Lo desplazado en puntos (0 = en reposo; negativo al tirar hacia abajo).
    var offset: CGFloat = 0
    /// Lo que tiene que subir la hoja para quedar acoplada bajo la barra: el alto de la cabecera.
    var dock: CGFloat = 1
    /// Alto visible de la pantalla del banco (sin barras).
    var viewport: CGFloat = 0
    /// Lo que tapan arriba la barra de estado y la de navegación: el borde de arriba de la zona visible.
    var topInset: CGFloat = 0
    /// Sube en cada petición de acoplar la hoja («Ver movimientos»).
    var dockRequests = 0

    /// 0 = hoja en reposo bajo la cabecera · 1 = hoja acoplada arriba.
    var progress: CGFloat { BankHeaderMath.unit(offset / max(1, dock)) }
}

/// Las cuentas de la hoja sobre la cabecera oscura (maqueta `shApply`): todo sale de `p`, lo que la hoja ha subido.
enum BankHeaderMath {
    static func unit(_ x: CGFloat) -> CGFloat { x.isFinite ? min(1, max(0, x)) : 0 }

    /// La cabecera se encoge hasta un 10 % (× la intensidad, como mucho 1,3).
    static func headerScale(_ p: CGFloat, distanceScale: CGFloat) -> CGFloat { 1 - 0.1 * min(1.3, distanceScale) * unit(p) }
    /// Donde la cabecera (con el saldo grande) ya se ha apagado del todo.
    static let headerGone: CGFloat = 0.62
    /// Donde empieza a entrar el título pequeño: después de `headerGone`, con un hueco entre los dos, así que nunca se
    /// ven a la vez el saldo grande y el del título pequeño.
    static let miniStart: CGFloat = 0.70

    /// Hasta aquí la cabecera (y con ella «Actualizar ahora») sigue entera: con un toque de desplazamiento nada parece
    /// desactivado (ojo de diseño 13.3). Las acciones van DENTRO de la capa de la cabecera, así que su opacidad dibujada
    /// es el producto de las dos curvas: por eso las dos esperan al 25 % (lote 3, I-2).
    static let holdUntil: CGFloat = 0.25

    /// Con la hoja subida más de un 5 % la barra de pestañas se esconde (13.1, variante del lote 3 m-5).
    /// Con histéresis (lote de cierre): se esconde al pasar del 5 % y no vuelve hasta bajar del 2 %, así un dedo quieto
    /// justo en el umbral no la hace parpadear.
    /// La regla vive en Core (`BankTabBarRule`, con sus pruebas).
    static func hidesTabBar(_ p: CGFloat, hiddenNow: Bool) -> Bool {
        BankTabBarRule.hides(progress: Double(p), hiddenNow: hiddenNow)
    }

    /// La cabecera sigue entera hasta p = 0,25, se apaga mientras la hoja sube y ha desaparecido en p = 0,62.
    static func headerOpacity(_ p: CGFloat) -> CGFloat { unit(1 - (unit(p) - holdUntil) / (headerGone - holdUntil)) }
    /// Las acciones rápidas, enteras hasta el 25 % del recorrido y fuera en p = 0,55, antes que el resto de la cabecera.
    static func actionsOpacity(_ p: CGFloat) -> CGFloat { unit(1 - (unit(p) - holdUntil) / 0.30) }
    /// Lo que se ve de verdad de las acciones (la capa de la cabecera por su propio apagado).
    static func actionsDrawn(_ p: CGFloat) -> CGFloat { headerOpacity(p) * actionsOpacity(p) }
    /// Las acciones solo se tocan mientras se ven de verdad (menor m-11).
    static func actionsTouchable(_ p: CGFloat) -> Bool { actionsDrawn(p) > 0.3 }
    /// El asa de la hoja se apaga en el último 10 % del recorrido: acoplada no sirve de nada (13.4).
    static func handleOpacity(_ p: CGFloat) -> CGFloat { unit((1 - unit(p)) / 0.1) }
    /// Esquinas de la hoja: 30 pt hasta p = 0,82 y de ahí a 0.
    static func cornerRadius(_ p: CGFloat) -> CGFloat { 30 * (1 - unit((unit(p) - 0.82) / 0.18)) }
    /// El título pequeño («Banco · saldo») entra entre p = 0,7 y 1.
    static func miniTitle(_ p: CGFloat) -> CGFloat { unit((unit(p) - miniStart) / (1 - miniStart)) }
    /// La barra negra llega en cuanto la cabecera se ha ido (p 0,62–0,82), antes que el título pequeño.
    static func barOpacity(_ p: CGFloat) -> CGFloat { unit((unit(p) - headerGone) / 0.2) }

    /// Lo que se ven a la vez la cabecera y el título pequeño en `p` (0 = nunca los dos).
    static func overlap(_ p: CGFloat) -> CGFloat { min(headerOpacity(p), miniTitle(p)) }

    /// El mayor solape de las dos curvas en todo el recorrido (p de 0 a 1 en pasos de 0,005).
    static var maxOverlap: CGFloat { (0...200).map { overlap(CGFloat($0) / 200) }.max() ?? 0 }

    /// Al soltar a medio camino: dónde se asienta la hoja (lo desplazado), abajo (0) o acoplada (`dock`), la más cercana;
    /// `nil` si ya está en uno de los dos (o más allá: leyendo los movimientos, o tirando hacia abajo).
    static let settleTolerance: CGFloat = 2

    static func settleTarget(offset: CGFloat, dock: CGFloat) -> CGFloat? {
        // 2 pt de tolerancia: el aterrizaje de `scrollTo(id:)` puede quedar a una fracción de punto del borde exacto y
        // eso no debe pedir otro asentamiento (nota diferida 2 de la re-revisión).
        guard offset.isFinite, dock > 1, offset > settleTolerance, offset < dock - settleTolerance else { return nil }
        return offset < dock / 2 ? 0 : dock
    }
}

/// La pantalla de un banco: una hoja que sube sobre una cabecera oscura (momento 5 de los vídeos del dueño).
/// Al desplazar, la cabecera se queda atrás (paralaje), se encoge y se apaga; las esquinas de la hoja se cuadran al
/// llegar arriba y en la barra aparece el título pequeño «Banco · saldo» sobre una barra negra. Al entrar, la cabecera
/// sube 12 pt y la hoja llega desde 260 pt más abajo. Solo se animan desplazamiento, escala, opacidad y la forma de
/// la hoja; nada de desenfoque. Con Reducir movimiento la cabecera no se mueve ni se encoge: solo se apaga.
///
/// `hidden` (el ojo) viene de `AppPreferences`: el saldo del título pequeño es una máscara, nunca cifras tapadas.
/// `headerShown = false` deja la cabecera invisible (la tarjeta que vuela desde Inicio aún no ha aterrizado).
struct BankHeaderSheet<Header: View, Sheet: View>: View {
    let scroll: BankHeaderScroll
    let title: String
    let balanceCents: Int?
    let hidden: Bool
    var headerShown = true
    @ViewBuilder let header: Header
    @ViewBuilder let sheet: Sheet

    @Environment(\.motion) private var motion
    @State private var entered = false
    @State private var position = ScrollPosition(edge: .top)
    /// El desplazamiento está quieto (ni dedo ni inercia).
    @State private var scrollIdle = true
    /// La hoja ha subido: la barra de pestañas se esconde.
    @State private var tabBarHidden = false
    /// La hoja tapa la cabecera entera: lo que se mueve en ella (el arco de los pasos) se para.
    @State private var headerCovered = false

    private static var sheetID: String { "bank-sheet" }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                BankHeaderLayer(scroll: scroll, shown: headerShown, entered: entered) { header }
                    // Lo que sube por encima del borde de arriba de la zona visible no se ve, con un borde suave
                    // debajo: un trozo del fondo pintado encima de la cabecera (antes, una máscara rehecha en cada
                    // fotograma).
                    .overlay(alignment: .top) { BankHeaderTopCover(scroll: scroll) }
                    .environment(\.stepsCovered, headerCovered)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { scroll.dock = max(1, $0) }
                BankSheetLayer(scroll: scroll, entered: entered) { sheet }
                    .id(Self.sheetID)
            }
            .scrollTargetLayout()
        }
        .scrollIndicators(.hidden)
        .scrollPosition($position)
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, new in
            scroll.offset = new
            // Solo cambia al cruzar el umbral: no se redibuja la pantalla en cada paso del dedo.
            let hide = BankHeaderMath.hidesTabBar(scroll.progress, hiddenNow: tabBarHidden)
            if hide != tabBarHidden { tabBarHidden = hide }
            let covered = scroll.progress > 0.95
            if covered != headerCovered { headerCovered = covered }
        }
        .onScrollGeometryChange(for: CGFloat.self) { $0.containerSize.height - $0.contentInsets.top - $0.contentInsets.bottom } action: { _, new in
            scroll.viewport = max(0, new)
        }
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentInsets.top } action: { _, new in
            scroll.topInset = max(0, new)
        }
        .accessibilityIdentifier("bank-screen-scroll")
        // Al soltar a medio camino, la hoja nunca se queda entre medias: se asienta abajo o acoplada.
        .onScrollPhaseChange { _, new in
            scrollIdle = new == .idle
            if new == .idle { settle() }
        }
        // Si la cabecera cambia de alto con la hoja parada (pasos → «conectado»), la hoja puede quedar entre medias sin
        // que el desplazamiento cambie de fase: se asienta también entonces (nota diferida 3).
        .onChange(of: scroll.dock) { _, dock in
            #if DEBUG
            // `-MiBancoDemoSheetAt <fracción>` (solo para comparar el aspecto): la hoja parada en ese punto del recorrido.
            if let at = DemoMode.sheetAt {
                position.scrollTo(y: at * dock)
                return
            }
            #endif
            if scrollIdle { settle() }
        }
        .background { BankHeaderBackdrop() }
        .overlay(alignment: .top) {
            BankHeaderBar(scroll: scroll, title: title, balanceCents: balanceCents, hidden: hidden, reduce: motion.reduce,
                          fade: motion.fade)
            #if DEBUG
            if DemoMode.exposesDockProbe {
                BankDockProbe(scroll: scroll)
            }
            #endif
        }
        // El título del sistema no se dibuja (el banco ya está en la cabecera y, acoplada la hoja, en el título pequeño):
        // en su sitio va una pieza vacía. El nombre de la pantalla sigue siendo el del banco para VoiceOver y la pila.
        .toolbar {
            ToolbarItem(placement: .principal) {
                Color.clear
                    .frame(width: 1, height: 1)
                    .accessibilityHidden(true)
            }
        }
        .toolbarBackground(.hidden, for: .navigationBar)
        // Con la hoja subida, sin barra de pestañas: encogida al desplazar quedaba un botón redondo con el engranaje
        // flotando sobre la lista (ojo de diseño 13.1). Con la hoja abajo la barra sigue ahí (y se puede cambiar de
        // pestaña como siempre).
        .toolbarVisibility(tabBarHidden ? .hidden : .automatic, for: .tabBar)
        .environment(scroll)
        .onChange(of: scroll.dockRequests) { _, _ in
            // Hasta el borde de arriba de la hoja, mida lo que mida la cabecera en ese momento.
            withAnimation(motion.animation(.sheet)) { position.scrollTo(id: Self.sheetID, anchor: .top) }
        }
        .onAppear {
            guard !entered else { return }
            // La hoja llega desde abajo con un muelle de 0,55 s que se pasa un poco; con Reducir movimiento, un fundido.
            let spring = Animation.spring(response: motion.seconds(0.55),
                                          dampingFraction: max(0.5, 1 - 0.16 * motion.level.bounceScale))
            withAnimation(motion.reduce ? motion.fade : spring) { entered = true }
        }
    }

    /// La hoja quedó parada entre abajo y acoplada: va a la más cercana con el muelle de la hoja del kit. Con Reducir
    /// movimiento no viaja: salta a su sitio y la cabecera, la barra y el título pequeño se funden (ver sus `fade`).
    private func settle() {
        #if DEBUG
        if DemoMode.sheetAt != nil { return }
        #endif
        guard let target = BankHeaderMath.settleTarget(offset: scroll.offset, dock: scroll.dock) else { return }
        let move = {
            if target > 0 {
                position.scrollTo(id: Self.sheetID, anchor: .top)
            } else {
                position.scrollTo(edge: .top)
            }
        }
        if motion.reduce {
            var jump = Transaction()
            jump.disablesAnimations = true
            withTransaction(jump, move)
        } else {
            withAnimation(motion.animation(.sheet), move)
        }
    }
}

/// La cabecera: va dentro del desplazamiento (sus botones se tocan) y compensa lo desplazado para quedarse atrás.
private struct BankHeaderLayer<Content: View>: View {
    let scroll: BankHeaderScroll
    let shown: Bool
    let entered: Bool
    @ViewBuilder let content: Content

    @Environment(\.motion) private var motion

    var body: some View {
        let p = scroll.progress
        let y = max(0, scroll.offset)
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            // La cabecera se mueve como una sola pieza: las entradas de sus partes (cada una con su muelle) no se
            // mezclan con el desplazamiento del conjunto.
            .geometryGroup()
            .scaleEffect(motion.reduce ? 1 : BankHeaderMath.headerScale(p, distanceScale: motion.level.distanceScale), anchor: .top)
            // Sube al 32 % de lo desplazado (paralaje); con Reducir movimiento se queda quieta bajo la hoja.
            .offset(y: motion.reduce ? y : 0.68 * y)
            // Con Reducir movimiento, cuando la hoja salta a su sitio al soltar, la cabecera se funde (no viaja).
            .animation(motion.reduce ? motion.fade : nil) { $0.opacity(BankHeaderMath.headerOpacity(p)) }
            .opacity(entered && shown ? 1 : 0)
            .offset(y: entered ? 0 : motion.distance(12))
            // Tapada por la hoja ya no se toca ni se lee.
            .allowsHitTesting(p < 0.5 && shown)
            .accessibilityHidden(p > 0.6 || !shown)
    }
}

/// La hoja: fondo #141416 con las esquinas de arriba redondeadas, un filo de luz y sombra hacia la cabecera.
private struct BankSheetLayer<Content: View>: View {
    let scroll: BankHeaderScroll
    let entered: Bool
    @ViewBuilder let content: Content

    @Environment(\.motion) private var motion

    var body: some View {
        content
            // Al menos el alto de la pantalla: acoplada, tapa la cabecera entera.
            .frame(maxWidth: .infinity, minHeight: scroll.viewport, alignment: .top)
            .background { BankSheetBackground(scroll: scroll) }
            // La hoja sube como una sola pieza: sin esto, cada fila (que entra con su propio muelle y su retraso) se
            // quedaba atrás o se adelantaba a la hoja mientras esta llegaba.
            .geometryGroup()
            .offset(y: entered ? 0 : motion.distance(260))
            .opacity(entered || !motion.reduce ? 1 : 0)
    }
}

private struct BankSheetBackground: View {
    let scroll: BankHeaderScroll

    /// La hoja con su sombra PINTADA (`BankSheetShadow`): una banda fija con el degradado de la sombra, sin difuminar
    /// nada en cada fotograma (antes, `.shadow(radius: 20)` sobre una forma cuyas esquinas cambian al subir; misma
    /// imagen en tres puntos del recorrido, en claro y oscuro: run 47158303876).
    var body: some View {
        let radius = BankHeaderMath.cornerRadius(scroll.progress)
        let shape = UnevenRoundedRectangle(topLeadingRadius: radius, topTrailingRadius: radius, style: .continuous)
        return shape
            .fill(Theme.grouped)
            .overlay {
                shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.20), .white.opacity(0)], startPoint: .top, endPoint: .init(x: 0.5, y: 0.06)), lineWidth: 1)
            }
            .background(alignment: .top) {
                BankSheetShadow()
                    .offset(y: -BankSheetShadow.above)
            }
            // Sigue por debajo del final del contenido: bajo la barra de pestañas se ve hoja, no el fondo.
            .padding(.bottom, -600)
            .accessibilityHidden(true)
    }
}

/// La sombra de la hoja, pintada: la de antes (negro al 60 %, difuminado de 20 pt, 10 pt hacia arriba) calculada una vez
/// como una banda fija encima del borde de arriba de la hoja (y debajo de ella, donde solo se ve en las esquinas
/// redondeadas). Se desvanece también hacia los lados, como la de antes en los bordes de la pantalla.
/// Tirones 2, ronda 2: una imagen pintada una vez en la CPU por escala (`BankSheetShadowImage`), que se estira por el
/// centro (los lados, `edge` puntos, no se estiran: la sombra solo cambia ahí a lo ancho). Como `Canvas`, cada pantalla
/// del banco nueva volvía a pintarla en su capa al abrirse (dos degradados a pantalla completa, ~20 ms en el hueco de
/// abrir el banco: `argb32_shade_axial` en las pilas de 47339233863); pintada por ancho, la de la hoja a medio abrir
/// (179 pt) aún se pintaba al abrirse (47366916497). Ahora la pinta la construcción en reposo y al abrir solo se pone.
struct BankSheetShadow: View {
    /// Lo que la banda sube por encima del borde de la hoja y lo que baja por debajo (tapado por la hoja salvo en las
    /// esquinas).
    static let above: CGFloat = 70
    static let below: CGFloat = 32
    /// Negro de la sombra, lo que se desplaza hacia arriba y su difuminado (desviación de la campana, en puntos).
    static let opacity = 0.6
    static let lift: CGFloat = 10
    /// Ajustada contra la sombra de antes (`.shadow(radius: 20)`), con la hoja en 0, 0,5 y 0,9 del recorrido: la que
    /// menos cambia (runs 47155026458 y 47158303876).
    static let sigma: CGFloat = 20
    /// A los lados, lo que la sombra tarda en llegar a la de en medio (3 σ).
    static let edge: CGFloat = 3 * sigma

    @Environment(\.displayScale) private var scale

    /// Lo que cubre la forma difuminada en `d` puntos más allá de su borde (positivo = fuera): 1 − Φ(d / σ).
    static func coverage(_ d: CGFloat) -> Double {
        0.5 * erfc(Double(d / sigma) / 2.0.squareRoot())
    }

    /// De arriba abajo: la sombra crece hasta el borde de la hoja (que está en `above`).
    static func verticalStops(height: CGFloat) -> [Gradient.Stop] {
        let rows = 24
        return (0...rows).map { i -> Gradient.Stop in
            let y = CGFloat(i) / CGFloat(rows) * height
            let outside = (above - lift) - y
            return .init(color: .black.opacity(opacity * coverage(outside)), location: CGFloat(i) / CGFloat(rows))
        }
    }

    /// A los lados, la hoja acaba en el borde de la pantalla: la sombra de antes ahí era la mitad.
    static func horizontalStops(width: CGFloat) -> [Gradient.Stop] {
        let cols = 12
        return (0...cols).map { i -> Gradient.Stop in
            let x = CGFloat(i) / CGFloat(cols) * edge
            return .init(color: .black.opacity(1 - coverage(x)), location: x / max(width, 1))
        } + (0...cols).reversed().map { i -> Gradient.Stop in
            let x = CGFloat(i) / CGFloat(cols) * edge
            return .init(color: .black.opacity(1 - coverage(x)), location: 1 - x / max(width, 1))
        }
    }

    var body: some View {
        content
            .frame(height: Self.above + Self.below)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    @ViewBuilder private var content: some View {
        #if DEBUG
        if DemoMode.shadowCanvas {
            canvas
        } else {
            bitmap
        }
        #else
        bitmap
        #endif
    }

    @ViewBuilder private var bitmap: some View {
        if let image = BankSheetShadowImage.image(scale: scale) {
            Image(uiImage: image)
                .resizable(capInsets: EdgeInsets(top: 0, leading: Self.edge, bottom: 0, trailing: Self.edge),
                           resizingMode: .stretch)
        } else {
            Color.clear
        }
    }

    #if DEBUG
    /// Solo DEBUG (`-MiBancoDemoShadowCanvas`, para comparar el aspecto): la sombra de antes, un `Canvas`.
    private var canvas: some View {
        Canvas { context, size in
            let rect = CGRect(origin: .zero, size: size)
            context.drawLayer { layer in
                layer.fill(Path(rect), with: .linearGradient(Gradient(stops: Self.verticalStops(height: size.height)),
                                                             startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
                layer.blendMode = .destinationIn
                layer.fill(Path(rect), with: .linearGradient(Gradient(stops: Self.horizontalStops(width: size.width)),
                                                             startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0)))
            }
        }
    }
    #endif
}

/// La sombra de la hoja como imagen: el degradado de arriba abajo y, encima con `destinationIn`, el de los lados, pintada
/// a un ancho fijo (los dos lados y 2 pt de centro, que se estira). Se guarda por escala.
@MainActor private enum BankSheetShadowImage {
    /// El ancho al que se pinta: los dos lados y un centro que se estira.
    static let width: CGFloat = 2 * BankSheetShadow.edge + 2

    private static var cache: [CGFloat: UIImage] = [:]
    #if DEBUG
    /// Para el recorrido: para qué escala la dejó pintada la construcción en reposo («-»: no la pintó).
    private static var preparedFor = "-"
    #endif

    static func image(scale: CGFloat) -> UIImage? {
        guard scale > 0 else { return nil }
        if let image = cache[scale] { return image }
        #if DEBUG
        PerfProbe.shared.journeyMark("pintaSombra\(Int(scale))de\(preparedFor)")
        #endif
        let height = BankSheetShadow.above + BankSheetShadow.below
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        func gradient(_ stops: [Gradient.Stop]) -> CGGradient? {
            CGGradient(colorsSpace: space, colors: stops.map { UIColor($0.color).cgColor } as CFArray,
                       locations: stops.map { CGFloat($0.location) })
        }
        guard let vertical = gradient(BankSheetShadow.verticalStops(height: height)),
              let horizontal = gradient(BankSheetShadow.horizontalStops(width: width)) else { return nil }
        let image = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { context in
            let cg = context.cgContext
            let pad: CGGradientDrawingOptions = [.drawsBeforeStartLocation, .drawsAfterEndLocation]
            cg.drawLinearGradient(vertical, start: .zero, end: CGPoint(x: 0, y: height), options: pad)
            cg.setBlendMode(.destinationIn)
            cg.drawLinearGradient(horizontal, start: .zero, end: CGPoint(x: width, y: 0), options: pad)
        }
        cache[scale] = image
        return image
    }

    /// Tirones 2, ronda 2: la deja pintada para la escala de la ventana desde la construcción en reposo (`IdleWarmup`,
    /// trozo `banco`): al abrir el banco ya solo se pone.
    static func prepareForWindow() {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first,
              let window = scene.windows.first(where: \.isKeyWindow) ?? scene.windows.first else { return }
        #if DEBUG
        preparedFor = "\(Int(window.traitCollection.displayScale))"
        #endif
        _ = image(scale: window.traitCollection.displayScale)
    }
}

extension BankSheetShadow {
    /// Tirones 2, ronda 2: ver `BankSheetShadowImage.prepareForWindow`.
    @MainActor static func prepareForWindow() { BankSheetShadowImage.prepareForWindow() }
}

/// Encima de la cabecera, fijo arriba de la zona visible: un trozo del mismo fondo (`BankHeaderBackdrop`) que tapa lo que
/// de la cabecera sube por detrás de la barra y, debajo del borde, un fundido de hasta 24 pt (nunca un corte a cuchillo
/// bajo la flecha de volver, 13.2). Hace lo mismo que la máscara de antes sin rehacer ninguna máscara en cada fotograma:
/// el fondo y el fundido se pintan una vez; al desplazar solo se mueven y el fundido se estira (de 0 a 24 pt en los
/// primeros 12 pt desplazados, como antes).
private struct BankHeaderTopCover: View {
    let scroll: BankHeaderScroll

    var body: some View {
        let inset = scroll.topInset
        let fade = min(24, 2 * max(0, scroll.offset)) / 24
        VStack(spacing: 0) {
            BankHeaderBackdrop.gradient
                .frame(height: inset)
            BankHeaderFade(inset: inset, visible: fade > 0)
                .frame(height: 24)
                .scaleEffect(x: 1, y: max(fade, 0.0001), anchor: .top)
                .opacity(fade > 0 ? 1 : 0)
        }
        // Arriba del todo de la pantalla, aunque la cabecera se desplace: lo desplazado menos lo que tapan las barras.
        .offset(y: scroll.offset - inset)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// El fundido de 24 pt bajo el borde de arriba de la zona visible: el fondo, de opaco a transparente. Una imagen pintada
/// una vez (solo depende del ancho y de dónde está el borde).
private struct BankHeaderFade: View {
    let inset: CGFloat
    /// Se ve (la hoja se ha desplazado). Tirones 2, ronda 2: mientras no se ve (opacidad 0, al abrir el banco) no se
    /// pinta; se pinta la primera vez que se ve, al subir la hoja (antes, dos veces en el hueco de abrir el banco: con el
    /// borde aún en 0 y con el de verdad).
    let visible: Bool

    @Environment(\.displayScale) private var scale
    @State private var width: CGFloat = 0

    var body: some View {
        bitmap
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    /// Una imagen pintada una vez en la CPU (por ancho): al subir la hoja solo se dibuja una imagen, sin preparar ningún
    /// estado de render nuevo. Pintado en la GPU (un `Canvas` con una capa y un modo de mezcla), su primer dibujo, en el
    /// primer fotograma del arrastre, costaba ~200 ms la primera vez (runs 47158296332, 47183686372: 250–267 ms; con la
    /// imagen, 60 ms en 47195867880). Mismo aspecto que el `Canvas` de antes: 0 píxeles cambian en 0 / 0,5 / 0,9 del
    /// recorrido, claro y oscuro (47195873547, diferencia mayor 3 de 255).
    @ViewBuilder private var bitmap: some View {
        if let image = visible ? BankHeaderFadeImage.image(width: width, inset: inset, scale: scale)
            : BankHeaderFadeImage.cached(width: width, inset: inset, scale: scale) {
            Image(uiImage: image)
                .resizable()
        } else {
            Color.clear
        }
    }
}

/// El fundido como imagen: el degradado radial del fondo (centro arriba del todo de la pantalla, `inset` por encima de la
/// imagen) con una rampa de opacidad de 1 arriba a 0 abajo. Se guarda por ancho, borde y escala.
@MainActor private enum BankHeaderFadeImage {
    private struct Key: Hashable {
        let width: CGFloat
        let inset: CGFloat
        let scale: CGFloat
    }

    private static var cache: [Key: UIImage] = [:]
    static let height: CGFloat = 24

    /// La ya pintada, si la hay (sin pintar nada).
    static func cached(width: CGFloat, inset: CGFloat, scale: CGFloat) -> UIImage? {
        cache[Key(width: width, inset: inset, scale: scale)]
    }

    static func image(width: CGFloat, inset: CGFloat, scale: CGFloat) -> UIImage? {
        guard width > 0, scale > 0 else { return nil }
        let key = Key(width: width, inset: inset, scale: scale)
        if let image = cache[key] { return image }
        #if DEBUG
        // Tirones 2, ronda 2: se pinta dentro de un recorrido (lo montado en reposo no lo dejó pintado con este borde).
        PerfProbe.shared.journeyMark("pintaFundido\(Int(inset))")
        #endif
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let stops = BankHeaderBackdrop.colors.stops
        let colors = stops.map { UIColor($0.color).cgColor } as CFArray
        let locations = stops.map { CGFloat($0.location) }
        let ramp = [UIColor.black.cgColor, UIColor.black.withAlphaComponent(0).cgColor] as CFArray
        guard let radial = CGGradient(colorsSpace: space, colors: colors, locations: locations),
              let fade = CGGradient(colorsSpace: space, colors: ramp, locations: [0, 1]) else { return nil }
        let image = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { context in
            let cg = context.cgContext
            let center = CGPoint(x: width / 2, y: -inset)
            cg.drawRadialGradient(radial, startCenter: center, startRadius: 0, endCenter: center,
                                  endRadius: BankHeaderBackdrop.endRadius,
                                  options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            // Le quita opacidad hacia abajo: lo pintado se queda con la de la rampa.
            cg.setBlendMode(.destinationIn)
            cg.drawLinearGradient(fade, start: .zero, end: CGPoint(x: 0, y: height), options: [])
        }
        cache[key] = image
        return image
    }
}

/// El fondo oscuro detrás de la cabecera: un resplandor gris muy tenue arriba que se funde en negro.
private struct BankHeaderBackdrop: View {
    static let colors = Gradient(colors: [Color(hex: "#1E1F22"), Color(hex: "#0A0A0B"), .black])
    static let endRadius: CGFloat = 440
    static var gradient: RadialGradient {
        RadialGradient(gradient: colors, center: .top, startRadius: 0, endRadius: endRadius)
    }

    var body: some View {
        Self.gradient
            .ignoresSafeArea()
            .accessibilityHidden(true)
    }
}

/// Lo que llega a la barra de navegación cuando la hoja sube: una barra negra (el saldo grande ya no se ve debajo) y,
/// centrado en ella, el título pequeño. Va dibujado en la zona de la barra del sistema (que aquí es transparente), justo
/// encima del contenido; no recibe toques (los botones de la barra siguen siendo los del sistema).
private struct BankHeaderBar: View {
    let scroll: BankHeaderScroll
    let title: String
    let balanceCents: Int?
    let hidden: Bool
    let reduce: Bool
    /// El fundido del kit: con Reducir movimiento, la barra y el título pequeño se funden cuando la hoja salta a su sitio.
    let fade: Animation

    var body: some View {
        GeometryReader { geo in
            let inset = geo.safeAreaInsets.top
            let p = scroll.progress
            ZStack(alignment: .bottom) {
                Color.black
                    .overlay(alignment: .bottom) { Rectangle().fill(.white.opacity(0.08)).frame(height: 0.5) }
                    .animation(reduce ? fade : nil) { $0.opacity(BankHeaderMath.barOpacity(p)) }
                    .accessibilityHidden(true)
                BankMiniTitle(scroll: scroll, title: title, balanceCents: balanceCents, hidden: hidden, reduce: reduce)
                    .frame(height: 44)
                    // Sitio para el botón de volver a la izquierda (y lo mismo a la derecha, para quedar centrado).
                    .padding(.horizontal, 76)
                    // Con Reducir movimiento (sin recorrido), su llegada y su ida también son un fundido.
                    .animation(reduce ? fade : nil, value: BankHeaderMath.miniTitle(p))
            }
            .frame(width: geo.size.width, height: inset)
            .offset(y: -inset)
        }
        .allowsHitTesting(false)
    }
}

/// «Revolut · 340,20 €» en la barra, cuando la hoja ya ha tapado el saldo grande. Con el ojo cerrado, la máscara.
private struct BankMiniTitle: View {
    let scroll: BankHeaderScroll
    let title: String
    let balanceCents: Int?
    let hidden: Bool
    let reduce: Bool

    var body: some View {
        let m = BankHeaderMath.miniTitle(scroll.progress)
        // Con la hoja abajo el título NO se monta: así no existe para nadie (un elemento suelto con opacidad 0 o marcado
        // como oculto sigue apareciendo en las pruebas de toque). Solo se monta mientras se ve.
        if m > 0.01 {
            VStack(spacing: 1) {
                Text(title)
                    .titan(.option)
                    .fontWeight(.semibold)
                    .foregroundStyle(Theme.label)
                    .lineLimit(1)
                if let balanceCents {
                    Text(hidden ? maskedEUR(balanceCents, sign: false) : formatEUR(balanceCents).replacingOccurrences(of: "-", with: "\u{2212}"))
                        // Un punto más (13 pt): se lee de un vistazo (ojo de diseño 13.4).
                        .titan(.meta)
                        .foregroundStyle(Theme.label2)
                        .lineLimit(1)
                        .contentTransition(.identity)
                        .privacySensitive()
                        .accessibilityLabel(hidden ? "importe oculto" : formatEUR(balanceCents))
                }
            }
            // La barra es una guía de orientación: con letra enorme se queda en un tamaño que cabe en ella.
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(balanceCents.map { "\(title), \(spokenAmount($0, hidden: hidden))" } ?? title)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("bank-mini-title")
            .opacity(m)
            .offset(y: reduce ? 0 : (1 - m) * 8)
            .transition(.opacity)
        }
    }
}

#if DEBUG
/// Solo en la demo con `-MiBancoDemoDockProbe`: un elemento invisible que dice lo acoplada que está la hoja (`p`), la
/// opacidad con la que se dibuja la cabecera (el saldo grande) y la del título pequeño, el mayor solape de las dos visto
/// en cada cambio de lo desplazado y el mayor solape de las curvas en todo el recorrido. Así una prueba puede fallar si
/// se ven dos saldos a la vez o si la hoja se queda a medio camino.
private struct BankDockProbe: View {
    let scroll: BankHeaderScroll
    @State private var seen: CGFloat = 0

    var body: some View {
        let p = scroll.progress
        let text = String(format: "p=%.3f;cabecera=%.3f;titulo=%.3f;solape=%.3f;curvas=%.3f",
                          Double(p), Double(BankHeaderMath.headerOpacity(p)), Double(BankHeaderMath.miniTitle(p)),
                          Double(seen), Double(BankHeaderMath.maxOverlap))
        Color.clear
            .frame(width: 1, height: 1)
            .accessibilityElement()
            .accessibilityLabel("Sonda de la hoja")
            .accessibilityValue(text)
            .accessibilityIdentifier("bank-dock-probe")
            .allowsHitTesting(false)
            .onChange(of: p, initial: true) { _, new in
                seen = max(seen, BankHeaderMath.overlap(new))
            }
    }
}
#endif

/// Se apaga con la cabecera, más deprisa que ella: para las acciones rápidas (1 − 1,7·p).
private struct FadesWithBankHeader: ViewModifier {
    @Environment(BankHeaderScroll.self) private var scroll: BankHeaderScroll?

    func body(content: Content) -> some View {
        let p = scroll?.progress ?? 0
        content
            .opacity(BankHeaderMath.actionsOpacity(p))
            .allowsHitTesting(BankHeaderMath.actionsTouchable(p))
    }
}

/// El asa de la hoja: se apaga al acoplarse.
private struct FadesNearDock: ViewModifier {
    @Environment(BankHeaderScroll.self) private var scroll: BankHeaderScroll?

    func body(content: Content) -> some View {
        content.opacity(BankHeaderMath.handleOpacity(scroll?.progress ?? 0))
    }
}

extension View {
    /// Dentro de la cabecera de `BankHeaderSheet`: esta pieza se apaga antes que el resto al subir la hoja.
    func fadesWithBankHeader() -> some View { modifier(FadesWithBankHeader()) }
    /// Dentro de la hoja de `BankHeaderSheet`: se apaga en el último 10 % del recorrido (el asa).
    func fadesNearDock() -> some View { modifier(FadesNearDock()) }
}

#if DEBUG
extension DemoMode {
    /// `-MiBancoDemoShadowCanvas`: la sombra de la hoja del banco pintada como antes, un `Canvas` (para comparar el
    /// aspecto).
    static var shadowCanvas: Bool { isActive && arguments.contains("-MiBancoDemoShadowCanvas") }
    /// `-MiBancoDemoSheetAt <fracción>`: la hoja parada en esa fracción del recorrido (0 abajo, 1 acoplada).
    static var sheetAt: CGFloat? {
        guard isActive, let i = arguments.firstIndex(of: "-MiBancoDemoSheetAt"), i + 1 < arguments.count,
              let v = Double(arguments[i + 1]) else { return nil }
        return CGFloat(v)
    }
}
#endif
