#if DEBUG
import SwiftUI
import UserNotifications
import MiBancoCore

// Banderas y sondas de demo de «Pantallas» (el aviso ampliado y el vuelo de la tarjeta de «Tus tarjetas»).
// Cada bandera usa `DemoMode.arguments` (`DemoMode.swift` no se toca).
extension DemoMode {
    /// `-MiBancoDemoExpandedAlert`: en vez de la app, el aviso ampliado como lo enseña el iPhone: arriba la vista de la
    /// extensión de avisos (la misma `AlertView`, al alto que calcula `AlertSizing`) y debajo el texto del aviso, que dibuja
    /// el sistema. El aviso es inventado y se compone con las mismas funciones que la app (`alertText`,
    /// `movementNotificationUserInfo`). Con `-MiBancoDemoPrivate`, con el ojo cerrado. La extensión no se puede abrir
    /// desde una prueba: así se ve y se prueba en CI lo que enseña.
    static var showsExpandedAlert: Bool { isActive && arguments.contains("-MiBancoDemoExpandedAlert") }
    /// `-MiBancoDemoExpandedAlertBare`: el mismo aviso sin historial del comercio ni gasto de hoy (la extensión no tiene
    /// nada que añadir al texto).
    static var expandedAlertIsBare: Bool { isActive && arguments.contains("-MiBancoDemoExpandedAlertBare") }
    /// `-MiBancoDemoExpandedAlertPerson` / `-MiBancoDemoExpandedAlertUnnamed` (Pantallas, ronda 2): el mismo aviso con
    /// una persona (un pago a alguien) o sin nombre de contraparte, en vez de una tienda.
    static var expandedAlertIsPerson: Bool { isActive && arguments.contains("-MiBancoDemoExpandedAlertPerson") }
    static var expandedAlertIsUnnamed: Bool { isActive && arguments.contains("-MiBancoDemoExpandedAlertUnnamed") }
    /// `-MiBancoDemoOldFlightBalance` (Pantallas, ronda 2): vuelve el defecto de antes, el saldo pequeño de la tarjeta que
    /// vuela sigue a la vista al posarse. Solo para ver en rojo su prueba.
    static var oldFlightBalance: Bool { isActive && arguments.contains("-MiBancoDemoOldFlightBalance") }
    /// `-MiBancoDemoOldFlightFace` (Pantallas, ronda 1): vuelve el defecto de antes, la cara de la tarjeta que vuela se
    /// apaga antes del 34 % del vuelo. Solo para ver en rojo la prueba del vuelo.
    static var oldFlightFace: Bool { isActive && arguments.contains("-MiBancoDemoOldFlightFace") }
    /// `-MiBancoDemoRealCover` (Pantallas, ronda 1): en la demo la tapa de privacidad sigue a la fase de escena de
    /// verdad (sin la bandera, la demo la ignora porque parpadea en CI). Para grabar la vuelta a la app con su tapa.
    static var usesRealCover: Bool { isActive && arguments.contains("-MiBancoDemoRealCover") }
    /// `-MiBancoDemoRevolutNoBalance` (Pantallas, ronda 3): Revolut sin saldo («Sin conectar»): su tarjeta vuela sin
    /// saldo y la cabecera de su banco no tiene la cifra grande que la estiraba.
    static var revolutWithoutBalance: Bool { isActive && arguments.contains("-MiBancoDemoRevolutNoBalance") }
    /// `-MiBancoDemoOldLandingSquash` (Pantallas, ronda 3): vuelve el defecto de antes, la cabecera se mide al ancho de
    /// su texto y la escala de la tarjeta no tiene límite (sin saldo se posa aplastada a la izquierda). Solo para ver en
    /// rojo la prueba del posado.
    static var oldLandingSquash: Bool { isActive && arguments.contains("-MiBancoDemoOldLandingSquash") }
    /// `-MiBancoDemoOldLandingWait` (Pantallas, ronda 3): vuelve el defecto de la ronda 1, la tarjeta espera un plazo fijo
    /// (1,25 × la respuesta del muelle) antes del fundido. Solo para ver en rojo la prueba del tiempo muerto.
    static var oldLandingWait: Bool { isActive && arguments.contains("-MiBancoDemoOldLandingWait") }
    /// `-MiBancoDemoLandingLabelShifted` (cierre, ronda 2): el rótulo de la copia se posa 4 pt por debajo del de la
    /// cabecera (dos rótulos desplazados en el fundido cruzado). Solo para ver en rojo la prueba del rótulo doble.
    static var landingLabelShifted: Bool { isActive && arguments.contains("-MiBancoDemoLandingLabelShifted") }
    /// `-MiBancoDemoLandAtTheToleranceEdge` (cierre, ronda 3, arreglos; antes `-MiBancoDemoLandAtOvershootPeak`): la copia
    /// se posa pasada la llegada, saliendo de la banda de la tolerancia, con el rótulo entre 0,7 y 0,8 pt de su sitio
    /// (`CardFlightLayer.springProgress`): el borde de la tolerancia. Es el peor caso que acepta la regla del aterrizaje.
    /// Solo para ver en rojo la prueba del rótulo doble.
    static var landsAtTheToleranceEdge: Bool { isActive && arguments.contains("-MiBancoDemoLandAtTheToleranceEdge") }
    /// `-MiBancoDemoOldLandingSlide` (cierre, ronda 3, arreglos): vuelve el defecto de antes de 99c4f5c, la copia no se
    /// clava al empezar el fundido (el recorte del rebote se anima con él: se desliza) ni sigue a la cabecera mientras se
    /// funde. Solo para ver en rojo la prueba del rótulo doble en el peor aterrizaje.
    static var oldLandingSlide: Bool { isActive && arguments.contains("-MiBancoDemoOldLandingSlide") }
    /// `-MiBancoDemoLandingMissesTheBand` (cierre, ronda 3, arreglos, I-2): el bucle del vuelo no ve ninguno de los
    /// fotogramas dibujados en la primera pasada por la banda de la tolerancia (lo que pasa cuando cruza la llegada más
    /// deprisa que su muestreo de 8 ms, con «Expresivo» o a 60 Hz, o con el hilo ocupado justo al cruzar). Solo para ver
    /// en rojo la prueba del posado sin retraso.
    static var landingMissesTheBand: Bool { isActive && arguments.contains("-MiBancoDemoLandingMissesTheBand") }
}

