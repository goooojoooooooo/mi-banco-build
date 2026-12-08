import Foundation
import MiBancoCore

/// Fluidez pro (punto 7): calcula `upcomingCalendar(...)` y `calendarTopUps(...)` fuera del hilo principal y guarda
/// el resultado por generación de libro (`LedgerModel.stateGeneration`), cuaderno (`AccountBookModel.generation`) y día.
/// Coalesce tareas concurrentes para la misma clave y nunca sobrescribe una generación más nueva con una más vieja.
@MainActor
final class UpcomingCalendarCache {
    static let shared = UpcomingCalendarCache()

    struct Key: Equatable, Hashable, Sendable {
        let stateGeneration: Int
        let bookGeneration: Int
        let dayStart: TimeInterval

        init(stateGeneration: Int, bookGeneration: Int, now: Date) {
            self.stateGeneration = stateGeneration
            self.bookGeneration = bookGeneration
            self.dayStart = DateText.madridCalendar.startOfDay(for: now).timeIntervalSince1970
        }

        /// True si `self` es al menos igual de reciente que `other` en los tres ejes de generación.
        func isAtLeastAsNew(as other: Key) -> Bool {
            stateGeneration >= other.stateGeneration
                && bookGeneration >= other.bookGeneration
                && dayStart >= other.dayStart
        }
    }

    struct Entry: Sendable {
        let key: Key
        let days: [UpcomingDay]
        let topUps: [CalendarTopUp]
        let charges7d: [UpcomingCharge]
    }

    private var cachedEntry: Entry?
    private var inFlight: (key: Key, task: Task<Entry, Never>)?

    func cached(for key: Key) -> Entry? {
        guard let cachedEntry, cachedEntry.key == key else { return nil }
        return cachedEntry
    }

    func load(
        state: LedgerState,
        book: AccountBook,
        key: Key,
        now: Date
    ) async -> Entry {
        if let hit = cached(for: key) { return hit }
        if let current = inFlight, current.key == key {
            return await current.task.value
        }
        let task = Task.detached(priority: .userInitiated) { () -> Entry in
            let cal = DateText.madridCalendar
            let days = upcomingCalendar(state: state, book: book, now: now, calendar: cal)
            let topUps = calendarTopUps(days: days, floors: book.floors)
            let charges7d = Array(days.prefix(7).flatMap(\.charges))
            return Entry(key: key, days: days, topUps: topUps, charges7d: charges7d)
        }
        inFlight = (key, task)
        let built = await task.value
        if inFlight?.key == key { inFlight = nil }
        if cachedEntry == nil || key.isAtLeastAsNew(as: cachedEntry!.key) {
            cachedEntry = built
        }
        return built
    }

    func warm(model: LedgerModel, accountBook: AccountBookModel) async {
        let now = AppClock.now
        let key = Key(stateGeneration: model.stateGeneration, bookGeneration: accountBook.generation, now: now)
        _ = await load(state: model.peekState(), book: accountBook.book, key: key, now: now)
    }
}
