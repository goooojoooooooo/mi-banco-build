#if DEBUG
import Foundation
import QuartzCore
import SwiftUI
import os
import MiBancoCore

// Tirones: banderas y sondas para medir, sin el iPhone, los fotogramas perdidos al abrir Inicio. Solo DEBUG.
extension DemoMode {
    /// `-MiBancoDemoBigLedger` (solo con `-MiBancoDemo`): la demo trae el libro grande (`BigLedgerFixture`: 1.500+
    /// movimientos en 8 meses entre los tres bancos, remunerada e inversiones) en vez del pequeño de las capturas.
    static var usesBigLedger: Bool { isActive && arguments.contains("-MiBancoDemoBigLedger") }

    /// `-MiBancoDemoPerfProbe`: Inicio publica la sonda de tirones (`perf-probe`): reconstrucciones de la instantánea,
    /// su tiempo en el hilo principal y el peor hueco entre fotogramas tras desbloquear.
    static var exposesPerfProbe: Bool { isActive && arguments.contains("-MiBancoDemoPerfProbe") }

    /// `-MiBancoDemoOpenSync`: al desbloquear, la demo hace lo que hace la app de verdad al volver a primer plano con
    /// bancos conectados: relee el libro del almacén (en la demo, una copia en JSON en memoria) y, mientras Inicio se
    /// monta, llegan dos consultas a bancos que cambian el libro (la hora de la última consulta) y lo avisan con
    /// `ledgerDidSyncFromBank`, a los 0,3 s y a los 0,9 s.
    static var simulatesOpenSync: Bool { isActive && arguments.contains("-MiBancoDemoOpenSync") }

    /// `-MiBancoDemoRaceArrival` (con `-MiBancoDemoOpenSync`): a los 2,6 s del desbloqueo termina una consulta a un banco
    /// (relectura aparte del almacén, que aún no tiene el pago) y 50 ms después llega un pago de Cartera (ronda 1, C1). La
    /// sonda dice al cerrar si el pago está en el libro, en la lista y con «Te quedan» (`llegada=libro,lista,teQuedan`).
    static var racesArrival: Bool { isActive && arguments.contains("-MiBancoDemoRaceArrival") }
}

/// Solo DEBUG (`-MiBancoDemoPerfProbe`): lo que cuesta abrir Inicio. Cuenta las reconstrucciones de la instantánea (y
/// cuánto ocupan el hilo principal) y, con un `CADisplayLink`, el hueco entre fotogramas desde el desbloqueo. Lo apunta
/// todo sin publicarlo (nada se redibuja por medir) y publica el resumen UNA vez, al cerrar la ventana de medida.
@MainActor @Observable final class PerfProbe {
    static let shared = PerfProbe()

    /// «listo=0» hasta que se cierra la ventana; después, el resumen (ver `publish`).
    private(set) var summary = "listo=0"

    /// Segundos que se mide tras el desbloqueo (el montaje de Inicio dura 1,4 s; las consultas llegan hasta los 0,9 s).
    static let window: Double = 3

    @ObservationIgnored private var revealAt: CFTimeInterval?
    @ObservationIgnored private var link: CADisplayLink?
    @ObservationIgnored private var lastFrame: CFTimeInterval?
    @ObservationIgnored private var gaps: [Double] = []
    /// Dónde cae cada hueco: milisegundos desde el desbloqueo hasta el fotograma que lo cierra.
    @ObservationIgnored private var gapEnds: [Double] = []
    /// Seguridad pro, ronda 2: cada hueco en tiempo absoluto (fotograma anterior, fotograma que lo cierra) y los tramos en
    /// que el hilo principal de la app estuvo trabajando (de despertar el bucle a volver a dormir, incluida la confirmación
    /// de Core Animation). Sirve para saber si en el peor hueco trabajaba la app o no.
    @ObservationIgnored private var gapSpans: [(from: CFTimeInterval, to: CFTimeInterval)] = []
    @ObservationIgnored private var busy: [(from: CFTimeInterval, to: CFTimeInterval)] = []
    @ObservationIgnored private var busySince: CFTimeInterval?
    @ObservationIgnored private var loopObservers: [CFRunLoopObserver] = []
    @ObservationIgnored private var builds: [(at: CFTimeInterval, mainMs: Double, totalMs: Double)] = []
    @ObservationIgnored private var launchBuilds = 0
    @ObservationIgnored private var launchMainMs = 0.0
    @ObservationIgnored private var published = false
    /// Momentos con nombre desde el desbloqueo (ms): fin del fundido del bloqueo, fin del vuelo de la marca.
    @ObservationIgnored private var marks: [String] = []
    /// `-MiBancoDemoRaceArrival`: cómo acabó la llegada que cae en plena relectura (lo rellena el modelo al cerrar).
    @ObservationIgnored var raceCheck: (@MainActor () -> String)?

