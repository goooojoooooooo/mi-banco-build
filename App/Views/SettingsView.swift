import SwiftUI
import MiBancoCore

/// Ajustes en Titanio: grupos #141416 sobre negro, filas de 60 pt con su ficha de icono, interruptores en blanco y negro.
/// Los saldos se editan en su fila; solo se guarda un campo que el usuario ha tocado (`dirty`).
struct SettingsView: View {
    let model: LedgerModel
    let portfolio: PortfolioModel
    let accountBook: AccountBookModel
    let briefing: BriefingModel
    var isVisible = true
    /// Pedido desde la tarjeta de Inicio ("Editar saldo"): enfoca ese banco y se vacía.
    @Binding var focusRequest: BankID?
    /// Pedido desde Inicio ("Añadir IBAN") o demo: abre «Cuentas y contactos».
    @Binding var openAccountsRequest: Bool
    /// Pedido desde un aviso de consentimiento, el resumen o el reverso de una tarjeta: abre ese banco en «Bancos».
    @Binding var openBankRequest: BankID?
    /// Pedido desde Nyx («Abrir la guía»): abre la guía de avisos de ese banco en su último paso guardado.
    @Binding var openGuideTrackRequest: GuideTrack?
    /// Copia de seguridad e importación: abren la hoja raíz y el selector de archivos único (U55).
    var present: (RootSheet) -> Void = { _ in }
    var requestImport: (ImportKind) -> Void = { _ in }
    var importBackup: () -> Void = {}
    var importTradeRepublic: () -> Void = {}

