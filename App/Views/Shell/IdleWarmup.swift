import MiBancoCore
import QuartzCore
import SwiftUI
#if DEBUG
import Synchronization
#endif
import UIKit
import UIKit.UIGestureRecognizerSubclass

// Tirones 2, ronda 2: construir antes, en reposo.
//
// La primera vez que se abre la pantalla de un banco, la pestaña Gasto o se guarda un presupuesto, SwiftUI y UIKit
// construyen por primera vez en el proceso esos tipos de vista (conformidades, enlace perezoso, el primer estado de
// render): 200–400 ms del hilo principal en el toque. Ese coste se paga antes, en trozos, cuando la app está quieta.
//
// - Cada trozo monta UNA pieza en su propio fotograma y la quita en el siguiente: nada se queda montado.
// - Solo con la carcasa quieta (sin bloqueo ni su fundido, sin arranque, sin tapa), la entrada de Inicio terminada, sin
//   dedos en la pantalla, sin lista moviéndose, sin transición propia en curso (vuelo de tarjeta, hoja, entrada de
//   pestaña) y con NADA moviéndose en la pantalla desde hace 0,5 s: ni la inclinación de la tarjeta, ni una cifra que
//   rueda, ni otra animación (`ScreenMotion`). Si el iPhone nunca está quieto, los trozos no corren: se paga al tocar.
//   Un toque aplaza los trozos que faltan; siguen cuando vuelve la calma (`IdleWarmPolicy`, Core).
// - Lo montado es INERTE e invisible: va DEBAJO de las pestañas y tapado por un fondo opaco, no recibe toques, no existe
//   para la accesibilidad (ni para VoiceOver ni para las pruebas: ningún identificador duplicado) y no tiene efectos:
//   sin vuelo de tarjeta, sin marcos que apuntar, sin hoja que abrir, sin barras que avisen, sin logos que pedir
//   (`\.warmMount`). El ojo y los textos son los de siempre: con el ojo cerrado, máscaras.

extension EnvironmentValues {
    /// La pieza está montada por la construcción adelantada: sin efectos (ni logos que pedir, ni demo, ni conector).
    @Entry var warmMount = false
    /// La carcasa está quieta: sin bloqueo, sin su fundido, sin arranque ni marca que vuela, sin tapa, escena activa.
    @Entry var shellSettled = false
    /// Montada por adelantado, la pantalla de un banco: entera o solo una de sus dos partes (siempre entera de verdad).
    @Entry var warmBankPart = WarmBankPart.whole
    /// Montado por adelantado, Gasto: entero o solo su mitad de arriba (mes, total, frases, gráfico) o la de abajo.
    @Entry var warmSpendingPart = WarmSpendingPart.whole
}

enum WarmBankPart: Sendable { case whole, header, sheet }
enum WarmSpendingPart: Sendable { case whole, top, bottom }

@MainActor @Observable final class IdleWarmup {
    static let shared = IdleWarmup()

    /// Las piezas, en orden: primero el banco (el vuelo de la tarjeta es la primera queja), luego Gasto y lo que aparece
    /// al guardar un presupuesto. Las piezas sueltas van antes que la pantalla entera: así ningún trozo es largo.
    enum Piece: String, CaseIterable, Hashable, Sendable {
        case pilaUIKit, pila, titulo, navegacion, bancoPiezas, bancoCabecera, bancoHoja, bancoPila, banco, grafico,
             gastoArriba, gastoAbajo, gasto, campo, presupuesto, moverDinero
    }

    /// Lo montado ahora (fuera de la vista). Lo dibuja `IdleWarmupHost`.
    private(set) var mounted: [Piece] = []
    /// El contenedor aparte de lo montado (`WarmIsolated`): se pone con el primer trozo y se quita al acabar (vacío entre
    /// trozos: crear su controlador en cada trozo costaba ~15–20 ms más por trozo).
    private(set) var containerUp = false
    /// Fluidez pro (punto 1): se enciende en reposo en el trozo `.pila` para montar una sola vez la `NavigationStack`
    /// persistente de la capa del banco sobre Inicio (inerte y oculta hasta que el dueño abre un banco).
    private(set) var bankLayerReady = false

    @ObservationIgnored private var sequence = IdleWarmSequence(Piece.allCases)
    @ObservationIgnored private var link: CADisplayLink?
    @ObservationIgnored private var watcher: IdleWarmTouchWatcher?
    @ObservationIgnored private var armed = false
    @ObservationIgnored private var scrollCheckSkip = 0
    /// Lo que contaba `ScreenMotion` en el fotograma anterior y cuándo cambió por última vez cada contador.
    @ObservationIgnored private var motionSeen: [ScreenMotion.Kind: Int] = [:]
    @ObservationIgnored private var motionAt: [ScreenMotion.Kind: CFTimeInterval] = [:]

