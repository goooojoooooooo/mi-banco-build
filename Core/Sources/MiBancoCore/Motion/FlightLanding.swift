import Foundation

/// Cierre, ronda 3 (arreglos, I-2): cuándo ha llegado la copia de la tarjeta que vuela a la cabecera de su banco
/// (`CardFlightLayer`). Se decide en cada fotograma DIBUJADO de la copia (`FlightClock.note`), con lo que ese fotograma
/// sabe: su avance dibujado `progress` (0 al despegar, 1 en la llegada; `drawn` no lo deja pasar de 1 aunque el muelle
/// rebote) y a cuántos pt está su rótulo de su sitio (`gap`). El vuelo solo lee `arrived` y se posa.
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

    /// La regla para un fotograma: su rótulo está a menos de la tolerancia de su sitio, o el avance ya está en la
    /// llegada o pasado. Lo segundo cuenta aunque ningún fotograma haya caído dentro de la tolerancia: con «Expresivo»
    /// la copia cruza la llegada a 1–3 pt por fotograma, y esperar a la banda era hacer el rebote entero (~0,3 s).
    public static func reaches(progress: Double, gap: Double, tolerance: Double) -> Bool {
        gap < tolerance || progress >= 1
    }

    /// Cierre, ronda 4 (I-A): el avance con que se DIBUJA la copia a partir del avance `progress` del muelle. Mientras
    /// vuela, el del muelle recortado a 0…1: nunca pasada la llegada (el rebote del muelle no se dibuja). Clavada
    /// (`pinned`, desde el primer fotograma del fundido), exactamente en la llegada. Así, al clavarse, la copia no tiene
    /// de dónde volver: pasada la llegada ya está en su sitio y antes de ella avanza lo que le faltaba, menos que la
    /// tolerancia. Es el único recorte del avance: la vista dibuja con este valor y con él mide el hueco de `note`.
    public static func drawn(progress: Double, pinned: Bool = false) -> Double {
        pinned ? 1 : min(max(progress, 0), 1)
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
