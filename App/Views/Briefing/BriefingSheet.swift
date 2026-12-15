import SwiftUI
import MiBancoCore

/// Hoja de «Tu resumen» y el asistente Nyx (Plan 4b, tareas 9, 10 y 13 ampliada A1–A6; Nyx Fase 2 N9–N14).
/// Orden exacto (A1 / §6.6):
/// 1. Puesta al día (saludo, apertura del catálogo, titular, secciones, foco/consejo y «Lo que he visto»).
/// 2. «Te puede interesar» (hasta 3 tarjetas con «Me interesa» / «No me interesa»).
/// 3. «Pregúntame» (campo, micrófono local, fichas sugeridas y respuesta factual de Nyx).
/// Vive en `RootSheet`: nunca aparece encima del bloqueo y se cierra al bloquear o salir de primer plano.
struct BriefingSheet: View {
    let model: LedgerModel
    let portfolio: PortfolioModel
    let accountBook: AccountBookModel
    let briefingModel: BriefingModel
    let speaker: BriefingSpeaker
    var entry: NyxSheetEntry = .dailyUpdate
    let onAction: (BriefingAction) -> Void
    var onNyxAction: (NyxAction, String) -> Void = { _, _ in }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.motion) private var motion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(AppPreferences.self) private var preferences
    @Environment(\.presentationGate) private var gate

    /// B1: cada entrada de la hoja estrena número; cada bloque entra solo (120 ms × 0,92ⁿ) y `entranceCompleted` llega
    /// cuando ha entrado el último bloque (`finishEntranceLater`), o antes con un toque.
    @State private var entranceToken = 0
    @State private var entranceCompleted = false
    /// true solo si el dueño tocó durante la entrada para terminarla al instante (corta también la cuenta de 0,9 s).
    @State private var userSkippedEntrance = false
    @State private var dailyUpdateExpanded: Bool
    @State private var undoStates: [String: NyxUndoState] = [:]
    /// Ronda 3 (N-2): la comprobación que para la escucha si una inactiva explicada no va seguida de activa.
    @State private var inactiveListenCheck: Task<Void, Never>?
    @State private var undoTasks: [String: Task<Void, Never>] = [:]
    @State private var listener = NyxListener()
    @State private var questionDraft = ""
    @State private var askTask: Task<Void, Never>?
    @State private var feedbackTick = 0
    @State private var errorTick = 0
    @FocusState private var questionFocused: Bool
    /// m-7: las barras de voz ocupan su sitio (`waveInLayout`) y se ven (`waveShown`); al parar, primero se apagan y,
    /// acabado el fundido, dejan el sitio.
    /// I-5, solo demo (`-MiBancoDemoBriefingDelay`): el resumen aún no ha «llegado» a la hoja.
    @State private var demoBriefingHeld: Bool = {
        #if DEBUG
        return DemoMode.briefingDelaySeconds != nil
        #else
        return false
        #endif
    }()
    @State private var waveInLayout = false
    @State private var waveShown = false
    /// Ronda 3: dónde están la barra de abajo, la respuesta y la lista (sin redibujar la hoja a cada fotograma).
    /// Ronda 4 (R3-1): y si hay una respuesta «por enseñar», que lo está una vez por motivo (`revealAnswerIfCovered`).
    @State private var answerReveal = AnswerRevealMetrics()
    /// Ronda 3: la lista se sube por su desplazamiento, no con `scrollTo(anchor: .bottom)`, que se alinea con el hueco
    /// de abajo de antes de que la barra cambie de alto (y la respuesta se quedaba debajo de «Vale» o de las barras).
    @State private var briefingScroll = ScrollPosition(idType: Never.self)
    /// Ronda 3: aire mínimo entre la respuesta y la barra de abajo.
    static let answerClearance: CGFloat = 8
    /// Animaciones 4: el hueco de las barras compactas de la escucha dentro del campo (7 barras de 3 pt, más aire).
    static let listeningWaveWidth: CGFloat = 45
    @State private var didAutoRead = false

    init(
        model: LedgerModel,
        portfolio: PortfolioModel,
        accountBook: AccountBookModel,
        briefingModel: BriefingModel,
        speaker: BriefingSpeaker,
        entry: NyxSheetEntry = .dailyUpdate,
        onAction: @escaping (BriefingAction) -> Void,
        onNyxAction: @escaping (NyxAction, String) -> Void = { _, _ in }
    ) {
        self.model = model
        self.portfolio = portfolio
        self.accountBook = accountBook
        self.briefingModel = briefingModel
        self.speaker = speaker
        self.entry = entry
        self.onAction = onAction
        self.onNyxAction = onNyxAction
        _dailyUpdateExpanded = State(initialValue: entry == .dailyUpdate)
    }

    /// El resumen que enseña la hoja (en la demo, retenido mientras `-MiBancoDemoBriefingDelay` lo diga).
    private var shownBriefing: Briefing? { demoBriefingHeld ? nil : briefingModel.briefing }

    private var highlightedEntryID: String? {
        if case .message(let id) = entry, !id.isEmpty { return id }
        return nil
    }

    private var demoKeepsVisible: Bool {
        #if DEBUG
        return DemoMode.isActive && (DemoMode.briefingMode != nil || DemoMode.nyxScenario != nil)
        #else
        return false
        #endif
    }

    var body: some View {
        #if DEBUG
        // Animaciones: cuántas veces se calcula la hoja (el nivel de la voz no debe hacerla recalcular).
        let _ = (AnimProbe.shared.sheetBodies += 1)
        #endif
        ZStack {
            Theme.canvas.ignoresSafeArea()

            if let briefing = shownBriefing {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 20) {
                            header(for: briefing)

                            if !briefingModel.openingText.isEmpty {
                                openingBlock
                                    .modifier(BriefingReveal(stage: 1, completed: entranceCompleted, token: entranceToken))
                            }

                            if dailyUpdateExpanded {
                                BriefingLineView(
                                    parts: briefing.headline,
                                    role: .sheetTitle,
                                    color: Theme.label
                                )
                                .modifier(SpokenHighlight(id: "headline", current: speaker.currentLine))
                                .modifier(BriefingReveal(stage: 2, completed: entranceCompleted, token: entranceToken))

                                ForEach(Array(briefing.sections.enumerated()), id: \.element.id) { index, section in
                                    sectionCard(section)
                                        .modifier(BriefingReveal(stage: 3 + min(index, 5), completed: entranceCompleted, token: entranceToken))
                                }

                                if let focus = briefingModel.dailyUpdate?.focus {
                                    focusBlock(focus)
                                        .modifier(SpokenHighlight(id: "nyx-focus", current: speaker.currentLine))
                                        .modifier(BriefingReveal(stage: 8, completed: entranceCompleted, token: entranceToken))
                                } else if let tip = briefing.tip {
                                    tipCard(tip)
                                        .modifier(SpokenHighlight(id: tip.id, current: speaker.currentLine))
                                        .modifier(BriefingReveal(stage: 8, completed: entranceCompleted, token: entranceToken))
                                }

                                if let seenText = nyxSeenLine(briefingModel.seenSinceLastLookCount, hidden: preferences.privateMode) {
                                    seenSummaryRow(text: seenText, scrollProxy: proxy)
                                        .modifier(BriefingReveal(stage: 8, completed: entranceCompleted, token: entranceToken))
                                }
                            } else {
                                collapsedDailyUpdateButton
                                    .modifier(BriefingReveal(stage: 2, completed: entranceCompleted, token: entranceToken))
                            }

                            NyxSeenList(
                                entries: briefingModel.nyxEntries,
                                initialNewIDs: briefingModel.initialNewEntryIDs,
                                state: model.state,
                                hidden: preferences.privateMode,
                                undoStates: undoStates,
                                highlightedEntryID: highlightedEntryID,
                                now: briefingModel.input?.now ?? AppClock.now,
                                onAction: { action, entry in
                                    handleMessageAction(action, entryID: entry.id, previousStatus: entry.status)
                                },
                                onDismiss: { entry in
                                    dismissEntry(entry)
                                },
                                onUndo: { id in
                                    performUndo(for: id)
                                }
                            )
                            .id("nyx-seen-list")
                            .modifier(BriefingReveal(stage: 8, completed: entranceCompleted, token: entranceToken))

                            if !briefingModel.cards.isEmpty {
                                interestCardsBlock
                                    .modifier(BriefingReveal(stage: 8, completed: entranceCompleted, token: entranceToken))
                            }

                            askBlock(scrollProxy: proxy)
                                .modifier(BriefingReveal(stage: 8, completed: entranceCompleted, token: entranceToken))
                        }
                        .padding(.horizontal, Theme.Space.gutter)
                        .padding(.top, 20)
                        .padding(.bottom, 110)
                    }
                    .accessibilityIdentifier("briefing-scroll")
                    .scrollIndicators(.hidden)
                    .scrollDismissesKeyboard(.interactively)
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        if !questionFocused {
                            // La medida de la barra dice si ya lleva dentro las barras de voz (ronda 4).
                            let hasWave = waveInLayout
                            bottomDoneBar
                                .onGeometryChange(for: AnswerRevealBarEdge.self) {
                                    AnswerRevealBarEdge(top: $0.frame(in: .global).minY, hasWave: hasWave)
                                } action: {
                                    answerReveal.bar = $0
                                    scheduleAnswerRevealCheck()
                                    #if DEBUG
                                    AnimProbe.shared.nyxBarTop($0.top)
                                    #endif
                                }
                        }
                    }
                    // Ronda 3 (NyxVoiceUITests y NyxRonda3UITests en 47129437057/47130379618): la respuesta llegaba
                    // mientras se iba el teclado y se quedaba debajo de «Vale» (su «Escuchar» cerraba la hoja), y al
                    // leerla las barras de voz hacían crecer la barra de abajo sobre su «Parar». Mientras la respuesta
                    // esté «por enseñar» (acaba de llegar o se empieza a leer, y el dueño no ha tocado la lista), si la
                    // barra de abajo la tapa, la lista sube lo justo para dejarla entera encima.
                    // Ronda 4 (R3-1): «por enseñar» se acaba. En cuanto la disposición que esperaba está asentada
                    // (`AnswerRevealMetrics.layoutSettled`) y la respuesta queda enseñada, la lista no vuelve a moverse
                    // sola hasta otra respuesta u otra lectura.
                    .scrollPosition($briefingScroll)
                    .onScrollGeometryChange(for: ScrollGeometry.self) { $0 } action: { _, geometry in
                        answerReveal.offsetY = geometry.contentOffset.y
                        #if DEBUG
                        AnimProbe.shared.nyxListOffset(geometry.contentOffset.y)
                        #endif
                        answerReveal.maxOffsetY = geometry.contentSize.height + geometry.contentInsets.bottom
                            - geometry.containerSize.height
                        scheduleAnswerRevealCheck()
                    }
                    .onScrollPhaseChange { old, phase in
                        answerReveal.userDragging = (phase == .interacting)
                        if phase == .interacting { endAnswerReveal() }
                        // El recorrido de una subida ha terminado, llegara o no a su destino.
                        if old == .animating, phase == .idle {
                            answerReveal.liftEnded = true
                            scheduleAnswerRevealCheck()
                        }
                    }
                    // Ronda 4: el teclado está «puesto» desde que empieza a salir hasta que ACABA de irse.
                    .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
                        answerReveal.keyboardUp = true
                    }
                    .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidHideNotification)) { _ in
                        answerReveal.keyboardUp = false
                        scheduleAnswerRevealCheck()
                    }
                    .simultaneousGesture(
                        TapGesture().onEnded {
                            completeEntrance()
                        },
                        including: entranceCompleted ? .subviews : .all
                    )
                    .onChange(of: questionFocused) { _, focused in
                        guard focused else { return }
                        endAnswerReveal()
                        Task {
                            try? await Task.sleep(for: .milliseconds(180))
                            withAnimation(motion.calmAnimation(.snap)) {
                                proxy.scrollTo("assistant-input-anchor", anchor: .center)
                            }
                        }
                    }
                    .task(id: entry) {
                        guard entry != .dailyUpdate else { return }
                        try? await Task.sleep(for: .milliseconds(120))
                        guard !Task.isCancelled else { return }
                        completeEntrance()
                        endAnswerReveal()
                        withAnimation(motion.reduce ? nil : motion.animation(.enter)) {
                            switch entry {
                            case .dailyUpdate:
                                break
                            case .ask:
                                proxy.scrollTo("assistant-input-anchor", anchor: .center)
                            case .seen:
                                proxy.scrollTo("nyx-seen-list", anchor: .top)
                            case .message(let id):
                                proxy.scrollTo(id.isEmpty ? "nyx-seen-list" : "nyx-row-\(id)", anchor: .center)
                            }
                        }
                    }
                }
            } else {
                VStack(spacing: 16) {
                    Spacer(minLength: 0)
                    ProgressView()
                        .tint(Theme.label2)
                    Text("Preparando tu resumen…")
                        .titan(.callout)
                        .foregroundStyle(Theme.label2)
                    Spacer(minLength: 0)
                    Button {
                        speaker.stop()
                        dismiss()
                    } label: {
                        Text("Cerrar")
                            .titan(.option)
                            .foregroundStyle(Theme.label)
                            .padding(.horizontal, 20)
                            .frame(minHeight: 48)
                            .background(Theme.raised, in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.pressable)
                    .padding(.bottom, 16)
                }
                .padding(.horizontal, Theme.Space.gutter)
            }

            // Segunda línea de defensa frente a capturas en segundo plano.
            if scenePhase != .active && !demoKeepsVisible {
                Theme.canvas
                    .ignoresSafeArea()
                    .accessibilityHidden(true)
            }
        }
        #if DEBUG
        // Para las pruebas (lote final y N12): qué línea dibuja su resalte y qué texto entrega la voz, dentro de la hoja.
        .overlay(alignment: .topLeading) {
            DrawnLineProbe(entranceToken: entranceToken, spokenText: speaker.lastSpokenText)
        }
        .overlay(alignment: .topTrailing) { AnimProbeView() }
        // Ronda 1 (C-1): cuántas veces la escena pasó a inactiva mientras Nyx pedía un permiso, y si escucha.
        .overlay(alignment: .bottomLeading) {
            if DemoMode.isActive {
                Color.clear
                    .frame(width: 1, height: 1)
                    .accessibilityElement()
                    .accessibilityIdentifier("nyx-mic-probe")
                    .accessibilityValue("inactivas=\(NyxPermissionPrompt.inactiveWhileAsking);escuchando=\(listener.isListening ? 1 : 0)")
                    .allowsHitTesting(false)
            }
        }
        // Unión Nyx + seguridad (I-1): empezar y acabar una grabación simulada con la hoja abierta.
        .overlay(alignment: .top) {
            if DemoMode.showsCaptureSwitch {
                DemoCaptureSwitch()
            }
        }
        .task {
            guard let seconds = DemoMode.briefingDelaySeconds else { return }
            try? await Task.sleep(for: .seconds(seconds))
            demoBriefingHeld = false
        }
        #endif
        // B1: la entrada se da por acabada cuando ha entrado el último bloque (o antes, con un toque).
        .task(id: entranceToken) { await finishEntranceLater(token: entranceToken) }
        .presentationDragIndicator(.visible)
        .sensoryFeedback(Haptics.detent, trigger: feedbackTick)
        .sensoryFeedback(Haptics.error, trigger: errorTick)
        .onAppear {
            briefingModel.setSheetVisible(true)
            #if DEBUG
            answerReveal.publishProbe()
            #endif
        }
        // m-13: la entrada (y su reloj) empieza cuando HAY resumen: al abrir si ya está, o cuando llega. Antes contaba
        // desde que se abría la hoja y un resumen que llegaba tarde aparecía de golpe, sin entrada.
        .onChange(of: shownBriefing != nil, initial: true) { _, has in
            if has, entranceToken == 0 { startEntrance() }
            if has, !didAutoRead, entry == .dailyUpdate,
               let briefing = shownBriefing,
               briefingModel.assistantPreferences.nyxReadAloudWithHeadphones,
               BriefingSpeaker.outputIsPrivate {
                didAutoRead = true
                if !speaker.isSpeaking {
                    toggleBriefingSpeech(briefing)
                }
            }
        }
        .onDisappear {
            askTask?.cancel()
            listener.stop()
            for task in undoTasks.values { task.cancel() }
            undoTasks.removeAll()
            undoStates.removeAll()
            speaker.stop()
            briefingModel.setSheetVisible(false)
        }
        .onChange(of: scenePhase) { _, phase in sceneChanged(phase) }
        #if DEBUG
        .onChange(of: NyxDemoScene.shared.tick) { _, _ in sceneChanged(NyxDemoScene.shared.phase) }
        #endif
        .onChange(of: speaker.activeTarget == .answer) { _, readingAnswer in
            if readingAnswer {
                armAnswerReveal(.reading)
            } else if answerReveal.trigger == .reading {
                // La lectura se paró antes de que la barra llegara a crecer: ya no hay nada que esperar.
                endAnswerReveal()
            }
        }
        .onChange(of: speaker.isSpeaking) { _, speaking in
            if speaking {
                waveInLayout = true
                withAnimation(motion.fade) { waveShown = true }
            } else {
                withAnimation(motion.fade) { waveShown = false }
            }
        }
        .task(id: waveShown) {
            guard !waveShown, waveInLayout else { return }
            try? await Task.sleep(for: .seconds(motion.fadeDuration))
            guard !Task.isCancelled, !waveShown else { return }
            waveInLayout = false
        }
        #if DEBUG
        // Para las pruebas (B2): qué línea suena.
        .onChange(of: speaker.currentLine, initial: true) { _, line in LaunchProbe.shared.spokenLine = line ?? "-" }
        #endif
    }

    // MARK: - Cabecera

    private func header(for briefing: Briefing) -> some View {
        let topBarLayout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(spacing: 10))
        return VStack(alignment: .leading, spacing: 14) {
            topBarLayout {
                HStack(spacing: 8) {
                    AppMark(size: 28)
                    Text(assistantName)
                        .titan(.captionStrong)
                        .foregroundStyle(Theme.label2)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(assistantName)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("nyx-sheet-title")

                if !typeSize.isAccessibilitySize {
                    Spacer(minLength: 8)
                }

                HStack(spacing: 10) {
                    let speakingBriefing = speaker.activeTarget == .briefing
                    Button {
                        toggleBriefingSpeech(briefing)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: speakingBriefing ? "stop.fill" : "speaker.wave.2")
                                .font(.system(size: 14, weight: .semibold))
                                .accessibilityHidden(true)
                            Text(speakingBriefing ? "Parar" : "Escuchar")
                                .titan(.captionStrong)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                        }
                        .foregroundStyle(Theme.label)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 44)
                        .background(Theme.raised, in: Capsule())
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.pressable)
                    .accessibilityLabel(speakingBriefing ? "Parar" : "Escuchar")
                    .accessibilityIdentifier("briefing-listen")
                    #if DEBUG
                    // Solo DEBUG, para las pruebas (B2): qué línea suena (el fondo de la hoja no se ve con ella delante).
                    .accessibilityValue(DemoMode.isActive ? (speaker.currentLine ?? "-") : "")
                    #endif

                    if typeSize.isAccessibilitySize {
                        Spacer(minLength: 8)
                    }

                    Button {
                        speaker.stop()
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Theme.label2)
                            .frame(width: 44, height: 44)
                            .background(Theme.raised, in: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(.pressable)
                    .accessibilityLabel("Cerrar")
                    .accessibilityIdentifier("briefing-close")
                }
            }

            Text(briefing.greeting)
                .titan(.largeTitle)
                .foregroundStyle(Theme.label)
                .accessibilityAddTraits(.isHeader)
                .modifier(BriefingReveal(stage: 1, completed: entranceCompleted, token: entranceToken))
        }
    }

    private var openingBlock: some View {
        // Ronda 1 (I-2): si el ojo se cierra con la hoja abierta, la apertura pierde también horas y recuentos.
        Text(preferences.privateMode ? nyxWithoutDigits(briefingModel.openingText) : briefingModel.openingText)
            .titan(.body)
            .foregroundStyle(Theme.label2)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - Secciones del resumen

    private func sectionCard(_ section: BriefingSection) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(section.title)
                .titan(.header)
                .foregroundStyle(Theme.label3)
                .padding(.horizontal, 6)
                .accessibilityAddTraits(.isHeader)

            VStack(spacing: 0) {
                ForEach(Array(section.lines.enumerated()), id: \.element.id) { index, line in
                    briefingRow(line, idPrefix: "briefing-line")
                    if index < section.lines.count - 1 {
                        Rectangle()
                            .fill(Theme.separator)
                            .frame(height: 0.5)
                            .padding(.leading, 16)
                    }
                }
            }
            .background(Theme.grouped, in: RoundedRectangle(cornerRadius: Theme.Radius.group, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.group, style: .continuous))
        }
    }

    @ViewBuilder
    private func briefingRow(_ line: BriefingLine, idPrefix: String) -> some View {
        let isHeroTotal = idPrefix == "briefing-line" && line.id == "money-total"
        // B2: la línea que suena ahora (solo en el resumen, no en las respuestas): se resalta y su importe rueda otra vez
        // desde 0 mientras se lee (con el ojo cerrado no hay cifra que rodar: `BriefingLineView` dibuja la máscara).
        let spokenNow = idPrefix == "briefing-line" && speaker.currentLine == line.id
        let content = HStack(alignment: .center, spacing: 10) {
            BriefingLineView(
                parts: line.parts,
                role: .row,
                color: Theme.label,
                countsFirstAmount: isHeroTotal || spokenNow,
                snapCountImmediately: userSkippedEntrance && !spokenNow,
                closedParts: line.closedParts
            )
            .id(spokenNow ? "leyendo-\(line.id)" : line.id)
            .transition(.identity)
            .frame(maxWidth: .infinity, alignment: .leading)

            if line.action != nil {
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.passive)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .modifier(SpokenHighlight(id: line.id, current: idPrefix == "briefing-line" ? speaker.currentLine : nil))

        if let action = line.action {
            Button {
                trigger(action)
            } label: {
                content
            }
            .buttonStyle(RowPressStyle(background: Theme.raised))
            .accessibilityIdentifier("\(idPrefix)-\(line.id)")
        } else {
            content
        }
    }

    // MARK: - Foco de Nyx («Para tener en cuenta») y novedades

    private func focusBlock(_ focus: NyxMessage) -> some View {
        let available = nyxAvailableActions(focus, state: model.state)
        let titles = NyxActionHandler.titles(for: available, in: focus, hidden: preferences.privateMode)
        return VStack(alignment: .leading, spacing: 8) {
            Text(nyxFocusHeader)
                .titan(.header)
                .foregroundStyle(Theme.label3)
                .padding(.horizontal, 6)
                .accessibilityAddTraits(.isHeader)

            NyxMessageRow(
                entryID: focus.id,
                message: focus,
                delivery: nil,
                hidden: preferences.privateMode,
                actions: available,
                actionTitles: titles,
                undoState: undoStates[focus.id],
                showDismiss: false,
                isHighlighted: true,
                containerID: "nyx-focus",
                onAction: { action in
                    handleMessageAction(action, entryID: focus.id, previousStatus: .seen)
                },
                onDismiss: {},
                onUndo: { performUndo(for: focus.id) },
                listenAction: {
                    listener.stop()
                    let spoken = nyxDisplayText(focus, hidden: preferences.privateMode)
                    speaker.toggle(spoken, target: .message(focus.id))
                },
                isListening: speaker.activeTarget == .message(focus.id)
            )
        }
    }

    private func seenSummaryRow(text: String, scrollProxy: ScrollViewProxy) -> some View {
        let stacked = typeSize >= .xxLarge
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            Text(text)
                .titan(.callout)
                .foregroundStyle(Theme.label2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentTransition(.identity)
                .accessibilityLabel(text)
                .accessibilityIdentifier("nyx-seen-line")

            Button {
                // Ronda 4: el dueño lleva la lista a otro sitio; la respuesta deja de estar por enseñar.
                endAnswerReveal()
                withAnimation(motion.reduce ? nil : motion.animation(.enter)) {
                    scrollProxy.scrollTo("nyx-seen-list", anchor: .top)
                }
            } label: {
                Text("Ver lo que he visto")
                    .titan(.captionStrong)
                    .foregroundStyle(Theme.label)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .frame(minHeight: 44)
                    .background(Theme.raised, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.pressable)
            .layoutPriority(1)
            .accessibilityLabel("Ver lo que he visto")
            .accessibilityIdentifier("nyx-see-what-i-saw")
        }
        .padding(16)
        .background(Theme.grouped, in: RoundedRectangle(cornerRadius: Theme.Radius.group, style: .continuous))
    }

    private var collapsedDailyUpdateButton: some View {
        Button {
            withAnimation(motion.reduce ? motion.fade : motion.animation(.enter)) {
                dailyUpdateExpanded = true
            }
        } label: {
            HStack(spacing: 10) {
                Text("Ver la puesta al día de hoy")
                    .titan(.option)
                    .foregroundStyle(Theme.label)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.down")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.label3)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 50)
            .background(Theme.grouped, in: RoundedRectangle(cornerRadius: Theme.Radius.group, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.group, style: .continuous))
        }
        .buttonStyle(.pressable)
        .accessibilityIdentifier("nyx-expand-daily-update")
    }

    // MARK: - Consejo

    private func tipCard(_ tip: BriefingLine) -> some View {
        let isShortfall = tip.id == "tip-shortfall"
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "lightbulb")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(isShortfall ? Theme.warning : Theme.label)
                    .frame(width: 28, height: 28)
                    .accessibilityHidden(true)

                BriefingLineView(
                    parts: tip.parts,
                    role: .callout,
                    color: Theme.label,
                    closedParts: tip.closedParts
                )
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if let action = tip.action {
                let title = tipActionTitle(for: action, privateMode: preferences.privateMode)
                Button {
                    trigger(action)
                } label: {
                    Text(title)
                        .titan(.option)
                        .fontWeight(.semibold)
                        .foregroundStyle(Theme.canvas)
                        .padding(.horizontal, 18)
                        .frame(minHeight: 44)
                        .background(Theme.label, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.pressable)
                .accessibilityLabel(title)
                .accessibilityIdentifier("briefing-tip-action")
            }
        }
        .padding(16)
        .background(Theme.raised, in: RoundedRectangle(cornerRadius: Theme.Radius.group, style: .continuous))
    }

    private func tipActionTitle(for action: BriefingAction, privateMode: Bool) -> String {
        switch action {
        case .moveMoney(_, _, let cents):
            if !privateMode, let cents {
                return "Pasar \(formatEUR(cents))"
            }
            return "Preparar traspaso"
        case .openBudgets:
            return "Ver presupuestos"
        case .openInvestments:
            return "Ver inversiones"
        case .openBankSettings:
            return "Renovar"
        case .openMovement:
            return "Ver movimiento"
        }
    }

    // MARK: - «Te puede interesar» (A4)

    private var interestCardsBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Te puede interesar")
                .titan(.header)
                .foregroundStyle(Theme.label3)
                .padding(.horizontal, 6)
                .accessibilityAddTraits(.isHeader)

            VStack(spacing: 12) {
                ForEach(briefingModel.cards) { card in
                    interestCardView(card)
                }
            }
            .animation(motion.calmAnimation(.row), value: briefingModel.cards.map(\.id))
        }
    }

    private func interestCardView(_ card: InterestCard) -> some View {
        let liked = briefingModel.feedback(for: card.id) == .interested
        let actionsLayout = typeSize >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 8))

        return VStack(alignment: .leading, spacing: 10) {
            if let action = card.action {
                Button {
                    trigger(action)
                } label: {
                    interestCardHeaderAndBody(card, hasChevron: true)
                }
                .buttonStyle(.pressable)
                .accessibilityIdentifier("card-open-\(card.topic.rawValue)")
            } else {
                interestCardHeaderAndBody(card, hasChevron: false)
            }

            actionsLayout {
                Button {
                    let saved = briefingModel.recordCardFeedback(
                        .interested,
                        for: card,
                        state: model.state,
                        portfolio: portfolio.portfolioForBackup,
                        book: accountBook.book
                    )
                    if saved { feedbackTick += 1 } else { errorTick += 1 }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: liked ? "hand.thumbsup.fill" : "hand.thumbsup")
                            .font(.system(size: 13, weight: .medium))
                            .accessibilityHidden(true)
                        Text("Me interesa")
                            .titan(.captionStrong)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(liked ? Theme.canvas : Theme.label)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .frame(minHeight: 44)
                    .background(liked ? Theme.label : Theme.raised, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.pressable)
                .accessibilityLabel("Me interesa: \(card.title)")
                .accessibilityAddTraits(liked ? [.isSelected] : [])
                .accessibilityIdentifier("card-like-\(card.topic.rawValue)")

                Button {
                    withAnimation(motion.calmAnimation(.row)) {
                        let saved = briefingModel.recordCardFeedback(
                            .notInterested,
                            for: card,
                            state: model.state,
                            portfolio: portfolio.portfolioForBackup,
                            book: accountBook.book
                        )
                        if saved { feedbackTick += 1 } else { errorTick += 1 }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "hand.thumbsdown")
                            .font(.system(size: 13, weight: .medium))
                            .accessibilityHidden(true)
                        Text("No me interesa")
                            .titan(.captionStrong)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(Theme.label2)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .frame(minHeight: 44)
                    .background(Theme.raised, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.pressable)
                .accessibilityLabel("No me interesa: \(card.title)")
                .accessibilityIdentifier("card-dislike-\(card.topic.rawValue)")
            }
        }
        .padding(16)
        .background(Theme.grouped, in: RoundedRectangle(cornerRadius: Theme.Radius.group, style: .continuous))
    }

    private func interestCardHeaderAndBody(_ card: InterestCard, hasChevron: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: card.topic.symbol)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(card.topic == .shortfall ? Theme.warning : Theme.label2)
                    .accessibilityLabel(Text(verbatim: ""))
                    .accessibilityHidden(true)
                Text(card.title)
                    .titan(.cardTitle)
                    .foregroundStyle(Theme.label)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if hasChevron {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.passive)
                        .accessibilityHidden(true)
                }
            }
            BriefingLineView(parts: card.parts, role: .callout, color: Theme.label2, closedParts: card.closedParts)
            if let footer = card.footer {
                // U89: la nota de inversiones es el pie de la tarjeta, no un prefijo del texto.
                footnote(preferences.privateMode ? nyxWithoutDigits(footer) : footer)
                    .accessibilityIdentifier("card-footer-\(card.topic.rawValue)")
            }
        }
        .contentShape(Rectangle())
    }

    /// Pie en estilo secundario (letra pequeña, gris).
    private func footnote(_ text: String) -> some View {
        Text(text)
            .titan(.meta)
            .foregroundStyle(Theme.label2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - «Pregúntame» (A1–A3, A5)

    private func askBlock(scrollProxy: ScrollViewProxy) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                TextField("Pregúntame algo…", text: $questionDraft)
                    .titan(.body)
                    .foregroundStyle(Theme.label)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.sentences)
                    .focused($questionFocused)
                    .submitLabel(.send)
                    .onSubmit { submitQuestion(scrollProxy: scrollProxy) }
                    .padding(.leading, 14)
                    // Animaciones 4: mientras escucha, el texto dictado no pasa por debajo de las barras.
                    .padding(.trailing, listener.isListening ? Self.listeningWaveWidth : 0)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("assistant-question-field")
                    // Animaciones 4: mientras Nyx escucha, unas barras compactas junto al micrófono siguen la voz del
                    // dueño. Dentro del alto de la fila: nada crece ni se mueve (ni la lista, ni la barra de abajo, ni
                    // «Vale»); solo aparecen y se van fundiéndose. Hablando, las de siempre van encima de «Vale»: nunca
                    // dos ondas a la vez. Solo la onda lee el nivel.
                    .overlay(alignment: .trailing) {
                        if NyxListener.isAvailable {
                            let listening = listener.isListening && !speaker.isSpeaking
                            VoiceWave(speaking: listening, height: 20, voice: listener.voiceLevel, bars: 7, barWidth: 3,
                                      spacing: 3)
                                .frame(width: Self.listeningWaveWidth - 6)
                                .opacity(listening ? 1 : 0)
                                .animation(motion.fade, value: listening)
                                #if DEBUG
                                .onChange(of: listening) { _, now in if now { AnimProbe.shared.listeningWaves += 1 } }
                                #endif
                        }
                    }

                if NyxListener.isAvailable {
                    Button {
                        speaker.stop()
                        listener.toggle(
                            canListen: listenGuard(),
                            onUpdate: { partial in questionDraft = partial },
                            onFinish: { finalText in
                                questionDraft = ""
                                submit(question: finalText, scrollProxy: scrollProxy)
                            }
                        )
                    } label: {
                        Image(systemName: listener.permissionDenied ? "mic.slash" : (listener.isListening ? "mic.fill" : "mic"))
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(listener.isListening ? Theme.label : (listener.permissionDenied ? Theme.passive : Theme.label2))
                            .frame(width: 44, height: 44)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.pressable)
                    .accessibilityLabel(listener.permissionDenied
                                        ? "Hablar, sin permiso del micrófono"
                                        : (listener.isListening ? "Parar de escuchar" : "Hablar"))
                    .accessibilityValue(listener.permissionDenied ? "sin permiso" : (listener.isListening ? "escuchando" : ""))
                    .accessibilityIdentifier("nyx-mic")
                }

                let canSend = !questionDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !briefingModel.isAnswering
                Button {
                    submitQuestion(scrollProxy: scrollProxy)
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundStyle(canSend ? Theme.label : Theme.passive)
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(.pressable)
                .disabled(!canSend)
                .accessibilityLabel("Preguntar")
                .accessibilityIdentifier("assistant-send")
            }
            .background(Theme.raised, in: RoundedRectangle(cornerRadius: Theme.Radius.group, style: .continuous))
            .id("assistant-input-anchor")

            // Ronda 2 (m-E): con permiso, pero la escucha no llegó a empezar: se dice qué hacer.
            if NyxListener.isAvailable && listener.needsRetry && !listener.isListening && !listener.permissionDenied {
                Text(NyxListener.retryExplanation)
                    .titan(.meta)
                    .foregroundStyle(Theme.label2)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("nyx-mic-retry")
                    .padding(.horizontal, 6)
            }

            // Ronda 1 (I-1 de la revisión B): sin permiso de micrófono o de voz, se dice qué pasa y cómo activarlo.
            if NyxListener.isAvailable && listener.permissionDenied {
                VStack(alignment: .leading, spacing: 8) {
                    Text(NyxListener.deniedExplanation)
                        .titan(.meta)
                        .foregroundStyle(Theme.label2)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("nyx-mic-denied")
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    } label: {
                        Text("Abrir Ajustes")
                            .titan(.captionStrong)
                            .foregroundStyle(Theme.label)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 44)
                            .background(Theme.raised, in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.pressable)
                    .accessibilityIdentifier("nyx-mic-settings")
                }
                .padding(.horizontal, 6)
            }

            if !briefingModel.chips.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(briefingModel.chips) { chip in
                            Button {
                                submit(question: chip.question, scrollProxy: scrollProxy)
                            } label: {
                                Text(chip.label)
                                    .titan(.captionStrong)
                                    .foregroundStyle(Theme.label)
                                    .padding(.horizontal, 14)
                                    .frame(minHeight: 44)
                                    .background(Theme.raised, in: Capsule())
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(.pressable)
                            .accessibilityIdentifier("assistant-chip-\(chip.id)")
                        }
                    }
                    .padding(.vertical, 2)
                }
                .scrollIndicators(.hidden)
                .accessibilityIdentifier("assistant-chips-scroll")
            }

            if briefingModel.isAnswering {
                HStack(spacing: 10) {
                    ProgressView()
                        .tint(Theme.label2)
                    Text("Estoy mirando tus datos…")
                        .titan(.callout)
                        .foregroundStyle(Theme.label2)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.grouped, in: RoundedRectangle(cornerRadius: Theme.Radius.group, style: .continuous))
                .id("assistant-answer-anchor")
            } else if let answer = briefingModel.lastAnswer {
                // Ronda 4: la medida lleva el número de la respuesta con la que se dibujó esta tarjeta; la de la tarjeta
                // anterior (o la de esta antes de recolocarse) no vale para enseñar la nueva.
                let serial = answerReveal.answerSerial
                answerCard(answer)
                    .id("assistant-answer-anchor")
                    // Ronda 3: dónde acaba la respuesta en pantalla (para que la barra de abajo nunca tape sus botones).
                    .onGeometryChange(for: AnswerRevealAnswerEdge.self) {
                        AnswerRevealAnswerEdge(serial: serial, bottom: $0.frame(in: .global).maxY)
                    } action: {
                        answerReveal.answer = $0
                        scheduleAnswerRevealCheck()
                    }
            }
        }
    }

    private func answerCard(_ answer: AssistantAnswer) -> some View {
        VStack(spacing: 0) {
            // U89: la nota de inversiones va al final, como pie en estilo secundario, sin separador ni flecha.
            let rows = answer.lines.filter { $0.id != investmentDataOnlyLineID }
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, line in
                briefingRow(line, idPrefix: "answer-line")
                if index < rows.count - 1 {
                    Rectangle()
                        .fill(Theme.separator)
                        .frame(height: 0.5)
                        .padding(.leading, 16)
                }
            }
            if let note = answer.lines.first(where: { $0.id == investmentDataOnlyLineID }) {
                footnote(preferences.privateMode
                         ? BriefingLineView.maskedVisualText(for: note.shownParts(hidden: true))
                         : BriefingLineView.accessibleText(for: note.parts, hidden: false))
                    .padding(.horizontal, 16)
                    .padding(.bottom, 12)
                    .accessibilityIdentifier("answer-note-\(investmentDataOnlyLineID)")
            }

            let speakingAnswer = speaker.activeTarget == .answer
            HStack {
                Spacer(minLength: 0)
                Button {
                    listener.stop()
                    let raw = spokenAssistantAnswer(answer, privateMode: preferences.privateMode)
                    let spoken = preferences.privateMode ? nyxWithoutDigits(raw) : raw
                    speaker.toggle(spoken, target: .answer)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: speakingAnswer ? "stop.fill" : "speaker.wave.2")
                            .font(.system(size: 13, weight: .semibold))
                            .accessibilityHidden(true)
                        Text(speakingAnswer ? "Parar" : "Escuchar")
                            .titan(.captionStrong)
                    }
                    .foregroundStyle(Theme.label2)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .background(Theme.raised, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.pressable)
                .accessibilityLabel(speakingAnswer ? "Parar" : "Escuchar")
                .accessibilityIdentifier("nyx-listen-answer")
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 10)
            .padding(.top, 2)
        }
        .background(Theme.grouped, in: RoundedRectangle(cornerRadius: Theme.Radius.group, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.group, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("assistant-answer-card")
    }

    // MARK: - Botón inferior «Vale»

    private var bottomDoneBar: some View {
        VStack(spacing: 0) {
            // B2: mientras Nyx lee en voz alta, las 28 barras van encima de «Vale», DENTRO de la barra de abajo: la
            // lista reserva su alto (m-7: antes flotaban encima de «Lo que viene» y del borde de la fila siguiente).
            if waveInLayout {
                VoiceWave(speaking: true)
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, 10)
                    // Solo las barras se funden. m-7 (lote final): al parar se apagan EN SU SITIO y solo después la barra
                    // de abajo recupera su alto, de golpe: nunca se ven a medio apagar encima de la fila de arriba.
                    .opacity(waveShown ? 1 : 0)
                    .transition(.identity)
            }
            Button {
                speaker.stop()
                dismiss()
            } label: {
                Text("Vale")
                    .titan(.cardTitle)
                    .foregroundStyle(Theme.canvas)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(Theme.label, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.pressable)
            .accessibilityIdentifier("briefing-done")
        }
        .padding(.horizontal, Theme.Space.gutter)
        .padding(.top, 10)
        .padding(.bottom, 12)
        .background(
            LinearGradient(
                stops: [
                    .init(color: Theme.canvas.opacity(0), location: 0),
                    .init(color: Theme.canvas.opacity(0.94), location: 0.25),
                    .init(color: Theme.canvas, location: 1),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea(edges: .bottom)
        )
    }

    // MARK: - Interacción y entrada

    /// B1: los bloques entran uno detrás de otro, desde 0,12 s, 120 ms × 0,92ⁿ (prototipo `briefHTML`), subiendo
    /// 20 pt con el muelle `enter`; lo lee cada bloque (`BriefingReveal`), sin `Task.sleep`. Con Reducir movimiento,
    /// todos se funden a la vez. La entrada se da por acabada al final de su propio reloj (o con un toque).
    private func startEntrance() {
        userSkippedEntrance = false
        entranceCompleted = false
        entranceToken += 1
    }

    /// La entrada se da por acabada cuando ha entrado el último bloque: su espera lee `\.motion` (intensidad,
    /// Reducir movimiento y cámara lenta). Un toque la acaba antes.
    private func finishEntranceLater(token: Int) async {
        guard token > 0 else { return }
        let total = motion.reduce ? motion.pause(0.25) : motion.seconds(0.12) + motion.stagger(7, firstGap: 0.12, decay: 0.92)
            + motion.seconds(0.5)
        try? await Task.sleep(for: .seconds(total))
        guard !Task.isCancelled, entranceToken == token else { return }
        entranceCompleted = true
    }

    private func completeEntrance() {
        guard !entranceCompleted else { return }
        userSkippedEntrance = true
        withAnimation(motion.animation(.snap)) {
            entranceCompleted = true
        }
    }

    private func toggleBriefingSpeech(_ briefing: Briefing) {
        guard let input = briefingModel.input else { return }
        let spoken: SpokenBriefing
        if let dailyUpdate = briefingModel.dailyUpdate {
            spoken = nyxSpokenUpdate(
                dailyUpdate,
                input: input,
                privateMode: preferences.privateMode,
                calendar: DateText.madridCalendar
            )
        } else {
            let lines = spokenBriefingLines(
                briefing,
                input: input,
                privateMode: preferences.privateMode,
                calendar: DateText.madridCalendar
            )
            // Ronda 1 (I-2): con el ojo cerrado la voz no dice horas, días ni recuentos.
            spoken = preferences.privateMode ? SpokenBriefing(text: nyxWithoutDigits(lines.text), lines: []) : lines
        }
        listener.stop()
        speaker.toggle(spoken, target: .briefing)
    }

    /// Ronda 1 (C-1): la inactiva del aviso de permiso que pidió Nyx no para la escucha que lo pidió.
    private func sceneChanged(_ phase: ScenePhase) {
        if phase != .active && !NyxPermissionPrompt.explains(phase) {
            inactiveListenCheck?.cancel()
            questionFocused = false
            listener.stop()
            speaker.stop()
            briefingModel.resetConversation()
        } else if phase == .inactive && !NyxPermissionPrompt.hasPendingRequest {
            // Ronda 3 (N-2): una inactiva dentro de la gracia del permiso (sin petición en marcha) no para la escucha
            // en el acto, por si es el parpadeo del aviso; si pasado `inactiveListenCheckDelay` la escena no ha vuelto a
            // activa (el dueño abrió el Centro de control y se quedó), la escucha se para. La hoja sigue.
            inactiveListenCheck?.cancel()
            inactiveListenCheck = Task { @MainActor [listener] in
                try? await Task.sleep(for: .seconds(NyxPermissionPrompt.inactiveListenCheckDelay))
                guard !Task.isCancelled, NyxPermissionPrompt.lastPhase != .active else { return }
                let wasListening = listener.isListening
                listener.stop()
                if wasListening {
                    AccessibilityNotification.Announcement("Escucha detenida").post()
                }
            }
        } else if phase == .active {
            inactiveListenCheck?.cancel()
        }
    }

    /// Ronda 1 (C-1): tras cada espera del micrófono, solo se escucha si esta hoja sigue abierta (misma generación de
    /// la carcasa), la app está activa y desbloqueada.
    private func listenGuard() -> @MainActor () -> Bool {
        let model = briefingModel
        let liveGate = gate
        let generation = gate?.generation
        return {
            guard model.sheetIsVisible else { return false }
            guard let liveGate else { return true }
            return liveGate.generation == generation && !liveGate.isLocked && liveGate.isActive
        }
    }

    private func submitQuestion(scrollProxy: ScrollViewProxy) {
        let q = questionDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        questionDraft = ""
        submit(question: q, scrollProxy: scrollProxy)
    }

    private func submit(question: String, scrollProxy: ScrollViewProxy) {
        questionFocused = false
        // Ronda 4: con una pregunta nueva, la respuesta de antes deja de estar por enseñar.
        endAnswerReveal()
        listener.stop()
        speaker.stop()
        askTask?.cancel()
        AccessibilityNotification.Announcement("Estoy mirando tus datos…").post()
        askTask = Task {
            await briefingModel.ask(
                question,
                state: model.state,
                portfolio: portfolio.portfolioForBackup,
                book: accountBook.book,
                now: AppClock.now
            )
            guard !Task.isCancelled else { return }
            // U85: se anuncia el dato pedido, no la nota fija ni la negativa.
            if let answer = briefingModel.lastAnswer, let announced = assistantAnnouncedLine(answer) {
                let hidden = preferences.privateMode
                let spoken = BriefingLineView.accessibleText(for: announced.shownParts(hidden: hidden), hidden: hidden)
                AccessibilityNotification.Announcement(spoken).post()
            }
            armAnswerReveal(.arrived)
        }
    }

    /// Ronda 3: la respuesta pasa a estar «por enseñar» (acaba de llegar o se empieza a leer).
    /// Ronda 4 (R3-1): lo está UNA vez por motivo. Deja de estarlo cuando queda enseñada con la disposición asentada
    /// (`revealAnswerIfCovered`) o cuando el dueño o la app llevan la lista a otro sitio (`endAnswerReveal`).
    private func armAnswerReveal(_ trigger: AnswerRevealTrigger) {
        let m = answerReveal
        // La respuesta recién llegada estrena número: hasta que su tarjeta se mida, no hay medida que valga (R3-2).
        if trigger == .arrived { m.answerSerial += 1 }
        m.trigger = trigger
        m.lastTarget = nil
        m.liftEnded = false
        scheduleAnswerRevealCheck()
    }

    /// Ronda 4 (R3-1): la respuesta deja de estar por enseñar: ya se enseñó, o el dueño toca la lista o escribe, o va a
    /// «Lo que he visto», o pregunta otra cosa, o para la lectura. Desde aquí la lista no se mueve sola.
    private func endAnswerReveal() {
        let m = answerReveal
        guard m.trigger != nil else { return }
        m.trigger = nil
        m.lastTarget = nil
    }

    /// Ronda 4: las medidas de una misma pasada de disposición llegan en avisos sueltos (la respuesta, la barra, la
    /// lista) y en un orden que no se elige. Solo si hay una respuesta por enseñar, se mira una vez, justo después, con
    /// todas ya puestas: una decisión que es para siempre («enseñada») no se toma con medidas a medias.
    private func scheduleAnswerRevealCheck() {
        let m = answerReveal
        guard m.trigger != nil, !m.checkQueued else { return }
        m.checkQueued = true
        Task {
            m.checkQueued = false
            revealAnswerIfCovered()
        }
    }

    /// Ronda 3: si la barra de abajo tapa la respuesta por enseñar, la lista sube lo justo (nunca baja, y nunca mientras
    /// el dueño la mueve o escribe). Con Reducir movimiento, sin recorrido.
    /// Ronda 4 (R3-1): y cuando ya no hay nada que subir con la disposición asentada (el teclado ha acabado de irse y,
    /// si se está leyendo, la barra ya ha crecido con las barras de voz), la respuesta está enseñada y esto se acaba.
    private func revealAnswerIfCovered() {
        let m = answerReveal
        guard let trigger = m.trigger, !m.userDragging else { return }
        // Sin barra (se escribe), sin la medida de ESTA respuesta o con otra en camino, se espera a que lleguen.
        guard !questionFocused, let bar = m.bar, let answer = m.answer, answer.serial == m.answerSerial,
              briefingModel.lastAnswer != nil, !briefingModel.isAnswering else { return }
        let covered = answer.bottom - (bar.top - Self.answerClearance)
        let target = min(m.offsetY + covered, m.maxOffsetY)
        if covered > 0.5, target > m.offsetY + 0.5 {
            if let last = m.lastTarget, abs(last - target) < 1 {
                // Esa subida ya está pedida: mientras la lista va de camino, se espera. Si su recorrido ya terminó (o
                // llegó), ha subido lo que podía.
                guard m.liftEnded || abs(m.offsetY - last) < 1 else { return }
            } else {
                m.lastTarget = target
                m.liftEnded = false
                #if DEBUG
                m.lifts += 1
                #endif
                withAnimation(motion.reduce ? nil : motion.animation(.enter)) {
                    briefingScroll.scrollTo(y: target)
                }
                return
            }
        }
        // Nada (más) que subir. Con la disposición que este motivo esperaba ya asentada, la respuesta está enseñada.
        if m.layoutSettled(for: trigger) { endAnswerReveal() }
    }

    private func trigger(_ action: BriefingAction) {
        speaker.stop()
        onAction(action)
    }

    private func handleMessageAction(_ action: NyxAction, entryID: String, previousStatus: NyxEntryStatus) {
        if NyxActionHandler.isInline(action) {
            applyInlineAction(action, entryID: entryID, previousStatus: previousStatus)
            return
        }
        speaker.stop()
        briefingModel.markNyxEntry(entryID, status: .done)
        onNyxAction(action, entryID)
    }

    private func applyInlineAction(_ action: NyxAction, entryID: String, previousStatus: NyxEntryStatus) {
        let undoState: NyxUndoState
        do {
            switch action {
            case .markNotMine(let movementID):
                try model.setFlaggedNotMine(true, for: movementID)
                undoState = NyxUndoState(
                    entryID: entryID,
                    confirmationText: "Marcado como no es mío",
                    outcome: .markedNotMine(entryID: entryID, movementID: movementID, previousStatus: previousStatus)
                )
            case .muteMerchant(let merchant):
                try model.setMuted(true, merchant: merchant)
                undoState = NyxUndoState(
                    entryID: entryID,
                    confirmationText: "Comercio silenciado",
                    outcome: .mutedMerchant(entryID: entryID, merchant: merchant, previousStatus: previousStatus)
                )
            case .turnOffAlert(let alertSwitch):
                let previous = model.state.alertSettings
                try model.updateAlertSettings { $0 = alertSwitch.turnedOff($0) }
                undoState = NyxUndoState(
                    entryID: entryID,
                    confirmationText: "Aviso apagado",
                    outcome: .turnedOffAlert(entryID: entryID, previousSettings: previous, previousStatus: previousStatus)
                )
            default:
                return
            }
        } catch {
            errorTick += 1
            return
        }
        feedbackTick += 1
        briefingModel.markNyxEntry(entryID, status: .done)
        startUndoWindow(undoState)
    }

    private func dismissEntry(_ entry: NyxEntry) {
        feedbackTick += 1
        briefingModel.markNyxEntry(entry.id, status: .dismissed)
        startUndoWindow(NyxUndoState(
            entryID: entry.id,
            confirmationText: "Descartado",
            outcome: .dismissed(entryID: entry.id, previousStatus: entry.status)
        ))
    }

    private func startUndoWindow(_ state: NyxUndoState) {
        let id = state.entryID
        undoTasks[id]?.cancel()
        withAnimation(motion.reduce ? motion.fade : motion.animation(.row)) {
            undoStates[id] = state
        }
        AccessibilityNotification.Announcement("\(state.confirmationText). Toca Deshacer si quieres volver atrás.").post()
        let windowSeconds = UIAccessibility.isVoiceOverRunning ? 10 : 5
        undoTasks[id] = Task { @MainActor in
            try? await Task.sleep(for: .seconds(windowSeconds))
            guard !Task.isCancelled else { return }
            _ = withAnimation(motion.reduce ? motion.fade : motion.animation(.row)) {
                undoStates.removeValue(forKey: id)
            }
            undoTasks.removeValue(forKey: id)
        }
    }

    private func performUndo(for entryID: String) {
        guard let state = undoStates[entryID] else { return }
        undoTasks[entryID]?.cancel()
        undoTasks.removeValue(forKey: entryID)
        do {
            switch state.outcome {
            case .dismissed(let id, let previous):
                briefingModel.markNyxEntry(id, status: previous)
            case .markedNotMine(let id, let movementID, let previous):
                try model.setFlaggedNotMine(false, for: movementID)
                briefingModel.markNyxEntry(id, status: previous)
            case .mutedMerchant(let id, let merchant, let previous):
                try model.setMuted(false, merchant: merchant)
                briefingModel.markNyxEntry(id, status: previous)
            case .turnedOffAlert(let id, let previousSettings, let previous):
                try model.updateAlertSettings { $0 = previousSettings }
                briefingModel.markNyxEntry(id, status: previous)
            }
            feedbackTick += 1
            _ = withAnimation(motion.reduce ? motion.fade : motion.animation(.row)) {
                undoStates.removeValue(forKey: entryID)
            }
        } catch {
            errorTick += 1
        }
    }
}

/// Ronda 3: medidas para dejar la respuesta entera encima de la barra de abajo. Es una caja (no se observa) para que
/// moverse por la lista no vuelva a dibujar la hoja a cada fotograma.
@MainActor
private final class AnswerRevealMetrics {
    /// La barra de abajo y la respuesta, en pantalla. nil hasta que se miden.
    var bar: AnswerRevealBarEdge?
    var answer: AnswerRevealAnswerEdge?
    /// Desplazamiento de la lista y el máximo posible.
    var offsetY: CGFloat = 0
    var maxOffsetY: CGFloat = 0
    /// Ronda 4: cuántas respuestas han llegado en esta hoja. La medida de la respuesta solo vale si lleva este número.
    var answerSerial = 0
    /// Ronda 4: el teclado ha empezado a salir y aún no ha acabado de irse (`keyboardWillShow` … `keyboardDidHide`).
    var keyboardUp = false
    /// El dueño tiene el dedo arrastrando la lista ahora mismo: nunca se desplaza sola mientras arrastra.
    var userDragging = false
    /// Ronda 4 (R3-1): por qué hay una respuesta por enseñar; nil si no la hay (ya se enseñó, se dejó o nunca la hubo).
    var trigger: AnswerRevealTrigger? {
        didSet {
            #if DEBUG
            publishProbe()
            #endif
        }
    }
    /// A dónde se está subiendo ya la lista (para no relanzar el mismo recorrido), y si ese recorrido ya terminó.
    var lastTarget: CGFloat?
    var liftEnded = false
    /// Ya hay una comprobación pedida para cuando acabe esta pasada de disposición.
    var checkQueued = false

    /// Ronda 4 (R3-1): «asentada» = la disposición que el motivo esperaba ya está puesta. Para los dos motivos, el
    /// teclado ha acabado de irse; y si el motivo es empezar a leer, la barra de abajo ya se ha medido con las barras de
    /// voz dentro. Es una condición sobre lo medido, no una espera.
    func layoutSettled(for trigger: AnswerRevealTrigger) -> Bool {
        guard !keyboardUp, let bar else { return false }
        return trigger == .arrived || bar.hasWave
    }

    #if DEBUG
    /// Solo DEBUG (pruebas, ronda 4): veces que la lista ha subido para enseñar la respuesta desde que se abrió la hoja.
    var lifts = 0 { didSet { publishProbe() } }

    /// Solo DEBUG: lo publica para la sonda `nyx-reveal-probe` (una vista aparte: la hoja no se vuelve a dibujar).
    func publishProbe() {
        let value = "porEnsenar=\(trigger == nil ? 0 : 1);subidas=\(lifts)"
        if LaunchProbe.shared.answerReveal != value { LaunchProbe.shared.answerReveal = value }
    }
    #endif
}

/// Ronda 4 (R3-1): por qué hay una respuesta por enseñar. Cada motivo espera una disposición distinta
/// (`AnswerRevealMetrics.layoutSettled`).
private enum AnswerRevealTrigger {
    /// Acaba de llegar: puede hacerlo mientras el teclado todavía se va.
    case arrived
    /// Se empieza a leer: la barra de abajo va a crecer con las barras de voz.
    case reading
}

/// Ronda 4: el borde de arriba de la barra de abajo en pantalla, y si se midió con las barras de voz dentro.
private struct AnswerRevealBarEdge: Equatable, Sendable {
    var top: CGFloat
    var hasWave: Bool
}

/// Ronda 4: el borde de abajo de la tarjeta de la respuesta en pantalla, y el número de la respuesta con la que se dibujó.
private struct AnswerRevealAnswerEdge: Equatable, Sendable {
    var serial: Int
    var bottom: CGFloat
}

/// B1: un bloque del resumen. Entra en su turno (`stage` 1…8: desde 0,12 s, 120 ms × 0,92ⁿ), sube 20 pt con el muelle
/// `enter` y aparece; con Reducir movimiento solo se funde. Con la entrada acabada (o saltada con un toque), está.
private struct BriefingReveal: ViewModifier {
    let stage: Int
    let completed: Bool
    let token: Int
    @Environment(\.motion) private var motion
    @State private var landed = -1

    /// Con `token` 0 la entrada aún no ha empezado (no hay resumen): nada se ve hasta que empieza.
    private var visible: Bool { completed || landed == token }

    func body(content: Content) -> some View {
        content
            .opacity(visible ? 1 : 0)
            .offset(y: visible || motion.reduce ? 0 : motion.distance(20))
            .onAppear(perform: land)
            .onChange(of: token) { _, _ in land() }
    }

    private func land() {
        let token = token
        guard token > 0 else { return }
        let delay = motion.reduce ? 0 : motion.seconds(0.12) + motion.stagger(max(stage - 1, 0), firstGap: 0.12, decay: 0.92)
        withAnimation(motion.animation(.enter).delay(delay)) { landed = token }
    }
}

extension AssistantTopic {
    var symbol: String {
        switch self {
        case .unusualPayment: "waveform.path.ecg"
        case .subscriptionPriceChange: "arrow.up.right"
        case .budgetClose: "gauge.with.dots.needle.67percent"
        case .shortfall: "exclamationmark.triangle"
        case .spendingPace: "chart.line.uptrend.xyaxis"
        case .portfolioMover: "chart.xyaxis.line"
        }
    }

    var settingsDetail: String {
        switch self {
        case .unusualPayment: "Si un pago es mucho mayor de lo habitual en ese comercio"
        case .subscriptionPriceChange: "Si te suben o te bajan una cuota fija"
        case .budgetClose: "Cuando un presupuesto llega al 80 % o se pasa"
        case .shortfall: "Si un próximo cobro deja una cuenta justa o corta"
        case .spendingPace: "Cómo vas este mes frente al mes anterior"
        case .portfolioMover: "Qué ha subido o bajado más en tu cartera (sin consejos)"
        }
    }
}

/// B2: mientras Nyx lee en voz alta, la línea que suena va resaltada (un fondo suave) y las demás del resumen se
/// apagan un poco; al callar, todas vuelven. Solo opacidad y color de fondo, con el fundido de `\.motion`. Con el ojo
/// cerrado el resalte no añade nada que leer: la línea ya es su máscara.
#if DEBUG
/// Solo DEBUG: publica dentro de la hoja `LaunchProbe.drawnLine` (identificador `briefing-drawn-line`) y el número de
/// la entrada en curso (`briefing-entrance`: 0 = aún no ha empezado).
/// m-6: `briefing-drawn-line` es un SUSTITUTO de lo dibujado: lo escribe el modificador que pinta el resalte con su
/// misma condición (`current == id`), no el píxel. Si el fondo dejara de pintarse (p. ej. el color a opacidad 0), esta
/// sonda seguiría diciendo la línea: eso solo lo ve una hoja de capturas.
private struct DrawnLineProbe: View {
    let entranceToken: Int
    let spokenText: String

    var body: some View {
        ZStack {
            Color.clear
                .frame(width: 1, height: 1)
                .accessibilityElement()
                .accessibilityIdentifier("briefing-drawn-line")
                .accessibilityValue(LaunchProbe.shared.drawnLine)
            Color.clear
                .frame(width: 1, height: 1)
                .accessibilityElement()
                .accessibilityIdentifier("briefing-entrance")
                .accessibilityValue(String(entranceToken))
            Color.clear
                .frame(width: 1, height: 1)
                .accessibilityElement()
                .accessibilityIdentifier("nyx-spoken-text")
                .accessibilityValue(spokenText)
            // Ronda 4 (R3-1): si hay una respuesta «por enseñar» y cuántas veces ha subido la lista para enseñarla.
            Color.clear
                .frame(width: 1, height: 1)
                .accessibilityElement()
                .accessibilityIdentifier("nyx-reveal-probe")
                .accessibilityValue(LaunchProbe.shared.answerReveal)
        }
        .allowsHitTesting(false)
    }
}
#endif

private struct SpokenHighlight: ViewModifier {
    let id: String
    let current: String?
    @Environment(\.motion) private var motion

    func body(content: Content) -> some View {
        let isCurrent = current == id
        content
            .animation(motion.fade) { view in
                view.opacity(current == nil || isCurrent ? 1 : 0.45)
            }
            .background {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Theme.raised.opacity(isCurrent ? 1 : 0))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .animation(motion.fade, value: isCurrent)
            }
            .accessibilityAddTraits(isCurrent ? .isSelected : [])
            #if DEBUG
            // Para las pruebas (lote final): qué línea DIBUJA ahora su resalte (la vista que lo pinta, no el modelo).
            .onChange(of: isCurrent, initial: true) { _, now in
                if now {
                    LaunchProbe.shared.drawnLine = id
                } else if LaunchProbe.shared.drawnLine == id {
                    LaunchProbe.shared.drawnLine = "-"
                }
            }
            #endif
    }
}
