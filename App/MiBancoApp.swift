import MiBancoCore
import SwiftUI
import UserNotifications

@main
struct MiBancoApp: App {
    init() {
        // Antes de terminar el arranque: así un toque en un aviso que abre la app en frío también llega al router.
        UNUserNotificationCenter.current().delegate = ForegroundPresenter.shared
        #if DEBUG
        LaunchProbe.shared.appInitAt = Date().timeIntervalSince1970
        DemoShaderCache.clearIfAsked()
        if DemoMode.isActive, DemoMode.resetsLogoDownloadsDefault {
            UserDefaults.standard.removeObject(forKey: MerchantLogos.downloadsKey)
        }
        #endif
    }

    var body: some Scene {
        // U62 (hipótesis, sin pila que la demuestre; ver ejecución 44972452792 y U77): `WindowGroup` envuelve su cierre en un
        // `LazyView` interno que SwiftUI podría reevaluar en `com.apple.SwiftUI.AsyncRenderer` al cambiar `@State` del `App`
        // (p. ej. al terminar el arranque) y disparar `_swift_task_checkIsolatedSwift` en Swift 6. Por si acaso,
        // `MiBancoApp` no tiene `@State`; el otro sospechoso, el `Canvas` asíncrono de `CardSurface`, ya dibuja en el principal.
        WindowGroup {
            AppShellView()
        }
        // Actualización de bancos en segundo plano (tarea 10): mejor esfuerzo, la decide el sistema.
        .backgroundTask(.appRefresh(BackgroundRefresh.identifier)) {
            await BankingCredentials.warmReadyFlag()
            await BackgroundRefresh.run()
            if !Task.isCancelled {
                _ = await NyxEngine.shared.run(.background)
            }
        }
    }
}

/// Tirones ronda 1: la carcasa cambia varias veces al desbloquear (fin del fundido, fin del vuelo de la marca) y cada cambio
/// volvía a evaluar `RootView` entero (sus dos cierres no se pueden comparar), con todo Inicio. Se compara solo lo que
/// recibe: los modelos (el mismo objeto) y los valores. Los cierres siempre hacen lo mismo (`shell.apply` sobre el mismo
/// estado), así que un cierre de antes vale igual.
extension RootView: Equatable {
    nonisolated static func == (a: RootView, b: RootView) -> Bool {
        MainActor.assumeIsolated {
            a.model === b.model && a.portfolio === b.portfolio && a.accountBook === b.accountBook
                && a.briefing === b.briefing && a.speaker === b.speaker
                && a.isLocked == b.isLocked && a.revealToken == b.revealToken && a.bannerID == b.bannerID
                // Nyx fase 2, ronda 2 (I-1): el fin del arranque NO entra aquí (no vuelve a evaluar Inicio); va por
                // `NyxState.shellSettled`, que solo lee la franja del botón.
        }
    }
}

/// Tirones 2, ronda 2 + 1.0: modelos únicos por proceso. SwiftUI vuelve a crear `AppShellView` cuando reevalúa la
/// escena (p. ej. al montarse la primera pila de navegación) y el valor inicial de un `@State` se evalúa entonces otra
/// vez aunque se tire; tenerlos aquí evita releer disco/Llavero en el hilo principal y fugas de observadores huérfanos.
@MainActor private enum AppModels {
    static let ledger = LedgerModel()
    static let portfolio = PortfolioModel()
    static let accountBook = AccountBookModel()
    static let briefing = BriefingModel()
    static let speaker = BriefingSpeaker()
    static let logos = MerchantLogos()
    static let preferences = AppPreferences()
}

private struct AppShellView: View {
    @State private var model = AppModels.ledger
    @State private var portfolio = AppModels.portfolio
    @State private var accountBook = AppModels.accountBook
    @State private var briefing = AppModels.briefing
    @State private var speaker = AppModels.speaker
    @State private var logos = AppModels.logos
    @State private var preferences = AppModels.preferences
    /// Las decisiones de la carcasa (bloqueo, tapa del selector de apps, arranque, marca que vuela) viven en Core, en
    /// `ShellState`, donde se prueban en todos sus estados. Esta vista solo le cuenta lo que pasa y dibuja lo que dice.
    @State private var shell = AppShellView.initialShell()
    /// El `revealToken` que ve Inicio. Se copia de `shell.revealToken` en un `onChange`, fuera de la transacción animada
    /// del desbloqueo: Inicio se oculta de golpe y luego se monta por capas (si no, se fundiría con el bloqueo).
    @State private var homeRevealToken = 0
    /// De dónde sale la marca que vuela (un marco en pantalla: eso no es cosa de Core).
    @State private var exitGeometry: ExitGeometry?
    #if DEBUG
    /// Solo demo (`-MiBancoDemoUnlockInactive`): la carcasa hace como que la escena está inactiva tras desbloquear.
    @State private var simulatedInactive = false
    /// Solo demo (`-MiBancoDemoNoPasscode`): desactivar el bloqueo a conciencia sin escribir en `UserDefaults.standard`.
    @State private var demoLockDisabled = false
    #endif
    /// Costura de movimiento (F1): dónde está la ranura de la marca en Inicio. Vive aquí, por encima del bloqueo, el telón
    /// y `RootView`, para que todos vean el mismo objeto.
    @State private var launchAnchor = LaunchAnchor()
    @AppStorage("lockEnabled") private var lockEnabled = true
    @Environment(\.scenePhase) private var scenePhase

