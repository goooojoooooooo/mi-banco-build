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
}

/// Lo que publica la demo sobre el vuelo de la tarjeta y el aviso ampliado (sonda `pantallas-probe`):
/// «vueloFotogramas=42;vueloEnBlanco=0;vuelosAcabados=1;vueloBanco=rev;desfaseRotulo=0.0;saldoPequenoAlPosarse=0;
/// asimetria=0.0;anchoTarjeta=98;esperaAlPosar=16;avisoAlto=96».
@MainActor @Observable final class PantallasProbe {
    static let shared = PantallasProbe()

    /// Fotogramas dibujados de la copia que vuela y, de ellos, cuántos con el rótulo (logo y nombre) apagado sin estar
    /// fundiéndose al aterrizar. Los escribe el dibujo: no observados.
    @ObservationIgnored var flightFrames = 0
    @ObservationIgnored var blankFlightFrames = 0
    /// Dónde están dibujados ahora el rótulo y la tarjeta de la copia (los apunta la copia). No observados.
    @ObservationIgnored var copyLabelFrame: CGRect?
    @ObservationIgnored var copyCardFrame: CGRect?
    /// Cierre, ronda 2: el rótulo de la cabecera al posarse, a la espera del primer fotograma del fundido cruzado.
    @ObservationIgnored var landedLabelDestination: CGRect?
    @ObservationIgnored var awaitingLandedLabel = false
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
        arrivedAt = nil
        lastBalanceOpacity = 1
    }

    /// Un fotograma dibujado de la copia: la opacidad de su rótulo y de su saldo, y cuánto le queda (pt) para llegar.
    func recordFlightFrame(labelOpacity: Double, balanceOpacity: Double, remaining: CGFloat, fading: Bool) {
        flightFrames += 1
        if labelOpacity < 0.5 && !fading { blankFlightFrames += 1 }
        lastBalanceOpacity = balanceOpacity
        if arrivedAt == nil, remaining < 1 { arrivedAt = Date() }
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
        flightsFinished += 1
    }

    var summary: String {
        [
            "vueloFotogramas=\(flightFrames)", "vueloEnBlanco=\(blankFlightFrames)", "vuelosAcabados=\(flightsFinished)",
            "vueloBanco=\(landedBank)", "desfaseRotulo=\(labelOffset)", "saldoPequenoAlPosarse=\(smallBalanceAtLanding)",
            "asimetria=\(asymmetry)", "anchoTarjeta=\(cardWidth)", "esperaAlPosar=\(restBeforeFade)",
            "avisoAlto=\(alertHeight)",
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
