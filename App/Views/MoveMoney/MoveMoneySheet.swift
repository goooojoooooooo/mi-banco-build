import SwiftUI
import MiBancoCore

/// Hoja de «Mover dinero» (Plan 4b, tarea 8): solo lectura, nunca inicia pagos.
/// Tres pasos dentro de su propia `NavigationStack`: 1) «¿A dónde?», 2) importe + «Desde», 3) listo (IBAN o teléfono
/// copiado durante 3 min + guía o botón para abrir el banco). Vive en `RootSheet` y se cierra al bloquear o salir.
/// Movimiento (desde `\.motion`): el importe entra dígito a dígito (`KeypadAmountDisplay`); el paso «listo» es el
/// momento de éxito de la maqueta (el ✓ salta y lo demás entra por turnos), con los textos de siempre: aquí se ha
/// copiado un dato, no se ha enviado dinero. Con el ojo cerrado ningún importe se monta: son máscaras.
struct MoveMoneySheet: View {
    let model: LedgerModel
    let accountBook: AccountBookModel
    let request: MoveRequest

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    /// Intensidad, Reducir movimiento y cámara lenta.
    @Environment(\.motion) private var motion
    @Environment(\.openURL) private var openURL
    @Environment(AppPreferences.self) private var preferences
    /// Montada por adelantado en reposo (`IdleWarmup`): sin tareas, ni sondas, ni accesibilidad.
    @Environment(\.warmMount) private var warmMount

    private enum Step: Equatable {
        case target
        case amount
        case ready(from: BankID, target: MoveTarget, amountCents: Int, kind: PasteKind)
    }

    private struct SourceChoice: Equatable {
        let option: PayOption
        let hasKnownBalance: Bool
    }

    @State private var step: Step = .target
    @State private var chosenTarget: MoveTarget?
    @State private var chosenFrom: BankID?
    @State private var amount = KeypadAmount()
    /// El importe con el que se dibujan las fichas de «Desde» («te quedarían…»): va un paso por detrás del tecleado, así
    /// la ficha no cambia antes de que entre el dígito (12.1). nil = el tecleado.
    @State private var chipCents: Int?
    /// Las líneas de las fichas, apagándose para cambiar de cifra.
    @State private var chipsDimmed = false
    /// Cobros próximos (7 días) cacheados para no recalcular en cada toque del teclado.
    @State private var cachedUpcoming: [UpcomingCharge] = []
    /// Destino propio elegido al que aún le falta el IBAN (se pide en línea antes de seguir).
    @State private var missingIBANBank: BankID?
    @State private var inlineIBAN = ""
    @State private var inlineIBANError: String?
    /// Formulario en línea para añadir un contacto desde el paso 1.
    @State private var addingPayee = false
    @State private var newPayeeName = ""
    @State private var newPayeeIBAN = ""
    @State private var newPayeePhone = ""
    @State private var newPayeeError: String?
    @State private var preparedTick = 0
    @State private var errorTick = 0
    @State private var slideAttempt = 0
    @State private var initialized = false
    @FocusState private var fieldFocused: Bool
    @ScaledMetric(relativeTo: .largeTitle) private var amountSize: CGFloat = 46

    private var demoKeepsVisible: Bool {
        #if DEBUG
        return DemoMode.isActive && DemoMode.demoMoveStep != nil
        #else
        return false
        #endif
    }