/// Lo que publica la demo sobre el vuelo de la tarjeta y el aviso ampliado (sonda `pantallas-probe`):
/// «vueloFotogramas=42;vueloEnBlanco=0;vuelosAcabados=1;vueloBanco=rev;desfaseRotulo=0.0;saldoPequenoAlPosarse=0;
/// asimetria=0.0;anchoTarjeta=98;esperaAlPosar=16;avisoAlto=96».
@MainActor @Observable final class PantallasProbe {
    static let shared = PantallasProbe()

    /// Fotogramas dibujados de la copia que vuela y, de ellos, cuántos con el rótulo (logo y nombre) apagado sin estar
    /// fundiéndose al aterrizar. Los escribe el dibujo: no observados.
    @ObservationIgnored var flightFrames = 0
    /// Cierre, ronda 3 (arreglos): lo que ve `FlightClock` en el vuelo de ahora: cuántos fotogramas apunta, cuántos pasada
    /// la llegada (avance > 1), cuántos de esos dentro de la tolerancia y el mayor avance apuntado. No observados.
    @ObservationIgnored var clockNotes = 0
    @ObservationIgnored var clockNotesPast = 0
    @ObservationIgnored var clockNotesPastNear = 0
    @ObservationIgnored var clockMaxK: CGFloat = 0
    @ObservationIgnored var blankFlightFrames = 0
    /// Dónde están dibujados ahora el rótulo y la tarjeta de la copia (los apunta la copia). No observados.
    @ObservationIgnored var copyLabelFrame: CGRect?
    @ObservationIgnored var copyCardFrame: CGRect?
    /// Cierre, ronda 2: el rótulo de la cabecera al posarse, a la espera del primer fotograma del fundido cruzado.
    @ObservationIgnored var landedLabelDestination: CGRect?
    @ObservationIgnored var awaitingLandedLabel = false
    /// Cierre, ronda 3: traza de los dos rótulos (copia «c», cabecera «h») en los últimos fotogramas del vuelo y en todo el
    /// fundido cruzado. Tiempos en ms desde que empieza el fundido (negativos antes). No observados.
    @ObservationIgnored var fadeBegan: Date?
    @ObservationIgnored var inCrossFade = false
    @ObservationIgnored var copyAtFadeKnown = false
    @ObservationIgnored var traceCopy: CGRect?
    @ObservationIgnored var traceHeader: CGRect?
    @ObservationIgnored var traceCopyMoves = 0
    @ObservationIgnored var traceHeaderMoves = 0
    @ObservationIgnored var traceMax: Double = -1
    @ObservationIgnored var traceMaxDx: Double = 0
    @ObservationIgnored var traceMaxDy: Double = 0
    @ObservationIgnored var traceEntries: [String] = []
    /// Cuándo (ms desde el fundido) se midió el mayor desfase, y dónde estaba cada rótulo al empezar y al acabar el fundido.
    @ObservationIgnored var traceMaxAt = "-"
    @ObservationIgnored var copyAtFadeStart: CGRect?
    @ObservationIgnored var headerAtFadeStart: CGRect?
    /// El último sitio del rótulo de la copia antes del fundido, el avance y el largo de la ruta al posarse, y el marco de
    /// la capa del vuelo al empezar el fundido.
    @ObservationIgnored var copyBeforeFade: CGRect?
    @ObservationIgnored var screenAtFadeStart: CGRect?
    /// Del último aterrizaje: el mayor desfase (pt) entre los dos rótulos en todo el fundido cruzado (con los dos a la
    /// vista), su `dx` / `dy`, qué rótulo se movió entre fotogramas durante el fundido y la traza compacta.
    var crossFadeMaxOffset = "-"
    var crossFadeMaxDx = "-"
    var crossFadeMaxDy = "-"
    var crossFadeMover = "-"
    var labelTrace = "-"
    /// Cuánto se movió (pt, en y) cada rótulo entre el principio y el final del fundido, y cuándo fue el mayor desfase.
    var crossFadeCopyDrift = "-"
    var crossFadeHeaderDrift = "-"
    var crossFadeMaxAt = "-"
    /// Cuánto salta (pt) el rótulo de la copia del último fotograma sin fundir al primero del fundido; con qué avance y en
    /// qué ruta se posó; y cuánto se movió la capa del vuelo durante el fundido.
    var copyJump = "-"
    /// Cuánto se desliza (pt) el rótulo de la copia respecto al de la cabecera entre el principio y el final del fundido
    /// (con los dos a la vista deberían ir juntos).
    var crossFadeSlide = "-"
    var landingProgress = "-"
    var landingRouteLength = "-"
    /// Cierre, ronda 3 (arreglos): a cuánto (pt) de su sitio estaba el rótulo DIBUJADO de la copia en el fotograma que
    /// decidió la llegada (`FlightRoute.labelGap`, lo que mide la regla del aterrizaje; el borde de la tolerancia es 0,8).
    var landingGap = "-"
    var layerDrift = "-"
    /// La pantalla (la capa del vuelo ocupa toda la pantalla y lo apunta). No observado.
    @ObservationIgnored var screenFrame: CGRect?
    /// La opacidad del saldo pequeño en el último fotograma dibujado de la copia.
    @ObservationIgnored var lastBalanceOpacity: Double = 1
    /// Cuándo se dibujó el primer fotograma con la copia a menos de 1 pt de su llegada.
    @ObservationIgnored var arrivedAt: Date?
    /// Sube al acabar cada vuelo: la sonda se vuelve a leer con los contadores de ese vuelo.
    var flightsFinished = 0
    /// Del último aterrizaje, al empezar el fundido: el banco; la distancia (pt) entre el rótulo de la copia y el de la
    /// cabecera; la opacidad (en %) DIBUJADA del saldo pequeño; la diferencia (pt) entre los márgenes izquierdo y derecho
    /// de la tarjeta respecto a la PANTALLA (ronda 3: no a la cabecera, que sin saldo era estrecha); el ancho dibujado de
    /// la tarjeta en % del de la pantalla; y cuánto (ms, a velocidad real) estuvo la copia quieta antes del fundido.
    var landedBank = "-"
    var labelOffset = "-"
    var smallBalanceAtLanding = "-"
    var asymmetry = "-"
    var cardWidth = "-"
    var restBeforeFade = "-"
    /// El alto que pediría la extensión para el aviso ampliado («-» sin medir, «nil» si no hay medida).
    var alertHeight = "-"

