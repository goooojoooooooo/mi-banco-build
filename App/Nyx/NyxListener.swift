import AVFoundation
import Foundation
import Observation
import Speech
import SwiftUI
import UIKit

/// Permiso del sistema para hablarle a Nyx (micrófono o reconocimiento de voz).
enum NyxSpeechPermission: Sendable {
    case granted, denied, undetermined
}

/// Lo que el oyente necesita del sistema: permisos, y el audio con el reconocedor en el dispositivo (ronda 1, C-1).
/// Detrás de un protocolo para que DEBUG pueda simular el camino del permiso sin un iPhone de verdad.
@MainActor
protocol NyxSpeechBackend: AnyObject {
    /// true solo si este iPhone puede transcribir español sin red.
    var isAvailable: Bool { get }
    var microphonePermission: NyxSpeechPermission { get }
    var speechPermission: NyxSpeechPermission { get }
    func requestMicrophone() async -> Bool
    func requestSpeech() async -> Bool
    /// Arranca la sesión de audio, el motor y el reconocedor en el dispositivo; false si no pudo (ya lo deja todo parado).
    /// `onEvent(texto, esFinal, huboError)` llega en el actor principal. `onLevel` (animaciones, ronda «vídeos») recibe
    /// el nivel 0…1 de la voz, calculado de los búferes que ya recibe la captura, desde el hilo de captura y como mucho
    /// 30 veces por segundo.
    func startRecognition(
        onEvent: @escaping @MainActor @Sendable (String?, Bool, Bool) -> Void,
        onLevel: @escaping @Sendable (Float) -> Void
    ) -> Bool
    /// Para el motor, quita la captura, cancela el reconocedor y desactiva la sesión de audio. Se puede llamar siempre.
    func stopRecognition()
}

/// Ronda 1 (C-1): Nyx está pidiendo un permiso del sistema. Su aviso pone la escena en `.inactive`; mientras dura, esa
/// `.inactive` no cierra la hoja de Nyx ni olvida la conversación. El bloqueo y el segundo plano siguen cerrándolo todo.
/// Ronda 2 (R-1): la ventana no se cierra con la respuesta. El aviso de SpringBoard se desmonta DESPUÉS y puede dar una
/// inactiva tardía (en el simulador de CI llega tras la respuesta y tras la vuelta a activa): durante `grace` segundos
/// desde la respuesta, y desde cada `.active` que ve `RootView` mientras dura, una `.inactive` sigue siendo la del aviso.
/// 1 s: el parpadeo del aviso llega en unas décimas; más largo solo alargaría el rato en que una inactiva de verdad
/// (Centro de control) no para la escucha, y eso nunca afecta al bloqueo ni al segundo plano, que cierran siempre.
/// Ronda 2 (m-D): una petición por arranque (`begin` da su ficha), no un booleano: un arranque viejo que termina no
/// cierra la ventana de otro que sigue preguntando.
@MainActor
enum NyxPermissionPrompt {
    private static var asking: Set<Int> = []
    private static var nextToken = 0
    private static var graceUntil: Date?
    static let grace: TimeInterval = 1.0
    /// Ronda 3 (N-2): tras una inactiva explicada sin petición en marcha, cuánto se espera a que vuelva la activa antes
    /// de parar la escucha. Igual que la gracia: el parpadeo del aviso (inactiva y activa 250 ms después) cabe de sobra.
    static let inactiveListenCheckDelay: TimeInterval = grace
    /// Ronda 3 (N-2): la última fase de escena que contó `RootView` (de verdad o, en la demo, la simulada).
    private(set) static var lastPhase: ScenePhase = .active
    #if DEBUG
    /// Para las pruebas: cuántas veces la escena pasó a inactiva mientras Nyx pedía un permiso.
    static var inactiveWhileAsking = 0
    #endif

    /// Hay una petición en marcha o una respuesta reciente.
    /// Hay un aviso de permiso delante ahora mismo (no solo la gracia tras la respuesta).
    static var hasPendingRequest: Bool { !asking.isEmpty }

