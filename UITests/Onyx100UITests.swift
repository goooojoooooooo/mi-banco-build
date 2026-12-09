import XCTest

/// Pruebas de regresión de Onyx 1.0: guardado explícito de notas, ocultación de porcentajes en Avisos con el ojo cerrado,
/// borrado de IBAN en Cuentas y contactos, y apertura del abanico con Reducir movimiento sin levantar la tarjeta.
@MainActor
final class Onyx100UITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    private func launch(_ extra: [String]) {
        app.launchArguments = ["-MiBancoDemo"] + extra
        app.launch()
    }

    private func scrollTo(_ element: XCUIElement, in container: XCUIElement? = nil, maxSwipes: Int = 8) {
        let host = container ?? app!
        var tries = 0
        while (!element.exists || !element.isHittable) && tries < maxSwipes {
            host.swipeUp()
            tries += 1
        }
    }

    private func waitUntil(_ timeout: TimeInterval, _ check: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if check() { return true }
            Thread.sleep(forTimeInterval: 0.15)
        }
        return check()
    }

    /// 1. En el detalle de un movimiento, «Guardar» confirma la nota escrita y permanece al cerrar y volver a abrir.
    func testMovementDetailNoteSavesWithGuardarButton() throws {
        launch(["-MiBancoDemoDetail"])
        let sheet = app.scrollViews["movement-detail-scroll"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 15), "La hoja de detalle no se abrió")

        let addNote = sheet.buttons["Añadir nota"]
        scrollTo(addNote, in: sheet)
        XCTAssertTrue(addNote.waitForExistence(timeout: 8), "Falta el botón «Añadir nota»")
        addNote.tap()

        let field = app.descendants(matching: .any).matching(identifier: "movement-note-field").firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 6), "No apareció el campo de nota")
        field.tap()
        field.typeText("Compra semanal Onyx")

        let save = app.buttons["movement-note-save"]
        XCTAssertTrue(save.waitForExistence(timeout: 6), "Falta el botón explícito «Guardar» de la nota")
        if !save.isHittable {
            sheet.swipeUp()
        }
        if save.isHittable {
            save.tap()
        } else {
            let done = app.buttons["movement-note-keyboard-done"]
            XCTAssertTrue(done.waitForExistence(timeout: 4), "Falta «Hecho» en el teclado")
            done.tap()
        }

        let savedText = sheet.staticTexts["Compra semanal Onyx"]
        XCTAssertTrue(savedText.waitForExistence(timeout: 8), "La nota guardada no aparece en la hoja")

        let close = app.buttons["Cerrar"]
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        close.tap()
        let sheetGone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: sheet)
        XCTAssertEqual(XCTWaiter().wait(for: [sheetGone], timeout: 8), .completed, "La hoja de detalle no se cerró")

        let firstRow = app.buttons.matching(identifier: "movementRow").firstMatch
        XCTAssertTrue(firstRow.waitForExistence(timeout: 8), "Falta el primer movimiento en Inicio")
        firstRow.tap()

        XCTAssertTrue(sheet.waitForExistence(timeout: 10), "No volvió a abrirse la hoja de detalle")
        scrollTo(savedText, in: sheet)
        XCTAssertTrue(savedText.waitForExistence(timeout: 6), "La nota no se mantuvo tras cerrar y volver a abrir")
    }

    /// 2. Con el ojo cerrado, Avisos no muestra ningún porcentaje numérico en sus filas (SEC-06).
    func testAlertsBudgetPercentageMaskedWhenEyeClosed() throws {
        launch(["-MiBancoDemoScreen", "avisos", "-MiBancoDemoPrivate"])
        XCTAssertTrue(app.navigationBars["Avisos"].waitForExistence(timeout: 15), "La pestaña Avisos no se abrió")
        XCTAssertTrue(app.staticTexts["Novedades"].waitForExistence(timeout: 8), "Falta el grupo Novedades")

        let texts = app.staticTexts.allElementsBoundByIndex.map(\.label) + app.buttons.allElementsBoundByIndex.map(\.label)
        let digitPercentPattern = #"[0-9]\s*%"#
        for label in texts {
            let leaked = label.range(of: digitPercentPattern, options: .regularExpression) != nil
            XCTAssertFalse(leaked, "SEC-06: un porcentaje numérico se filtró en Avisos con el ojo cerrado: \(label)")
        }
    }

    /// 3. En Cuentas y contactos, «Quitar IBAN» borra el IBAN guardado y oculta el botón «Ver».
    func testAccountsRemoveIBANWorksCleanly() throws {
        launch(["-MiBancoDemoScreen", "ajustes", "-MiBancoDemoAccounts"])
        XCTAssertTrue(app.navigationBars["Cuentas y contactos"].waitForExistence(timeout: 15), "No se abrió Cuentas y contactos")

        let editIma = app.buttons["accounts-edit-iban-ima"]
        scrollTo(editIma)
        XCTAssertTrue(editIma.waitForExistence(timeout: 8), "Falta Editar de imagin")
        editIma.tap()

        let removeIma = app.buttons["accounts-remove-iban-ima"]
        scrollTo(removeIma)
        XCTAssertTrue(removeIma.waitForExistence(timeout: 6), "Falta «Quitar IBAN» para imagin")
        XCTAssertGreaterThanOrEqual(removeIma.frame.height, 44, "«Quitar IBAN» debe medir ≥ 44 pt de alto")
        removeIma.tap()

        XCTAssertTrue(app.staticTexts["Sin IBAN guardado"].waitForExistence(timeout: 8), "No apareció «Sin IBAN guardado» tras quitar el IBAN")
        XCTAssertFalse(app.buttons["accounts-reveal-iban-ima"].exists, "El botón «Ver» debe desaparecer al quitar el IBAN")
    }

    /// 4. Con Reducir movimiento, mantener pulsada la tarjeta abre el abanico sin levantarla ni contar elevación.
    func testCardCarouselReduceMotionLongPressOpensFanWithoutLift() throws {
        launch(["-MiBancoReduceMotion", "-MiBancoDemoCardElements", "-MiBancoDemoHomeProbes"])
        let carousel = app.otherElements["card-carousel"]
        XCTAssertTrue(carousel.waitForExistence(timeout: 15), "El carrusel de tarjetas no aparece")

        let middle = carousel.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
        middle.press(forDuration: 0.85)

        let closeFan = app.buttons["wallet-fan-close"]
        XCTAssertTrue(closeFan.waitForExistence(timeout: 8), "Con Reducir movimiento, mantener pulsada la tarjeta debe abrir el abanico")
        closeFan.tap()

        let liftCount = app.descendants(matching: .any).matching(identifier: "card-lift-count").firstMatch
        XCTAssertTrue(waitUntil(6) { liftCount.exists && liftCount.label == "0" }, "Con Reducir movimiento no debe levantarse la tarjeta: \(liftCount.label)")
    }
}
