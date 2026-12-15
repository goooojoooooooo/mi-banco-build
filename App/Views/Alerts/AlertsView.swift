import SwiftUI
import MiBancoCore

/// Avisos: arriba lo que merece tu atención (`insights` del snapshot), debajo qué quieres que te avise
/// (un interruptor por regla, con su umbral cuando lo tiene) y los comercios silenciados.
/// Todo lee del snapshot y escribe por `LedgerModel` (mutaciones de Core).
struct AlertsView: View {
    let model: LedgerModel
    var isVisible = false
    /// Abre la hoja de un movimiento (la presenta `RootView`).
    let onOpen: (UUID) -> Void
    var onMorningRuleChanged: () -> Void = {}

    /// El movimiento del kit: intensidad, cámara lenta y Reducir movimiento (el del sistema o el forzado para grabar).
    @Environment(\.motion) private var motion
    /// El cambio de pestaña que anuncia `RootView`: juega la entrada.
    @Environment(\.tabEntrance) private var tabEntrance
    /// Al entrar en la pestaña, los avisos llegan uno tras otro desde la derecha.
    @State private var entrance = Entrance()

    var body: some View {
        #if DEBUG
        if !isVisible { let _ = FluidezProbe.shared.noteHiddenTab("avisos") }
        #endif
        // Fluidez pro (punto 2): oculta no observa `model.snapshot`; al volverse visible lee `alertsSlice` en el mismo fotograma.
        let slice = isVisible ? model.alertsSlice : model.peekAlertsSlice()
        #if DEBUG
        // Animaciones (`-MiBancoDemoAnimNoInsights`): Avisos sin novedades, para ver el vacío con su sello.
        let insights = DemoMode.animHidesInsights ? [] : slice.insights
        #else
        let insights = slice.insights
        #endif
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if insights.isEmpty {
                            AlertsEmptyState()
                                .tabGroupEntrance(0)
                        } else {
                            GroupHeader("Novedades")
                                .tabGroupEntrance(0)
                            VStack(spacing: 0) {
                                ForEach(Array(insights.enumerated()), id: \.element.id) { index, insight in
                                    InsightRow(insight: insight, isLast: index == insights.count - 1, onOpen: onOpen)
                                        // Cada aviso entra desde 40 pt a la derecha, uno tras otro.
                                        .motionEntrance(1 + index, rise: 0, slide: 40)
                                        .transition(motion.reduce
                                            ? AnyTransition.opacity
                                            : AnyTransition.asymmetric(insertion: AnyTransition.move(edge: .top).combined(with: .opacity),
                                                                       removal: AnyTransition.opacity))
                                }
                            }
                            .background(Theme.grouped, in: RoundedRectangle(cornerRadius: Theme.Radius.group, style: .continuous))
                            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.group, style: .continuous))
                            .padding(.horizontal, 16)
                        }

                        AlertRules(
                            model: model,
                            settings: slice.alertSettings,
                            mutedCount: slice.mutedList.count,
                            onMorningRuleChanged: onMorningRuleChanged
                        )
                            .id(AlertsAnchor.rules)
                            .tabGroupEntrance(min(1 + insights.count, 8))

                        Text("Todo se calcula en tu iPhone con tus movimientos. Nada sale del teléfono.")
                            .titan(.meta)
                            .foregroundStyle(Theme.label3)
                            .padding(.horizontal, 36)
                            .padding(.top, 8)
                    }
                    // Solo la lista corta de avisos (≤ 12) anima su cambio; los avisos nuevos entran desde arriba.
                    .animation(motion.reduce ? motion.fade : motion.calmAnimation(.row), value: insights.map(\.id))
                    .padding(.bottom, Theme.Space.section)
                }
                .scrollIndicators(.hidden)
                .scrollDismissesKeyboard(.interactively)
                .background(Theme.canvas.ignoresSafeArea())
                .nyxDockInset()
                .navigationTitle("Avisos")
                .navigationDestination(for: AlertsAnchor.self) { _ in
                    MutedMerchantsView(model: model)
                }
                #if DEBUG
                .overlay(alignment: .bottomLeading) { AnimProbeView() }
                .task {
                    guard DemoMode.isActive, DemoMode.showsAlertRules else { return }
                    try? await Task.sleep(for: .seconds(1.2))
                    withAnimation(Theme.Motion.reveal) { proxy.scrollTo(AlertsAnchor.rules, anchor: .top) }
                }
                #endif
            }
        }
        .environment(\.entrance, entrance)
        // Al elegir la pestaña (`tabEntrance` de `RootView`, no `isVisible`): los grupos entran con el kit
        // (`.tabGroupEntrance`) y los avisos, además, desde 40 pt a la derecha uno tras otro (S6).
        .onChange(of: tabEntrance) { _, now in
            if !now.suppressed, now.token > 0 { playEntrance() }
        }
        .onChange(of: isVisible, initial: true) { _, visible in
            model.setAlertsVisible(visible)
        }
    }

    /// La entrada por capas: los grupos llegan uno tras otro durante 1,2 s del kit. Con Reducir movimiento no hay entrada.
    private func playEntrance() {
        guard !motion.reduce else { return }
        let token = entrance.token + 1
        entrance = Entrance(token: token, active: true, scope: .assembly)
        let window = motion.seconds(MotionEntranceWindow.seconds)
        Task {
            try? await Task.sleep(for: .seconds(window))
            if entrance.token == token { entrance.active = false }
        }
    }
}

