import Foundation
import MiBancoCore
import QuartzCore
import UIKit

/// Fluidez pro (punto 8): medidor de fluidez en el iPhone real (120 Hz), accesible desde Ajustes › Diagnóstico.
/// Arranca SIEMPRE apagado en cada arranque en frío (nunca se guarda en disco ni en `UserDefaults`).
/// Con el interruptor apagado no existe ningún `CADisplayLink`, temporizador ni observador: coste cero.
/// Con el interruptor encendido el `CADisplayLink` permanece pausado en reposo y solo corre a 120 Hz durante la
/// ventana activa de 1,5 s de cada recorrido, evitando consumo ocioso y falsos tirones de ProMotion a 60 Hz.
/// Solo guarda en memoria nombres fijos de recorridos (`FluidityJourney`) y cifras de huecos entre fotogramas:
/// nunca importes, comercios, personas ni texto del dueño; nada de red, ni registros, ni escritura en disco.
@MainActor @Observable final class FluidityMonitor {
    static let shared = FluidityMonitor()

    /// Apagado por defecto y en cada arranque en frío.
    private(set) var isEnabled = false
    /// Última lectura numérica por recorrido fijo (solo en memoria).
    private(set) var readings: [FluidityJourney: FluidityReading] = [:]

    /// Duración de la ventana de medida por recorrido (caben el empuje, el vuelo de tarjeta y el asentado de lista).
    static let windowSeconds: Double = 1.5
    /// Descarta saltos imposibles (p. ej. al volver de una pausa del sistema) para no ensuciar la lectura.
    private static let maxValidGapMs: Double = 2_000

    @ObservationIgnored private var link: CADisplayLink?
    @ObservationIgnored private var lastFrame: CFTimeInterval?
    @ObservationIgnored private var activeJourney: FluidityJourney?
    @ObservationIgnored private var windowStart: CFTimeInterval?
    @ObservationIgnored private var gapsMs: [Double] = []
    @ObservationIgnored private var windowTask: Task<Void, Never>?
    @ObservationIgnored private var sceneObservers: [NSObjectProtocol] = []

    private init() {}

    /// Enciende o apaga el medidor. Al apagar, detiene en el acto el `CADisplayLink`, los observadores y cualquier ventana.
    func setEnabled(_ enabled: Bool) {
        guard enabled != isEnabled else { return }
        isEnabled = enabled
        if enabled {
            prepareLink()
            installSceneObservers()
            #if DEBUG
            FluidezProbe.shared.setFluidityLinkActive(true)
            #endif
        } else {
            stopEverything()
            #if DEBUG
            FluidezProbe.shared.setFluidityLinkActive(false)
            #endif
        }
    }

    /// Empieza a medir un recorrido fijo. Con el interruptor apagado no hace nada.
    func begin(_ journey: FluidityJourney) {
        guard isEnabled else { return }
        if activeJourney != nil, !gapsMs.isEmpty {
            finishActiveJourney()
        } else {
            windowTask?.cancel()
            windowTask = nil
        }
        if link == nil { prepareLink() }
        let now = CACurrentMediaTime()
        activeJourney = journey
        windowStart = now
        // Fijar `lastFrame = now` tras asegurar el enlace garantiza medir también el primer fotograma tras Face ID.
        lastFrame = now
        gapsMs = []
        link?.isPaused = false
        windowTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.windowSeconds))
            guard !Task.isCancelled else { return }
            self?.finishActiveJourney()
        }
    }

    /// Borra las lecturas en memoria sin apagar el interruptor.
    func clearReadings() {
        readings.removeAll()
    }

    private func prepareLink() {
        guard link == nil else { return }
        lastFrame = nil
        let target = FrameTarget { [weak self] link in self?.tick(link) }
        let displayLink = CADisplayLink(target: target, selector: #selector(FrameTarget.step(_:)))
        // 120 Hz fijos solo durante las ventanas activas de 1,5 s (en reposo `isPaused = true`): evita falsos tirones
        // cuando ProMotion bajaría a 60 Hz en el tramo quieto de la ventana.
        displayLink.preferredFrameRateRange = CAFrameRateRange(minimum: 120, maximum: 120, preferred: 120)
        displayLink.isPaused = true
        displayLink.add(to: .main, forMode: .common)
        link = displayLink
    }

    private func stopEverything() {
        windowTask?.cancel()
        windowTask = nil
        activeJourney = nil
        windowStart = nil
        gapsMs = []
        link?.invalidate()
        link = nil
        lastFrame = nil
        for token in sceneObservers {
            NotificationCenter.default.removeObserver(token)
        }
        sceneObservers.removeAll()
    }

    private func installSceneObservers() {
        guard sceneObservers.isEmpty else { return }
        let names: [Notification.Name] = [
            UIApplication.willResignActiveNotification,
            UIApplication.didEnterBackgroundNotification,
        ]
        for name in names {
            // `queue: .main` entrega síncronamente en el hilo principal antes de suspenderse: pausa el enlace en el acto.
            let token = NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.handleScenePause()
                }
            }
            sceneObservers.append(token)
        }
    }

    private func handleScenePause() {
        link?.isPaused = true
        lastFrame = nil
        windowTask?.cancel()
        windowTask = nil
        activeJourney = nil
        windowStart = nil
        gapsMs = []
    }

    private func tick(_ displayLink: CADisplayLink) {
        let now = displayLink.timestamp
        defer { lastFrame = now }
        guard activeJourney != nil, let start = windowStart, let previous = lastFrame else { return }
        let gapMs = (now - previous) * 1_000
        guard gapMs >= 0, gapMs <= Self.maxValidGapMs else { return }
        if now - start <= Self.windowSeconds + 0.1 {
            gapsMs.append(gapMs)
        }
    }

    private func finishActiveJourney() {
        windowTask?.cancel()
        windowTask = nil
        link?.isPaused = true
        guard let journey = activeJourney else { return }
        let elapsed = windowStart.map { max(0.05, CACurrentMediaTime() - $0) } ?? Self.windowSeconds
        let samples = gapsMs
        activeJourney = nil
        windowStart = nil
        lastFrame = nil
        gapsMs = []
        guard !samples.isEmpty else { return }
        readings[journey] = FluidityCalculator.summarize(
            gapsMs: samples,
            windowSeconds: elapsed,
            nominalMs: Self.nominalFrameMs()
        )
    }

    /// Presupuesto nominal del fotograma en la pantalla activa (8,333 ms a 120 Hz; 16,667 ms a 60 Hz).
    private static func nominalFrameMs() -> Double {
        let maxFPS = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first?
            .screen
            .maximumFramesPerSecond ?? 120
        return 1_000.0 / Double(max(60, maxFPS))
    }

    /// Destino del `CADisplayLink` (lo retiene el enlace hasta `invalidate`).
    private final class FrameTarget: NSObject {
        let onFrame: @MainActor (CADisplayLink) -> Void
        init(_ onFrame: @escaping @MainActor (CADisplayLink) -> Void) { self.onFrame = onFrame }
        @MainActor @objc func step(_ link: CADisplayLink) { onFrame(link) }
    }
}
