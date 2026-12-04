#if DEBUG
import Foundation
import QuartzCore
import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass
import os
import Darwin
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

    /// `-MiBancoDemoPerfJourneys` (Tirones 2): cada toque (o arrastre) abre una ventana de medida de `PerfProbe.journeyWindow`
    /// segundos: peor hueco entre fotogramas, reconstrucciones de la instantánea y su tiempo en el hilo principal. Lo
    /// publica el elemento `perf-journeys`, en la raíz (se lee en cualquier pantalla).
    static var measuresJourneys: Bool { isActive && arguments.contains("-MiBancoDemoPerfJourneys") }

    /// `-MiBancoDemoNewDay` (Tirones 2, punto 5): la instantánea de la demo se hace con el día de AYER, como la que tiene en
    /// memoria una app que vuelve de segundo plano pasada la medianoche. Al desbloquear, Inicio tiene que montarse con el
    /// día de hoy.
    static var startsWithYesterdaysSnapshot: Bool { isActive && arguments.contains("-MiBancoDemoNewDay") }

    /// `-MiBancoDemoStoreTiming` (Tirones 2, ronda 2): cada cambio del dueño en la demo se escribe también en un
    /// `FileStore` de verdad, en un fichero temporal con el libro entero, en el hilo principal (como en el iPhone), y se
    /// mide (`almacenMs` del recorrido). Solo para medir.
    static var timesStore: Bool { isActive && arguments.contains("-MiBancoDemoStoreTiming") }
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
    @ObservationIgnored private var revealSlices: [String] = []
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
    @ObservationIgnored private var builds: [(at: CFTimeInterval, mainMs: Double, totalMs: Double, kind: String)] = []
    /// Ronda 2: comparaciones de Inicio hechas en el hilo principal (ms), dentro de la ventana.
    @ObservationIgnored private var homeCompares: [Double] = []
    @ObservationIgnored private var launchBuilds = 0
    @ObservationIgnored private var launchMainMs = 0.0
    @ObservationIgnored private var published = false
    /// Momentos con nombre desde el desbloqueo (ms): fin del fundido del bloqueo, fin del vuelo de la marca.
    @ObservationIgnored private var marks: [String] = []
    /// `-MiBancoDemoRaceArrival`: cómo acabó la llegada que cae en plena relectura (lo rellena el modelo al cerrar).
    @ObservationIgnored var raceCheck: (@MainActor () -> String)?
    /// Tirones 2 (punto 5): si Inicio se montó con la instantánea del día de hoy (lo apunta `prepareForEntrance`).
    @ObservationIgnored var mountedToday: Bool?

    /// Un momento con nombre (solo dentro de la ventana de medida).
    func mark(_ name: String) {
        guard DemoMode.exposesPerfProbe, let revealAt else { return }
        let ms = (CACurrentMediaTime() - revealAt) * 1_000
        if ms <= Self.window * 1_000 { marks.append("\(name)@\(Int(ms.rounded()))") }
    }

    nonisolated static let signposter = OSSignposter(subsystem: "com.mibanco.app", category: "Tirones")

    /// Una reconstrucción de la instantánea: cuánto tardó en total y cuánto de eso fue en el hilo principal.
    func recordBuild(mainMs: Double, totalMs: Double, kind: String = "-") {
        if journeyStart != nil { journeyBuilds.append((mainMs, totalMs)) }
        guard DemoMode.exposesPerfProbe else { return }
        let at = CACurrentMediaTime()
        if let revealAt, at >= revealAt {
            builds.append((at, mainMs, totalMs, kind))
        } else if revealAt == nil {
            launchBuilds += 1
            launchMainMs += mainMs
        }
    }

    /// Ronda 2: una comparación de Inicio en el hilo principal (sin veredicto hecho aparte).
    func noteHomeCompare(ms: Double) {
        guard DemoMode.exposesPerfProbe, let revealAt, CACurrentMediaTime() >= revealAt else { return }
        homeCompares.append(ms)
    }

    /// El desbloqueo (Inicio empieza a montarse): abre la ventana de medida y arranca el contador de fotogramas.
    func markReveal() {
        guard DemoMode.exposesPerfProbe, revealAt == nil else { return }
        revealAt = CACurrentMediaTime()
        if HangSampler.samplesReveal { HangSampler.shared.begin() }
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
        if HangSampler.samplesReveal { HangSampler.shared.beat(t) }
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
        if HangSampler.samplesReveal { hangs = "desbloqueo: " + HangSampler.shared.end() }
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
            "tipos=\(builds.isEmpty ? "-" : builds.map(\.kind).joined(separator: ","))",
            "compararMs=\(homeCompares.isEmpty ? "-" : homeCompares.map(r).joined(separator: ","))",
            "marcas=\(marks.isEmpty ? "-" : marks.joined(separator: ","))", "llegada=\(raceCheck?() ?? "-")",
            "arranqueReconstrucciones=\(launchBuilds)", "arranquePrincipalMs=\(r(launchMainMs))",
            "montadoHoy=\(mountedToday.map { $0 ? "1" : "0" } ?? "-")",
            "trozos=\(revealSlices.isEmpty ? "-" : revealSlices.joined(separator: ","))",
            "principalEnPeorHuecoMs=\(r(mainInWorst))",
            "bloqueMaxMs=\(longest.map { r(($0.to - $0.from) * 1_000) } ?? "-")",
            "bloqueMaxEn=\(longest.map { r(($0.to - reveal) * 1_000) } ?? "-")",
        ].joined(separator: ";")
    }

    // MARK: Recorridos (Tirones 2, `-MiBancoDemoPerfJourneys`)

    /// Lo que se ha medido en cada recorrido, en orden: «n=2 | 1:peor=…,… | 2:peor=…,…». Solo cambia al cerrar una ventana.
    private(set) var journeys = "n=0"
    /// Diagnóstico (`-MiBancoDemoHangSampler`): qué llamadas ocupaban el hilo principal en los huecos de cada recorrido.
    private(set) var hangs = "n=0"
    @ObservationIgnored private var hangResults: [String] = []
    /// Segundos que se mide tras cada toque: el empuje de una pantalla, el vuelo de una tarjeta o una lista que se desliza
    /// y se para caben de sobra.
    static let journeyWindow: Double = 2.5
    @ObservationIgnored private var journeyStart: CFTimeInterval?
    @ObservationIgnored private var journeyLink: CADisplayLink?
    @ObservationIgnored private var journeyLast: CFTimeInterval?
    @ObservationIgnored private var journeyGaps: [Double] = []
    @ObservationIgnored private var journeyGapEnds: [Double] = []
    /// Tiempo de CPU del hilo principal entre cada par de fotogramas (ms): un hueco con el hilo principal ocupado tiene
    /// casi todo su tiempo aquí; uno con el hilo principal libre (esperando al servidor de render) casi nada.
    @ObservationIgnored private var journeyGapCpu: [Double] = []
    @ObservationIgnored private var journeyLastCpu: Double?
    @ObservationIgnored private var journeyBuilds: [(mainMs: Double, totalMs: Double)] = []
    @ObservationIgnored private var journeyResults: [String] = []
    /// Punto 4: lo que el arreglo en el acto de un cambio del dueño no acertó (nil = ningún cambio en el recorrido).
    @ObservationIgnored private var journeyPatch: [String]?
    /// Ronda 2: trozos de la construcción adelantada pendientes al empezar el recorrido y los que corrieron dentro.
    @ObservationIgnored private var journeyWarmPending = 0
    @ObservationIgnored private var journeyWarmSlices = 0
    /// Ronda 2: veces que se evaluó el cuerpo de Inicio dentro del recorrido.
    @ObservationIgnored private var journeyHomeBodies = 0
    /// Ronda 2 (`-MiBancoDemoStoreTiming`): lo que tardó en el hilo principal el almacén de verdad por cada cambio.
    @ObservationIgnored private var journeyStoreMs: [Double] = []
    /// Ronda 2 (punto 5): lo que queda en el hilo principal con la escritura aparte (pedirla) y lo que tarda la cola.
    @ObservationIgnored private var journeyStoreAskMs: [Double] = []
    @ObservationIgnored private var journeyStoreAsideMs: [Double] = []
    /// Ronda 2 (presupuesto): momentos con nombre dentro del recorrido (ms desde el toque): lo adelantado de un cambio
    /// del dueño (`cambio`) y la llegada de su instantánea entera (`entera`), para ponerlos junto a los huecos.
    @ObservationIgnored private var journeyMarks: [String] = []
    @ObservationIgnored private var touchWatcher: TouchWatcher?
    var watchesTouches: Bool { touchWatcher != nil }

    /// Pone el vigía de toques en la ventana de la app (una vez). No toma ningún toque: solo apunta que empezó uno.
    func installTouchWatcher() {
        guard DemoMode.measuresJourneys, touchWatcher == nil else { return }
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        guard let window = windows.first(where: \.isKeyWindow) ?? windows.first else { return }
        let watcher = TouchWatcher(target: nil, action: nil)
        watcher.onTouch = { [weak self] in self?.beginJourney() }
        watcher.cancelsTouchesInView = false
        watcher.delaysTouchesBegan = false
        watcher.delaysTouchesEnded = false
        watcher.delegate = watcher
        window.addGestureRecognizer(watcher)
        touchWatcher = watcher
    }

    /// Un toque: abre una ventana de medida (si no hay ya una abierta).
    private func beginJourney() {
        guard DemoMode.measuresJourneys, journeyStart == nil else { return }
        journeyStart = CACurrentMediaTime()
        journeyLast = nil
        journeyGaps = []
        journeyGapEnds = []
        journeyGapCpu = []
        journeyLastCpu = nil
        journeyBuilds = []
        journeyPatch = nil
        journeyWarmPending = IdleWarmup.shared.pendingCount
        journeyWarmSlices = 0
        journeyHomeBodies = 0
        journeyStoreMs = []
        journeyStoreAskMs = []
        journeyStoreAsideMs = []
        journeyMarks = []
        HangSampler.shared.begin()
        let target = FrameTarget { [weak self] link in self?.journeyFrame(link) }
        let link = CADisplayLink(target: target, selector: #selector(FrameTarget.tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        journeyLink = link
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.journeyWindow + 0.1))
            self?.endJourney()
        }
    }

    private func journeyFrame(_ link: CADisplayLink) {
        guard let start = journeyStart else { return }
        let t = link.timestamp
        HangSampler.shared.beat(t)
        let cpu = Self.mainThreadCpuMs()
        if let last = journeyLast, t - start <= Self.journeyWindow {
            journeyGaps.append((t - last) * 1_000)
            journeyGapEnds.append((t - start) * 1_000)
            journeyGapCpu.append(journeyLastCpu.map { cpu - $0 } ?? 0)
        }
        journeyLast = t
        journeyLastCpu = cpu
    }

    private func endJourney() {
        guard journeyStart != nil else { return }
        journeyLink?.invalidate()
        journeyLink = nil
        journeyStart = nil
        let gaps = journeyGaps
        let worst = gaps.max() ?? 0
        let frame = gaps.sorted().dropLast(gaps.count / 2).last ?? 0
        let limit = 2.5 * max(frame, 8)
        let hitches = gaps.filter { $0 > limit }.count
        let worstEight = gaps.indices.filter { gaps[$0] > limit }.sorted { gaps[$0] > gaps[$1] }.prefix(8).sorted()
        let gapList = worstEight.map { "\(Int(gaps[$0].rounded()))@\(Int(journeyGapEnds[$0].rounded()))" }
            .joined(separator: "/")
        // Del peor hueco: cuánto de él fue CPU del hilo principal (el resto, esperando: render, otros procesos).
        let worstCpu = gaps.indices.max { gaps[$0] < gaps[$1] }.map { journeyGapCpu[$0] } ?? 0
        func r(_ v: Double) -> String { String(Int(v.rounded())) }
        let number = journeyResults.count + 1
        journeyResults.append("\(number):" + [
            "peorHuecoMs=\(r(worst))", "tirones=\(hitches)", "fotogramas=\(gaps.count)",
            "cpuPeorHuecoMs=\(r(worstCpu))",
            "reconstrucciones=\(journeyBuilds.count)", "principalMaxMs=\(r(journeyBuilds.map(\.mainMs).max() ?? 0))",
            "totalMaxMs=\(r(journeyBuilds.map(\.totalMs).max() ?? 0))", "huecos=\(gapList.isEmpty ? "-" : gapList)",
            "parche=\(journeyPatch.map { $0.isEmpty ? "igual" : $0.joined(separator: "+") } ?? "-")",
            "calentar=\(journeyWarmPending)", "cortes=\(journeyWarmSlices)", "inicio=\(journeyHomeBodies)",
            "almacenMs=\(journeyStoreMs.isEmpty ? "-" : journeyStoreMs.map(r).joined(separator: "/"))",
            "almacenPedirMs=\(journeyStoreAskMs.isEmpty ? "-" : journeyStoreAskMs.map(r).joined(separator: "/"))",
            "almacenAparteMs=\(journeyStoreAsideMs.isEmpty ? "-" : journeyStoreAsideMs.map(r).joined(separator: "/"))",
            "marcas=\(journeyMarks.isEmpty ? "-" : journeyMarks.joined(separator: "/"))",
        ].joined(separator: ","))
        journeys = (["n=\(journeyResults.count)"] + journeyResults).joined(separator: " | ")
        if HangSampler.isEnabled {
            hangResults.append("\(number): " + HangSampler.shared.end())
            hangs = (["n=\(hangResults.count)"] + hangResults).joined(separator: " || ")
        }
    }

    /// Tiempo de CPU (usuario y sistema) que lleva gastado el hilo que llama, en ms. Se llama en el hilo principal.
    private static func mainThreadCpuMs() -> Double {
        var info = thread_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<thread_basic_info>.size / MemoryLayout<natural_t>.size)
        let port = mach_thread_self()
        defer { mach_port_deallocate(mach_task_self_, port) }
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { thread_info(port, thread_flavor_t(THREAD_BASIC_INFO), $0, &count) }
        }
        guard result == KERN_SUCCESS else { return 0 }
        func ms(_ t: time_value_t) -> Double { Double(t.seconds) * 1_000 + Double(t.microseconds) / 1_000 }
        return ms(info.user_time) + ms(info.system_time)
    }

    /// Ronda 2: un trozo de la construcción adelantada empieza (dentro de un recorrido, se cuenta).
    func noteWarmSlice(_ name: String) {
        if journeyStart != nil { journeyWarmSlices += 1 }
        // En la ventana del desbloqueo: qué trozo empezó y cuándo (ms desde que se destapa), para ponerlo junto a los huecos.
        if let revealAt, !published {
            let at = (CACurrentMediaTime() - revealAt) * 1_000
            if at <= Self.window * 1_000 { revealSlices.append("\(name)@\(Int(at.rounded()))") }
        }
    }

    /// Ronda 2: se evalúa el cuerpo de Inicio (dentro de un recorrido, se cuenta). Devuelve algo para poder ir en un `body`.
    @discardableResult func noteHomeBody() -> Int {
        if journeyStart != nil {
            journeyHomeBodies += 1
            journeyMark("inicio")
        }
        return journeyHomeBodies
    }

    /// Ronda 2 (presupuesto): un momento con nombre dentro del recorrido abierto («nombre@ms desde el toque»).
    func journeyMark(_ name: String) {
        guard let start = journeyStart else { return }
        journeyMarks.append("\(name)@\(Int(((CACurrentMediaTime() - start) * 1_000).rounded()))")
    }

    /// Ronda 2 (`-MiBancoDemoStoreTiming`): lo que tardó el almacén de verdad en el hilo principal con un cambio.
    func noteStore(ms: Double) {
        if journeyStart != nil { journeyStoreMs.append(ms) }
    }

    /// Ronda 2 (punto 5): lo que queda en el hilo principal al pedir la escritura aparte.
    func noteStoreAsk(ms: Double) {
        if journeyStart != nil { journeyStoreAskMs.append(ms) }
    }

    /// Ronda 2 (punto 5): lo que tardó la escritura aparte, en su cola (llega al acabar; cuenta si el recorrido sigue).
    func noteStoreAside(ms: Double) {
        if journeyStart != nil { journeyStoreAsideMs.append(ms) }
    }

    /// Punto 4: lo que difiere entre lo adelantado de un cambio del dueño y su instantánea entera, al llegar esta.
    func notePatch(_ differences: [String]) {
        guard journeyStart != nil else { return }
        journeyPatch = (journeyPatch ?? []) + differences
    }

    /// Ve empezar cada toque de la ventana y no hace nada más: falla en el acto (nunca reconoce, nunca retrasa ni cancela
    /// toques y deja reconocer a la vez a todos los demás).
    private final class TouchWatcher: UIGestureRecognizer, UIGestureRecognizerDelegate {
        var onTouch: (@MainActor () -> Void)?
        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            onTouch?()
            state = .failed
        }
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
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

