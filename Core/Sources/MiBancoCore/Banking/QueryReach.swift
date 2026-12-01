import Foundation

// Saldo 2 ronda 2 (N1): una consulta al banco son varias peticiones (saldos y movimientos de cada cuenta). Solo se
// olvida del límite diario (no gasta) si NINGUNA petición recibió respuesta y el fallo es de los que no pueden haber
// salido del iPhone. En la duda, cuenta.

/// ¿Es un error de red que no pudo llegar a salir del iPhone? Sin conexión, sin DNS, sin poder abrir la conexión, roaming
/// o datos desactivados. Un timeout, una conexión perdida a medias o cualquier otro error pueden haber llegado: no.
public func errorNeverLeftDevice(_ error: Error) -> Bool {
    guard let urlError = error as? URLError else { return false }
    switch urlError.code {
    case .notConnectedToInternet, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed,
         .internationalRoamingOff, .dataNotAllowed:
        return true
    default:
        return false
    }
}

/// ¿Llegó (o pudo llegar) la consulta al banco? `answered`: alguna petición recibió respuesta HTTP (la que sea, aunque
/// solo llegaran las cabeceras).
/// `failure`: el error de red con que acabó (`nil` si no hubo).
public func queryReachedBank(answered: Bool, failure: Error?) -> Bool {
    if answered { return true }
    guard let failure else { return true }
    return !errorNeverLeftDevice(failure)
}

/// El banco respondió (llegaron las cabeceras HTTP) y el cuerpo falló después: la consulta llegó al banco aunque el
/// fallo del cuerpo sea de los que «no salen del iPhone» (sin red a mitad de la descarga). El cliente lo trata como
/// cualquier otro fallo de red (`BankingClientError.offline`).
public struct ResponseBodyFailure: Error {
    public let underlying: any Error
}

/// El error con que el transporte acaba cuando el cuerpo falla DESPUÉS de recibir las cabeceras. Una cancelación sigue
/// siendo una cancelación.
public func responseBodyFailure(_ error: Error) -> Error {
    if error is CancellationError { return error }
    if let urlError = error as? URLError, urlError.code == .cancelled { return error }
    return ResponseBodyFailure(underlying: error)
}

/// Transporte que envuelve al de verdad y apunta si la consulta pudo llegar al banco. Uno por consulta.
public actor ReachRecorder: HTTPTransport {
    private let inner: any HTTPTransport
    /// Alguna petición recibió respuesta (al menos las cabeceras).
    public private(set) var answered = false
    private var uncertainFailure = false

    public init(_ inner: any HTTPTransport) {
        self.inner = inner
    }

    public func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        do {
            let response = try await inner.send(request)
            answered = true
            return response
        } catch let failure as ResponseBodyFailure {
            // Llegaron las cabeceras: el banco respondió.
            answered = true
            throw failure
        } catch let tooLarge as URLError where tooLarge.code == .dataLengthExceedsMaximum {
            // El tope de tamaño salta con las cabeceras (Content-Length) o a mitad del cuerpo: también respondió.
            answered = true
            throw tooLarge
        } catch {
            if queryReachedBank(answered: false, failure: error) { uncertainFailure = true }
            throw error
        }
    }

    /// `false` solo si ninguna petición tuvo respuesta y todos los fallos fueron de los que no salen del iPhone.
    public var mayHaveReachedBank: Bool { answered || uncertainFailure }
}
