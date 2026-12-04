import Foundation
import Observation
import MiBancoCore

/// Estado vivo del resumen diario y del asistente Nyx (Plan 4b, tareas 9, 10 y 13 ampliada A1–A6; Nyx Fase 2).
/// - El registro `BriefingRecord` vive en `UserDefaults` (`"briefingRecord"`); en modo demo, solo en memoria.
/// - Las preferencias de «Te puede interesar» viven en `AssistantPreferencesStore`; en modo demo, solo en memoria.
/// - Las preguntas y respuestas de «Pregúntame» NUNCA se guardan en disco (A2).
@MainActor @Observable
final class BriefingModel {
    nonisolated static let recordKey = "briefingRecord"

    private(set) var record: BriefingRecord?
    private(set) var briefing: Briefing?
    private(set) var dailyUpdate: NyxDailyUpdate?
    private(set) var input: BriefingInput?
    private(set) var openingText: String = ""
    private(set) var nyxEntries: [NyxEntry] = []
    private(set) var initialNewEntryIDs: Set<String> = []
    private(set) var seenSinceLastLookCount: Int = 0
    private(set) var cards: [InterestCard] = []
    private(set) var chips: [AssistantChip] = []
    private(set) var lastAnswer: AssistantAnswer?
    private(set) var lastReply: NyxReply?
    private(set) var conversation = NyxConversation()
    private(set) var lastQuestion: String = ""
    private(set) var isAnswering = false
    private(set) var assistantPreferences: AssistantPreferences

    private let preferencesStore: AssistantPreferencesStore
    private let writer: any BriefingWriter
    private var prefetchedChoice: (situation: OpeningSituation, choice: Int)?
    private var prefetchedFocusChoice: (ids: [String], choice: Int)?
    private var isSheetVisible = false
    private var askGeneration = 0
    #if DEBUG
    private var demoNyxMemory: NyxMemory?
    #endif

    init(preferencesStore: AssistantPreferencesStore = SharedStore.makeAssistantPreferencesStore(),
         writer: any BriefingWriter = makeDefaultBriefingWriter()) {
        self.preferencesStore = preferencesStore
        self.writer = writer
        #if DEBUG
        if DemoMode.isActive {
            self.record = nil
            if DemoMode.persistsNyxMemory {
                let demoPrefs = AssistantPreferencesStore(directory: DemoMode.nyxDemoDirectory)
                if DemoMode.resetsNyxMemory {
                    try? demoPrefs.save(AssistantPreferences())
                }
                self.assistantPreferences = demoPrefs.loadRecovering()
            } else {
                self.assistantPreferences = AssistantPreferences()
            }
            return
        }
        #endif
        self.record = Self.loadStoredRecord()
        self.assistantPreferences = preferencesStore.loadRecovering()
    }

    var shownToday: Bool {
        BriefingSchedule.due(previous: record, now: AppClock.now, calendar: DateText.madridCalendar) == nil
    }

    /// Lectura segura fuera del actor principal (para `BackgroundRefresh.run()`).
    nonisolated static func storedShownToday(now: Date = Date()) -> Bool {
        let stored = loadStoredRecord()
        return BriefingSchedule.due(previous: stored, now: now, calendar: DateText.madridCalendar) == nil
    }

    func dueRecord(now: Date = AppClock.now) -> BriefingRecord? {
        #if DEBUG
        if DemoMode.isActive {
            guard DemoMode.briefingMode != nil else { return nil }
            return BriefingSchedule.due(previous: record, now: now, calendar: DateText.madridCalendar)
        }
        #endif
        return BriefingSchedule.due(previous: record, now: now, calendar: DateText.madridCalendar)
    }

    func manualRecord(now: Date = AppClock.now) -> BriefingRecord {
        #if DEBUG
        if DemoMode.isActive {
            if let existing = record {
                return BriefingRecord(shownAt: now, since: existing.since)
            }
            return BriefingRecord(shownAt: now, since: now.addingTimeInterval(-86_400))
        }
        #endif
        return BriefingSchedule.manual(previous: record, now: now, calendar: DateText.madridCalendar)
    }

    func markShown(_ newRecord: BriefingRecord) {
        record = newRecord
        #if DEBUG
        if DemoMode.isActive { return }
        #endif
        if let data = try? JSONEncoder().encode(newRecord) {
            UserDefaults.standard.set(data, forKey: Self.recordKey)
        }
    }

