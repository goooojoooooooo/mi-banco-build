import Foundation
import Testing
@testable import MiBancoCore

// Cuenta remunerada, «Remunerada 2»: el caso del iPhone del dueño. Puso el saldo y después movió 20 € a la remunerada el
// mismo día; la consulta de Revolut de después de guardar no se hizo (otra acababa de hacerse hacía menos de 120 s, sin
// red o sin cuota) y la fila de solo día de ese traspaso se perdía sin decir nada. Ahora un traspaso del día de la base que
// no se sabe si ya estaba en el saldo queda «por confirmar»: no mueve el saldo hasta que el dueño responde.

private let madrid: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Europe/Madrid")!
    return c
}()

private func nov(_ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
    madrid.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
}

/// Fila de Enable Banking de Revolut con los textos reales («To Cuenta Remunerada», «From Cuenta Remunerada»): solo día,
/// a mediodía de Madrid, vista por primera vez en `imported`.
private func row(_ cents: Int, _ day: Int, imported: Date?, text: String? = nil, ref: String = UUID().uuidString,
                 status: BankStatus = .booked) -> Movement {
    Movement(bank: .rev, amountCents: cents, merchant: text ?? (cents < 0 ? "To Cuenta Remunerada" : "From Cuenta Remunerada"),
             kind: cents < 0 ? .payment : .income, source: .bank, date: nov(day), bankRef: ref, bankStatus: status,
             importedAt: imported, dayOnly: true, firstSeenStatus: status)
}

private func notice(_ cents: Int, _ date: Date) -> Movement {
    Movement(bank: .rev, amountCents: cents, merchant: cents < 0 ? "To Cuenta Remunerada" : "From Cuenta Remunerada",
             kind: cents < 0 ? .payment : .income, source: .notification, date: date)
}

/// Libro con la remunerada puesta a 1.000,00 € el día 10 a las 10:00 y Revolut conectado (como en el iPhone del dueño).
private func ledger(_ movements: [Movement], connected: Bool = true, refreshedAt: Date? = nil) -> Ledger {
    var state = LedgerState(movements: movements)
    if connected {
        state.links[.rev] = BankLinkInfo(connectedAt: nov(1), consentValidUntil: nov(30))
    }
    var l = Ledger(state: state)
    l.setSavings(balanceCents: 100_000, annualRateBasisPoints: nil, now: nov(10, 10))
    if let refreshedAt { l.noteSavingsRefresh(syncedAt: refreshedAt) }
    return l
}

private func moved(_ l: Ledger, now: Date = nov(10, 20)) -> Int? {
    l.savingsBalance(now: now).map { $0.cents - 100_000 }
}

@Suite struct SavingsRound3Tests {

    // MARK: Los textos reales

    @Test func realRevolutTextsAreSavingsTransfers() {
        #expect(isSavingsTransfer(row(-2_000, 10, imported: nov(10, 11))))
        #expect(isSavingsTransfer(row(100, 10, imported: nov(10, 11))))
        // Mayúsculas y tildes no cambian nada.
        #expect(isSavingsTransfer(row(-2_000, 10, imported: nov(10, 11), text: "TO CUENTA REMUNERADA")))
        #expect(isSavingsTransfer(row(-2_000, 10, imported: nov(10, 11), text: "to cuenta remunerada")))
        #expect(isSavingsTransfer(row(-2_000, 10, imported: nov(10, 11), text: "To Cuenta Remunérada")))
        #expect(isSavingsTransfer(notice(-2_000, nov(10, 11))))
    }

    @Test func directionToAddsFromSubtracts() {
        // Un día posterior a la base: cuenta solo. «To» (sale de Revolut) entra en la remunerada; «From» sale de ella.
        let l = ledger([row(-32_200, 11, imported: nov(11, 9)), row(100, 11, imported: nov(11, 9))])
        #expect(moved(l, now: nov(11, 20)) == 32_100)
        #expect(l.savingsTransfersToConfirm(now: nov(11, 20)).isEmpty)
    }

    // MARK: El caso del dueño

    @Test func ownersSameDayTransferIsNotDroppedButAskedAbout() throws {
        // Base a las 10:00; la consulta de después de guardar no se hizo (`coveredThrough == nil`). El traspaso de 20 € del
        // mismo día llega como fila de solo día a las 10:40.
        let twenty = row(-2_000, 10, imported: nov(10, 10, 40))
        let l = ledger([twenty])
        #expect(l.state.savings?.coveredThrough == nil)
        // No se suma aún (no se infla) pero tampoco se pierde: queda por confirmar.
        #expect(moved(l) == 0)
        #expect(l.savingsTransfersToConfirm(now: nov(10, 20)).map(\.id) == [twenty.id])
        // Y sale igual en el total: nada por confirmar dentro.
        #expect(l.total(now: nov(10, 20)) == 100_000)
    }

