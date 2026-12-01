import Foundation
import Testing
@testable import MiBancoCore

// Remunerada 2, ronda de arreglos 4: cuando el par pendiente↔apuntado EMPATA (más de un pendiente del mismo importe podía
// ser el del apuntado, o más de un apuntado el del pendiente; filas de solo día a mediodía del mismo día) nada se decide
// en silencio: no pasa ningún «ya estaba», el apuntado queda por confirmar, salvo que un único pendiente lleve un «No,
// súmalo» explícito y su apuntado sea claro. Y la consulta de después de guardar tiene su propia cuenta automática.

private let madrid: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Europe/Madrid")!
    return c
}()

private func nov(_ day: Int, _ hour: Int = 12, _ minute: Int = 0, _ second: Int = 0) -> Date {
    madrid.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute, second: second))!
}

private func pending(_ ref: String, day: Int = 10) -> BankRecord {
    BankRecord(ref: ref, bank: .rev, amountCents: -2_000, timing: .transactionDay(nov(day)), status: .pending,
               merchant: "To Cuenta Remunerada")
}

private func booked(_ ref: String, day: Int = 10) -> BankRecord {
    BankRecord(ref: ref, bank: .rev, amountCents: -2_000, timing: .bookingDay(nov(day)), status: .booked,
               merchant: "To Cuenta Remunerada")
}

private func reconcile(_ l: inout Ledger, _ records: [BankRecord], now: Date) {
    _ = l.reconcile(records, bank: .rev, channel: .bank, coverage: DateInterval(start: nov(1, 0), end: now), now: now,
                    calendar: madrid)
}

private func moved(_ l: Ledger, now: Date) -> Int? {
    l.savingsBalance(now: now).map { $0.cents - 100_000 }
}

private func id(_ l: Ledger, _ ref: String) -> UUID? {
    l.state.movements.first { $0.bankRef == ref }?.id
}

private func asked(_ l: Ledger, now: Date) -> [String?] {
    l.savingsTransfersToConfirm(now: now).map(\.bankRef).sorted { ($0 ?? "") < ($1 ?? "") }
}

private func refs(_ l: Ledger) -> [String?] {
    l.state.movements.map(\.bankRef).sorted { ($0 ?? "") < ($1 ?? "") }
}

/// Base de 1.000,00 € el día 10 a las 10:00. La consulta de después de guardar acaba a las 10:02 (tardía) y trae `pc`: por
/// confirmar, y el dueño responde «Sí, ya estaba». Por la tarde cancela ese traspaso y lo rehace el mismo día: `p2`, visto
/// después de esa consulta (claramente posterior: cuenta solo).
private func cancelledAndRedone() -> Ledger {
    var l = Ledger(state: LedgerState())
    l.setSavings(balanceCents: 100_000, annualRateBasisPoints: nil, now: nov(10, 10))
    reconcile(&l, [pending("pc")], now: nov(10, 10, 2))
    l.noteSavingsRefresh(syncedAt: nov(10, 10, 2))
    l.answerSavingsTransfer(id: id(l, "pc")!, alreadyIncluded: true)
    reconcile(&l, [pending("pc"), pending("p2")], now: nov(10, 13))
    return l
}

/// Lo mismo sin ninguna consulta de después de guardar: `pc` y `p2` son los dos por confirmar. El dueño responde «Sí, ya
/// estaba» al cancelado y «No, súmalo» al nuevo.
private func cancelledYesRedoneAdd() -> Ledger {
    var l = Ledger(state: LedgerState())
    l.setSavings(balanceCents: 100_000, annualRateBasisPoints: nil, now: nov(10, 10))
    reconcile(&l, [pending("pc")], now: nov(10, 10, 40))
    l.answerSavingsTransfer(id: id(l, "pc")!, alreadyIncluded: true)
    reconcile(&l, [pending("pc"), pending("p2")], now: nov(10, 13))
    l.answerSavingsTransfer(id: id(l, "p2")!, alreadyIncluded: false)
    return l
}

@Suite struct SavingsConfirmRound4Tests {

    // MARK: A · cancelado y rehecho el mismo día (empate de `twinPairs`)