    // Lo que cuenta el anfitrión (`IdleWarmupHost`), leído en cada fotograma.
    @ObservationIgnored var shellSettled = false
    @ObservationIgnored var sheetOpen = false
    @ObservationIgnored var transitionUntil: CFTimeInterval = 0
    @ObservationIgnored var homeEntranceOver: @MainActor () -> Bool = { false }
    @ObservationIgnored var cardFlying: @MainActor () -> Bool = { false }

    /// Trozos que faltan (también el montado ahora).
    var pendingCount: Int { sequence.pending.count + (sequence.mounted == nil ? 0 : 1) }

    /// Una transición propia empieza: hasta `seconds` después no corre ningún trozo.
    func transition(_ seconds: Double) {
        transitionUntil = max(transitionUntil, CACurrentMediaTime() + seconds)
    }

    /// Inicio ya se montó: empieza a mirar en cada fotograma si puede correr un trozo. Una sola vez por proceso.
    func arm() {
        guard !armed, !sequence.isFinished else { return }
        installWatcher()
        armed = true
        #if DEBUG
        debugBefore = debugInertnessNow()
        #endif
        let target = WarmFrameTarget { [weak self] link in self?.frame(link) }
        let link = CADisplayLink(target: target, selector: #selector(WarmFrameTarget.tick(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    /// El vigía de toques en la ventana de la app (una vez, solo mientras queden trozos pendientes).
    func installWatcher() {
        guard !sequence.isFinished, watcher == nil, let window = Self.appWindow() else { return }
        let watcher = IdleWarmTouchWatcher(target: nil, action: nil)
        watcher.cancelsTouchesInView = false
        watcher.delaysTouchesBegan = false
        watcher.delaysTouchesEnded = false
        watcher.delegate = watcher
        window.addGestureRecognizer(watcher)
        self.watcher = watcher
    }

    private func frame(_ link: CADisplayLink) {
        let now = link.timestamp
        #if DEBUG
        recordFrame(now)
        if DemoMode.holdsWarmup, sequence.mounted == nil, canRun(now) {
            // Solo para la prueba: todas las piezas montadas a la vez y quietas (incluida la capa persistente del banco,
            // M-1), para mirar que no se ven ni se tocan ni duplican identificadores.
            mounted = Piece.allCases
            containerUp = true
            bankLayerReady = true
            held = true
            stop()
            publishDebug()
            return
        }
        #endif
        // Lo que se movió en la pantalla. En el fotograma que monta o quita una pieza (y el libre de después) lo que
        // cuenta es lo de la propia pieza: se toma como base sin apuntarlo.
        let movedNow = noteScreenMotion(now, ownFrame: sequence.mounted != nil || justUnmounted)
        justUnmounted = false
        let can = sequence.mounted == nil && canRun(now)
        switch sequence.frame(canRun: can) {
        case .mount(let piece):
            mounted = [piece]
            containerUp = true
            // Fluidez pro (punto 1): monta en reposo la `NavigationStack` persistente de la capa del banco (una sola vez).
            if piece == .pila, !bankLayerReady { bankLayerReady = true }
            // I-4: la sombra de la hoja del banco se pinta aquí (en Release y DEBUG), en reposo, no al abrir el banco.
            if piece == .banco { BankSheetShadow.prepareForWindow() }
            #if DEBUG
            sliceStarted(piece, at: now)
            if movedNow { slicesWhileMoving += 1 }
            #else
            _ = movedNow
            #endif
        case .unmount:
            mounted = []
            justUnmounted = true
            #if DEBUG
            sliceMounted(at: now)
            #endif
            if !shellSettled { link.isPaused = true }
        case .wait:
            break
        case .finished:
            stop()
            containerUp = false
            #if DEBUG
            debugAfter = debugInertnessNow()
            publishDebug()
            #endif
        }
    }

    @ObservationIgnored private var justUnmounted = false
    @ObservationIgnored private var entranceOverAt: CFTimeInterval?

    /// Apunta cuándo se movió algo por última vez; devuelve si algo se movió desde el fotograma anterior.
    @discardableResult private func noteScreenMotion(_ now: CFTimeInterval, ownFrame: Bool) -> Bool {
        var moved = false
        for kind in [ScreenMotion.Kind.tilt, .roll, .animation] {
            let count = ScreenMotion.count(kind)
            if let seen = motionSeen[kind], seen != count {
                moved = true
                // M-1: lo montado por adelantado nunca lee `CMMotionManager`, así que `.tilt` siempre es del dueño.
                if !ownFrame || kind == .tilt { motionAt[kind] = now }
            }
            motionSeen[kind] = count
        }
        return moved
    }

    func setShellSettled(_ settled: Bool) {
        shellSettled = settled
        if settled {
            link?.isPaused = false
        } else if sequence.mounted == nil {
            link?.isPaused = true
        }
    }

    private func stop() {
        link?.invalidate()
        link = nil
        if let watcher {
            watcher.view?.removeGestureRecognizer(watcher)
            self.watcher = nil
        }
    }

    /// Lo de `IdleWarmPolicy`, con lo de ahora. Lo caro (recorrer las listas de la ventana) solo si todo lo demás deja.
    private func canRun(_ now: CFTimeInterval) -> Bool {
        let entranceOver = homeEntranceOver()
        // Cuándo terminó la entrada de Inicio que se ve (vuelve a empezar al desbloquear).
        if !entranceOver || !shellSettled { entranceOverAt = nil } else if entranceOverAt == nil { entranceOverAt = now }
        var inputs = IdleWarmInputs(
            shellSettled: shellSettled,
            homeEntranceOver: entranceOver,
            fingersDown: watcher?.fingers ?? 0,
            sinceLastTouch: watcher?.lastLift.map { CACurrentMediaTime() - $0 },
            cardFlying: cardFlying(),
            sheetOpen: sheetOpen,
            transitionLeft: max(0, transitionUntil - CACurrentMediaTime()),
            sinceTilt: motionAt[.tilt].map { now - $0 },
            sinceRoll: motionAt[.roll].map { now - $0 },
            sinceAnimation: motionAt[.animation].map { now - $0 },
            sinceHomeEntrance: entranceOverAt.map { now - $0 })
        guard IdleWarmPolicy.canRun(inputs) else {
            #if DEBUG
            noteWait(inputs)
            #endif
            return false
        }
        #if DEBUG
        if splitHolds { return false }
        #endif
        if scrollCheckSkip > 0 {
            scrollCheckSkip -= 1
            return false
        }
        inputs.scrolling = Self.appWindow().map(Self.scrolling(in:)) ?? false
        if inputs.scrolling { scrollCheckSkip = 6 }
        return IdleWarmPolicy.canRun(inputs)
    }

    private static func appWindow() -> UIWindow? {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        return windows.first(where: \.isKeyWindow) ?? windows.first
    }

    /// Alguna lista de la ventana se arrastra o sigue por inercia.
    private static func scrolling(in view: UIView) -> Bool {
        if let scroll = view as? UIScrollView, scroll.isTracking || scroll.isDragging || scroll.isDecelerating {
            return true
        }
        for sub in view.subviews where !sub.isHidden && sub.alpha > 0 {
            if scrolling(in: sub) { return true }
        }
        return false
    }

    // MARK: Solo DEBUG: lo que mide la prueba (`perf-warm`)

    #if DEBUG
    /// «hecho=…;sujeto=…;pendientes=…;cortes=pieza:montarMs/quitarMs,…;peorCorteMs=…;sumaMs=…;moviendo=…;antes=…;
    /// despues=…».
    private(set) var debugSummary = "hecho=0"
    @ObservationIgnored private var held = false
    /// Trozos que empezaron en un fotograma en el que algo de la pantalla se acababa de mover (regla 7: siempre 0).
    @ObservationIgnored private var slicesWhileMoving = 0
    @ObservationIgnored private var sliceAt: CFTimeInterval?
    @ObservationIgnored private var unmountAt: CFTimeInterval?
    @ObservationIgnored private var slicePiece: Piece?
    @ObservationIgnored private var slices: [(piece: Piece, mountMs: Double, unmountMs: Double?)] = []
    @ObservationIgnored private var debugBefore = "-"
    @ObservationIgnored private var debugAfter = "-"
    /// Lo que la prueba compara antes y después (lo pone `IdleWarmupHost` con el modelo).
    @ObservationIgnored var modelInertness: @MainActor () -> String = { "-" }
    /// Efectos que no pueden pasar por montar una pieza: refrescos de bancos, conexiones, reinicios del conector y
    /// peticiones de red (logos). Atómicos (M-6): `BankSync` corre en su propio actor y la lectura va en el principal.
    enum SideEffect: Sendable { case refresh, connect, reset, network }
    private nonisolated static let refreshesCount = Atomic<Int>(0)
    private nonisolated static let connectsCount = Atomic<Int>(0)
    private nonisolated static let resetsCount = Atomic<Int>(0)
    private nonisolated static let networkCount = Atomic<Int>(0)

    nonisolated static func noteSideEffect(_ effect: SideEffect) {
        switch effect {
        case .refresh: _ = refreshesCount.add(1, ordering: .relaxed)
        case .connect: _ = connectsCount.add(1, ordering: .relaxed)
        case .reset: _ = resetsCount.add(1, ordering: .relaxed)
        case .network: _ = networkCount.add(1, ordering: .relaxed)
        }
    }

    /// `-MiBancoDemoWarmSplit`: pasada la pieza dicha, se espera al toque número n (la prueba toca con trozos pendientes).
    private var splitHolds: Bool {
        guard let split = DemoMode.warmSplit, (watcher?.touches ?? 0) < split.touch else { return false }
        return split.after.map { sequence.done.contains($0) } ?? true
    }

    /// Fotogramas en los que un trozo esperaba (sin contar los libres entre trozos), ya terminada la entrada de Inicio y
    /// con la carcasa quieta, por lo que lo frenó; y fotogramas por segundo del enlace.
    @ObservationIgnored private var waits: [String: Int] = [:]
    @ObservationIgnored private var hz = 0

    private func noteWait(_ i: IdleWarmInputs) {
        // Lo que se deja Inicio en paz tras su entrada no es una espera por algo que se mueve: no se cuenta.
        guard i.shellSettled, i.homeEntranceOver,
              (i.sinceHomeEntrance ?? .infinity) >= IdleWarmPolicy.restAfterHomeEntrance else { return }
        let q = IdleWarmPolicy.quietAfterTouch
        let reason: String
        if i.fingersDown > 0 || (i.sinceLastTouch ?? q) < q { reason = "toque" }
        else if i.cardFlying || i.sheetOpen || i.transitionLeft > 0 { reason = "transicion" }
        else if (i.sinceTilt ?? q) < q { reason = "inclinacion" }
        else if (i.sinceRoll ?? q) < q { reason = "cifras" }
        else if (i.sinceAnimation ?? q) < q { reason = "animacion" }
        else { reason = "otro" }
        waits[reason, default: 0] += 1
    }

    private func sliceStarted(_ piece: Piece, at now: CFTimeInterval) {
        slicePiece = piece
        sliceAt = now
        PerfProbe.shared.noteWarmSlice(piece.rawValue)
    }

    private func sliceMounted(at now: CFTimeInterval) {
        guard let piece = slicePiece, let start = sliceAt else { return }
        slices.append((piece, (now - start) * 1_000, nil))
        sliceAt = nil
        unmountAt = now
    }

    private func recordFrame(_ now: CFTimeInterval) {
        if hz == 0, let link { hz = Int((1 / max(link.duration, 0.001)).rounded()) }
        // El fotograma siguiente a quitar una pieza: lo que costó quitarla.
        guard let start = unmountAt, sliceAt == nil, sequence.mounted == nil else { return }
        if !slices.isEmpty, slices[slices.count - 1].unmountMs == nil {
            slices[slices.count - 1].unmountMs = (now - start) * 1_000
        }
        unmountAt = nil
        // La prueba lee los trozos ya hechos mientras quedan otros pendientes (`-MiBancoDemoWarmSplit`).
        if DemoMode.measuresJourneys { publishDebug() }
    }

    private func publishDebug() {
        func r(_ v: Double) -> String { String(Int(v.rounded())) }
        let list = slices.map { "\($0.piece.rawValue):\(r($0.mountMs))/\($0.unmountMs.map(r) ?? "-")" }
        let worst = slices.map { max($0.mountMs, $0.unmountMs ?? 0) }.max() ?? 0
        debugSummary = [
            "hecho=\(sequence.isFinished ? 1 : 0)", "sujeto=\(held ? 1 : 0)", "pendientes=\(pendingCount)",
            "cortes=\(list.isEmpty ? "-" : list.joined(separator: ","))", "peorCorteMs=\(r(worst))",
            "sumaMs=\(r(slices.map { $0.mountMs + ($0.unmountMs ?? 0) }.reduce(0, +)))", "moviendo=\(slicesWhileMoving)",
            "esperas=\(waits.values.reduce(0, +))",
            "porque=\(waits.isEmpty ? "-" : waits.sorted { $0.key < $1.key }.map { "\($0.key):\($0.value)" }.joined(separator: ","))",
            "hz=\(hz)", "sombreadores=\(DemoShaderCache.removed)",
            "antes=\(debugBefore)", "despues=\(debugAfter)",
        ].joined(separator: ";")
    }

    private func debugInertnessNow() -> String {
        let refreshes = Self.refreshesCount.load(ordering: .relaxed)
        let connects = Self.connectsCount.load(ordering: .relaxed)
        let resets = Self.resetsCount.load(ordering: .relaxed)
        let network = Self.networkCount.load(ordering: .relaxed)
        return modelInertness() + "/refrescos=\(refreshes)/conexiones=\(connects)/reinicios=\(resets)/red=\(network)"
    }
    #endif
}

#if DEBUG
/// `-MiBancoDemoFreshShaders` (solo para medir el peor caso): al arrancar se borran las cachés de sombreadores de Metal
/// de la app, como en la primera apertura tras instalar. La caché sobrevive entre arranques: sin esto, lo que un arranque
/// anterior compiló ya no se compila y una prueba no ve el hueco. `removed`: cuántas carpetas se borraron.
enum DemoShaderCache {
    @MainActor static var removed = 0

    @MainActor static func clearIfAsked() {
        guard DemoMode.isActive, DemoMode.arguments.contains("-MiBancoDemoFreshShaders") else { return }
        var roots = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)
        roots.append(URL(fileURLWithPath: NSTemporaryDirectory()))
        // La caché del sistema para esta app (fuera de su contenedor): ahí guarda Metal lo compilado.
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        if confstr(_CS_DARWIN_USER_CACHE_DIR, &buffer, buffer.count) > 0 {
            roots.append(URL(fileURLWithPath: String(cString: buffer)))
        }
        var found: [URL] = []
        for root in roots {
            guard let all = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else { continue }
            for case let url as URL in all where url.lastPathComponent.lowercased().contains("metal") {
                found.append(url)
                all.skipDescendants()
            }
        }
        for url in found where (try? FileManager.default.removeItem(at: url)) != nil { removed += 1 }
    }
}

extension DemoMode {
    /// `-MiBancoDemoWarmSplit <pieza|-> <n>` (Tirones 2, ronda 2): la construcción adelantada corre hasta esa pieza
    /// incluida («-»: ninguna) y espera a que empiece el toque número n: así la prueba toca con trozos aún pendientes
    /// (los de esa pieza en adelante) y los ve correr después, en reposo.
    @MainActor static let warmSplit: (after: IdleWarmup.Piece?, touch: Int)? = {
        guard isActive, let i = arguments.firstIndex(of: "-MiBancoDemoWarmSplit"), i + 2 < arguments.count,
              let touch = Int(arguments[i + 2]) else { return nil }
        return (IdleWarmup.Piece(rawValue: arguments[i + 1]), touch)
    }()

