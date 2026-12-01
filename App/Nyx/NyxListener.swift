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
    /// `onEvent(texto, esFinal, huboError)` llega en el actor principal.
    func startRecognition(onEvent: @escaping @MainActor @Sendable (String?, Bool, Bool) -> Void) -> Bool
    /// Para el motor, quita la captura, cancela el reconocedor y desactiva la sesión de audio. Se puede llamar siempre.
    func stopRecognition()
}

/// Ronda 1 (C-1): Nyx está pidiendo un permiso del sistema. Su aviso pone la escena en `.inactive`; mientras dura, esa
/// `.inactive` no cierra la hoja de Nyx ni olvida la conversación. El bloqueo y el segundo plano siguen cerrándolo todo.
@MainActor
enum NyxPermissionPrompt {
    private(set) static var isAsking = false
    #if DEBUG
    /// Para las pruebas: cuántas veces la escena pasó a inactiva mientras Nyx pedía un permiso.
    static var inactiveWhileAsking = 0
    #endif

    static func begin() {
        isAsking = true
        #if DEBUG
        NyxDiag.shared.log("prompt.begin")
        #endif
    }
    static func end() {
        isAsking = false
        #if DEBUG
        NyxDiag.shared.log("prompt.end")
        #endif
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

    @ObservationIgnored private let backend: any NyxSpeechBackend
    @ObservationIgnored private var updateHandler: (@MainActor (String) -> Void)?
    @ObservationIgnored private var finishHandler: (@MainActor (String) -> Void)?
    /// Sube con cada `stop()` y cada arranque: un arranque que vuelve de una espera con otra generación no toca el audio.
    @ObservationIgnored private var generation = 0

    init(backend: (any NyxSpeechBackend)? = nil) {
        self.backend = backend ?? Self.makeBackend()
        permissionDenied = self.backend.microphonePermission == .denied || self.backend.speechPermission == .denied
    }

    /// true solo si este iPhone puede transcribir español sin red.
    static var isAvailable: Bool { makeBackend().isAvailable }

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
        guard backend.isAvailable else { return }

        // 1. Los permisos, como un paso propio y antes de tocar el audio.
        if backend.microphonePermission == .undetermined || backend.speechPermission == .undetermined {
            NyxPermissionPrompt.begin()
            var allowed = backend.microphonePermission == .granted
            if backend.microphonePermission == .undetermined {
                allowed = await backend.requestMicrophone()
                // Durante el aviso la escena está inactiva (no se mira `canListen`), pero si se cerró la hoja, se
                // bloqueó o la app se fue al segundo plano (`stop()` cambia la generación), no se pide nada más.
                guard permissionStepStillWanted(myGeneration) else { return }
            }
            if allowed && backend.speechPermission != .granted {
                if backend.speechPermission == .undetermined {
                    allowed = await backend.requestSpeech()
                    guard permissionStepStillWanted(myGeneration) else { return }
                } else {
                    allowed = false
                }
            }
            guard allowed else {
                NyxPermissionPrompt.end()
                permissionDenied = true
                announceDenied()
                return
            }
            permissionDenied = false
            // El aviso del sistema se acaba de ir: la escena vuelve a activa un instante después. Hasta entonces, una
            // inactiva sigue siendo la del aviso (no cierra la hoja); el segundo plano sí lo cierra todo.
            await waitUntilActive(canListen)
            NyxPermissionPrompt.end()
        } else if backend.microphonePermission == .denied || backend.speechPermission == .denied {
            permissionDenied = true
            announceDenied()
            return
        }
        permissionDenied = false

        // 2. Tras la espera: si se paró, se cerró la hoja, se bloqueó o la app no está activa, no se escucha.
        #if DEBUG
        NyxDiag.shared.log("listener.final gen=\(myGeneration == generation) canListen=\(canListen()) state=\(UIApplication.shared.applicationState.rawValue)")
        #endif
        guard myGeneration == generation, canListen(), UIApplication.shared.applicationState == .active else {
            backend.stopRecognition()
            return
        }

        updateHandler = onUpdate
        finishHandler = onFinish
        let started = backend.startRecognition { [weak self] text, isFinal, hadError in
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
        }
        guard started else {
            stop()
            return
        }
        isListening = true
    }

