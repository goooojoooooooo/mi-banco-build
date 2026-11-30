import Foundation

/// Cómo se pone al día un banco cuando el dueño abre la app (o vuelve a ella).
public enum BankOpenRefreshMode: Equatable, Sendable {
    /// El banco acepta las cabeceras que el iPhone puede dar sin preguntar a nadie: se consulta al abrir (120 s mínimo).
    case onOpen
    /// El banco pide algo que Onyx no envía (la IP) o no aceptó las cabeceras: va por el cupo de 4 cada 24 h.
    case dailyQuota
    /// Aún no se sabe qué pide el banco (`GET /aspsps` pendiente).
    case unknown
}

extension SyncPolicy {
    /// Hora (Madrid) en que empieza el día a efectos del cupo: la primera apertura desde esta hora siempre consulta.
    public static let wakingStartHour = 7
    /// Hora (Madrid) desde la que el segundo plano ya no gasta consultas hasta `wakingStartHour`.
    public static let wakingEndHour = 23
    /// Sin cabeceras aceptadas, entre una consulta y la siguiente apertura que no sea la primera del día: la primera y
    /// dos más cubren las 16 h de estar despierto (p. ej. 08:00, 13:00 y 18:00).
    public static let quotaOpenSpacing: TimeInterval = 18_000
    /// Consultas de las 4 que pueden gastar el segundo plano y las aperturas que no son la primera del día. Las otras
    /// dos son para las primeras aperturas: la de hoy y la de ayer, que aún cuenta en las 24 h del banco. Así la
    /// primera apertura de cada día siempre tiene sitio (salvo que se gaste el cupo a mano).
    public static let sharedQuotaSlots = 2

    /// Cuándo será la próxima consulta al abrir la app de un banco que va por el cupo, si no se consulta nada antes.
    /// `now` si al abrir ahora ya consultaría; `nil` si no habrá ninguna (consentimiento caducado, clave rechazada).
    public static func nextQuotaOpenRefresh(_ link: BankLinkInfo?, now: Date, calendar: Calendar) -> Date? {
        guard let link else { return nil }
        // La decisión solo cambia en estos instantes: basta con mirarlos en orden.
        let lastTouch = [link.lastAttemptAt, link.lastSuccessAt].compactMap { $0 }.max()
        var candidates: [Date] = [now, nextQuotaDayStart(after: now, calendar: calendar)]
        candidates += link.fetchLog.map { $0.addingTimeInterval(24 * 3600) }
        if let lastTouch {
            candidates += [lastTouch.addingTimeInterval(quotaOpenSpacing), lastTouch.addingTimeInterval(userPresentSpacing)]
        }
        if let until = link.backoffUntil { candidates.append(until) }
        for t in Set(candidates).filter({ $0 >= now }).sorted() {
            if case .fetch = decide(link, trigger: .appOpen, now: t, calendar: calendar, hasPSUHeaders: false) { return t }
        }
        return nil
    }
}

/// Modo de un banco: `required` son los nombres que pide (`required_psu_headers`; nil = sin comprobar), `available` las
/// cabeceras que el iPhone rellena solo y `presenceRefused` la marca de que el banco no las aceptó (422 o 429 con ellas).
public func bankOpenRefreshMode(required: [String]?, available: [String: String], presenceRefused: Bool) -> BankOpenRefreshMode {
    guard let required else { return .unknown }
    if presenceRefused { return .dailyQuota }
    return psuHeaders(for: .appOpen, required: required, available: available) == nil ? .dailyQuota : .onOpen
}

/// ¿Dice este fallo que el banco no trata como «dueño delante» lo que enviamos? Sí ante un 422 de cabeceras PSU y ante un
/// 429 de una consulta que SÍ las llevaba (el banco la contó en su límite diario igual). Desde entonces ese banco va por
/// el cupo hasta que caduque la marca (`SyncPolicy.psuRejectionTTL`).
public func marksPresenceRefused(_ error: Error, sentWithPSU: Bool) -> Bool {
    guard sentWithPSU else { return false }
    return isPSUHeaderRejection(error) || syncProblem(for: error) == .rateLimited
}

/// Lo que se le dice al dueño junto al banco, sin palabras técnicas: si se actualiza al abrir, cuándo será la próxima
/// consulta si el banco solo deja 4 al día, o hasta cuándo ha pedido esperar. `nil` si no hay nada útil que decir
/// (sin conectar, caducado, clave rechazada o modo aún sin comprobar).
public func bankOpenRefreshNote(link: BankLinkInfo?, mode: BankOpenRefreshMode, now: Date, calendar: Calendar) -> String? {
    guard let link, now < link.consentValidUntil, link.problem != .consentExpired, link.problem != .keyRejected else {
        return nil
    }
    if let until = link.backoffUntil, until > now {
        switch link.problem {
        case .rateLimited?: return "El banco ha pedido esperar hasta \(noteWhen(until, now: now, calendar: calendar))"
        case .unknown?: return "No se pudo actualizar: lo volvemos a intentar \(noteWhenAfterVerb(until, now: now, calendar: calendar))"
        default: break
        }
    }
    switch mode {
    case .unknown:
        return nil
    case .onOpen:
        return "Se actualiza al abrir la app"
    case .dailyQuota:
        guard let next = SyncPolicy.nextQuotaOpenRefresh(link, now: now, calendar: calendar) else { return nil }
        let prefix = "Este banco solo deja \(SyncPolicy.perDay) consultas al día: la próxima, "
        if next <= now { return prefix + "al volver a la app" }
        return prefix + noteWhenAfterVerb(next, now: now, calendar: calendar)
    }
}

private func noteClock(_ date: Date, calendar: Calendar) -> String {
    let c = calendar.dateComponents([.hour, .minute], from: date)
    let h = c.hour ?? 0, m = c.minute ?? 0
    return (h < 10 ? "0" : "") + "\(h):" + (m < 10 ? "0" : "") + "\(m)"
}

/// «las 13:00», «mañana a las 07:00» o «el 3 dic a las 07:00».
private func noteWhen(_ date: Date, now: Date, calendar: Calendar) -> String {
    let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
    switch days {
    case ...0: return "las \(noteClock(date, calendar: calendar))"
    case 1: return "mañana a las \(noteClock(date, calendar: calendar))"
    default: return "el \(shortSpanishDate(date, calendar: calendar, withYear: false)) a las \(noteClock(date, calendar: calendar))"
    }
}

/// Igual que `noteWhen`, pero tras un verbo: «a las 13:00», «mañana a las 07:00».
private func noteWhenAfterVerb(_ date: Date, now: Date, calendar: Calendar) -> String {
    let when = noteWhen(date, now: now, calendar: calendar)
    return when.hasPrefix("las ") ? "a " + when : when
}
