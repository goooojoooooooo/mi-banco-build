import Foundation
import Testing
@testable import MiBancoCore

/// Ronda 1 (I-3): la memoria de Nyx tiene una sola vía de escritura. Escrituras intercaladas (el motor apuntando cosas
/// nuevas mientras la hoja marca como visto lo que enseñó) no pierden ninguna entrada ni ningún cambio.
@Suite struct NyxMemoryConcurrencyTests {
    private static func observation(_ i: Int) -> NyxObservation {
        NyxObservation(situation: .salary, subject: "concurrencia-\(i)", priority: .normal,
                       observedAt: Date(timeIntervalSinceReferenceDate: 800_000_000 + Double(i)), facts: NyxFacts())
    }

    @Test func escriturasIntercaladasNoPierdenEntradas() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("nyx-concurrencia-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let now = Date(timeIntervalSinceReferenceDate: 800_100_000)
        // Dos almacenes sobre la misma carpeta, como el motor y la hoja.
        let engine = NyxMemoryStore(directory: directory)
        let sheet = NyxMemoryStore(directory: directory)
        let total = 60
        DispatchQueue.concurrentPerform(iterations: total) { i in
            let store = i.isMultiple(of: 2) ? engine : sheet
            _ = try? store.update { memory in
                memory.record(Self.observation(i), delivery: .list, now: now)
                if i.isMultiple(of: 3) {
                    memory.interruptions.append(now)
                }
            }
        }
        let memory = try engine.load()
        #expect(memory.entries.count == total)
        #expect(Set(memory.entries.map(\.id)).count == total)
        #expect(memory.interruptions.count == (0..<total).filter { $0.isMultiple(of: 3) }.count)
    }
}
