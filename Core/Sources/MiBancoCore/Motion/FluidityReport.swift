import Foundation

/// Fluidez pro (punto 8): nombres fijos de los recorridos que mide el interruptor «Medir fluidez» en Release.
/// Solo nombres cerrados de recorridos; nunca un comercio, un importe, un banco ni texto del dueño.
public enum FluidityJourney: String, CaseIterable, Codable, Sendable, Identifiable {
    case home
    case bank
    case spending
    case changeMonth
    case budgetSaved
    case moveMoney
    case upcoming

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .home: "Inicio"
        case .bank: "Banco"
        case .spending: "Gasto"
        case .changeMonth: "Cambiar de mes"
        case .budgetSaved: "Presupuesto guardado"
        case .moveMoney: "Mover dinero"
        case .upcoming: "Próximos cobros"
        }
    }
}

/// Lectura puramente numérica de un recorrido en el iPhone a 120 Hz (presupuesto de 8,33 ms por fotograma).
public struct FluidityReading: Equatable, Codable, Sendable {
    public let worstGapMs: Int
    public let framesOver8ms: Int
    public let hitchMsPerSec: Double
    public let sampleCount: Int

    public init(worstGapMs: Int, framesOver8ms: Int, hitchMsPerSec: Double, sampleCount: Int) {
        self.worstGapMs = worstGapMs
        self.framesOver8ms = framesOver8ms
        self.hitchMsPerSec = hitchMsPerSec
        self.sampleCount = sampleCount
    }

    /// Línea compacta para el panel de Diagnóstico en Ajustes (solo cifras y unidades).
    public var formattedSummary: String {
        let ratio = String(format: "%.1f", hitchMsPerSec).replacingOccurrences(of: ".", with: ",")
        return "peor \(worstGapMs) ms · >8,3 ms: \(framesOver8ms) · \(ratio) ms/s"
    }
}

/// Cálculo puro del resumen de fluidez a partir de los huecos entre fotogramas (en ms).
public enum FluidityCalculator {
    /// Presupuesto de un fotograma a 120 Hz (ProMotion).
    public static let budget120HzMs: Double = 8.333
    /// Pequeño margen sobre 8,333 ms para evitar falsos positivos por deriva de decimales del reloj.
    public static let frameOverThresholdMs: Double = 8.5

    /// Resume los huecos (ms) de una ventana de `windowSeconds` s.
    /// `nominalMs`: duración objetivo de un fotograma (8,333 ms a 120 Hz; si el dispositivo corre a 60 Hz se puede pasar 16,667).
    /// `hitchMsPerSec` sigue la definición de Apple (exceso sobre el presupuesto dividido por la duración de la ventana).
    public static func summarize(
        gapsMs: [Double],
        windowSeconds: Double,
        nominalMs: Double = budget120HzMs
    ) -> FluidityReading {
        let valid = gapsMs.filter { $0.isFinite && $0 >= 0 }
        guard !valid.isEmpty else {
            return FluidityReading(worstGapMs: 0, framesOver8ms: 0, hitchMsPerSec: 0, sampleCount: 0)
        }
        let worst = Int((valid.max() ?? 0).rounded())
        let over8 = valid.filter { $0 > frameOverThresholdMs }.count
        let budget = max(nominalMs, budget120HzMs)
        let hitchThreshold = budget * 1.5
        let excessMs = valid.reduce(0.0) { sum, gap in
            gap > hitchThreshold ? sum + max(0, gap - budget) : sum
        }
        let duration = max(windowSeconds, valid.reduce(0, +) / 1_000, 0.001)
        let ratio = (excessMs / duration * 10).rounded() / 10
        return FluidityReading(worstGapMs: worst, framesOver8ms: over8, hitchMsPerSec: ratio, sampleCount: valid.count)
    }
}
