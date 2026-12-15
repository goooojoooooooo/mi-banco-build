import Foundation
import Testing
@testable import MiBancoCore

private let madridCal: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Europe/Madrid")!
    c.locale = Locale(identifier: "es_ES")
    return c
}()

private func madrid(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
    madridCal.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
}

@Suite struct Onyx100ReleaseTests {

    // MARK: - 1. Cuenta remunerada y copias de seguridad

    @Test func savingsInterestClampsExtremeSpanAndAvoidsOverflow() {
        let ancient = madrid(1800, 1, 1)
        let now = madrid(2026, 11, 20)
        // Sin desbordamiento ni bucle millonario con copias corruptas de más de 100 años.
        let capped = savingsInterestCents(
            baselineCents: 1_000_000,
            baselineAt: ancient,
            flows: [SavingsFlow(date: madrid(1900, 1, 1), cents: Int.max / 2)],
            annualRateBasisPoints: 500_000,
            now: now,
            calendar: madridCal
        )
        #expect(capped >= 0)

        let baseline100y = madrid(1926, 11, 20)
        let interest100y = savingsInterestCents(
            baselineCents: 10_000,
            baselineAt: baseline100y,
            flows: [],
            annualRateBasisPoints: 200,
            now: now,
            calendar: madridCal
        )
        let interest200y = savingsInterestCents(
            baselineCents: 10_000,
            baselineAt: madrid(1826, 11, 20),
            flows: [],
            annualRateBasisPoints: 200,
            now: now,
            calendar: madridCal
        )
        #expect(interest100y == interest200y)
    }

    @Test func sanitizedForRestoreClampsSavingsBoundsAndUsesOnyxFileNames() throws {
        var state = LedgerState()
        state.savings = SavingsAccount(
            baselineCents: 999_999_999_999_999,
            baselineAt: Date(timeIntervalSince1970: -9_999_999_999),
            annualRateBasisPoints: 999_999
        )
        let data = try encodeBackup(state, exportedAt: madrid(2026, 11, 20, 9))
        let restored = try decodeBackup(data)
        let savings = try #require(restored.ledger.savings)
        #expect(savings.baselineCents == 100_000_000_000)
        #expect(savings.annualRateBasisPoints == 10_000)
        #expect(savings.baselineAt >= Date(timeIntervalSince1970: 946_684_800))

        #expect(backupFileName(exportedAt: madrid(2026, 11, 20, 9), calendar: madridCal) == "Onyx-2026-11-20.json")
        #expect(movementsCSVFileName(exportedAt: madrid(2026, 11, 20, 9), calendar: madridCal) == "Onyx-movimientos-2026-11-20.csv")
    }

    // MARK: - 2. Privacidad con el ojo cerrado (SEC-06 / C-3)

    @Test func lockScreenAndLiveActivityScrubDigitBearingShopsWhenEyeClosed() {
        let shops = ["100 Montaditos", "O2", "MERCADONA 4521"]
        for name in shops {
            let m = Movement(
                bank: .rev, amountCents: -1_250, merchant: name, kind: .payment,
                source: .notification, date: madrid(2026, 11, 20, 14), isShop: true
            )
            #expect(lockScreenMerchant(for: m, hidden: true) == nil)
            #expect(lockScreenMerchant(for: m, hidden: false) == name)

            let info = movementNotificationUserInfo(
                movement: m,
                balances: ["rev": 34_020],
                previousBalance: 35_270,
                estimated: false,
                merchantMonth: nil,
                todaySpentCents: 1_250,
                hidden: true,
                totalCents: 150_000,
                hasMultipleBalances: true
            )
            #expect(info["merchant"] == nil)
            #expect(info["amountCents"] == nil)
            #expect(info["balances"] == nil)
            #expect(info["hasMultipleBalances"] as? Bool == true)

            let face = LiveActivityFace(
                bank: "rev",
                merchant: name,
                isIncome: false,
                lastAmountCents: nil,
                balanceCents: nil,
                hasBalance: true,
                hidden: true,
                person: false,
                totalCents: nil,
                hasMultipleBalances: true,
                todaySpentCents: nil,
                hasTodaySpent: true,
                monthCount: 2,
                monthCents: nil,
                shop: true
            )
            #expect(face.headline == "Pago")
            #expect(!face.headline.contains { $0.isNumber })
            #expect(!face.spokenExtras.contains { $0.isNumber })
        }
    }