    /// El ajuste del bloqueo tal como lo entiende `ShellState`: si el bloqueo se enseña cuando la app está bloqueada y
    /// si la app se bloquea al ir a segundo plano. En la app real, los dos son el ajuste; en la demo, el bloqueo solo se
    /// enseña con su bandera.
    private static func lockSetting(enabled: Bool, demoNoPasscodeDisabled: Bool = false) -> (applies: Bool, relocks: Bool) {
        #if DEBUG
        if DemoMode.isActive {
            if DemoMode.simulatedDeviceAuth != nil {
                let active = !demoNoPasscodeDisabled
                return (active, active)
            }
            // Con el bloqueo de demo, la app SIEMPRE se re-bloquea al ir a segundo plano: no depende del «Bloquear con Face
            // ID» guardado en el simulador, que otra prueba (OnboardingUITests toca ese interruptor) puede haber dejado
            // apagado en el mismo clon — así fallaban, solo en paralelo, las pruebas de volver de segundo plano
            // (run 45603017151: OnboardingUITests y luego MotionShellTests en el clon 1).
            return (DemoMode.holdsLock, DemoMode.holdsLock || enabled)
        }
        #endif
        return (enabled, enabled)
    }

    private static func initialShell() -> ShellState {
        // El mismo valor que lee `@AppStorage("lockEnabled")` (activado si nunca se tocó).
        let enabled = UserDefaults.standard.object(forKey: "lockEnabled") as? Bool ?? true
        let setting = lockSetting(enabled: enabled)
        return ShellState(lockApplies: setting.applies, relocksOnBackground: setting.relocks)
    }

    /// La fase de escena con la que se decide la tapa, leída del entorno en este mismo instante (la tapa tiene que estar
    /// puesta en la misma actualización en que cambia la fase). En la demo la fase no cuenta (parpadea en el simulador
    /// de CI): activa siempre, salvo cuando una prueba pide simular «inactiva tras desbloquear».
    private var coverScene: ShellState.Scene {
        #if DEBUG
        // `-MiBancoDemoRealCover` (Pantallas): la tapa sigue a la fase de verdad, para grabar la vuelta a la app con ella.
        if DemoMode.isActive, !DemoMode.usesRealCover { return simulatedInactive ? .inactive : .active }
        #endif
        switch scenePhase {
        case .active: return .active
        case .background: return .background
        default: return .inactive
        }
    }

    /// Lo que se le cuenta a `ShellState` de un cambio de fase. En la demo, «inactiva» no se cuenta (parpadea en CI) y
    /// «activa» tampoco mientras dura la simulación de una prueba.
    private func shellScene(_ phase: ScenePhase) -> ShellState.Scene? {
        #if DEBUG
        if DemoMode.isActive {
            switch phase {
            case .background: return .background
            case .active: return simulatedInactive ? nil : .active
            default: return nil
            }
        }
        #endif
        switch phase {
        case .active: return .active
        case .background: return .background
        default: return .inactive
        }
    }

    /// Cómo entra y sale una capa: lo dice `ShellState` (solo se anima el bloqueo al quitarse; todo lo demás, de golpe).
    private func transition(of layer: ShellState.Layer) -> AnyTransition {
        // El bloqueo se va con la misma opacidad de siempre, pero dibujada por `DrawnOpacityProbe` (ronda 2, N-1: en
        // DEBUG apunta el primer fotograma en que empieza a irse).
        let removal: AnyTransition = layer == .lock
            ? .modifier(active: DrawnOpacityProbe(opacity: 0, mark: .lockFadeBegan),
                        identity: DrawnOpacityProbe(opacity: 1, mark: .lockFadeBegan))
            : .opacity
        return .asymmetric(
            insertion: ShellState.animatesInsertion(of: layer) ? .opacity : .identity,
            removal: ShellState.animatesRemoval(of: layer) ? removal : .identity)
    }

