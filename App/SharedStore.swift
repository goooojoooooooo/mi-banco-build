import Foundation
import MiBancoCore

/// Un único sitio donde se decide la carpeta del libro mayor (app e intents).
enum SharedStore {
    enum Location: Sendable { case appGroup, appFolder }

    static let baseGroupID = "group.com.mibanco.shared"

    /// Se resuelve una vez por proceso, en el primer uso (la app o un intent, lo que llegue antes).
    private static let resolved: (directory: URL, location: Location) = resolve()

    static var location: Location { resolved.location }

    static func make() -> FileStore {
        FileStore(directory: resolved.directory)
    }

    static func makePortfolioStore() -> PortfolioStore {
        PortfolioStore(directory: resolved.directory)
    }

    static func makeAssistantPreferencesStore() -> AssistantPreferencesStore {
        AssistantPreferencesStore(directory: resolved.directory)
    }

    static func makePendingMovesStore() -> PendingMovesStore {
        PendingMovesStore(directory: resolved.directory)
    }

    static func makeNyxMemoryStore() -> NyxMemoryStore {
        NyxMemoryStore(directory: resolved.directory)
    }

    /// Prueba los grupos posibles en orden y se queda con el primero que el sistema concede.
    /// Si ninguno existe, usa la carpeta privada de la app a propósito: en el Plan 1 solo la app lee el libro.
    private static func resolve() -> (directory: URL, location: Location) {
        let info = Bundle.main.infoDictionary ?? [:]
        let fileManager = FileManager.default
        for id in candidateGroupIDs(infoDictionary: info, teamID: embeddedTeamID()) {
            if let url = fileManager.containerURL(forSecurityApplicationGroupIdentifier: id) {
                migrateIfNeeded(to: url)
                return (url, .appGroup)
            }
        }
        return (URL.applicationSupportDirectory, .appFolder)
    }

    /// Todos los `ALTAppGroups` (el primero, el que elige Core), el id base y el id base con el Team ID.
    static func candidateGroupIDs(infoDictionary: [String: Any], teamID: String?) -> [String] {
        var ids = [resolveAppGroupID(infoDictionary: infoDictionary, fallback: baseGroupID)]
        ids += (infoDictionary["ALTAppGroups"] as? [String]) ?? []
        ids.append(baseGroupID)
        if let teamID, !teamID.isEmpty { ids.append("\(baseGroupID).\(teamID)") }
        var seen = Set<String>()
        return ids.filter { seen.insert($0).inserted }
    }

    /// Team ID del perfil con el que se firmó la app (`TeamIdentifier` del plist dentro de `embedded.mobileprovision`).
    private static func embeddedTeamID() -> String? {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url),
              let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex),
              let plist = try? PropertyListSerialization.propertyList(
                  from: data.subdata(in: start.lowerBound..<end.upperBound), format: nil) as? [String: Any],
              let teams = plist["TeamIdentifier"] as? [String] else { return nil }
        return teams.first
    }

    /// Una sola vez: migra los ficheros heredados de la carpeta privada al grupo y borra el origen huérfano
    /// solo cuando es idéntico o anterior al destino; si el origen es más nuevo y válido, aparta el destino antiguo
    /// en un respaldo protegido antes de promover el más nuevo (I-1: nunca pierde ninguno de los dos).
    private static func migrateIfNeeded(to groupDirectory: URL) {
        migrateLegacyStoreFiles(from: URL.applicationSupportDirectory, to: groupDirectory)
    }
}

/// Aviso ligero entre procesos (solo señal sin datos ni importes) para que `LedgerModel` recargue al instante
/// si un Atajo o actualización en segundo plano escribe `ledger.json` desde otro proceso.
enum LedgerDarwinSignal {
    private static let ingestName = "com.mibanco.ledgerDidChange.darwin"
    private static let syncName = "com.mibanco.ledgerDidSync.darwin"

    private final class EchoGate: @unchecked Sendable {
        private let lock = NSLock()
        private var installed = false
        private var pending = false

        func markInstalled() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            guard !installed else { return false }
            installed = true
            pending = false
            return true
        }

        func markLocalPost() {
            lock.lock()
            // Solo arma el eco si el observador Darwin ya está instalado; Bool coalescea múltiples avisos como notifyd.
            if installed { pending = true }
            lock.unlock()
        }

        func consumeLocalEcho() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            guard pending else { return false }
            pending = false
            return true
        }
    }

    private static let ingestGate = EchoGate()
    private static let syncGate = EchoGate()

    /// Publica en este proceso y avisa a otros procesos (sin duplicar el eco en el proceso emisor).
    static func notifyIngest() {
        NotificationCenter.default.post(name: .ledgerDidChange, object: nil)
        ingestGate.markLocalPost()
        post(ingestName)
    }

    /// Publica en este proceso y avisa a otros procesos tras una consulta al banco.
    static func notifySync() {
        NotificationCenter.default.post(name: .ledgerDidSyncFromBank, object: nil)
        syncGate.markLocalPost()
        post(syncName)
    }

    private static func post(_ name: String) {
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        CFNotificationCenterPostNotification(center, CFNotificationName(name as CFString), nil, nil, true)
    }

    @MainActor
    static func installObserver() {
        let installedIngest = ingestGate.markInstalled()
        let installedSync = syncGate.markInstalled()
        guard installedIngest || installedSync else { return }
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        if installedIngest {
            CFNotificationCenterAddObserver(
                center,
                nil,
                { _, _, _, _, _ in
                    guard !LedgerDarwinSignal.ingestGate.consumeLocalEcho() else { return }
                    DispatchQueue.main.async {
                        NotificationCenter.default.post(name: .ledgerDidChange, object: nil)
                    }
                },
                ingestName as CFString,
                nil,
                .deliverImmediately
            )
        }
        if installedSync {
            CFNotificationCenterAddObserver(
                center,
                nil,
                { _, _, _, _, _ in
                    guard !LedgerDarwinSignal.syncGate.consumeLocalEcho() else { return }
                    DispatchQueue.main.async {
                        NotificationCenter.default.post(name: .ledgerDidSyncFromBank, object: nil)
                    }
                },
                syncName as CFString,
                nil,
                .deliverImmediately
            )
        }
    }
}
