import Foundation

public enum SyncTrigger: Sendable {
    case afterConnect, appOpen, background, manual
    /// Integración: llegó un aviso de dinero sin importe de ese banco (App Intent, quizá con el iPhone bloqueado). El dueño
    /// NO está delante: nunca lleva cabeceras PSU y va siempre por el cupo como consulta automática (`QuotaKind.notice`).
    case notice
    /// Remunerada 2: la consulta a Revolut que sigue a poner el saldo de la cuenta remunerada (`SyncPolicy.savingsBaselineTrigger`).
    case savingsBaseline
}

public enum SkipReason: Equatable, Sendable {
    case notConnected, consentExpired, waiting(until: Date), budgetUsed(nextAt: Date), fresh
}

public enum SyncDecision: Equatable, Sendable {
    case fetch(dateFrom: Date, strategy: TransactionStrategy)
    case skip(SkipReason)
}

/// Cuándo se puede consultar cada banco. La app solo ejecuta lo que decide esto.
public enum SyncPolicy {
    /// Consultas automáticas máximas por cada 24 h (el banco permite 4 al día sin que el dueño esté delante).
    public static let perDay = 4
    public static let autoSpacing: TimeInterval = 10_800
    public static let manualSpacing: TimeInterval = 120
    /// Separación mínima entre consultas por banco cuando el usuario está presente (con cabeceras PSU).
    public static let userPresentSpacing: TimeInterval = 120
    /// Espera tras «demasiadas peticiones».
    public static let backoff: TimeInterval = 21_600
    /// Cuánto duran las marcas «este banco rechazó nuestras cabeceras PSU con 422» (`psuRejectedAt`) y «dio dos 429 con
    /// ellas» (`presenceIgnoredAt`): pasado este tiempo se vuelve a probar.
    public static let psuRejectionTTL: TimeInterval = 7 * 24 * 3600
    public static let overlapDays = 7
    public static let firstHistoryDays = 365
    /// Un pendiente de hace más días que esto está atascado: la ventana no llega hasta él y, si una consulta completa ya
    /// no lo trae, se quita (R52).
    public static let pendingReachDays = 45

    // Bancos limitados (sin cabeceras PSU aceptadas), Saldo 2 ronda 1. Ver `limitedSkip`.
    /// Lo automático (aperturas y segundo plano) nunca pasa de 3 en 24 h: la cuarta es para «Actualizar ahora».
    public static let automaticCap = 3
    /// Hora del iPhone en que empieza el día: la primera apertura desde esta hora consulta si hay hueco.
    public static let quotaDayStartHour = 5
    /// Entre una consulta que llegó al banco y la siguiente apertura que no es la primera del día (≈ 08:00, 12:00, 16:00).
    public static let quotaOpenSpacing: TimeInterval = 4 * 3600
    /// El segundo plano solo consulta si en este tiempo no llegó ninguna consulta (es para los días sin abrir la app).
    public static let backgroundQuietSpan: TimeInterval = 20 * 3600
    /// Franja (hora del iPhone) en que el segundo plano puede consultar.
    public static let backgroundStartHour = 7
    public static let backgroundEndHour = 23
    /// Una fecha guardada más allá de esto en el futuro se ignora (reloj adelantado y luego corregido).
    public static let maxFutureSkew: TimeInterval = 24 * 3600
    /// Integración: entre dos consultas por aviso (`SyncTrigger.notice`) del mismo banco.
    public static let noticeSpacing: TimeInterval = 30 * 60
    /// Integración ronda 1: en un banco que acepta las cabeceras con el dueño delante (sus aperturas no gastan del cupo),
    /// las consultas por aviso pueden ser hasta 3 en 24 h móviles; la cuarta sin el dueño queda para el segundo plano.
    public static let unlimitedNoticeCap = 3
    /// Remunerada 2: la consulta a Revolut que sigue a poner el saldo de la cuenta remunerada (y su reintento) es
    /// AUTOMÁTICA: en un banco limitado cuenta para el tope de 3 y nunca gasta la que se guarda para «Actualizar ahora»
    /// (sin hueco, no se hace y lo del día de la base se pregunta); con cabeceras PSU, como una apertura (120 s).
    /// Ronda 4: con su propia cuenta (`.savingsBaseline`): no espera las 4 h entre aperturas (casi siempre acaba de
    /// consultar la apertura de la app), solo 120 s desde la última consulta que llegó al banco, y no cuenta como la
    /// primera apertura del día. Ronda 5: nunca se queda la última automática libre.
    /// Unión con Integración: como la consulta por aviso, solo se hace si deja el hueco de la primera apertura (la de hoy,
    /// si falta, y la de mañana) sin gastar la que se guarda para el dueño (`morningReserveSkip`, `leavesFirstOpenRoom`).
    public static let savingsBaselineTrigger: SyncTrigger = .savingsBaseline