/// Fluidez pro (punto 2): Avisos oculto no se reevalúa cuando `RootView` cambia (hojas, insignias, avisos).
extension AlertsView: Equatable {
    nonisolated static func == (a: AlertsView, b: AlertsView) -> Bool {
        MainActor.assumeIsolated {
            a.model === b.model && a.isVisible == b.isVisible
        }
    }
}

/// Anclas de la pantalla: el bloque de reglas (para desplazarse hasta él) y la pantalla de comercios silenciados.
enum AlertsAnchor: Hashable {
    case rules, muted
}

/// Cabecera de grupo ("Novedades", "Qué quieres que te avise").
struct GroupHeader: View {
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title)
            .titan(.header)
            .foregroundStyle(Theme.label3)
            .padding(.horizontal, 36)
            .padding(.top, 4)
            .padding(.bottom, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Un aviso

/// Un aviso: icono con el color de su gravedad (ámbar = atención, verde = dinero que entra), título (su importe cuenta),
/// detalle y cuándo. Con un movimiento detrás, tocarlo abre su hoja.
private struct InsightRow: View {
    let insight: Insight
    let isLast: Bool
    let onOpen: (UUID) -> Void

    @Environment(AppPreferences.self) private var preferences

    var body: some View {
        if let id = insight.movementID {
            Button { onOpen(id) } label: { content(chevron: true) }
                .buttonStyle(RowPressStyle(background: Theme.raised))
                .accessibilityHint("Abre el movimiento")
        } else {
            content(chevron: false)
        }
    }

    private func content(chevron: Bool) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 34, height: 34)
                .background(tint.opacity(insight.severity == .info ? 0 : 0.14), in: .rect(cornerRadius: 9, style: .continuous))
                .background(Theme.raised, in: .rect(cornerRadius: 9, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                RollingSentence(text: insight.title, hidden: preferences.privateMode)
                    .titan(.option)
                    .foregroundStyle(Theme.label)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail = insight.detail {
                    Text(preferences.privateMode ? maskingAmounts(detail) : detail)
                        .titan(.subtitle)
                        .contentTransition(.identity)
                        .privacySensitive()
                        .foregroundStyle(Theme.label3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Spacer(minLength: 8)
            HStack(spacing: 6) {
                Text(when)
                    .titan(.meta)
                    .foregroundStyle(Theme.label3)
                    .lineLimit(1)
                    .fixedSize()
                if chevron {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.passive)
                        .accessibilityHidden(true)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .frame(minHeight: 60)
        .contentShape(Rectangle())
        .overlay(alignment: .bottom) {
            Rectangle().fill(Theme.separator).frame(height: 0.5).padding(.leading, 64).opacity(isLast ? 0 : 1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    private var spoken: String {
        let hidden = preferences.privateMode
        let title = hidden ? maskingAmounts(insight.title, with: "importe oculto") : insight.title
        let detail = insight.detail.map { hidden ? maskingAmounts($0, with: "importe oculto") : $0 }
        return [severityWord, title, detail, when].compactMap { $0 }.joined(separator: ". ")
    }

    private var tint: Color {
        switch insight.severity {
        case .warning: Theme.warning
        case .positive: Theme.income
        case .info: Theme.monogram
        }
    }

    private var severityWord: String? {
        switch insight.severity {
        case .warning: "Atención"
        case .positive, .info: nil
        }
    }

    private var symbol: String { insight.kind.symbol }

    /// "hoy", "ayer", "mañana", "17 nov".
    private var when: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(insight.date) { return "hoy" }
        if calendar.isDateInYesterday(insight.date) { return "ayer" }
        if calendar.isDateInTomorrow(insight.date) { return "mañana" }
        return DateText.day(insight.date)
    }
}

extension InsightKind {
    /// Símbolo del aviso (fila de Avisos).
    var symbol: String {
        switch self {
        case .lowBalance: "battery.25"
        case .largePayment: "exclamationmark.circle"
        case .unusualPayment: "waveform.path.ecg"
        case .salary: "briefcase"
        case .largeIncome: "arrow.down.circle"
        case .duplicateCharge: "square.on.square"
        case .subscriptionUpcoming: "calendar"
        case .subscriptionPriceChange: "arrow.up.right"
        case .spendingPace: "gauge.with.dots.needle.33percent"
        case .weeklyDigest: "doc.text"
        case .budgetWarning: "gauge.with.dots.needle.67percent"
        case .budgetExceeded: "exclamationmark.triangle"
        }
    }
}

/// Una frase con un importe dentro ("Pago grande: 320,00 € en MediaMarkt"): el importe es un `RollingAmount` (rueda desde
/// 0 la primera vez que se ve y al entrar en la pestaña, y del valor anterior al nuevo si cambia); el resto del texto no se
/// mueve. La frase se parte en palabras y se coloca como un párrafo (`ParagraphFlow`), así el importe puede ir en medio y
/// la frase sigue saltando de línea donde le toca. Con el modo privado no se monta ninguna cifra: la frase es un texto con
/// la máscara del kit («•••,•• €») en el sitio del importe y «•••» en cualquier otro. Sin importe, es un texto normal.
/// Quien la usa pone la etiqueta de VoiceOver de la fila entera.
private struct RollingSentence: View {
    let text: String
    let hidden: Bool

    var body: some View {
        if hidden {
            // Ninguna cifra montada: un texto normal con la máscara del kit en el sitio del importe.
            Text(masked)
        } else if let split = AmountSplit(text) {
            AmountSentence(pieces: SentencePieces(split)) {
                // Dentro de una frase: si el ojo se cierra con la cifra montada, la máscara solo ocupa lo que mide.
                RollingAmount(cents: split.cents, inline: true)
            }
        } else {
            Text(text)
                .privacySensitive()
        }
    }

    /// "Pago grande: •••,•• € en MediaMarkt": la máscara del kit donde iba el importe y «•••» en los demás.
    private var masked: String {
        guard let split = AmountSplit(text) else { return maskingAmounts(text) }
        return maskingAmounts(split.prefix) + maskedEUR(split.cents, sign: false) + maskingAmounts(split.suffix)
    }
}

/// Una frase con un importe dentro, colocada como un párrafo (`ParagraphFlow`): las palabras de antes, el importe con lo
/// que va pegado a él (un punto, una coma: no se separa al saltar de línea) y las palabras de después. La usan los
/// avisos y la previsión de Gasto (una sola vista para las dos, menor m-8 del lote 3).
struct AmountSentence<Amount: View>: View {
    let pieces: SentencePieces
    @ViewBuilder let amount: Amount

    var body: some View {
        ParagraphFlow {
            ForEach(Array(pieces.before.enumerated()), id: \.offset) { _, word in
                Text(word)
            }
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                amount
                if !pieces.glue.isEmpty { Text(pieces.glue) }
            }
            ForEach(Array(pieces.after.enumerated()), id: \.offset) { _, word in
                Text(word)
            }
        }
    }
}

/// Las piezas de una frase con importe: las palabras de antes (cada una con su espacio detrás), lo que va pegado al
/// importe (hasta el primer espacio, incluido) y las palabras de después.
struct SentencePieces: Equatable {
    let before: [String]
    let glue: String
    let after: [String]

    init(_ split: AmountSplit) {
        self.init(prefix: split.prefix, suffix: split.suffix)
    }

    /// Lo que va antes y después del importe (también para frases de euros enteros, como la previsión de Gasto).
    init(prefix: String, suffix: String) {
        before = Self.words(prefix)
        if let space = suffix.firstIndex(of: " ") {
            let cut = suffix.index(after: space)
            glue = String(suffix[..<cut])
            after = Self.words(String(suffix[cut...]))
        } else {
            glue = suffix
            after = []
        }
    }

    /// "Pago grande: " -> ["Pago ", "grande: "]. Solo parte por el espacio normal: «9,99 €» (espacio duro) no se parte.
    static func words(_ text: String) -> [String] {
        var out: [String] = []
        var current = ""
        for ch in text {
            current.append(ch)
            if ch == " " {
                out.append(current)
                current = ""
            }
        }
        if !current.isEmpty { out.append(current) }
        return out
    }
}

/// Coloca sus piezas como las palabras de un párrafo: una tras otra y, cuando la siguiente no cabe, en la línea de
/// abajo, alineadas sobre la misma línea de base. Una pieza más ancha que la línea recibe el ancho de la línea.
/// También la usa la cabecera de Suscripciones («… al mes · … al año»): un solo juego de vistas que salta de línea.
/// Redondea hacia arriba en `sizeThatFits` y usa una pequeña tolerancia al colocar para que el redondeo a píxel físico
/// nunca empuje la última palabra a una línea extra fuera del alto reservado (sin pisar la frase de abajo).
struct ParagraphFlow: Layout {
    private struct Row {
        var range: Range<Int>
        var width: CGFloat
        var ascent: CGFloat
        var descent: CGFloat
    }

    private func proposal(for subview: LayoutSubview, width: CGFloat) -> ProposedViewSize {
        let natural = subview.sizeThatFits(.unspecified)
        return natural.width > width ? ProposedViewSize(width: width, height: nil) : .unspecified
    }

    private func baseline(of dimensions: ViewDimensions) -> CGFloat {
        let raw = dimensions[.firstTextBaseline]
        if raw.isFinite, raw >= 0, raw <= dimensions.height { return raw }
        return dimensions.height
    }

    private func rows(width: CGFloat, subviews: Subviews, wrapEpsilon: CGFloat) -> [Row] {
        var rows: [Row] = []
        var row = Row(range: 0..<0, width: 0, ascent: 0, descent: 0)
        for index in subviews.indices {
            let dimensions = subviews[index].dimensions(in: proposal(for: subviews[index], width: width))
            if row.range.count > 0, row.width + dimensions.width > width + wrapEpsilon {
                rows.append(row)
                row = Row(range: index..<index, width: 0, ascent: 0, descent: 0)
            }
            let base = baseline(of: dimensions)
            row.range = row.range.lowerBound..<(index + 1)
            row.width += dimensions.width
            row.ascent = max(row.ascent, base)
            row.descent = max(row.descent, dimensions.height - base)
        }
        if row.range.count > 0 { rows.append(row) }
        return rows
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let limit = proposal.width ?? .infinity
        let lines = rows(width: limit, subviews: subviews, wrapEpsilon: 0)
        let widest = ceil(lines.map(\.width).max() ?? 0)
        return CGSize(
            width: limit.isFinite ? min(limit, widest) : widest,
            height: ceil(lines.reduce(0) { $0 + $1.ascent + $1.descent })
        )
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let limit = max(bounds.width, proposal.width ?? bounds.width)
        var y = bounds.minY
        for row in rows(width: limit, subviews: subviews, wrapEpsilon: 0.5) {
            var x = bounds.minX
            for index in row.range {
                let prop = self.proposal(for: subviews[index], width: limit)
                let dimensions = subviews[index].dimensions(in: prop)
                let base = baseline(of: dimensions)
                subviews[index].place(
                    at: CGPoint(x: x, y: y + row.ascent - base),
                    anchor: .topLeading, proposal: prop)
                x += dimensions.width
            }
            y += row.ascent + row.descent
        }
    }
}

/// El primer importe de una frase ("1.450,00 €"), separado del texto de antes y de después.
struct AmountSplit: Equatable {
    let prefix: String
    let cents: Int
    let suffix: String

    init?(_ text: String) {
        let chars = Array(text)
        var i = 0
        while i < chars.count {
            guard chars[i].isASCII, chars[i].isNumber else {
                i += 1
                continue
            }
            var j = i
            while j < chars.count, chars[j].isASCII, chars[j].isNumber || chars[j] == "." || chars[j] == "," { j += 1 }
            let run = String(chars[i..<j])
            let followedByEuro = j + 1 < chars.count && (chars[j] == "\u{00A0}" || chars[j] == " ") && chars[j + 1] == "€"
            if followedByEuro, let comma = run.lastIndex(of: ","), run.distance(from: comma, to: run.endIndex) == 3 {
                let digits = run.filter { $0 != "." && $0 != "," }
                if let cents = Int(digits) {
                    prefix = String(chars[..<i])
                    self.cents = cents
                    suffix = String(chars[(j + 2)...])
                    return
                }
            }
            i = j
        }
        return nil
    }
}

/// "Pago grande: 320,00 € en MediaMarkt" -> "Pago grande: ••• € en MediaMarkt" (modo privado).
/// Con `replacement`, sustituye también el "€" (para VoiceOver: "importe oculto").
/// `everyNumber`: para textos de banco sin formato conocido ("12,50EUR", "-12.50 €"): oculta cualquier cifra.
func maskingAmounts(_ text: String, with replacement: String? = nil, everyNumber: Bool = false) -> String {
    let chars = Array(text)
    var out = ""
    var i = 0
    while i < chars.count {
        guard chars[i].isASCII, chars[i].isNumber else {
            out.append(chars[i])
            i += 1
            continue
        }
        var j = i
        while j < chars.count, chars[j].isASCII, chars[j].isNumber || chars[j] == "." || chars[j] == "," { j += 1 }
        let followedByEuro = j + 1 < chars.count && (chars[j] == "\u{00A0}" || chars[j] == " ") && chars[j + 1] == "€"
        let percentSpaceLen: Int
        if j < chars.count && chars[j] == "%" {
            percentSpaceLen = 1
        } else if j + 1 < chars.count && (chars[j] == "\u{00A0}" || chars[j] == " ") && chars[j + 1] == "%" {
            percentSpaceLen = 2
        } else {
            percentSpaceLen = 0
        }
        let followedByPercent = percentSpaceLen > 0
        if everyNumber && !followedByEuro && !followedByPercent {
            out += replacement ?? "•••"
        } else if followedByEuro {
            if let replacement {
                out += replacement
                j += 2
            } else {
                out += "•••"
            }
        } else if followedByPercent {
            if let replacement {
                out += replacement
                j += percentSpaceLen
            } else {
                out += "•••"
            }
        } else {
            out += String(chars[i..<j])
        }
        i = j
    }
    return out
}

private struct AlertsEmptyState: View {
    #if DEBUG
    @State private var counted = false
    #endif

    var body: some View {
        VStack(spacing: Theme.Space.row) {
            // Animaciones (ronda «vídeos»): el sello se queda y su ✓ se traza una vez al aparecer este vacío (`DrawnCheck`:
            // su técnica y sus tiempos del kit; con Reducir movimiento, entero). Cambiar de pestaña no lo vuelve a trazar:
            // la vista sigue montada y el ✓ ya está dibujado. Un vacío nuevo (tras haber avisos) sí lo traza otra vez.
            ZStack {
                Image(systemName: "seal")
                    .font(.system(size: 34, weight: .regular))
                    .foregroundStyle(Theme.passive)
                DrawnCheck(color: Theme.passive)
                    .frame(width: 18, height: 18)
            }
            .accessibilityHidden(true)
            #if DEBUG
            .onAppear {
                guard !counted else { return }
                counted = true
                AnimProbe.shared.sealDraws += 1
            }
            #endif
            Text("Todo en orden. Aquí verás lo que merece tu atención.")
                .titan(.callout)
                .foregroundStyle(Theme.label2)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 48)
        .padding(.top, 56)
        .padding(.bottom, 40)
    }
}
