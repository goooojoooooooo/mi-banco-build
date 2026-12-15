import SwiftUI
import MiBancoCore

/// Una tarjeta del carrusel con sus dos caras. Tocarla la voltea en 3D con peso (muelle de 0,55 s con rebote; a mitad de
/// giro la tarjeta crece un 5 %, se oscurece y un brillo la cruza); detrás: si el saldo es exacto o estimado, desde
/// cuándo, lo gastado este mes y "Editar saldo". La de delante acompaña un poco a la inclinación del teléfono.
struct AccountCardView: View {
    let card: AccountCard
    let balances: [BankID: BalanceInfo]
    var links: [BankID: BankLinkInfo] = [:]
    let total: Int?
    /// La cuenta remunerada de Revolut (estimada), ya dentro de `total`: «Todo» la enseña en su línea para que cuadre.
    var savingsCents: Int? = nil
    /// Remunerada 2: traspasos con la remunerada por confirmar; «Todo» lo dice bajo su línea y lleva a Ajustes › Saldos.
    var savingsToConfirm = 0
    var onOpenSavingsToConfirm: () -> Void = {}
    let monthSpent: Int
    var portfolioSummary: PortfolioSummary? = nil
    var portfolioLastImport: Date? = nil
    let flipped: Bool
    /// La cifra protagonista cuenta desde 0 la primera vez que la tarjeta se ve.
    let revealed: Bool
    /// Cada vez que sube, la tarjeta asoma unos grados y vuelve (la pista de que se puede voltear), tras `peekDelay` s.
    var peek = 0
    var peekDelay = 0.0
    /// La tarjeta de delante: la única que acompaña a la inclinación del teléfono.
    var isFront = false
    let onFlip: () -> Void
    let onEdit: () -> Void
    /// El dedo baja (true) o sube (false) sobre la cara delantera: con eso el carrusel decide levantar la tarjeta.
    var onPressing: (Bool) -> Void = { _ in }
    var onOpenBank: (BankID) -> Void = { _ in }
    var onImportInvestments: () -> Void = {}

    @Environment(\.motion) private var motion

    /// El volteo: 0,55 s con rebote 0,2 (como la maqueta), escalado por la intensidad; con Reducir movimiento, un fundido.
    private var flipAnimation: Animation {
        guard !motion.reduce else { return motion.fade }
        let spec = MotionMath.scaled(SpringSpec(response: 0.55, dampingFraction: 0.8),
                                     level: motion.level, timeMultiplier: motion.timeMultiplier)
        return .spring(response: spec.response, dampingFraction: spec.dampingFraction)
    }

    var body: some View {
        // La cara delantera es un botón (se hunde al tocar); la trasera lleva su propio botón de acción,
        // así que se voltea de vuelta con un toque en cualquier otro sitio.
        ZStack {
            Button(action: onFlip) {
                CardFront(
                    card: card,
                    balances: balances,
                    total: total,
                    savingsCents: savingsCents,
                    savingsToConfirm: savingsToConfirm,
                    portfolioSummary: portfolioSummary,
                    revealed: revealed
                )
            }
            .buttonStyle(CardPressStyle(onPressing: onPressing))
            .accessibilityIdentifier("card-front-\(card.rawValue)")
            // Encima de la cara (no dentro de su botón, que voltea la tarjeta), justo en el hueco que la cara le guarda bajo la
            // línea de la remunerada (`SavingsConfirmLinkAnchor`): mismo sitio y mismo alto con cualquier tamaño de letra.
            .overlayPreferenceValue(SavingsConfirmLinkAnchor.self) { anchor in
                // Solo el enlace se funde al aparecer o irse; el alto de las tarjetas y la lista lo mueve el muelle de
                // Inicio (con Reducir movimiento, sin animar).
                ZStack(alignment: .topLeading) {
                    if card == .all, savingsCents != nil, savingsToConfirm > 0, let anchor {
                        GeometryReader { proxy in
                            let frame = proxy[anchor]
                            SavingsConfirmLink(count: savingsToConfirm, action: onOpenSavingsToConfirm)
                                .frame(width: frame.width, height: frame.height)
                                .offset(x: frame.minX, y: frame.minY)
                        }
                        .transition(.opacity)
                    }
                }
                .animation(motion.fade, value: savingsToConfirm > 0)
            }
            .modifier(FlipFace(angle: flipped ? 180 : 0, isBack: false))

            CardBack(
                card: card,
                balances: balances,
                links: links,
                savingsCents: savingsCents,
                monthSpent: monthSpent,
                portfolioSummary: portfolioSummary,
                portfolioLastImport: portfolioLastImport,
                flipped: flipped,
                onEdit: onEdit,
                onOpenBank: onOpenBank,
                onImportInvestments: onImportInvestments
            )
                .contentShape(.rect(cornerRadius: Theme.Radius.card))
                .onTapGesture(perform: onFlip)
                .modifier(FlipFace(angle: flipped ? 180 : 0, isBack: true))
        }
        .animation(flipAnimation, value: flipped)
        .modifier(FlipPeek(trigger: peek, delay: peekDelay))
        .modifier(TiltedCard(active: isFront && !flipped))
    }
}