    @Test func startingPointCountsTheRedoneTransferOnce() {
        let l = cancelledAndRedone()
        #expect(moved(l, now: nov(10, 14)) == 2_000)
        #expect(asked(l, now: nov(10, 14)).isEmpty)
        let both = cancelledYesRedoneAdd()
        #expect(moved(both, now: nov(10, 14)) == 2_000)
        #expect(asked(both, now: nov(10, 14)).isEmpty)
    }

    @Test func cancelledYesVanishesWhileTheRedoneStaysAndItsBookedRowArrives() {
        // `pc` («Sí, ya estaba») desaparece; llegan juntos `p2` (sigue pendiente) y `b2`, un apuntado con otra clave que puede
        // ser de cualquiera de los dos. El «ya estaba» de `pc` no pasa: `b2` queda por confirmar, nunca fuera en silencio, y
        // `p2`, que sigue, conserva lo suyo (ronda 5: cuenta por sí mismo).
        var l = cancelledAndRedone()
        reconcile(&l, [pending("p2"), booked("b2")], now: nov(10, 18))
        #expect(refs(l) == ["b2", "p2"])
        #expect(asked(l, now: nov(10, 20)) == ["b2"])
        #expect(moved(l, now: nov(10, 20)) == 2_000)
        #expect(l.state.savings?.transferAnswers?[id(l, "b2")!.uuidString] == nil)
        // El dueño responde que `b2` ya estaba (era el primero): el rehecho sigue contando una vez, también al apuntarse.
        l.answerSavingsTransfer(id: id(l, "b2")!, alreadyIncluded: true)
        #expect(moved(l, now: nov(10, 20)) == 2_000)
        let redone = id(l, "p2")
        reconcile(&l, [booked("b2"), booked("b3", day: 11)], now: nov(11, 9))
        #expect(refs(l) == ["b2", "b3"])
        #expect(id(l, "b3") == redone)
        #expect(moved(l, now: nov(11, 20)) == 2_000)
        #expect(asked(l, now: nov(11, 20)).isEmpty)
    }

    @Test func bookedRowArrivingWhileBothPendingRowsStayWaitsUntilOneLeaves() {
        // Los tres presentes (cierre): sus dos pendientes posibles siguen y ya llevan la cuenta, así que el apuntado no se
        // decide, no cuenta ni se pregunta todavía. Los pendientes conservan lo suyo: uno fuera y otro contado.
        var l = cancelledAndRedone()
        reconcile(&l, [pending("pc"), pending("p2"), booked("b2")], now: nov(10, 18))
        #expect(moved(l, now: nov(10, 20)) == 2_000)
        #expect(asked(l, now: nov(10, 20)).isEmpty)
        // Se va `pc`: ahora se decide. Dos pendientes posibles con resultados distintos: se pregunta. `p2` sigue contando.
        reconcile(&l, [pending("p2"), booked("b2")], now: nov(10, 22))
        #expect(refs(l) == ["b2", "p2"])
        #expect(asked(l, now: nov(10, 23)) == ["b2"])
        #expect(moved(l, now: nov(10, 23)) == 2_000)
    }

    @Test func bothPendingRowsVanishInTheSyncWhereTheBookedRowArrives() {
        // `pc` («Sí, ya estaba») y `p2` (posterior) desaparecen en la consulta en que llega `b2`: no se sabe de cuál es. Se
        // pregunta: ni se pierde el traspaso nuevo en silencio ni se suma sin preguntar.
        var l = cancelledAndRedone()
        reconcile(&l, [booked("b2", day: 11)], now: nov(11, 9))
        #expect(refs(l) == ["b2"])
        #expect(asked(l, now: nov(11, 20)) == ["b2"])
        #expect(moved(l, now: nov(11, 20)) == 0)
        #expect(l.state.savings?.transferAnswers == nil)
        // Otra consulta no lo cambia.
        reconcile(&l, [booked("b2", day: 11)], now: nov(11, 14))
        #expect(asked(l, now: nov(11, 20)) == ["b2"])
        l.answerSavingsTransfer(id: id(l, "b2")!, alreadyIncluded: false)
        #expect(moved(l, now: nov(11, 20)) == 2_000)
        #expect(asked(l, now: nov(11, 20)).isEmpty)
    }