    @Test func refusedSaveTimeSyncLeavesTheTransferToConfirm() throws {
        // La consulta al guardar se negó (otra hacía menos de 120 s): `lastSuccessAt` sigue siendo de antes de la base y no
        // vale como consulta de después de guardar.
        let twenty = row(-2_000, 10, imported: nov(10, 10, 40))
        let l = ledger([twenty], refreshedAt: nov(10, 9, 59))
        #expect(l.state.savings?.coveredThrough == nil)
        #expect(moved(l) == 0)
        #expect(l.savingsTransfersToConfirm(now: nov(10, 20)).count == 1)
    }

    @Test func answeringNoAddsItAndYesNeverCountsIt() throws {
        let twenty = row(-2_000, 10, imported: nov(10, 10, 40))
        var add = ledger([twenty])
        add.answerSavingsTransfer(id: twenty.id, alreadyIncluded: false)
        #expect(moved(add) == 2_000)
        #expect(add.total(now: nov(10, 20)) == 102_000)
        #expect(add.savingsTransfersToConfirm(now: nov(10, 20)).isEmpty)
        // Al día siguiente sigue contando (la respuesta no caduca).
        #expect(moved(add, now: nov(12, 9)) == 2_000)

        var included = ledger([twenty])
        included.answerSavingsTransfer(id: twenty.id, alreadyIncluded: true)
        #expect(moved(included) == 0)
        #expect(included.savingsTransfersToConfirm(now: nov(10, 20)).isEmpty)
        #expect(moved(included, now: nov(12, 9)) == 0)

        // Se puede cambiar de opinión: la última respuesta manda.
        included.answerSavingsTransfer(id: twenty.id, alreadyIncluded: false)
        #expect(moved(included) == 2_000)
    }

    @Test func withoutRevolutConnectedASameDayRowSeenLaterIsAlsoAsked() {
        // Antes se sumaba solo (ronda 1); ahora tampoco se infla sin preguntar.
        let late = row(-5_000, 10, imported: nov(10, 16))
        let l = ledger([late], connected: false)
        #expect(moved(l) == 0)
        #expect(l.savingsTransfersToConfirm(now: nov(10, 20)).map(\.id) == [late.id])
    }

    // MARK: Lo que está claro no pregunta

    @Test func clearCasesNeverAsk() {
        // Vista antes de poner la base: ya estaba dentro (sin pregunta).
        let before = row(-32_200, 10, imported: nov(10, 9))
        // Traída por la consulta de después de guardar: ya estaba dentro.
        let inSync = row(-100, 10, imported: nov(10, 10, 1))
        // Vista después de esa consulta: suma sola.
        let after = row(-2_000, 10, imported: nov(10, 15))
        // Un día posterior: suma sola.
        let tomorrow = row(-1_000, 11, imported: nov(11, 9))
        // Un aviso con hora después de la base: suma solo, con su hora real.
        let noticed = notice(-700, nov(10, 11))
        let l = ledger([before, inSync, after, tomorrow, noticed], refreshedAt: nov(10, 10, 1))
        #expect(moved(l, now: nov(11, 20)) == 3_700)
        #expect(l.savingsTransfersToConfirm(now: nov(11, 20)).isEmpty)
    }

    @Test func aNoticeOfTheTransferSkipsTheQuestion() {
        // Sin la consulta de después de guardar, pero el traspaso llegó por aviso (hora real 10:30) y su fila del banco del
        // mismo día también: es UN traspaso, posterior a la base, y no se pregunta.
        let l = ledger([notice(-2_000, nov(10, 10, 30)), row(-2_000, 10, imported: nov(10, 10, 40))])
        #expect(moved(l) == 2_000)
        #expect(l.savingsTransfersToConfirm(now: nov(10, 20)).isEmpty)
        // Un aviso de ANTES de la base se lleva su fila: ni suma ni pregunta.
        let early = ledger([notice(-2_000, nov(10, 9, 30)), row(-2_000, 10, imported: nov(10, 10, 40))])
        #expect(moved(early) == 0)
        #expect(early.savingsTransfersToConfirm(now: nov(10, 20)).isEmpty)
    }

