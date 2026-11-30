#if DEBUG
import SwiftUI
import UserNotifications
import MiBancoCore

// Banderas y sondas de demo de «Pantallas» (el aviso ampliado y el vuelo de la tarjeta de «Tus tarjetas»).
// Cada bandera usa `DemoMode.arguments` (`DemoMode.swift` no se toca).
extension DemoMode {
    /// `-MiBancoDemoExpandedAlert`: en vez de la app, la vista del aviso ampliado (la de la extensión de avisos) con un
    /// pago inventado, del alto que le daría la extensión. Es la forma de ver y probar en CI lo que enseña el iPhone al
    /// mantener pulsado un aviso de Onyx (la extensión no se puede abrir desde una prueba).
    static var showsExpandedAlert: Bool { isActive && arguments.contains("-MiBancoDemoExpandedAlert") }
}

/// Lo que publica la demo sobre el vuelo de la tarjeta y el aviso ampliado (sonda `pantallas-probe`):
/// «vueloFotogramas=42;vueloEnBlanco=0;avisoAlto=318».
@MainActor @Observable final class PantallasProbe {
    static let shared = PantallasProbe()

    /// Fotogramas dibujados de la copia que vuela y, de ellos, cuántos sin el logo ni el nombre a la vista (la cara de
    /// la tarjeta apagada sin estar fundiéndose al aterrizar). Los escribe el dibujo: no observados.
    @ObservationIgnored var flightFrames = 0
    @ObservationIgnored var blankFlightFrames = 0
    /// Sube al acabar cada vuelo: la sonda se vuelve a leer con los contadores de ese vuelo.
    var flightsFinished = 0
    /// El alto que pediría la extensión para el aviso ampliado («-» sin medir, «nil» si no hay medida).
    var alertHeight = "-"

    func recordFlightFrame(labelOpacity: Double, fading: Bool) {
        flightFrames += 1
        if labelOpacity < 0.5 && !fading { blankFlightFrames += 1 }
    }

    var summary: String {
        "vueloFotogramas=\(flightFrames);vueloEnBlanco=\(blankFlightFrames);vuelosAcabados=\(flightsFinished);avisoAlto=\(alertHeight)"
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

/// `-MiBancoDemoExpandedAlert`: el aviso ampliado tal como lo monta la extensión: la misma vista, el mismo modelo leído
/// de un aviso (inventado) y el alto que calcula `AlertSizing`, dentro de una plataforma como la del sistema.
struct ExpandedAlertPreview: View {
    @State private var model = AlertModel()
    @State private var height: CGFloat?
    @State private var received = false

    var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width - 24, 1)
            VStack(spacing: 0) {
                if received {
                    AlertView(model: model)
                        .frame(width: width, height: min(height ?? width * 0.6, geo.size.height - 40))
                        .background(Theme.canvas)
                        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                        .accessibilityIdentifier("expanded-alert")
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 16)
            .task {
                guard !received else { return }
                model.receive(Self.sampleContent)
                let fitted = AlertSizing.fittedHeight(model: model, width: width)
                height = fitted
                PantallasProbe.shared.alertHeight = Self.describe(fitted)
                received = true
            }
        }
        .background(Color(white: 0.12).ignoresSafeArea())
        .overlay(alignment: .topLeading) { PantallasProbeView() }
    }

    private static func describe(_ height: CGFloat?) -> String {
        guard let height else { return "nil" }
        guard height.isFinite else { return "inf" }
        return height < 100_000 ? String(Int(height)) : "enorme"
    }

    /// Un pago inventado, con saldo, historial del comercio y gasto de hoy (todas las líneas de la vista).
    private static var sampleContent: UNNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = "Has pagado 12,50 € en Prueba"
        content.body = "Te quedan 327,70 € en Revolut"
        content.categoryIdentifier = AlertCategoryID.movement
        content.userInfo = [
            "bank": BankID.rev.rawValue,
            "amountCents": -1250,
            "isIncome": false,
            "isNegative": true,
            "merchant": "Prueba",
            "balances": [BankID.rev.rawValue: 32_770],
            "previousBalance": 34_020,
            "estimated": false,
            "monthCount": 3,
            "monthCents": 3_750,
            "todaySpent": 1_250,
            "isShop": false,
        ]
        return content
    }
}
#endif