    static var isAsking: Bool {
        !asking.isEmpty || (graceUntil.map { Date() < $0 } ?? false)
    }

    /// Empieza una petición; la ficha se devuelve a `end`.
    static func begin() -> Int {
        nextToken += 1
        asking.insert(nextToken)
        return nextToken
    }

    /// La petición `token` tiene respuesta: empieza la gracia (si la petición seguía viva).
    static func end(_ token: Int) {
        guard asking.remove(token) != nil else { return }
        graceUntil = Date().addingTimeInterval(grace)
    }

    /// `RootView` cuenta cada fase de escena: una `.active` durante la gracia la alarga (activa estable), y el segundo
    /// plano la corta en seco junto con toda petición en marcha.
    static func sceneChanged(_ phase: ScenePhase) {
        lastPhase = phase
        switch phase {
        case .background:
            asking.removeAll()
            graceUntil = nil
        case .active:
            if let until = graceUntil, Date() < until { graceUntil = Date().addingTimeInterval(grace) }
        default:
            break
        }
    }

    /// true si esta fase de escena viene del aviso de permiso que pidió Nyx (solo `.inactive`, nunca `.background`).
    static func explains(_ phase: ScenePhase) -> Bool {
        isAsking && phase == .inactive
    }

    #if DEBUG
    static func noteInactive(_ phase: ScenePhase) {
        if explains(phase) { inactiveWhileAsking += 1 }
    }
    #endif
}

/// Transcripción de voz en español estrictamente en el iPhone para «Pregúntame algo…» (diseño §6.9).
/// Nunca envía audio a la red (`requiresOnDeviceRecognition = true`), nunca guarda audio en disco y desaparece si el
/// dispositivo no admite transcripción local (`isAvailable == false`).
/// Ronda 1 (C-1): los permisos se piden ANTES de escuchar, como un paso propio; tras cada espera se comprueba que la hoja
/// sigue abierta, la app activa y desbloqueada, y si no, se sale parándolo todo (motor y sesión de audio).
@MainActor @Observable
final class NyxListener {
    private(set) var isListening = false
    private(set) var transcript = ""
    /// El micrófono o el reconocimiento de voz están denegados: el botón lo enseña y la hoja explica cómo activarlos.
    private(set) var permissionDenied = false
    /// Ronda 2 (m-E): tras «Permitir» la escucha no pudo empezar; la hoja pide volver a tocar el micrófono.
    private(set) var needsRetry = false

    @ObservationIgnored private let backend: any NyxSpeechBackend
    @ObservationIgnored private var updateHandler: (@MainActor (String) -> Void)?
    @ObservationIgnored private var finishHandler: (@MainActor (String) -> Void)?
    /// Sube con cada `stop()` y cada arranque: un arranque que vuelve de una espera con otra generación no toca el audio.
    @ObservationIgnored private var generation = 0
    /// Animaciones (ronda «vídeos»): el nivel de la voz mientras se escucha. Lo lee SOLO la onda de barras (la hoja pasa
    /// la referencia sin leer el nivel). Solo se alimenta entre el arranque de la escucha y su parada, y `stop()` (por
    /// donde pasan todas las paradas) lo pone a cero.
    let voiceLevel = NyxVoiceLevel()

    init(backend: (any NyxSpeechBackend)? = nil) {
        self.backend = backend ?? Self.makeBackend()
        permissionDenied = self.backend.microphonePermission == .denied || self.backend.speechPermission == .denied
    }

    /// Cacheado una vez por proceso (Animaciones M-2): evita instanciar `SFSpeechRecognizer` en cada `body` en Release.
    private static let cachedSystemAvailable: Bool = SystemSpeechBackend().isAvailable

    /// true solo si este iPhone puede transcribir español sin red.
    static var isAvailable: Bool {
        #if DEBUG
        if DemoMode.isActive { return DemoSpeechBackend().isAvailable }
        #endif
        return cachedSystemAvailable
    }

    private static func makeBackend() -> any NyxSpeechBackend {
        #if DEBUG
        if DemoMode.isActive { return DemoSpeechBackend() }
        #endif
        return SystemSpeechBackend()
    }