    /// Un momento con nombre (solo dentro de la ventana de medida).
    func mark(_ name: String) {
        guard DemoMode.exposesPerfProbe, let revealAt else { return }
        let ms = (CACurrentMediaTime() - revealAt) * 1_000
        if ms <= Self.window * 1_000 { marks.append("\(name)@\(Int(ms.rounded()))") }
    }

    nonisolated static let signposter = OSSignposter(subsystem: "com.mibanco.app", category: "Tirones")

    /// Una reconstrucción de la instantánea: cuánto tardó en total y cuánto de eso fue en el hilo principal.
    func recordBuild(mainMs: Double, totalMs: Double) {
        guard DemoMode.exposesPerfProbe else { return }
        let at = CACurrentMediaTime()
        if let revealAt, at >= revealAt {
            builds.append((at, mainMs, totalMs))
        } else if revealAt == nil {
            launchBuilds += 1
            launchMainMs += mainMs
        }
    }

    /// El desbloqueo (Inicio empieza a montarse): abre la ventana de medida y arranca el contador de fotogramas.
    func markReveal() {
        guard DemoMode.exposesPerfProbe, revealAt == nil else { return }
        revealAt = CACurrentMediaTime()
        let target = FrameTarget { [weak self] link in self?.frame(link) }
        let link = CADisplayLink(target: target, selector: #selector(FrameTarget.tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.link = link
        // El primero en enterarse de que el bucle despierta y el último antes de que duerma (tras la confirmación de CA).
        let wake = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.afterWaiting.rawValue, true, Int.min) { _, _ in
            MainActor.assumeIsolated { PerfProbe.shared.loopWoke() }
        }
        let sleep = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, Int.max) { _, _ in
            MainActor.assumeIsolated { PerfProbe.shared.loopSleeps() }
        }
        for observer in [wake, sleep].compactMap({ $0 }) {
            CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
            loopObservers.append(observer)
        }
        busySince = CACurrentMediaTime()
        Task { [weak self] in
            // Con la carrera de la llegada se espera más: la relectura repetida tras la llegada acaba hacia los 3,8 s.
            try? await Task.sleep(for: .seconds(DemoMode.racesArrival ? 4.5 : Self.window + 0.2))
            self?.publish()
        }
    }

    private func loopWoke() {
        if busySince == nil { busySince = CACurrentMediaTime() }
    }

    private func loopSleeps() {
        guard let since = busySince else { return }
        busy.append((since, CACurrentMediaTime()))
        busySince = nil
    }

    private func frame(_ link: CADisplayLink) {
        guard let revealAt else { return }
        let t = link.timestamp
        if let lastFrame, t - revealAt <= Self.window {
            gaps.append((t - lastFrame) * 1_000)
            gapEnds.append((t - revealAt) * 1_000)
            gapSpans.append((lastFrame, t))
        }
        lastFrame = t
    }

    private func publish() {
        guard !published else { return }
        published = true
        link?.invalidate()
        link = nil
        for observer in loopObservers { CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes) }
        loopObservers = []
        if let since = busySince { busy.append((since, CACurrentMediaTime())); busySince = nil }
        // Trabajo del hilo principal dentro del peor hueco y el tramo más largo de trabajo de toda la ventana.
        let worstIndex = gaps.indices.max { gaps[$0] < gaps[$1] }
        func overlap(_ a: CFTimeInterval, _ b: CFTimeInterval) -> Double {
            busy.reduce(0.0) { $0 + max(0.0, min($1.to, b) - max($1.from, a)) } * 1_000
        }
        let mainInWorst = worstIndex.map { overlap(gapSpans[$0].from, gapSpans[$0].to) } ?? 0
        let windowEnd = (revealAt ?? 0) + Self.window
        let inWindow = busy.filter { $0.from >= (revealAt ?? 0) && $0.from <= windowEnd }
        let longest = inWindow.max { ($0.to - $0.from) < ($1.to - $1.from) }
        let worst = gaps.max() ?? 0
        let frame = gaps.sorted().dropLast(gaps.count / 2).last ?? 0
        let limit = 2.5 * max(frame, 8)
        let hitches = gaps.filter { $0 > limit }.count
        // Los ocho peores, «hueco@momento» (ms; el momento, desde el desbloqueo), en orden de tiempo.
        let worstEight = gaps.indices.filter { gaps[$0] > limit }.sorted { gaps[$0] > gaps[$1] }.prefix(8).sorted()
        let gapList = worstEight.map { "\(Int(gaps[$0].rounded()))@\(Int(gapEnds[$0].rounded()))" }.joined(separator: ",")
        let reveal = revealAt ?? 0
        let publishedAt = builds.map { String(Int((($0.at - reveal) * 1_000).rounded())) }.joined(separator: ",")
        let mainMax = builds.map(\.mainMs).max() ?? 0
        let mainSum = builds.reduce(0) { $0 + $1.mainMs }
        let totalMax = builds.map(\.totalMs).max() ?? 0
        func r(_ v: Double) -> String { String(Int(v.rounded())) }
        summary = [
            "listo=1", "reconstrucciones=\(builds.count)", "principalMaxMs=\(r(mainMax))", "principalSumaMs=\(r(mainSum))",
            "totalMaxMs=\(r(totalMax))", "peorHuecoMs=\(r(worst))", "fotogramaMs=\(r(frame))", "tirones=\(hitches)",
            "fotogramas=\(gaps.count)", "huecos=\(gapList.isEmpty ? "-" : gapList)",
            "publicadasEn=\(publishedAt.isEmpty ? "-" : publishedAt)",
            "marcas=\(marks.isEmpty ? "-" : marks.joined(separator: ","))", "llegada=\(raceCheck?() ?? "-")",
            "arranqueReconstrucciones=\(launchBuilds)", "arranquePrincipalMs=\(r(launchMainMs))",
            "principalEnPeorHuecoMs=\(r(mainInWorst))",
            "bloqueMaxMs=\(longest.map { r(($0.to - $0.from) * 1_000) } ?? "-")",
            "bloqueMaxEn=\(longest.map { r(($0.to - reveal) * 1_000) } ?? "-")",
        ].joined(separator: ";")
    }

    /// El destino del `CADisplayLink` (lo retiene el propio enlace hasta `invalidate`).
    private final class FrameTarget: NSObject {
        let onFrame: @MainActor (CADisplayLink) -> Void
        init(_ onFrame: @escaping @MainActor (CADisplayLink) -> Void) { self.onFrame = onFrame }
        @MainActor @objc func tick(_ link: CADisplayLink) { onFrame(link) }
    }
}

/// El elemento invisible que publica `PerfProbe.summary` (identificador `perf-probe`).
struct PerfProbeElement: View {
    var body: some View {
        if DemoMode.exposesPerfProbe {
            Color.clear
                .frame(width: 2, height: 2)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Sonda de tirones")
                .accessibilityValue(PerfProbe.shared.summary)
                .accessibilityIdentifier("perf-probe")
        }
    }
}
#endif
