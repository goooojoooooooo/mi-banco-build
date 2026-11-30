import Foundation
import Testing
@testable import MiBancoCore

/// Tirones: lo que se calcula con memoria da EXACTAMENTE lo mismo que antes (sin memoria: `PureMemoSwitch.bypass`), sobre
/// el libro grande de la demo: mismas categorías, mismos totales, mismo orden.
@Suite struct TironesEquivalenciaTests {
    static let now = TironesMedicionTests.now
    static let state = BigLedgerFixture.state(now: now)

    /// Textos de comercio del libro grande y otros con trampa (pasarelas, Apple, sufijos, tildes, vacío).
    static var texts: [String] {
        let fromLedger = state.movements.flatMap { [$0.merchant, $0.bankMerchant, $0.note].compactMap { $0 } }
        let tricky = ["", " ", "APPLE.COM/BILL", "apple.com/bill itunes.com", "GOOGLE *Play", "PAYPAL *1234", "Uber BV",
                      "Bizum a Mari Luz", "TRANSFERENCIA ALQUILER", "Envío a Lucía", "Bar La Moda", "Carrefour Gasolinera",
                      "REPSOL COMERCIALIZADORA", "ZARA ES 1234 MADRID", "Mango Bar", "Café Ñandú S.L.U.", "To EUR Savings",
                      "Traspaso a hucha", "SUMUP *BAR PEPE", "ZETTLE_*TIENDA", "100 Montaditos", "O2", "HM Hospitales"]
        return Array(Set(fromLedger + tricky)).sorted()
    }

    private func reference<T>(_ body: () -> T) -> T {
        PureMemoSwitch.$bypass.withValue(true) { body() }
    }

    @Test func lasFuncionesDeTextoDanLoMismoConMemoria() {
        for text in Self.texts {
            let before = reference {
                (normalizeMerchant(text), cleanMerchantName(text), merchantDomain(for: text, isShop: true),
                 merchantDomain(for: text, isShop: false), keywordCategory(for: text), conceptKeywordCategory(for: text),
                 isGenericPayee(text), saysPersonPayment(text), mentionsOwnAccount(text))
            }
            // Dos veces: la primera llena la memoria, la segunda lee de ella.
            for _ in 0..<2 {
                #expect(normalizeMerchant(text) == before.0, "normalizar «\(text)»")
                #expect(normalizeMerchant(text) == normalizeMerchantUncached(text))
                #expect(cleanMerchantName(text) == before.1, "limpiar «\(text)»")
                #expect(merchantDomain(for: text, isShop: true) == before.2, "dominio en tienda «\(text)»")
                #expect(merchantDomain(for: text, isShop: false) == before.3, "dominio «\(text)»")
                #expect(keywordCategory(for: text) == before.4, "palabras clave «\(text)»")
                #expect(conceptKeywordCategory(for: text) == before.5, "concepto «\(text)»")
                #expect(isGenericPayee(text) == before.6)
                #expect(saysPersonPayment(text) == before.7)
                #expect(mentionsOwnAccount(text) == before.8)
            }
        }
    }

    @Test func lasCategoriasDelLibroGrandeSonLasMismas() {
        let state = Self.state
        let keys = Set(detectSubscriptions(in: state.movements, now: Self.now, calendar: .current).map(\.id))
        let before = reference { state.movements.map { categoryOf($0, in: state, subscriptionKeys: keys) } }
        #expect(before.contains(.supermercado) && before.contains(.personas) && before.contains(.suscripciones))
        for _ in 0..<2 {
            #expect(state.movements.map { categoryOf($0, in: state, subscriptionKeys: keys) } == before)
            #expect(state.movements.map { $0.logoDomain } == reference { state.movements.map { $0.logoDomain } })
        }
    }

    @Test func totalesSumasYListasDelLibroGrandeSonLosMismos() {
        let state = Self.state
        let now = Self.now
        let cal = Calendar.current
        let ledger = Ledger(state: state)
        let monthStart = cal.dateInterval(of: .month, for: now)?.start ?? now
        func everything() -> [String] {
            let transfers = ownTransferIDs(in: state.movements)
            let notSpending = spendingExclusions(in: state, now: now, ownTransfers: transfers)
            let subs = detectSubscriptions(in: state.movements, now: now, calendar: cal, notSpending: notSpending)
            let keys = Set(subs.map(\.id))
            var out: [String] = []
            out.append("\(BankID.allCases.map { ledger.balance($0).map { "\($0.cents)/\($0.estimated)" } ?? "-" })")
            out.append("\(String(describing: ledger.savingsBalance(now: now)))|\(String(describing: ledger.total(now: now)))")
            out.append("\(transfers.sorted { $0.uuidString < $1.uuidString })")
            out.append("\(notSpending.sorted { $0.uuidString < $1.uuidString })")
            out.append("\(unconfirmedCaptureIDs(in: state, now: now).sorted { $0.uuidString < $1.uuidString })")
            out.append("\(subs)")
            out.append("\(merchantHistories(in: state.movements, now: now, calendar: cal, notSpending: notSpending).sorted { $0.key < $1.key })")
            out.append("\(String(describing: spendingPace(movements: state.movements, now: now, calendar: cal, notSpending: notSpending)))")
            out.append("\(insights(for: state, now: now, calendar: cal, notSpending: notSpending))")
            for back in 0..<13 {
                let month = cal.date(byAdding: .month, value: -back, to: monthStart) ?? monthStart
                out.append("\(monthSpending(in: state, month: month, now: now, calendar: cal, notSpending: notSpending, subscriptionKeys: keys))")
                out.append("\(monthSeries(in: state, month: month, now: now, calendar: cal, notSpending: notSpending))")
            }
            out.append("\(budgetStatuses(in: state, month: monthStart, now: now, calendar: cal, notSpending: notSpending, subscriptionKeys: keys))")
            out.append("\(String(describing: averageMonthlySpendingByCategory(in: state, before: monthStart, months: 3, calendar: cal, notSpending: notSpending, subscriptionKeys: keys)))")
            out.append("\(String(describing: monthForecast(in: state, now: now, calendar: cal, notSpending: notSpending, subscriptions: subs)))")
            return out
        }
        let before = reference { everything() }
        let after = everything()
        #expect(after.count == before.count)
        for (a, b) in zip(after, before) { #expect(a == b) }
        #expect(everything() == before)
    }

    /// `total(now:)` es la suma de los saldos de los bancos y la remunerada: la instantánea la arma con la remunerada que
    /// ya calculó (sin repetir el emparejado de la remunerada).
    @Test func elTotalEsLaSumaDeBancosYRemunerada() {
        let ledger = Ledger(state: Self.state)
        let savings = ledger.savingsBalance(now: Self.now)
        #expect(savings != nil)
        #expect(ledger.total(now: Self.now) == Ledger.total(banks: ledger.banksTotal(), savings: savings))
        let noSavings = Ledger(state: LedgerState())
        #expect(noSavings.total(now: Self.now) == Ledger.total(banks: noSavings.banksTotal(), savings: nil))
    }
}