    /// `calendar` decide las fechas que se piden al banco (Madrid en la app). `localCalendar` es la hora del iPhone: con
    /// ella empieza el día de las consultas limitadas (05:00) y la franja del segundo plano (`nil` = `calendar`).
    /// `presenceAccepted` (Integración ronda 1): el banco acepta las cabeceras que el iPhone da con el dueño delante
    /// (`BankOpenRefreshMode.onOpen`), así que sus aperturas no gastan del cupo. Solo cambia lo que va sin el dueño
    /// (`.notice`, `.background`); las consultas siguen saliendo sin cabeceras y contando para las 4.
    public static func decide(
        _ link: BankLinkInfo?, trigger: SyncTrigger, now: Date, calendar: Calendar, localCalendar: Calendar? = nil,
        oldestPending: Date? = nil, hasPSUHeaders: Bool = false, presenceAccepted: Bool = false
    ) -> SyncDecision {
        guard let link else { return .skip(.notConnected) }
        if now >= link.consentValidUntil || link.problem == .consentExpired || link.problem == .keyRejected {
            return .skip(.consentExpired)
        }
        if let until = link.backoffUntil, until > now { return .skip(.waiting(until: until)) }
        if trigger == .afterConnect {
            return .fetch(dateFrom: dayStart(daysBefore: firstHistoryDays, of: now, calendar), strategy: .longest)
        }
        let userPresent = hasPSUHeaders && (trigger == .appOpen || trigger == .manual || trigger == .savingsBaseline)
        if userPresent {
            // Usuario presente con cabeceras PSU: sin límite diario de 4/24 h, mínimo 120 s entre consultas por banco.
            let lastTouch = [link.lastAttemptAt, link.lastSuccessAt].compactMap { saneDate($0, now: now) }.max()
            if let lastTouch, now.timeIntervalSince(lastTouch) < userPresentSpacing { return .skip(.fresh) }
        } else if let skip = limitedSkip(link, trigger: trigger, now: now, local: localCalendar ?? calendar,
                                         presenceAccepted: presenceAccepted) {
            return .skip(skip)
        }
        let base = link.lastSuccessAt.map { calendar.startOfDay(for: $0) }
            ?? dayStart(daysBefore: firstHistoryDays, of: now, calendar)
        var from = calendar.date(byAdding: .day, value: -overlapDays, to: base) ?? base
        // La consulta llega siempre hasta el pendiente más antiguo (sin pasar del máximo): así su registro apuntado
        // vuelve en el lote y un pendiente no se da por desaparecido solo porque la ventana avanzó. Uno atascado (más de
        // `pendingReachDays` días) no ensancha la ventana (R52).
        if let oldestPending, !Ledger.isStuckPending(oldestPending, now: now, calendar: calendar) {
            let floor = dayStart(daysBefore: firstHistoryDays, of: now, calendar)
            let reach = max(calendar.startOfDay(for: oldestPending), floor)
            if reach < from { from = reach }
        }
        return .fetch(dateFrom: from, strategy: link.historyLoaded ? .standard : .longest)
    }

