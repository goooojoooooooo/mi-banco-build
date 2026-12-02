import Foundation

/// Cierre, ronda 3 (arreglos, I-2): cuándo ha llegado la copia de la tarjeta que vuela a la cabecera de su banco
/// (`CardFlightLayer`). Se decide en cada fotograma DIBUJADO de la copia (`FlightClock.note`), con lo que ese fotograma
/// sabe: su avance `progress` (0 al despegar, 1 en la llegada; pasa un poco de 1 en el rebote del muelle) y a cuántos pt
/// está su rótulo de su sitio (`gap`). El vuelo solo lee `arrived` y se posa.
///
/// Valor puro y sin reloj: lo mismo da a qué ritmo se dibuje (60 o 120 Hz, o con un parón del hilo principal).
public struct FlightLanding: Equatable, Sendable {
    /// A cuántos pt de su sitio puede estar el rótulo dibujado para posarse.
    public let tolerance: Double
    /// La copia ya ha llegado en algún fotograma (se queda así hasta `reset`, pase lo que pase con el rebote).
    public private(set) var arrived = false

    public init(tolerance: Double) {
        self.tolerance = tolerance
    }

    /// La regla para un fotograma: su rótulo está a menos de la tolerancia de su sitio.
    public static func reaches(progress: Double, gap: Double, tolerance: Double) -> Bool {
        gap < tolerance
    }

    /// Apunta un fotograma dibujado y dice si la copia ya ha llegado.
    @discardableResult
    public mutating func note(progress: Double, gap: Double) -> Bool {
        if !arrived, Self.reaches(progress: progress, gap: gap, tolerance: tolerance) { arrived = true }
        return arrived
    }

    /// Un vuelo nuevo.
    public mutating func reset() {
        arrived = false
    }
}