    @Test func alertUserInfoPassesSavingsAwareTotalWhenEyeOpen() {
        let m = Movement(
            bank: .rev, amountCents: -1_000, merchant: "Mercadona", kind: .payment,
            source: .notification, date: madrid(2026, 11, 20, 14), isShop: true
        )
        let info = movementNotificationUserInfo(
            movement: m,
            balances: ["rev": 34_020],
            previousBalance: 35_020,
            estimated: false,
            merchantMonth: nil,
            todaySpentCents: 1_000,
            hidden: false,
            totalCents: 534_020,
            hasMultipleBalances: true
        )
        #expect(info["hasMultipleBalances"] as? Bool == true)
        #expect(info["totalCents"] as? Int == 534_020)
    }

    // MARK: - 3. Movimientos de solo día antes de las 12:00

    @Test func dayOnlyMovementsVisibleBeforeNoonAcrossBriefingInsightsAndPendingMoves() {
        let morningNow = madrid(2026, 11, 20, 9, 30)
        let noonToday = madrid(2026, 11, 20, 12, 0)
        let since = madrid(2026, 11, 19, 20, 0)

        let dayOnlyMove = Movement(
            bank: .ima, amountCents: -20_000, merchant: "Transferencia a Revolut", kind: .payment,
            source: .bank, date: noonToday, bankRef: "bk-1", bankStatus: .booked,
            importedAt: madrid(2026, 11, 20, 9, 0), dayOnly: true
        )
        let largeDayOnly = Movement(
            bank: .rev, amountCents: -35_000, merchant: "MediaMarkt", kind: .payment,
            source: .bank, date: noonToday, isShop: true, bankRef: "bk-2", bankStatus: .booked,
            importedAt: madrid(2026, 11, 20, 9, 5), dayOnly: true
        )

        // 1. BriefingInput: visible a las 09:30 aunque la fecha de solo día sea las 12:00.
        let state = LedgerState(
            balances: [.rev: ManualBalance(cents: 50_000, setAt: since, fromBank: true)],
            movements: [dayOnlyMove, largeDayOnly]
        )
        let known = movementsKnown(in: state, since: since, now: morningNow)
        #expect(known.contains { $0.id == dayOnlyMove.id })
        #expect(known.contains { $0.id == largeDayOnly.id })

        // 2. Insights: pago grande de solo día de hoy ya aparece a las 09:30.
        let feed = insights(for: state, now: morningNow, calendar: madridCal)
        #expect(feed.contains { $0.kind == .largePayment && $0.movementID == largeDayOnly.id })

        // 3. PendingMove: un traspaso creado a las 08:30 se marca hecho con la fila de solo día a las 09:30.
        let pending = PendingMove(from: .ima, target: .own(.rev), amountCents: 20_000, createdAt: madrid(2026, 11, 20, 8, 30))
        #expect(moveState(pending, movements: [dayOnlyMove], now: morningNow) == .done(movementID: dayOnlyMove.id))
    }

    // MARK: - 4. Importes, Wallet 0 € y Parser de notificaciones

    @Test func moneyParsesUnicodeMinusPlusAndLowercaseEurAndWalletZeroIsIgnored() {
        #expect(parseAmountToCents("−12,50 €") == 1_250)
        #expect(parseAmountToCents("+45,00 eur") == 4_500)
        #expect(parseAmountToCents("19.99 eur") == 1_999)

        var ledger = Ledger()
        let outcome = ledger.ingest(.wallet(bank: .rev, amount: "0,00 €", merchant: "Apple"), now: madrid(2026, 11, 20, 10))
        #expect(outcome == .ignored)
        #expect(ledger.state.movements.isEmpty)
        #expect(ledger.state.unread.isEmpty)
    }