    @AppStorage("lockEnabled") private var lockEnabled = true
    @AppStorage(MerchantLogos.downloadsKey) private var logoDownloads = LogoCachePolicy.defaultDownloadsEnabled
    @Environment(MerchantLogos.self) private var logos
    @Environment(AppPreferences.self) private var preferences
    /// El movimiento tal como lo ve el kit: la fila «Animaciones» dice el nivel que de verdad está en uso.
    @Environment(\.motion) private var motion
    /// El cambio de pestaña que anuncia RootView (cuando lo haga): repite la entrada de las filas de Bancos.
    @Environment(\.tabEntrance) private var tabEntrance
    /// Al entrar en Ajustes, las filas de Bancos llegan una tras otra.
    @State private var entrance = Entrance()
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.presentationGate) private var gate
    /// Bancos recién guardados: un ✓ que se traza junto al campo.
    @State private var savedFlash: Set<BankID> = []
    @State private var saveCount = 0
    @State private var errorCount = 0
    @State private var texts: [BankID: String] = [:]
    @State private var errors: [BankID: String] = [:]
    /// Solo los campos que el usuario ha editado se guardan; el resto sigue al modelo.
    @State private var dirty: Set<BankID> = []
    @State private var showAccounts = false
    /// Remunerada 2: destello breve de la fila de la remunerada al llegar desde «Todo» (sin él con Reducir movimiento).
    @State private var savingsHighlight = false
    /// Peticiones de desplazamiento hasta la pregunta (`openSavingsQuestion`) y la última atendida por la lista.
    @State private var savingsScrollRequest = 0
    @State private var savingsScrollHandled = 0
    /// La petición llegó con una ficha (o Cuentas, o la guía) encima: hay que esperar a que se cierre.
    @State private var savingsScrollCovered = false
    private static let savingsRowID = "settings-savings-row"
    @State private var pushedBank: BankID?
    @State private var pushedGuideTrack: GuideTrack?
    @State private var showConnectionGuide = false
    @FocusState private var focused: BankID?
    #if DEBUG
    @State private var demoTimersArmed = false
    #endif
    #if DEBUG
    /// Demo (`-MiBancoDemoAlertsGuide`): abre la guía de avisos nada más aparecer Ajustes.
    @State private var demoOpensGuide = false
    #endif

    private var showsPrepareConnectionRow: Bool {
        #if DEBUG
        if DemoMode.isActive {
            return !DemoMode.banksConnected
        }
        #endif
        return !BankingCredentialsReady.shared.ready
    }

    /// Sin ninguna pantalla empujada sobre la raíz de Ajustes (independiente de si la pestaña está seleccionada).
    private var rootUncovered: Bool {
        pushedBank == nil && !showAccounts && !showConnectionGuide && pushedGuideTrack == nil
    }

    /// Ajustes visible en su raíz (sin pantalla empujada encima): solo entonces observa su porción y corren los relojes.
    private var atRoot: Bool {
        isVisible && rootUncovered
    }

    var body: some View {
        #if DEBUG
        if !atRoot { let _ = FluidezProbe.shared.noteHiddenTab("ajustes") }
        #endif
        // Fluidez pro (puntos 2 y 4): oculta o cubierta no observa `model.snapshot` ni `model.state`; al volver lee `settingsSlice`.
        let activeRoot = atRoot
        let slice = activeRoot ? model.settingsSlice : model.peekSettingsSlice()
        NavigationStack {
            // Remunerada 2: `savingsProxy` lleva hasta la pregunta cuando se llega desde «Todo».
            // Fluidez pro (I-1): sin `TimelineView(.everyMinute)` sobre todo el `Form`; solo los textos de estado tienen reloj
            // y únicamente mientras Ajustes está visible en su raíz (`activeRoot`).
            ScrollViewReader { savingsProxy in
                let now = AppClock.now
                Form {
                    // Avisos va primero: los avisos al instante son lo primero que pidió el dueño, y la guía se encuentra
                    // sin deslizar.
                    Section {
                        NavigationLink {
                            AlertsGuideView(model: model)
                        } label: {
                            OptionLabel(title: "Avisos al instante", detail: "Guía de 2 minutos y aviso de prueba", systemImage: "bolt")
                        }
                        .accessibilityIdentifier("settings-alerts-guide")
                        .listRowBackground(Theme.grouped)
                        LockScreenPreviewsRow() // C-3: solo con previsualizaciones «Siempre».
                    } header: {
                        SettingsHeader("Avisos")
                    }

                    Section {
                        ForEach(Array(BankID.allCases.enumerated()), id: \.element) { index, bank in
                            Button {
                                FluidityMonitor.shared.begin(.bank)
                                pushedBank = bank
                            } label: {
                                HStack(spacing: 14) {
                                    BankLogo(bank: bank, size: 30)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(bank.displayName)
                                            .titan(.option)
                                            .foregroundStyle(Theme.label)
                                        SettingsBankStatusText(
                                            bank: bank,
                                            link: slice.links[bank],
                                            estimated: slice.balances[bank]?.estimated,
                                            active: activeRoot
                                        )
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(Theme.passive)
                                        .accessibilityHidden(true)
                                }
                                .padding(.vertical, 4)
                                .frame(minHeight: 52)
                                .contentShape(Rectangle())
                                .motionEntrance(index)
                                .environment(\.entrance, entrance)
                            }
                            .buttonStyle(.groupedRow)
                            .accessibilityIdentifier("settings-bank-\(bank.rawValue)")
                            .listRowBackground(Theme.grouped)
                            .listRowSeparatorTint(Theme.separator)
                        }
                        if showsPrepareConnectionRow {
                            Button {
                                showConnectionGuide = true
                            } label: {
                                HStack(spacing: Theme.Space.row) {
                                    OptionLabel(title: "Preparar conexión", detail: "Una vez, unos 15 minutos", systemImage: "key")
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(Theme.passive)
                                        .accessibilityHidden(true)
                                }
                                .contentShape(Rectangle())
                                .motionEntrance(BankID.allCases.count)
                                .environment(\.entrance, entrance)
                            }
                            .buttonStyle(.groupedRow)
                            .accessibilityIdentifier("settings-prepare-connection")
                            .listRowBackground(Theme.grouped)
                            .listRowSeparatorTint(Theme.separator)
                        }
                        KeyFileReminderRow() // C-1: una vez, si la clave ya está y el .pem no se dio por borrado.
                    } header: {
                        SettingsHeader("Bancos")
                    } footer: {
                        SettingsFooter("\(AppIdentity.displayName) habla con tu banco a través de Enable Banking, desde este iPhone. Tu clave no sale de aquí.")
                    }

                    Section {
                        ForEach(BankID.allCases, id: \.self) { bank in
                            BalanceRow(bank: bank, info: slice.balances[bank], link: slice.links[bank],
                                       activeClock: activeRoot, text: binding(bank, slice: slice),
                                       error: errors[bank], saved: savedFlash.contains(bank),
                                       focused: $focused, onSubmit: { commit(bank) })
                            // La cuenta remunerada va debajo de Revolut: Enable Banking no la da y se sigue aparte.
                            if bank == .rev {
                                SavingsRow(savings: slice.savings, highlighted: savingsHighlight,
                                           onOpen: { present(.savings) })
                                    .id(Self.savingsRowID)
                                // Remunerada 2: los traspasos del día de la base que no se sabe si ya estaban en el saldo.
                                // La lista sale de la instantánea (se calcula una vez por cambio del libro, no en cada dibujo).
                                if let base = slice.savings?.baselineAt {
                                    ForEach(slice.savingsToConfirm) { transfer in
                                        SavingsConfirmRow(transfer: transfer, baselineAt: base, now: now,
                                                          onAnswer: { included in answerSavingsTransfer(transfer.id, included) })
                                    }
                                }
                            }
                        }
                    Button {
                        showAccounts = true
                    } label: {
                        HStack(spacing: Theme.Space.row) {
                            OptionLabel(title: "Cuentas y contactos", detail: "IBAN, colchón mínimo y destinatarios", systemImage: "building.columns")
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Theme.passive)
                                .accessibilityHidden(true)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.groupedRow)
                    .accessibilityIdentifier("settings-accounts")
                    .listRowBackground(Theme.grouped)
                    .listRowSeparatorTint(Theme.separator)
                } header: {
                    SettingsHeader("Saldos")
                } footer: {
                    SettingsFooter(slice.links.isEmpty
                        ? "Toca un saldo para corregirlo. imagin y Trade Republic no envían el saldo en sus avisos, así que lo estimamos."
                        : "Los bancos conectados ponen su saldo solos. Trade Republic y los que no conectes se corrigen aquí.")
                }

                Section {
                    Toggle(isOn: $lockEnabled) {
                        OptionLabel(title: "Face ID", detail: "Pedirlo al volver a la app", systemImage: "faceid")
                    }
                    .toggleStyle(TitanToggleStyle())
                    .listRowBackground(Theme.grouped)
                    privacyToggle
                        .listRowBackground(Theme.grouped)
                } header: {
                    SettingsHeader("Privacidad")
                } footer: {
                    SettingsFooter("Al volver a la app te pedirá Face ID o tu código. El ojo de Inicio es el mismo modo privado.")
                }

                // Intensidad del movimiento: el segmentado del kit, a todo el ancho de su grupo. Cambia al instante en
                // toda la app (`MotionEnvironment` lee esta preferencia) y se recuerda.
                Section {
                    TitanSegmented(selection: motionLevelBinding, options: Self.motionLevels)
                        .accessibilityElement(children: .contain)
                        .accessibilityLabel("Animaciones")
                        .accessibilityValue(Self.motionTitle(motion.level))
                        .accessibilityIdentifier("settings-motion-level")
                        .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
                        .listRowBackground(Theme.grouped)
                } header: {
                    SettingsHeader("Animaciones")
                } footer: {
                    SettingsFooter("Con Reducir movimiento activado en el iPhone, la app usa fundidos tranquilos.")
                }

                InvestmentsSection(portfolio: portfolio, importTradeRepublic: importTradeRepublic)

                AssistantSettingsSection(briefing: briefing, present: present)

                BackupSection(model: model, portfolio: portfolio, present: present, importBackup: importBackup)

                Section {
                    Toggle(isOn: $logoDownloads) {
                        OptionLabel(
                            title: "Descargar logos que falten",
                            detail: "Si lo activas, consulta el nombre del comercio en Google. Nunca envía importes.",
                            systemImage: "arrow.down.to.line"
                        )
                    }
                    .toggleStyle(TitanToggleStyle())
                    .accessibilityIdentifier("settings-logo-downloads")
                    .listRowBackground(Theme.grouped)
                } header: {
                    SettingsHeader("Logos")
                } footer: {
                    SettingsFooter("Si lo activas, \(AppIdentity.displayName) consulta en Google el nombre de las tiendas que no conoce para buscar su logo. Nunca envía tus importes, tus saldos ni a quién envías dinero.")
                }

                FluidityDiagnosticsSection(diagnosticsText: diagnostics(slice: slice), isVisible: activeRoot)
                }
                .scrollContentBackground(.hidden)
                .scrollDismissesKeyboard(.interactively)
                .listSectionSpacing(.compact)
                .background(Theme.canvas.ignoresSafeArea())
                .nyxDockInset()
                // Si una ficha la tapaba, la lista se desplaza al volver a verse (`onAppear` tras cerrarse la ficha).
                .onAppear { scrollToSavingsQuestion(savingsProxy) }
                .onChange(of: savingsScrollRequest) { _, _ in scrollToSavingsQuestion(savingsProxy) }
            }
            .navigationTitle("Ajustes")
            .navigationDestination(isPresented: $showAccounts) {
                AccountsView(accountBook: accountBook)
            }
            .navigationDestination(item: $pushedBank) { bank in
                BankLinkView(model: model, portfolio: portfolio, bank: bank, present: present, requestImport: requestImport)
            }
            .navigationDestination(item: $pushedGuideTrack) { track in
                GuideStepView(track: track, model: model, resume: preferences.guideResume(track))
            }
            .navigationDestination(isPresented: $showConnectionGuide) {
                ConnectionGuideView(model: model, requestImport: requestImport)
            }
            #if DEBUG
            .navigationDestination(isPresented: $demoOpensGuide) { AlertsGuideView(model: model) }
            .task { if DemoMode.guideStart != nil || DemoMode.guideSeed != nil { demoOpensGuide = true } }
            #endif
        }
        #if DEBUG
        // La sonda de esta ronda va fuera de la pila: sigue a la vista con un banco o una importación encima.
        .overlay(alignment: .bottomLeading) { AnimProbeView() }
        #endif
        .onChange(of: tabEntrance.token) { _, _ in
            if !tabEntrance.suppressed { playEntrance() }
        }
        .onAppear {
            playEntrance()
            refreshUntouched()
            applyFocusRequest()
            applyAccountsRequest()
            applyBankRequest()
            applyGuideTrackRequest()
            openSavingsQuestion()
            BankSyncStatus.shared.reloadRequiredPSUHeaders(cachedASPSPs: BankConnector.shared.cachedASPSPs)
            if BankID.allCases.contains(where: { model.peekState().links[$0] != nil && BankSyncStatus.shared.requiredPSUHeaders[$0] == nil }) {
                Task { await BankSync.shared.prefetchMissingRequiredPSUHeaders() }
            }
            #if DEBUG
            if DemoMode.isActive {
                if DemoMode.opensAccounts {
                    showAccounts = true
                } else if DemoMode.opensConnectionGuide {
                    showConnectionGuide = true
                } else if DemoMode.opensStatementImport {
                    pushedBank = .rev
                }
            }
            #endif
        }
        .onChange(of: focusRequest) { _, _ in applyFocusRequest() }
        .onChange(of: SavingsQuestionRoute.shared.pending) { _, _ in openSavingsQuestion() }
        .onChange(of: openAccountsRequest) { _, _ in applyAccountsRequest() }
        .onChange(of: openBankRequest) { _, _ in applyBankRequest() }
        .onChange(of: openGuideTrackRequest) { _, _ in applyGuideTrackRequest() }
        // Un intent puede cambiar un saldo con Ajustes abierto: los campos sin tocar lo reflejan.
        .onChange(of: slice.balances) { _, _ in if isVisible { refreshUntouched() } }
        .onChange(of: rootUncovered, initial: true) { _, uncovered in
            model.setSettingsAtRoot(uncovered)
        }
        .onChange(of: atRoot, initial: true) { _, active in
            if active { refreshUntouched() }
        }
        .onChange(of: focused) { old, new in
            if let old { commit(old) }
            if let new, !dirty.contains(new) { refresh(new) }
        }
        // Al salir de la app o bloquear se suelta el foco: guarda lo editado y quita el teclado de encima del bloqueo.
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { focused = nil }
        }
        .onChange(of: gate?.isLocked) { _, locked in
            if locked == true { focused = nil }
        }
        // Al cerrarse el ojo (desde aquí o desde Inicio) un importe en edición suelta el foco en el acto y pasa a máscara, sin
        // animación: nunca queda una cifra a la vista con el ojo cerrado (lote de cierre, ronda 1, I-3). Lo escrito se
        // guarda como al soltar el foco.
        .onChange(of: preferences.privateMode) { _, on in
            if on { releaseAmountFocus() }
        }
        // (Demo: `-MiBancoDemoSettingsCloseEyeAfter` y `-MiBancoDemoFocusBalanceAfter` cuentan desde que aparece el interruptor
        // «Modo privado», ver `armDemoTimers`.)
        .onDisappear { for bank in dirty { commit(bank) } }
        .onChange(of: logoDownloads) { _, on in logos.setDownloadsEnabled(on) }
        .sensoryFeedback(.success, trigger: saveCount)
        .sensoryFeedback(.error, trigger: errorCount)
    }

    /// La entrada de Ajustes: las filas de Bancos llegan una tras otra durante 1,2 s del kit. Con Reducir movimiento, nada.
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

    /// Los tres niveles, del más tranquilo al que aprobó el dueño.
    private static let motionLevels: [(value: MotionLevel, title: String)] = [
        (.subtle, "Sutil"), (.balanced, "Equilibrado"), (.expressive, "Expresivo"),
    ]

    private static func motionTitle(_ level: MotionLevel) -> String {
        switch level {
        case .subtle: "Sutil"
        case .balanced: "Equilibrado"
        case .expressive: "Expresivo"
        }
    }

    /// «Modo privado» (aparte: dentro de la lista, el `#if DEBUG` hacía que el compilador no pudiera con la expresión).
    private var privacyToggle: some View {
        let toggle = Toggle(isOn: privacyBinding) {
            OptionLabel(title: "Modo privado", detail: "Oculta los importes en toda la app", systemImage: "eye.slash")
        }
        .toggleStyle(TitanToggleStyle())
        .accessibilityIdentifier("settings-private-mode")
        #if DEBUG
        return toggle.onAppear { armDemoTimers() }
        #else
        return toggle
        #endif
    }

    #if DEBUG
    /// Solo demo: arma, una vez, el cierre del ojo (`-MiBancoDemoSettingsCloseEyeAfter`, por el mismo camino que el interruptor)
    /// y el foco del saldo de Trade Republic (`-MiBancoDemoFocusBalanceAfter`, como un toque), para grabarlos desde antes.
    private func armDemoTimers() {
        guard !demoTimersArmed else { return }
        demoTimersArmed = true
        if let seconds = DemoMode.closesEyeAfterSeconds {
            Task {
                try? await Task.sleep(for: .seconds(seconds))
                privacyBinding.wrappedValue = true
            }
        }
        if let seconds = DemoMode.focusesBalanceAfterSeconds {
            Task {
                try? await Task.sleep(for: .seconds(seconds))
                focused = .tr
            }
        }
    }
    #endif

    /// Remunerada 2: desde el enlace de «Todo». Cierra la ficha de banco (o Cuentas, o la guía) que hubiera abierta, se
    /// desplaza hasta la primera pregunta (o la fila de la remunerada) y la marca un momento. Con Reducir movimiento, sin
    /// desplazamiento animado ni destello.
    private func openSavingsQuestion() {
        guard SavingsQuestionRoute.shared.pending else { return }
        SavingsQuestionRoute.shared.pending = false
        savingsScrollCovered = pushedBank != nil || showAccounts || showConnectionGuide
        pushedBank = nil
        showAccounts = false
        showConnectionGuide = false
        focused = nil
        savingsScrollRequest += 1
    }

    /// La lista, ya a la vista, se desplaza hasta la pregunta. Lo llaman su `onAppear` (vuelve a verse al cerrarse una
    /// ficha) y el cambio de `savingsScrollRequest`; solo se atiende una vez cada petición.
    private func scrollToSavingsQuestion(_ proxy: ScrollViewProxy) {
        guard savingsScrollRequest > savingsScrollHandled else { return }
        savingsScrollHandled = savingsScrollRequest
        let covered = savingsScrollCovered
        Task { @MainActor in
            // Un momento para que acabe de cerrarse lo que la tapaba (o de cambiar de pestaña).
            try? await Task.sleep(for: .seconds(motion.pause(covered ? 0.6 : 0.15)))
            let first = model.snapshot.savingsToConfirm.first?.id
            let scroll = {
                if let first { proxy.scrollTo(first, anchor: .center) } else { proxy.scrollTo(Self.savingsRowID, anchor: .center) }
            }
            if motion.reduce {
                scroll()
                if covered {
                    try? await Task.sleep(for: .seconds(motion.pause(0.4)))
                    scroll()
                }
                return
            }
            withAnimation(motion.calmAnimation(.snap)) { scroll() }
            if covered {
                // Si la vuelta de la ficha aún no había acabado, otra vez, ya quieta.
                try? await Task.sleep(for: .seconds(motion.pause(0.4)))
                withAnimation(motion.calmAnimation(.snap)) { scroll() }
            }
            withAnimation(motion.fade) { savingsHighlight = true }
            try? await Task.sleep(for: .seconds(motion.pause(1.2)))
            withAnimation(motion.fade) { savingsHighlight = false }
        }
    }

    /// Suelta el foco de un saldo en edición sin animación (ver `onChange(of: preferences.privateMode)`).
    private func releaseAmountFocus() {
        #if DEBUG
        if DemoMode.keepsFocusOnEyeClose { return }
        #endif
        guard focused != nil else { return }
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) { focused = nil }
    }

    private var motionLevelBinding: Binding<MotionLevel> {
        Binding(get: { preferences.motionLevel }, set: { preferences.motionLevel = $0 })
    }

    /// El interruptor y el ojo de Inicio son el mismo estado. Cerrar el ojo NO se anima (como en Inicio): las cifras se
    /// cambian por la máscara en el acto, sin ningún fotograma con un dígito apagándose. Abrirlo, un fundido corto.
    private var privacyBinding: Binding<Bool> {
        Binding(get: { preferences.privateMode }, set: { on in
            guard !preferences.screenCaptured else { return }
            if on { releaseAmountFocus() }
            withAnimation(on || motion.reduce ? nil : motion.fade) { preferences.privateMode = on }
        })
    }

    /// "Diagnóstico: datos en grupo compartido · Versión 1.0.0 (6)\nAbrir bancos: Revolut sí · imagin no · Trade Republic sí"
    private func diagnostics(slice: SettingsSlice) -> String {
        let place = SharedStore.location == .appGroup ? "grupo compartido" : "carpeta de la app"
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        var lines = [
            "Diagnóstico: datos en \(place) · Versión \(version) (\(build))",
            BankApps.diagnosticsLine,
        ]
        let connected = BankID.allCases.filter { slice.links[$0] != nil }
        if let psuLine = psuHeadersDiagnosticsLine(
            connectedBanks: connected,
            requiredByBank: BankSyncStatus.shared.requiredPSUHeaders
        ) {
            lines.append(psuLine)
        }
        return lines.joined(separator: "\n")
    }

    private func applyAccountsRequest() {
        guard openAccountsRequest else { return }
        openAccountsRequest = false
        showAccounts = true
    }

    private func applyBankRequest() {
        guard let bank = openBankRequest else { return }
        openBankRequest = nil
        pushedBank = bank
    }

    private func applyGuideTrackRequest() {
        guard let track = openGuideTrackRequest else { return }
        openGuideTrackRequest = nil
        pushedGuideTrack = track
    }

    private func applyFocusRequest() {
        guard let bank = focusRequest else { return }
        focusRequest = nil
        if model.state.links[bank] != nil {
            pushedBank = bank
            return
        }
        let generation = gate?.generation
        Task {
            try? await Task.sleep(for: .milliseconds(350))
            guard scenePhase == .active,
                  gate?.canPresent != false,
                  gate == nil || gate?.generation == generation else { return }
            focused = bank
        }
    }

    /// Editar marca el campo como tocado y borra el error de ese banco. Los campos sin tocar leen directamente de
    /// `slice.balances` en `body` para no enseñar nunca un fotograma viejo al volver a Ajustes (Fluidez pro, I-6).
    private func binding(_ bank: BankID, slice: SettingsSlice) -> Binding<String> {
        let displayed = (dirty.contains(bank) || focused == bank)
            ? (texts[bank] ?? (slice.balances[bank].map { formatEUR($0.cents) } ?? ""))
            : (slice.balances[bank].map { formatEUR($0.cents) } ?? "")
        return Binding(get: { displayed }, set: { new in
            guard new != displayed else { return }
            texts[bank] = new
            errors[bank] = nil
            dirty.insert(bank)
        })
    }

    private func saved(_ bank: BankID) -> Int? { model.snapshot.balances[bank]?.cents }

    private func refresh(_ bank: BankID) {
        texts[bank] = saved(bank).map { formatEUR($0) } ?? ""
        errors[bank] = nil
    }

    /// Los campos sin editar y sin foco muestran el saldo actual del modelo.
    private func refreshUntouched() {
        for bank in BankID.allCases where !dirty.contains(bank) && focused != bank {
            refresh(bank)
        }
    }

    /// Remunerada 2: la respuesta a un traspaso por confirmar. Si no se pudo guardar, la pregunta sigue ahí.
    private func answerSavingsTransfer(_ id: UUID, _ included: Bool) {
        do {
            try withAnimation(motion.fade) { try model.answerSavingsTransfer(id, alreadyIncluded: included) }
            #if DEBUG
            DemoMode.rememberSavingsAnswer(id, alreadyIncluded: included)
            #endif
        } catch {
            errorCount += 1
        }
    }

    /// Solo guarda un campo editado por el usuario, y solo si cambia el saldo:
    /// un campo sin tocar nunca pisa un pago o un saldo que llegó por un aviso.
    private func commit(_ bank: BankID) {
        guard dirty.contains(bank) else {
            refresh(bank)
            return
        }
        let text = texts[bank] ?? ""
        if text.isEmpty && saved(bank) == nil {
            dirty.remove(bank)
            return
        }
        guard let cents = parseBalanceInput(text) else {
            withAnimation(motion.fade) { errors[bank] = "Escribe un importe como 340,20" }
            errorCount += 1
            return
        }
        if cents == saved(bank) {
            dirty.remove(bank)
            refresh(bank)
            return
        }
        do {
            try model.setBalance(bank, cents: cents)
            dirty.remove(bank)
            refresh(bank)
            flashSaved(bank)
        } catch {
            withAnimation(motion.fade) { errors[bank] = "No se pudo guardar. Inténtalo de nuevo." }
            errorCount += 1
        }
    }

    /// ✓ trazado junto al campo: da un pequeño bote (1 → 1,12 → 1), se queda 1,4 s del kit y se va con un fundido.
    private func flashSaved(_ bank: BankID) {
        withAnimation(motion.fade) { _ = savedFlash.insert(bank) }
        saveCount += 1
        let hold = motion.seconds(1.4)
        Task {
            try? await Task.sleep(for: .seconds(hold))
            withAnimation(motion.fade) { _ = savedFlash.remove(bank) }
        }
    }
}

