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
                      "Traspaso a hucha", "SUMUP *BAR PEPE", "ZETTLE_*TIENDA", "100 Montaditos", "O2", "HM Hospitales",
                      // Unión con plan-1 (comercios 3 / detalles 2): número de tienda delante, «www.», farmacia
                      // abreviada, cadena con lo de una tienda detrás, «market» y final pegado.
                      "777 - PcComponentes", "777-PcComponentes", "7-Eleven", "www.instant-gaming.com*ABC123",
                      "Fcia. Centro", "MP**DIA 18145 GETAFE", "GAME 135 MADRID PLENILUNIO", "Zara Online", "Dia 15",
                      "Market Bar", "Asia Market", "Time Out Market", "SUMUP *BOBAKTCG", "WL *STEAM PURCHASE"]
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
            // Unión con plan-1: el nombre limpio en palabras y el dominio con y sin código de comercio, como los pide
            // `spendingCategory`.
            let beforeNames = reference { cleanedMerchantTokens(text) }
            let beforeWithMCC = reference {
                merchantDomain(for: text, cleaned: beforeNames.cleaned, unpeeled: beforeNames.unpeeled, isShop: true,
                               hasMCC: true)
            }
            let beforeWords = reference { keywordCategory(tokens: beforeNames.cleaned) }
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
                let names = cleanedMerchantTokens(text)
                #expect(names.cleaned == beforeNames.cleaned && names.unpeeled == beforeNames.unpeeled, "palabras «\(text)»")
                #expect(merchantDomain(for: text, cleaned: names.cleaned, unpeeled: names.unpeeled, isShop: true,
                                       hasMCC: true) == beforeWithMCC, "dominio con MCC «\(text)»")
                #expect(keywordCategory(tokens: names.cleaned) == beforeWords, "palabras clave en palabras «\(text)»")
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

    /// Todo lo que la instantánea pide a Core, como valores (no como texto: el orden de un diccionario al escribirlo no
    /// dice nada).
    private struct Everything: Equatable {
        var balances: [Int?] = []
        var estimated: [Bool?] = []
        var savings: SavingsBalance?
        var savingsToConfirm: [Movement] = []
        var total: Int?
        var transfers = Set<UUID>()
        var notSpending = Set<UUID>()
        var unconfirmed = Set<UUID>()
        var subscriptions: [Subscription] = []
        var histories: [String: MerchantHistory] = [:]
        var pace: SpendingPace?
        var insights: [Insight] = []
        var months: [MonthSpending] = []
        var series: [MonthSeries] = []
        var budgets: [BudgetStatus] = []
        var averageTotal: Int?
        var averageByCategory: [SpendingCategory: Int]?
        var forecast: MonthForecast?
    }

    @Test func totalesSumasYListasDelLibroGrandeSonLosMismos() {
        let state = Self.state
        let now = Self.now
        let cal = Calendar.current
        let ledger = Ledger(state: state)
        let monthStart = cal.dateInterval(of: .month, for: now)?.start ?? now
        func everything() -> Everything {
            var out = Everything()
            out.transfers = ownTransferIDs(in: state.movements)
            out.notSpending = spendingExclusions(in: state, now: now, ownTransfers: out.transfers)
            let notSpending = out.notSpending
            out.subscriptions = detectSubscriptions(in: state.movements, now: now, calendar: cal, notSpending: notSpending)
            let keys = Set(out.subscriptions.map(\.id))
            out.balances = BankID.allCases.map { ledger.balance($0)?.cents }
            out.estimated = BankID.allCases.map { ledger.balance($0)?.estimated }
            out.savings = ledger.savingsBalance(now: now)
            out.savingsToConfirm = ledger.savingsTransfersToConfirm(now: now)
            out.total = ledger.total(now: now)
            out.unconfirmed = unconfirmedCaptureIDs(in: state, now: now)
            out.histories = merchantHistories(in: state.movements, now: now, calendar: cal, notSpending: notSpending)
            out.pace = spendingPace(movements: state.movements, now: now, calendar: cal, notSpending: notSpending)
            out.insights = insights(for: state, now: now, calendar: cal, notSpending: notSpending)
            for back in 0..<13 {
                let month = cal.date(byAdding: .month, value: -back, to: monthStart) ?? monthStart
                out.months.append(monthSpending(in: state, month: month, now: now, calendar: cal, notSpending: notSpending,
                                                subscriptionKeys: keys))
                out.series.append(monthSeries(in: state, month: month, now: now, calendar: cal, notSpending: notSpending))
            }
            out.budgets = budgetStatuses(in: state, month: monthStart, now: now, calendar: cal, notSpending: notSpending,
                                         subscriptionKeys: keys)
            let average = averageMonthlySpendingByCategory(in: state, before: monthStart, months: 3, calendar: cal,
                                                           notSpending: notSpending, subscriptionKeys: keys)
            out.averageTotal = average?.total
            out.averageByCategory = average?.byCategory
            out.forecast = monthForecast(in: state, now: now, calendar: cal, notSpending: notSpending,
                                         subscriptions: out.subscriptions)
            return out
        }
        let before = reference { everything() }
        // El libro grande ejerce todas las piezas: traspasos, remunerada, suscripciones, gasto de cada mes.
        #expect(!before.transfers.isEmpty && before.savings != nil && !before.subscriptions.isEmpty)
        #expect(before.months.contains { $0.totalCents > 0 })
        for _ in 0..<2 {
            let after = everything()
            #expect(after.balances == before.balances && after.estimated == before.estimated)
            #expect(after.savings == before.savings && after.total == before.total)
            #expect(after.savingsToConfirm == before.savingsToConfirm)
            #expect(after.transfers == before.transfers && after.notSpending == before.notSpending)
            #expect(after.unconfirmed == before.unconfirmed)
            #expect(after.subscriptions == before.subscriptions)
            #expect(after.histories == before.histories)
            #expect(after.pace == before.pace)
            #expect(after.insights == before.insights)
            #expect(after.months == before.months)
            #expect(after.series == before.series)
            #expect(after.budgets == before.budgets)
            #expect(after.averageTotal == before.averageTotal && after.averageByCategory == before.averageByCategory)
            #expect(after.forecast == before.forecast)
        }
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