    @Test func notificationParserEnglishPrepositionsRefundsOTPAndNegation() {
        // Inglés: "to" / "from" / "sent you" / "paid you"
        if case .movement(let m) = parseNotification(bank: .rev, title: "Revolut", subtitle: nil, body: "Payment of €9.99 to Up To Date") {
            #expect(m.merchant == "Up To Date")
            #expect(m.amountCents == 999)
        } else {
            Issue.record("Expected movement for 'to Up To Date'")
        }

        if case .movement(let m) = parseNotification(bank: .rev, title: "Revolut", subtitle: nil, body: "Alice sent you €25.00") {
            #expect(m.kind == .income)
            #expect(m.personPayment == true)
            #expect(m.merchant == "Alice")
        } else {
            Issue.record("Expected person income for 'Alice sent you'")
        }

        // Reembolso de comercio en inglés no debe marcarse como persona
        if case .movement(let m) = parseNotification(bank: .rev, title: "Revolut", subtitle: nil, body: "Amazon sent you a refund of €14.99") {
            #expect(m.kind == .income)
            #expect(m.personPayment == false)
        } else {
            Issue.record("Expected refund movement for Amazon")
        }

        // "Envíos Express" no es envío a persona
        if case .movement(let m) = parseNotification(bank: .ima, title: "imagin", subtitle: nil, body: "Compra de 6,50 € en Envíos Express") {
            #expect(m.personPayment == false)
        } else {
            Issue.record("Expected shop movement for Envíos Express")
        }

        // OTP agrupado 3+3 y "passcode", enmascarado solo en la frase del código
        #expect(parseNotification(bank: .rev, title: "Revolut", subtitle: nil, body: "Your passcode is 482 913. Do not share it.") == .ignore)
        let masked = maskingVerificationCodes("Tu código es 482-913. Referencia 12345.")
        #expect(!masked.contains("482"))
        #expect(!masked.contains("913"))
        #expect(masked.contains("12345"))

        // Negación acotada: "si" lejano no invalida un cargo real
        if case .movement(let m) = parseNotification(
            bank: .rev, title: "Revolut", subtitle: nil,
            body: "Pago de 18,00 € en Zara. Si tienes cualquier duda sobre tus ventajas, consulta la app."
        ) {
            #expect(m.amountCents == 1_800)
        } else {
            Issue.record("Expected valid movement when 'Si' is unrelated")
        }
    }

    // MARK: - 5. displayMerchant en búsqueda, suscripciones y CSV + counterparty en avisos/Nyx

    @Test func displayMerchantUsedInSearchSubscriptionsAndCSVPreservingFormulaEscape() {
        let base = Movement(
            bank: .rev, amountCents: -999, merchant: "Card", kind: .payment,
            source: .notification, date: madrid(2026, 10, 15, 10), bankMerchant: "Spotify"
        )
        let second = Movement(
            bank: .rev, amountCents: -999, merchant: "Card", kind: .payment,
            source: .notification, date: madrid(2026, 11, 15, 10), bankMerchant: "Spotify"
        )
        let tabFormula = Movement(
            bank: .ima, amountCents: -500, merchant: "\tTab", kind: .payment,
            source: .notification, date: madrid(2026, 11, 16, 10)
        )
        let state = LedgerState(movements: [base, second, tabFormula])

        let hits = searchMovements(state.movements, query: "Spotify")
        #expect(hits.count == 2)

        let subs = detectSubscriptions(in: state.movements, now: madrid(2026, 11, 20), calendar: madridCal)
        #expect(subs.contains { $0.merchant == "Spotify" })

        let csv = movementsCSV(state, now: madrid(2026, 11, 20), calendar: madridCal)
        #expect(csv.contains(";Spotify;"))
        #expect(csv.contains(";'\tTab;"))
    }

