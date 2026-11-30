import Foundation
import Testing
@testable import MiBancoCore

/// Tirones: el libro grande de la demo y lo que cuesta cada pieza de Core que rehace la instantánea de Inicio.
/// Las cifras salen en el registro de la prueba (Linux de CI: no son las del iPhone, sirven para comparar antes y después).
@Suite struct TironesMedicionTests {
    static let now: Date = {
        var c = DateComponents()
        c.year = 2026; c.month = 11; c.day = 28; c.hour = 1; c.minute = 36
        return madridCalendar.date(from: c) ?? Date(timeIntervalSince1970: 1_795_000_000)
    }()

    @Test func elLibroGrandeTieneElVolumenRealYEsDeterminista() throws {
        let a = BigLedgerFixture.state(now: Self.now)
        let b = BigLedgerFixture.state(now: Self.now)
        #expect(a == b)
        #expect(a.movements.count >= 1_500)
        let oldest = try #require(a.movements.map(\.date).min())
        #expect(Self.now.timeIntervalSince(oldest) >= 235 * 86_400)
        #expect(Set(a.movements.map(\.bank)) == Set(BankID.allCases))
        #expect(a.savings != nil)
        // Las filas del banco de solo día van a mediodía (las de hoy pueden caer después de la 01:36): solo las de hora exacta.
        #expect(a.movements.filter { !$0.dayOnly }.allSatisfy { $0.date <= Self.now })
        #expect(Set(a.movements.map(\.id)).count == a.movements.count)
    }

    private func ms(_ body: () -> Void) -> Double {
        let clock = ContinuousClock()
        let d = clock.measure(body)
        return Double(d.components.seconds) * 1_000 + Double(d.components.attoseconds) / 1e15
    }

    /// Lo mismo que pide `LedgerSnapshot.init` a Core, pieza a pieza, con su tiempo.
    @Test func costeDeCadaPiezaDeLaInstantanea() throws {
        // Antes: sin memoria (como antes de Tirones). Después: la primera pasada llena la memoria y la segunda la lee (lo
        // que pasa en cada reconstrucción tras la primera).
        let before = try PureMemoSwitch.$bypass.withValue(true) { try pieces() }
        let cold = try pieces()
        let warm = try pieces()
        print("TIRONES-CORE antes " + before.joined(separator: " "))
        print("TIRONES-CORE primera " + cold.joined(separator: " "))
        print("TIRONES-CORE siguientes " + warm.joined(separator: " "))
        #expect(before.count > 10 && cold.count == before.count && warm.count == before.count)
    }

    private func pieces() throws -> [String] {
        let now = Self.now
        let cal = Calendar.current
        let state = BigLedgerFixture.state(now: now)
        let ledger = Ledger(state: state)
        var lines: [String] = ["movimientos=\(state.movements.count)"]
        var sum = 0.0
        func add(_ name: String, _ value: Double) {
            sum += value
            lines.append("\(name)=\((value * 10).rounded() / 10)ms")
        }

        let data = try JSONEncoder().encode(state)
        add("json-decode", ms { _ = try? JSONDecoder().decode(LedgerState.self, from: data) })
        add("igualdad", ms { _ = state == BigLedgerFixture.state(now: now) })
        add("saldos", ms { for bank in BankID.allCases { _ = ledger.balance(bank) } })
        add("remunerada", ms { _ = ledger.savingsBalance(now: now) })
        add("total", ms { _ = ledger.total(now: now) })
        add("sinConfirmar", ms { _ = unconfirmedCaptureIDs(in: state, now: now) })
        var transfers = Set<UUID>()
        add("traspasos", ms { transfers = ownTransferIDs(in: state.movements) })
        var notSpending = Set<UUID>()
        add("exclusiones", ms { notSpending = spendingExclusions(in: state, now: now, ownTransfers: transfers) })
        add("semanas", ms { for _ in 0..<4 { _ = spendingMovements(in: state.movements, notSpending: notSpending) } })
        add("ritmo", ms { _ = spendingPace(movements: state.movements, now: now, calendar: cal, notSpending: notSpending) })
        add("historiales", ms { _ = merchantHistories(in: state.movements, now: now, calendar: cal, notSpending: notSpending) })
        add("normalizar", ms { for m in state.movements { _ = normalizeMerchant(m.merchant ?? "") } })
        add("perspectivas", ms { _ = insights(for: state, now: now, calendar: cal, notSpending: notSpending) })
        var subs: [Subscription] = []
        add("suscripciones", ms { subs = detectSubscriptions(in: state.movements, now: now, calendar: cal, notSpending: notSpending) })
        let keys = Set(subs.map(\.id))
        add("categorias", ms { for m in state.movements { _ = categoryOf(m, in: state, subscriptionKeys: keys) } })
        add("categorias2", ms { for m in state.movements { _ = categoryOf(m, in: state, subscriptionKeys: keys) } })
        let currentStart = cal.dateInterval(of: .month, for: now)?.start ?? now
        var months: [Date] = [currentStart]
        for i in 1..<13 { if let d = cal.date(byAdding: .month, value: -i, to: currentStart) { months.append(d) } }
        add("mesesGasto", ms {
            for start in months {
                _ = monthSpending(in: state, month: start, now: now, calendar: cal, notSpending: notSpending, subscriptionKeys: keys)
            }
        })
        add("seriesMes", ms {
            for start in months { _ = monthSeries(in: state, month: start, now: now, calendar: cal, notSpending: notSpending) }
        })
        add("prevision", ms { _ = monthForecast(in: state, now: now, calendar: cal, notSpending: notSpending, subscriptions: subs) })
        add("presupuestos", ms {
            _ = budgetStatuses(in: state, month: currentStart, now: now, calendar: cal, notSpending: notSpending, subscriptionKeys: keys)
        })
        add("medias", ms {
            _ = averageMonthlySpendingByCategory(in: state, before: currentStart, months: 3, calendar: cal,
                                                 notSpending: notSpending, subscriptionKeys: keys)
        })
        add("teQuedaban", ms {
            let byDate = state.movements.sorted { $0.date > $1.date }
            for bank in BankID.allCases {
                guard let current = ledger.balance(bank)?.cents, let reading = state.balances[bank] else { continue }
                _ = Ledger.balancesAfter(bank: bank, current: current, reading: reading, movements: byDate)
            }
        })
        let style = Date.FormatStyle(locale: Locale(identifier: "es_ES")).hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)
        add("formatoHoras", ms { for m in state.movements { _ = m.date.formatted(style) } })
        lines.append("suma=\(sum.rounded())ms")
        return lines
    }
}
