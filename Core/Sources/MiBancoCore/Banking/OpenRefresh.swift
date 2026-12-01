import Foundation

/// Cómo se pone al día un banco cuando el dueño abre la app (o vuelve a ella).
public enum BankOpenRefreshMode: Equatable, Sendable {
    /// El banco acepta las cabeceras que el iPhone puede dar sin preguntar a nadie: se consulta al abrir (120 s mínimo).
    case onOpen
    /// El banco pide algo que Onyx no envía (la IP) o no trató lo enviado como «dueño delante»: banco limitado, 4 al día.
    case dailyQuota
    /// Aún no se sabe qué pide el banco (`GET /aspsps` pendiente).
    case unknown
}

extension SyncPolicy {
    /// Cuándo consultará la próxima apertura de la app un banco limitado, si no se consulta nada antes. `now` si abrir
    /// ahora ya consultaría; `nil` si no habrá ninguna (consentimiento caducado, clave rechazada). `calendar` = hora del
    /// iPhone.
    public static func nextQuotaOpenRefresh(_ link: BankLinkInfo?, now: Date, calendar: Calendar) -> Date? {
        guard let link else { return nil }
        // La decisión solo cambia en estos instantes: basta con mirarlos en orden.
        let window = link.quotaWindow(now: now)
        var candidates: [Date] = [now]
        candidates.append(calendar.date(byAdding: .day, value: 1, to: quotaDayStart(of: now, calendar: calendar)) ?? now)
        candidates += window.map { $0.at.addingTimeInterval(24 * 3600) }
        if let last = link.lastReachedBank(now: now) {
            candidates += [last.addingTimeInterval(quotaOpenSpacing), last.addingTimeInterval(userPresentSpacing)]
        }
        if let until = link.backoffUntil { candidates.append(until) }
        for t in Set(candidates).filter({ $0 >= now }).sorted() {
            if case .fetch = decide(link, trigger: .appOpen, now: t, calendar: calendar, localCalendar: calendar,
                                    hasPSUHeaders: false) { return t }
        }
        return nil
    }

    /// Desde cuándo deja el banco limitado consultar a mano («Actualizar ahora»): `now` si ya.
    public static func nextManualRefresh(_ link: BankLinkInfo, now: Date) -> Date {
        let window = link.quotaWindow(now: now)
        guard window.count >= perDay, let oldest = window.first else { return now }
        return oldest.at.addingTimeInterval(24 * 3600)
    }
}

/// Modo de un banco: `required` son los nombres que pide (`required_psu_headers`; nil = sin comprobar), `available` las
/// cabeceras que el iPhone rellena solo y `presenceRefused` si el banco no las aceptó (422) o dio dos 429 con ellas.
public func bankOpenRefreshMode(required: [String]?, available: [String: String], presenceRefused: Bool) -> BankOpenRefreshMode {
    guard let required else { return .unknown }
    if presenceRefused { return .dailyQuota }
    return psuHeaders(for: .appOpen, required: required, available: available) == nil ? .dailyQuota : .onOpen
}

/// ¿Es este fallo un 429 del propio banco (`ASPSP_RATE_LIMIT_EXCEEDED`) a una consulta que llevaba cabeceras PSU? Uno
/// solo no cambia nada; dos en menos de 24 h pasan el banco a limitado (`StoredSession.recordingPSURateLimit`). Un 429
/// sin ese código (límite de Enable Banking) no cuenta.
public func countsAsPSURateLimitStrike(_ error: Error, sentWithPSU: Bool) -> Bool {
    guard sentWithPSU, case let .api(problem, code) = error as? BankingClientError else { return false }
    return problem == .rateLimited && code == "ASPSP_RATE_LIMIT_EXCEEDED"
}

/// Lo que se le dice al dueño junto al banco, en castellano llano y con la hora del iPhone (`calendar`): si se actualiza
/// al abrir o, si el banco es limitado, desde cuándo consultará la próxima apertura y si puede actualizar a mano.
/// `nil` si no hay nada útil que decir: sin conectar, caducado, clave rechazada, modo aún sin comprobar o con una
/// espera en marcha (eso ya lo dice la línea de estado).
public func bankOpenRefreshNote(link: BankLinkInfo?, mode: BankOpenRefreshMode, now: Date, calendar: Calendar) -> String? {
    guard let link, now < link.consentValidUntil, link.problem != .consentExpired, link.problem != .keyRejected else {
        return nil
    }
    if let until = link.backoffUntil, until > now { return nil }
    switch mode {
    case .unknown:
        return nil
    case .onOpen:
        return "Se actualiza al abrir la app"
    case .dailyQuota:
        guard let next = SyncPolicy.nextQuotaOpenRefresh(link, now: now, calendar: calendar) else { return nil }
        let manual = SyncPolicy.nextManualRefresh(link, now: now)
        if manual > now {
            if manual == next {
                return "Este banco solo deja 4 consultas al día y ya se han hecho las 4. La próxima, "
                    + "\(fromWhen(next, now: now, calendar: calendar)), al abrir la app o a mano."
            }
            return "Este banco solo deja 4 consultas al día y ya se han hecho las 4. Podrás actualizar a mano "
                + "\(fromWhen(manual, now: now, calendar: calendar)); al abrir la app, \(fromWhen(next, now: now, calendar: calendar))."
        }
        let when = next <= now ? "en cuanto vuelvas a abrir la app" : fromWhen(next, now: now, calendar: calendar)
        return "Este banco solo deja 4 consultas al día. Onyx consulta al abrir cada pocas horas; la próxima, \(when). "
            + "Puedes actualizar a mano cuando quieras."
    }
}

private func noteClock(_ date: Date, calendar: Calendar) -> String {
    let c = calendar.dateComponents([.hour, .minute], from: date)
    let h = c.hour ?? 0, m = c.minute ?? 0
    return (h < 10 ? "0" : "") + "\(h):" + (m < 10 ? "0" : "") + "\(m)"
}

private let spanishWeekdays = ["domingo", "lunes", "martes", "miércoles", "jueves", "viernes", "sábado"]

/// «a partir de las 13:00», «a partir de mañana a las 07:00» o, si cae más lejos en el calendario del iPhone, «a partir
/// del lunes a las 00:20».
private func fromWhen(_ date: Date, now: Date, calendar: Calendar) -> String {
    let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
    let clock = noteClock(date, calendar: calendar)
    if days <= 0 { return "a partir de las \(clock)" }
    if days == 1 { return "a partir de mañana a las \(clock)" }
    // Todo caduca a las 24 h, pero la noche del cambio de hora de primavera 24 h pueden caer pasado mañana.
    let weekday = calendar.component(.weekday, from: date)
    return "a partir del \(spanishWeekdays[(weekday - 1) % 7]) a las \(clock)"
}