    /// Al terminar la bienvenida se guarda el registro de hoy para que no salga un resumen vacío justo detrás (Tarea 12).
    func markOnboardingCompleted(now: Date = AppClock.now) {
        markShown(BriefingRecord(shownAt: now, since: now))
    }

    /// La hoja de Nyx está a la vista (el micrófono lo pregunta tras cada espera, ronda 1 C-1).
    var sheetIsVisible: Bool { isSheetVisible }

    func setSheetVisible(_ visible: Bool) {
        isSheetVisible = visible
        if !visible {
            resetConversation()
        }
    }

    /// Borra la memoria breve de la conversación (al cerrar la hoja, bloquear o pasar a segundo plano; nunca va a disco).
    func resetConversation() {
        askGeneration += 1
        isAnswering = false
        conversation.reset()
        lastReply = nil
        lastAnswer = nil
        lastQuestion = ""
    }

    func reloadPreferences() {
        #if DEBUG
        if DemoMode.isActive { return }
        #endif
        record = Self.loadStoredRecord()
        assistantPreferences = preferencesStore.loadRecovering()
    }

    /// Ronda 1 (I-5): lo pesado de abrir Nyx (resumen, observaciones, foco, tarjetas y fichas), calculado una vez fuera
    /// del hilo principal y reutilizado mientras no cambien el libro, la memoria ni la hora (al minuto).
    private struct OpenKey: Equatable, Sendable {
        let state: LedgerState
        let portfolio: Portfolio?
        let book: AccountBook
        let since: Date
        let isFirst: Bool
        let minute: Int
        let memory: NyxMemory
        let preferences: AssistantPreferences
    }

    private struct OpenValue: Sendable {
        let computation: NyxOpenComputation
        let cards: [InterestCard]
        let chips: [AssistantChip]
    }

    private var openCache: [(key: OpenKey, value: OpenValue)] = []
    private var prepareGeneration = 0
    private var prepareTask: Task<Void, Never>?
    private var warmTask: Task<Void, Never>?

    private static func minuteKey(_ now: Date) -> Int { Int(now.timeIntervalSinceReferenceDate / 60) }

    private func cachedOpen(_ key: OpenKey) -> OpenValue? {
        openCache.first { $0.key == key }?.value
    }

    private func storeOpen(_ key: OpenKey, _ value: OpenValue) {
        openCache.removeAll { $0.key == key }
        openCache.insert((key, value), at: 0)
        if openCache.count > 2 { openCache.removeLast(openCache.count - 2) }
    }

    /// La cuenta de abrir Nyx, fuera del actor principal (misma cuenta que `nyxOpenComputation`, más tarjetas y fichas).
    private static func computeOpen(_ key: OpenKey, record: BriefingRecord, now: Date) async -> OpenValue {
        let calendar = DateText.madridCalendar
        return await Task.detached(priority: .userInitiated) {
            let computation = nyxOpenComputation(
                state: key.state, portfolio: key.portfolio, book: key.book, record: record, isFirst: key.isFirst,
                memory: key.memory, now: now, calendar: calendar
            )
            let cards = interestCards(state: key.state, portfolio: key.portfolio, book: key.book, now: now,
                                      calendar: calendar, preferences: key.preferences)
            let chips = suggestedAssistantChips(state: key.state, portfolio: key.portfolio, now: now, calendar: calendar)
            return OpenValue(computation: computation, cards: cards, chips: chips)
        }.value
    }

    private func openKey(state: LedgerState, portfolio: Portfolio?, book: AccountBook, record: BriefingRecord,
                         isFirst: Bool, now: Date) -> OpenKey {
        OpenKey(state: state, portfolio: portfolio, book: book, since: record.since, isFirst: isFirst,
                minute: Self.minuteKey(now), memory: NyxState.shared.memory, preferences: assistantPreferences)
    }

