import Foundation

/// Tirones 2, ronda 2 (punto 5): un cambio del dueño se ve en el acto (en memoria) y se ESCRIBE aparte, en serie, fuera
/// del hilo principal: leer `ledger.json`, decodificarlo, aplicar el cambio, codificarlo y escribirlo costaba en el hilo
/// principal más que un fotograma con un libro de meses.
///
/// - Una sola cola en serie para todo lo que la app lee y escribe del libro: lo que se lee después de un cambio ya lo
///   lleva escrito (`load` y `update` esperan a los cambios en cola).
/// - Cada cambio se aplica UNA vez al libro guardado, sobre lo que haya en ese momento: si la extensión de avisos
///   escribió entre medias, el resultado lleva las dos cosas (lo junta `FileStore.update`, coordinado).
/// - Lo que se publica al acabar lo decide `StoreWriteLanding`: solo el resultado del último cambio en cola (los de antes
///   ya van dentro de ese).
public final class LedgerWriteQueue: Sendable {
    public let store: FileStore
    private let queue = DispatchQueue(label: "libro.escritura", qos: .userInitiated)

    public init(store: FileStore) {
        self.store = store
    }

    /// Aplica `body` al libro guardado, aparte y en orden; `done` recibe lo que quedó guardado (en la cola, no en el hilo
    /// principal).
    public func enqueue(_ body: @escaping @Sendable (inout Ledger) -> Void,
                        done: @escaping @Sendable (Result<LedgerState, Error>) -> Void) {
        queue.async { [store] in
            done(Result {
                try store.update { ledger -> LedgerState in
                    body(&ledger)
                    return ledger.state
                }
            })
        }
    }

    /// Lee el libro guardado después de los cambios en cola.
    public func load() throws -> LedgerState {
        try queue.sync { try store.load() }
    }

    /// Un cambio que necesita su resultado ya (espera a los de la cola y va detrás).
    public func update<T>(_ body: (inout Ledger) -> T) throws -> T {
        try queue.sync { try store.update(body) }
    }

    /// Espera a que se escriban los cambios en cola (al pasar a segundo plano y en las pruebas).
    public func drain() {
        queue.sync {}
    }
}

/// Qué escritura aparte se publica al acabar: solo la del ÚLTIMO cambio pedido. Las anteriores ya están dentro de esa
/// (la cola va en serie y cada una parte de lo guardado por la anterior); publicarlas haría retroceder lo que se ve a un
/// estado sin los cambios que vinieron después. Valor puro, en el hilo principal.
public struct StoreWriteLanding: Equatable, Sendable {
    /// Cambios pedidos y escrituras terminadas (en orden).
    public private(set) var submitted = 0
    public private(set) var finished = 0

    public init() {}

    /// Hay escrituras en cola o en marcha.
    public var hasPending: Bool { finished < submitted }

    /// Se pide un cambio: su número.
    public mutating func submit() -> Int {
        submitted += 1
        return submitted
    }

    /// Terminó la escritura `ticket`. ¿Se publica lo que dejó guardado? Solo si es la del último cambio pedido.
    public mutating func finish(_ ticket: Int) -> Bool {
        finished = max(finished, ticket)
        return ticket == submitted
    }
}