/// Fila de saldo: logo, nombre, estado según origen real (banco conectado, extracto, aviso o a mano; R25) y el campo
/// (solo lectura si el banco está conectado). Para VoiceOver, el campo editable es "Saldo de Revolut".
private struct BalanceRow: View {
    @Environment(\.motion) private var motion
    let bank: BankID
    let info: BalanceInfo?
    var link: BankLinkInfo? = nil
    var activeClock = true
    @Binding var text: String
    let error: String?
    let saved: Bool
    var focused: FocusState<BankID?>.Binding
    let onSubmit: () -> Void

    @Environment(AppPreferences.self) private var preferences
    @Environment(\.dynamicTypeSize) private var typeSize

    private var isConnected: Bool { link != nil }

    var body: some View {
        let stacked = typeSize.isAccessibilitySize
        let hidden = preferences.privateMode
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.Space.small))
            : AnyLayout(HStackLayout(spacing: Theme.Space.row))
        VStack(alignment: .leading, spacing: Theme.Space.tight) {
            layout {
                HStack(spacing: 14) {
                    BankLogo(bank: bank, size: 30)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(bank.displayName).titan(.option).foregroundStyle(Theme.label)
                        BalanceRowStatusText(info: info, isConnected: isConnected, active: activeClock)
                    }
                }
                .accessibilityElement(children: .combine)
                if !stacked { Spacer(minLength: Theme.Space.small) }
                if isConnected {
                    let formatted = info.map { formatEUR($0.cents).replacingOccurrences(of: "-", with: "\u{2212}") } ?? "—"
                    let spoken = info.map { spokenAmount($0.cents, hidden: hidden) } ?? "sin saldo"
                    // Con el ojo cerrado, la máscara del kit: ninguna cifra montada.
                    Text(hidden ? (info.map { maskedEUR($0.cents, sign: false) } ?? "—") : formatted)
                        .titan(.option)
                        .fontWeight(.semibold)
                        .foregroundStyle(Theme.label)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 10)
                        .frame(minHeight: 40)
                        .contentTransition(.identity)
                        .privacySensitive()
                        .accessibilityLabel("Saldo de \(bank.displayName): \(spoken)")
                } else {
                    let isEditing = focused.wrappedValue == bank
                    // Con el ojo cerrado el saldo guardado no se dibuja nunca (ni al editarlo): `MaskedAmountTextField`.
                    HStack(spacing: 8) {
                        if saved {
                            SavedCheck()
                                .transition(.opacity)
                        }
                        MaskedAmountTextField(placeholder: "0,00 €", text: $text, hidden: hidden, editing: isEditing)
                            .titan(.option)
                            .fontWeight(.semibold)
                            .multilineTextAlignment(stacked ? .leading : .trailing)
                            .keyboardType(.numbersAndPunctuation)
                            .submitLabel(.done)
                            .focused(focused, equals: bank)
                            .onSubmit(onSubmit)
                            .padding(.horizontal, 10)
                            .frame(minWidth: 96, maxWidth: stacked ? .infinity : 128, minHeight: 40)
                            .background(Theme.fieldFill.opacity(isEditing ? 1 : 0), in: .rect(cornerRadius: Theme.Radius.field))
                            .animation(motion.fade, value: isEditing)
                            .accessibilityLabel("Saldo de \(bank.displayName)")
                    }
                }
            }
            if !isConnected, let error {
                Text(error)
                    .titan(.meta)
                    .foregroundStyle(Theme.warning)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.vertical, 4)
        .frame(minHeight: 52)
        .contentShape(Rectangle())
        .onTapGesture {
            if !isConnected { focused.wrappedValue = bank }
        }
        .listRowBackground(Theme.grouped)
        .listRowSeparatorTint(Theme.separator)
    }
}

