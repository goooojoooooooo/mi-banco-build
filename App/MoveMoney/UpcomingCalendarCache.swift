import Foundation
import MiBancoCore

/// Fluidez pro (punto 7): calcula `upcomingCalendar(...)` y `calendarTopUps(...)` fuera del hilo principal y guarda
/// el resultado por generación de libro (`LedgerModel.stateGeneration`), cuaderno (`AccountBookModel.generation`) y día.
/// Así ni `UpcomingCalendarView.body` ni `MoveMoneySheet.onAppear` bloquean el hilo principal ni comparan `LedgerState`.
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
    }

    struct Entry: Sendable {
        let key: Key
        let days: [UpcomingDay]
        let topUps: [CalendarTopUp]
        let charges7d: [UpcomingCharge]
    }

    private var cachedEntry: Entry?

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
        let built = await Task.detached(priority: .userInitiated) { () -> Entry in
            let cal = DateText.madridCalendar
            let days = upcomingCalendar(state: state, book: book, now: now, calendar: cal)
            let topUps = calendarTopUps(days: days, floors: book.floors)
            let charges7d = Array(days.prefix(7).flatMap(\.charges))
            return Entry(key: key, days: days, topUps: topUps, charges7d: charges7d)
        }.value
        cachedEntry = built
        return built
    }

    func warm(model: LedgerModel, accountBook: AccountBookModel) async {
        let now = AppClock.now
        let key = Key(stateGeneration: model.stateGeneration, bookGeneration: accountBook.generation, now: now)
        _ = await load(state: model.peekState(), book: accountBook.book, key: key, now: now)
    }
}