    /// Banco limitado (sin cabeceras PSU aceptadas): 4 consultas cada 24 h MÓVILES (tope para todo), repartidas así
    /// (Saldo 2, ronda 1):
    /// - a mano: mientras haya menos de 4 en 24 h, con 120 s desde la última que llegó al banco;
    /// - lo automático (aperturas y segundo plano) nunca pasa de 3 automáticas en 24 h, y entre todo nunca de 4: así
    ///   siempre queda una para el dueño, y pulsar a mano no deja sin consultas a lo automático;
    /// - primera apertura del día (desde las 05:00, hora del iPhone; el segundo plano no cuenta): consulta si hay hueco
    ///   automático (y 120 s por si acaso);
    /// - las demás aperturas: 4 h desde la última consulta que llegó al banco;
    /// - segundo plano: solo si en 20 h no llegó ninguna consulta, y de 07:00 a 23:00;
    /// - la consulta al guardar la remunerada (`.savingsBaseline`): automática, con solo 120 s desde la última que llegó,
    ///   nunca la última automática libre (menos de 2 automáticas en 24 h) y, como la consulta por aviso, dejando el
    ///   hueco de la primera apertura de hoy (si falta) y de mañana, sin gastar la que se guarda para el dueño.
    /// Integración ronda 1 (I1): mientras haya en las 24 h una consulta por aviso, las aperturas que no son la primera y
    /// el segundo plano también dejan el hueco de la primera apertura de mañana (`morningReserveSkip`): el aviso ocupa el
    /// sitio de una apertura de la tarde, nunca el de la mañana.
    private static func limitedSkip(
        _ link: BankLinkInfo, trigger: SyncTrigger, now: Date, local: Calendar, presenceAccepted: Bool
    ) -> SkipReason? {
        let window = link.quotaWindow(now: now)
        if window.count >= perDay, let oldest = window.first {
            return .budgetUsed(nextAt: oldest.at.addingTimeInterval(24 * 3600))
        }
        let lastReached = link.lastReachedBank(now: now)
        let since = lastReached.map { now.timeIntervalSince($0) } ?? .infinity
        switch trigger {
        case .manual:
            // 120 s desde la última que llegó al banco y, contra pulsaciones seguidas, desde el último intento.
            let lastTry = SyncPolicy.saneDate(link.lastAttemptAt, now: now).map { now.timeIntervalSince($0) } ?? .infinity
            if min(since, lastTry) < manualSpacing { return .fresh }
        case .afterConnect:
            break
        case .appOpen, .background, .notice:
            if presenceAccepted, trigger != .appOpen {
                return unattendedSkipWithPresence(window, trigger: trigger, since: since, now: now, local: local)
            }
            // Ronda 2 (O1): para el 3 solo cuentan las automáticas; lo de a mano solo cuenta para el tope de 4.
            let automatic = window.filter { $0.kind.isAutomatic }
            let noticeInWindow = window.contains { $0.kind == .notice }
            if automatic.count >= automaticCap {
                // Cuando caduque la automática que deja lo automático por debajo de 3.
                return .budgetUsed(nextAt: automatic[automatic.count - automaticCap].at.addingTimeInterval(24 * 3600))
            }
            if trigger == .appOpen {
                if firstOpenDone(window, now: now, local: local) {
                    if since < quotaOpenSpacing { return .fresh }
                    if noticeInWindow, let skip = morningReserveSkip(window, now: now, local: local, pendingToday: false) {
                        return skip
                    }
                } else if since < userPresentSpacing {
                    return .fresh
                }
            } else if trigger == .background {
                let hour = local.component(.hour, from: now)
                if hour < backgroundStartHour || hour >= backgroundEndHour {
                    return .budgetUsed(nextAt: nextHour(backgroundStartHour, after: now, local: local))
                }
                if since < backgroundQuietSpan { return .fresh }
                // Integración: antes de la primera apertura de hoy el segundo plano no se queda con la última automática
                // (con las consultas por aviso podría haber ya dos): esa es la de la primera apertura.
                if !firstOpenDone(window, now: now, local: local), automatic.count >= automaticCap - 1 {
                    return .budgetUsed(nextAt: automatic[automatic.count - (automaticCap - 1)].at.addingTimeInterval(24 * 3600))
                }
                if noticeInWindow, let skip = morningReserveSkip(
                    window, now: now, local: local, pendingToday: !firstOpenDone(window, now: now, local: local)) {
                    return skip
                }
            } else {
                return noticeSkip(window, since: since, now: now, local: local)
            }
        case .savingsBaseline:
            // Remunerada 2 ronda 4: automática, con solo 120 s desde la última que llegó al banco. Nunca gasta la que se
            // guarda para el dueño. Ronda 5: tampoco la ÚLTIMA automática libre, que es para la próxima primera apertura:
            // solo con menos de 2 automáticas en 24 h (y, por el tope de arriba, menos de 4 entre todas). Si se salta, lo
            // del día de la base se pregunta.
            let automatic = window.filter { $0.kind.isAutomatic }
            let room = automaticCap - 1
            if automatic.count >= room {
                return .budgetUsed(nextAt: automatic[automatic.count - room].at.addingTimeInterval(24 * 3600))
            }
            if since < userPresentSpacing { return .fresh }
            // Unión con Integración: la misma reserva de la mañana que la consulta por aviso (`noticeSkip`). Solo se hace si
            // deja el hueco de la primera apertura del día —la de hoy, si aún falta, y la de mañana— y sin gastar la que se
            // guarda para el dueño (como mucho 2 automáticas y 3 en total con ella). Si se salta, lo del día de la base se
            // pregunta, como en cualquier otra consulta saltada.
            let pendingToday = !firstOpenDone(window, now: now, local: local)
            if pendingToday, !leavesFirstOpenRoom(window, adding: 1) {
                return .budgetUsed(nextAt: window.first.map { $0.at.addingTimeInterval(24 * 3600) } ?? now)
            }
            if let skip = morningReserveSkip(window, now: now, local: local, pendingToday: pendingToday) { return skip }
            // Cierre (B-1): además de la reserva de la mañana, nunca es la cuarta de las 24 h; esa es del dueño.
            if !leavesOwnerSlot(window) {
                return .budgetUsed(nextAt: window.first.map { $0.at.addingTimeInterval(24 * 3600) } ?? now)
            }
        }
        return nil
    }