    /// `canListen`: la hoja sigue abierta, la app activa y desbloqueada (se pregunta tras cada espera).
    func toggle(
        canListen: @escaping @MainActor () -> Bool,
        onUpdate: @escaping @MainActor (String) -> Void,
        onFinish: @escaping @MainActor (String) -> Void
    ) {
        if isListening {
            finishAndDeliver()
            return
        }
        Task { @MainActor [weak self] in
            await self?.start(canListen: canListen, onUpdate: onUpdate, onFinish: onFinish)
        }
    }

    func stop() {
        generation += 1
        updateHandler = nil
        finishHandler = nil
        backend.stopRecognition()
        isListening = false
        voiceLevel.reset()
    }

    private func finishAndDeliver() {
        let finalText = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        let handler = finishHandler
        stop()
        if !finalText.isEmpty {
            handler?(finalText)
        }
    }

    /// Ronda 1 (m-2): si el reconocedor falla, lo oído se queda en el campo (ya lo puso `onUpdate`) y NO se envía.
    private func finishAfterError() {
        stop()
    }

    private func start(
        canListen: @escaping @MainActor () -> Bool,
        onUpdate: @escaping @MainActor (String) -> Void,
        onFinish: @escaping @MainActor (String) -> Void
    ) async {
        generation += 1
        let myGeneration = generation
        transcript = ""
        needsRetry = false
        guard backend.isAvailable else { return }

        // 1. Los permisos, como un paso propio y antes de tocar el audio.
        if backend.microphonePermission == .undetermined || backend.speechPermission == .undetermined {
            let token = NyxPermissionPrompt.begin()
            var allowed = backend.microphonePermission == .granted
            if backend.microphonePermission == .undetermined {
                allowed = await backend.requestMicrophone()
                // Durante el aviso la escena está inactiva (no se mira `canListen`), pero si se cerró la hoja, se
                // bloqueó o la app se fue al segundo plano (`stop()` cambia la generación), no se pide nada más.
                guard permissionStepStillWanted(myGeneration, token: token) else { return }
            }
            if allowed && backend.speechPermission != .granted {
                if backend.speechPermission == .undetermined {
                    allowed = await backend.requestSpeech()
                    guard permissionStepStillWanted(myGeneration, token: token) else { return }
                } else {
                    allowed = false
                }
            }
            guard allowed else {
                NyxPermissionPrompt.end(token)
                permissionDenied = true
                announceDenied()
                return
            }
            permissionDenied = false
            // El aviso del sistema se acaba de ir: la escena vuelve a activa un instante después. Hasta entonces, una
            // inactiva sigue siendo la del aviso (no cierra la hoja); el segundo plano sí lo cierra todo.
            let cameBack = await waitUntilActive(canListen)
            NyxPermissionPrompt.end(token)
            // Ronda 2 (m-E): aceptado, pero la escena no volvió a activa en 3 s: se dice, en vez de quedarse callado.
            if !cameBack && myGeneration == generation {
                needsRetry = true
                AccessibilityNotification.Announcement(Self.retryExplanation).post()
                return
            }
        } else if backend.microphonePermission == .denied || backend.speechPermission == .denied {
            permissionDenied = true
            announceDenied()
            return
        }
        permissionDenied = false

        // 2. Tras la espera: si se paró, se cerró la hoja, se bloqueó o la app no está activa, no se escucha.
        guard myGeneration == generation, canListen(), Self.appIsActive else {
            backend.stopRecognition()
            return
        }

        updateHandler = onUpdate
        finishHandler = onFinish
        let started = backend.startRecognition(onEvent: { [weak self] text, isFinal, hadError in
            guard let self, self.isListening, myGeneration == self.generation else { return }
            if let text {
                self.transcript = text
                self.updateHandler?(text)
            }
            if hadError {
                self.finishAfterError()
            } else if isFinal {
                self.finishAndDeliver()
            }
        }, onLevel: { [weak self] value in
            // Del hilo de captura al actor principal. Un nivel que llega tras una parada (otra generación) no se publica:
            // el nivel se queda en el cero que dejó `stop()`.
            Task { @MainActor [weak self] in
                guard let self, self.isListening, myGeneration == self.generation else { return }
                self.voiceLevel.publish(value)
            }
        })
        guard started else {
            stop()
            return
        }
        isListening = true
    }

