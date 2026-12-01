import Foundation
import Synchronization

/// Memoria de una función PURA de texto (mismo texto, mismo resultado, siempre): el nombre normalizado de un comercio, su
/// dominio del directorio, su categoría por palabras clave. La instantánea de Inicio las pide miles de veces por
/// reconstrucción para unas pocas decenas o cientos de comercios distintos (Tirones: con 1.660 movimientos, la categoría
/// costaba más de medio segundo en Linux); así cada texto se calcula una vez por proceso.
/// Segura entre hilos (`Mutex`) y acotada: al llegar a `limit` entradas se vacía y vuelve a empezar.
final class PureMemo<Key: Hashable & Sendable, Value: Sendable>: Sendable {
    private let storage = Mutex<[Key: Value]>([:])
    private let limit: Int

    init(limit: Int) {
        self.limit = limit
    }

    func value(for key: Key, compute: (Key) -> Value) -> Value {
        if !PureMemoSwitch.bypass, let hit = storage.withLock({ $0[key] }) { return hit }
        let value = compute(key)
        if PureMemoSwitch.bypass { return value }
        storage.withLock { table in
            if table.count >= limit { table.removeAll(keepingCapacity: true) }
            table[key] = value
        }
        return value
    }
}

/// Para las pruebas de equivalencia: dentro de `PureMemoSwitch.$bypass.withValue(true) { … }` ninguna memoria lee ni
/// guarda nada y todo se calcula como antes de existir (solo afecta a la tarea que lo pide).
enum PureMemoSwitch {
    @TaskLocal static var bypass = false
}

/// Clave de una función de texto con el indicador de compra en tienda y el de código de comercio
/// (`merchantDomain(for:cleaned:unpeeled:isShop:hasMCC:)`).
struct MerchantShopKey: Hashable, Sendable {
    let text: String
    let isShop: Bool
    let hasMCC: Bool
}
