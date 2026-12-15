import ActivityKit
import MiBancoCore
import SwiftUI
import WidgetKit

private extension MovementActivityAttributes.ContentState {
    var bankID: BankID? { BankID(rawValue: bank) }
    var bankName: String { face.bankName }
    var isIncome: Bool { kind == MovementKind.income.rawValue }
    /// I-2: el ojo de la app estaba cerrado (un estado viejo sin el campo: abierto).
    var isHidden: Bool { hidden ?? false }
    var isNegativeAmount: Bool { lastAmountCents.map { $0 < 0 } ?? !isIncome }
    var isPositiveAmount: Bool { lastAmountCents.map { $0 > 0 } ?? isIncome }
    var showsBalance: Bool { face.showsBalance }
    /// Pantallas: los textos de la pantalla bloqueada salen de `LiveActivityFace` (Core), que nunca deja uno vacío.
    var face: LiveActivityFace {
        LiveActivityFace(
            bank: bank,
            merchant: merchant,
            isIncome: isIncome,
            lastAmountCents: lastAmountCents,
            balanceCents: balanceCents,
            hasBalance: hasBalance,
            hidden: isHidden,
            person: person ?? false,
            totalCents: totalCents,
            hasMultipleBalances: hasMultipleBalances,
            todaySpentCents: todaySpentCents,
            hasTodaySpent: hasTodaySpent,
            monthCount: monthCount,
            monthCents: monthCents,
            shop: shop
        )
    }
    var signedAmount: String { face.amount }
    /// Con el ojo cerrado (o sin cifra en el estado) la cifra no rueda: sin transición numérica.
    var amountTransition: ContentTransition {
        guard !isHidden, let cents = lastAmountCents else { return .identity }
        return .numericText(value: Double(cents))
    }
    /// Para la Dynamic Island compacta (55-65 pt): sin "€" y, desde 100 €, sin céntimos ("−12,50", "+1.450").
    var compactAmount: String {
        guard !isHidden, let cents = lastAmountCents else {
            return (isNegativeAmount ? "−" : "+") + "•••"
        }
        let sign = cents < 0 ? "−" : "+"
        let magnitude = abs(cents)
        var text = formatEUR(magnitude >= 10_000 ? (magnitude + 50) / 100 * 100 : magnitude)
            .replacingOccurrences(of: "\u{00A0}€", with: "")
        if magnitude >= 10_000 { text = text.replacingOccurrences(of: ",00", with: "") }
        return sign + text
    }
    /// Lo que pasó, sin repetir el importe: el comercio o, si no hay, "Pago"/"Ingreso".
    /// Con el ojo cerrado y una persona (`person`), «Pago a una persona» / «Ingreso de una persona», sin su nombre.
    var headline: String { face.headline }
    var amountColor: Color { isIncome ? Theme.income : Theme.label }
    var balanceText: String { face.balance }
    var balanceTransition: ContentTransition {
        guard let cents = balanceCents, !isHidden else { return .identity }
        return .numericText(value: Double(cents))
    }
    var spokenAmount: String {
        let prefix = isNegativeAmount ? "pago de" : "ingreso de"
        guard !isHidden, let cents = lastAmountCents else { return "\(prefix) importe oculto" }
        return "\(prefix) \(formatEUR(abs(cents)))"
    }
    /// Solo con saldo: "estimado" marca que sale de sumar movimientos, no del banco.
    var showsEstimated: Bool { estimated && showsBalance }
    var spokenBalance: String {
        guard showsBalance else { return "Saldo de \(bankName) sin configurar" }
        if isHidden || balanceCents == nil { return "Saldo oculto en \(bankName)" }
        return "Te quedan \(showsEstimated ? "unos " : "")\(balanceText) en \(bankName)"
    }
    var material: CardMaterial { bankID?.material ?? .all }
}

/// N2: las cifras de la Live Activity cambian con el muelle `snap` del kit, sobre `numericText`. m-11: a intensidad
/// Expresivo, como el resto de las extensiones (la Live Activity no tiene `\.motion`).
private let liveSpring = Theme.Motion.expressive(Theme.Motion.snapSpec)

