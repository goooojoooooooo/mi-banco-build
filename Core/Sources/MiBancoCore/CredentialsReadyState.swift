import Foundation

/// Fluidez pro (punto 3): estado en memoria de si existen credenciales bancarias listas en el Llavero.
/// Solo guarda un booleano (nunca material criptográfico ni identificadores) para que ninguna vista ni `BankSync.isEnabled`
/// haga consultas IPC síncronas al Llavero en `body`. Se carga aparte al arrancar y se actualiza al guardar o borrar.
public final class CredentialsReadyState: @unchecked Sendable {
    private let lock = NSLock()
    private var ready: Bool
    private var loaded: Bool
    private var generation = 0

    public init(initial: Bool = false, loaded: Bool = false) {
        self.ready = initial
        self.loaded = loaded
    }

    public var isReady: Bool {
        lock.lock()
        defer { lock.unlock() }
        return ready
    }

    /// Indica si la bandera ya fue inicializada al menos una vez desde el Llavero o por guardar/borrar.
    public var isLoaded: Bool {
        lock.lock()
        defer { lock.unlock() }
        return loaded
    }

    /// Toma la generación actual antes de consultar el Llavero fuera del lock (evita que un arranque tardío pise `save`).
    public func beginRefresh() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return generation
    }

    /// Aplica el resultado del Llavero solo si nadie guardó ni borró credenciales mientras duraba la consulta.
    @discardableResult
    public func finishRefresh(_ value: Bool, expectedGeneration: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if generation == expectedGeneration {
            ready = value
            loaded = true
        }
        return ready
    }

    /// Actualiza desde una lectura del Llavero hecha fuera del hilo principal.
    @discardableResult
    public func refresh(using probe: () -> Bool) -> Bool {
        let token = beginRefresh()
        let value = probe()
        return finishRefresh(value, expectedGeneration: token)
    }

    public func markSaved() {
        set(true)
    }

    public func markCleared() {
        set(false)
    }

    public func set(_ value: Bool) {
        lock.lock()
        generation &+= 1
        ready = value
        loaded = true
        lock.unlock()
    }
}