/// Fluidez pro (I-1): reloj por minuto acotado únicamente al subtítulo de estado de cada fila de banco en Ajustes;
/// cuando Ajustes está oculto o con otra pantalla empujada (`!active`), no crea ningún `TimelineView`.
private struct SettingsBankStatusText: View {
    let bank: BankID
    let link: BankLinkInfo?
    let estimated: Bool?
    let active: Bool

    @Environment(\.motion) private var motion

    var body: some View {
        if active {
            TimelineView(.everyMinute) { _ in
                content(now: AppClock.now)
            }
        } else {
            content(now: AppClock.now)
        }
    }

    private func content(now: Date) -> some View {
        let primaryStatus = primary(now: now)
        return VStack(alignment: .leading, spacing: 2) {
            Text(primaryStatus)
                .titan(.meta)
                .foregroundStyle(Theme.label3)
                .fixedSize(horizontal: false, vertical: true)
                .contentTransition(.opacity)
                .animation(motion.calmAnimation(.row), value: primaryStatus)
            if let note = refreshNote(now: now) {
                Text(note)
                    .titan(.meta)
                    .foregroundStyle(Theme.label3)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("settings-bank-note-\(bank.rawValue)")
            }
        }
    }

    private func primary(now: Date) -> String {
        if BankSyncStatus.shared.running.contains(bank) {
            return "Conectado · actualizando…"
        }
        return bankStatusLines(
            bank: bank,
            link: link,
            estimated: estimated,
            canConnect: BankConnector.shared.canConnect(bank),
            now: now,
            calendar: .autoupdatingCurrent
        ).primary
    }