    @Test func implicitAlreadyIncludedIsNotCarriedOnATie() {
        // `pc` se vio ANTES de poner la base (ya estaba dentro, sin preguntar) y se cancela; `p2` es posterior. Los dos se van
        // cuando llega `b2`: el «ya estaba» implícito no pasa; se pregunta.
        var l = Ledger(state: LedgerState())
        reconcile(&l, [pending("pc")], now: nov(10, 9))
        l.setSavings(balanceCents: 100_000, annualRateBasisPoints: nil, now: nov(10, 10))
        l.noteSavingsRefresh(syncedAt: nov(10, 10, 0, 30))
        reconcile(&l, [pending("pc"), pending("p2")], now: nov(10, 13))
        #expect(moved(l, now: nov(10, 14)) == 2_000)
        reconcile(&l, [booked("b2", day: 11)], now: nov(11, 9))
        #expect(asked(l, now: nov(11, 20)) == ["b2"])
        #expect(moved(l, now: nov(11, 20)) == 0)
    }

    @Test func lingeringCancelledPendingNeverExcludesTheRedoneTransfer() {
        // Al revés: `p2` (posterior) se va y llega `b2`, pero el banco sigue dando el cancelado `pc` («Sí, ya estaba»). Sin
        // marca, `b2` quedaría emparejado con `pc` y fuera del saldo en silencio. Queda por confirmar, y sigue así cuando
        // `pc` por fin se va (su «ya estaba» no se estampa).
        var l = cancelledAndRedone()
        reconcile(&l, [pending("pc"), booked("b2")], now: nov(10, 18))
        #expect(refs(l) == ["b2", "pc"])
        #expect(asked(l, now: nov(10, 20)) == ["b2"])
        reconcile(&l, [booked("b2")], now: nov(11, 9))
        #expect(refs(l) == ["b2"])
        #expect(asked(l, now: nov(11, 20)) == ["b2"])
        #expect(l.state.savings?.transferAnswers == nil)
    }

    // MARK: A · «No, súmalo» explícito

    @Test func explicitAddCountsOnceWhenBothPendingRowsVanishTogether() {
        // Ronda 5: «Sí» en uno y «No, súmalo» en el otro llevan a resultados distintos para el apuntado: se pregunta (ninguna
        // respuesta se aplica por identidad). Al responder «No, súmalo», cuenta exactamente una vez.
        var l = cancelledYesRedoneAdd()
        reconcile(&l, [booked("b2", day: 11)], now: nov(11, 9))
        #expect(refs(l) == ["b2"])
        #expect(asked(l, now: nov(11, 20)) == ["b2"])
        #expect(moved(l, now: nov(11, 20)) == 0)
        #expect(l.state.savings?.transferAnswers == nil)
        l.answerSavingsTransfer(id: id(l, "b2")!, alreadyIncluded: false)
        #expect(moved(l, now: nov(11, 20)) == 2_000)
        // Otra consulta no lo cambia: la lista de espera no toca un apuntado con respuesta.
        reconcile(&l, [booked("b2", day: 11)], now: nov(11, 14))
        #expect(moved(l, now: nov(11, 20)) == 2_000)
        #expect(asked(l, now: nov(11, 20)).isEmpty)
    }

    @Test func explicitAddCountsOnceWhenTheCancelledOneVanishesFirst() {
        // El cancelado («Sí») se va y llega `b2` mientras el rehecho («No, súmalo») sigue: `b2` se pregunta y el rehecho
        // sigue contando por sí mismo, con su respuesta intacta.
        var l = cancelledYesRedoneAdd()
        reconcile(&l, [pending("p2"), booked("b2")], now: nov(10, 18))
        #expect(refs(l) == ["b2", "p2"])
        #expect(moved(l, now: nov(10, 20)) == 2_000)
        #expect(asked(l, now: nov(10, 20)) == ["b2"])
        #expect(l.state.savings?.transferAnswers?[id(l, "p2")!.uuidString] == .add)
        // El rehecho se va sin otro apuntado: `b2` sigue por confirmar y, al responder «No, súmalo», cuenta una vez.
        reconcile(&l, [booked("b2")], now: nov(11, 9))
        #expect(refs(l) == ["b2"])
        #expect(asked(l, now: nov(11, 20)) == ["b2"])
        l.answerSavingsTransfer(id: id(l, "b2")!, alreadyIncluded: false)
        #expect(moved(l, now: nov(11, 20)) == 2_000)
        #expect(asked(l, now: nov(11, 20)).isEmpty)
    }