    @Test func counterpartyPropagatesToSubscriptionInsightsRemindersNyxShortfallAndSuggestMute() {
        let now = madrid(2026, 11, 20, 10)
        let personSub1 = Movement(
            bank: .rev, amountCents: -45_000, merchant: "Carlos Pérez", kind: .payment,
            source: .notification, date: madrid(2026, 9, 21, 10), isShop: false, personPayment: true
        )
        let personSub2 = Movement(
            bank: .rev, amountCents: -45_000, merchant: "Carlos Pérez", kind: .payment,
            source: .notification, date: madrid(2026, 10, 21, 10), isShop: false, personPayment: true
        )
        let state = LedgerState(
            balances: [.rev: ManualBalance(cents: 5_000, setAt: now, fromBank: true)],
            movements: [personSub1, personSub2]
        )

        // 1. Insight subscriptionUpcoming oculta el nombre de persona con ojo cerrado
        let upcomingInsights = insights(for: state, now: now, calendar: madridCal).filter { $0.kind == .subscriptionUpcoming }
        #expect(!upcomingInsights.isEmpty)
        for insight in upcomingInsights {
            #expect(insight.facts.counterparty == .person)
            let closed = notificationText(for: insight, hidden: true)
            #expect(!closed.title.contains("Carlos"))
        }

        // 2. Recordatorio de suscripción respeta counterparty
        let reminder = subscriptionReminderText(
            merchant: "Carlos Pérez", amountCents: 45_000, bank: .rev, hidden: true, counterparty: .person
        )
        #expect(!reminder.title.contains("Carlos"))
        #expect(!reminder.title.contains { $0.isNumber })

        // 3. Nyx shortfall marca merchantIsShop == false para personas
        let obs = nyxMoneyObservations(
            state: state, book: AccountBook(), newMovementIDs: [],
            moment: .open, now: now, calendar: madridCal
        )
        let shortfall = obs.first { $0.situation == .shortfall }
        #expect(shortfall != nil)
        #expect(shortfall?.facts.merchantIsShop == false)

        // 4. Nyx suggestMute preserva merchantIsShop == false si alguna entrada descartada era persona
        var mem = NyxMemory()
        let personObs = NyxObservation(
            situation: .largePayment, subject: "p1", priority: .normal, observedAt: madrid(2026, 11, 10),
            facts: NyxFacts(merchant: "Carlos Pérez", bank: .rev, cents: 45_000, merchantIsShop: false)
        )
        mem.record(personObs, delivery: .list, now: madrid(2026, 11, 10))
        mem.merchantDismissals[normalizeMerchant("Carlos Pérez")] = [madrid(2026, 11, 12), madrid(2026, 11, 18)]
        let learning = nyxLearningObservations(
            memory: mem, alertSettings: AlertSettings(), mutedMerchants: [],
            now: now, calendar: madridCal
        )
        let muteProposal = learning.first { $0.situation == .suggestMute }
        #expect(muteProposal != nil)
        #expect(muteProposal?.facts.merchantIsShop == false)
    }

    // MARK: - 6. Categorías, traspasos a bolsillos y asistente

