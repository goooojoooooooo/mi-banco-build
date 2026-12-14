import Foundation
import MiBancoCore

/// Rechaza cualquier redirección HTTP 3xx para no reenviar cabeceras `Authorization` ni seguir destinos inesperados.
private final class NoRedirectDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

/// Transporte HTTP real. Sesión efímera: sin caché, sin cookies, sin credenciales en disco,
/// sin redirecciones automáticas y con tope de tamaño de respuesta en streaming (SEC-09).
struct URLSessionTransport: HTTPTransport {
    private static let noRedirectDelegate = NoRedirectDelegate()
    /// Sesión efímera compartida (sin caché ni cookies) para no filtrar instancias/colas en cada sincronización.
    private static let sharedSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 60
        return URLSession(configuration: configuration)
    }()
    private let session: URLSession
    private let maxResponseBytes: Int

    init() {
        self.init(protocolClasses: nil, maxResponseBytes: BankingConstants.maxResponseBytes)
    }

    #if DEBUG
    /// Solo para la autoprueba DEBUG (`BankingSelfTest`): permite inyectar un `URLProtocol` controlado y probar el tope.
    init(protocolClasses: [AnyClass], maxResponseBytes: Int = BankingConstants.maxResponseBytes) {
        self.init(protocolClasses: Optional(protocolClasses), maxResponseBytes: maxResponseBytes)
    }
    #endif

    private init(protocolClasses: [AnyClass]?, maxResponseBytes: Int) {
        if let protocolClasses {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.urlCache = nil
            configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            configuration.httpCookieStorage = nil
            configuration.httpShouldSetCookies = false
            configuration.timeoutIntervalForRequest = 30
            configuration.timeoutIntervalForResource = 60
            configuration.protocolClasses = protocolClasses
            session = URLSession(configuration: configuration)
        } else {
            session = Self.sharedSession
        }
        self.maxResponseBytes = maxResponseBytes
    }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        var urlRequest = URLRequest(url: request.url)
        urlRequest.httpMethod = request.method
        urlRequest.httpBody = request.body
        urlRequest.httpShouldHandleCookies = false
        urlRequest.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        for (name, value) in request.headers.sorted(by: { $0.key < $1.key }) {
            urlRequest.setValue(value, forHTTPHeaderField: name)
        }
        do {
            let (bytes, response) = try await session.bytes(for: urlRequest, delegate: Self.noRedirectDelegate)
            guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            if (300..<400).contains(http.statusCode) {
                return HTTPResponse(status: http.statusCode, body: Data())
            }
            let data: Data
            do {
                data = try await collectCapped(
                    bytes,
                    expectedLength: response.expectedContentLength,
                    limit: maxResponseBytes
                )
            } catch CappedDownloadError.tooLarge {
                throw URLError(.dataLengthExceedsMaximum)
            } catch {
                // Las cabeceras ya llegaron: la consulta llegó al banco aunque el cuerpo falle (`ReachRecorder`).
                throw responseBodyFailure(error)
            }
            return HTTPResponse(status: http.statusCode, body: data)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        }
    }
}