/// El botón de la cara delantera: se hunde un poco al tocar (0,985; con Reducir movimiento, solo baja la opacidad) y
/// avisa de cuándo baja y sube el dedo. El aviso sale del propio botón, que ya convive con el scroll del carrusel:
/// así «mantener pulsada» no necesita un gesto aparte.
private struct CardPressStyle: ButtonStyle {
    let onPressing: (Bool) -> Void
    @Environment(\.motion) private var motion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !motion.reduce ? 0.985 : 1)
            .opacity(configuration.isPressed && motion.reduce ? 0.7 : 1)
            .animation(configuration.isPressed ? motion.animation(.pressIn) : motion.calmAnimation(.snap),
                       value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, pressed in onPressing(pressed) }
    }
}

/// Una cara del volteo: gira alrededor del eje Y con perspectiva y solo se ve (y se toca) mientras mira hacia delante.
/// Con peso: de canto (90°) la tarjeta está un 5 % más grande (× el recorrido del nivel), lleva encima una sombra negra
/// del 50 % y un brillo que la cruza de lado a lado durante el giro. Solo cambian escala, giro y opacidades.
/// Con Reducir movimiento no gira ni crece: la cara que se va se apaga del todo y después entra la otra (son caras
/// llenas de texto: fundidas una sobre otra se leerían dos textos a la vez).
private struct FlipFace: ViewModifier, Animatable {
    var angle: Double
    let isBack: Bool
    @Environment(\.motion) private var motion

    nonisolated var animatableData: Double {
        get { angle }
        set { angle = newValue }
    }

    func body(content: Content) -> some View {
        let a = isBack ? angle - 180 : angle
        let facing = abs(a) < 90
        let reduce = motion.reduce
        // 0 con la tarjeta de cara, 1 de canto.
        let edgeOn = reduce ? 0 : abs(sin(angle * .pi / 180))
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
        content
            .overlay {
                ZStack {
                    if motion.richEffects {
                        SheenOverlay(phase: CGFloat(min(max(angle / 180, 0), 1)), tilt: 0)
                            .opacity(edgeOn)
                    }
                    shape.fill(.black.opacity(0.5 * edgeOn))
                }
                .clipShape(shape)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .scaleEffect(1 + 0.05 * motion.level.distanceScale * edgeOn)
            .rotation3DEffect(.degrees(reduce ? 0 : a), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
            .opacity(reduce ? max(0, 1 - abs(a) / 90) : (facing ? 1 : 0))
            .allowsHitTesting(facing)
            .accessibilityHidden(!facing)
    }
}

/// La pista de que la tarjeta se voltea: asoma 8° (× el recorrido del nivel) y vuelve con un rebote suave. Una sola
/// secuencia de fotogramas clave (espera, asoma, vuelve): nada encadenado con temporizadores, y los tiempos salen de
/// `\.motion`. Quien la dispara decide cuándo (una sola vez, la primera vez que se ve Inicio).
private struct FlipPeek: ViewModifier {
    let trigger: Int
    let delay: Double
    @Environment(\.motion) private var motion

    private struct Values {
        var angle = 0.0
    }

    func body(content: Content) -> some View {
        let angle = 8 * min(1.5, motion.level.distanceScale)
        let wait = max(0.01, delay)
        let out = motion.seconds(0.26)
        let spec = MotionMath.scaled(SpringToken.liftOut.base, level: motion.level, timeMultiplier: motion.timeMultiplier)
        let spring = Spring(response: spec.response, dampingRatio: spec.dampingFraction)
        let back = spec.response * 2.2
        content.keyframeAnimator(initialValue: Values(), trigger: trigger) { view, value in
            let _ = ScreenMotion.note(.animation, when: value.angle != 0)
            view.rotation3DEffect(.degrees(value.angle), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
        } keyframes: { _ in
            KeyframeTrack(\.angle) {
                LinearKeyframe(0.0, duration: wait)
                CubicKeyframe(angle, duration: out)
                SpringKeyframe(0.0, duration: back, spring: spring)
            }
        }
    }
}

/// Remunerada 2: «1 traspaso por confirmar» bajo la línea de la remunerada de «Todo». Lleva a Ajustes › Saldos, donde se
/// responde (cambio de pestaña, ninguna presentación). Con el ojo cerrado, sin cifras: «Traspasos por confirmar».
private struct SavingsConfirmLink: View {
    let count: Int
    let action: () -> Void

    @Environment(AppPreferences.self) private var preferences

    var body: some View {
        Button(action: action) {
            SavingsConfirmLinkLabel(count: count)
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .accessibilityLabel(preferences.privateMode ? "Hay traspasos con la remunerada por confirmar. Abre Ajustes."
            : count == 1 ? "Hay un traspaso con la remunerada por confirmar. Abre Ajustes."
            : "Hay \(count) traspasos con la remunerada por confirmar. Abre Ajustes.")
        .accessibilityIdentifier("card-savings-confirm")
    }
}

/// El texto del enlace (también el hueco que la cara le guarda, oculto). Con tamaños de accesibilidad parte en varias
/// líneas, sin cortarse, y el hueco crece con él.
private struct SavingsConfirmLinkLabel: View {
    let count: Int

    @Environment(AppPreferences.self) private var preferences
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let text = preferences.privateMode ? "Traspasos por confirmar"
            : count == 1 ? "1 traspaso por confirmar" : "\(count) traspasos por confirmar"
        HStack(spacing: 4) {
            Text(text)
                .titan(.meta)
                .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                .minimumScaleFactor(typeSize.isAccessibilitySize ? 1 : 0.8)
                .fixedSize(horizontal: false, vertical: true)
            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .accessibilityHidden(true)
        }
        .foregroundStyle(Theme.label2)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
    }
}

/// Dónde está, en la cara de «Todo», el hueco del enlace «N traspasos por confirmar».
private struct SavingsConfirmLinkAnchor: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = value ?? nextValue()
    }
}

/// Cara delantera: «Todo» (total y los tres bancos), un banco (logo, saldo, estado, total al pie) o «Inversiones».
private struct CardFront: View {
    let card: AccountCard
    let balances: [BankID: BalanceInfo]
    let total: Int?
    var savingsCents: Int? = nil
    var savingsToConfirm = 0
    let portfolioSummary: PortfolioSummary?
    let revealed: Bool

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.motion) private var motion
    @ScaledMetric(relativeTo: .largeTitle) private var emptyDashSize: CGFloat = 50
    /// Llega dinero: la cifra grande en verde 1,3 s (lo decide `ArrivalHeroEffect`).
    @State private var glowing = false
    /// La ficha del cambio de hoy (Inversiones) ya ha entrado.
    @State private var chipShown = false

