#if DEBUG
import Darwin
import Foundation
import QuartzCore

/// Tirones 2, diagnóstico (`-MiBancoDemoHangSampler`, solo con `-MiBancoDemoPerfJourneys`): durante cada recorrido medido,
/// si el hilo principal lleva más de 35 ms sin dar un fotograma, un hilo aparte le toma la pila cada 4 ms (lo detiene un
/// instante, copia las direcciones de retorno y lo suelta). Al acabar el recorrido se ponen nombres a las direcciones y se
/// cuentan: así se sabe QUÉ llamada ocupa el hueco (archivo y función), no solo cuánto dura. Nada de esto existe en la app
/// de verdad ni con la demo normal.
final class HangSampler: @unchecked Sendable {
    static let shared = HangSampler()

    @MainActor static var isEnabled: Bool { DemoMode.measuresJourneys && DemoMode.arguments.contains("-MiBancoDemoHangSampler") }
    /// También en la ventana del desbloqueo de la sonda de Inicio (`-MiBancoDemoPerfProbe`): qué ocupa sus huecos.
    @MainActor static var samplesReveal: Bool {
        DemoMode.exposesPerfProbe && DemoMode.arguments.contains("-MiBancoDemoHangSampler")
    }

    private let lock = NSLock()
    private var thread: Thread?
    private var mainPort: thread_act_t = 0
    private var stackLow: UInt = 0
    private var stackHigh: UInt = 0
    private var recording = false
    private var startedAt: CFTimeInterval = 0
    private var lastBeat: CFTimeInterval = 0
    /// Muestras: cuándo empezó el hueco (desde el inicio del recorrido) y las direcciones, de dentro hacia fuera.
    private var samples: [(hangStart: Double, frames: [UInt])] = []
    /// El búfer en que se copian las direcciones con el hilo principal detenido (sin reservar memoria entonces: el hilo
    /// detenido podría tener tomado el cerrojo de `malloc`).
    private let buffer = UnsafeMutablePointer<UInt>.allocate(capacity: 256)

    /// En el hilo principal, al empezar un recorrido.
    @MainActor func begin() {
        guard Self.isEnabled || Self.samplesReveal else { return }
        lock.lock()
        if thread == nil {
            mainPort = pthread_mach_thread_np(pthread_self())
            let top = UInt(bitPattern: pthread_get_stackaddr_np(pthread_self()))
            stackHigh = top
            stackLow = top - UInt(pthread_get_stacksize_np(pthread_self()))
            let worker = Thread { [weak self] in self?.loop() }
            worker.name = "HangSampler"
            worker.qualityOfService = .userInteractive
            thread = worker
            worker.start()
        }
        samples = []
        startedAt = CACurrentMediaTime()
        lastBeat = startedAt
        recording = true
        lock.unlock()
    }

    /// En el hilo principal, en cada fotograma del recorrido.
    func beat(_ time: CFTimeInterval) {
        lock.lock()
        lastBeat = time
        lock.unlock()
    }

    /// En el hilo principal, al acabar el recorrido: lo contado, en texto («-» si no hubo huecos largos).
    @MainActor func end() -> String {
        lock.lock()
        recording = false
        let taken = samples
        samples = []
        lock.unlock()
        return Self.summary(taken)
    }

    private func loop() {
        while true {
            usleep(4_000)
            lock.lock()
            let sampling = recording && CACurrentMediaTime() - lastBeat > 0.035
            let hangStart = (lastBeat - startedAt) * 1_000
            lock.unlock()
            guard sampling else { continue }
            let count = takeStack()
            guard count > 0 else { continue }
            let frames = Array(UnsafeBufferPointer(start: buffer, count: count))
            lock.lock()
            if recording { samples.append((hangStart, frames)) }
            lock.unlock()
        }
    }