    func beginFlight() {
        clockNotes = 0
        clockNotesPast = 0
        clockNotesPastNear = 0
        clockMaxK = 0
        arrivedAt = nil
        lastBalanceOpacity = 1
        fadeBegan = nil
        inCrossFade = false
        copyAtFadeKnown = false
        traceCopyMoves = 0
        traceHeaderMoves = 0
        traceMax = -1
        traceMaxDx = 0
        traceMaxDy = 0
        traceEntries = []
        traceMaxAt = "-"
    }

    private func traceTime() -> String {
        guard let fadeBegan else { return "-" }
        return String(Int((Date().timeIntervalSince(fadeBegan) * 1000).rounded()))
    }

    private func appendTrace(_ entry: String) {
        traceEntries.append(entry)
        if traceEntries.count > 24 { traceEntries.removeFirst(traceEntries.count - 24) }
    }

    /// Un sitio nuevo del rótulo de la copia (lo apunta la copia), con su avance `k` y si ya se está fundiendo.
    func traceCopyLabel(_ frame: CGRect, progress: CGFloat, fading: Bool) {
        if inCrossFade, let old = traceCopy, hypot(frame.minX - old.minX, frame.minY - old.minY) > 0.25, copyAtFadeKnown {
            traceCopyMoves += 1
        }
        traceCopy = frame
        appendTrace(String(format: "c%@:%.1f,%.1f,k%.3f", traceTime(), frame.minX, frame.minY, progress))
        if inCrossFade && fading {
            if copyAtFadeStart == nil {
                copyAtFadeStart = frame
                if let before = copyBeforeFade {
                    copyJump = String(format: "%.1f", hypot(frame.minX - before.minX, frame.minY - before.minY))
                }
            }
            copyAtFadeKnown = true
            measureCrossFade()
        }
    }

