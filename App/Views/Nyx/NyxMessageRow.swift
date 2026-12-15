import SwiftUI
import MiBancoCore

/// Una tarjeta de mensaje de Nyx (en «Para tener en cuenta» o en «Lo que he visto»).
/// - Con el ojo cerrado no expone ningún dígito, ni «€», ni «%» ni en pantalla ni en VoiceOver.
/// - Las cifras usan `.contentTransition(.identity)` y `.privacySensitive()`.
/// - En tamaños de accesibilidad, los botones pasan debajo del texto en columna sin recortar.
struct NyxMessageRow: View {
    let entryID: String
    let message: NyxMessage
    var delivery: NyxDelivery? = nil
    let hidden: Bool
    let actions: [NyxAction]
    let actionTitles: [String]
    var undoState: NyxUndoState? = nil
    var showDismiss: Bool = true
    var isHighlighted: Bool = false
    var containerID: String? = nil
    var onAction: (NyxAction) -> Void
    var onDismiss: () -> Void
    var onUndo: () -> Void = {}
    var listenAction: (() -> Void)? = nil
    var isListening: Bool = false

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.motion) private var motion

    private var displayTitle: String {
        hidden ? nyxNotificationText(message, hidden: true).title : message.title
    }

    private var accessibleDescription: String {
        "\(displayTitle). \(nyxDisplayText(message, hidden: hidden))"
    }

    private var accentColor: Color {
        switch message.priority {
        case .urgent: Theme.warning
        case .normal: Theme.label
        case .quiet: Theme.label2
        }
    }

    var body: some View {
        Group {
            if let undo = undoState {
                undoContent(undo)
            } else {
                messageContent
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            isHighlighted ? Theme.raised : Theme.grouped,
            in: RoundedRectangle(cornerRadius: Theme.Radius.group, style: .continuous)
        )
        .overlay {
            if isHighlighted {
                RoundedRectangle(cornerRadius: Theme.Radius.group, style: .continuous)
                    .stroke(Theme.label3.opacity(0.45), lineWidth: 1)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(undoState?.confirmationText ?? accessibleDescription)
        .accessibilityIdentifier(containerID ?? "nyx-message-\(entryID)")
    }

    private var pillBackground: Color {
        isHighlighted ? Theme.chipFill : Theme.raised
    }

    private func undoContent(_ undo: NyxUndoState) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            Text(undo.confirmationText)
                .titan(.callout)
                .foregroundStyle(Theme.label2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)

            Button(action: onUndo) {
                Text("Deshacer")
                    .titan(.captionStrong)
                    .foregroundStyle(Theme.canvas)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
                    .background(Theme.label, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.pressable)
            .accessibilityLabel("Deshacer")
            .accessibilityIdentifier("nyx-undo")
        }
    }

    private var messageContent: some View {
        let headerLayout = typeSize >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
        let buttonsLayout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(NyxActionsFlow(spacing: 8))

        return VStack(alignment: .leading, spacing: 10) {
            headerLayout {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Circle()
                        .fill(accentColor)
                        .frame(width: 7, height: 7)
                        .accessibilityHidden(true)

                    Text(displayTitle)
                        .titan(.cardTitle)
                        .foregroundStyle(Theme.label)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentTransition(.identity)
                        .privacySensitive()
                }

                if let listenAction {
                    Button(action: listenAction) {
                        HStack(spacing: 4) {
                            Image(systemName: isListening ? "stop.fill" : "speaker.wave.2")
                                .font(.system(size: 12, weight: .semibold))
                                .accessibilityHidden(true)
                            Text(isListening ? "Parar" : "Escuchar")
                                .titan(.meta)
                                .lineLimit(1)
                                .fixedSize()
                        }
                        .foregroundStyle(Theme.label2)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .frame(minHeight: 44)
                        .background(pillBackground, in: Capsule())
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.pressable)
                    .accessibilityLabel(isListening ? "Parar" : "Escuchar")
                    .accessibilityIdentifier("nyx-listen-focus")
                }
            }

            if hidden {
                Text(nyxDisplayText(message, hidden: true))
                    .titan(.callout)
                    .foregroundStyle(Theme.label2)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.identity)
                    .privacySensitive()
                    .accessibilityLabel(nyxDisplayText(message, hidden: true))
                    // Ronda 1 (m-5): la acción «Descartar» de VoiceOver va en el texto, que sí se enfoca (el contenedor no).
                    .modifier(NyxDismissAccessibilityAction(enabled: showDismiss && undoState == nil, onDismiss: onDismiss))
            } else {
                Text(BriefingLineView.attributed(parts: message.open, overrideFirstAmount: nil, baseColor: Theme.label2))
                    .titan(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.identity)
                    .privacySensitive()
                    .accessibilityLabel(nyxDisplayText(message, hidden: false))
                    // Ronda 1 (m-5): la acción «Descartar» de VoiceOver va en el texto, que sí se enfoca (el contenedor no).
                    .modifier(NyxDismissAccessibilityAction(enabled: showDismiss && undoState == nil, onDismiss: onDismiss))
            }

            if let delivery {
                Text(delivery.spanishFooter)
                    .titan(.meta)
                    .foregroundStyle(Theme.label3)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !actions.isEmpty || showDismiss {
                buttonsLayout {
                    ForEach(Array(actions.enumerated()), id: \.offset) { index, action in
                        let title = index < actionTitles.count
                            ? actionTitles[index]
                            : nyxActionTitle(action, hidden: hidden)
                        Button {
                            onAction(action)
                        } label: {
                            Text(title)
                                .titan(.captionStrong)
                                .foregroundStyle(index == 0 ? Theme.canvas : Theme.label)
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .frame(minHeight: 44)
                                .background(index == 0 ? Theme.label : pillBackground, in: Capsule())
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.pressable)
                        .accessibilityLabel(title)
                        .accessibilityIdentifier("nyx-action-\(entryID)-\(index)")
                    }

                    if showDismiss {
                        Button(action: onDismiss) {
                            Text("Descartar")
                                .titan(.captionStrong)
                                .foregroundStyle(Theme.label2)
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .frame(minHeight: 44)
                                .background(pillBackground, in: Capsule())
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.pressable)
                        .accessibilityLabel("Descartar")
                        .accessibilityIdentifier("nyx-dismiss-\(entryID)")
                    }
                }
                .padding(.top, 2)
            }
        }
    }
}

