import Foundation

// Integración: un aviso de dinero sin importe pide al banco su estado (`SyncTrigger.notice`). Cuando la fila del banco
// llega, el aviso sin leer deja de pedir que se revise: el movimiento ya está apuntado.

/// Un aviso sin importe y la fila del banco que lo explica.
public struct AmountlessNoticePair: Equatable, Sendable {
    public let notice: UUID
    public let movement: UUID

    public init(notice: UUID, movement: UUID) {
        self.notice = notice
        self.movement = movement
    }
}

/// Hasta cuánto después de un aviso sin importe puede llegar la fila del banco que lo resuelve.
public let amountlessNoticeResolveWindow: TimeInterval = 24 * 3600

/// ¿Es este aviso sin leer uno de dinero SIN importe (los que se guardan como `unreadWithoutAmount`)? Los que traían una
/// cifra que no se entendió (`unreadable`) o no tienen banco no cuentan: esos los tiene que mirar el dueño.
public func isAmountlessMoneyNotice(_ notice: UnreadNotice) -> Bool {
    guard let bank = notice.bank else { return false }
    return parseNotification(bank: bank, title: nil, subtitle: nil, body: notice.text) == .noAmount
}

/// Empareja avisos sin importe de `bank` con filas NUEVAS de ese banco (`added`), de forma conservadora:
/// - el aviso es de dinero sin importe (`isAmountlessMoneyNotice`) y de ese banco;
/// - la consulta (`fetchedAt`) es como mucho 24 h posterior al aviso, y no anterior;
/// - la fila es del banco (`source == .bank`) y del mismo banco, y su día (Madrid, `calendar`) no pasa del de la consulta;
/// - si el aviso dice el sentido («has pagado», «has recibido»…), la fila tiene que ser del mismo sentido y de su día o
///   del anterior (un cargo de las 23:59 con el aviso a las 00:05);
/// - si no lo dice («Te han cobrado la cuota»), solo una fila del día del aviso o posterior que el libro vio por primera
///   vez después del aviso (`importedAt`); si en 24 h no aparece ninguna así, el aviso se queda para el dueño;
/// - cada fila resuelve como mucho un aviso: los avisos van del más antiguo al más nuevo y cada uno se queda con la fila
///   más cercana en el tiempo (a igualdad, la de fecha anterior).
public func amountlessNoticePairs(
    notices: [UnreadNotice], added: [Movement], bank: BankID, fetchedAt: Date, calendar: Calendar
) -> [AmountlessNoticePair] {
    var free = added.filter { $0.bank == bank && $0.source == .bank }
    var pairs: [AmountlessNoticePair] = []
    let candidates = notices
        .filter { $0.bank == bank && isAmountlessMoneyNotice($0) }
        .filter { fetchedAt >= $0.date && fetchedAt.timeIntervalSince($0.date) <= amountlessNoticeResolveWindow }
        .sorted { $0.date < $1.date }
    for notice in candidates {
        let want = amountlessNoticeKind(notice.text)
        let firstDay = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: notice.date))
            ?? calendar.startOfDay(for: notice.date)
        let lastDay = calendar.startOfDay(for: fetchedAt)
        let noticeDay = calendar.startOfDay(for: notice.date)
        let fitting = free.enumerated().filter { _, row in
            let day = calendar.startOfDay(for: row.date)
            guard day <= lastDay else { return false }
            if let want { return day >= firstDay && row.kind == want }
            return day >= noticeDay && (row.importedAt ?? row.date) > notice.date
        }
        guard let best = fitting.min(by: { a, b in
            let da = abs(a.element.date.timeIntervalSince(notice.date))
            let db = abs(b.element.date.timeIntervalSince(notice.date))
            return da != db ? da < db : a.element.date < b.element.date
        }) else { continue }
        pairs.append(AmountlessNoticePair(notice: notice.id, movement: best.element.id))
        free.remove(at: best.offset)
    }
    return pairs
}

extension Ledger {
    /// Tras apuntar una consulta del banco: los avisos sin importe que explican sus filas nuevas se quitan de «por
    /// revisar» (el movimiento ya está en el libro). Devuelve las parejas.
    @discardableResult
    mutating func resolveAmountlessNotices(bank: BankID, addedIDs: [UUID], fetchedAt: Date, calendar: Calendar)
        -> [AmountlessNoticePair] {
        guard !addedIDs.isEmpty, state.unread.contains(where: { $0.bank == bank }) else { return [] }
        let ids = Set(addedIDs)
        let added = state.movements.filter { ids.contains($0.id) }
        let pairs = amountlessNoticePairs(notices: state.unread, added: added, bank: bank, fetchedAt: fetchedAt,
                                          calendar: calendar)
        let resolved = Set(pairs.map(\.notice))
        state.unread.removeAll { resolved.contains($0.id) }
        return pairs
    }
}

/// Lo que hay que anunciar tras una consulta pedida por un aviso sin importe: las filas nuevas de `bank` que resolvieron
/// uno de esos avisos (comparando el libro de antes y el de después). Solo esas: una consulta que trae más filas (días
/// atrasados) no inunda la pantalla bloqueada. `fetchedAt` = la lectura buena de esa consulta.
public func noticeRefreshAnnouncements(
    before: LedgerState, after: LedgerState, bank: BankID, fetchedAt: Date, calendar: Calendar
) -> [Movement] {
    let known = Set(before.movements.map(\.id))
    let stillUnread = Set(after.unread.map(\.id))
    let resolved = before.unread.filter { $0.bank == bank && !stillUnread.contains($0.id) }
    let added = after.movements.filter { !known.contains($0.id) && $0.bank == bank && $0.source == .bank }
    let pairs = amountlessNoticePairs(notices: resolved, added: added, bank: bank, fetchedAt: fetchedAt, calendar: calendar)
    let chosen = Set(pairs.map(\.movement))
    return added.filter { chosen.contains($0.id) }.sorted { $0.date < $1.date }
}
