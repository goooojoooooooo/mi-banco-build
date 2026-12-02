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

    // MARK: El vuelo dibujado a 120, 60 y 30 Hz

    /// El recorrido del vuelo que modelan estas pruebas (pt; el de la tarjeta de la demo mide ~159).
    private static let route = 159.0

    /// El muelle del vuelo con la intensidad `level`, escalado como en la app (`MotionMath.scaled`). El muelle base es
    /// `CardFlightLayer.spring` (respuesta 0,62 s, amortiguación 0,84): vive en la app, que Core no ve, y va copiado.
    private static func spring(_ level: MotionLevel) -> SpringSpec {
        MotionMath.scaled(SpringSpec(response: 0.62, dampingFraction: 0.84), level: level)
    }

    /// Lo avanzado por el muelle `spec` a los `t` s: 0 al despegar, 1 en la llegada, con su rebote.
    private static func value(of spec: SpringSpec, at t: Double) -> Double {
        let zeta = spec.dampingFraction
        let omega = 2 * Double.pi / spec.response
        let damped = omega * (1 - zeta * zeta).squareRoot()
        return 1 - exp(-zeta * omega * t) * (cos(damped * t) + zeta * omega / damped * sin(damped * t))
    }

    /// Un fotograma de un vuelo: lo que marca el muelle y lo que la copia dibuja con él (`FlightLanding.drawn`).
    struct Sample: Sendable {
        let spring: Double
        let frame: Frame
    }

    /// Los fotogramas de un vuelo de `route` pt dibujados cada `1/hz` s, empezando `phase` × un fotograma más tarde.
    /// La copia se dibuja con `FlightLanding.drawn` y su hueco es lo que separa lo DIBUJADO de su sitio.
    private static func flight(_ level: MotionLevel, hz: Double, phase: Double) -> [Sample] {
        let spec = spring(level)
        return (0..<Int(1.2 * hz)).map { i in
            let s = value(of: spec, at: (Double(i) + phase) / hz)
            let k = FlightLanding.drawn(progress: s)
            return Sample(spring: s, frame: Frame(k, abs(1 - k) * route))
        }
    }

    /// «Expresivo» (respuesta 0,62 × 1,12 s, amortiguación 1 − 0,16 × 1,7): el muelle rebota 5–6 pt, ~1 pt por fotograma
    /// a 120 Hz y ~1,9 a 60 Hz al cruzar. Con cualquier desfase entre el muelle y los fotogramas, llega como tarde en el
    /// primer fotograma con el muelle pasada la llegada (nunca de vuelta del rebote).
    @Test(arguments: [120.0, 60.0])
    func expresivoLlegaComoTardeEnElPrimerFotogramaPasado(_ hz: Double) throws {
        for step in 0..<8 {
            let samples = Self.flight(.expressive, hz: hz, phase: Double(step) / 8)
            let overshoot = ((samples.map(\.spring).max() ?? 1) - 1) * Self.route
            #expect(overshoot > 5 && overshoot < 6.5, "rebote de 5–6 pt")
            let firstPast = try #require(samples.firstIndex { $0.spring >= 1 })
            let arrived = try #require(Self.arrival(samples.map(\.frame)), "\(hz) Hz, desfase \(step)/8: no llega")
            #expect(arrived <= firstPast, "\(hz) Hz, desfase \(step)/8: llega en \(arrived), el primero pasado es \(firstPast)")
        }
    }

    // MARK: Ronda 4 (I-A): el paso al clavarse

    /// La copia nunca se dibuja pasada la llegada: el rebote del muelle no se dibuja. Clavada, exactamente en ella.
    @Test func laCopiaNuncaSeDibujaPasadaLaLlegada() {
        #expect(FlightLanding.drawn(progress: -0.02) == 0)
        #expect(FlightLanding.drawn(progress: 0.5) == 0.5)
        #expect(FlightLanding.drawn(progress: 1) == 1)
        #expect(FlightLanding.drawn(progress: 1.036) == 1, "el rebote del muelle no se dibuja")
        #expect(FlightLanding.drawn(progress: 0.99, pinned: true) == 1)
        #expect(FlightLanding.drawn(progress: 1.036, pinned: true) == 1)
    }

    /// El fotograma con que se decide la llegada. Con `dropped`, se pierde justo el fotograma en que habría llegado (un
    /// fotograma perdido en el cruce) y lo decide el siguiente, un fotograma entero más tarde.
    private static func landingSample(_ level: MotionLevel, hz: Double, phase: Double, dropped: Bool) -> Sample? {
        var samples = flight(level, hz: hz, phase: phase)
        guard var at = arrival(samples.map(\.frame)) else { return nil }
        if dropped {
            samples.remove(at: at)
            guard let next = arrival(samples.map(\.frame)) else { return nil }
            at = next
        }
        return samples[at]
    }

    /// Al llegar, la copia se clava en la llegada. Lo que se mueve entonces es lo que separaba de su sitio al fotograma
    /// con que se decidió: como mucho 1,0 pt (el tope del salto de la prueba de la app, `saltoCopia`) y nunca hacia
    /// atrás. A 120, 60 y 30 Hz, con cada intensidad, con 200 desfases entre el muelle y los fotogramas, y también con
    /// un fotograma perdido en el cruce. Sin dibujar el rebote, pasada la llegada la copia ya está en su sitio (0 pt) y
    /// antes de ella le falta menos que la tolerancia.
    @Test(arguments: MotionLevel.allCases, [120.0, 60.0, 30.0])
    func alClavarseLaCopiaNoSaltaMasDeUnPuntoNiVuelveAtras(_ level: MotionLevel, _ hz: Double) throws {
        for dropped in [false, true] {
            var farthest = 0.0, farthestAt = 0
            var back = 0.0, backAt = 0
            for step in 0..<200 {
                let landed = try #require(
                    Self.landingSample(level, hz: hz, phase: Double(step) / 200, dropped: dropped),
                    "\(level) a \(hz) Hz, desfase \(step)/200, fotograma perdido \(dropped): no llega")
                // De donde la dibuja el fotograma de la llegada a donde queda clavada (pt): positivo hacia delante.
                let pinStep = (FlightLanding.drawn(progress: landed.spring, pinned: true) - landed.frame.k) * Self.route
                if landed.frame.gap > farthest {
                    farthest = landed.frame.gap
                    farthestAt = step
                }
                if pinStep < back {
                    back = pinStep
                    backAt = step
                }
            }
            #expect(farthest <= 1.0,
                    "\(level) a \(hz) Hz, fotograma perdido \(dropped): al clavarse salta \(farthest) pt (desfase \(farthestAt)/200)")
            #expect(back == 0,
                    "\(level) a \(hz) Hz, fotograma perdido \(dropped): al clavarse vuelve atrás \(-back) pt (desfase \(backAt)/200)")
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