    /// Integración: consulta por un aviso de dinero sin importe (`SyncTrigger.notice`), banco limitado o no. Además del
    /// tope de 4 y de 3 automáticas (arriba):
    /// - 120 s desde la última consulta que llegó al banco;
    /// - 30 min desde la última consulta por aviso de ESE banco (`noticeSpacing`);
    /// - nunca se queda con el hueco de una primera apertura, ni la de hoy (si aún no se ha hecho) ni la de mañana:
    ///   - si la de hoy está pendiente, puede llegar ya: con esta, lo que hay ahora en 24 h debe dejar como mucho 2
    ///     automáticas y 3 en total;
    ///   - a las 05:00 siguientes (lo antes que puede llegar la de mañana) cuenta lo que siga dentro de las 24 h, más
    ///     esta y, si la de hoy está pendiente, también esa (en el peor caso se hace tarde y sigue contando): como mucho
    ///     2 automáticas y 3 en total.
    ///   Así la primera apertura encuentra siempre una automática libre y la cuarta sigue siendo del dueño.
    private static func noticeSkip(_ window: [QuotaEntry], since: TimeInterval, now: Date, local: Calendar) -> SkipReason? {
        if since < userPresentSpacing { return .fresh }
        if let last = window.last(where: { $0.kind == .notice }), now.timeIntervalSince(last.at) < noticeSpacing {
            return .fresh
        }
        let pendingToday = !firstOpenDone(window, now: now, local: local)
        if pendingToday, !leavesFirstOpenRoom(window, adding: 1) {
            return .budgetUsed(nextAt: window.first.map { $0.at.addingTimeInterval(24 * 3600) } ?? now)
        }
        if let skip = morningReserveSkip(window, now: now, local: local, pendingToday: pendingToday) { return skip }
        // Cierre (B-1): además de la reserva de la mañana, nunca es la cuarta de las 24 h; esa es del dueño.
        if !leavesOwnerSlot(window) {
            return .budgetUsed(nextAt: window.first.map { $0.at.addingTimeInterval(24 * 3600) } ?? now)
        }
        return nil
    }