    @Test func explicitAddCountsOnceWhenTheCancelledOneLingers() {
        // `p2` («No, súmalo») se va y llega `b2`; el cancelado `pc` («Sí, ya estaba») sigue un día más. Resultados distintos:
        // se pregunta; el «ya estaba» de `pc` nunca se queda en `b2`, ni cuando `pc` por fin se va.
        var l = cancelledYesRedoneAdd()
        reconcile(&l, [pending("pc"), booked("b2")], now: nov(10, 18))
        #expect(refs(l) == ["b2", "pc"])
        #expect(asked(l, now: nov(10, 20)) == ["b2"])
        reconcile(&l, [booked("b2")], now: nov(11, 9))
        #expect(refs(l) == ["b2"])
        #expect(asked(l, now: nov(11, 20)) == ["b2"])
        #expect(l.state.savings?.transferAnswers == nil)
        l.answerSavingsTransfer(id: id(l, "b2")!, alreadyIncluded: false)
        #expect(moved(l, now: nov(11, 20)) == 2_000)
        #expect(asked(l, now: nov(11, 20)).isEmpty)
    }

    // MARK: A · dos traspasos de verdad distintos, mismo importe, mismo día

    @Test func twoSeparateLaterTransfersBothCount() {
        var l = Ledger(state: LedgerState())
        l.setSavings(balanceCents: 100_000, annualRateBasisPoints: nil, now: nov(10, 10))
        l.noteSavingsRefresh(syncedAt: nov(10, 10, 0, 30))
        reconcile(&l, [pending("p1"), pending("p2")], now: nov(10, 13))
        #expect(moved(l, now: nov(10, 14)) == 4_000)
        reconcile(&l, [booked("b1", day: 11), booked("b2", day: 11)], now: nov(11, 9))
        #expect(refs(l) == ["b1", "b2"])
        #expect(moved(l, now: nov(11, 20)) == 4_000)
        #expect(asked(l, now: nov(11, 20)).isEmpty)
        #expect(l.state.savings?.unsureTransferIDs == nil)
        #expect(l.state.savings?.waitingTransfers == nil)
    }

    @Test func twoSeparateDoubtfulTransfersAreAskedOnceEach() {
        var l = Ledger(state: LedgerState())
        l.setSavings(balanceCents: 100_000, annualRateBasisPoints: nil, now: nov(10, 10))
        reconcile(&l, [pending("p1"), pending("p2")], now: nov(10, 13))
        #expect(asked(l, now: nov(10, 14)) == ["p1", "p2"])
        reconcile(&l, [booked("b1", day: 11), booked("b2", day: 11)], now: nov(11, 9))
        #expect(refs(l) == ["b1", "b2"])
        #expect(asked(l, now: nov(11, 20)) == ["b1", "b2"])
        #expect(moved(l, now: nov(11, 20)) == 0)
        #expect(l.state.savings?.waitingTransfers == nil)
        l.answerSavingsTransfer(id: id(l, "b1")!, alreadyIncluded: false)
        l.answerSavingsTransfer(id: id(l, "b2")!, alreadyIncluded: true)
        #expect(moved(l, now: nov(11, 20)) == 2_000)
        #expect(asked(l, now: nov(11, 20)).isEmpty)
    }

