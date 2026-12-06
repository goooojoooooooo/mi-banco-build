import Synchronization

/// Tirones 2, ronda 2 (regla 7): lo que se mueve en la pantalla, para que la construcción en reposo (`IdleWarmup`) no
/// corra un trozo con algo moviéndose (lo congelaría hasta ~12 fotogramas a 120 Hz).
///
/// Tres contadores que solo suben, siempre (también en Release) y sin registrar nada: cada lectura publicada de la
/// inclinación, cada fotograma de una cifra que rueda y cada fotograma de cualquier otra animación continua o por
/// fotogramas clave (brillo del esqueleto, anillos, latidos, la llegada de un movimiento). `IdleWarmup` los lee en cada
/// fotograma suyo: si uno cambió, algo se movió ahora. Apuntar es una suma atómica: sirve desde cualquier cierre de
/// dibujo, aislado o no.
enum ScreenMotion {
    enum Kind: Sendable { case tilt, roll, animation }

    private static let tilts = Atomic<Int>(0)
    private static let rolls = Atomic<Int>(0)
    private static let animations = Atomic<Int>(0)

    /// Algo de este tipo se ha movido (una lectura de la inclinación, un fotograma). Desde un cierre de dibujo, solo con
    /// `when` cierto: el cierre de una `TimelineView` en pausa o de un `keyframeAnimator` quieto también se llama cada vez
    /// que se evalúa la vista, y eso no es un fotograma de una animación en marcha. Cada sitio dice cuándo lo es: su
    /// `TimelineView` no está en pausa, o su valor no es el de reposo (el de antes de empezar y el de al acabar).
    static func note(_ kind: Kind, when moving: Bool = true) {
        guard moving else { return }
        // `Atomic` no se copia: cada rama usa el suyo directamente.
        switch kind {
        case .tilt: _ = tilts.add(1, ordering: .relaxed)
        case .roll: _ = rolls.add(1, ordering: .relaxed)
        case .animation: _ = animations.add(1, ordering: .relaxed)
        }
    }

    /// Cuántas veces se ha apuntado este tipo desde el arranque.
    static func count(_ kind: Kind) -> Int {
        switch kind {
        case .tilt: tilts.load(ordering: .relaxed)
        case .roll: rolls.load(ordering: .relaxed)
        case .animation: animations.load(ordering: .relaxed)
        }
    }
}