    /// Precalienta (fuera del hilo principal) la cuenta de abrir Nyx con lo que hay ahora, y la elección de frase de
    /// apertura y de foco en el modelo del dispositivo si hoy toca resumen (J21, tarea 10). Nunca enseña nada por
    /// adelantado ni cambia la frase mientras la hoja está visible. Ronda 1 (I-5): el hilo principal no calcula nada.
    func prefetchOpeningIfNeeded(state: LedgerState, portfolio: Portfolio?, book: AccountBook,
                                 privateMode: Bool, now: Date = Date()) {
        #if DEBUG
        if DemoMode.isActive { return }
        #endif
        guard !isSheetVisible else { return }
        let due = dueRecord(now: now)
        let manual = manualRecord(now: now)
        let isFirst = record == nil
        let records = [due, manual].compactMap { $0 }
        let keyed = records.map { (openKey(state: state, portfolio: portfolio, book: book, record: $0, isFirst: isFirst,
                                           now: now), $0) }
        let currentWriter = writer
        warmTask?.cancel()
        warmTask = Task { [weak self] in
            var dueValue: OpenValue?
            for (key, rec) in keyed {
                guard let self, !Task.isCancelled else { return }
                let value: OpenValue
                if let cached = self.cachedOpen(key) {
                    value = cached
                } else {
                    value = await Self.computeOpen(key, record: rec, now: now)
                    guard !Task.isCancelled else { return }
                    self.storeOpen(key, value)
                }
                if let due, rec == due { dueValue = value }
            }
            guard let self, !privateMode, let dueValue else { return }
            let candidateBriefing = dueValue.computation.briefing
            let focusCandidates = dueValue.computation.focusCandidates
            let candidateIDs = focusCandidates.map(\.id)
            let needOpening = self.prefetchedChoice?.situation != candidateBriefing.situation
            let needFocus = focusCandidates.count >= 2 && self.prefetchedFocusChoice?.ids != candidateIDs
            if !needOpening && !needFocus { return }
            let situation = candidateBriefing.situation
            if needOpening, let chosen = await currentWriter.openingChoice(for: candidateBriefing) {
                guard !Task.isCancelled, !self.isSheetVisible else { return }
                self.prefetchedChoice = (situation, chosen)
            }
            if needFocus, let focusChosen = await currentWriter.focusChoice(for: focusCandidates) {
                guard !Task.isCancelled, !self.isSheetVisible else { return }
                self.prefetchedFocusChoice = (candidateIDs, focusChosen)
            }
        }
    }

    /// Prepara el resumen, las tarjetas de «Te puede interesar» y las fichas de «Pregúntame».
    /// Llamar antes de `markShown` para conservar correctamente `isFirst` en el primer resumen.
    /// Ronda 1 (I-5): si la cuenta ya está hecha para este libro, se enseña al instante; si no, se hace fuera del hilo
    /// principal y la hoja la recibe al llegar (como un resumen que llega tarde: la entrada empieza entonces).
    func prepare(record activeRecord: BriefingRecord, isFirst: Bool, state: LedgerState,
                 portfolio: Portfolio?, book: AccountBook, privateMode: Bool, now: Date = Date()) {
        prepareGeneration += 1
        prepareTask?.cancel()
        prepareTask = nil
        #if DEBUG
        if DemoMode.isActive {
            prepareDemo(record: activeRecord, isFirst: isFirst, state: state, portfolio: portfolio, book: book,
                        privateMode: privateMode, now: now)
            return
        }
        #endif
        resetForNewSheet()
        let key = openKey(state: state, portfolio: portfolio, book: book, record: activeRecord, isFirst: isFirst, now: now)
        if let cached = cachedOpen(key) {
            finishPrepare(cached, memory: key.memory, privateMode: privateMode)
            return
        }
        input = nil
        dailyUpdate = nil
        briefing = nil
        openingText = ""
        let generation = prepareGeneration
        prepareTask = Task { [weak self] in
            let value = await Self.computeOpen(key, record: activeRecord, now: now)
            guard let self, !Task.isCancelled, generation == self.prepareGeneration else { return }
            self.storeOpen(key, value)
            self.finishPrepare(value, memory: key.memory, privateMode: privateMode)
        }
    }

    private func resetForNewSheet() {
        conversation.reset()
        lastReply = nil
        lastAnswer = nil
        lastQuestion = ""
        isAnswering = false
    }