    /// Un sitio nuevo del rótulo de la cabecera (lo apunta la cabecera).
    func traceHeaderLabel(_ frame: CGRect) {
        if inCrossFade, let old = traceHeader, hypot(frame.minX - old.minX, frame.minY - old.minY) > 0.25 {
            traceHeaderMoves += 1
        }
        traceHeader = frame
        appendTrace(String(format: "h%@:%.1f,%.1f", traceTime(), frame.minX, frame.minY))
        if inCrossFade && copyAtFadeKnown { measureCrossFade() }
    }

    /// El desfase de ahora entre los dos rótulos, con los dos a la vista: se queda el mayor.
    private func measureCrossFade() {
        guard let c = traceCopy, let h = traceHeader else { return }
        let dx = Double(c.minX - h.minX), dy = Double(c.minY - h.minY)
        let d = hypot(dx, dy)
        if d > traceMax {
            traceMax = d
            traceMaxAt = traceTime()
            traceMaxDx = dx
            traceMaxDy = dy
        }
    }

    /// Empieza el fundido cruzado (los dos rótulos a la vista desde el primer fotograma del fundido).
    /// El avance dibujado y el largo de la ruta en el instante de posarse (los apunta el vuelo).
    func noteLandingRoute(progress: CGFloat, length: CGFloat, gap: CGFloat) {
        landingProgress = String(format: "%.4f", progress)
        landingRouteLength = String(format: "%.1f", length)
        landingGap = gap.isFinite ? String(format: "%.2f", gap) : "nil"
    }