    @Test func categoriesHandleCardReaderPrefixesAndLuzWordBoundaries() {
        let state = LedgerState()
        let zettleCafe = Movement(
            bank: .rev, amountCents: -420, merchant: "Zettle *Cafe Central", kind: .payment,
            source: .notification, date: madrid(2026, 11, 20), isShop: true
        )
        let sqBakery = Movement(
            bank: .rev, amountCents: -650, merchant: "SQ *Cafe Sol", kind: .payment,
            source: .notification, date: madrid(2026, 11, 20), isShop: true
        )
        let reciboLuz = Movement(
            bank: .ima, amountCents: -6_800, merchant: "Transferencia recibo luz", kind: .payment,
            source: .notification, date: madrid(2026, 11, 20), isShop: false
        )
        let mariLuz = Movement(
            bank: .ima, amountCents: -2_000, merchant: "Bizum a Mari Luz", kind: .payment,
            source: .notification, date: madrid(2026, 11, 20), isShop: false, personPayment: true
        )

        #expect(categoryOf(zettleCafe, in: state, subscriptionKeys: []) == .comerFuera)
        #expect(categoryOf(sqBakery, in: state, subscriptionKeys: []) == .comerFuera)
        #expect(categoryOf(reciboLuz, in: state, subscriptionKeys: []) == .casa)
        #expect(categoryOf(mariLuz, in: state, subscriptionKeys: []) == .personas)
    }

    @Test func ownPocketTransfersExcludedFromSpendingWithoutTouchingSavings() {
        let pocket = Movement(
            bank: .rev, amountCents: -5_000, merchant: "To pocket Viaje", kind: .payment,
            source: .notification, date: madrid(2026, 11, 20), isShop: false
        )
        let vault = Movement(
            bank: .rev, amountCents: -3_000, merchant: "To Vault", kind: .payment,
            source: .notification, date: madrid(2026, 11, 20), isShop: false
        )
        let hucha = Movement(
            bank: .ima, amountCents: -2_000, merchant: "Traspaso a hucha", kind: .payment,
            source: .notification, date: madrid(2026, 11, 20), isShop: false
        )
        let shop = Movement(
            bank: .rev, amountCents: -1_500, merchant: "Pocket Shop", kind: .payment,
            source: .notification, date: madrid(2026, 11, 20), isShop: true
        )

        #expect(isOwnPocketTransfer(pocket))
        #expect(isOwnPocketTransfer(vault))
        #expect(isOwnPocketTransfer(hucha))
        #expect(!isOwnPocketTransfer(shop))
        #expect(!isSavingsTransfer(pocket))
        #expect(!isSavingsTransfer(vault))
        #expect(!isSavingsTransfer(hucha))

        let ids = ownTransferIDs(in: [pocket, vault, hucha, shop])
        #expect(ids.contains(pocket.id))
        #expect(ids.contains(vault.id))
        #expect(ids.contains(hucha.id))
        #expect(!ids.contains(shop.id))
    }

    @Test func assistantRoutesSaludAndGuardsDigitMerchantWhenEyeClosed() {
        let now = madrid(2026, 11, 20, 12)
        let m100 = Movement(
            bank: .rev, amountCents: -1_200, merchant: "100 Montaditos", kind: .payment,
            source: .notification, date: madrid(2026, 11, 18, 14), isShop: true
        )
        let state = LedgerState(movements: [m100])

        for q in ["¿Cuánto he gastado en peluquería?", "¿Cuánto llevo en barbería?", "¿Cuánto gasté en salud y cuidado?", "Gasto en cuidado"] {
            let intent = routeAssistantQuestion(q, state: state, portfolio: nil, now: now, calendar: madridCal)
            if case .spending(_, let category, _, _) = intent {
                #expect(category == .salud, "Pregunta: \(q)")
            } else {
                Issue.record("Esperaba .spending(.salud) para '\(q)', obtuve \(intent)")
            }
        }

        let answer = answerQuestion(
            "¿Cuánto he gastado en 100 Montaditos?",
            state: state, portfolio: nil, book: AccountBook(),
            now: now, calendar: madridCal
        )
        for line in answer.lines {
            let closedText = render(line.shownParts(hidden: true), .masked)
            #expect(!closedText.contains { $0.isNumber }, "No puede haber dígitos con el ojo cerrado: \(closedText)")
        }
    }

    // MARK: - 7. Extractos (CaixaBank y Revolut) y Open Banking

