#if DEBUG || NOTIFICATION_EXTENSION
import SwiftUI
import MiBancoCore

/// Aviso ampliado en Titanio. Enseña SOLO lo que el texto del aviso no dice: el sistema pone el título y el cuerpo
/// («Has pagado … en …», «Te quedan … en …») justo debajo (`UNNotificationExtensionDefaultContentHidden: false`), así
/// que aquí no se repiten ni el importe del pago, ni el saldo, ni «Te quedan». Lo que añade, en una franja con el titanio
/// del banco: este mes en ese comercio y lo gastado hoy. Si no hay nada de eso, no dibuja nada y no ocupa sitio.
/// Con el ojo cerrado: máscaras en vez de importes y sin el nombre del comercio (puede ser una persona).
/// Las filas entran escalonadas (55 ms × 0,8ⁿ, a Expresivo); con Reducir movimiento, un fundido.
struct AlertView: View {
    let model: AlertModel
    /// true solo para medir la altura que pide el contenido (sin estirarse a la vista).
    var measuring = false
    /// Revisión del aviso ya montada. Se deriva (no se reinicia): un aviso nuevo nunca enseña un fotograma
    /// del estado final antes de empezar.
    @State private var landedRevision = -1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var landed: Bool { measuring || landedRevision == model.revision }

    /// Lo que la extensión añade al texto del aviso (vacío: nada que añadir).
    static func lines(_ model: AlertModel) -> [(label: String, value: String)] {
        var out: [(label: String, value: String)] = []
        let mask = AmountMask.text(negative: false, showsPlus: false)
        if let count = model.monthCount, count > 0 {
            let times = count == 1 ? "1 compra" : "\(count) compras"
            let place = model.hidden ? "este comercio" : (model.merchant ?? "este comercio")
            if model.hidden {
                out.append(("Este mes en \(place)", "\(times) · \(mask)"))
            } else if let cents = model.monthCents {
                out.append(("Este mes en \(place)", "\(times) · \(formatEUR(cents))"))
            } else {
                out.append(("Este mes en \(place)", times))
            }
        }
        if model.hidden {
            if model.hasTodaySpent { out.append(("Hoy has gastado", mask)) }
        } else if let today = model.todaySpent, today > 0 {
            out.append(("Hoy has gastado", formatEUR(today)))
        }
        return out
    }

    var body: some View {
        let lines = Self.lines(model)
        Group {
            if lines.isEmpty {
                Color.clear.frame(height: 0)
            } else {
                strip(lines)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: measuring ? nil : .infinity, alignment: .top)
        .task(id: model.revision) {
            guard !measuring else { return }
            // Un fotograma en el estado inicial y, después, el montaje.
            try? await Task.sleep(for: .milliseconds(reduceMotion ? 0 : 60))
            landedRevision = model.revision
        }
    }

    private func strip(_ lines: [(label: String, value: String)]) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
        return VStack(spacing: 0) {
            ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                HStack(alignment: .firstTextBaseline) {
                    Text(line.label)
                        .font(Theme.font(.footnote))
                        .foregroundStyle(Theme.card2)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Spacer(minLength: 8)
                    Text(line.value)
                        .font(Theme.font(.footnote, weight: .semibold))
                        .privacySensitive()
                        .foregroundStyle(Theme.label)
                        .lineLimit(1)
                }
                .padding(.vertical, 9)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(Theme.separator).frame(height: 0.5).opacity(index == lines.count - 1 ? 0 : 1)
                }
                .accessibilityElement(children: .combine)
                .modifier(Rise(landed: landed, reduceMotion: reduceMotion,
                               animation: step(0.08 + Theme.Motion.expressiveStagger(index))))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
        .background((model.bank?.material ?? .all).gradient, in: shape)
        .overlay {
            shape.strokeBorder(
                LinearGradient(colors: [.white.opacity(0.30), .white.opacity(0.03), .white.opacity(0.14)],
                               startPoint: .topLeading, endPoint: .bottomTrailing),
                lineWidth: 1)
        }
        .padding(.horizontal, 12)
        .padding(.top, 12)
        .padding(.bottom, 2)
    }

    /// Pieza del montaje con su retraso. Al volver al estado inicial (aviso nuevo) no se anima. Con Reducir
    /// movimiento, un fundido corto.
    private func step(_ delay: Double) -> Animation? {
        guard landed else { return nil }
        if reduceMotion { return .easeOut(duration: 0.25) }
        return Animation.spring(duration: 0.45, bounce: 0).delay(delay)
    }
}

/// Sube 10 pt y aparece. Con Reducir movimiento, solo aparece.
private struct Rise: ViewModifier {
    let landed: Bool
    let reduceMotion: Bool
    let animation: Animation?

    func body(content: Content) -> some View {
        content
            .opacity(landed ? 1 : 0)
            .offset(y: landed || reduceMotion ? 0 : 10)
            .animation(animation, value: landed)
    }
}
#endif