    func beginCrossFade() {
        fadeBegan = Date()
        inCrossFade = true
        copyAtFadeStart = nil
        headerAtFadeStart = traceHeader
        copyBeforeFade = traceCopy
        screenAtFadeStart = screenFrame
        copyJump = "0.0"
        copyAtFadeKnown = false
        appendTrace("fundido")
    }

    /// Acaba el fundido cruzado: se publica lo medido.
    func endCrossFade() {
        guard inCrossFade else { return }
        // Si la copia no cambió de sitio al empezar el fundido, el que se dibujó en él es el último apuntado.
        if !copyAtFadeKnown {
            copyAtFadeKnown = true
            if copyAtFadeStart == nil { copyAtFadeStart = traceCopy }
            measureCrossFade()
        }
        func drift(_ a: CGRect?, _ b: CGRect?) -> String {
            guard let a, let b else { return "nil" }
            return String(format: "%.1f", b.minY - a.minY)
        }
        crossFadeCopyDrift = drift(copyAtFadeStart, traceCopy)
        crossFadeHeaderDrift = drift(headerAtFadeStart, traceHeader)
        crossFadeMaxAt = traceMaxAt
        layerDrift = drift(screenAtFadeStart, screenFrame)
        if let c0 = copyAtFadeStart, let h0 = headerAtFadeStart, let c1 = traceCopy, let h1 = traceHeader {
            let dx = (c1.minX - h1.minX) - (c0.minX - h0.minX), dy = (c1.minY - h1.minY) - (c0.minY - h0.minY)
            crossFadeSlide = String(format: "%.1f", hypot(dx, dy))
        } else {
            crossFadeSlide = "nil"
        }
        inCrossFade = false
        if traceMax >= 0 {
            crossFadeMaxOffset = String(format: "%.1f", traceMax)
            crossFadeMaxDx = String(format: "%.1f", traceMaxDx)
            crossFadeMaxDy = String(format: "%.1f", traceMaxDy)
        } else {
            crossFadeMaxOffset = "nil"
            crossFadeMaxDx = "nil"
            crossFadeMaxDy = "nil"
        }
        crossFadeMover = switch (traceCopyMoves > 0, traceHeaderMoves > 0) {
        case (true, true): "ambos"
        case (true, false): "copia"
        case (false, true): "cabecera"
        case (false, false): "ninguno"
        }
        labelTrace = traceEntries.joined(separator: "|")
    }

    /// Un fotograma dibujado de la copia: la opacidad de su rótulo y de su saldo, y cuánto le queda (pt) para llegar.
    /// Cierre, ronda 3 (arreglos, I-2): `arrived`, el fotograma ya está en su sitio (a menos de la tolerancia, o ha
    /// cruzado la llegada aunque ningún fotograma cayera en la banda).
    func recordFlightFrame(labelOpacity: Double, balanceOpacity: Double, arrived: Bool, fading: Bool) {
        flightFrames += 1
        if labelOpacity < 0.5 && !fading { blankFlightFrames += 1 }
        lastBalanceOpacity = balanceOpacity
        if arrivedAt == nil, arrived { arrivedAt = Date() }
    }