    /// Tras cada aviso de permiso: sigue solo si nadie llamó a `stop()` y la app no está en segundo plano. Si no, cierra el
    /// paso del permiso y deja el audio parado (nunca se activó: el motor solo arranca después).
    private func permissionStepStillWanted(_ myGeneration: Int) -> Bool {
        #if DEBUG
        NyxDiag.shared.log("listener.afterPrompt gen=\(myGeneration == generation) state=\(UIApplication.shared.applicationState.rawValue)")
        #endif
        guard myGeneration == generation, UIApplication.shared.applicationState != .background else {
            NyxPermissionPrompt.end()
            backend.stopRecognition()
            return false
        }
        return true
    }

    /// Espera (como mucho 3 s) a que la app vuelva a estar activa tras el aviso del permiso y la hoja lo vea.
    private func waitUntilActive(_ canListen: @MainActor () -> Bool) async {
        for _ in 0..<30 {
            if UIApplication.shared.applicationState == .active && canListen() { return }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    private func announceDenied() {
        AccessibilityNotification.Announcement(Self.deniedExplanation).post()
    }

    /// Ronda 1 (I-1 de la revisión B): qué pasa y cómo arreglarlo, en palabras sencillas.
    static let deniedExplanation =
        "No puedo oírte: falta el permiso del micrófono o del reconocimiento de voz. Actívalos en Ajustes del iPhone, "
        + "en Apps, Onyx. Mientras tanto, puedes escribirme."
}

/// El sistema de verdad: AVAudioEngine con `SFSpeechRecognizer` en el dispositivo (`requiresOnDeviceRecognition`).
@MainActor
final class SystemSpeechBackend: NyxSpeechBackend {
    private static let spanishLocale = Locale(identifier: "es-ES")
    private lazy var audioEngine = AVAudioEngine()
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

    func startRecognition(onEvent: @escaping @MainActor @Sendable (String?, Bool, Bool) -> Void) -> Bool {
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

        let inputNode = audioEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        Self.installAudioTap(on: inputNode, format: format, requestBox: SpeechRequestBox(request))
        tapInstalled = true

        audioEngine.prepare()
        do {
            try audioEngine.start()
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
        if audioEngine.isRunning {
            audioEngine.stop()
        }
        if tapInstalled {
            audioEngine.inputNode.removeTap(onBus: 0)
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

    private nonisolated static func installAudioTap(
        on inputNode: AVAudioInputNode,
        format: AVAudioFormat,
        requestBox: SpeechRequestBox
    ) {
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            requestBox.append(buffer)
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

    var microphonePermission: NyxSpeechPermission {
        if DemoMode.nyxMicDenied { return .denied }
        if DemoMode.nyxMicFakePrompt { return Self.fakeGranted ? .granted : .undetermined }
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
            Self.fakeGranted = true
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(400))
                NyxDemoScene.shared.simulate(.active)
            }
            return true
        }
        guard DemoMode.nyxMicRealPrompt else { return !DemoMode.nyxMicDenied }
        return await AVAudioApplication.requestRecordPermission()
    }

    func requestSpeech() async -> Bool { true }

    func startRecognition(onEvent: @escaping @MainActor @Sendable (String?, Bool, Bool) -> Void) -> Bool { true }

    func stopRecognition() {}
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

#if DEBUG
/// DIAGNÓSTICO TEMPORAL (ronda 1, prueba del permiso real): orden de los sucesos de escena, bloqueo, hoja y permiso.
/// Se quita en cuanto se sepa la causa. Nada de datos: solo nombres de sucesos.
@MainActor @Observable
final class NyxDiag {
    static let shared = NyxDiag()
    private(set) var events: [String] = []
    func log(_ event: String) {
        events.append(event)
        if events.count > 60 { events.removeFirst(events.count - 60) }
    }
}

struct NyxDiagProbeView: View {
    var body: some View {
        Color.clear
            .frame(width: 1, height: 1)
            .accessibilityElement()
            .accessibilityIdentifier("nyx-diag")
            .accessibilityValue(NyxDiag.shared.events.joined(separator: " | "))
            .allowsHitTesting(false)
    }
}
#endif