    @Test func oneInsideTheBaselineAndOneLaterAreNeverMerged() {
        // `p1` se vio antes de la base (ya estaba dentro); `p2` es posterior. Los dos se apuntan el mismo día: cada apuntado
        // puede ser de cualquiera y los resultados son distintos, así que se pregunta por los dos (ronda 5). Con un «Sí» y un
        // «No, súmalo» queda uno contado. Ninguno se funde con el otro.
        var l = Ledger(state: LedgerState())
        reconcile(&l, [pending("p1")], now: nov(10, 9))
        l.setSavings(balanceCents: 100_000, annualRateBasisPoints: nil, now: nov(10, 10))
        l.noteSavingsRefresh(syncedAt: nov(10, 10, 0, 30))
        reconcile(&l, [pending("p1"), pending("p2")], now: nov(10, 13))
        #expect(moved(l, now: nov(10, 14)) == 2_000)
        reconcile(&l, [booked("b1", day: 11), booked("b2", day: 11)], now: nov(11, 9))
        #expect(refs(l) == ["b1", "b2"])
        #expect(moved(l, now: nov(11, 20)) == 0)
        #expect(asked(l, now: nov(11, 20)) == ["b1", "b2"])
        l.answerSavingsTransfer(id: id(l, "b1")!, alreadyIncluded: true)
        l.answerSavingsTransfer(id: id(l, "b2")!, alreadyIncluded: false)
        #expect(moved(l, now: nov(11, 20)) == 2_000)
        #expect(asked(l, now: nov(11, 20)).isEmpty)
    }

    @Test func answeringATiedPairOnlyStoresTheAnsweredRow() {
        // Dos pendientes por confirmar y un apuntado que puede ser de cualquiera: responder al apuntado no le pone la
        // respuesta al pendiente que sigue, que se sigue preguntando. (Cierre: mientras los dos pendientes siguen, el
        // apuntado espera escondido; se pregunta cuando se va uno.)
        var l = Ledger(state: LedgerState())
        l.setSavings(balanceCents: 100_000, annualRateBasisPoints: nil, now: nov(10, 10))
        reconcile(&l, [pending("p1"), pending("p2")], now: nov(10, 13))
        reconcile(&l, [pending("p1"), pending("p2"), booked("b1")], now: nov(10, 18))
        #expect(asked(l, now: nov(10, 20)) == ["p1", "p2"])
        reconcile(&l, [pending("p2"), booked("b1")], now: nov(10, 21))
        #expect(asked(l, now: nov(10, 22)) == ["b1", "p2"])
        l.answerSavingsTransfer(id: id(l, "b1")!, alreadyIncluded: true)
        #expect(l.state.savings?.transferAnswers?.count == 1)
        #expect(l.state.savings?.transferAnswers?[id(l, "b1")!.uuidString] == .alreadyIncluded)
        #expect(asked(l, now: nov(10, 22)) == ["p2"])
        #expect(moved(l, now: nov(10, 22)) == 0)
    }

    // MARK: Par único: como hasta ahora

    @Test func uniquePairStillCarriesAlreadyIncludedSilently() {
        // Un solo pendiente («Sí, ya estaba») y su apuntado: no hay empate, la respuesta pasa y no se vuelve a preguntar.
        var l = Ledger(state: LedgerState())
        l.setSavings(balanceCents: 100_000, annualRateBasisPoints: nil, now: nov(10, 10))
        reconcile(&l, [pending("p1")], now: nov(10, 10, 40))
        l.answerSavingsTransfer(id: id(l, "p1")!, alreadyIncluded: true)
        reconcile(&l, [booked("b1", day: 11)], now: nov(11, 9))
        #expect(refs(l) == ["b1"])
        #expect(moved(l, now: nov(11, 20)) == 0)
        #expect(asked(l, now: nov(11, 20)).isEmpty)
        #expect(l.state.savings?.transferAnswers?[id(l, "b1")!.uuidString] == .alreadyIncluded)
    }

