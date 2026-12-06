import Foundation
import Testing
@testable import MiBancoCore

/// Tirones 2, ronda 2 (punto 5): los cambios del dueño se escriben aparte, en serie. Ninguno se pierde ni se aplica dos
/// veces, también con la extensión de avisos escribiendo entre medias, y lo que se publica al acabar es lo guardado.
@Suite(.serialized) struct LedgerWriteQueueTests {
    private func tempDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("escritura-aparte-\(UUID().uuidString)")
    }

    private static let t0 = Date(timeIntervalSince1970: 1_790_000_000)

    /// Dos movimientos: el del dueño (A) y el de la extensión (B).
    private func seed(_ store: FileStore) throws -> (UUID, UUID) {
        let a = Movement(bank: .rev, amountCents: -500, merchant: "Bar", kind: .payment, source: .notification, date: Self.t0)
        let b = Movement(bank: .ima, amountCents: -900, merchant: "Zara", kind: .payment, source: .notification, date: Self.t0)
        var state = LedgerState()
        state.movements = [a, b]
        try store.save(state)
        return (a.id, b.id)
    }

    /// Un cambio que NO da igual aplicar dos veces: añade su marca a la nota.
    private static func append(_ mark: String, to id: UUID) -> @Sendable (inout Ledger) -> Void {
        { ledger in
            let old = ledger.state.movements.first { $0.id == id }?.note ?? ""
            ledger.setNote(old + "[\(mark)]", for: id)
        }
    }

    private static func marks(_ note: String?) -> [String] {
        (note ?? "").split(separator: "]").map { String($0.dropFirst()) }
    }

    @Test func soloAterrizaElUltimo() {
        var landing = StoreWriteLanding()
        let first = landing.submit()
        let second = landing.submit()
        #expect(landing.hasPending)
        let firstLands = landing.finish(first)
        #expect(!firstLands, "la primera ya va dentro de la segunda: publicarla haría retroceder lo que se ve")
        #expect(landing.hasPending)
        let secondLands = landing.finish(second)
        #expect(secondLands)
        #expect(!landing.hasPending)
        let third = landing.submit()
        let thirdLands = landing.finish(third)
        #expect(thirdLands)
    }

    /// La extensión escribe ENTRE dos escrituras de la app (en su hueco de la cola: así el orden es el mismo en cada
    /// ejecución, también en Linux, donde no hay coordinación de ficheros).
    @Test func cadaCambioUnaVezYLoDeLaExtensionTambien() throws {
        let dir = tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let appStore = FileStore(directory: dir)
        let (a, b) = try seed(appStore)
        let writer = LedgerWriteQueue(store: appStore)
        // La extensión: otro `FileStore` sobre el mismo fichero.
        let extensionStore = FileStore(directory: dir)

        let results = Results()
        var landing = StoreWriteLanding()
        var tickets: [Int] = []
        for i in 0..<20 {
            let ticket = landing.submit()
            tickets.append(ticket)
            writer.enqueue(Self.append("d\(i)", to: a)) { result in
                results.add(ticket, result)
                // Tras cada escritura de la app (menos la última), la extensión escribe antes que la siguiente.
                if i < 19 { _ = try? extensionStore.update { Self.append("e\(i)", to: b)(&$0) } }
            }
        }
        writer.drain()

        let saved = try appStore.load()
        let noteA = saved.movements.first { $0.id == a }?.note
        let noteB = saved.movements.first { $0.id == b }?.note
        #expect(Self.marks(noteA) == (0..<20).map { "d\($0)" }, "un cambio del dueño se perdió, se repitió o cambió de orden")
        #expect(Self.marks(noteB) == (0..<19).map { "e\($0)" }, "un cambio de la extensión se perdió o se repitió")

        // Terminan en orden; solo se publica el último, y es lo guardado: con todo lo del dueño y lo de la extensión.
        let finished = results.all
        #expect(finished.map(\.0) == tickets)
        var published: LedgerState?
        var publications = 0
        for (ticket, result) in finished {
            guard landing.finish(ticket) else { continue }
            published = try result.get()
            publications += 1
        }
        #expect(publications == 1)
        #expect(!landing.hasPending)
        let landed = try #require(published)
        #expect(landed == saved, "lo que se publica no es lo guardado")
    }

    /// Lo que se lee después de pedir un cambio ya lo lleva (la lectura espera a la cola).
    @Test func leerDespuesDeUnCambioLoVe() throws {
        let dir = tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = FileStore(directory: dir)
        let (a, _) = try seed(store)
        let writer = LedgerWriteQueue(store: store)
        for i in 0..<5 {
            writer.enqueue(Self.append("d\(i)", to: a)) { _ in }
        }
        let read = try writer.load()
        #expect(Self.marks(read.movements.first { $0.id == a }?.note) == (0..<5).map { "d\($0)" })
        // Y un cambio con resultado ya va detrás de los de la cola.
        let count = try writer.update { ledger -> Int in
            Self.append("s", to: a)(&ledger)
            return Self.marks(ledger.state.movements.first { $0.id == a }?.note).count
        }
        #expect(count == 6)
    }

    /// Al azar: cambios del dueño, escrituras de la extensión entre ellos y lecturas mezclados; al final, cada cambio
    /// una vez y en su orden, y cada lectura vio todo lo pedido antes.
    @Test func alAzarNadaSePierdeNiSeRepite() throws {
        for round in 0..<10 {
            let dir = tempDirectory()
            defer { try? FileManager.default.removeItem(at: dir) }
            let store = FileStore(directory: dir)
            let (a, b) = try seed(store)
            let writer = LedgerWriteQueue(store: store)
            let other = FileStore(directory: dir)
            var mine = 0
            var theirs = 0
            for _ in 0..<30 {
                switch Int.random(in: 0..<3) {
                case 0:
                    // Un cambio del dueño y, a veces, la extensión escribe justo después, antes que lo siguiente.
                    let extensionWrites = Bool.random()
                    let mark = theirs
                    writer.enqueue(Self.append("d\(mine)", to: a)) { _ in
                        if extensionWrites { _ = try? other.update { Self.append("e\(mark)", to: b)(&$0) } }
                    }
                    mine += 1
                    if extensionWrites { theirs += 1 }
                case 1:
                    // La extensión escribe con la cola quieta.
                    writer.drain()
                    _ = try other.update { Self.append("e\(theirs)", to: b)(&$0) }
                    theirs += 1
                default:
                    let read = try writer.load()
                    #expect(Self.marks(read.movements.first { $0.id == a }?.note).count == mine,
                            "ronda \(round): una lectura no vio un cambio pedido antes")
                }
            }
            writer.drain()
            let saved = try store.load()
            #expect(Self.marks(saved.movements.first { $0.id == a }?.note) == (0..<mine).map { "d\($0)" })
            #expect(Self.marks(saved.movements.first { $0.id == b }?.note) == (0..<theirs).map { "e\($0)" })
        }
    }

    /// Si falla la escritura en disco (por ejemplo, la ruta del libro bloqueada por una carpeta), `enqueue` devuelve
    /// `.failure` y `StoreWriteLanding` queda libre tras cerrarlo, para poder volver a leer lo guardado y avisar.
    @Test func falloAlEscribirAvisaYLimpiaLaCola() throws {
        let dir = tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("ledger.json"), withIntermediateDirectories: true)
        let store = FileStore(directory: dir)
        let writer = LedgerWriteQueue(store: store)
        var landing = StoreWriteLanding()
        let ticket = landing.submit()
        let results = Results()
        writer.enqueue({ $0.setMonthlyBudget(50_000) }) { result in
            results.add(ticket, result)
        }
        writer.drain()
        let finished = results.all
        #expect(finished.count == 1)
        let failed: Bool
        if case .failure = finished[0].1 { failed = true } else { failed = false }
        #expect(failed, "la escritura sobre una carpeta debe fallar")
        let landed = landing.finish(ticket)
        #expect(landed)
        #expect(!landing.hasPending)
    }
}

/// Lo que devuelve cada escritura, en el orden en que terminan.
private final class Results: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [(Int, Result<LedgerState, Error>)] = []

    func add(_ ticket: Int, _ result: Result<LedgerState, Error>) {
        lock.lock()
        items.append((ticket, result))
        lock.unlock()
    }

    var all: [(Int, Result<LedgerState, Error>)] {
        lock.lock()
        defer { lock.unlock() }
        return items
    }
}
