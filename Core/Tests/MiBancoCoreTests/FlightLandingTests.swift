import Foundation
import Testing
@testable import MiBancoCore

/// Cierre, ronda 3 (arreglos, I-2): la copia que vuela se posa en el primer fotograma DIBUJADO en que ha llegado (su
/// rótulo a menos de la tolerancia, o ya pasada la llegada), aunque ningún fotograma caiga en la banda de la tolerancia;
/// nunca de vuelta del rebote del muelle.
@Suite struct FlightLandingTests {
    /// La tolerancia de la app (`CardFlightLayer.landingTolerance`).
    private static let tolerance = 0.8

    /// Un fotograma dibujado: su avance y a cuántos pt está su rótulo de su sitio.
    struct Frame: Sendable, CustomStringConvertible {
        let k: Double
        let gap: Double
        init(_ k: Double, _ gap: Double) {
            self.k = k
            self.gap = gap
        }
        var description: String { "k\(k) hueco\(gap)" }
    }

    /// Una secuencia de fotogramas y en cuál debe llegar (nil: en ninguno).
    struct Case: Sendable, CustomStringConvertible {
        let name: String
        let frames: [Frame]
        let arrivesAt: Int?
        var description: String { name }
    }

    /// En qué fotograma llega la copia (el primero en que `note` dice que sí).
    private static func arrival(_ frames: [Frame]) -> Int? {
        var landing = FlightLanding(tolerance: tolerance)
        for (i, frame) in frames.enumerated() {
            if landing.note(progress: frame.k, gap: frame.gap) { return i }
        }
        return nil
    }

    @Test(arguments: flightLandingCases)
    func llegaEnElPrimerFotogramaQueHaLlegado(_ c: Case) {
        #expect(Self.arrival(c.frames) == c.arrivesAt, "\(c.name): \(c.frames)")
    }

    /// Una vez llegada, ningún fotograma posterior (el rebote, la vuelta) la «des-llega».
    @Test func unaVezLlegadaNoSeDeshace() {
        var landing = FlightLanding(tolerance: Self.tolerance)
        let lejos = landing.note(progress: 0.98, gap: 3.0)
        #expect(!lejos)
        let pasada = landing.note(progress: 1.01, gap: 1.6)
        #expect(pasada)
        for frame in [Frame(1.036, 5.7), Frame(1.02, 3.2), Frame(0.999, 0.2), Frame(0.98, 3.0)] {
            let sigue = landing.note(progress: frame.k, gap: frame.gap)
            #expect(sigue, "\(frame)")
        }
        landing.reset()
        #expect(!landing.arrived, "un vuelo nuevo empieza sin llegar")
    }

    // MARK: «Expresivo» dibujado a 120 y a 60 Hz

    /// El muelle del vuelo con «Expresivo» (respuesta 0,62 × 1,12 s, amortiguación 1 − 0,16 × 1,7): rebota ~3,6 %.
    private static func expressive(_ t: Double) -> Double {
        let response = 0.62 * 1.12, zeta = 1 - 0.16 * 1.7
        let omega = 2 * Double.pi / response
        let damped = omega * (1 - zeta * zeta).squareRoot()
        return 1 - exp(-zeta * omega * t) * (cos(damped * t) + zeta * omega / damped * sin(damped * t))
    }

    /// Los fotogramas de un vuelo de 159 pt dibujados cada `1/hz` s, empezando `phase` × un fotograma más tarde.
    private static func expressiveFlight(hz: Double, phase: Double) -> [Frame] {
        let route = 159.0
        return (0..<Int(1.2 * hz)).map { i in
            let k = expressive((Double(i) + phase) / hz)
            return Frame(k, abs(1 - k) * route)
        }
    }

    /// Rebote de 5–6 pt, ~1 pt por fotograma a 120 Hz y ~1,9 a 60 Hz al cruzar: con cualquier desfase entre el muelle y
    /// los fotogramas, llega como tarde en el primer fotograma pasada la llegada (nunca de vuelta del rebote).
    @Test(arguments: [120.0, 60.0])
    func expresivoLlegaComoTardeEnElPrimerFotogramaPasado(_ hz: Double) throws {
        for step in 0..<8 {
            let frames = Self.expressiveFlight(hz: hz, phase: Double(step) / 8)
            let overshoot = (frames.map(\.k).max() ?? 1) - 1
            #expect(overshoot * 159 > 5 && overshoot * 159 < 6.5, "rebote de 5–6 pt")
            let firstPast = try #require(frames.firstIndex { $0.k >= 1 })
            let arrived = try #require(Self.arrival(frames), "\(hz) Hz, desfase \(step)/8: no llega")
            #expect(arrived <= firstPast, "\(hz) Hz, desfase \(step)/8: llega en \(arrived), el primero pasado es \(firstPast)")
        }
    }
}

private typealias C = FlightLandingTests.Case
private typealias F = FlightLandingTests.Frame

private let flightLandingCases: [C] = [
    // Salta la banda: 3,0 pt antes de llegar y 2,5 ya pasada la llegada. Llega ahí, no de vuelta del rebote.
    C(name: "saltaLaBanda",
      frames: [F(0.95, 8.0), F(0.985, 3.0), F(1.016, 2.5), F(1.03, 4.8), F(1.036, 5.7),
               F(1.02, 3.2), F(1.004, 0.6), F(0.999, 0.2)],
      arrivesAt: 2),
    // Un parón del simulador: un fotograma muy lejos (k 0,088), el siguiente casi (0,890) y el siguiente pasado.
    C(name: "paron",
      frames: [F(0.088, 140.0), F(0.890, 17.5), F(1.012, 1.9), F(1.03, 4.8), F(1.0, 0.0)],
      arrivesAt: 2),
    // Dentro de la tolerancia antes de la llegada: llega ahí.
    C(name: "dentroAntesDeLlegar",
      frames: [F(0.97, 4.5), F(0.99, 1.6), F(0.996, 0.5), F(1.004, 0.6)],
      arrivesAt: 2),
    // Fuera de la tolerancia y antes de la llegada: nunca llega.
    C(name: "fueraAntesDeLlegar",
      frames: [F(0.5, 80.0), F(0.9, 15.0), F(0.99, 0.81)],
      arrivesAt: nil),
    // Justo en la tolerancia (0,8 pt) antes de la llegada: aún no; un poco más cerca, sí.
    C(name: "justoEnLaTolerancia",
      frames: [F(0.99, 0.8), F(0.995, 0.79)],
      arrivesAt: 1),
    // Avance justo 1 (en la llegada), aunque el hueco medido no sea 0: ha llegado.
    C(name: "avanceJustoUno",
      frames: [F(0.98, 3.0), F(1.0, 0.9)],
      arrivesAt: 1),
]