    /// El hueco de la primera apertura de mañana: a las 05:00 siguientes cuenta lo que siga dentro de las 24 h, más esta
    /// consulta y, si la primera de hoy está pendiente, también esa; tiene que quedar sitio para una automática más.
    private static func morningReserveSkip(_ window: [QuotaEntry], now: Date, local: Calendar, pendingToday: Bool) -> SkipReason? {
        let tomorrow = nextQuotaDayStart(after: now, local: local)
        let survivors = window.filter { tomorrow.timeIntervalSince($0.at) < 24 * 3600 }
        if !leavesFirstOpenRoom(survivors, adding: pendingToday ? 2 : 1) {
            // No antes de mañana a las 05:00 (la nota de Ajustes busca entre esos instantes).
            return .budgetUsed(nextAt: tomorrow)
        }
        return nil
    }

    /// Integración ronda 1: banco que acepta la presencia del dueño. Sus aperturas no gastan del cupo, así que lo que va
    /// sin el dueño se reparte las 4 de 24 h así (el tope de 4 ya se miró arriba):
    /// - por aviso: 120 s desde la última que llegó al banco, 30 min desde la última por aviso, como mucho 3 por aviso en
    ///   24 h y, si el segundo plano aún no consultó en esas 24 h, dejándole una (como mucho 3 en total con esta);
    /// - segundo plano: su regla de siempre (de 07:00 a 23:00 y 20 h sin consultas), sin el tope de 3 automáticas.
    private static func unattendedSkipWithPresence(
        _ window: [QuotaEntry], trigger: SyncTrigger, since: TimeInterval, now: Date, local: Calendar
    ) -> SkipReason? {
        if trigger == .background {
            let hour = local.component(.hour, from: now)
            if hour < backgroundStartHour || hour >= backgroundEndHour {
                return .budgetUsed(nextAt: nextHour(backgroundStartHour, after: now, local: local))
            }
            return since < backgroundQuietSpan ? .fresh : nil
        }
        if since < userPresentSpacing { return .fresh }
        let notices = window.filter { $0.kind == .notice }
        if let last = notices.last, now.timeIntervalSince(last.at) < noticeSpacing { return .fresh }
        if notices.count >= unlimitedNoticeCap {
            return .budgetUsed(nextAt: notices[notices.count - unlimitedNoticeCap].at.addingTimeInterval(24 * 3600))
        }
        let backgroundUsed = window.contains { $0.kind == .background }
        if !backgroundUsed, window.count + 1 > perDay - 1, let oldest = window.first {
            return .budgetUsed(nextAt: oldest.at.addingTimeInterval(24 * 3600))
        }
        return nil
    }

    /// Cierre (B-1): la consulta por aviso y la de guardar la remunerada solo se hacen si, contándolas, quedan como mucho
    /// 3 consultas en las 24 h móviles: la cuarta es siempre del dueño. Las aperturas y «Actualizar ahora» no cambian.
    private static func leavesOwnerSlot(_ window: [QuotaEntry]) -> Bool {
        window.count + 1 <= perDay - 1
    }

    /// Con `adding` consultas automáticas más, ¿queda sitio para una primera apertura (una automática y no la cuarta)?
    private static func leavesFirstOpenRoom(_ entries: [QuotaEntry], adding: Int) -> Bool {
        entries.filter { $0.kind.isAutomatic }.count + adding <= automaticCap - 1 && entries.count + adding <= perDay - 1
    }

    /// Las 05:00 (hora del iPhone) siguientes: lo antes que puede llegar la primera apertura de mañana.
    static func nextQuotaDayStart(after now: Date, local: Calendar) -> Date {
        let start = quotaDayStart(of: now, calendar: local)
        return local.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(24 * 3600)
    }