    func recordLanding(bank: BankID?, labelDestination: CGRect?) {
        landedBank = bank?.rawValue ?? "-"
        // Cierre, ronda 2: el desfase de los rótulos se mide en el primer fotograma del fundido cruzado
        // (`noteLandedLabel`), no aquí: este es el último fotograma SIN fundir, que aún puede ir en el rebote del muelle
        // (la copia pasa de largo hasta un 1 % del recorrido) y que nunca se ve junto a la cabecera (batería 46708314450:
        // 2,2 pt medidos sin ningún rótulo doble en la grabación).
        labelOffset = "-"
        landedLabelDestination = labelDestination
        awaitingLandedLabel = true
        beginCrossFade()
        smallBalanceAtLanding = String(Int((lastBalanceOpacity * 100).rounded()))
        if let card = copyCardFrame, let screen = screenFrame, screen.width > 0 {
            asymmetry = String(format: "%.1f", abs((card.minX - screen.minX) - (screen.maxX - card.maxX)))
            cardWidth = String(Int((card.width / screen.width * 100).rounded()))
        } else {
            asymmetry = "nil"
            cardWidth = "nil"
        }
        if let arrivedAt {
            let real = Date().timeIntervalSince(arrivedAt) / max(DemoMode.motionScale, 0.01)
            restBeforeFade = String(Int((real * 1000).rounded()))
        } else {
            restBeforeFade = "nil"
        }
    }

    /// El sitio del rótulo de la copia en el primer fotograma del fundido cruzado (lo apunta la copia).
    func noteLandedLabel(_ frame: CGRect) {
        guard awaitingLandedLabel else { return }
        awaitingLandedLabel = false
        if let b = landedLabelDestination {
            labelOffset = String(format: "%.1f", hypot(frame.minX - b.minX, frame.minY - b.minY))
        } else {
            labelOffset = "nil"
        }
    }

    /// Acaba el fundido del aterrizaje. Si el rótulo de la copia no cambió de sitio al empezar el fundido (no hubo nada
    /// que apuntar), el sitio dibujado en el fundido es el último apuntado.
    func finishLanding() {
        if awaitingLandedLabel {
            if let frame = copyLabelFrame {
                noteLandedLabel(frame)
            } else {
                awaitingLandedLabel = false
                labelOffset = "nil"
            }
        }
        endCrossFade()
        flightsFinished += 1
    }

    var summary: String {
        [
            "vueloFotogramas=\(flightFrames)", "relojNotas=\(clockNotes)", "relojPasada=\(clockNotesPast)",
            "relojPasadaEnBanda=\(clockNotesPastNear)", "relojKMax=\(String(format: "%.4f", clockMaxK))", "vueloEnBlanco=\(blankFlightFrames)", "vuelosAcabados=\(flightsFinished)",
            "vueloBanco=\(landedBank)", "desfaseRotulo=\(labelOffset)", "saldoPequenoAlPosarse=\(smallBalanceAtLanding)",
            "asimetria=\(asymmetry)", "anchoTarjeta=\(cardWidth)", "esperaAlPosar=\(restBeforeFade)",
            "avisoAlto=\(alertHeight)", "desfaseMax=\(crossFadeMaxOffset)", "desfaseDx=\(crossFadeMaxDx)",
            "desfaseDy=\(crossFadeMaxDy)", "rotuloQueSeMueve=\(crossFadeMover)", "derivaCopia=\(crossFadeCopyDrift)",
            "derivaCabecera=\(crossFadeHeaderDrift)", "desfaseMaxEn=\(crossFadeMaxAt)",
            "saltoCopia=\(copyJump)", "kAlPosar=\(landingProgress)", "largoRuta=\(landingRouteLength)",
            "huecoAlPosar=\(landingGap)",
            "derivaCapa=\(layerDrift)", "deslizCopia=\(crossFadeSlide)", "trazaRotulos=\(labelTrace)",
        ].joined(separator: ";")
    }
}

struct PantallasProbeView: View {
    var body: some View {
        Color.clear
            .frame(width: 1, height: 1)
            .accessibilityElement()
            .accessibilityIdentifier("pantallas-probe")
            .accessibilityValue(PantallasProbe.shared.summary)
            .allowsHitTesting(false)
    }
}