    @Test func caixaBankSkipsPreambleAndUsesMasDatosForGenericMovimiento() throws {
        let csv = """
        CaixaBank - Extracto de cuenta
        Cuenta;ES91 2100 0418 4502 0005 1332
        Fecha;Movimiento;Más datos;Importe;Saldo
        18/11/2026;COMPRA TARJETA;MERCADONA;-12,50;1.000,00
        17/11/2026;TRANSFERENCIA DE CARLOS;BIZUM COMIDA;25,00;1.012,50
        """
        let parsed = try parseStatement(Data(csv.utf8), expected: .ima, now: madrid(2026, 11, 20), calendar: madridCal)
        #expect(parsed.format == .caixabank)
        #expect(parsed.records.count == 2)
        #expect(parsed.records[0].merchant == "Mercadona")
        #expect(parsed.records[1].merchant == "TRANSFERENCIA DE CARLOS" || parsed.records[1].merchant?.lowercased().contains("carlos") == true)
    }

    @Test func revolutSpanishCurrencyPocketIsNotPersonPayment() throws {
        let csv = """
        Tipo,Producto,Fecha de inicio,Fecha de finalización,Descripción,Importe,Comisión,Divisa,Estado,Saldo
        Transferencia,Actual,2026-11-18 10:00:00,2026-11-18 10:00:01,A USD,-20.00,0.00,EUR,COMPLETADO,240.20
        """
        let parsed = try parseStatement(Data(csv.utf8), expected: .rev, now: madrid(2026, 11, 20), calendar: madridCal)
        #expect(parsed.records.count == 1)
        #expect(parsed.records[0].personPayment == false)
    }

    @Test func bankSelectionCaseInsensitiveCACCAndCompactISOTransferCode() {
        let accounts = [
            EBAccount(uid: "1", currency: "eur", cashAccountType: "cacc", name: "Principal"),
            EBAccount(uid: "2", currency: "EUR", cashAccountType: "svgs", name: "Ahorro"),
        ]
        #expect(selectAccounts(accounts).map(\.uid) == ["1"])

        let tx = EBTransaction(
            transactionAmount: EBAmount(currency: "EUR", amount: "50.00"),
            creditDebitIndicator: "DBIT",
            status: .book,
            transactionDate: "2026-11-18",
            creditor: EBParty(name: "Ana"),
            bankTransactionCode: EBBankTransactionCode(description: nil, code: "PMNT-ICDT-STDO", subCode: nil)
        )
        let records = bankRecords(from: [tx], bank: .ima, calendar: madridCal)
        #expect(records.count == 1)
        #expect(records[0].personPayment == true)
    }

    // MARK: - 8. AccountBook Mirror vacío y spokenMaskedIBAN

    @Test func accountBookAndPayeeHideFieldsFromMirrorAndSpokenMaskedIBANHasNoBullets() {
        var book = AccountBook()
        book.setIBAN("ES9121000418450200051332", for: .ima)
        let payee = Payee(name: "Laura", iban: "ES9121000418450200051332", phone: "+34 612 345 678")
        book.payees = [payee]

        #expect(Mirror(reflecting: book).children.isEmpty)
        #expect(Mirror(reflecting: payee).children.isEmpty)

        let spoken = spokenMaskedIBAN("ES9121000418450200051332")
        #expect(spoken == "IBAN ES91, acabado en 1332")
        #expect(!spoken.contains("•"))
    }

    // MARK: - 9. SEC-11 URL de Isla Dinámica y preámbulo en extractos de Trade Republic