    /// Lo poco que queda en el hilo principal: elegir frase y foco y montar la puesta al día con lo ya calculado.
    private func finishPrepare(_ value: OpenValue, memory: NyxMemory, privateMode: Bool) {
        let computation = value.computation
        let focusCandidates = computation.focusCandidates
        let candidateCount = openingCandidateCount(for: computation.briefing.situation)
        let validModelChoice: Int?
        if !privateMode, let pre = prefetchedChoice, pre.situation == computation.briefing.situation,
           candidateCount > 0, (1...candidateCount).contains(pre.choice) {
            validModelChoice = pre.choice
        } else {
            validModelChoice = nil
        }
        let candidateIDs = focusCandidates.map(\.id)
        let validFocusChoice: Int?
        if !privateMode, let preFocus = prefetchedFocusChoice, preFocus.ids == candidateIDs,
           (1...max(1, focusCandidates.count)).contains(preFocus.choice) {
            validFocusChoice = preFocus.choice
        } else {
            validFocusChoice = nil
        }
        let newIDsBeforeOpen = Set(memory.entries.filter { $0.status == .new }.map(\.id))
        let builtUpdate = nyxDailyUpdate(
            input: computation.input, briefing: computation.briefing, candidates: focusCandidates,
            focusChoice: validFocusChoice, openingChoice: validModelChoice,
            seenSinceLastLook: newIDsBeforeOpen.count, privateMode: privateMode, calendar: DateText.madridCalendar
        )
        var shown = memory
        if !newIDsBeforeOpen.isEmpty {
            let seenAt = computation.input.now
            shown.markSeen(newIDsBeforeOpen, now: seenAt)
            // Ronda 1 (I-3): solo lo enseñado, por la única vía de escritura y fuera del hilo principal.
            Task { await NyxEngine.shared.updateMemory { $0.markSeen(newIDsBeforeOpen, now: seenAt) } }
        }
        input = computation.input
        dailyUpdate = builtUpdate
        briefing = builtUpdate.briefing
        openingText = builtUpdate.opening
        initialNewEntryIDs = newIDsBeforeOpen
        seenSinceLastLookCount = newIDsBeforeOpen.count
        nyxEntries = shown.entries
        prefetchedChoice = nil
        prefetchedFocusChoice = nil
        warmTask?.cancel()
        warmTask = nil
        cards = value.cards
        chips = value.chips
    }

    #if DEBUG
    /// Solo demo: la preparación de siempre, en el hilo principal (escenarios y resúmenes de prueba).
    private func prepareDemo(record activeRecord: BriefingRecord, isFirst: Bool, state: LedgerState,
                             portfolio: Portfolio?, book: AccountBook, privateMode: Bool, now: Date) {
        let cal = DateText.madridCalendar
        let computedInput: BriefingInput
        if let mode = DemoMode.briefingMode {
            computedInput = DemoMode.briefingInput(mode: mode, shortfall: DemoMode.briefingShortfall, state: state, now: now)
        } else {
            computedInput = briefingInput(
                state: state, portfolio: portfolio, book: book, record: activeRecord,
                isFirst: isFirst, now: now, calendar: cal
            )
        }
        let nyxNow = computedInput.now
        var memory = loadCurrentNyxMemory(state: state, now: nyxNow, calendar: cal)
        let baseBriefing = makeNyxBriefing(computedInput, calendar: cal)
        let focusCandidates: [NyxObservation]
        switch DemoMode.nyxScenario {
        case .dailyFocus:
            focusCandidates = [DemoMode.nyxDemoShortfallObservation(now: nyxNow, calendar: cal)]
        case .seenList, .shortfall, .shortfallBg, .banner:
            focusCandidates = nyxFocusCandidates(
                current: [], memory: memory, briefing: baseBriefing,
                input: computedInput, now: nyxNow, calendar: cal
            )
        case nil:
            focusCandidates = []
        }
        let newIDsBeforeOpen = Set(memory.entries.filter { $0.status == .new }.map(\.id))
        let builtUpdate = nyxDailyUpdate(
            input: computedInput, briefing: baseBriefing, candidates: focusCandidates, focusChoice: nil,
            openingChoice: nil, seenSinceLastLook: newIDsBeforeOpen.count, privateMode: privateMode, calendar: cal
        )
        if !newIDsBeforeOpen.isEmpty {
            memory.markSeen(newIDsBeforeOpen, now: nyxNow)
            if DemoMode.persistsNyxMemory {
                Task { await NyxEngine.shared.updateMemory { $0.markSeen(newIDsBeforeOpen, now: nyxNow) } }
            } else {
                demoNyxMemory = memory
                NyxState.shared.updateMemory(memory)
            }
        }
        resetForNewSheet()
        input = computedInput
        dailyUpdate = builtUpdate
        briefing = builtUpdate.briefing
        openingText = builtUpdate.opening
        initialNewEntryIDs = newIDsBeforeOpen
        seenSinceLastLookCount = newIDsBeforeOpen.count
        nyxEntries = memory.entries
        prefetchedChoice = nil
        prefetchedFocusChoice = nil
        cards = interestCards(
            state: state, portfolio: portfolio, book: book, now: now, calendar: cal, preferences: assistantPreferences
        )
        chips = suggestedAssistantChips(state: state, portfolio: portfolio, now: now, calendar: cal)
    }
    #endif