    private func refreshNote(now: Date) -> String? {
        #if DEBUG
        if let demo = DemoMode.refreshNoteDemo { return DemoMode.refreshNote(for: bank, demo: demo) }
        #endif
        guard BankSync.isEnabled, !BankSyncStatus.shared.running.contains(bank) else { return nil }
        return bankOpenRefreshNote(
            link: link, mode: BankSyncStatus.shared.openMode(for: bank), now: now,
            calendar: .autoupdatingCurrent)
    }
}

/// Fluidez pro (I-1): reloj por minuto acotado únicamente al subtítulo de una fila de saldo en Ajustes.
private struct BalanceRowStatusText: View {
    let info: BalanceInfo?
    let isConnected: Bool
    let active: Bool

    var body: some View {
        if active && isConnected {
            TimelineView(.everyMinute) { _ in
                Text(status(now: AppClock.now))
                    .titan(.meta)
                    .foregroundStyle(Theme.label3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            Text(status(now: AppClock.now))
                .titan(.meta)
                .foregroundStyle(Theme.label3)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func status(now: Date) -> String {
        if isConnected {
            guard let info else { return "Sin saldo todavía" }
            return connectedBalanceRowStatus(
                estimated: info.estimated,
                origin: info.origin,
                setAt: info.setAt,
                now: now,
                calendar: DateText.madridCalendar
            )
        }
        guard let info else { return "Sin saldo todavía" }
        let isToday = DateText.madridCalendar.isDate(info.setAt, inSameDayAs: now)
        let whenExact = isToday ? "de las \(DateText.time(info.setAt))" : "del \(DateText.day(info.setAt))"
        let whenFrom = isToday ? "de hoy" : "del \(DateText.day(info.setAt))"
        let whenCorrected = isToday ? "hoy" : "el \(DateText.day(info.setAt))"
        switch info.origin {
        case .bank:
            return !info.estimated ? "Exacto · del banco \(whenExact)" : "Estimado · desde el banco \(whenFrom)"
        case .statement:
            return !info.estimated ? "Exacto · del extracto \(whenExact)" : "Estimado · desde el extracto \(whenFrom)"
        case .notice:
            return !info.estimated ? "Exacto · del aviso \(whenExact)" : "Estimado · desde el aviso \(whenFrom)"
        case .manual:
            if info.fromBank {
                return !info.estimated ? "Exacto · del aviso \(whenExact)" : "Estimado · desde el aviso \(whenFrom)"
            }
            return "Estimado · corregido \(whenCorrected)"
        }
    }
}

/// Fluidez pro (punto 2): Ajustes oculto no se reevalúa cuando `RootView` cambia (hojas, insignias, avisos).
extension SettingsView: Equatable {
    nonisolated static func == (a: SettingsView, b: SettingsView) -> Bool {
        MainActor.assumeIsolated {
            a.model === b.model && a.portfolio === b.portfolio && a.accountBook === b.accountBook
                && a.briefing === b.briefing && a.isVisible == b.isVisible
                && a.focusRequest == b.focusRequest && a.openAccountsRequest == b.openAccountsRequest
                && a.openBankRequest == b.openBankRequest && a.openGuideTrackRequest == b.openGuideTrackRequest
        }
    }
}

/// Fila de la cuenta remunerada de Revolut (Plan 12), sangrada bajo la de Revolut: su saldo estimado y el interés, o la
/// entrada para ponerla. Abre la hoja única (`RootSheet.savings`). Con el ojo cerrado, ni el saldo ni el interés llevan cifras.
private struct SavingsRow: View {
    let savings: SavingsBalance?
    var highlighted = false
    let onOpen: () -> Void

    @Environment(AppPreferences.self) private var preferences
    @Environment(\.motion) private var motion
    @Environment(\.dynamicTypeSize) private var typeSize
    /// La hoja única de `RootView` tapa la fila: un cambio de saldo se guarda para rodar cuando se vea.
    @Environment(\.singleSheetOpen) private var sheetOpen
    /// Animaciones (ronda «vídeos»): la cifra que se enseña mientras una hoja tapa la fila (nil = la del libro). Al
    /// destaparse se suelta y `RollingAmount` rueda de la vieja a la nueva, a la vista del dueño.
    @State private var held: Int?
    /// El ✓ trazado que confirma, una vez, un saldo nuevo guardado en la hoja.
    @State private var confirmed = false
    private var editor: SavingsEditorPresence { SavingsEditorPresence.shared }

    var body: some View {
        let hidden = preferences.privateMode
        let stacked = typeSize.isAccessibilitySize
        let contentLayout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.Space.small))
            : AnyLayout(HStackLayout(alignment: .center, spacing: Theme.Space.row))
        let status = savings.map { savingsStatusText(annualRateBasisPoints: $0.annualRateBasisPoints, hidden: hidden) }
            ?? "Revolut no la comparte: pon su saldo una vez"
        Button(action: onOpen) {
            HStack(spacing: Theme.Space.row) {
                contentLayout {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(savings == nil ? "Añadir cuenta remunerada" : "Cuenta remunerada")
                            .titan(.option)
                            .foregroundStyle(Theme.label)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(status)
                            .titan(.meta)
                            .foregroundStyle(Theme.label3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !stacked { Spacer(minLength: Theme.Space.small) }
                    if confirmed || savings != nil {
                        HStack(spacing: 8) {
                            if confirmed {
                                SavedCheck()
                                    .transition(.opacity)
                            }
                            if let savings {
                                // Rueda solo cuando CAMBIA (no al aparecer: `countsUp` falso). Con el ojo cerrado (también el de la
                                // grabación de pantalla, que `RollingAmount` lee de las preferencias) es la máscara de siempre.
                                RollingAmount(cents: held ?? savings.cents, countsUp: false)
                                    .titan(.option)
                                    .fontWeight(.semibold)
                                    .foregroundStyle(Theme.label)
                                    .accessibilityIdentifier("settings-savings-amount")
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.passive)
                    .accessibilityHidden(true)
            }
            // Sangrada bajo el logo de Revolut (30 pt + 14 de separación); en accesibilidad aprovecha todo el ancho.
            .padding(.leading, stacked ? 0 : 44)
            .padding(.vertical, 4)
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.groupedRow)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("settings-savings")
        .listRowBackground(highlighted ? Theme.raised : Theme.grouped)
        .listRowSeparatorTint(Theme.separator)
        .onChange(of: savings?.cents) { old, new in
            guard new != nil else {
                held = nil
                return
            }
            // Tapada por la hoja: se queda la cifra de antes (la primera vez que cambia) hasta que se vea la fila.
            if sheetOpen || editor.isUp {
                if held == nil, let old { held = old }
            } else if held != nil {
                release(confirm: false)
            } else {
                // A la vista: `RollingAmount` rueda ya de la cifra vieja a la nueva.
                #if DEBUG
                if old != nil { AnimProbe.shared.savingsRolls += 1 }
                #endif
            }
        }
        // La hoja de la remunerada avisa cuando ya ha bajado del todo (`onDisappear`); otra hoja, al cerrarse.
        .onChange(of: editor.isUp) { _, up in
            if !up { release(confirm: editor.savedChangedBalance) }
        }
        .onChange(of: sheetOpen) { _, open in
            if !open && !editor.isUp { release(confirm: false) }
        }
    }

    /// Suelta la cifra retenida (rueda hasta la del libro) y, si la hoja guardó un saldo distinto, traza el ✓ una vez:
    /// se queda la pausa del ✓ de los saldos (1,4 s del kit) y se va con un fundido.
    private func release(confirm: Bool) {
        if let before = held {
            held = nil
            #if DEBUG
            if before != savings?.cents { AnimProbe.shared.savingsRolls += 1 }
            #endif
        }
        guard confirm, savings != nil else { return }
        withAnimation(motion.fade) { confirmed = true }
        #if DEBUG
        AnimProbe.shared.savingsChecks += 1
        #endif
        let hold = motion.seconds(1.4)
        Task {
            try? await Task.sleep(for: .seconds(hold))
            withAnimation(motion.fade) { confirmed = false }
        }
    }
}

/// El ✓ de «guardado» junto a un campo: se traza y da un pequeño bote (1 → 1,12 → 1) con los tiempos del kit. Con
/// Reducir movimiento, sin bote.
struct SavedCheck: View {
    @Environment(\.motion) private var motion
    @State private var landed = 0

    var body: some View {
        DrawnCheck(lineWidth: 2, color: Theme.label)
            .frame(width: 16, height: 16)
            .keyframeAnimator(initialValue: 1.0, trigger: motion.reduce ? 0 : landed) { content, scale in
                let _ = ScreenMotion.note(.animation, when: scale != 1)
                content.scaleEffect(scale)
            } keyframes: { _ in
                KeyframeTrack {
                    CubicKeyframe(1.12, duration: motion.seconds(0.16))
                    CubicKeyframe(1.0, duration: motion.seconds(0.22))
                }
            }
            .onAppear { landed += 1 }
            .accessibilityLabel("Guardado")
    }
}

/// Título y subtítulo de una opción, con su ficha de icono de 30 pt.
struct OptionLabel: View {
    let title: String
    let detail: String
    let systemImage: String

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: systemImage)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Theme.iconGlyph)
                .frame(width: 30, height: 30)
                .background(Theme.iconTile, in: .rect(cornerRadius: 8, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).titan(.option).foregroundStyle(Theme.label)
                Text(detail).titan(.meta).foregroundStyle(Theme.label3)
            }
        }
        .padding(.vertical, 4)
        .frame(minHeight: 52)
    }
}

struct SettingsHeader: View {
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title)
            .titan(.header)
            .foregroundStyle(Theme.label3)
            .textCase(nil)
            .accessibilityAddTraits(.isHeader)
    }
}