/// Tirones 2 (`-MiBancoDemoPerfJourneys`): el elemento invisible que publica los recorridos medidos (`perf-journeys`). Va
/// en la raíz de la app, así se lee en cualquier pestaña; pone el vigía de toques al aparecer.
struct PerfJourneysElement: View {
    var body: some View {
        if DemoMode.measuresJourneys {
            Color.clear
                .frame(width: 1, height: 1)
                .accessibilityElement()
                .accessibilityIdentifier("perf-journeys")
                .accessibilityValue(PerfProbe.shared.journeys)
                .allowsHitTesting(false)
                .task {
                    // La ventana de la app puede no estar aún: se prueba hasta que esté (como mucho 5 s).
                    for _ in 0..<50 {
                        PerfProbe.shared.installTouchWatcher()
                        if PerfProbe.shared.watchesTouches { return }
                        try? await Task.sleep(for: .milliseconds(100))
                    }
                }
        }
    }
}

/// Diagnóstico (`-MiBancoDemoHangSampler`): el elemento invisible con lo que ocupaba el hilo principal en los huecos de cada
/// recorrido (`perf-hangs`, ver `HangSampler`).
struct PerfHangsElement: View {
    var body: some View {
        if HangSampler.isEnabled || HangSampler.samplesReveal {
            Color.clear
                .frame(width: 1, height: 1)
                .accessibilityElement()
                .accessibilityIdentifier("perf-hangs")
                .accessibilityValue(PerfProbe.shared.hangs)
                .allowsHitTesting(false)
        }
    }
}
#endif