    /// Cambia el estado de una entrada de «Lo que he visto» (`dismissed`, `done`, `seen` al deshacer) y lo guarda.
    /// Ronda 1 (I-3): la lista cambia al instante y la escritura va por la única vía del motor, fuera del hilo principal.
    func markNyxEntry(_ id: String, status: NyxEntryStatus, now: Date = AppClock.now) {
        #if DEBUG
        if DemoMode.isActive && !DemoMode.persistsNyxMemory {
            var current = demoNyxMemory ?? NyxState.shared.memory
            current.mark(id, status, now: now)
            demoNyxMemory = current
            nyxEntries = current.entries
            NyxState.shared.updateMemory(current)
            return
        }
        #endif
        var local = NyxState.shared.memory
        if !local.entries.contains(where: { $0.id == id }) {
            local = NyxMemory()
            local.entries = nyxEntries
        }
        local.mark(id, status, now: now)
        nyxEntries = local.entries
        Task { [weak self] in
            guard let saved = await NyxEngine.shared.updateMemory({ $0.mark(id, status, now: now) }) else { return }
            self?.nyxEntries = saved.entries
        }
    }

    /// Borra por completo la memoria de Nyx («Olvidar lo que he aprendido»). Ronda 1 (m-6): si no se pudo borrar, lo
    /// dice (false) y la lista no se vacía a escondidas; una pasada del motor en vuelo no vuelve a escribir la vieja.
    @discardableResult
    func forgetNyxMemory() async -> Bool {
        #if DEBUG
        if DemoMode.isActive {
            demoNyxMemory = NyxMemory()
        }
        #endif
        do {
            try await NyxEngine.shared.forgetMemory()
        } catch {
            return false
        }
        openCache.removeAll()
        nyxEntries = []
        initialNewEntryIDs = []
        seenSinceLastLookCount = 0
        return true
    }

    private func loadCurrentNyxMemory(state: LedgerState, now: Date, calendar: Calendar) -> NyxMemory {
        #if DEBUG
        if DemoMode.isActive {
            if let existing = demoNyxMemory { return existing }
            if DemoMode.persistsNyxMemory {
                return NyxState.shared.memory
            }
            switch DemoMode.nyxScenario {
            case .seenList:
                let seeded = DemoMode.nyxSeenListMemory(state: state, now: now, calendar: calendar)
                demoNyxMemory = seeded
                NyxState.shared.updateMemory(seeded)
                return seeded
            case .shortfall, .shortfallBg, .banner:
                return NyxState.shared.memory
            case .dailyFocus, nil:
                return NyxMemory()
            }
        }
        #endif
        // Ronda 1 (I-5): la memoria viva que mantiene el motor; nada de leer el fichero en el hilo principal.
        return NyxState.shared.memory
    }

    /// Responde a una pregunta con hechos calculados por Core (`nyxAnswer`), recordando la última intención solo en
    /// memoria mientras la hoja sigue abierta. Nunca guarda preguntas ni respuestas.
    /// Asistente y ojo: `privateMode` no cambia la respuesta (`nyxAnswer` ya no lo recibe): la respuesta lleva sus dos
    /// variantes y la hoja elige al dibujar con el ojo de ese momento. Se conserva en la firma solo para no tocar ahora la
    /// llamada de `BriefingSheet` (la edita otro flujo); no hace nada.
    func ask(_ question: String, state: LedgerState, portfolio: Portfolio?, book: AccountBook,
             privateMode: Bool = false, now: Date = AppClock.now) async {
        let trimmed = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        askGeneration += 1
        let gen = askGeneration
        let cal = DateText.madridCalendar
        lastQuestion = trimmed
        isAnswering = true

        let knownMerchants = Set(
            state.movements.flatMap { [$0.merchant, $0.bankMerchant].compactMap { $0 }.map(normalizeMerchant) }
        )
        let preRouted = nyxRouteQuestion(
            trimmed,
            conversation: conversation,
            state: state,
            portfolio: portfolio,
            now: now,
            calendar: cal
        )
        let routedIntent: AssistantIntent?
        if isAdviceRequest(trimmed, portfolio: portfolio, knownMerchants: knownMerchants) {
            routedIntent = nil
        } else if case .assistant(.unknown) = preRouted {
            routedIntent = await writer.routeQuestion(
                trimmed, now: now, calendar: cal, portfolio: portfolio, knownMerchants: knownMerchants
            )
        } else {
            routedIntent = nil
        }

        let health = await NyxHealthProbe.current()
        guard !Task.isCancelled, askGeneration == gen else { return }

        let currentMemory = loadCurrentNyxMemory(state: state, now: now, calendar: cal)
        let healthObs = nyxHealthObservations(state: state, health: health, memory: currentMemory, now: now, calendar: cal)
        var nextConversation = conversation
        let reply = nyxAnswer(
            trimmed,
            conversation: &nextConversation,
            modelIntent: routedIntent,
            memory: currentMemory,
            health: healthObs,
            state: state,
            portfolio: portfolio,
            book: book,
            now: now,
            calendar: cal
        )
        conversation = nextConversation
        lastReply = reply
        lastAnswer = reply.answer
        if !reply.answer.chips.isEmpty {
            chips = reply.answer.chips
        }
        isAnswering = false
    }