/// Logo del comercio (si va en la app) o, si no, el del banco; sin ninguno, una ficha con el símbolo del pago.
private struct ActivityLogo: View {
    let state: MovementActivityAttributes.ContentState
    var size: CGFloat = 40
    /// Si no es nil, expone el logo a VoiceOver con esta etiqueta (compactLeading / minimal de Dynamic Island).
    var accessibleLabel: String? = nil

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.25, style: .continuous)
        Group {
            if let image = image {
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .background(Color.white)
            } else {
                Image(systemName: state.isIncome ? "arrow.down.left" : "creditcard")
                    .font(.system(size: size * 0.45, weight: .medium))
                    .foregroundStyle(Theme.monogram)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.raised)
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay(shape.strokeBorder(.white.opacity(0.1), lineWidth: 0.5))
        .accessibilityHidden(accessibleLabel == nil)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibleLabel ?? "")
    }

    private var image: UIImage? {
        if let domain = state.logoDomain, let logo = BundledLogos.image(domain: domain) { return logo }
        return state.bankID.flatMap { BundledLogos.image(domain: $0.logoDomain) }
    }
}

/// Cifra animada de la Dynamic Island que respeta Reducir movimiento.
private struct IslandAnimatedText<V: Equatable>: View {
    let text: String
    let transition: ContentTransition
    let value: V
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Text(text)
            .contentTransition(reduceMotion ? .identity : transition)
            .animation(reduceMotion ? nil : liveSpring, value: value)
    }
}

struct MovementLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: MovementActivityAttributes.self) { context in
            LockScreenView(state: context.state, stale: context.isStale)
                .widgetURL(MovementActivityAttributes.tapURL)
                .activityBackgroundTint(Theme.canvas)
                .activitySystemActionForegroundColor(Theme.label)
        } dynamicIsland: { context in
            let state = context.state
            let stale = context.isStale
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    ActivityLogo(state: state, size: 44)
                        .padding(.leading, 4)
                        .opacity(stale ? 0.6 : 1)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    IslandAnimatedText(text: state.signedAmount, transition: state.amountTransition, value: state.lastAmountCents)
                        .font(Theme.font(size: 17, weight: .semibold))
                        .foregroundStyle(stale ? Theme.label2 : state.amountColor)
                        .privacySensitive()
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .padding(.trailing, 4)
                        .frame(maxHeight: .infinity)
                        .accessibilityLabel(state.spokenAmount)
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(stale ? "Último movimiento" : state.headline)
                        .font(Theme.font(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.label)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                if state.showsBalance {
                                    Text("Te quedan\(state.showsEstimated ? " unos" : "")")
                                        .font(Theme.font(size: 13))
                                        .foregroundStyle(Theme.label2)
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.75)
                                }
                                IslandAnimatedText(text: state.balanceText, transition: state.balanceTransition, value: state.balanceCents)
                                    .font(Theme.font(size: state.showsBalance ? 26 : 15, weight: .semibold))
                                    .tracking(state.showsBalance ? -0.5 : 0)
                                    .foregroundStyle(stale || !state.showsBalance ? Theme.label2 : Theme.label)
                                    .privacySensitive()
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.6)
                                    .layoutPriority(1)
                                Spacer(minLength: 4)
                                Text(state.bankName)
                                    .font(Theme.font(size: 13))
                                    .foregroundStyle(Theme.label2)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.75)
                            }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("\(state.spokenBalance).\(state.face.spokenExtras)")
                            if state.face.islandFooter == nil {
                                DismissIslandButton(accessibilityText: "Quitar de la Isla Dinámica")
                            }
                        }
                        if let footer = state.face.islandFooter {
                            Rectangle()
                                .fill(.white.opacity(0.10))
                                .frame(height: 0.5)
                            HStack(spacing: 8) {
                                Text(footer)
                                    .font(Theme.font(size: 12, weight: .medium))
                                    .foregroundStyle(Theme.label2)
                                    .privacySensitive()
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.75)
                                    .accessibilityHidden(true)
                                Spacer(minLength: 4)
                                DismissIslandButton(accessibilityText: "Quitar de la Isla Dinámica")
                            }
                        }
                    }
                    .padding(.horizontal, 6)
                }
            } compactLeading: {
                // N2: si cambia el comercio, su logo entra creciendo desde 0,7.
                ActivityLogo(state: state, size: 22, accessibleLabel: state.headline)
                    .id(state.logoDomain ?? state.bank)
                    .transition(.scale(scale: 0.7).combined(with: .opacity))
                    .opacity(stale ? 0.5 : 1)
            } compactTrailing: {
                IslandAnimatedText(text: state.compactAmount, transition: state.amountTransition, value: state.lastAmountCents)
                    .font(Theme.font(size: 14, weight: .semibold))
                    .foregroundStyle(stale ? Theme.label2 : state.amountColor)
                    .privacySensitive()
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .accessibilityLabel(state.spokenAmount)
            } minimal: {
                ActivityLogo(state: state, size: 22, accessibleLabel: state.headline)
                    .opacity(stale ? 0.5 : 1)
            }
            .widgetURL(MovementActivityAttributes.tapURL)
            .keylineTint(Theme.label2)
        }
    }
}