    /// Qué tipo de consulta sería esta, para anotarla (solo importa en los bancos limitados).
    public static func quotaKind(_ link: BankLinkInfo, trigger: SyncTrigger, now: Date, localCalendar: Calendar) -> QuotaKind {
        switch trigger {
        case .manual, .afterConnect: return .manual
        case .background: return .background
        case .notice: return .notice
        case .appOpen: return firstOpenDone(link.quotaWindow(now: now), now: now, local: localCalendar) ? .open : .firstOpen
        // Automática, pero nunca «la primera apertura del día»: la siguiente apertura de verdad sigue siéndolo.
        case .savingsBaseline: return .open
        }
    }

    private static func firstOpenDone(_ window: [QuotaEntry], now: Date, local: Calendar) -> Bool {
        let start = quotaDayStart(of: now, calendar: local)
        return window.contains { $0.kind == .firstOpen && $0.at >= start }
    }

    /// Las 05:00 (hora del iPhone) más recientes a esta hora o antes: el «día» de las consultas limitadas.
    static func quotaDayStart(of now: Date, calendar: Calendar) -> Date {
        let today = calendar.date(bySettingHour: quotaDayStartHour, minute: 0, second: 0, of: now) ?? now
        if today <= now { return today }
        return calendar.date(byAdding: .day, value: -1, to: today) ?? today
    }

    /// La próxima vez que el reloj del iPhone marque `hour`:00, estrictamente después de `now`.
    static func nextHour(_ hour: Int, after now: Date, local: Calendar) -> Date {
        let today = local.date(bySettingHour: hour, minute: 0, second: 0, of: now) ?? now
        if today > now { return today }
        return local.date(byAdding: .day, value: 1, to: today) ?? today.addingTimeInterval(24 * 3600)
    }

    /// Una fecha guardada que está más de 24 h en el futuro (reloj adelantado y luego corregido) no se tiene en cuenta;
    /// una algo futura cuenta como «ahora» (no se pasa del límite y caduca sola).
    static func saneDate(_ date: Date?, now: Date) -> Date? {
        guard let date, date.timeIntervalSince(now) <= maxFutureSkew else { return nil }
        return min(date, now)
    }

    /// La decisión se tomó contando con cabeceras PSU, pero la petición real saldría sin ellas (la sesión viva ya no las
    /// admite): se decide otra vez como banco limitado (`limitedSkip`: al abrir, primera del día o 4 h; a mano, 120 s; y
    /// el tope de 4 en 24 h). `nil` = plan y petición coinciden y la decisión anterior sigue valiendo.
    public static func redecideIfPSUDropped(
        _ link: BankLinkInfo?, trigger: SyncTrigger, now: Date, calendar: Calendar, localCalendar: Calendar? = nil,
        oldestPending: Date? = nil, plannedWithPSU: Bool, actualWithPSU: Bool
    ) -> SyncDecision? {
        guard plannedWithPSU, !actualWithPSU else { return nil }
        return decide(link, trigger: trigger, now: now, calendar: calendar, localCalendar: localCalendar,
                      oldestPending: oldestPending, hasPSUHeaders: false)
    }

    private static func dayStart(daysBefore days: Int, of date: Date, _ calendar: Calendar) -> Date {
        let back = calendar.date(byAdding: .day, value: -days, to: date) ?? date
        return calendar.startOfDay(for: back)
    }
}

extension BankLinkInfo {
    /// Las consultas que gastan del límite del banco en las 24 h anteriores a `now`, de la más antigua a la más nueva.
    /// Junta `quotaLog` con las entradas de `fetchLog` que no lo tienen (libro antiguo: cuentan como apertura).
    /// Fechas futuras: ver `SyncPolicy.saneDate`.
    public func quotaWindow(now: Date) -> [QuotaEntry] {
        var entries = quotaLog ?? []
        let known = Set(entries.map(\.at))
        entries += fetchLog.filter { !known.contains($0) }.map { QuotaEntry(at: $0, kind: .open) }
        return entries.compactMap { entry -> QuotaEntry? in
            guard let at = SyncPolicy.saneDate(entry.at, now: now), now.timeIntervalSince(at) < 24 * 3600 else { return nil }
            return QuotaEntry(at: at, kind: entry.kind)
        }.sorted { $0.at < $1.at }
    }