    /// Tras cada aviso de permiso: sigue solo si nadie llamó a `stop()` y la app no está en segundo plano. Si no, cierra el
    /// paso del permiso y deja el audio parado (nunca se activó: el motor solo arranca después).
    private func permissionStepStillWanted(_ myGeneration: Int, token: Int) -> Bool {
        guard myGeneration == generation, UIApplication.shared.applicationState != .background else {
            NyxPermissionPrompt.end(token)
            backend.stopRecognition()
            return false
        }
        return true
    }

    /// Espera (como mucho 3 s) a que la app vuelva a estar activa tras el aviso del permiso y la hoja lo vea.
    private func waitUntilActive(_ canListen: @MainActor () -> Bool) async -> Bool {
        for _ in 0..<30 {
            if Self.appIsActive && canListen() { return true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return Self.appIsActive && canListen()
    }

    /// La app está activa de verdad (UIKit). En la demo del aviso simulado, también la escena simulada (el simulador no
    /// pone la app en inactiva con el aviso: así la prueba recorre el mismo camino que el iPhone).
    private static var appIsActive: Bool {
        #if DEBUG
        if DemoMode.nyxMicFakePrompt, NyxDemoScene.shared.phase != .active { return false }
        #endif
        return UIApplication.shared.applicationState == .active
    }

    private func announceDenied() {
        AccessibilityNotification.Announcement(Self.deniedExplanation).post()
    }

    /// Ronda 2 (m-E): el permiso está, pero la escucha no llegó a empezar (la app no volvió a primer plano a tiempo).
    static let retryExplanation = "Ya tengo permiso para oírte. Toca otra vez el micrófono para hablarme."

    /// Ronda 1 (I-1 de la revisión B): qué pasa y cómo arreglarlo, en palabras sencillas.
    static let deniedExplanation =
        "No puedo oírte: falta el permiso del micrófono o del reconocimiento de voz. Actívalos en Ajustes del iPhone, "
        + "en Apps, Onyx. Mientras tanto, puedes escribirme."
}

/// El sistema de verdad: AVAudioEngine con `SFSpeechRecognizer` en el dispositivo (`requiresOnDeviceRecognition`).
@MainActor
final class SystemSpeechBackend: NyxSpeechBackend {
    private static let spanishLocale = Locale(identifier: "es-ES")
    private var audioEngine: AVAudioEngine?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var tapInstalled = false
    private var sessionActive = false

    var isAvailable: Bool {
        guard let recognizer = SFSpeechRecognizer(locale: Self.spanishLocale) else { return false }
        return recognizer.supportsOnDeviceRecognition
    }

    var microphonePermission: NyxSpeechPermission {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: .granted
        case .denied: .denied
        default: .undetermined
        }
    }

    var speechPermission: NyxSpeechPermission {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: .granted
        case .notDetermined: .undetermined
        default: .denied
        }
    }