/// `-MiBancoDemoExpandedAlert`: el aviso ampliado. Arriba, la vista de la extensión con el alto que ella pediría
/// (`AlertSizing`; si no hay medida, el hueco inicial del Info.plist, mínimo); debajo, el texto del aviso como lo pone el
/// sistema (`UNNotificationExtensionDefaultContentHidden: false`). Todo dentro de una plataforma como la del iPhone.
struct ExpandedAlertPreview: View {
    @State private var model = AlertModel()
    @State private var height: CGFloat?
    @State private var received = false

    private static let hidden = DemoMode.arguments.contains("-MiBancoDemoPrivate")

    var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width - 24, 1)
            VStack(spacing: 0) {
                if received {
                    VStack(alignment: .leading, spacing: 0) {
                        AlertView(model: model)
                            .frame(width: width, height: min(height ?? 0, geo.size.height - 200))
                            .clipped()
                            .accessibilityElement(children: .contain)
                            .accessibilityIdentifier("expanded-alert")
                        VStack(alignment: .leading, spacing: 2) {
                            Text(Self.text.title).font(.subheadline.weight(.semibold))
                            Text(Self.text.body).font(.subheadline)
                        }
                        .foregroundStyle(.white)
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("expanded-alert-default")
                    }
                    .frame(width: width)
                    .background(Color(red: 28 / 255, green: 28 / 255, blue: 30 / 255),
                                in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 16)
            .task {
                guard !received else { return }
                model.receive(Self.content)
                let fitted = AlertSizing.fittedHeight(model: model, width: width)
                height = fitted
                PantallasProbe.shared.alertHeight = Self.describe(fitted)
                received = true
            }
        }
        .background(Color.black.ignoresSafeArea())
        .overlay(alignment: .topLeading) { PantallasProbeView() }
    }

    private static func describe(_ height: CGFloat?) -> String {
        guard let height else { return "nil" }
        guard height.isFinite else { return "inf" }
        return height < 100_000 ? String(Int(height)) : "enorme"
    }

    /// Un pago inventado en una tienda, con saldo, historial del comercio y gasto de hoy (salvo `-…Bare`).
    /// Una tienda («Prueba»); con `-…Person`, un pago a una persona inventada; con `-…Unnamed`, sin contraparte.
    private static var movement: Movement {
        if DemoMode.expandedAlertIsPerson {
            var m = Movement(bank: .rev, amountCents: -1250, merchant: "Nombre Inventado", kind: .payment,
                             source: .notification, date: .now)
            m.personPayment = true
            return m
        }
        if DemoMode.expandedAlertIsUnnamed {
            return Movement(bank: .rev, amountCents: -1250, merchant: nil, kind: .payment, source: .notification,
                            date: .now)
        }
        var m = Movement(bank: .rev, amountCents: -1250, merchant: "Prueba", kind: .payment, source: .notification,
                         date: .now)
        m.isShop = true
        return m
    }

    private static var text: (title: String, body: String) {
        alertText(for: movement, balance: 32_770, estimated: false, hidden: hidden)
    }

    private static var content: UNNotificationContent {
        let bare = DemoMode.expandedAlertIsBare
        let content = UNMutableNotificationContent()
        content.title = text.title
        content.body = text.body
        content.categoryIdentifier = AlertCategoryID.movement
        content.userInfo = movementNotificationUserInfo(
            movement: movement,
            balances: [BankID.rev.rawValue: 32_770],
            previousBalance: 34_020,
            estimated: false,
            merchantMonth: bare ? nil : MerchantHistory(countThisMonth: 3, totalThisMonthCents: 3_750, countAllTime: 9,
                                                        firstDate: nil),
            todaySpentCents: bare ? nil : 4_210,
            hidden: hidden)
        return content
    }
}
#endif