    func feedback(for cardID: String) -> CardFeedback? {
        assistantPreferences.feedback(for: cardID)
    }

    @discardableResult
    func recordCardFeedback(_ feedback: CardFeedback, for card: InterestCard,
                            state: LedgerState, portfolio: Portfolio?, book: AccountBook,
                            now: Date = Date()) -> Bool {
        #if DEBUG
        if DemoMode.isActive {
            if DemoMode.prefsFail { return false }
            assistantPreferences.recordFeedback(feedback, for: card, now: now)
            cards = interestCards(
                state: state, portfolio: portfolio, book: book, now: now,
                calendar: DateText.madridCalendar, preferences: assistantPreferences
            )
            return true
        }
        #endif
        guard let updated = try? preferencesStore.update({ current -> AssistantPreferences in
            current.recordFeedback(feedback, for: card, now: now)
            return current
        }) else {
            return false
        }
        assistantPreferences = updated
        cards = interestCards(
            state: state, portfolio: portfolio, book: book, now: now,
            calendar: DateText.madridCalendar, preferences: assistantPreferences
        )
        return true
    }

    func isTopicEnabled(_ topic: AssistantTopic) -> Bool {
        assistantPreferences.isEnabled(topic)
    }

    @discardableResult
    func setTopicEnabled(_ enabled: Bool, for topic: AssistantTopic) -> Bool {
        #if DEBUG
        if DemoMode.isActive {
            if DemoMode.prefsFail { return false }
            assistantPreferences.setEnabled(enabled, for: topic)
            if !enabled {
                cards.removeAll { $0.topic == topic }
            }
            return true
        }
        #endif
        guard let updated = try? preferencesStore.update({ current -> AssistantPreferences in
            current.setEnabled(enabled, for: topic)
            return current
        }) else {
            return false
        }
        assistantPreferences = updated
        if !enabled {
            cards.removeAll { $0.topic == topic }
        }
        return true
    }

    private func activePreferencesStore() -> AssistantPreferencesStore {
        #if DEBUG
        if DemoMode.isActive && DemoMode.persistsNyxMemory {
            return AssistantPreferencesStore(directory: DemoMode.nyxDemoDirectory)
        }
        #endif
        return preferencesStore
    }

    @discardableResult
    func setNyxTalkLevel(_ level: NyxTalkLevel) -> Bool {
        #if DEBUG
        if DemoMode.isActive && !DemoMode.persistsNyxMemory {
            if DemoMode.prefsFail { return false }
            assistantPreferences.nyxTalkLevel = level
            return true
        }
        #endif
        guard let updated = try? activePreferencesStore().update({ current -> AssistantPreferences in
            current.nyxTalkLevel = level
            return current
        }) else {
            return false
        }
        assistantPreferences = updated
        return true
    }

    @discardableResult
    func setNyxReadAloudWithHeadphones(_ enabled: Bool) -> Bool {
        #if DEBUG
        if DemoMode.isActive && !DemoMode.persistsNyxMemory {
            if DemoMode.prefsFail { return false }
            assistantPreferences.nyxReadAloudWithHeadphones = enabled
            return true
        }
        #endif
        guard let updated = try? activePreferencesStore().update({ current -> AssistantPreferences in
            current.nyxReadAloudWithHeadphones = enabled
            return current
        }) else {
            return false
        }
        assistantPreferences = updated
        return true
    }

    private nonisolated static func loadStoredRecord() -> BriefingRecord? {
        guard let data = UserDefaults.standard.data(forKey: recordKey) else { return nil }
        return try? JSONDecoder().decode(BriefingRecord.self, from: data)
    }
}
