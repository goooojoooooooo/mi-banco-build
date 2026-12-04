import Foundation

/// Animaciones (ronda «vídeos»): el nivel de la voz del dueño mientras Nyx escucha, para que las barras lo sigan.
/// Entra el RMS de cada búfer del micrófono (amplitud 0…1) y sale un nivel suavizado 0…1, publicado como mucho
/// `maxRate` veces por segundo. Solo números: no guarda audio, no lo registra y no sabe qué se ha dicho.
public struct VoiceLevelMeter: Sendable {
    /// Por debajo, silencio (nivel 0); por encima, voz alta (nivel 1). En decibelios de la amplitud RMS.
    public static let floorDecibels: Float = -50
    public static let ceilingDecibels: Float = -10
    /// Cuánto se acerca el nivel al de este búfer: sube deprisa (la voz se ve al empezar) y baja más despacio (sin
    /// parpadeo entre sílabas).
    public static let attack: Float = 0.6
    public static let release: Float = 0.25
    /// Publicaciones por segundo, como mucho (el actor principal no recibe un aviso por búfer).
    public static let maxRate: Double = 30

    /// El nivel suavizado de ahora (0…1).
    public private(set) var level: Float = 0
    private var lastPublished: Double?

    public init() {}

    /// RMS de unas muestras (0 si no hay o no son números).
    public static func rms(_ samples: UnsafeBufferPointer<Float>) -> Float {
        guard !samples.isEmpty else { return 0 }
        var sum: Float = 0
        for sample in samples { sum += sample * sample }
        let value = (sum / Float(samples.count)).squareRoot()
        return value.isFinite ? value : 0
    }

    /// Un RMS en nivel 0…1 (escala en decibelios entre `floorDecibels` y `ceilingDecibels`).
    public static func normalized(rms: Float) -> Float {
        guard rms.isFinite, rms > 0 else { return 0 }
        let decibels = 20 * log10(rms)
        return min(1, max(0, (decibels - floorDecibels) / (ceilingDecibels - floorDecibels)))
    }

    /// Mete el RMS de un búfer que llega a la hora `time` (s). Devuelve el nivel que toca publicar, o nil si desde la
    /// última publicación aún no ha pasado `1 / maxRate`.
    public mutating func feed(rms: Float, at time: Double) -> Float? {
        let target = Self.normalized(rms: rms)
        level += (target - level) * (target > level ? Self.attack : Self.release)
        if level < 0.001 { level = 0 }
        if let last = lastPublished, time - last < 1 / Self.maxRate { return nil }
        lastPublished = time
        return level
    }

    /// Vuelve a cero (al dejar de escuchar).
    public mutating func reset() {
        level = 0
        lastPublished = nil
    }
}

/// Las barras de voz: la altura (0…1) de cada una. Mientras Onyx habla, el dibujo de siempre (`shape`); mientras
/// escucha, ese mismo dibujo hasta donde llega la voz del dueño (`listening`): en silencio, las barras bajas y quietas.
public enum VoiceBars {
    /// La altura de las barras calladas.
    public static let silent: Double = 0.12

    /// El dibujo de la maqueta: 0,18 + 0,82·|sin(7,3 t + 0,55 i)·sin(3,1 t + 1,7 i)|.
    public static func shape(bar: Int, time: Double) -> Double {
        let i = Double(bar)
        return 0.18 + 0.82 * abs(sin(time * 7.3 + i * 0.55) * sin(time * 3.1 + i * 1.7))
    }

    /// Escuchando: de las barras calladas (voz 0) al dibujo entero (voz 1).
    public static func listening(bar: Int, time: Double, voice: Double) -> Double {
        let v = voice.isFinite ? min(1, max(0, voice)) : 0
        return silent + (shape(bar: bar, time: time) - silent) * v
    }
}