    @Test func pendingAndBookedAreAskedAboutOnce() {
        // Pendiente y apuntado del mismo traspaso, los dos vistos después de la base el mismo día: una sola pregunta, y la
        // respuesta vale para el par aunque se diera cuando solo estaba el pendiente.
        let pending = row(-2_000, 10, imported: nov(10, 10, 40), ref: "p1", status: .pending)
        var l = ledger([pending])
        #expect(l.savingsTransfersToConfirm(now: nov(10, 20)).map(\.id) == [pending.id])
        l.answerSavingsTransfer(id: pending.id, alreadyIncluded: false)
        let booked = row(-2_000, 10, imported: nov(10, 18), ref: "b1", status: .booked)
        l.state.movements.append(booked)
        #expect(moved(l) == 2_000)
        #expect(l.savingsTransfersToConfirm(now: nov(10, 20)).isEmpty)
    }

    // MARK: La respuesta se guarda y se va con su movimiento

    @Test func answerIsStoredAndSurvivesRelaunch() throws {
        let twenty = row(-2_000, 10, imported: nov(10, 10, 40))
        var l = ledger([twenty])
        l.answerSavingsTransfer(id: twenty.id, alreadyIncluded: false)
        let back = try JSONDecoder().decode(LedgerState.self, from: JSONEncoder().encode(l.state))
        #expect(back == l.state)
        #expect(moved(Ledger(state: back)) == 2_000)
        // Poner otra base empieza de cero: las respuestas eran de la anterior.
        l.setSavings(balanceCents: 100_000, annualRateBasisPoints: nil, now: nov(10, 21))
        #expect(l.state.savings?.transferAnswers == nil)
    }

    @Test func deletedOrNotMineDropsTheAnswer() {
        let a = row(-2_000, 10, imported: nov(10, 10, 40))
        let b = row(-3_000, 10, imported: nov(10, 10, 50))
        var l = ledger([a, b])
        l.answerSavingsTransfer(id: a.id, alreadyIncluded: false)
        l.answerSavingsTransfer(id: b.id, alreadyIncluded: true)
        l.deleteMovement(id: a.id)
        #expect(l.state.savings?.transferAnswers?[a.id.uuidString] == nil)
        l.setFlaggedNotMine(true, for: b.id)
        // Sin respuestas, el campo vuelve a no escribirse.
        #expect(l.state.savings?.transferAnswers == nil)
        // Si deja de ser «no es mío», se vuelve a preguntar.
        l.setFlaggedNotMine(false, for: b.id)
        #expect(l.savingsTransfersToConfirm(now: nov(10, 20)).map(\.id) == [b.id])
    }

    @Test func oldSavingsDataDecodesAndEncodesIdentically() throws {
        // Una remunerada guardada antes de esta ronda (con `coveredThrough`): se lee y se vuelve a escribir igual, sin clave
        // de respuestas.
        let oldJSON = #"{"baselineAt":0,"baselineCents":100000,"coveredThrough":60}"#
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let account = try JSONDecoder().decode(SavingsAccount.self, from: Data(oldJSON.utf8))
        #expect(account.transferAnswers == nil)
        #expect(account == SavingsAccount(baselineCents: 100_000, baselineAt: Date(timeIntervalSinceReferenceDate: 0),
                                          coveredThrough: Date(timeIntervalSinceReferenceDate: 60)))
        let first = try encoder.encode(account)
        #expect(!String(decoding: first, as: UTF8.self).contains("transferAnswers"))
        #expect(try encoder.encode(try JSONDecoder().decode(SavingsAccount.self, from: first)) == first)
        // Responder y que se borre el movimiento deja la cuenta byte a byte como estaba.
        var l = Ledger(state: LedgerState(movements: [row(-2_000, 10, imported: nil)], savings: account))
        let id = l.state.movements[0].id
        l.answerSavingsTransfer(id: id, alreadyIncluded: false)
        l.deleteMovement(id: id)
        #expect(try encoder.encode(try #require(l.state.savings)) == first)
    }

    // MARK: Textos

    @Test func questionTextHasNoDigits() {
        // Ronda 1: la pregunta nombra el traspaso (ver `SavingsConfirmRound1Tests.questionNamesTheTransfer`).
        let twenty = row(-2_000, 10, imported: nil)
        #expect(savingsConfirmQuestion(twenty, baselineAt: nov(10, 10), now: nov(10, 20), hidden: true)
                == "¿El traspaso de hoy ya estaba en el saldo que pusiste?")
        #expect(savingsConfirmQuestion(twenty, baselineAt: nov(10, 10), now: nov(11, 9), hidden: true)
                .rangeOfCharacter(from: .decimalDigits) == nil)
        #expect(savingsConfirmDirection(row(-2_000, 10, imported: nil)) == "Entra en la remunerada")
        #expect(savingsConfirmDirection(row(100, 10, imported: nil)) == "Sale de la remunerada")
    }
}
