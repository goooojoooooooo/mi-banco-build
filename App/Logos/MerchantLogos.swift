import SwiftUI
import MiBancoCore

/// Fluidez pro (punto 9): caja observable por clave para que un logo descargado o precalentado solo reevalúe
/// las filas de ese comercio o banco (nunca todas las filas visibles de la lista).
@MainActor @Observable
private final class LogoSlot {
    var image: UIImage?
    init(_ image: UIImage? = nil) { self.image = image }
}

/// Logo de cada fila. Si el directorio conoce el comercio, el del paquete (sin red). Si no, y el ajuste
/// "Descargar logos que falten" está activo, uno buscado por el dominio adivinado (ver `LogoFetcher`).
/// "No usar este logo" lo recuerda por comercio y vuelve al monograma.
@MainActor @Observable
final class MerchantLogos {
    /// Clave de @AppStorage del ajuste; sin valor guardado cuenta como desactivado (opt-in, SEC-07).
    static let downloadsKey = "logoDownloads"
    private static let blockedKey = "logoBlocked"

    private(set) var blocked: Set<String>
    /// Fluidez pro (punto 9): diccionarios `@ObservationIgnored` con una caja observable por clave (`LogoSlot`),
    /// de modo que cada descarga o precalentado invalida únicamente las filas de ese comercio o dominio.
    @ObservationIgnored private var downloadedSlots: [String: LogoSlot] = [:]
    @ObservationIgnored private var bundledSlots: [String: LogoSlot] = [:]
    @ObservationIgnored private var requested: Set<String> = []
    private let fetcher = LogoFetcher()

    /// Copia observada del ajuste (Ajustes lo guarda con @AppStorage y avisa con `setDownloadsEnabled`).
    private(set) var downloadsEnabled: Bool

    init() {
        blocked = Set(UserDefaults.standard.stringArray(forKey: Self.blockedKey) ?? [])
        downloadsEnabled = UserDefaults.standard.object(forKey: Self.downloadsKey) as? Bool
            ?? LogoCachePolicy.defaultDownloadsEnabled
        let fetcher = self.fetcher
        Task {
            #if DEBUG
            if DemoMode.isActive { return }
            #endif
            await fetcher.cleanLegacyCache()
        }
    }

    func setDownloadsEnabled(_ enabled: Bool) {
        downloadsEnabled = enabled
    }

    private func downloadedSlot(for key: String) -> LogoSlot {
        if let existing = downloadedSlots[key] { return existing }
        let slot = LogoSlot()
        downloadedSlots[key] = slot
        return slot
    }

    private func bundledSlot(for domain: String) -> LogoSlot {
        if let existing = bundledSlots[domain] { return existing }
        let slot = LogoSlot(BundledLogos.cached(domain: domain))
        bundledSlots[domain] = slot
        return slot
    }

    /// `domain`: el del directorio, ya calculado en el snapshot. Un logo bajado de internet solo se muestra
    /// en un pago en tienda (`isShop`), igual que solo para esos se busca.
    func image(merchant: String?, domain: String?, isShop: Bool) -> UIImage? {
        guard let merchant else { return nil }
        let key = normalizeMerchant(merchant)
        guard !key.isEmpty, !blocked.contains(key) else { return nil }
        if let domain {
            return bundledSlot(for: domain).image ?? BundledLogos.cached(domain: domain)
        }
        return downloadsEnabled && isShop ? downloadedSlot(for: key).image : nil
    }

    /// Solo para un PAGO EN TIENDA (`Movement.isShop`, señal positiva del aviso o Apple Pay): nunca para un
    /// envío, un ingreso o un nombre de persona. Como mucho una búsqueda por comercio y sesión; el disco recuerda
    /// aciertos y fallos definitivos entre sesiones. Solo sale el dominio adivinado ("bershka.es"): nunca importes,
    /// saldos, bancos, a quién envías dinero ni el texto del aviso.
    func requestIfNeeded(for movement: Movement, domain: String?) {
        guard movement.isShop, movement.kind == .payment, domain == nil, downloadsEnabled,
              let merchant = movement.merchant else { return }
        let key = normalizeMerchant(merchant)
        guard !key.isEmpty, !blocked.contains(key), !requested.contains(key),
              let slug = guessedLogoSlug(for: merchant) else { return }
        requested.insert(key)
        #if DEBUG
        IdleWarmup.noteSideEffect(.network)
        #endif
        Task { [weak self, fetcher] in
            guard let data = await fetcher.logo(key: key, slug: slug) else { return }
            // Fluidez pro (punto 9): decodificar fuera del hilo principal antes del primer dibujo.
            let prepared = await Task.detached(priority: .utility) {
                guard let decoded = UIImage(data: data) else { return nil as UIImage? }
                return decoded.preparingForDisplay() ?? decoded
            }.value
            guard let prepared else { return }
            self?.downloadedSlot(for: key).image = prepared
        }
    }

    /// Logo de un banco (ya en memoria tras `prewarm`).
    func bankImage(_ bank: BankID) -> UIImage? {
        bundledSlot(for: bank.logoDomain).image ?? BundledLogos.cached(domain: bank.logoDomain)
    }

    /// Carga y decodifica fuera del hilo principal los logos que va a pintar la lista; luego avisa solo a las claves nuevas.
    func prewarm(domains: [String]) async {
        let all = domains + BankID.allCases.map(\.logoDomain)
        await BundledLogos.prewarm(all)
        for domain in all {
            guard let cached = BundledLogos.cached(domain: domain) else { continue }
            if let existing = bundledSlots[domain] {
                if existing.image == nil { existing.image = cached }
            } else {
                bundledSlots[domain] = LogoSlot(cached)
            }
        }
    }

    func block(merchant: String) {
        let key = normalizeMerchant(merchant)
        guard !key.isEmpty else { return }
        blocked.insert(key)
        UserDefaults.standard.set(blocked.sorted(), forKey: Self.blockedKey)
    }
}