    private var secondary: Color { contrast == .increased ? Theme.card2High : Theme.card2 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Group {
                if let cents = heroCents {
                    HeroBalance(cents: cents, revealed: revealed, centsColor: glowing ? Theme.income : secondary)
                        .foregroundStyle(glowing ? Theme.income : Theme.label)
                        // Al montarse Inicio la cifra vuelve a contar desde 0: no se enseña quieta en «0,00 €».
                        .modifier(RollStartVeil())
                        .accessibilityIdentifier("card-hero-\(card.rawValue)")
                } else {
                    // Sin saldo o sin precios: una raya, nunca "0,00 €".
                    Text("—")
                        .font(.system(size: min(emptyDashSize, 68), weight: .semibold))
                        .foregroundStyle(secondary)
                        .accessibilityLabel(card == .investments ? "Sin precio" : "Sin saldo")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // Llega un movimiento de esta tarjeta: ✓ con el importe arriba a la derecha (verde y con halo si es dinero
            // que entra); con el ojo cerrado, solo un latido de la máscara.
            .modifier(ArrivalHeroEffect(card: card, glowing: $glowing))
            .padding(.top, 14)
            Spacer(minLength: 18)
            if card == .all {
                banks
                // La cuenta remunerada, en su línea: las columnas y esta línea suman la cifra grande.
                if let savingsCents {
                    let savingsLayout = typeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                        : AnyLayout(HStackLayout(spacing: 6))
                    savingsLayout {
                        HStack(spacing: 6) {
                            BankLogo(bank: .rev, size: 16)
                            Text("Remunerada · estimado")
                                .titan(.meta)
                                .foregroundStyle(secondary)
                                .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                                .fixedSize(horizontal: false, vertical: typeSize.isAccessibilitySize)
                        }
                        if !typeSize.isAccessibilitySize { Spacer(minLength: 8) }
                        RollingAmount(cents: savingsCents, revealed: revealed)
                            .titan(.meta)
                            .layoutPriority(1)
                            .modifier(RollStartVeil())
                            .accessibilityIdentifier("card-savings")
                    }
                    .padding(.top, 10)
                    // El hueco de «N traspasos por confirmar»: el mismo texto, oculto, que mide lo que el enlace de encima
                    // necesita (`SavingsConfirmLink`, en `AccountCardView`).
                    if savingsToConfirm > 0 {
                        SavingsConfirmLinkLabel(count: savingsToConfirm)
                            .hidden()
                            .accessibilityHidden(true)
                            .anchorPreference(key: SavingsConfirmLinkAnchor.self, value: .bounds) { $0 }
                    }
                }
            } else if card == .investments {
                investmentsFooter
            } else {
                VStack(alignment: .leading, spacing: 3) {
                    Text(savingsCents == nil ? "Total en los tres bancos" : "Total con la cuenta remunerada")
                        .titan(.meta)
                        .foregroundStyle(secondary)
                    if let total {
                        // Es la misma cifra en todas las tarjetas de banco: aparece quieta con su tarjeta (no vuelve a
                        // contar en cada cambio de tarjeta ni al montarse Inicio) y solo rueda si su valor cambia de
                        // verdad. Con el ojo cerrado dibuja «•••,•• €» (nunca la cifra).
                        RollingAmount(cents: total, countsUp: false, revealed: revealed)
                            .titan(.cardTitle)
                            .accessibilityIdentifier("card-total-\(card.rawValue)")
                    } else {
                        Text("—").titan(.cardTitle)
                    }
                }
            }
        }
        .foregroundStyle(Theme.label)
        .padding(.horizontal, 22)
        .padding(.vertical, 20)
        .frame(maxWidth: .infinity, minHeight: CarouselMetrics.minHeight, maxHeight: .infinity, alignment: .topLeading)
        .background(CardSurface(material: card.material))
    }

    private var heroCents: Int? {
        if card == .investments { return portfolioSummary?.valueCents }
        if let bank = card.bank { return balances[bank]?.cents }
        return total
    }

    @ViewBuilder
    private var investmentsFooter: some View {
        if let summary = portfolioSummary {
            VStack(alignment: .leading, spacing: 3) {
                if let todayCents = summary.todayChangeCents, let changeDay = summary.changeDay {
                    let eur = formatSignedEUR(todayCents).replacingOccurrences(of: "-", with: "\u{2212}")
                    let pct = summary.todayChangeTenths.map {
                        " (\(formatPercentTenths($0, signed: true).replacingOccurrences(of: "-", with: "\u{2212}")))"
                    } ?? ""
                    let session = PositionFormatting.sessionPhrase(changeDay: changeDay)
                    let line = "\(eur)\(pct) \(session)"
                    // La ficha del cambio de hoy: verde si sube, blanca si no. Entra con un pequeño salto cuando la tarjeta
                    // se ve por primera vez. Con el ojo cerrado, sin cifras («+••• € (+••• %) hoy»).
                    MaskedAmountText(line, masked: maskingAmounts(line, everyNumber: true))
                        .titan(.subtitle)
                        .fontWeight(.medium)
                        .foregroundStyle(todayCents > 0 ? Theme.income : Theme.label)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .scaleEffect(chipShown || motion.reduce ? 1 : 0.8, anchor: .leading)
                        .opacity(chipShown ? 1 : 0)
                        .onAppear { showChip(revealed) }
                        .onChange(of: revealed) { _, now in showChip(now) }
                        .accessibilityIdentifier("card-investments-change")
                        .padding(.bottom, 3)
                }
                if let gainCents = summary.gainCents {
                    let eur = formatSignedEUR(gainCents).replacingOccurrences(of: "-", with: "\u{2212}")
                    let pct = summary.gainTenths.map {
                        " (\(formatPercentTenths($0, signed: true).replacingOccurrences(of: "-", with: "\u{2212}")))"
                    } ?? ""
                    let hasMissingPrices = summary.missingPrices > 0
                    let hasIncompleteCost = summary.positions.contains { $0.position.costIncomplete }
                    let partial: String = {
                        switch (hasMissingPrices, hasIncompleteCost) {
                        case (true, true): return ", de las que tienen precio y coste"
                        case (true, false): return ", de las que tienen precio"
                        case (false, true): return ", de las que tienen coste"
                        case (false, false): return ""
                        }
                    }()
                    let line = "\(eur)\(pct) desde la compra\(partial)"
                    MaskedAmountText(line, masked: maskingAmounts(line, everyNumber: true))
                        .titan(.meta)
                        .foregroundStyle(secondary)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                let hasMixedTimes: Bool = {
                    guard let oldest = summary.oldestPriceAt, let newest = summary.pricedAt else { return false }
                    return Int(oldest.timeIntervalSince1970 / 60) != Int(newest.timeIntervalSince1970 / 60)
                }()
                if summary.missingPrices > 0 {
                    let missingText = summary.missingPrices == 1
                        ? "Falta el precio de 1 posición"
                        : "Falta el precio de \(summary.missingPrices) posiciones"
                    let suffix: String = {
                        if summary.hasStalePrice, let oldest = summary.oldestPriceAt {
                            return " · precio antiguo del \(DateText.madridDay(oldest))"
                        }
                        if hasMixedTimes, let oldest = summary.oldestPriceAt {
                            return " · \(PositionFormatting.oldestPriceTimestamp(oldest))"
                        }
                        if let pricedAt = summary.pricedAt {
                            let pricedCount = max(0, summary.positions.count - summary.missingPrices)
                            return " · \(PositionFormatting.priceTimestamp(pricedAt, plural: pricedCount != 1))"
                        }
                        return ""
                    }()
                    Text(missingText + suffix)
                        .titan(.caption)
                        .foregroundStyle(Theme.warning)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                        .fixedSize(horizontal: false, vertical: true)
                } else if summary.hasStalePrice, let oldest = summary.oldestPriceAt ?? summary.pricedAt {
                    Text("Precio antiguo (del \(DateText.madridDay(oldest)))")
                        .titan(.caption)
                        .foregroundStyle(Theme.warning)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                        .minimumScaleFactor(typeSize.isAccessibilitySize ? 1 : 0.85)
                        .fixedSize(horizontal: false, vertical: typeSize.isAccessibilitySize)
                } else if hasMixedTimes, let oldest = summary.oldestPriceAt {
                    Text(PositionFormatting.oldestPriceTimestamp(oldest))
                        .titan(.caption)
                        .foregroundStyle(secondary)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                        .minimumScaleFactor(typeSize.isAccessibilitySize ? 1 : 0.85)
                        .fixedSize(horizontal: false, vertical: typeSize.isAccessibilitySize)
                } else if let pricedAt = summary.pricedAt {
                    let timestamp = PositionFormatting.priceTimestamp(pricedAt, plural: summary.positions.count != 1)
                    Text(timestamp)
                        .titan(.caption)
                        .foregroundStyle(secondary)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                        .minimumScaleFactor(typeSize.isAccessibilitySize ? 1 : 0.85)
                        .fixedSize(horizontal: false, vertical: typeSize.isAccessibilitySize)
                }
            }
        }
    }

    /// La ficha del cambio entra una vez, cuando la tarjeta se ve (un salto corto con el muelle `snap`; con Reducir
    /// movimiento, un fundido).
    private func showChip(_ visible: Bool) {
        guard visible, !chipShown else { return }
        withAnimation(motion.animation(.snap).delay(motion.seconds(0.18))) { chipShown = true }
    }

    @ViewBuilder
    private var header: some View {
        let stacked = typeSize.isAccessibilitySize
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: Theme.Space.small))
        layout {
            if card == .investments {
                Text("Inversiones").titan(.cardTitle)
                if !stacked { Spacer(minLength: 0) }
                let count = portfolioSummary?.positions.count ?? 0
                Text(count == 1 ? "1 posición" : "\(count) posiciones")
                    .titan(.meta)
                    .foregroundStyle(secondary)
            } else if let bank = card.bank {
                HStack(spacing: 10) {
                    BankLogo(bank: bank, size: 30)
                    Text(bank.displayName)
                        .titan(.cardTitle)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !stacked { Spacer(minLength: 0) }
                if let info = balances[bank] {
                    if info.estimated {
                        Text("estimado")
                            .titan(.captionStrong)
                            .foregroundStyle(Color(hex: "#D6D6DA"))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .overlay(Capsule().strokeBorder(.white.opacity(0.22), lineWidth: 1))
                    } else {
                        Text(DateText.balanceStatus(info))
                            .titan(.meta)
                            .foregroundStyle(secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    Text("sin saldo").titan(.meta).foregroundStyle(secondary)
                }
            } else {
                Text("Todo").titan(.cardTitle)
                if !stacked { Spacer(minLength: 0) }
                Text(savingsCents == nil ? "3 cuentas" : "4 cuentas").titan(.meta).foregroundStyle(secondary)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
    }

    private var banks: some View {
        let stacked = typeSize.isAccessibilitySize
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 10))
        return layout {
            ForEach(BankID.allCases, id: \.self) { bank in
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 6) {
                        BankLogo(bank: bank, size: 16)
                        Text(bank.shortName)
                            .lineLimit(stacked ? nil : 1)
                            .minimumScaleFactor(stacked ? 1 : 0.75)
                            .fixedSize(horizontal: false, vertical: stacked)
                    }
                    .titan(.meta)
                    .foregroundStyle(secondary)
                    if let info = balances[bank] {
                        // Si no cabe en su columna se encoge entero (lo hace el propio importe).
                        RollingAmount(cents: info.cents, revealed: revealed)
                            .titan(.cardBalance)
                            .modifier(RollStartVeil())
                            .accessibilityIdentifier("card-bank-\(bank.rawValue)")
                            .padding(.top, 5)
                        Text(DateText.balanceStatus(info))
                            .titan(.caption)
                            .foregroundStyle(secondary)
                            .lineLimit(stacked ? nil : 1)
                            .minimumScaleFactor(stacked ? 1 : 0.75)
                            .fixedSize(horizontal: false, vertical: stacked)
                            .padding(.top, 2)
                    } else {
                        Text("—").titan(.cardBalance).padding(.top, 5)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

/// Cara trasera.
private struct CardBack: View {
    let card: AccountCard
    let balances: [BankID: BalanceInfo]
    let links: [BankID: BankLinkInfo]
    var savingsCents: Int? = nil
    let monthSpent: Int
    let portfolioSummary: PortfolioSummary?
    let portfolioLastImport: Date?
    let flipped: Bool
    let onEdit: () -> Void
    let onOpenBank: (BankID) -> Void
    let onImportInvestments: () -> Void

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.motion) private var motion
    @State private var refreshing = false
    @State private var refreshedCheck = false
    @State private var refreshFailed = false
    @State private var refreshErrorTick = 0

    private var secondary: Color { contrast == .increased ? Theme.card2High : Theme.card2 }

    var body: some View {
        // Fluidez pro (punto 4): el reloj por minuto solo envuelve el texto «Actualizado hace…», no la cara trasera entera.
        let liveLines = liveBankStatus(now: AppClock.now)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                if card == .investments {
                    Text("Inversiones").titan(.cardTitle)
                } else if let bank = card.bank {
                    BankLogo(bank: bank, size: 30)
                    Text(bank.displayName).titan(.cardTitle)
                } else if savingsCents == nil {
                    Text("Tus tres cuentas").titan(.cardTitle)
                } else {
                    Text("Tus cuatro cuentas").titan(.cardTitle)
                }
                Spacer(minLength: 0)
                Image(systemName: "arrow.uturn.backward")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(secondary)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 32)

            if card == .investments {
                investmentsBackBody
            } else {
                Text(title)
                    .titan(.cardTitle)
                    .padding(.top, 14)
                CardBackStatusLines(
                    flipped: flipped,
                    secondary: secondary,
                    explanationText: { explanation(liveLines: liveBankStatus(now: $0)) },
                    secondaryText: { secondaryExplanation(liveLines: liveBankStatus(now: $0)) }
                )

                Spacer(minLength: 16)

                let footerLayout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
                    : AnyLayout(HStackLayout(alignment: .bottom, spacing: Theme.Space.row))
                footerLayout {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Gastado este mes").titan(.meta).foregroundStyle(secondary)
                        RollingAmount(cents: monthSpent, revealed: flipped)
                            .titan(.cardTitle)
                            .accessibilityIdentifier("card-month-\(card.rawValue)")
                    }
                    if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                    trailingActionButton(liveLines: liveLines)
                }
            }
        }
        .foregroundStyle(Theme.label)
        .padding(.horizontal, 22)
        .padding(.vertical, 20)
        .frame(maxWidth: .infinity, minHeight: CarouselMetrics.minHeight, maxHeight: .infinity, alignment: .topLeading)
        .background(CardSurface(material: card.material, moves: false))
        .sensoryFeedback(Haptics.error, trigger: refreshErrorTick)
    }

    private func liveBankStatus(now: Date) -> BankStatusLines? {
        guard let bank = card.bank, let link = links[bank] else { return nil }
        return bankStatusLines(
            bank: bank,
            link: link,
            estimated: balances[bank]?.estimated,
            canConnect: BankConnector.shared.canConnect(bank),
            now: now,
            calendar: DateText.madridCalendar
        )
    }

    @ViewBuilder
    private func trailingActionButton(liveLines: BankStatusLines?) -> some View {
        if let bank = card.bank, links[bank] != nil {
            let action = liveLines?.action
            let isSyncing = refreshing || BankSyncStatus.shared.running.contains(bank)
            switch action {
            case .refresh:
                Button {
                    refreshConnectedBank(bank)
                } label: {
                    HStack(spacing: 8) {
                        if isSyncing {
                            ProgressView()
                                .tint(Theme.onTileSelected)
                                .controlSize(.small)
                        } else if refreshedCheck {
                            DrawnCheck(lineWidth: 2, color: Theme.onTileSelected)
                                .frame(width: 14, height: 14)
                                .transition(.opacity)
                                .accessibilityHidden(true)
                                .accessibilityIdentifier("bank-card-refreshed")
                        }
                        Text(isSyncing ? "Actualizando…" : refreshedCheck ? "Actualizado" : refreshFailed ? "No se pudo actualizar" : "Actualizar")
                            .titan(.option)
                            .foregroundStyle(Theme.onTileSelected)
                            .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                            .minimumScaleFactor(typeSize.isAccessibilitySize ? 1 : 0.8)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: typeSize.isAccessibilitySize)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .frame(minHeight: 44)
                    .background(refreshFailed ? Theme.warning : Theme.tileSelected, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.pressable)
                .disabled(isSyncing)
                .accessibilityIdentifier("bank-card-refresh")

            case .renew:
                capsuleAction("Renovar") { onOpenBank(bank) }

            case .connect, .importStatement, .editBalance, nil:
                if isSyncing {
                    HStack(spacing: 8) {
                        ProgressView()
                            .tint(Theme.onTileSelected)
                            .controlSize(.small)
                        Text("Actualizando…")
                            .titan(.option)
                            .foregroundStyle(Theme.onTileSelected)
                    }
                    .padding(.horizontal, 16)
                    .frame(minHeight: 44)
                    .background(Theme.tileSelected, in: Capsule())
                } else {
                    capsuleAction("Editar saldo", action: onEdit)
                }
            }
        } else {
            capsuleAction(card == .all ? "Editar saldos" : "Editar saldo", action: onEdit)
        }
    }

    private func capsuleAction(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .titan(.option)
                .foregroundStyle(Theme.onTileSelected)
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
                .background(Theme.tileSelected, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.pressable)
    }

    private func refreshConnectedBank(_ bank: BankID) {
        guard !refreshing, !BankSyncStatus.shared.running.contains(bank) else { return }
        refreshing = true
        refreshFailed = false
        Task {
            let outcomes = await BankSync.shared.refresh(trigger: .manual, only: bank)
            refreshing = false
            if case .failed = outcomes[bank] {
                refreshErrorTick += 1
                withAnimation(motion.calmAnimation(.snap)) { refreshFailed = true }
                AccessibilityNotification.Announcement("No se pudo actualizar \(bank.displayName)").post()
                try? await Task.sleep(for: .seconds(2.5))
                withAnimation(motion.fade) { refreshFailed = false }
                return
            }
            withAnimation(motion.calmAnimation(.snap)) { refreshedCheck = true }
            // Tiempo de lectura (real), no de una animación.
            try? await Task.sleep(for: .seconds(2.0))
            withAnimation(motion.fade) { refreshedCheck = false }
        }
    }

    @ViewBuilder
    private var investmentsBackBody: some View {
        if let summary = portfolioSummary {
            let hasIncomplete = summary.positions.contains { $0.position.costIncomplete }
            if summary.costCents == 0 && hasIncomplete {
                Text("Coste: sin datos")
                    .titan(.cardTitle)
                    .foregroundStyle(secondary)
                    .padding(.top, 14)
            } else {
                let costLayout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                    : AnyLayout(HStackLayout(spacing: 6))
                costLayout {
                    Text(hasIncomplete ? "Coste parcial:" : "Coste:")
                        .titan(.cardTitle)
                    MaskedAmountText(formatEUR(summary.costCents), masked: maskedEUR(summary.costCents, sign: false))
                        .titan(.cardTitle)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                .padding(.top, 14)
            }
        }
        if let lastImport = portfolioLastImport {
            Text("Última importación: \(DateText.madridDay(lastImport))")
                .titan(.subtitle)
                .foregroundStyle(secondary)
                .padding(.top, 4)
        }
        Spacer(minLength: 16)
        HStack {
            Spacer(minLength: 0)
            Button(action: onImportInvestments) {
                Text("Importar de nuevo")
                    .titan(.option)
                    .foregroundStyle(Theme.onTileSelected)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 44)
                    .background(Theme.tileSelected, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.pressable)
            .accessibilityHint("Abre Ajustes, Inversiones")
        }
    }

    private var title: String {
        guard let bank = card.bank else { return "Este mes" }
        guard let info = balances[bank] else { return "Sin saldo" }
        return info.estimated ? "Saldo estimado" : "Saldo exacto"
    }

    private func explanation(liveLines: BankStatusLines?) -> String {
        guard let bank = card.bank else {
            let known = BankID.allCases.filter { balances[$0] != nil }
            guard !known.isEmpty else {
                return "Aún no tienes saldos guardados. Escríbelos en Ajustes o conecta tus bancos."
            }
            let missing = BankID.allCases.filter { balances[$0] == nil }.map(\.displayName)
            let fromBank = known.filter { balances[$0]?.origin == .bank }.map(\.displayName)
            let fromStatementExact = known.filter { balances[$0]?.origin == .statement && balances[$0]?.estimated == false }.map(\.displayName)
            let fromStatementEstimated = known.filter { balances[$0]?.origin == .statement && balances[$0]?.estimated == true }.map(\.displayName)
            let estimated = known.filter { balances[$0]?.estimated == true && balances[$0]?.origin != .bank && balances[$0]?.origin != .statement }.map(\.displayName)

            if !fromBank.isEmpty || !fromStatementExact.isEmpty || !fromStatementEstimated.isEmpty || !missing.isEmpty {
                var clauses: [String] = []
                if !fromBank.isEmpty {
                    let verb = fromBank.count == 1 ? "viene del banco" : "vienen del banco"
                    clauses.append("\(spanishJoin(fromBank)) \(verb)")
                }
                if !fromStatementExact.isEmpty {
                    let verb = fromStatementExact.count == 1 ? "viene del extracto" : "vienen del extracto"
                    clauses.append("\(spanishJoin(fromStatementExact)) \(verb)")
                }
                if !fromStatementEstimated.isEmpty {
                    let verb = fromStatementEstimated.count == 1 ? "es estimado desde el extracto" : "son estimados desde el extracto"
                    clauses.append("\(spanishJoin(fromStatementEstimated)) \(verb)")
                }
                if !estimated.isEmpty {
                    let verb = estimated.count == 1 ? "es estimado" : "son estimados"
                    clauses.append("\(spanishJoin(estimated)) \(verb)")
                }
                if !missing.isEmpty {
                    let verb = missing.count == 1 ? "no tiene saldo" : "no tienen saldo"
                    clauses.append("\(spanishJoin(missing)) \(verb)")
                }
                if !clauses.isEmpty {
                    return clauses.joined(separator: "; ") + "."
                }
            }
            let allEstimated = known.filter { balances[$0]?.estimated == true }.map(\.displayName)
            switch allEstimated.count {
            case 0: return "Los tres saldos son exactos: vienen del último aviso de cada banco."
            case 1: return "\(allEstimated[0]) es estimado: su aviso no trae el saldo, así que lo calculamos."
            default:
                let list = spanishJoin(allEstimated)
                return "\(list) son estimados: sus avisos no traen el saldo, así que los calculamos."
            }
        }
        if links[bank] != nil {
            if refreshing || BankSyncStatus.shared.running.contains(bank) {
                return "Conectado · actualizando…"
            }
            if let primary = liveLines?.primary {
                return primary
            }
        }
        return DateText.balanceExplanation(balances[bank], bank: bank)
    }

    private func secondaryExplanation(liveLines: BankStatusLines?) -> String? {
        guard let bank = card.bank, links[bank] != nil else { return nil }
        return liveLines?.secondary
    }

    private func spanishJoin(_ names: [String]) -> String {
        guard names.count > 1, let last = names.last else { return names.first ?? "" }
        let conj = last.lowercased().hasPrefix("i") ? " e " : " y "
        return names.dropLast().joined(separator: ", ") + conj + last
    }
}

/// La cifra grande de la tarjeta: euros a 50 pt y céntimos a 26 pt en gris de tarjeta. Rueda como un cuentakilómetros
/// (`RollingAmount`): cuenta desde 0 la primera vez que se ve, rueda en cada cambio y, con el ojo cerrado, dibuja
/// «•••,•• €» (nunca la cifra). El propio importe crece con Dynamic Type (hasta ×1,35) y, si no cabe, se encoge entero.
struct HeroBalance: View {
    let cents: Int
    var revealed = true
    var centsColor = Theme.card2

    var body: some View {
        RollingAmount(cents: cents, revealed: revealed,
                      style: .hero(euros: 50, cents: 26, centsColor: centsColor))
    }
}

/// Logo de un banco en su ficha (radio ≈ 27 % del lado).
struct BankLogo: View {
    let bank: BankID
    var size: CGFloat = 20
    @Environment(MerchantLogos.self) private var logos

    var body: some View {
        ZStack {
            if let image = logos.bankImage(bank) {
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
            } else {
                Theme.raised
            }
        }
        .frame(width: size, height: size)
        .clipShape(.rect(cornerRadius: size * 0.27, style: .continuous))
        .accessibilityHidden(true)
    }
}

/// Fluidez pro (punto 4): el reloj por minuto del reverso de una tarjeta envuelve solo «Actualizado hace…»
/// y solo corre mientras el reverso está girado a la vista (`flipped`).
private struct CardBackStatusLines: View {
    let flipped: Bool
    let secondary: Color
    let explanationText: (Date) -> String
    let secondaryText: (Date) -> String?

    var body: some View {
        if flipped {
            TimelineView(.everyMinute) { _ in
                content(now: AppClock.now)
            }
        } else {
            content(now: AppClock.now)
        }
    }

    private func content(now: Date) -> some View {
        let status = explanationText(now)
        return VStack(alignment: .leading, spacing: 0) {
            Text(status)
                .titan(.subtitle)
                .foregroundStyle(secondary)
                .contentTransition(.identity)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)

            if let extra = secondaryText(now) {
                Text(extra)
                    .titan(.meta)
                    .foregroundStyle(secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
