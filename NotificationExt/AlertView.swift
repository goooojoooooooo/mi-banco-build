#if DEBUG || NOTIFICATION_EXTENSION
import SwiftUI
import MiBancoCore

/// Aviso ampliado en Titanio. Enseña SOLO lo que el texto del aviso no dice: el sistema pone el título y el cuerpo
/// («Has pagado … en …», «Te quedan … en …») justo debajo (`UNNotificationExtensionDefaultContentHidden: false`), así
/// que aquí no se repiten ni el importe del pago, ni el saldo, ni «Te quedan». Lo que añade, en una franja con el titanio
/// del banco: este mes en esa tienda y lo gastado hoy (`expandedAlertExtras`). Si no hay nada de eso, no dibuja nada.
/// Con el ojo cerrado: ningún dígito ni ningún nombre. Con una persona, nunca «comercio» ni «compras».
/// Las filas entran escalonadas (55 ms × 0,8ⁿ, a Expresivo); con Reducir movimiento, un fundido.
struct AlertView: View {
    let model: AlertModel
    /// true solo para medir la altura que pide el contenido (sin estirarse a la vista).
    var measuring = false
    /// Revisión del aviso ya montada. Se deriva (no se reinicia): un aviso nuevo nunca enseña un fotograma
    /// del estado final antes de empezar.
    @State private var landedRevision = -1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    private var landed: Bool { measuring || landedRevision == model.revision }

    /// Lo que la extensión añade al texto del aviso (vacío: nada que añadir). La regla está en Core
    /// (`expandedAlertExtras`): el historial con una tienda (o, con el ojo abierto, con un nombre que no sea una persona);
    /// con el ojo cerrado, sin un dígito ni un nombre.
    static func lines(_ model: AlertModel) -> [(label: String, value: String)] {
        expandedAlertExtras(counterparty: model.counterparty, shopName: model.merchant, hidden: model.hidden,
                            monthCount: model.monthCount, monthCents: model.monthCents, todaySpent: model.todaySpent,
                            hasTodaySpent: model.hasTodaySpent, totalCents: model.totalCents,
                            hasMultipleBalances: model.hasMultipleBalances)
            .map { (label: $0.label, value: $0.value) }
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
        let stacked = typeSize.isAccessibilitySize
        let mask = AmountMask.text(negative: false, showsPlus: false)
        return VStack(spacing: 0) {
            ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                let layout = stacked
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                    : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
                let spokenValue = model.hidden ? line.value.replacingOccurrences(of: mask, with: "importe oculto") : line.value
                layout {
                    Text(line.label)
                        .font(Theme.font(.footnote))
                        .foregroundStyle(Theme.card2)
                        .lineLimit(stacked ? nil : 1)
                        .minimumScaleFactor(stacked ? 1 : 0.8)
                        .fixedSize(horizontal: false, vertical: true)
                    if !stacked { Spacer(minLength: 8) }
                    Text(line.value)
                        .font(Theme.font(.footnote, weight: .semibold))
                        .privacySensitive()
                        .foregroundStyle(Theme.label)
                        .lineLimit(stacked ? nil : 1)
                        .minimumScaleFactor(stacked ? 1 : 0.8)
                        .fixedSize(horizontal: false, vertical: true)
                        .layoutPriority(1)
                }
                .padding(.vertical, 9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(Theme.separator).frame(height: 0.5).opacity(index == lines.count - 1 ? 0 : 1)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(line.label): \(spokenValue)")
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