    var body: some View {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-MiBancoSelfTest") {
            BankingSelfTestView()
                .preferredColorScheme(.dark)
        } else if DemoMode.showsExpandedAlert {
            ExpandedAlertPreview()
                .preferredColorScheme(.dark)
        } else {
            content
        }
        #else
        content
        #endif
    }

    private var content: some View {
            // Las capas que hay, tal cual las da `ShellState` con la fase de escena de este instante. Esta vista no
            // decide ninguna: pinta cada una si está en la lista, a la altura y con la entrada y la salida que dice él.
            let layers = shell.layers(liveScene: coverScene)
            return ZStack {
                #if DEBUG
                if DemoMode.isActive {
                    LaunchProbeView()
                    if DemoMode.nyxScenario != nil { NyxEngineProbeView() }
                }
                if DemoMode.exposesSecurityProbe { SecurityProbeView() }
                // Tirones 2 (`-MiBancoDemoPerfJourneys`): los recorridos medidos, legibles en cualquier pestaña.
                PerfJourneysElement()
                PerfHangsElement()
                FluidezProbeElement()
                #endif
                // C-6: mientras se graba o se duplica la pantalla, todo se dibuja con el ojo cerrado.
                ScreenCaptureWatcher(preferences: preferences)
                RootView(model: model, portfolio: portfolio, accountBook: accountBook,
                         briefing: briefing, speaker: speaker,
                         isLocked: shell.showsLock, revealToken: homeRevealToken,
                         // C6: el aviso dentro de la app lo decide `ShellState` (nunca con el bloqueo ni fuera de
                         // primer plano); se calcula con la fase de escena de este instante, como la tapa.
                         bannerID: coverScene == .active ? shell.shownBanner : nil,
                         requestBanner: { shell.apply(.bannerRequested) },
                         dismissBanner: { shell.apply(.bannerDismissed(id: $0)) })
                    // Tirones ronda 1: Inicio solo se vuelve a evaluar si cambia lo que recibe (no con cada cambio de la carcasa:
                    // fin del fundido, fin del vuelo de la marca). Ver `RootView: Equatable`.
                    .equatable()
                    // VoiceOver no lee Inicio con el bloqueo delante, ni bajo el negro del arranque, ni bajo la tapa.
                    .accessibilityHidden(shell.hidesHomeFromVoiceOver || layers.contains(.cover))
                    // Tirones 2, ronda 2: la carcasa quieta (lo lee solo la construcción adelantada, `IdleWarmup`).
                    .environment(\.shellSettled, shell.homeTakesTouches && layers == [.home] && coverScene == .active)
                // Tirones ronda 1: los toques a Inicio (ni con el bloqueo delante ni mientras se funde: un toque tardío
                // sobre «Desbloquear» caería en la barra de pestañas de debajo) los corta una capa transparente ENCIMA de
                // Inicio, no un `allowsHitTesting` en su raíz: cambiarlo al acabar el fundido volvía a recorrer todo
                // Inicio. Va bajo el bloqueo y por encima de Inicio y de su barra de pestañas.
                if !shell.homeTakesTouches {
                    Color.clear
                        .contentShape(Rectangle())
                        .ignoresSafeArea()
                        .accessibilityHidden(true)
                        .zIndex(ShellState.zIndex(of: .home) + 0.5)
                }
                // El estilo de movimiento de ahora (solo fundidos o piezas) se lo cuenta a la carcasa una vista que ya
                // vive dentro de `motionEnvironment()`: lee lo mismo que leen el bloqueo y el arranque.
                MotionStyleReporter { fadesOnly in shell.apply(.motionStyle(fadesOnly: fadesOnly)) }
                // ORDEN (no cambiar sin revisar el bloqueo; es el de `ShellState.layers`): Inicio; el bloqueo o el arranque;
                // la marca que vuela; y, encima de todo, la tapa del selector de apps. Qué capa hay la decide `ShellState`:
                // el arranque y la marca que vuela nunca existen con el bloqueo puesto, y la tapa nunca va encima de él.
                // Solo se anima una cosa: el bloqueo al quitarse (`ShellState.animatesRemoval`); todo lo demás entra y sale
                // de golpe (`transition(of:)`).
                // Cada capa lleva su `zIndex` (`ShellState.zIndex(of:)`): sin él, una vista que se está quitando de un
                // `ZStack` pasa al fondo, y el bloqueo, en vez de fundirse sobre Inicio, desaparecía de golpe detrás de él.
                if layers.contains(.lock) {
                    // Entra sin animación (la captura del selector de apps nunca pilla la app a medias);
                    // al desbloquear en primer plano se desvanece, porque solo ese cambio va en `withAnimation`; si la
                    // escena no está activa se quita de golpe y lo releva la tapa (`ShellState.lockExitOnUnlock`).
                    // En el arranque en frío monta las piezas sobre su propia marca; en un re-bloqueo, la marca está quieta.
                    LockView(locked: unlockBinding, playsLaunch: shell.lockPlaysLaunch,
                             leaveOnUnlock: lockLeave, fadeStarted: { lockFadeStarted($0, keepsItsMark: $1) },
                             disableLock: disableLockConsciously)
                        .transition(transition(of: .lock))
                        .zIndex(ShellState.zIndex(of: .lock))
                } else if layers.contains(.launch) {
                    // Sin bloqueo: el arranque. Se quita cuando ya es transparente (sin transición).
                    LaunchSequence(onAssemble: { shell.apply(.launchAssembled) }, onFinish: { shell.apply(.launchFinished) },
                                   noSlot: model.needsOnboarding)
                        .transition(transition(of: .launch))
                        .zIndex(ShellState.zIndex(of: .launch))
                }
                if layers.contains(.exit), let exit = shell.shownExit, let geometry = exitGeometry, geometry.id == exit.id {
                    // Aparece y se quita de golpe aunque el desbloqueo vaya animado: su primer fotograma es la marca
                    // donde estaba (el bloqueo suelta la suya en ese mismo instante) y el último no pinta nada.
                    // Va por encima del bloqueo SOLO mientras este se está fundiendo (ya desbloqueado).
                    LaunchExit(from: geometry.from, cold: exit.cold) {
                        shell.apply(.exitFinished(id: exit.id))
                        #if DEBUG
                        PerfProbe.shared.mark("vueloFin")
                        #endif
                    }
                    .id(exit.id)
                    .transition(transition(of: .exit))
                    .zIndex(ShellState.zIndex(of: .exit))
                }
                if layers.contains(.cover) {
                    // De golpe, al ponerse y al quitarse: nunca se funde con el bloqueo ni deja un destello.
                    privacyCover
                        .transition(transition(of: .cover))
                        .zIndex(ShellState.zIndex(of: .cover))
                }
            }
            .environment(\.launchAnchor, launchAnchor)
            // Respaldo del arranque: pase lo que pase con su animación, a los 1,5 s Inicio está a la vista y se puede tocar.
            .task {
                try? await Task.sleep(for: .seconds(launchSafetySeconds))
                shell.apply(.safetyFired)
            }
            .task {
                #if DEBUG
                // Tirones 2 (`-MiBancoDemoNewDay`): la relectura de la vuelta empieza con el bloqueo puesto.
                model.demoReturnOnNewDay()
                #endif
                // Fluidez pro (punto 3): leer del Llavero fuera del hilo principal antes de consultar bancos o pintar vistas.
                await BankingCredentials.warmReadyFlag()
                // Arranque en frío (tarea 10): solo tras superar el bloqueo y en primer plano.
                await MainActor.run {
                    BankSync.refreshOnOpen(isUnlocked: !shell.showsLock)
                    #if DEBUG
                    if !DemoMode.isActive || !DemoMode.resetsNyxMemory {
                        NyxState.shared.reloadFromStore()
                    }
                    #else
                    NyxState.shared.reloadFromStore()
                    #endif
                    runNyxOnOpenIfReady()
                }
                await logos.prewarm(domains: [])
                await UpcomingCalendarCache.shared.warm(model: model, accountBook: accountBook)
                #if DEBUG
                if DemoMode.isActive {
                    if DemoMode.simulatesArrival {
                        try? await Task.sleep(for: .seconds(4))
                        // Lote final: durante el arranque no se pide el aviso dentro de la app; a cámara lenta el
                        // arranque dura más de 4 s, así que el pago de demo espera a que acabe (con el bloqueo puesto
                        // el arranque no se ve y llega igual, debajo del bloqueo).
                        // M-8: con tope (el arranque siempre acaba; el tope es por si una prueba lo deja colgado).
                        let limit = Date().addingTimeInterval(120)
                        while shell.showsLaunch, !Task.isCancelled, Date() < limit {
                            try? await Task.sleep(for: .milliseconds(200))
                        }
                        model.demoSimulateArrival()
                    }
                    return
                }
                #endif
                await AlertPoster.setup()
                briefing.prefetchOpeningIfNeeded(
                    state: model.state,
                    portfolio: portfolio.portfolioForBackup,
                    book: accountBook.book,
                    privateMode: preferences.privateMode
                )
                // Con el permiso ya pedido: resumen semanal, recordatorios de suscripciones y aviso matinal al día.
                await AlertScheduler.reschedule(for: model.state)
                LiveActivityController.installDidEndObserver()
                await MorningBriefingNotifier.reschedule(settings: model.state.alertSettings, shownToday: briefing.shownToday)
                await portfolio.refreshPrices(force: false)
            }
            .environment(logos)
            // El entorno de movimiento va DENTRO de `.environment(preferences)`: lee las preferencias.
            .motionEnvironment()
            #if DEBUG
            .motionGalleryOverlay()
            #endif
            .environment(preferences)
            .preferredColorScheme(.dark)
            .environment(\.locale, Locale(identifier: "es_ES"))
            // Conexión bancaria (tarea 9, SEC-11): solo `mibanco://cb` y solo si existe una conexión pendiente;
            // tocar la Isla Dinámica (`live-activity`) solo quita la Live Activity activa sin abrir ni revelar datos;
            // cualquier otra dirección o una vuelta sin intento pendiente se ignora de inmediato sin lanzar flujo ni error.
            .onOpenURL { url in
                if MovementActivityAttributes.isTapURL(url) {
                    Task { await LiveActivityController.endAll() }
                    return
                }
                guard isBankCallbackURL(url), BankConnector.shared.shouldHandleExternalCallback(url) else { return }
                Task { await BankConnector.shared.handle(url: url) }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.willTerminateNotification)) { _ in
                LiveActivityController.endAllOnTerminate()
            }
            // Bancos (tarea 10): una conexión cambió (conectar, renovar, desconectar).
            .onReceive(NotificationCenter.default.publisher(for: .bankLinkDidChange)) { note in
                let bank = (note.userInfo?["bank"] as? String).flatMap(BankID.init(rawValue:))
                let unlocked = !shell.showsLock
                Task { await BankSync.shared.linkDidChange(bank, isUnlocked: unlocked) }
            }
            .onChange(of: scenePhase) { previous, phase in
                // Tirones ronda 1 (I1): al salir de segundo plano el libro se empieza a releer ya, aparte, antes de Face ID.
                if previous == .background, phase == .inactive { model.sceneWillEnterForeground() }
                // Conexión bancaria (tarea 9): el conector decide con su propio estado; el bloqueo no interviene.
                BankConnector.shared.sceneDidChange(to: phase)
                // El bloqueo al ir a segundo plano, el corte del arranque fuera de primer plano y el vuelo de la marca
                // que esperaba a primer plano: lo decide `ShellState`.
                if let scene = shellScene(phase) { shell.apply(.scene(scene)) }
                #if DEBUG
                switch phase {
                case .active: LaunchProbe.shared.scene = "activa"
                case .background:
                    LaunchProbe.shared.scene = "fondo"
                    LaunchProbe.shared.backgrounds += 1
                default: LaunchProbe.shared.scene = "inactiva"
                }
                #endif
                switch phase {
                case .active:
                    model.sceneDidBecomeActive()
                    portfolio.reload()
                    accountBook.reload()
                    briefing.reloadPreferences()
                    briefing.prefetchOpeningIfNeeded(
                        state: model.state,
                        portfolio: portfolio.portfolioForBackup,
                        book: accountBook.book,
                        privateMode: preferences.privateMode
                    )
                    BankSync.refreshOnOpen(isUnlocked: !shell.showsLock) // tarea 10
                    runNyxOnOpenIfReady()
                    Task { await portfolio.refreshPrices(force: false) }
                    Task { await MorningBriefingNotifier.reschedule(settings: model.state.alertSettings, shownToday: briefing.shownToday) }
                    Task { await LiveActivityController.endNonTest() }
                    // SEC-06 (m-5): con el ojo ya cerrado, retira otra vez los avisos con cifras (la app pudo morir justo
                    // después de cerrarlo, antes de que la retirada se ejecutara). Es idempotente.
                    if PrivateModeTransitionEffects.removesDeliveredAlertsOnBecomingActive(eyeClosed: preferences.privateMode) {
                        #if DEBUG
                        let isDemo = DemoMode.isActive
                        #else
                        let isDemo = false
                        #endif
                        if !isDemo { Task { await AlertPoster.removeDeliveredSensitiveNotifications() } }
                    }
                case .background:
                    model.flushPendingWritesForBackground()
                    LiveActivityController.endNonTestOnBackground()
                    speaker.stop()
                    briefing.resetConversation()
                    BackgroundRefresh.schedule() // tarea 10
                    BankSync.ownerLeft() // Saldo 2 ronda 1: fuera la apertura apuntada
                    Task { await MorningBriefingNotifier.reschedule(settings: model.state.alertSettings, shownToday: briefing.shownToday) }
                default:
                    speaker.stop()
                    // Ronda 1 (C-1): el aviso de permiso que pidió Nyx no le hace olvidar la conversación.
                    if !NyxPermissionPrompt.explains(phase) {
                        briefing.resetConversation()
                    }
                }
            }
            // Avisos y voz al cambiar el ojo (SEC-06 y SEC-13):
            // - al pasar a modo privado (`false -> true`), la voz del resumen se para de inmediato y se retiran
            //   del Centro de Notificaciones los avisos ya entregados con cifras (`MOVEMENT` e `INSIGHT`);
            // - los avisos programados de antemano se reprograman con el texto que toca (sin cifras con el ojo cerrado).
            .onChange(of: preferences.privateMode) { wasHidden, isHidden in
                let effects = PrivateModeTransitionEffects.evaluate(wasHidden: wasHidden, isHidden: isHidden)
                if effects.stopBriefingSpeech {
                    speaker.stop()
                }
                #if DEBUG
                if DemoMode.isActive { return }
                #endif
                Task {
                    if effects.removeDeliveredSensitiveAlerts {
                        await AlertPoster.removeDeliveredSensitiveNotifications()
                    }
                    await AlertScheduler.reschedule(for: model.state)
                    let health = await NyxHealthProbe.current()
                    await NyxNotifier.scheduleExpiryReminder(expiresAt: health.appExpiresAt, hidden: isHidden)
                }
            }
            #if DEBUG
            .onChange(of: speaker.isSpeaking) { _, speaking in
                guard DemoMode.isActive, speaking, let seconds = DemoMode.closeEyeWhenSpeakingSeconds else { return }
                Task {
                    try? await Task.sleep(for: .seconds(seconds))
                    guard !Task.isCancelled, speaker.isSpeaking else { return }
                    preferences.privateMode = true
                }
            }
            #endif
            .onChange(of: lockEnabled) { _, enabled in
                // Cambiar el ajuste solo es posible con la app ya desbloqueada: no volver a pedir Face ID.
                let setting: (applies: Bool, relocks: Bool)
                #if DEBUG
                setting = Self.lockSetting(enabled: enabled, demoNoPasscodeDisabled: demoLockDisabled)
                #else
                setting = Self.lockSetting(enabled: enabled)
                #endif
                withAnimation(Theme.Motion.unlock) {
                    shell.apply(.lockSettingChanged(lockApplies: setting.applies, relocksOnBackground: setting.relocks))
                }
            }
            // Nyx fase 2, ronda 2 (I-1): como `hidesBrandSlot`, el fin del arranque y del fundido del bloqueo llega a Nyx
            // por un observable que solo lee la franja; al llegar, sale el aviso de Nyx pendiente si lo hay.
            .onChange(of: shell.showsLaunch || shell.lockFading, initial: true) { _, launching in
                NyxState.shared.shellSettled = !launching
                if !launching { NotificationCenter.default.post(name: .nyxDidDecide, object: nil) }
            }
            // C-4: los avisos con la app delante no salen como banner mientras el bloqueo está puesto.
            .onChange(of: shell.showsLock, initial: true) { _, isLocked in LockPresence.shared.showsLock = isLocked }
            .onChange(of: shell.showsLock) { _, isLocked in
                if isLocked {
                    speaker.stop()
                    briefing.resetConversation()
                    BankSync.ownerLeft()
                } else {
                    BankSync.isUnlockedNow = true
                    if scenePhase == .active { BankSync.refreshOnOpen(isUnlocked: true) }
                    runNyxOnOpenIfReady()
                }
            }
            .onChange(of: model.needsOnboarding) { _, needs in
                if !needs { runNyxOnOpenIfReady() }
            }
            // La marca de la barra de Inicio se esconde mientras vuela la del arranque (`LaunchAnchor.flying`, que ponen
            // y quitan las propias capas que vuelan). Respaldo: sin ninguna de esas capas, nunca se queda escondida.
            // Con solo fundidos, mientras el bloqueo se funde con su marca, la ranura de la barra no dibuja la suya (nunca
            // dos marcas): lo decide `ShellState.hidesBrandSlot` y lo lleva `LaunchAnchor`, que solo lee la ranura (antes
            // iba como entorno en la raíz de Inicio y su cambio la recorría entera).
            .onChange(of: shell.hidesBrandSlot, initial: true) { _, hidden in launchAnchor.slotHiddenByLock = hidden }
            .onChange(of: layers.contains(.launch) || layers.contains(.exit)) { _, flying in
                if !flying {
                    launchAnchor.flying = nil
                    launchAnchor.flyingToWelcome = false
                }
            }
            #if DEBUG
            .onChange(of: launchAnchor.flying) { _, flying in
                switch flying {
                case nil: LaunchProbe.shared.brandFlying = "-"
                case .mark: LaunchProbe.shared.brandFlying = "marca"
                case .markAndName: LaunchProbe.shared.brandFlying = "marcaYNombre"
                }
            }
            #endif
            // Inicio se monta por capas cuando sube el contador. El salto por `onChange` lo saca de la transacción animada
            // del desbloqueo (como siempre fue): las piezas de Inicio se ocultan de golpe y luego entran.
            .onChange(of: shell.revealToken) { _, token in
                homeRevealToken = token
                #if DEBUG
                LaunchProbe.shared.reveals = token
                #endif
            }
            // La marca echa a volar: de dónde sale y si hay a dónde ir son marcos en pantalla, que se leen aquí, en la
            // acción, nunca en `body`. Si no hay de dónde o a dónde, no vuela.
            .onChange(of: shell.exit) { _, exit in
                guard let exit else {
                    exitGeometry = nil
                    return
                }
                guard let from = flightOrigin(cold: exit.cold) else {
                    shell.apply(.exitFinished(id: exit.id))
                    return
                }
                exitGeometry = ExitGeometry(id: exit.id, from: from)
            }
        }

    /// Despierta el motor de Nyx en el momento `.open` solo cuando la app está activa, desbloqueada y fuera de la bienvenida.
    private func runNyxOnOpenIfReady() {
        guard !shell.showsLock, !model.needsOnboarding, coverScene == .active else { return }
        #if DEBUG
        if DemoMode.isActive, DemoMode.nyxScenario == nil { return }
        #endif
        Task {
            _ = await NyxEngine.shared.run(.open(appActive: true))
        }
    }

    /// SEC-08: desactiva el bloqueo a conciencia cuando el iPhone no tiene código ni Face ID.
    /// Actualiza el ajuste y prepara `ShellState` para aplicarlo en el `unlockSucceeded` inmediato que lanza `LockView`.
    private func disableLockConsciously() {
        #if DEBUG
        if DemoMode.isActive {
            demoLockDisabled = true
            let setting = Self.lockSetting(enabled: false, demoNoPasscodeDisabled: true)
            shell.apply(.lockSettingChanged(lockApplies: setting.applies, relocksOnBackground: setting.relocks))
            return
        }
        #endif
        lockEnabled = false
        let setting = Self.lockSetting(enabled: false)
        shell.apply(.lockSettingChanged(lockApplies: setting.applies, relocksOnBackground: setting.relocks))
    }

    /// El bloqueo solo escribe `false` aquí (la autenticación ha salido bien), dentro de su animación de salida. Bloquear
    /// lo decide `ShellState` al ir a segundo plano. En esa misma transacción se da por terminado el arranque: su capa
    /// nunca asoma entre el bloqueo e Inicio.
    private var unlockBinding: Binding<Bool> {
        Binding(get: { shell.locked }, set: { value in
            guard !value else { return }
            #if DEBUG
            simulateInactiveUnlockIfAsked()
            #endif
            shell.apply(.unlockSucceeded)
        })
    }

    /// De dónde saldría volando la marca: el sitio de la marca del bloqueo, si se conoce y hay a dónde ir (en frío, a
    /// donde estará la ranura de Inicio; después, solo si Inicio la tiene a la vista).
    private func flightOrigin(cold: Bool) -> CGRect? {
        // En la bienvenida (primera vez) no hay Inicio ni ranura: la marca no vuela a ninguna parte.
        guard !model.needsOnboarding else { return nil }
        guard let from = launchAnchor.lockMarkFrame, from.width > 0, cold || launchAnchor.brandFrame != nil else { return nil }
        return from
    }

    /// Lo pregunta el bloqueo en el instante de desbloquear: cómo se va. Lo decide `ShellState.lockExitOnUnlock`: en
    /// primer plano se funde y, si la marca echa a volar en ese instante, suelta la suya (para que no se vean dos);
    /// fuera de primer plano se quita de golpe, porque la tapa lo releva.
    private func lockLeave() -> LockLeave {
        // En segundo plano no se desbloquea (`ShellState` lo ignoraría): el bloqueo se queda como está.
        guard shell.acceptsUnlock else { return .refused }
        #if DEBUG
        // La prueba que simula «inactiva tras desbloquear»: para la carcasa la escena ya está inactiva en el desbloqueo
        // (`simulateInactiveUnlockIfAsked` se lo cuenta a `ShellState` justo antes de desbloquear).
        if DemoMode.isActive, DemoMode.unlockInactiveSeconds != nil, !simulatedInactive, shell.coldStart { return .covered }
        #endif
        switch shell.lockExitOnUnlock {
        case .covered:
            return .covered
        case .fades, nil:
            return .fades(handsMark: flightOrigin(cold: shell.coldStart) != nil)
        }
    }

    /// Lo avisa el bloqueo justo después de desbloquear: su fundido dura `seconds` (0 si se quitó de golpe). Cuando
    /// acaba, `ShellState` devuelve los toques a Inicio. El aviso de fin va SIEMPRE, se funda o no, para que Inicio no
    /// pueda quedarse sin toques.
    private func lockFadeStarted(_ seconds: Double, keepsItsMark: Bool) {
        // Una sola marca en cada fotograma, a todos los niveles: si el bloqueo se va con su marca dibujada, la ranura de
        // Inicio no se dibuja mientras se funde (lo decide `ShellState.hidesBrandSlot`, en esta misma actualización).
        shell.apply(.lockKeepsItsMark(keepsItsMark))
        #if DEBUG
        LaunchProbe.shared.lockFading = shell.lockFading
        // Para las pruebas: el bloqueo se funde dibujando su marca, nada la esconde en la ranura de Inicio (ni la marca
        // que vuela ni `hidesBrandSlot`) y la ranura está a la vista: dos marcas a medias durante el fundido.
        if shell.lockFading, LaunchProbe.shared.lockFadesWithItsMark, launchAnchor.flying == nil, !shell.hidesBrandSlot,
           launchAnchor.brandFrame != nil {
            LaunchProbe.shared.doubleMarks += 1
        }
        LaunchProbe.shared.slotHiddenByLock = shell.hidesBrandSlot
        #endif
        // El número de ESTE fundido: si entre medias hay un re-bloqueo y otro desbloqueo, este aviso ya no acaba el
        // fundido nuevo (lo acabará el suyo, que también se manda siempre).
        let fade = shell.fadeCount
        Task { @MainActor in
            if seconds > 0 { try? await Task.sleep(for: .seconds(seconds), tolerance: .milliseconds(20)) }
            shell.apply(.lockFadeFinished(id: fade))
            #if DEBUG
            PerfProbe.shared.mark("fundidoFin")
            LaunchProbe.shared.lockFading = shell.lockFading
            LaunchProbe.shared.slotHiddenByLock = shell.hidesBrandSlot
            if !shell.lockFading { LaunchProbe.shared.lockFadesWithItsMark = false }
            #endif
        }
    }

    #if DEBUG
    /// Solo demo: reproduce el orden de Face ID en el iPhone — la escena está inactiva al desbloquear y vuelve a activa
    /// un rato después — para grabarlo y probarlo (`-MiBancoDemoUnlockInactive <s>`). Solo en el desbloqueo en frío.
    private func simulateInactiveUnlockIfAsked() {
        guard DemoMode.isActive, let seconds = DemoMode.unlockInactiveSeconds, !simulatedInactive,
              shell.coldStart else { return }
        simulatedInactive = true
        shell.apply(.scene(.inactive))
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds), tolerance: .milliseconds(20))
            simulatedInactive = false
            shell.apply(.scene(.active))
        }
    }
    #endif

    /// El respaldo del arranque: 1,5 s. Solo al grabar (DEBUG) se estira igual que el arranque (cámara lenta y espera).
    private var launchSafetySeconds: Double {
        #if DEBUG
        return 1.5 * DemoMode.motionScale + DemoMode.launchHoldSeconds
        #else
        return 1.5
        #endif
    }

    /// La misma cara que el bloqueo (la marca en el mismo sitio y el nombre debajo), sin lema ni botón: al quitarse, la
    /// marca que vuela sale exactamente de donde estaba. Siempre es opaca. Mientras el arranque sin bloqueo sigue puesto
    /// debajo (solo puede pasar en los primeros instantes de abrir la app, si la escena aún no ha llegado a activa), es
    /// solo negro, como el propio arranque: así no asoma una marca quieta antes de las piezas.
    private var privacyCover: some View {
        let plain = shell.showsLaunch
        return LockFace(nameOpacity: plain ? 0 : 1, taglineOpacity: 0) {
            AppMark(size: 76).opacity(plain ? 0 : 1)
        } action: {
            // El hueco del botón del bloqueo, con su alto de verdad (crece con el tamaño del texto).
            UnlockLabel().hidden()
        }
        .background(Theme.canvas.ignoresSafeArea())
        .accessibilityHidden(true)
        .launchProbe("privacy-cover", value: "tapa")
    }
}

/// De dónde sale la marca que vuela en la salida `id` de `ShellState`.
private struct ExitGeometry {
    let id: Int
    let from: CGRect
}

/// No dibuja nada: cuenta a la carcasa si el movimiento de ahora es solo de fundidos (Sutil o Reducir movimiento, el
/// mismo `LaunchTimeline` que usan el bloqueo y el arranque), al aparecer y cada vez que cambia.
private struct MotionStyleReporter: View {
    let report: (Bool) -> Void
    @Environment(\.motion) private var motion

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onChange(of: LaunchTimeline(motion).style == .fade, initial: true) { _, fadesOnly in report(fadesOnly) }
    }
}