    func requestMicrophone() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }

    func requestSpeech() async -> Bool {
        await Self.requestSpeechAuthorization() == .authorized
    }

    func startRecognition(
        onEvent: @escaping @MainActor @Sendable (String?, Bool, Bool) -> Void,
        onLevel: @escaping @Sendable (Float) -> Void
    ) -> Bool {
        guard let recognizer = SFSpeechRecognizer(locale: Self.spanishLocale), recognizer.supportsOnDeviceRecognition else {
            return false
        }
        stopRecognition()
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.record, mode: .measurement, options: [.duckOthers])
            try session.setActive(true, options: [.notifyOthersOnDeactivation])
            sessionActive = true
        } catch {
            stopRecognition()
            return false
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        recognitionRequest = request

        let engine = AVAudioEngine()
        audioEngine = engine
        let inputNode = engine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        // Una ruta de audio inactiva o cambiada (AirPods, CarPlay, llamada) puede dar 0 Hz / 0 canales y disparar NSException.
        guard format.sampleRate > 0, format.channelCount > 0 else {
            stopRecognition()
            return false
        }
        Self.installAudioTap(on: inputNode, format: format, requestBox: SpeechRequestBox(request),
                             levelTap: VoiceLevelTap(onLevel: onLevel))
        tapInstalled = true

        engine.prepare()
        do {
            try engine.start()
        } catch {
            stopRecognition()
            return false
        }
        recognitionTask = Self.startRecognitionTask(recognizer: recognizer, request: request) { text, isFinal, hadError in
            Task { @MainActor in onEvent(text, isFinal, hadError) }
        }
        return true
    }

    func stopRecognition() {
        if let engine = audioEngine {
            if engine.isRunning {
                engine.stop()
            }
            if tapInstalled {
                engine.inputNode.removeTap(onBus: 0)
                tapInstalled = false
            }
            engine.reset()
            audioEngine = nil
        } else {
            tapInstalled = false
        }
        recognitionRequest?.endAudio()
        recognitionRequest = nil
        recognitionTask?.cancel()
        recognitionTask = nil
        if sessionActive {
            try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
            sessionActive = false
        }
    }

    /// El único toque de la captura: cada búfer va al reconocedor y, de paso, al medidor del nivel de la voz (solo su
    /// RMS: ninguna muestra se guarda ni sale de aquí).
    private nonisolated static func installAudioTap(
        on inputNode: AVAudioInputNode,
        format: AVAudioFormat,
        requestBox: SpeechRequestBox,
        levelTap: VoiceLevelTap
    ) {
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            requestBox.append(buffer)
            if let channels = buffer.floatChannelData, buffer.format.channelCount > 0, buffer.frameLength > 0 {
                let samples = UnsafeBufferPointer(start: channels[0], count: Int(buffer.frameLength))
                levelTap.feed(samples, at: ProcessInfo.processInfo.systemUptime)
            }
        }
    }

    private nonisolated static func startRecognitionTask(
        recognizer: SFSpeechRecognizer,
        request: SFSpeechAudioBufferRecognitionRequest,
        onEvent: @escaping @Sendable (String?, Bool, Bool) -> Void
    ) -> SFSpeechRecognitionTask {
        recognizer.recognitionTask(with: request) { result, error in
            onEvent(result?.bestTranscription.formattedString, result?.isFinal ?? false, error != nil)
        }
    }

    private nonisolated static func requestSpeechAuthorization() async -> SFSpeechRecognizerAuthorizationStatus {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
    }
}

#if DEBUG
/// Solo demo: transcripción simulada. `-MiBancoDemoNyxNoSpeech` la quita, `-MiBancoDemoNyxMicDenied` deniega el
/// micrófono y `-MiBancoDemoNyxMicPrompt` usa el permiso de micrófono REAL del sistema (su aviso pone la escena en
/// inactiva, como en el iPhone); el reconocedor nunca toca el audio.
@MainActor
final class DemoSpeechBackend: NyxSpeechBackend {
    var isAvailable: Bool { !DemoMode.nyxSpeechUnavailable }

    private static var fakeGranted = false
    private static var fakeDenied = false

    var microphonePermission: NyxSpeechPermission {
        if DemoMode.nyxMicDenied { return .denied }
        if DemoMode.nyxMicFakePrompt { return Self.fakeGranted ? .granted : (Self.fakeDenied ? .denied : .undetermined) }
        guard DemoMode.nyxMicRealPrompt else { return .granted }
        switch AVAudioApplication.shared.recordPermission {
        case .granted: return .granted
        case .denied: return .denied
        default: return .undetermined
        }
    }

    var speechPermission: NyxSpeechPermission { .granted }

