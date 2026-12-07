import Foundation

/// Fluidez pro (punto 3): estado en memoria de si existen credenciales bancarias listas en el Llavero.
/// Solo guarda un booleano (nunca material criptográfico ni identificadores) para que ninguna vista ni `BankSync.isEnabled`
/// haga consultas IPC síncronas al Llavero en `body`. Se carga aparte al arrancar y se actualiza al guardar o borrar.
public final class CredentialsReadyState: @unchecked Sendable {
    private let lock = NSLock()
    private var ready: Bool

    public init(initial: Bool = false) {
        self.ready = initial
    }

    public var isReady: Bool {
        lock.lock()
        defer { lock.unlock() }
        return ready
    }

    /// Actualiza desde una lectura del Llavero hecha fuera del hilo principal.
    @discardableResult
    public func refresh(using probe: () -> Bool) -> Bool {
        let value = probe()
        set(value)
        return value
    }

    public func markSaved() {
        set(true)
    }

    public func markCleared() {
        set(false)
    }

    public func set(_ value: Bool) {
        lock.lock()
        ready = value
        lock.unlock()
    }
}
