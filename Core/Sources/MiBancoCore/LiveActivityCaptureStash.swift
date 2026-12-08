/// Ronda 2 (I-3): qué recuerda la Live Activity mientras se graba la pantalla y qué vuelve al acabar. Puro y genérico
/// (el estado real, `MovementActivityAttributes.ContentState`, vive en la app) para poder probarlo sin ActivityKit.
///
/// Invariante: al acabar la grabación, una actividad enseña las cifras que son las de AHORA o ninguna; nunca unas viejas.
/// Solo en memoria: nunca se guarda.
public struct LiveActivityCaptureStash<State: Equatable & Sendable>: Sendable {
    public struct Entry: Equatable, Sendable {
        /// El estado con cifras que tendría la actividad con el ojo abierto; nil = no se puede garantizar: vuelve sin cifras.
        public var open: State?
        /// El estado con máscaras que se le puso (o que tiene tras la última actualización durante la grabación).
        public var masked: State
    }

    /// Qué hacer con una actividad al acabar la grabación.
    public enum Restore: Equatable, Sendable {
        /// Volver a este estado con cifras (las de ahora).
        case figures(State)
        /// No volver a ningún estado guardado: la sincronización del ojo la deja abierta y sin cifras.
        case noFigures
    }

    public private(set) var entries: [String: Entry] = [:]

    public init() {}

    /// Al empezar la grabación: el estado con cifras que tenía la actividad antes de taparla. Si ya hay entrada (un
    /// movimiento mostrado entre la lectura de antes y el tapado), manda esa, que es más nueva.
    public mutating func captureStarted(id: String, open: State, masked: State) {
        guard entries[id] == nil else { return }
        entries[id] = Entry(open: open, masked: masked)
    }

    /// Un movimiento nuevo mostrado durante la grabación: su versión con cifras (nil si el ojo del dueño está cerrado).
    public mutating func shown(id: String, open: State?, masked: State) {
        entries[id] = Entry(open: open, masked: masked)
    }

    /// Una actualización durante la grabación: `apply` hace en el estado con cifras lo mismo que habría hecho con el ojo
    /// abierto; `masked` es el estado con máscaras que queda (puede ser idéntico al de antes).
    /// Seguridad pro (N-1): si aún no había entrada (corrección entre la lectura inicial y `captureStarted`), se apunta
    /// una entrada sin cifras para que `captureStarted` no la pise con las cifras viejas.
    public mutating func updated(id: String, masked: State, apply: (State) -> State) {
        guard var entry = entries[id] else {
            entries[id] = Entry(open: nil, masked: masked)
            return
        }
        entry.open = entry.open.map(apply)
        entry.masked = masked
        entries[id] = entry
    }

    /// El dueño cerró el ojo durante la grabación: cerrar el ojo borra las cifras (SEC-06), también las de aquí.
    public mutating func ownerClosedEye() {
        for id in entries.keys { entries[id]?.open = nil }
    }

    /// Al acabar la grabación, para una actividad que sigue en pantalla con `current`. Quita su entrada.
    public mutating func captureEnded(id: String, current: State, eyeClosed: Bool) -> Restore {
        guard let entry = entries.removeValue(forKey: id) else { return .noFigures }
        guard !eyeClosed, current == entry.masked, let open = entry.open else { return .noFigures }
        return .figures(open)
    }

    /// Olvida todo (al acabar la grabación, lo que ya no está en pantalla).
    public mutating func removeAll() { entries = [:] }
}