    /// `-MiBancoDemoWarmHold`: todas las piezas montadas a la vez y quietas (para comprobar que no se ven, no se tocan y
    /// no duplican ningún identificador).
    static let holdsWarmup: Bool = isActive && arguments.contains("-MiBancoDemoWarmHold")
}

/// El elemento invisible con lo que midió la construcción adelantada (`perf-warm`).
struct PerfWarmElement: View {
    var body: some View {
        if DemoMode.measuresJourneys {
            Color.clear
                .frame(width: 1, height: 1)
                .accessibilityElement()
                .accessibilityIdentifier("perf-warm")
                .accessibilityValue(IdleWarmup.shared.debugSummary)
                .allowsHitTesting(false)
        }
    }
}
#endif

/// Ve los dedos en la ventana y nada más: nunca reconoce nada, nunca retrasa ni cancela toques y deja reconocer a la vez
/// a todos los demás. Cuenta los dedos puestos y cuándo se levantó el último.
final class IdleWarmTouchWatcher: UIGestureRecognizer, UIGestureRecognizerDelegate {
    private(set) var fingers = 0
    private(set) var lastLift: CFTimeInterval?
    /// Toques (secuencias) empezados desde que se puso.
    private(set) var touches = 0

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if fingers == 0 { self.touches += 1 }
        fingers += touches.count
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { lift(touches.count) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { lift(touches.count) }

    private func lift(_ count: Int) {
        fingers = max(0, fingers - count)
        lastLift = CACurrentMediaTime()
        if fingers == 0 { state = .failed }
    }

    /// Si otro reconocedor lo deja fuera a mitad de un toque, deja de ver los dedos: cuenta como levantado (si el dedo
    /// sigue arrastrando una lista, lo ve `IdleWarmup` en la propia lista).
    override func reset() {
        super.reset()
        if fingers > 0 {
            fingers = 0
            lastLift = CACurrentMediaTime()
        }
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}

/// El destino del `CADisplayLink` (lo retiene el propio enlace hasta `invalidate`).
private final class WarmFrameTarget: NSObject {
    let onFrame: @MainActor (CADisplayLink) -> Void
    init(_ onFrame: @escaping @MainActor (CADisplayLink) -> Void) { self.onFrame = onFrame }
    @MainActor @objc func tick(_ link: CADisplayLink) { onFrame(link) }
}

/// Va DEBAJO de las pestañas: monta lo que diga `IdleWarmup`, tapado por un fondo opaco, sin toques ni accesibilidad,
/// y le cuenta en cada cambio lo que sabe de la carcasa, la hoja, el vuelo y las entradas.
struct IdleWarmupHost: View {
    let model: LedgerModel
    let portfolio: PortfolioModel
    let accountBook: AccountBookModel
    /// I-3: contador real de cambios de pestaña de `RootView` (antes leía `tabEntrance.token`, que fuera de cada
    /// pestaña nunca cambiaba).
    let tabChanges: Int

    @Environment(\.shellSettled) private var shellSettled
    @Environment(\.shellReveal) private var reveal
    @Environment(\.singleSheetOpen) private var sheetOpen
    @Environment(\.cardFlight) private var flight
    @Environment(\.motion) private var motion
    /// Todo el entorno de aquí: lo de dentro va en su propio controlador (`WarmIsolated`) y no lo hereda solo.
    @Environment(\.self) private var environment

    var body: some View {
        let warm = IdleWarmup.shared
        ZStack {
            if warm.containerUp {
                ZStack {
                    WarmIsolated(content: AnyView(
                        ZStack {
                            ForEach(warm.mounted, id: \.self) { piece in
                                IdleWarmPiece(piece: piece, model: model, portfolio: portfolio, accountBook: accountBook)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                            }
                        }
                        .environment(\.self, environment)
                        .environment(\.warmMount, true)
                        .environment(\.cardFlight, nil)
                        .environment(\.detailAmountFrames, nil)
                        .environment(\.presentationGate, nil)
                        .environment(\.launchAnchor, nil)
                        .environment(\.tabEntrance, TabEntrance())
                        .environment(\.fillBarsOnScreen, false)
                        // Sin el botón de Nyx (la franja guarda su sitio): ni latido ni recuento que gastar.
                        .environment(\.showsNyxDock, false)
                        .warmInert(true)
                    ))
                    // Tapado: aunque algo de encima dejara ver lo de debajo, aquí solo hay el fondo de la app.
                    Theme.canvas.ignoresSafeArea()
                }
                .allowsHitTesting(false)
                .warmInert(true)
            }
            #if DEBUG
            PerfWarmElement()
            #endif
        }
        .allowsHitTesting(false)
        .onAppear {
            warm.homeEntranceOver = { [model] in model.homeEntranceOver }
            let flight = self.flight
            warm.cardFlying = { flight.map { $0.request != nil && !$0.landed } ?? false }
            #if DEBUG
            warm.modelInertness = { [model] in model.warmInertness }
            #endif
            warm.installWatcher()
        }
        .onChange(of: shellSettled, initial: true) { _, settled in
            warm.setShellSettled(settled)
            armIfReady()
        }
        .onChange(of: reveal.token, initial: true) { _, _ in
            // Inicio empieza a montarse (o a fundirse, sin entrada por capas): eso también es una transición.
            warm.transition(motion.fadeDuration)
            armIfReady()
        }
        .onChange(of: sheetOpen, initial: true) { _, open in
            warm.sheetOpen = open
            warm.transition(motion.seconds(MotionEntranceWindow.seconds))
        }
        .onChange(of: tabChanges) { _, _ in
            warm.transition(motion.seconds(MotionEntranceWindow.seconds))
        }
        .onChange(of: flight?.landed ?? false) { _, landed in
            // La cabecera del banco entra cuando la tarjeta aterriza.
            if landed { warm.transition(motion.seconds(MotionEntranceWindow.seconds)) }
        }
    }

    private func armIfReady() {
        guard shellSettled, reveal.token > 0, !reveal.locked, !model.needsOnboarding else { return }
        IdleWarmup.shared.arm()
    }
}

extension View {
    /// Montada por adelantado: ni VoiceOver ni las pruebas ven nada de dentro (un solo elemento vacío y oculto). Hace
    /// falta también DENTRO de cada pila de navegación: UIKit aloja su contenido aparte y lo de fuera no le llega.
    @ViewBuilder func warmInert(_ on: Bool) -> some View {
        if on {
            accessibilityElement(children: .ignore).accessibilityHidden(true)
        } else {
            self
        }
    }
}

/// Lo montado por adelantado va en su propio `UIHostingController`, dentro de una vista que no ofrece NINGÚN hijo a la
/// accesibilidad (`accessibilityElements` vacío): ni VoiceOver ni las pruebas (que sí ven lo que SwiftUI solo marca como
/// oculto) llegan a nada de dentro, así ningún identificador sale dos veces. Tampoco recibe toques.
private struct WarmIsolated: UIViewControllerRepresentable {
    let content: AnyView

    func makeUIViewController(context: Context) -> WarmIsolatedController { WarmIsolatedController(content) }
    func updateUIViewController(_ controller: WarmIsolatedController, context: Context) {
        controller.host.rootView = content
    }
}

final class WarmIsolatedController: UIViewController {
    let host: UIHostingController<AnyView>

    init(_ content: AnyView) {
        host = UIHostingController(rootView: content)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) no se usa") }

    override func loadView() {
        view = WarmAccessibilityVoid()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.isUserInteractionEnabled = false
        host.view.backgroundColor = .clear
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
    }
}

/// Una vista sin nada para la accesibilidad: ni es un elemento ni tiene hijos.
final class WarmAccessibilityVoid: UIView {
    override var isAccessibilityElement: Bool {
        get { false }
        set {}
    }

    override var accessibilityElements: [Any]? {
        get { [] }
        set {}
    }

    override var accessibilityElementsHidden: Bool {
        get { true }
        set {}
    }

    override func accessibilityElementCount() -> Int { 0 }
}

/// La primera pila de navegación de UIKit del proceso (su controlador y su barra), sin nada de SwiftUI dentro.
private struct WarmUIKitStack: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> UINavigationController {
        let stack = UINavigationController(rootViewController: UIViewController())
        stack.view.accessibilityElementsHidden = true
        stack.view.isUserInteractionEnabled = false
        return stack
    }

    func updateUIViewController(_ controller: UINavigationController, context: Context) {}
}

/// Despierta las clases de hoja de UIKit (`UISheetPresentationController`) en reposo, sin presentar ninguna hoja.
private struct WarmUIKitSheet: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> UIViewController {
        let controller = UIViewController()
        controller.modalPresentationStyle = .pageSheet
        _ = controller.sheetPresentationController
        controller.view.accessibilityElementsHidden = true
        controller.view.isUserInteractionEnabled = false
        return controller
    }