    @Test func olderLingeringPendingNeverExcludesANewerTransferOfAnotherDay() {
        // `p1` es del día 9, de antes de la base; `p2` del día 10, posterior. Llega `b2` (día 11) con los dos presentes:
        // puede ser de cualquiera (los dos caben en la ventana). Mientras los dos siguen no se decide (cierre); cuando `p2`
        // se va, los resultados son distintos y se pregunta. `p1` nunca lo deja fuera en silencio.
        var l = Ledger(state: LedgerState())
        reconcile(&l, [pending("p1", day: 9)], now: nov(9, 20))
        l.setSavings(balanceCents: 100_000, annualRateBasisPoints: nil, now: nov(10, 10))
        l.noteSavingsRefresh(syncedAt: nov(10, 10, 0, 30))
        reconcile(&l, [pending("p1", day: 9), pending("p2")], now: nov(10, 15))
        #expect(moved(l, now: nov(10, 20)) == 2_000)
        reconcile(&l, [pending("p1", day: 9), pending("p2"), booked("b2", day: 11)], now: nov(11, 9))
        #expect(moved(l, now: nov(11, 10)) == 2_000)
        #expect(asked(l, now: nov(11, 10)).isEmpty)
        reconcile(&l, [pending("p1", day: 9), booked("b2", day: 11)], now: nov(11, 14))
        #expect(refs(l) == ["b2", "p1"])
        #expect(asked(l, now: nov(11, 20)) == ["b2"])
        #expect(moved(l, now: nov(11, 20)) == 0)
    }

    @Test func twoCandidatesOfDifferentDaysAreNotACertainPair() {
        // Ronda 5: «el más cercano» ya no decide. `p1` (día 9, de antes de la base) sigue y `p2` (día 10, posterior) se va
        // cuando llega `b2` (día 11): los dos caben en la ventana, así que no hay par cierto ni cambio en el sitio; con
        // resultados distintos, se pregunta.
        var l = Ledger(state: LedgerState())
        reconcile(&l, [pending("p1", day: 9)], now: nov(9, 20))
        l.setSavings(balanceCents: 100_000, annualRateBasisPoints: nil, now: nov(10, 10))
        l.noteSavingsRefresh(syncedAt: nov(10, 10, 0, 30))
        reconcile(&l, [pending("p1", day: 9), pending("p2")], now: nov(10, 15))
        let redone = id(l, "p2")
        reconcile(&l, [pending("p1", day: 9), booked("b2", day: 11)], now: nov(11, 9))
        #expect(refs(l) == ["b2", "p1"])
        #expect(id(l, "b2") != redone)
        #expect(asked(l, now: nov(11, 20)) == ["b2"])
        #expect(moved(l, now: nov(11, 20)) == 0)
    }
}

// MARK: - B · la consulta de después de guardar tiene su propia cuenta automática

private func limitedLink(_ queries: [(Date, QuotaKind)]) -> BankLinkInfo {
    var link = BankLinkInfo(connectedAt: nov(1), consentValidUntil: nov(30))
    link.historyLoaded = true
    for (at, kind) in queries {
        link = link.recordingAttempt(at: at, kind: kind).recordingSuccess(at: at)
    }
    return link
}

private func fetches(_ link: BankLinkInfo, _ trigger: SyncTrigger, at now: Date, psu: Bool = false) -> Bool {
    if case .fetch = SyncPolicy.decide(link, trigger: trigger, now: now, calendar: madrid, localCalendar: madrid,
                                       hasPSUHeaders: psu) { return true }
    return false
}

@Suite struct SavingsBaselineSyncPolicyTests {
    private let trigger = SyncPolicy.savingsBaselineTrigger

    @Test func itIsNotAnOrdinaryOpenNorTheOwnersQuery() {
        #expect(trigger != .appOpen)
        #expect(trigger != .manual)
        #expect(trigger != .background)
        #expect(trigger != .afterConnect)
    }

    @Test func theFourHoursBetweenOpensDoNotApply() {
        // La app se abrió a las 09:00 (primera apertura del día, consultó) y el dueño pone el saldo a las 09:05: una apertura
        // corriente se saltaría (4 h); la consulta al guardar se hace.
        let link = limitedLink([(nov(20, 9), .firstOpen)])
        #expect(!fetches(link, .appOpen, at: nov(20, 9, 5)))
        #expect(fetches(link, trigger, at: nov(20, 9, 5)))
    }

