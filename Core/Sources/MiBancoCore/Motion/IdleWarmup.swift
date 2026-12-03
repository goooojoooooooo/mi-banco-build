import Foundation

/// Tirones 2, ronda 2 («construir antes, en reposo»): la primera vez que SwiftUI y UIKit construyen la pantalla de un
/// banco, la pestaña Gasto o las piezas de guardar un presupuesto, el hilo principal se para 200–400 ms (búsqueda de
/// conformidades, enlace perezoso, el primer estado de render). Ese coste se paga ANTES, en trozos, cuando la app está
/// quieta: cada trozo monta una pieza fuera de la vista en su propio fotograma y la quita en el siguiente.
///
/// Aquí, sin reloj ni vistas, las dos decisiones: si ahora se puede correr un trozo (`IdleWarmPolicy`) y qué hace cada
/// fotograma la secuencia de trozos (`IdleWarmSequence`). La app las lleva en el hilo principal y hace lo que dicen.

/// Lo que la app sabe en cada fotograma para decidir si un trozo puede correr.
public struct IdleWarmInputs: Equatable, Sendable {
    /// La carcasa está quieta: sin bloqueo, sin su fundido, sin arranque ni marca que vuela, sin tapa, escena activa.
    public var shellSettled: Bool
    /// Inicio ya se montó (al menos una vez) y su entrada por capas terminó.
    public var homeEntranceOver: Bool
    /// Segundos desde que terminó la última entrada de Inicio (al arrancar o al desbloquear); `nil` si no se sabe.
    public var sinceHomeEntrance: Double?
    /// Dedos en la pantalla ahora.
    public var fingersDown: Int
    /// Segundos desde que se levantó el último dedo (`nil` si no ha habido ningún toque).
    public var sinceLastTouch: Double?
    /// Alguna lista se está arrastrando o sigue deslizándose por inercia.
    public var scrolling: Bool
    /// Una tarjeta vuela del abanico a la cabecera del banco (pedida y sin aterrizar).
    public var cardFlying: Bool
    /// La hoja única está abierta (o abriéndose).
    public var sheetOpen: Bool
    /// Segundos que le quedan a la última transición propia (entrada de pestaña, aterrizaje de la tarjeta, hoja que se
    /// abre o se cierra); 0 si no hay ninguna.
    public var transitionLeft: Double
    /// Segundos desde la última lectura publicada de la inclinación (la tarjeta de delante se mueve con el iPhone en
    /// la mano, sin tocar); `nil` si no se ha publicado ninguna.
    public var sinceTilt: Double?
    /// Segundos desde el último fotograma de una cifra que rueda (`RollingAmount`); `nil` si ninguna ha rodado.
    public var sinceRoll: Double?
    /// Segundos desde el último fotograma de cualquier otra animación continua o por fotogramas clave en pantalla
    /// (brillo del esqueleto, anillos, latidos, la llegada de un movimiento); `nil` si ninguna.
    public var sinceAnimation: Double?

    public init(shellSettled: Bool = false, homeEntranceOver: Bool = false, fingersDown: Int = 0,
                sinceLastTouch: Double? = nil, scrolling: Bool = false, cardFlying: Bool = false,
                sheetOpen: Bool = false, transitionLeft: Double = 0, sinceTilt: Double? = nil,
                sinceRoll: Double? = nil, sinceAnimation: Double? = nil, sinceHomeEntrance: Double? = nil) {
        self.shellSettled = shellSettled
        self.homeEntranceOver = homeEntranceOver
        self.sinceHomeEntrance = sinceHomeEntrance
        self.fingersDown = fingersDown
        self.sinceLastTouch = sinceLastTouch
        self.scrolling = scrolling
        self.cardFlying = cardFlying
        self.sheetOpen = sheetOpen
        self.transitionLeft = transitionLeft
        self.sinceTilt = sinceTilt
        self.sinceRoll = sinceRoll
        self.sinceAnimation = sinceAnimation
    }
}

public enum IdleWarmPolicy {
    /// Tras levantar el dedo, lo que tarda en asentarse lo que lanzó el toque (el abanico que se abre, el teclado que
    /// sube): hasta entonces no se corre ningún trozo.
    public static let quietAfterTouch = 0.5
    /// Tras la entrada de Inicio (al arrancar o al desbloquear), lo que se deja Inicio en paz antes del primer trozo: son
    /// los segundos en que más se mira y se toca (un trozo que empezó antes de que llegue el dedo no se puede parar), y
    /// los que miden las pruebas de Inicio tras el bloqueo (3 s desde que se destapa; la entrada acaba hacia 1–1,5 s).
    public static let restAfterHomeEntrance = 2.0

    /// ¿Puede correr un trozo ahora? Solo con la carcasa quieta y la entrada de Inicio terminada, sin dedos en la
    /// pantalla ni lista en movimiento, sin vuelo, hoja ni transición propia en curso, y pasado `quietAfterTouch` desde
    /// el último toque. Y con NADA moviéndose en la pantalla (ronda 2, regla 7): ni la inclinación, ni una cifra que
    /// rueda, ni otra animación, durante `quietAfterTouch`. Un trozo de hasta 100 ms con algo moviéndose lo congelaría
    /// ~12 fotogramas a 120 Hz. Si el iPhone nunca está quieto, los trozos no corren y el coste se paga al tocar.
    public static func canRun(_ i: IdleWarmInputs) -> Bool {
        guard i.shellSettled, i.homeEntranceOver, i.fingersDown == 0, !i.scrolling, !i.cardFlying, !i.sheetOpen,
              i.transitionLeft <= 0 else { return false }
        for since in [i.sinceLastTouch, i.sinceTilt, i.sinceRoll, i.sinceAnimation] {
            if let since, since < quietAfterTouch { return false }
        }
        if let since = i.sinceHomeEntrance, since < restAfterHomeEntrance { return false }
        return true
    }
}

/// La secuencia de trozos: una pieza montada como mucho, cada una en su fotograma; en el siguiente se quita (pase lo que
/// pase: el coste ya se pagó y quitarla es lo único que queda), y entre el fin de un trozo y el siguiente hay al menos
/// un fotograma libre. Un toque (o lo que sea que haga `canRun` falso) solo aplaza los que faltan.
public struct IdleWarmSequence<Piece: Equatable & Sendable>: Equatable, Sendable {
    /// Lo que la app hace en un fotograma.
    public enum Action: Equatable, Sendable {
        /// Nada (espera a poder, o deja un fotograma libre).
        case wait
        /// Montar esta pieza (fuera de la vista).
        case mount(Piece)
        /// Quitar la pieza montada.
        case unmount(Piece)
        /// Ya no queda nada: se para.
        case finished
    }

    public private(set) var pending: [Piece]
    public private(set) var mounted: Piece?
    public private(set) var done: [Piece] = []
    /// Fotogramas libres que aún hay que dejar antes del siguiente trozo.
    private var restFrames = 0

    public init(_ pieces: [Piece]) {
        pending = pieces
    }

    public var isFinished: Bool { pending.isEmpty && mounted == nil }

    /// Un fotograma: con `canRun` (de `IdleWarmPolicy`) decide qué hacer.
    public mutating func frame(canRun: Bool) -> Action {
        if let piece = mounted {
            mounted = nil
            done.append(piece)
            restFrames = 1
            return .unmount(piece)
        }
        guard !pending.isEmpty else { return .finished }
        if restFrames > 0 {
            restFrames -= 1
            return .wait
        }
        guard canRun else { return .wait }
        let piece = pending.removeFirst()
        mounted = piece
        return .mount(piece)
    }
}