    func updateUIViewController(_ controller: UIViewController, context: Context) {}
}

/// Dentro de una pila de navegación montada por adelantado: UIKit aloja la pila (su barra y su contenido) en su propio
/// controlador, al que no llegan los modificadores de accesibilidad de SwiftUI de fuera. Esta vista vacía busca ese
/// controlador al entrar en la ventana y lo oculta entero para la accesibilidad (`accessibilityElementsHidden`).
struct WarmStackHider: UIViewRepresentable {
    func makeUIView(context: Context) -> HiderView { HiderView() }
    func updateUIView(_ uiView: HiderView, context: Context) {}

    final class HiderView: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            isAccessibilityElement = false
            var responder: UIResponder? = self
            while let current = responder {
                if let stack = current as? UINavigationController {
                    stack.view.accessibilityElementsHidden = true
                    return
                }
                responder = current.next
            }
        }
    }
}

/// Una pieza de la construcción adelantada, con los datos de la instantánea de ahora y los mismos tipos que la pantalla
/// de verdad (la pantalla del banco va como en `RootView.bankOverHomeLayer`; Gasto, como su pestaña).
private struct IdleWarmPiece: View {
    let piece: IdleWarmup.Piece
    let model: LedgerModel
    let portfolio: PortfolioModel
    let accountBook: AccountBookModel
    @FocusState private var focus: BudgetScope?