    private var targetPasteKind: PasteKind? {
        guard let target = chosenTarget else { return nil }
        switch target {
        case .own(let bank):
            return accountBook.book.ibans[bank] != nil ? .iban : nil
        case .payee(let id):
            guard let payee = accountBook.payee(id: id) else { return nil }
            if payee.iban != nil { return .iban }
            if payee.phone != nil { return .phone }
            return nil
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // U90: una línea fija bajo el título que dice qué hace la app y qué no (nunca mueve dinero).
                Text("Yo lo preparo: copio los datos y abro tu banco. El dinero lo envías tú allí.")
                    .titan(.subtitle)
                    .foregroundStyle(Theme.label2)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, Theme.Space.gutter)
                    .padding(.top, 4)
                    .padding(.bottom, 8)
                    .accessibilityIdentifier("move-money-explainer")
                stepContent
                    .frame(maxHeight: .infinity)
            }
            .background(Theme.canvas.ignoresSafeArea())
            .warmInert(warmMount)
            .background { if warmMount { WarmStackHider() } }
            #if DEBUG
            .overlay(alignment: .topLeading) {
                if !warmMount {
                    VStack(spacing: 0) {
                        DrawnTextAuditProbe()
                        HomeProbeElement()
                    }
                    .allowsHitTesting(false)
                }
            }
            #endif
            .navigationTitle(warmMount ? "" : "Mover dinero")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if !warmMount, case .amount = step, request.target == nil {
                        Button("Atrás") {
                            withAnimation(motion.reduce ? nil : motion.calmAnimation(.snap)) {
                                step = .target
                            }
                        }
                        .foregroundStyle(Theme.label2)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if !warmMount {
                        Button("Cerrar") { dismiss() }
                            .foregroundStyle(Theme.label)
                    }
                }
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Hecho") {
                    fieldFocused = false
                }
                .fontWeight(.semibold)
                .foregroundStyle(Theme.label)
            }
        }
        .overlay {
            if !warmMount && scenePhase != .active && !demoKeepsVisible {
                Theme.canvas
                    .ignoresSafeArea()
                    .accessibilityHidden(true)
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active {
                clearSensitiveDrafts()
            }
        }
        .onChange(of: preferences.privateMode) { _, on in
            if on {
                clearSensitiveDrafts()
            }
        }
        .onAppear {
            guard !warmMount else { return }
            configureInitialState()
            let key = UpcomingCalendarCache.Key(stateGeneration: model.stateGeneration, bookGeneration: accountBook.generation, now: AppClock.now)
            if let hit = UpcomingCalendarCache.shared.cached(for: key) {
                cachedUpcoming = hit.charges7d
            }
        }
        .task(id: warmMount ? nil : UpcomingCalendarCache.Key(stateGeneration: model.stateGeneration, bookGeneration: accountBook.generation, now: AppClock.now)) {
            guard !warmMount else { return }
            let now = AppClock.now
            let key = UpcomingCalendarCache.Key(stateGeneration: model.stateGeneration, bookGeneration: accountBook.generation, now: now)
            let entry = await UpcomingCalendarCache.shared.load(
                state: model.peekState(), book: accountBook.book, key: key, now: now
            )
            if !Task.isCancelled { cachedUpcoming = entry.charges7d }
        }
        // Preparar no es enviar (regla D9): un toque ligero, nunca la háptica de éxito.
        .sensoryFeedback(.impact(weight: .light), trigger: preparedTick)
        .sensoryFeedback(Haptics.error, trigger: errorTick)
    }

    /// Borra el tipo de cada paso para que abrir la hoja en el paso 1 no construya los metadatos del teclado ni del paso listo.
    private var stepContent: AnyView {
        switch step {
        case .target:
            return AnyView(targetStep)
        case .amount:
            return AnyView(amountStep)
        case let .ready(from, target, cents, kind):
            return AnyView(readyStep(from: from, target: target, amountCents: cents, kind: kind))
        }
    }

    // MARK: - Paso 1: ¿A dónde?

    private var targetStep: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("¿A dónde?")
                    .titan(.homeTitle)
                    .foregroundStyle(Theme.label)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.top, 8)

                VStack(spacing: 0) {
                    ForEach(Array(BankID.allCases.enumerated()), id: \.element) { index, bank in
                        let iban = accountBook.book.ibans[bank]
                        Button {
                            selectOwnBank(bank)
                        } label: {
                            HStack(spacing: 14) {
                                BankLogo(bank: bank, size: 32)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(bank.displayName)
                                        .titan(.option)
                                        .foregroundStyle(Theme.label)
                                    Text(iban.map(maskedIBAN) ?? "Falta el IBAN")
                                        .titan(.meta)
                                        .foregroundStyle(iban == nil ? Theme.warning : Theme.label3)
                                        .privacySensitive()
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(Theme.passive)
                                    .accessibilityHidden(true)
                            }
                            .padding(.horizontal, 16)
                            .frame(minHeight: 60)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(RowPressStyle(background: Theme.raised))
                        .accessibilityIdentifier("move-target-\(bank.rawValue)")
                        .overlay(alignment: .top) {
                            if index > 0 {
                                Rectangle().fill(Theme.separator).frame(height: 0.5).padding(.leading, 62)
                            }
                        }
                    }
                }
                .background(Theme.grouped, in: RoundedRectangle(cornerRadius: Theme.Radius.group, style: .continuous))
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.group, style: .continuous))

                if let bank = missingIBANBank {
                    inlineMissingIBANCard(for: bank)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text("Contactos")
                        .titan(.header)
                        .foregroundStyle(Theme.label3)
                        .padding(.horizontal, 4)
                        .accessibilityAddTraits(.isHeader)

                    VStack(spacing: 0) {
                        ForEach(Array(accountBook.book.payees.enumerated()), id: \.element.id) { index, payee in
                            Button {
                                selectPayee(payee)
                            } label: {
                                HStack(spacing: 14) {
                                    ContactMonogramTile(name: payee.name, size: 32)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(payee.name)
                                            .titan(.option)
                                            .foregroundStyle(Theme.label)
                                        Text(payeeSubtitle(payee))
                                            .titan(.meta)
                                            .foregroundStyle(Theme.label3)
                                            .privacySensitive()
                                            .accessibilityLabel(payeeSpokenSubtitle(payee))
                                    }
                                    Spacer(minLength: 0)
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(Theme.passive)
                                        .accessibilityHidden(true)
                                }
                                .padding(.horizontal, 16)
                                .frame(minHeight: 60)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(RowPressStyle(background: Theme.raised))
                            .overlay(alignment: .top) {
                                if index > 0 {
                                    Rectangle().fill(Theme.separator).frame(height: 0.5).padding(.leading, 62)
                                }
                            }
                        }

                        Button {
                            withAnimation(motion.reduce ? nil : motion.calmAnimation(.snap)) {
                                addingPayee.toggle()
                                newPayeeError = nil
                            }
                        } label: {
                            HStack(spacing: 14) {
                                Image(systemName: "plus")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(Theme.iconGlyph)
                                    .frame(width: 32, height: 32)
                                    .background(Theme.iconTile, in: .rect(cornerRadius: 8, style: .continuous))
                                    .accessibilityHidden(true)
                                Text("Añadir contacto")
                                    .titan(.option)
                                    .foregroundStyle(Theme.label)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 16)
                            .frame(minHeight: 56)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(RowPressStyle(background: Theme.raised))
                        .overlay(alignment: .top) {
                            if !accountBook.book.payees.isEmpty {
                                Rectangle().fill(Theme.separator).frame(height: 0.5).padding(.leading, 62)
                            }
                        }
                    }
                    .background(Theme.grouped, in: RoundedRectangle(cornerRadius: Theme.Radius.group, style: .continuous))
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.group, style: .continuous))
                }

                if addingPayee {
                    inlineAddPayeeCard
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            .padding(.horizontal, Theme.Space.gutter)
            .padding(.bottom, 32)
            .animation(motion.reduce ? nil : motion.calmAnimation(.snap), value: missingIBANBank)
            .animation(motion.reduce ? nil : motion.calmAnimation(.snap), value: addingPayee)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .accessibilityIdentifier("move-money-scroll")
    }

    private func inlineMissingIBANCard(for bank: BankID) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("IBAN de \(bank.displayName)")
                .titan(.option)
                .foregroundStyle(Theme.label)
            TextField("Pega o escribe el IBAN", text: $inlineIBAN)
                .titan(.body)
                .foregroundStyle(Theme.label)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .focused($fieldFocused)
                .onSubmit { saveInlineIBAN(for: bank) }
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .background(Theme.fieldFill, in: .rect(cornerRadius: Theme.Radius.field))
                .privacySensitive()
                .accessibilityLabel("IBAN de \(bank.displayName)")
                .accessibilityIdentifier("move-inline-iban-field")
            Text("Se guarda solo en este iPhone.")
                .titan(.meta)
                .foregroundStyle(Theme.label3)
            if let inlineIBANError {
                Text(inlineIBANError)
                    .titan(.meta)
                    .foregroundStyle(Theme.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button {
                saveInlineIBAN(for: bank)
            } label: {
                Text("Guardar y seguir")
                    .titan(.option)
                    .fontWeight(.semibold)
                    .foregroundStyle(Theme.onTileSelected)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(Theme.tileSelected, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.pressable)
        }
        .padding(16)
        .background(Theme.grouped, in: RoundedRectangle(cornerRadius: Theme.Radius.group, style: .continuous))
    }

    private var inlineAddPayeeCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Nombre", text: $newPayeeName)
                .titan(.body)
                .foregroundStyle(Theme.label)
                .submitLabel(.done)
                .focused($fieldFocused)
                .onSubmit { fieldFocused = false }
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .background(Theme.fieldFill, in: .rect(cornerRadius: Theme.Radius.field))
                .accessibilityIdentifier("move-inline-payee-name")
            TextField("IBAN (opcional)", text: $newPayeeIBAN)
                .titan(.body)
                .foregroundStyle(Theme.label)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .focused($fieldFocused)
                .onSubmit { fieldFocused = false }
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .background(Theme.fieldFill, in: .rect(cornerRadius: Theme.Radius.field))
                .privacySensitive()
                .accessibilityIdentifier("move-inline-payee-iban")
            TextField("Móvil para Bizum (opcional)", text: $newPayeePhone)
                .titan(.body)
                .foregroundStyle(Theme.label)
                .keyboardType(.phonePad)
                .submitLabel(.done)
                .focused($fieldFocused)
                .onSubmit { fieldFocused = false }
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .background(Theme.fieldFill, in: .rect(cornerRadius: Theme.Radius.field))
                .privacySensitive()
                .accessibilityIdentifier("move-inline-payee-phone")
            Text("Se guarda solo en este iPhone.")
                .titan(.meta)
                .foregroundStyle(Theme.label3)
            if let newPayeeError {
                Text(newPayeeError)
                    .titan(.meta)
                    .foregroundStyle(Theme.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button {
                saveInlinePayee()
            } label: {
                Text("Guardar contacto")
                    .titan(.option)
                    .fontWeight(.semibold)
                    .foregroundStyle(Theme.onTileSelected)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(Theme.tileSelected, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.pressable)
        }
        .padding(16)
        .background(Theme.grouped, in: RoundedRectangle(cornerRadius: Theme.Radius.group, style: .continuous))
    }

    // MARK: - Paso 2: Importe y Desde

    private var amountStep: some View {
        let hidden = preferences.privateMode
        let choices = sourceChoices(for: amount.cents)
        // Lo que DIBUJA cada ficha sale del importe de `chipCents`; lo que hacen (y lo que dice VoiceOver), del tecleado.
        let shownChoices = sourceChoices(for: chipCents ?? amount.cents)
        let activeFrom = resolvedFrom(among: choices)
        let isPayeeTarget: Bool = if case .payee = chosenTarget { true } else { false }
        let unsupportedFromTR = activeFrom == .tr && isPayeeTarget
        let canConfirm = amount.cents > 0 && activeFrom != nil && chosenTarget != nil && targetPasteKind != nil && !unsupportedFromTR

        return ScrollView {
            VStack(spacing: 18) {
                if let target = chosenTarget {
                    Text("Para \(accountBook.displayName(for: target))")
                        .titan(.subtitle)
                        .foregroundStyle(Theme.label2)
                        .padding(.top, 4)
                }

                // El importe, dígito a dígito; con el ojo cerrado, un punto por dígito (nunca la cifra bajo un desenfoque).
                KeypadAmountDisplay(amount: amount, hidden: hidden, size: amountSize)
                    .frame(minHeight: amountSize * 1.25)

                VStack(alignment: .leading, spacing: 8) {
                    Text("Desde")
                        .titan(.header)
                        .foregroundStyle(Theme.label3)
                        .padding(.horizontal, 4)
                        .accessibilityAddTraits(.isHeader)

                    ScrollView(.horizontal) {
                        HStack(spacing: 10) {
                            ForEach(choices, id: \.option.bank) { choice in
                                sourceChip(choice: choice,
                                           shown: shownChoices.first { $0.option.bank == choice.option.bank } ?? choice,
                                           selected: activeFrom == choice.option.bank, hidden: hidden)
                            }
                        }
                        .padding(.trailing, 24)
                    }
                    .scrollIndicators(.hidden)
                    // Las fichas no cambian antes que el importe: se apagan mientras entra el dígito (0,1 s) y vuelven
                    // con la cifra nueva (0,15 s). Solo opacidad; la secuencia la marca la propia animación (sin esperas).
                    .onChange(of: amount.cents) { old, new in
                        // Hasta el primer cambio las fichas siguen al importe; desde ahí, con el que tenían.
                        #if DEBUG
                        if DemoMode.oldChips {
                            chipCents = nil
                        } else if chipCents == nil {
                            chipCents = old
                        }
                        // Sonda (N-3): mide lo que de verdad dibuja cada ficha (`chipCents ?? new`), no solo `chipCents`.
                        if (chipCents ?? new) == new { HomeProbe.shared.chipsEarly += 1 }
                        if DemoMode.oldChips { return }
                        #else
                        if chipCents == nil { chipCents = old }
                        #endif
                        withAnimation(.easeIn(duration: motion.seconds(0.1))) {
                            chipsDimmed = true
                        } completion: {
                            chipCents = amount.cents
                            withAnimation(.easeOut(duration: motion.seconds(0.15))) { chipsDimmed = false }
                        }
                    }
                    .overlay(alignment: .trailing) {
                        LinearGradient(
                            colors: [.clear, Theme.canvas],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(width: 24)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    }
                }

                AmountKeypad(amount: $amount)

                if unsupportedFromTR {
                    Text("Desde Trade Republic solo puedes enviar dinero a tu cuenta de referencia. Elige otro banco.")
                        .titan(.subtitle)
                        .foregroundStyle(Theme.warning)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                } else if canConfirm, let from = activeFrom, let target = chosenTarget {
                    SlideToConfirm(
                        title: "Desliza para preparar",
                        systemImage: "doc.on.doc",
                        tint: Theme.label
                    ) {
                        prepareTransfer(from: from, target: target, cents: amount.cents)
                    }
                    .id(slideAttempt)
                    .accessibilityIdentifier("move-slide")
                    .padding(.top, 4)
                } else {
                    Text(emptyConfirmMessage(activeFrom: activeFrom, isPayeeTarget: isPayeeTarget))
                        .titan(.meta)
                        .foregroundStyle(Theme.label3)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                }
            }
            .padding(.horizontal, Theme.Space.gutter)
            .padding(.bottom, 32)
        }
        .scrollIndicators(.hidden)
        .accessibilityIdentifier("move-money-scroll")
    }

    private func emptyConfirmMessage(activeFrom: BankID?, isPayeeTarget: Bool) -> String {
        guard let target = chosenTarget else {
            return "Elige a dónde va el dinero."
        }
        if targetPasteKind == nil {
            return "Falta el IBAN de \(accountBook.displayName(for: target))."
        }
        if activeFrom == nil {
            return "Elige desde qué banco."
        }
        return isPayeeTarget
            ? "Escribe un importe para preparar el pago."
            : "Escribe un importe para preparar el traspaso."
    }

    private func sourceChip(choice: SourceChoice, shown: SourceChoice, selected: Bool, hidden: Bool) -> some View {
        let option = choice.option
        // La línea dibujada («te quedarían…») sale de `shown`, que cambia cuando el dígito ya ha entrado.
        let shownOption = shown.option
        let detail = payOptionDetail(shownOption, hasKnownBalance: shown.hasKnownBalance)
        let spokenDetail = payOptionSpokenDetail(option, hasKnownBalance: choice.hasKnownBalance, hidden: hidden)
        let hasSensitiveAmount = shown.hasKnownBalance && shownOption.balanceAfterCents >= 0

        return Button {
            withAnimation(motion.reduce ? nil : motion.calmAnimation(.snap)) {
                chosenFrom = option.bank
            }
        } label: {
            HStack(spacing: 10) {
                BankLogo(bank: option.bank, size: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(option.bank.displayName)
                        .titan(.subtitle)
                        .fontWeight(.semibold)
                        .foregroundStyle(selected ? Theme.onTileSelected : Theme.label)
                    Group {
                        if !shown.hasKnownBalance {
                            Text(detail)
                                .foregroundStyle(selected ? Theme.onTileSelected.opacity(0.65) : Theme.label3)
                        } else if shownOption.fits {
                            // «te quedarían 1.084,55 €»; con el ojo cerrado, «te quedarían ••• €» (la cifra no se monta).
                            MaskedAmountText(detail, masked: maskingAmounts(detail))
                                .foregroundStyle(selected ? Theme.onTileSelected.opacity(0.7) : Theme.label2)
                        } else {
                            HStack(alignment: .top, spacing: 4) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.system(size: 10, weight: .semibold))
                                    .padding(.top, 2)
                                    .accessibilityHidden(true)
                                if hasSensitiveAmount {
                                    MaskedAmountText(detail, masked: maskingAmounts(detail))
                                } else {
                                    Text(detail)
                                }
                            }
                            .foregroundStyle(selected ? Theme.onTileSelected : Theme.warning)
                        }
                    }
                    .titan(.caption)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .opacity(chipsDimmed ? 0.3 : 1)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .frame(minHeight: 52)
            .background(
                selected ? Theme.tileSelected : Theme.grouped,
                in: RoundedRectangle(cornerRadius: Theme.Radius.logoLarge, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.logoLarge, style: .continuous))
        }
        .buttonStyle(.pressable)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(option.bank.displayName), \(spokenDetail)")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : [.isButton])
        .accessibilityIdentifier("move-from-\(option.bank.rawValue)")
    }

    // MARK: - Paso 3: Listo

    private func readyStep(from: BankID, target: MoveTarget, amountCents: Int, kind: PasteKind) -> some View {
        let targetName = accountBook.displayName(for: target)
        let headline = kind == .iban ? "IBAN de \(targetName) copiado" : "Teléfono copiado"
        let rawHint = bankTransferHint(from: from, kind: kind, amountCents: amountCents)
        let shownHint = preferences.privateMode ? maskingAmounts(rawHint) : rawHint
        let spokenHint = preferences.privateMode ? maskingAmounts(rawHint, with: "importe oculto") : rawHint
        let supportedPair = !(from == .tr && kind == .phone)
        let canOpenBank = supportedPair && BankApps.canOpen(from)

        return ScrollView {
            VStack(spacing: 20) {
                // Preparado, no enviado (regla D9): el ✓ neutro en aro de titanio aparece y se traza; lo demás entra por
                // turnos, sin rebote (ver `SuccessSheet.swift`).
                PreparedMark(size: 72)
                    .padding(.top, 28)

                VStack(spacing: 8) {
                    Text(headline)
                        .titan(.homeTitle)
                        .foregroundStyle(Theme.label)
                        .multilineTextAlignment(.center)
                        .accessibilityAddTraits(.isHeader)
                    Text("Se borra del portapapeles en 3 minutos.")
                        .titan(.subtitle)
                        .foregroundStyle(Theme.label2)
                        .multilineTextAlignment(.center)
                }
                .successEntrance(0, calm: true)

                VStack(alignment: .leading, spacing: 10) {
                    Text(shownHint)
                        .titan(.body)
                        .foregroundStyle(Theme.label)
                        .fixedSize(horizontal: false, vertical: true)
                        .privacySensitive()
                        .accessibilityLabel(spokenHint)
                    if supportedPair && !canOpenBank {
                        Text(kind == .iban
                             ? "Abre \(from.displayName) y pega el IBAN."
                             : "Abre \(from.displayName) y pega el número.")
                            .titan(.subtitle)
                            .foregroundStyle(Theme.label2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(18)
                .background(Theme.grouped, in: RoundedRectangle(cornerRadius: Theme.Radius.group, style: .continuous))
                .successEntrance(1, calm: true)

                if canOpenBank, let url = BankApps.url(for: from) {
                    // Como siempre: blanco desde el principio (nada «se enciende» para celebrar).
                    Button {
                        openURL(url)
                    } label: {
                        Text("Abrir \(from.displayName)")
                            .titan(.option)
                            .fontWeight(.semibold)
                            .foregroundStyle(Theme.onTileSelected)
                            .frame(maxWidth: .infinity, minHeight: 52)
                            .background(Theme.tileSelected, in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.pressable)
                    .successEntrance(2, calm: true)
                }

                if let clip = clipboardValue(for: target) {
                    let buttonTitle = clip.kind == .phone ? "Copiar móvil" : "Copiar IBAN"
                    // Volver a copiar (el portapapeles se borra a los 3 minutos): la cápsula se encoge, gira y enseña el ✓.
                    MorphingButton(title: buttonTitle, doneTitle: "Copiado") {
                        Pasteboard.copy(clip.value)
                        return true
                    }
                    .accessibilityIdentifier("move-copy-again")
                    .successEntrance(3, calm: true)
                }
            }
            .padding(.horizontal, Theme.Space.gutter)
            .padding(.bottom, 32)
        }
        .scrollIndicators(.hidden)
        .accessibilityIdentifier("move-ready-scroll")
    }

    /// Lo que se copia para ese destino (IBAN propio, IBAN del contacto o su teléfono); `nil` si no hay nada que copiar.
    private func clipboardValue(for target: MoveTarget) -> (value: String, kind: PasteKind)? {
        switch target {
        case .own(let bank):
            guard let iban = accountBook.book.ibans[bank] else { return nil }
            return (value: normalizeIBAN(iban), kind: PasteKind.iban)
        case .payee(let id):
            if let iban = accountBook.payee(id: id)?.iban { return (value: normalizeIBAN(iban), kind: PasteKind.iban) }
            if let phone = accountBook.payee(id: id)?.phone { return (value: phone, kind: PasteKind.phone) }
            return nil
        }
    }

    // MARK: - Lógica

    private func clearSensitiveDrafts() {
        fieldFocused = false
        inlineIBAN = ""
        inlineIBANError = nil
        newPayeeName = ""
        newPayeeIBAN = ""
        newPayeePhone = ""
        newPayeeError = nil
    }

    private func configureInitialState() {
        guard !initialized else { return }
        initialized = true
        chosenFrom = request.from
        chosenTarget = request.target
        if let cents = request.amountCents, cents > 0 {
            amount = KeypadAmount(cents: cents)
        }
        #if DEBUG
        if let demoStep = request.demoStep {
            switch demoStep {
            case 2:
                chosenTarget = request.target ?? .own(.rev)
                chosenFrom = request.from ?? .ima
                amount = KeypadAmount(cents: request.amountCents ?? 20_000)
                step = .amount
                return
            case 3:
                let target = request.target ?? .own(.rev)
                let from = request.from ?? .ima
                let cents = request.amountCents ?? 20_000
                chosenTarget = target
                chosenFrom = from
                amount = KeypadAmount(cents: cents)
                step = .ready(from: from, target: target, amountCents: cents, kind: .iban)
                return
            default:
                step = .target
                return
            }
        }
        #endif
        if let target = request.target {
            switch target {
            case .own(let bank):
                if accountBook.book.ibans[bank] != nil {
                    if chosenFrom == bank { chosenFrom = nil }
                    step = .amount
                } else {
                    missingIBANBank = bank
                    step = .target
                }
            case .payee(let id):
                if let payee = accountBook.payee(id: id), payee.iban != nil || payee.phone != nil {
                    step = .amount
                } else {
                    step = .target
                }
            }
        }
    }

    private func selectOwnBank(_ bank: BankID) {
        if accountBook.book.ibans[bank] == nil {
            inlineIBAN = ""
            inlineIBANError = nil
            withAnimation(motion.reduce ? nil : motion.calmAnimation(.snap)) {
                missingIBANBank = bank
            }
            return
        }
        missingIBANBank = nil
        chosenTarget = .own(bank)
        if chosenFrom == bank { chosenFrom = nil }
        withAnimation(motion.reduce ? nil : motion.calmAnimation(.snap)) {
            step = .amount
        }
    }

    private func saveInlineIBAN(for bank: BankID) {
        fieldFocused = false
        guard isValidIBAN(inlineIBAN) else {
            inlineIBANError = "Ese IBAN no es correcto: revisa los números."
            errorTick += 1
            return
        }
        do {
            try accountBook.setIBAN(inlineIBAN, for: bank)
            inlineIBANError = nil
            missingIBANBank = nil
            chosenTarget = .own(bank)
            if chosenFrom == bank { chosenFrom = nil }
            withAnimation(motion.reduce ? nil : motion.calmAnimation(.snap)) {
                step = .amount
            }
        } catch {
            inlineIBANError = "No se pudo guardar. Inténtalo de nuevo."
            errorTick += 1
        }
    }

    private func selectPayee(_ payee: Payee) {
        guard payee.iban != nil || payee.phone != nil else { return }
        chosenTarget = .payee(payee.id)
        withAnimation(motion.reduce ? nil : motion.calmAnimation(.snap)) {
            step = .amount
        }
    }

    private func saveInlinePayee() {
        fieldFocused = false
        let trimmedName = newPayeeName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            newPayeeError = "Escribe el nombre del contacto."
            errorTick += 1
            return
        }
        let rawIBAN = newPayeeIBAN.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawPhone = newPayeePhone.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawIBAN.isEmpty || !rawPhone.isEmpty else {
            newPayeeError = "Escribe un IBAN o un número de móvil."
            errorTick += 1
            return
        }
        var cleanIBAN: String?
        if !rawIBAN.isEmpty {
            guard isValidIBAN(rawIBAN) else {
                newPayeeError = "Ese IBAN no es correcto: revisa los números."
                errorTick += 1
                return
            }
            cleanIBAN = normalizeIBAN(rawIBAN)
        }
        var cleanPhone: String?
        if !rawPhone.isEmpty {
            guard let normalized = normalizeSpanishMobile(rawPhone) else {
                newPayeeError = "Escribe un móvil español de 9 cifras."
                errorTick += 1
                return
            }
            cleanPhone = normalized
        }
        let payee = Payee(name: trimmedName, iban: cleanIBAN, phone: cleanPhone)
        do {
            try accountBook.addPayee(payee)
            newPayeeName = ""
            newPayeeIBAN = ""
            newPayeePhone = ""
            newPayeeError = nil
            addingPayee = false
            chosenTarget = .payee(payee.id)
            withAnimation(motion.reduce ? nil : motion.calmAnimation(.snap)) {
                step = .amount
            }
        } catch {
            newPayeeError = "No se pudo guardar. Inténtalo de nuevo."
            errorTick += 1
        }
    }

    private func payeeSubtitle(_ payee: Payee) -> String {
        if let iban = payee.iban { return maskedIBAN(iban) }
        if let phone = payee.phone { return maskedPhone(phone) }
        return "Sin datos"
    }

    private func payeeSpokenSubtitle(_ payee: Payee) -> String {
        if let iban = payee.iban { return maskedIBAN(iban) }
        if let phone = payee.phone { return spokenMaskedPhone(phone) }
        return "Sin datos"
    }

    private func sourceChoices(for cents: Int) -> [SourceChoice] {
        let snapshot = model.snapshot
        var balances: [BankID: Int] = [:]
        var estimated = Set<BankID>()
        for bank in BankID.allCases {
            if let info = snapshot.balances[bank] {
                balances[bank] = info.cents
                if info.estimated { estimated.insert(bank) }
            }
        }
        var included = Set(BankID.allCases)
        if case .own(let dest) = chosenTarget {
            included.remove(dest)
        }
        let ranked = whereToPay(
            amountCents: cents,
            balances: balances,
            floors: accountBook.book.floors,
            upcoming: cachedUpcoming,
            included: included,
            estimated: estimated
        )
        var choices = ranked.map { SourceChoice(option: $0, hasKnownBalance: true) }
        let present = Set(ranked.map(\.bank))
        for bank in BankID.allCases where included.contains(bank) && !present.contains(bank) {
            choices.append(
                SourceChoice(
                    option: PayOption(bank: bank, leftAfterCents: -cents, fits: false, isEstimated: true),
                    hasKnownBalance: false
                )
            )
        }
        return choices
    }

    private func resolvedFrom(among choices: [SourceChoice]) -> BankID? {
        if let chosenFrom, choices.contains(where: { $0.option.bank == chosenFrom }) {
            return chosenFrom
        }
        let isPayeeTarget: Bool = if case .payee = chosenTarget { true } else { false }
        if targetPasteKind == .phone || isPayeeTarget {
            if let nonTRFit = choices.first(where: { $0.hasKnownBalance && $0.option.fits && $0.option.bank != .tr }) {
                return nonTRFit.option.bank
            }
            if let nonTR = choices.first(where: { $0.option.bank != .tr }) {
                return nonTR.option.bank
            }
        }
        return choices.first(where: { $0.hasKnownBalance && $0.option.fits })?.option.bank
            ?? choices.first?.option.bank
    }

    private func prepareTransfer(from: BankID, target: MoveTarget, cents: Int) {
        let isPayeeTarget: Bool = if case .payee = target { true } else { false }
        guard !(from == .tr && isPayeeTarget), let copied = clipboardValue(for: target) else {
            slideAttempt += 1
            errorTick += 1
            return
        }
        Pasteboard.copy(copied.value)
        model.addPendingMove(PendingMove(from: from, target: target, amountCents: cents, createdAt: Date()))
        preparedTick += 1
        // El paso «listo» sustituye al del importe con un fundido; su contenido hace después su propia entrada.
        withAnimation(motion.fade) {
            step = .ready(from: from, target: target, amountCents: cents, kind: copied.kind)
        }
    }
}