/// Pantalla bloqueada: el logo, el comercio y el importe arriba; debajo, grande, lo que te queda en ese banco,
/// sobre el titanio del banco. Caducada, no se apaga entera (fallaría el contraste): las cifras pasan a gris.
private struct LockScreenView: View {
    let state: MovementActivityAttributes.ContentState
    let stale: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .headline) private var headlineSize: CGFloat = 17
    @ScaledMetric(relativeTo: .subheadline) private var subSize: CGFloat = 13
    @ScaledMetric(relativeTo: .title3) private var amountSize: CGFloat = 20
    @ScaledMetric(relativeTo: .title) private var balanceSize: CGFloat = 30
    @ScaledMetric(relativeTo: .caption) private var extraSize: CGFloat = 12

    var body: some View {
        ZStack(alignment: .topTrailing) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 12) {
                    ActivityLogo(state: state, size: 40)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(state.headline)
                            .font(Theme.font(size: headlineSize, weight: .semibold))
                            .foregroundStyle(stale ? Theme.label2 : Theme.label)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                        Text(stale ? "Último movimiento" : state.bankName)
                            .font(Theme.font(size: subSize))
                            .foregroundStyle(Theme.card2)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Text(state.signedAmount)
                        .font(Theme.font(size: amountSize, weight: .semibold))
                        .foregroundStyle(stale ? Theme.label2 : state.amountColor)
                        .privacySensitive()
                        .contentTransition(reduceMotion ? .identity : state.amountTransition)
                        .animation(reduceMotion ? nil : liveSpring, value: state.lastAmountCents)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .layoutPriority(1)
                        .padding(.trailing, 32)
                }
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if state.showsBalance {
                        Text("Te quedan\(state.showsEstimated ? " unos" : "")")
                            .font(Theme.font(size: subSize))
                            .foregroundStyle(Theme.card2)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    Text(state.balanceText)
                        .font(Theme.font(size: state.showsBalance ? balanceSize : headlineSize, weight: .semibold))
                        .tracking(state.showsBalance ? -0.6 : 0)
                        .foregroundStyle(stale || !state.showsBalance ? Theme.label2 : Theme.label)
                        .privacySensitive()
                        .contentTransition(reduceMotion ? .identity : state.balanceTransition)
                        .animation(reduceMotion ? nil : liveSpring, value: state.balanceCents)
                        .minimumScaleFactor(0.6)
                        .lineLimit(1)
                        .layoutPriority(1)
                    if state.showsBalance {
                        Text("en \(state.bankName)")
                            .font(Theme.font(size: subSize))
                            .foregroundStyle(Theme.card2)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.top, 12)
                if !state.face.extraLines.isEmpty {
                    Rectangle()
                        .fill(.white.opacity(0.10))
                        .frame(height: 0.5)
                        .padding(.top, 10)
                        .padding(.bottom, 8)
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(Array(state.face.extraLines.enumerated()), id: \.offset) { _, line in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(line.label)
                                    .font(Theme.font(size: extraSize))
                                    .foregroundStyle(Theme.card2)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                                Spacer(minLength: 8)
                                Text(line.value)
                                    .font(Theme.font(size: extraSize, weight: .semibold))
                                    .foregroundStyle(stale ? Theme.label2 : Theme.label)
                                    .privacySensitive()
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.75)
                                    .layoutPriority(1)
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(state.headline), \(state.spokenAmount). \(state.spokenBalance).\(state.face.spokenExtras)\(stale ? " Último movimiento." : "")")

            DismissIslandButton(accessibilityText: "Quitar actividad en directo")
                .padding(.top, 8)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(state.material.gradient)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityElement(children: .contain)
    }
}

/// Botón discreto `×` para quitar la Live Activity en un toque sin abrir Onyx (`DismissLiveActivityIntent`).
private struct DismissIslandButton: View {
    let accessibilityText: String

    var body: some View {
        Button(intent: DismissLiveActivityIntent()) {
            Image(systemName: "xmark")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(Theme.label2)
                .frame(width: 24, height: 24)
                .background(.white.opacity(0.14), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityText)
    }
}