    var body: some View {
        switch piece {
        case .pilaUIKit:
            // Lo de UIKit de una pila de navegación (el controlador y su barra), antes que la de SwiftUI.
            WarmUIKitStack()
        case .pila:
            // Fluidez pro (punto 1): la primera `NavigationStack` se monta ya en `PersistentBankLayer` (`bankLayerReady`),
            // sin duplicar otra pila en este mismo fotograma.
            EmptyView()
        case .titulo:
            ZStack {
                WarmUIKitSheet()
                NavigationStack {
                    Color.clear
                        .warmInert(true)
                        .background(WarmStackHider())
                        .navigationTitle(" ")
                }
            }
        case .navegacion:
            NavigationStack {
                Color.clear
                    .warmInert(true)
                    .background(WarmStackHider())
                    .navigationTitle(" ")
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button {} label: { Label("Inicio", systemImage: "chevron.left") }
                                .accessibilityHidden(true)
                        }
                    }
            }
        case .bancoPiezas:
            bankPieces
        case .bancoCabecera:
            BankLinkView(model: model, portfolio: portfolio, bank: bank)
                .environment(\.warmBankPart, .header)
        case .bancoHoja:
            BankLinkView(model: model, portfolio: portfolio, bank: bank)
                .environment(\.warmBankPart, .sheet)
        case .bancoPila:
            // La pantalla del banco dentro de su pila, en dos trozos (regla 9): la cabecera aquí, la hoja en `banco`.
            bankInStack(.header)
        case .banco:
            bankInStack(.sheet)
        case .grafico:
            if let page {
                MonthChart(series: page.series, title: page.title, previousTitle: page.previousTitle)
                    .padding(.horizontal, Theme.Space.gutter)
            }
        case .gastoArriba:
            // Gasto en su pila, en dos trozos (regla 9): la mitad de arriba aquí, la de abajo en `gasto`.
            SpendingView(model: model, accountBook: accountBook, isVisible: false, openBudgetsRequest: .constant(false),
                         budgetPrefillRequest: .constant(nil))
                .environment(\.warmSpendingPart, .top)
        case .gastoAbajo:
            spendingBottom
        case .gasto:
            SpendingView(model: model, accountBook: accountBook, isVisible: false, openBudgetsRequest: .constant(false),
                         budgetPrefillRequest: .constant(nil))
                .environment(\.warmSpendingPart, .bottom)
        case .campo:
            AmountField(id: BudgetScope.month, text: .constant("100,00"), focused: $focus, placeholder: "Sin límite",
                        label: "Presupuesto del mes", identifier: "presupuestos.mes", saved: true, stacked: false,
                        onSubmit: {})
                .padding(.horizontal, 16)
        case .presupuesto:
            VStack(spacing: 12) {
                AmountField(id: BudgetScope.month, text: .constant("100,00"), focused: $focus, placeholder: "Sin límite",
                            label: "Presupuesto del mes", identifier: "presupuestos.mes", saved: true, stacked: false,
                            onSubmit: {})
                BudgetBar(status: budget, name: "Presupuesto del mes", index: 0, textTrailingInset: 10)
            }
            .padding(.horizontal, 16)
        case .moverDinero:
            // Fluidez pro (I-3): trozo propio y acotado para «Mover dinero» (en reposo, inerte, sin tocar `.titulo`).
            MoveMoneySheet(model: model, accountBook: accountBook, request: MoveRequest())
        }
    }

    /// El banco que se monta: el primero con saldo (los tipos son los mismos para todos).
    private var bank: BankID {
        BankID.allCases.first { model.snapshot.balances[$0] != nil } ?? BankID.allCases[0]
    }

    /// La página de Gasto del mes en curso.
    private var page: SpendingPage? {
        let snapshot = model.snapshot
        return snapshot.spendingMonths.last.flatMap { snapshot.spendingPages[$0] }
    }

    /// Un presupuesto de la instantánea (o, sin ninguno, el del mes con lo sugerido y lo gastado).
    private var budget: BudgetStatus {
        let snapshot = model.snapshot
        if let first = snapshot.budgets.first { return first }
        return BudgetStatus(scope: .month, limitCents: snapshot.budgetSuggestions["month"] ?? 100_000,
                            spentCents: page?.month.totalCents ?? 0)
    }

    private var bankPieces: some View {
        let entries = Array((model.snapshot.entries[AccountCard(bank: bank)] ?? []).prefix(10))
        let balance = model.snapshot.balances[bank]
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                BankLogo(bank: bank, size: 28)
                Text(bank.displayName).titan(.cardTitle)
            }
            if let balance {
                RollingAmount(cents: balance.cents, style: .hero(euros: 46, cents: 24, centsColor: Theme.label2))
            }
            ForEach(entries) { entry in
                BankMovementEntry(entry: entry, logoDomain: nil, onOpen: { _ in })
            }
        }
    }

    /// La pantalla del banco dentro de una pila, como la abre Inicio, con una sola de sus dos partes.
    private func bankInStack(_ part: WarmBankPart) -> some View {
        NavigationStack {
            // Dentro de la pila (que la aloja aparte, en UIKit) también: lo de fuera no llega aquí.
            BankLinkView(model: model, portfolio: portfolio, bank: bank)
                .environment(\.warmBankPart, part)
                .warmInert(true)
                .background(WarmStackHider())
                .navigationBarBackButtonHidden()
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button {} label: { Label("Inicio", systemImage: "chevron.left") }
                            .accessibilityHidden(true)
                    }
                }
        }
        .background(Theme.canvas.ignoresSafeArea())
    }

    @ViewBuilder private var spendingBottom: some View {
        if let page {
            VStack(alignment: .leading, spacing: 0) {
                BudgetBar(status: budget, name: "Presupuesto del mes")
                ForEach(Array(page.rows.prefix(8).enumerated()), id: \.element.id) { i, row in
                    CategoryRow(row: row, index: i, markName: page.markName)
                }
                SpendingLinkRows(links: model.snapshot.spendingLinks)
            }
        }
    }
}