    /// Detiene el hilo principal, copia sus direcciones de retorno (recorriendo los marcos por el puntero de marco) y lo
    /// suelta. Solo arm64 (los Mac de la integración continua); en otra arquitectura no toma nada.
    private func takeStack() -> Int {
        #if arch(arm64)
        // arm_thread_state64_t en crudo: x0…x28, fp, lr, sp, pc (de 8 bytes) y cpsr y relleno (4 + 4). Se reserva antes
        // de detener el hilo principal.
        var raw = [UInt64](repeating: 0, count: 34)
        var count = mach_msg_type_number_t(68)
        guard thread_suspend(mainPort) == KERN_SUCCESS else { return 0 }
        defer { thread_resume(mainPort) }
        let result = raw.withUnsafeMutableBufferPointer { pointer -> kern_return_t in
            pointer.baseAddress!.withMemoryRebound(to: natural_t.self, capacity: 68) {
                thread_get_state(mainPort, thread_state_flavor_t(6), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }
        let mask: UInt = 0x0000_000F_FFFF_FFFF
        var n = 0
        buffer[n] = UInt(raw[32]) & mask; n += 1
        buffer[n] = UInt(raw[30]) & mask; n += 1
        var fp = UInt(raw[29]) & mask
        while n < 256, fp >= stackLow, fp + 16 <= stackHigh, fp % 8 == 0 {
            let next = UnsafePointer<UInt>(bitPattern: fp)!.pointee & mask
            let ret = UnsafePointer<UInt>(bitPattern: fp + 8)!.pointee & mask
            if ret == 0 { break }
            buffer[n] = ret; n += 1
            guard next > fp else { break }
            fp = next
        }
        return n
        #else
        return 0
        #endif
    }

    // MARK: Nombres y cuentas

    private static func summary(_ samples: [(hangStart: Double, frames: [UInt])]) -> String {
        guard !samples.isEmpty else { return "-" }
        var names: [UInt: String] = [:]
        func name(_ address: UInt) -> String {
            if let known = names[address] { return known }
            var info = Dl_info()
            var text = "?"
            if dladdr(UnsafeRawPointer(bitPattern: address), &info) != 0 {
                let image = info.dli_fname.map { String(cString: $0) }.map { ($0 as NSString).lastPathComponent } ?? "?"
                let symbol = info.dli_sname.map { demangle(String(cString: $0)) } ?? "?"
                text = "\(shortImage(image))·\(symbol)"
            }
            names[address] = text
            return text
        }
        // Un hueco = las muestras con el mismo inicio. Se cuentan los nombres (una vez por muestra) en los tres huecos
        // con más muestras.
        let groups = Dictionary(grouping: samples, by: { Int($0.hangStart.rounded()) })
        let biggest = groups.sorted { $0.value.count > $1.value.count }.prefix(3)
        var parts: [String] = []
        for (start, group) in biggest.sorted(by: { $0.key < $1.key }) {
            var inclusive: [String: Int] = [:]
            var depth: [String: Int] = [:]
            var leaves: [String: Int] = [:]
            for sample in group {
                let named = sample.frames.map(name)
                if let leaf = named.first { leaves[leaf, default: 0] += 1 }
                var seen = Set<String>()
                for (i, n) in named.enumerated() where !seen.contains(n) {
                    seen.insert(n)
                    inclusive[n, default: 0] += 1
                    depth[n] = max(depth[n] ?? 0, named.count - i)
                }
            }
            // Lo que sale en todas las muestras y está cerca de la raíz (el bucle, `main`) no dice nada: fuera.
            let telling = inclusive.filter { !($0.value == group.count && (depth[$0.key] ?? 0) < 14) }
            let top = telling.sorted {
                $0.value != $1.value ? $0.value > $1.value : (depth[$0.key] ?? 0) > (depth[$1.key] ?? 0)
            }.prefix(22).map { "\($0.value)×\($0.key)" }
            let leafTop = leaves.sorted { $0.value > $1.value }.prefix(5).map { "\($0.value)×\($0.key)" }
            // Por biblioteca (en cuántas muestras aparece) y las funciones de la app que más salen (las de más adentro
            // primero, a igual cuenta).
            var images: [String: Int] = [:]
            for sample in group {
                let set = Set(sample.frames.map(name).map { String($0.split(separator: "·").first ?? "?") })
                for image in set { images[image, default: 0] += 1 }
            }
            let imageTop = images.sorted { $0.value > $1.value }.prefix(14).map { "\($0.value)×\($0.key)" }
            // La imagen de la app es la del ejecutable principal (con su biblioteca de depuración, el mismo nombre).
            let appImage = (Bundle.main.executableURL?.lastPathComponent ?? "?") + "·"
            let app = inclusive.filter { $0.key.hasPrefix(appImage) && !$0.key.contains("$main") && !$0.key.contains("entry_point") }
            let appTop = app.sorted {
                $0.value != $1.value ? $0.value > $1.value : (depth[$0.key] ?? 0) > (depth[$1.key] ?? 0)
            }.prefix(16).map { "\($0.value)×\($0.key)" }
            // Lo más hondo que comparte al menos una de cada cinco muestras: el camino caliente cerca de las hojas (lo de
            // «pila» se queda en lo de cerca de la raíz cuando el hueco es difuso).
            let shared = inclusive.filter { $0.value * 5 >= group.count }
            let deep = shared.sorted {
                (depth[$0.key] ?? 0) != (depth[$1.key] ?? 0) ? (depth[$0.key] ?? 0) > (depth[$1.key] ?? 0) : $0.value > $1.value
            }.prefix(24).map { "\($0.value)×\(depth[$0.key] ?? 0)·\($0.key)" }
            // Ronda 2 (presupuesto): en qué estaba el hilo principal en cada muestra. «bucle»: libre, esperando el
            // siguiente evento en su bucle (el hueco no es trabajo suyo: el fotograma no llegó); «espera»: parado dentro
            // de una llamada que espera a otro hilo o a otro proceso (con quién la hizo); «cpu»: trabajando.
            var idle = 0
            var busy = 0
            var waiters: [String: Int] = [:]
            for sample in group {
                let named = sample.frames.map(name)
                guard let leaf = named.first, isWait(leaf) else { busy += 1; continue }
                if named.prefix(8).contains(where: { $0.contains("__CFRunLoopServiceMachPort") }) {
                    idle += 1
                    continue
                }
                let caller = named.drop(while: isPlumbing).prefix(5).joined(separator: " < ")
                waiters[caller, default: 0] += 1
            }
            let waitTop = waiters.sorted { $0.value > $1.value }.prefix(4).map { "\($0.value)×\($0.key)" }
            parts.append("hueco desde \(start) ms, \(group.count) muestras ## hojas: \(leafTop.joined(separator: " ; "))"
                + " ## imágenes: \(imageTop.joined(separator: " ; ")) ## app: \(appTop.joined(separator: " ; "))"
                + " ## pila: \(top.joined(separator: " ; ")) ## hondo: \(deep.joined(separator: " ; "))"
                + " ## espera: bucle=\(idle) espera=\(group.count - idle - busy) cpu=\(busy)"
                + (waitTop.isEmpty ? "" : " ; " + waitTop.joined(separator: " ; ")))
        }
        return parts.joined(separator: " %% ")
    }

    /// Una hoja en la que el hilo está parado esperando (mensaje, cerrojo, semáforo, cola), no trabajando.
    private static func isWait(_ leaf: String) -> Bool {
        ["mach_msg", "psynch_", "__ulock_wait", "kevent", "semaphore_", "__workq_kernreturn", "__select", "poll"]
            .contains { leaf.contains($0) }
    }

    /// Lo de en medio entre la espera y quien la pidió (el núcleo y los hilos del sistema).
    private static func isPlumbing(_ frame: String) -> Bool {
        ["libsystem_kernel·", "libsystem_pthread·", "libsystem_platform·"].contains { frame.hasPrefix($0) }
    }

    private static func shortImage(_ image: String) -> String {
        image.replacingOccurrences(of: ".debug.dylib", with: "").replacingOccurrences(of: ".dylib", with: "")
    }

    private typealias Demangle = @convention(c) (UnsafePointer<CChar>?, Int, UnsafeMutablePointer<CChar>?,
                                                 UnsafeMutablePointer<Int>?, UInt32) -> UnsafeMutablePointer<CChar>?
    private static let swiftDemangle: Demangle? = {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "swift_demangle") else { return nil }
        return unsafeBitCast(symbol, to: Demangle.self)
    }()

    private static func demangle(_ mangled: String) -> String {
        guard mangled.hasPrefix("$s") || mangled.hasPrefix("_$s"), let swiftDemangle else { return clip(mangled) }
        let plain = mangled.hasPrefix("_") ? String(mangled.dropFirst()) : mangled
        return plain.withCString { pointer -> String in
            guard let out = swiftDemangle(pointer, strlen(pointer), nil, nil, 0) else { return clip(plain) }
            defer { free(out) }
            return clip(String(cString: out))
        }
    }

    private static func clip(_ text: String) -> String {
        let flat = text.replacingOccurrences(of: ";", with: ",").replacingOccurrences(of: "|", with: "/")
        return flat.count > 110 ? String(flat.prefix(110)) + "…" : flat
    }
}
#endif