    /// La última consulta que llegó al banco (de las anotadas o la última buena).
    public func lastReachedBank(now: Date) -> Date? {
        ([SyncPolicy.saneDate(lastSuccessAt, now: now)] + quotaWindow(now: now).map { Optional($0.at) })
            .compactMap { $0 }.max()
    }
}
extension BankLinkInfo {
    /// Anota el inicio de una consulta. Solo las consultas sin usuario presente (`countsTowardDailyBudget == true`)
    /// gastan del límite de 4 cada 24 h, con su tipo (`kind`); `lastAttemptAt` se actualiza siempre. Se quitan las
    /// entradas de hace más de 24 h y las de más de 24 h en el futuro.
    public func recordingAttempt(at: Date, countsTowardDailyBudget: Bool = true, kind: QuotaKind = .open) -> BankLinkInfo {
        var copy = self
        func keep(_ d: Date) -> Bool { at.timeIntervalSince(d) < 24 * 3600 && d.timeIntervalSince(at) <= SyncPolicy.maxFutureSkew }
        let pruned = fetchLog.filter(keep)
        copy.fetchLog = countsTowardDailyBudget ? pruned + [at] : pruned
        let prunedKinds = (quotaLog ?? []).filter { keep($0.at) }
        if countsTowardDailyBudget || quotaLog != nil {
            copy.quotaLog = countsTowardDailyBudget ? prunedKinds + [QuotaEntry(at: at, kind: kind)] : prunedKinds
        }
        copy.lastAttemptAt = at
        return copy
    }

    /// La consulta anotada en `at` no llegó al banco (sin red): no gasta nada ni cuenta para la separación.
    public func recordingUnreachedAttempt(at: Date) -> BankLinkInfo {
        var copy = self
        copy.fetchLog.removeAll { $0 == at }
        copy.quotaLog?.removeAll { $0.at == at }
        return copy
    }

    public func recordingSuccess(at: Date) -> BankLinkInfo {
        var copy = self
        copy.lastSuccessAt = at
        copy.problem = nil
        copy.backoffUntil = nil
        copy.historyLoaded = true
        return copy
    }

    /// `.rateLimited` espera 6 h; `.unknown` espera lo que una consulta automática (no se reintenta a toda prisa).
    public func recordingFailure(_ problem: SyncProblem, at: Date) -> BankLinkInfo {
        var copy = self
        copy.problem = problem
        switch problem {
        case .rateLimited: copy.backoffUntil = at.addingTimeInterval(SyncPolicy.backoff)
        case .unknown: copy.backoffUntil = at.addingTimeInterval(SyncPolicy.autoSpacing)
        default: break
        }
        return copy
    }
}

/// Aviso 10 días antes de que caduque el consentimiento, a las 10:00 en el calendario dado (Madrid en la app).
/// `nil` si ese momento ya pasó.
public func consentReminderDate(validUntil: Date, now: Date, calendar: Calendar) -> Date? {
    guard let day = calendar.date(byAdding: .day, value: -10, to: validUntil) else { return nil }
    var parts = calendar.dateComponents([.year, .month, .day], from: day)
    parts.hour = 10
    parts.minute = 0
    parts.second = 0
    guard let at = calendar.date(from: parts), at > now else { return nil }
    return at
}

/// Qué hay que consultar ahora de un banco.
public struct BankFetchPlan: Equatable, Sendable {
    public let bank: BankID
    public let dateFrom: Date
    public let strategy: TransactionStrategy

    public init(bank: BankID, dateFrom: Date, strategy: TransactionStrategy) {
        self.bank = bank
        self.dateFrom = dateFrom
        self.strategy = strategy
    }
}