struct SettingsFooter: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .titan(.meta)
            .foregroundStyle(Theme.label3)
    }
}

/// Fluidez pro (punto 8): sección de Diagnóstico con el interruptor «Medir fluidez» (apagado por defecto y en cada
/// arranque en frío) y el panel solo numérico de recorridos. Vive aparte para que `SettingsView` no observe el medidor.
private struct FluidityDiagnosticsSection: View {
    let diagnosticsText: String
    let isVisible: Bool

    private var monitor: FluidityMonitor { FluidityMonitor.shared }

    var body: some View {
        // Fluidez pro (I-5): con Ajustes oculto no observa `FluidityMonitor.shared` para no reevaluarse al medir otras pestañas.
        let enabled = isVisible ? monitor.isEnabled : false
        let readings: [FluidityJourney: FluidityReading] = isVisible ? monitor.readings : [:]
        Section {
            Toggle(isOn: Binding(
                get: { enabled },
                set: { monitor.setEnabled($0) }
            )) {
                OptionLabel(
                    title: "Medir fluidez",
                    detail: "Mide tirones a 120 Hz en tu iPhone (solo cifras y recorridos, sin datos personales)",
                    systemImage: "gauge.with.dots.needle.67percent"
                )
            }
            .toggleStyle(TitanToggleStyle())
            .accessibilityIdentifier("settings-fluidity-toggle")
            .listRowBackground(Theme.grouped)
            .listRowSeparatorTint(Theme.separator)

            if enabled || !readings.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    if readings.isEmpty {
                        Text("Sin recorridos todavía: navega por la app y vuelve aquí.")
                            .titan(.meta)
                            .foregroundStyle(Theme.label3)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        ForEach(FluidityJourney.allCases) { journey in
                            if let reading = readings[journey] {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(journey.title)
                                        .titan(.meta)
                                        .fontWeight(.medium)
                                        .foregroundStyle(Theme.label)
                                    Text(reading.formattedSummary)
                                        .titan(.caption)
                                        .foregroundStyle(Theme.label3)
                                        .monospacedDigit()
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 6)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("settings-fluidity-panel")
                .listRowBackground(Theme.grouped)
                .listRowSeparatorTint(Theme.separator)

                if !readings.isEmpty {
                    Button {
                        monitor.clearReadings()
                    } label: {
                        Text("Limpiar lecturas")
                            .titan(.meta)
                            .foregroundStyle(Theme.label2)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.groupedRow)
                    .accessibilityIdentifier("settings-fluidity-clear")
                    .listRowBackground(Theme.grouped)
                }
            }
        } header: {
            SettingsHeader("Diagnóstico")
        } footer: {
            Text(diagnosticsText)
                .titan(.caption)
                .foregroundStyle(Theme.label3)
        }
    }
}

/// Las guías de Atajos y el aviso de prueba, en su propia pantalla. Cada guía se empuja en esta misma navegación.
struct AlertsGuideView: View {
    let model: LedgerModel
    #if DEBUG
    /// Demo (`-MiBancoDemoAlertsGuide`): paso concreto al que se salta nada más abrir.
    @State private var demoStart: DemoGuideStart?
    @Environment(AppPreferences.self) private var preferences
    #endif

    var body: some View {
        Form {
            Section {
                AlertsGuideRows(model: model)
            }
            Section {
                QuickNoticeLogList(model: model)
            } header: {
                SettingsHeader("Últimos avisos")
            } footer: {
                SettingsFooter("Cuándo llegó el último aviso de cada banco y qué hizo \(AppIdentity.displayName) con él. Sirve para saber si la automatización funciona.")
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.canvas.ignoresSafeArea())
        .navigationTitle("Avisos al instante")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        #if DEBUG
        .navigationDestination(item: $demoStart) { start in
            GuideStepView(track: start.track, model: model, start: start.resume ? nil : start.step,
                          resume: start.resume ? preferences.guideResume(start.track) : nil)
        }
        .task {
            if let seed = DemoMode.guideSeed {
                demoStart = DemoGuideStart(track: seed.track, step: seed.number - 1, resume: true)
            } else if let start = DemoMode.guideStart, let track = start.track {
                demoStart = DemoGuideStart(track: track, step: start.step)
            }
        }
        #endif
    }
}

#if DEBUG
struct DemoGuideStart: Hashable {
    let track: GuideTrack
    let step: Int
    /// Con `-MiBancoDemoGuideSeed`: se abre retomando el paso guardado.
    var resume = false
}
#endif