    @Test func only120SecondsSinceTheLastQueryThatReachedTheBank() {
        let link = limitedLink([(nov(20, 9), .firstOpen)])
        #expect(!fetches(link, trigger, at: nov(20, 9, 1, 59)))
        #expect(fetches(link, trigger, at: nov(20, 9, 2)))
        if case .skip(.fresh) = SyncPolicy.decide(link, trigger: trigger, now: nov(20, 9, 1), calendar: madrid,
                                                  localCalendar: madrid) {
        } else {
            Issue.record("Dentro de los 120 s debía saltarse como reciente")
        }
    }

    @Test func threeAutomaticQueriesLeaveTheOwnersSlotAlone() {
        let link = limitedLink([(nov(20, 6), .firstOpen), (nov(20, 10), .open), (nov(20, 14), .open)])
        #expect(!fetches(link, trigger, at: nov(20, 15)))
        #expect(fetches(link, .manual, at: nov(20, 15)))
        // Una automática y dos a mano: queda hueco automático (ronda 5: menos de 2), pero con la de guardar serían 4 en
        // 24 h. Unión con la integración de avisos: la de guardar sigue la reserva de la mañana de la consulta por aviso y
        // no gasta la que se guarda para el dueño ni deja sin sitio a la primera apertura de mañana (desde las 05:00, cuando
        // la de las 06:00 aún cuenta). Antes de la unión se hacía.
        let mixed = limitedLink([(nov(20, 6), .firstOpen), (nov(20, 10), .manual), (nov(20, 14), .manual)])
        #expect(!fetches(mixed, trigger, at: nov(20, 15)))
        #expect(fetches(mixed, .manual, at: nov(20, 15)))
        // Con una sola a mano sigue haciéndose (3 con ella: queda la del dueño).
        let lighter = limitedLink([(nov(20, 6), .firstOpen), (nov(20, 10), .manual)])
        #expect(fetches(lighter, trigger, at: nov(20, 15)))
        // Cuatro entre todas: nada más hasta que caduque la más antigua.
        let full = limitedLink([(nov(20, 6), .firstOpen), (nov(20, 10), .manual), (nov(20, 12), .manual), (nov(20, 14), .manual)])
        #expect(!fetches(full, trigger, at: nov(20, 15)))
    }

    @Test func itIsRecordedAsAutomaticButNeverAsTheFirstOpenOfTheDay() {
        // Sin ninguna consulta hoy: la de guardar se anota como automática, pero no como «primera apertura del día».
        let empty = limitedLink([])
        let kind = SyncPolicy.quotaKind(empty, trigger: trigger, now: nov(20, 9), localCalendar: madrid)
        #expect(kind.isAutomatic)
        #expect(kind != .firstOpen)
        // Anotada, la siguiente apertura sigue siendo la primera del día: consulta pasados los 120 s, sin esperar 4 h.
        let after = empty.recordingAttempt(at: nov(20, 9), kind: kind).recordingSuccess(at: nov(20, 9))
        #expect(SyncPolicy.quotaKind(after, trigger: .appOpen, now: nov(20, 9, 10), localCalendar: madrid) == .firstOpen)
        #expect(fetches(after, .appOpen, at: nov(20, 9, 10)))
        // Y cuenta para el tope de 3 automáticas.
        let two = limitedLink([(nov(20, 6), .firstOpen), (nov(20, 10), .open)])
        let three = two.recordingAttempt(at: nov(20, 12), kind: kind).recordingSuccess(at: nov(20, 12))
        #expect(!fetches(three, .appOpen, at: nov(20, 18)))
        #expect(!fetches(three, trigger, at: nov(20, 18)))
        #expect(fetches(three, .manual, at: nov(20, 18)))
    }

    @Test func withPSUHeadersItIsSpacedLikeAnyQueryWithTheOwnerPresent() {
        let link = limitedLink([(nov(20, 6), .firstOpen), (nov(20, 10), .open), (nov(20, 14), .open)])
        #expect(fetches(link, trigger, at: nov(20, 14, 5), psu: true))
        #expect(!fetches(link, trigger, at: nov(20, 14, 1), psu: true))
    }
}
