import ActivityKit
import Foundation

/// Compartido por la app (que la inicia) y la extensión de widgets (que la dibuja).
struct MovementActivityAttributes: ActivityAttributes {
    /// Señal Darwin ligera (sin datos) cuando el botón `×` de la Isla Dinámica o pantalla bloqueada cierra la actividad.
    static let didEndDarwinName = "com.mibanco.liveActivityDidEnd.darwin"

    /// URL interna al tocar la Isla Dinámica o la tarjeta en pantalla bloqueada: abre Onyx y quita la Live Activity.
    static var tapURL: URL? {
        var c = URLComponents()
        c.scheme = "mibanco"
        c.host = "live-activity"
        return c.url
    }

    static func isTapURL(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "mibanco" && url.host?.lowercased() == "live-activity"
    }

    struct ContentState: Codable, Hashable, Sendable {
        var bank: String
        var balanceCents: Int?
        /// true = `balanceCents` es una estimación (saldo a mano más movimientos), no el que dio el banco.
        var estimated: Bool
        /// Opcional (SEC-06): nil cuando se compone o se actualiza con el ojo cerrado para no guardar importes.
        /// Compatible con estados previos que lo guardaban como `Int`.
        var lastAmountCents: Int?
        var merchant: String?
        var kind: String
        var totalCents: Int?
        /// Título del aviso (ya redactado), para que el widget no reconstruya el texto.
        var title: String
        /// Titanio (añadido): dominio del logo del comercio si va dentro de la app. Opcional, así que un estado
        /// antiguo sin esta clave se sigue leyendo (nil = ficha del banco).
        var logoDomain: String? = nil
        /// I-2: el ojo de la app estaba cerrado: la Live Activity dibuja máscaras («•••,•• €») y VoiceOver dice
        /// «importe oculto». Opcional: un estado viejo sin esta clave se sigue leyendo (nil = abierto, como antes).
        var hidden: Bool? = nil
        /// SEC-06: indica si había saldo configurado cuando `balanceCents` se omite con el ojo cerrado.
        var hasBalance: Bool? = nil
        /// La contraparte es una persona: con el ojo cerrado no se guarda su nombre (`merchant` = nil) y se dice «Ingreso
        /// de una persona» / «Pago a una persona». Opcional: un estado viejo sin la clave se sigue leyendo.
        var person: Bool? = nil
        /// La contraparte es una tienda (`lockScreenCounterparty`): solo entonces el nombre sigue con el ojo cerrado.
        /// nil = estado de una versión anterior (se cierra al sincronizar el ojo si lleva nombre).
        var shop: Bool? = nil
        /// Gastado hoy (céntimos; nil con el ojo cerrado) y si hoy hubo gasto (para pintar máscara sin cifras).
        var todaySpentCents: Int? = nil
        var hasTodaySpent: Bool? = nil
        /// Compras este mes en ese comercio (número + importe; `monthCents` es nil con el ojo cerrado).
        var monthCount: Int? = nil
        var monthCents: Int? = nil
        /// true si hay más de un banco con saldo configurado (permite enseñar «En tus cuentas» también enmascarado).
        var hasMultipleBalances: Bool? = nil
    }
}