private struct NyxDismissAccessibilityAction: ViewModifier {
    let enabled: Bool
    let onDismiss: () -> Void

    func body(content: Content) -> some View {
        if enabled {
            content.accessibilityAction(named: "Descartar", onDismiss)
        } else {
            content
        }
    }
}

/// Coloca las cápsulas de acción de Nyx en fila y baja a la línea siguiente las que no caben en el ancho disponible.
private struct NyxActionsFlow: Layout {
    var spacing: CGFloat = 8

    private struct Row {
        var range: Range<Int>
        var width: CGFloat
        var height: CGFloat
    }

    private func proposal(for subview: LayoutSubview, width: CGFloat) -> ProposedViewSize {
        let natural = subview.sizeThatFits(.unspecified)
        return natural.width > width ? ProposedViewSize(width: width, height: nil) : .unspecified
    }

    private func rows(width: CGFloat, subviews: Subviews, wrapEpsilon: CGFloat = 0) -> [Row] {
        var result: [Row] = []
        var row = Row(range: 0..<0, width: 0, height: 0)
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(proposal(for: subviews[index], width: width))
            let added = row.range.isEmpty ? size.width : spacing + size.width
            if !row.range.isEmpty, row.width + added > width + wrapEpsilon {
                result.append(row)
                row = Row(range: index..<(index + 1), width: size.width, height: size.height)
            } else {
                row.range = row.range.isEmpty ? index..<(index + 1) : row.range.lowerBound..<(index + 1)
                row.width += added
                row.height = max(row.height, size.height)
            }
        }
        if !row.range.isEmpty { result.append(row) }
        return result
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let limit = proposal.width ?? .infinity
        let lines = rows(width: limit, subviews: subviews)
        let widest = ceil(lines.map(\.width).max() ?? 0)
        let totalHeight = lines.reduce(0) { $0 + $1.height } + CGFloat(max(0, lines.count - 1)) * spacing
        return CGSize(
            width: limit.isFinite ? min(limit, widest) : widest,
            height: ceil(totalHeight)
        )
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let limit = max(bounds.width, proposal.width ?? bounds.width)
        var y = bounds.minY
        for row in rows(width: limit, subviews: subviews, wrapEpsilon: 0.5) {
            var x = bounds.minX
            for index in row.range {
                let prop = self.proposal(for: subviews[index], width: limit)
                let size = subviews[index].sizeThatFits(prop)
                subviews[index].place(
                    at: CGPoint(x: x, y: y + (row.height - size.height) / 2),
                    anchor: .topLeading,
                    proposal: prop
                )
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }
}
