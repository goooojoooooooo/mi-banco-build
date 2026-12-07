import Foundation

/// Lo que se pide releer del almacén: tras volver a primer plano (`scene`) o tras una consulta a un banco (`afterSync`,
/// que rehace la instantánea aunque el libro no cambie). Varias peticiones seguidas se juntan en una.
public struct ReloadRequest: Equatable, Sendable {
    public var scene: Bool
    public var afterSync: Bool

    public init(scene: Bool = false, afterSync: Bool = false) {
        self.scene = scene
        self.afterSync = afterSync
    }

    public var isEmpty: Bool { !scene && !afterSync }

    public mutating func merge(_ other: ReloadRequest) {
        scene = scene || other.scene
        afterSync = afterSync || other.afterSync
    }
}

/// Tirones, ronda 1 (C1): cuándo se puede publicar una relectura del libro hecha fuera del hilo principal. La lectura
/// tarda (se lee el almacén y se rehace la instantánea aparte); mientras tanto puede publicarse otra cosa más nueva: un
/// cambio del dueño, una llegada de pago (que se anuncia ya y se publica 0,56 s después) u otra relectura. Una lectura
/// solo se publica si sigue siendo de la ÚLTIMA generación y no hay ninguna llegada esperando; si no, se tira y se
/// repite sobre lo nuevo (después de que aterrice la llegada). Así nunca se publica algo más viejo que lo que se ve.
///
/// Valor puro y sin reloj: `LedgerModel` lo lleva en el hilo principal y hace lo que devuelve.
public struct ReloadGate: Equatable, Sendable {
    /// Sube con cada cosa que se publica (relectura, cambio del dueño, llegada anunciada y aterrizada).
    public private(set) var generation = 0
    /// Hay una llegada anunciada que aún no se ha publicado.
    public private(set) var arrivalStaged = false
    /// Lo pedido que aún no se está leyendo.
    public private(set) var pending = ReloadRequest()
    /// La lectura en marcha (como mucho una) y la generación sobre la que empezó.
    public private(set) var reading: ReloadRequest?
    public private(set) var readingGeneration: Int?

    public init() {}

    /// Qué hacer a continuación: nada, o empezar a leer (con lo pedido, junto).
    public enum Step: Equatable, Sendable {
        case idle
        case read(ReloadRequest)
    }

    /// Lo que se hace con una lectura terminada.
    public enum Verdict: Equatable, Sendable {
        /// Publicarla AHORA (sin `await` de por medio): ya cuenta como la generación nueva.
        case publish
        /// Tirarla: lo que pedía vuelve a la cola y se leerá otra vez sobre lo nuevo.
        case discard
    }

    /// Alguien pide releer. Si no hay ninguna lectura en marcha ni llegada esperando, se empieza ya.
    public mutating func request(_ request: ReloadRequest) -> Step {
        pending.merge(request)
        return startIfPossible()
    }

    /// Lo que sale de terminar una lectura: qué hacer con ella y qué hacer después.
    public struct Outcome: Equatable, Sendable {
        public let verdict: Verdict
        public let next: Step

        public init(_ verdict: Verdict, _ next: Step) {
            self.verdict = verdict
            self.next = next
        }
    }

    /// La lectura en marcha terminó (y, si tocaba, ya esperó a que acabara la entrada de Inicio).
    public mutating func readFinished() -> Outcome {
        guard let started = readingGeneration, let request = reading else { return Outcome(.discard, startIfPossible()) }
        reading = nil
        readingGeneration = nil
        if started == generation && !arrivalStaged {
            generation += 1
            return Outcome(.publish, startIfPossible())
        }
        pending.merge(request)
        return Outcome(.discard, startIfPossible())
    }

    /// La lectura en marcha ya terminó pero aún no se ha publicado (espera a que acabe la entrada de Inicio) y llega otra
    /// petición: esa lectura se deja sin publicar y se lee otra vez, ya con lo nuevo. Así, durante la entrada, todo lo que
    /// llegue se publica UNA sola vez al acabar.
    public mutating func abandonReadAndRequest(_ request: ReloadRequest) -> Step {
        if let reading { pending.merge(reading) }
        reading = nil
        readingGeneration = nil
        pending.merge(request)
        return startIfPossible()
    }

    /// ¿Seguiría valiendo la lectura en marcha si terminara ahora? (Para no esperar en balde a publicarla.)
    public var readingIsCurrent: Bool {
        readingGeneration == generation && !arrivalStaged
    }

    /// Se ha publicado algo en el hilo principal (un cambio del dueño, una relectura síncrona): sube la generación. Una
    /// publicación así deja sin efecto la llegada que esperaba (ya está en lo publicado, que se leyó del almacén).
    public mutating func published() -> Step {
        generation += 1
        arrivalStaged = false
        return startIfPossible()
    }

    /// Tirones 2 (punto 4): un cambio del dueño se publica en el hilo principal en el acto (como `published`) y su
    /// instantánea entera se hace aparte. Devuelve también la generación de ese cambio: esa instantánea solo se publica
    /// si sigue siendo la última (`editBuildLands`).
    public mutating func editPublished() -> (step: Step, token: Int) {
        let step = published()
        return (step, generation)
    }

    /// ¿Se puede publicar ya la instantánea entera del cambio `token`? Solo si nada se ha publicado después (otro cambio,
    /// una relectura, una llegada anunciada o aterrizada) y no hay ninguna llegada esperando.
    public func editBuildLands(_ token: Int) -> Bool {
        token == generation && !arrivalStaged
    }

    /// La instantánea del cambio se publicó: como todo lo que se publica, sube la generación (una lectura empezada antes
    /// se tira y se repite: nunca puede tapar lo publicado).
    public mutating func editBuildLanded() -> Step {
        generation += 1
        return startIfPossible()
    }

    /// Se anuncia una llegada: lo que se esté leyendo ya es viejo y nada se publica hasta que aterrice.
    public mutating func arrivalAnnounced() {
        generation += 1
        arrivalStaged = true
    }

    /// La llegada se publicó.
    public mutating func arrivalLanded() -> Step {
        generation += 1
        arrivalStaged = false
        return startIfPossible()
    }

    /// Ronda 1 (I1): cuánto se aplaza la PUBLICACIÓN de lo leído mientras Inicio se monta: lo que dura su entrada, y nada
    /// con Reducir movimiento o solo fundidos (no hay entrada por capas que proteger). La lectura nunca se aplaza.
    public static func entranceHold(entranceSeconds: Double, fadesOnly: Bool) -> Double {
        fadesOnly ? 0 : max(0, entranceSeconds)
    }

    /// Ronda 1 (I1): ¿espera esta lectura ya hecha a que acabe la entrada antes de publicarse? Solo si trae algo que
    /// publicar, sigue valiendo y la entrada no ha acabado; nunca si ha cambiado el día (no se monta Inicio con el «Hoy»
    /// de ayer ni se deja así a mitad de la entrada).
    public func waitsForEntrance(publishesSomething: Bool, dayChanged: Bool, entranceEndsIn seconds: Double?) -> Bool {
        guard publishesSomething, !dayChanged, readingIsCurrent, let seconds else { return false }
        return seconds > 0
    }

    private mutating func startIfPossible() -> Step {
        guard readingGeneration == nil, !arrivalStaged, !pending.isEmpty else { return .idle }
        let request = pending
        pending = ReloadRequest()
        reading = request
        readingGeneration = generation
        return .read(request)
    }
}