    @Test func liveActivityURLNeverTriggersBankCallbackAndTRPreambleSkipsCleanly() throws {
        var c = URLComponents()
        c.scheme = "mibanco"
        c.host = "live-activity"
        let liveURL = try #require(c.url)
        #expect(!isBankCallbackURL(liveURL))
        #expect(!shouldHandleIncomingBankCallback(liveURL, pending: .valid(.rev)))

        let trCSV = """
        Trade Republic Export
        Account: Cash & Securities
        datetime,account_type,type,asset_class,name,symbol,shares,price,amount,fee,tax,currency,transaction_id
        2026-11-18T10:00:00Z,SECURITIES,BUY,ETF,MSCI World,IE00B4L5Y983,2,100.00,-200.00,-1.00,0.00,EUR,tr-1
        """
        let data = Data(trCSV.utf8)
        let table = try #require(try CSVTable.parseSkippingPreamble(data, matching: {
            StatementFormat.detect(CSVTable(headers: $0, rows: [])) == .tradeRepublic
        }))
        let rows = try parseTradeRepublicExport(table, calendar: madridCal)
        #expect(rows.count == 1)
        #expect(rows[0].symbol == "IE00B4L5Y983")
        #expect(rows[0].amountCents == -20_000)
    }

    // MARK: - 10. Guardas contra colisiones de frases en SwiftUI (build 6)

    private static var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    @Test func timelineViewStatusHelpersWrapMultipleLinesInVStack() throws {
        let checks: [(path: String, marker: String)] = [
            ("App/Views/SettingsView.swift", "private struct SettingsBankStatusText: View"),
            ("App/Views/Home/AccountCardView.swift", "private struct CardBackStatusLines: View"),
            ("App/Views/Banks/BankLinkView.swift", "private struct BankLiveStatusText: View"),
        ]
        for check in checks {
            let source = try String(contentsOf: Self.repoRoot.appendingPathComponent(check.path), encoding: .utf8)
            let start = try #require(source.range(of: check.marker), "Falta \(check.marker) en \(check.path)")
            let tail = String(source[start.lowerBound...])
            // El bloque de la vista que envuelve el TimelineView debe apilar sus líneas en un VStack explícito.
            let slice = String(tail.prefix(2_400))
            #expect(slice.contains("VStack(alignment: .leading"),
                    "\(check.marker) en \(check.path) debe envolver sus textos en VStack dentro de TimelineView para no solaparlos")
            #expect(!slice.contains("@ViewBuilder\n    private func content(now:"),
                    "\(check.marker) no debe devolver un TupleView sin VStack dentro de TimelineView")
            #expect(!slice.contains("@ViewBuilder\n    private func linesView(now:"),
                    "\(check.marker) no debe devolver un TupleView sin VStack dentro de TimelineView")
        }
    }

    @Test func flowLayoutsAndCrossfadesGuardAgainstTextOverlap() throws {
        let alerts = try String(contentsOf: Self.repoRoot.appendingPathComponent("App/Views/Alerts/AlertsView.swift"), encoding: .utf8)
        let pStart = try #require(alerts.range(of: "struct ParagraphFlow: Layout"))
        let pSlice = String(alerts[pStart.lowerBound...].prefix(2_500))
        #expect(pSlice.contains("wrapEpsilon"), "ParagraphFlow debe aplicar margen frente al redondeo de píxel")
        #expect(pSlice.contains("ceil("), "ParagraphFlow.sizeThatFits debe redondear hacia arriba")

        let briefing = try String(contentsOf: Self.repoRoot.appendingPathComponent("App/Views/Briefing/BriefingLineView.swift"), encoding: .utf8)
        let sStart = try #require(briefing.range(of: "private struct SentenceFlow: Layout"))
        let sSlice = String(briefing[sStart.lowerBound...])
        #expect(sSlice.contains("wrapEpsilon"), "SentenceFlow debe aplicar margen frente al redondeo de píxel")
        #expect(sSlice.contains("ceil("), "SentenceFlow.sizeThatFits debe redondear hacia arriba")

        let header = try String(contentsOf: Self.repoRoot.appendingPathComponent("App/Views/Spending/SpendingHeader.swift"), encoding: .utf8)
        #expect(header.contains(".transaction(value: hidden)"),
                "SpendingSentences no debe cruzar con opacidad la frase oculta y la visible al tocar el ojo")
        #expect(header.contains("sequentialFade"),
                "MonthSelector debe fundir en dos tiempos para no montar dos meses a la vez")
    }
}