/// Bancos a consultar ahora, en orden estable (el de `BankID.allCases`). La app solo ejecuta esta lista.
public func banksToFetch(
    links: [BankID: BankLinkInfo], trigger: SyncTrigger, now: Date, calendar: Calendar, localCalendar: Calendar? = nil,
    oldestPending: [BankID: Date] = [:],
    hasPSUHeaders: [BankID: Bool] = [:],
    presenceAccepted: [BankID: Bool] = [:]
) -> [BankFetchPlan] {
    BankID.allCases.compactMap { bank in
        guard case let .fetch(dateFrom, strategy) = SyncPolicy.decide(
            links[bank], trigger: trigger, now: now, calendar: calendar, localCalendar: localCalendar,
            oldestPending: oldestPending[bank],
            hasPSUHeaders: hasPSUHeaders[bank] ?? false, presenceAccepted: presenceAccepted[bank] ?? false)
        else { return nil }
        return BankFetchPlan(bank: bank, dateFrom: dateFrom, strategy: strategy)
    }
}

/// Convierte un error de la consulta en el problema que se muestra y se recuerda.
public func syncProblem(for error: Error) -> SyncProblem {
    if let known = error as? BankingClientError {
        switch known {
        case let .api(problem, _): return problem
        case .offline: return .offline
        case .tooManyPages, .badResponse: return .unknown
        }
    }
    return error is URLError ? .offline : .unknown
}

/// ¿Es un fallo del banco o de la red (se anota, gasta un intento y puede poner espera)? Un fallo local (Llavero sin
/// desbloquear tras reiniciar, credenciales ilegibles, disco) o una cancelación no lo es: no se anota nada.
public func isBankFailure(_ error: Error) -> Bool {
    error is BankingClientError || error is URLError
}

/// Por qué no se pudo leer la sesión guardada del Llavero.
public enum SessionReadFailure: Equatable, Sendable {
    /// El móvil aún no se ha desbloqueado tras reiniciar (`errSecInteractionNotAllowed`): pasa solo, no se anota nada.
    case deviceLocked
    /// Dato ilegible o cualquier otro error del Llavero: no se arregla solo; se trata como sesión que falta.
    case unreadable
}

/// `true` = se anota como fallo de consentimiento (hay que renovar); `false` = sin resultado, se reintenta más tarde.
public func recordsSessionReadFailure(_ failure: SessionReadFailure) -> Bool {
    failure == .unreadable
}

/// Qué hacer con el fallo de una consulta una vez terminada, según si la conexión sigue siendo la misma.
public enum SyncFailureAction: Equatable, Sendable {
    /// Anotar el fallo en la conexión y, si el problema es de consentimiento, borrar la sesión del Llavero.
    case record(deleteSession: Bool)
    /// Una reconexión o renovación ocurrió mientras tanto (otra sesión o conexión más nueva que el intento): el fallo
    /// es de la sesión vieja. No se anota nada ni se toca el Llavero.
    case drop
}

/// `startedSessionID`: la sesión con la que arrancó la consulta (nil si no había). `currentSessionID`: la que hay ahora
/// en el Llavero. `link`: la conexión ahora en el libro. `attemptAt`: cuándo se anotó el intento.
public func syncFailureAction(
    problem: SyncProblem, startedSessionID: String?, currentSessionID: String?, link: BankLinkInfo?, attemptAt: Date
) -> SyncFailureAction {
    guard let link, link.connectedAt <= attemptAt, startedSessionID == currentSessionID else { return .drop }
    return .record(deleteSession: problem == .consentExpired)
}

extension BankLinkInfo {
    /// Aplica el resultado de una consulta: éxito o el fallo clasificado.
    public func applying(_ outcome: Result<Void, Error>, at: Date) -> BankLinkInfo {
        switch outcome {
        case .success: return recordingSuccess(at: at)
        case let .failure(error): return recordingFailure(syncProblem(for: error), at: at)
        }
    }

    /// Tras (re)conectar con éxito: nueva caducidad, sin problema ni espera. Se conservan las consultas anotadas.
    public func renewed(consentValidUntil: Date, at: Date) -> BankLinkInfo {
        var copy = self
        copy.connectedAt = at
        copy.consentValidUntil = consentValidUntil
        copy.problem = nil
        copy.backoffUntil = nil
        return copy
    }
}