    func requestMicrophone() async -> Bool {
        if DemoMode.nyxMicFakePrompt {
            // Lo que hace el aviso del sistema en el iPhone: inactiva mientras está delante; al aceptar, el permiso
            // llega un instante ANTES de que la escena vuelva a activa.
            NyxDemoScene.shared.simulate(.inactive)
            try? await Task.sleep(for: .seconds(1.2))
            let granted = !DemoMode.nyxMicFakeDeny
            Self.fakeGranted = granted
            Self.fakeDenied = !granted
            if DemoMode.nyxMicNoActive { return granted }
            if DemoMode.nyxMicUserInactive {
                // Ronda 3 (N-2): vuelve a activa, Nyx escucha, y medio segundo después (dentro de la gracia) el dueño abre
                // el Centro de control y se queda ahí: inactiva sin activa detrás.
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(100))
                    NyxDemoScene.shared.simulate(.active)
                    try? await Task.sleep(for: .milliseconds(500))
                    NyxDemoScene.shared.simulate(.inactive)
                }
                return granted
            }
            if DemoMode.nyxMicLateInactive {
                // Ronda 2 (R-1): la respuesta llega, la escena vuelve a activa enseguida y DESPUÉS parpadea a inactiva
                // (SpringBoard desmonta el aviso), como en el simulador de CI.
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(100))
                    NyxDemoScene.shared.simulate(.active)
                    try? await Task.sleep(for: .milliseconds(350))
                    NyxDemoScene.shared.simulate(.inactive)
                    try? await Task.sleep(for: .milliseconds(250))
                    NyxDemoScene.shared.simulate(.active)
                }
                return granted
            }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(400))
                NyxDemoScene.shared.simulate(.active)
            }
            return granted
        }
        guard DemoMode.nyxMicRealPrompt else { return !DemoMode.nyxMicDenied }
        return await AVAudioApplication.requestRecordPermission()
    }

    func requestSpeech() async -> Bool { true }

    /// Animaciones (`-MiBancoDemoNyxVoiceLevel`): una voz simulada (2 s de silencio y luego habla) pasa por el mismo
    /// medidor que la de verdad, un búfer cada 21 ms, hasta que se para la escucha.
    private var demoVoice: Task<Void, Never>?

    func startRecognition(
        onEvent: @escaping @MainActor @Sendable (String?, Bool, Bool) -> Void,
        onLevel: @escaping @Sendable (Float) -> Void
    ) -> Bool {
        demoVoice?.cancel()
        demoVoice = nil
        if DemoMode.nyxDemoVoiceLevel {
            let tap = VoiceLevelTap(onLevel: onLevel)
            demoVoice = Task.detached {
                var samples = [Float](repeating: 0, count: 1024)
                let start = ProcessInfo.processInfo.systemUptime
                while !Task.isCancelled {
                    let now = ProcessInfo.processInfo.systemUptime
                    let elapsed = now - start
                    // Callado los dos primeros segundos; después, sílabas: amplitud que sube y baja cada 0,25 s.
                    let amplitude: Float = elapsed < 2 ? 0 : (Int(elapsed * 4) % 2 == 0 ? 0.3 : 0.08)
                    for i in samples.indices { samples[i] = i % 2 == 0 ? amplitude : -amplitude }
                    samples.withUnsafeBufferPointer { tap.feed($0, at: now) }
                    try? await Task.sleep(for: .milliseconds(21))
                }
            }
        }
        return true
    }

    func stopRecognition() {
        demoVoice?.cancel()
        demoVoice = nil
    }
}
#endif

#if DEBUG
/// Solo demo: una fase de escena simulada (el simulador no pasa a inactiva con el aviso del permiso). `RootView` y la
/// hoja de Nyx la tratan exactamente como la de verdad.
@MainActor @Observable
final class NyxDemoScene {
    static let shared = NyxDemoScene()
    private(set) var phase: ScenePhase = .active
    private(set) var tick = 0

    func simulate(_ newPhase: ScenePhase) {
        phase = newPhase
        tick += 1
    }
}
#endif

/// Caja `Sendable` mínima para reenviar búferes de audio desde el hilo de captura al reconocedor en dispositivo.
private final class SpeechRequestBox: @unchecked Sendable {
    private weak var request: SFSpeechAudioBufferRecognitionRequest?

    init(_ request: SFSpeechAudioBufferRecognitionRequest) {
        self.request = request
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        request?.append(buffer)
    }
}
