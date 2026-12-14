import XCTest

/// Pruebas de regresión de Onyx 1.0: guardado explícito de notas, ningún porcentaje con cifra en Avisos con el ojo
/// cerrado, «Quitar IBAN» en Cuentas y contactos, y el abanico con Reducir movimiento sin levantar la tarjeta.
final class Onyx100UITests: XCTestCase {
    var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        addUIInterruptionMonitor(withDescription: "Alerta del sistema") { alert in
            for name in ["Permitir", "Allow", "OK", "Aceptar", "Not Now", "Ahora no"] {
                let b = alert.buttons[name]
                if b.exists { b.tap(); return true }
            }
            return false
        }
    }

    // MARK: Ayudas

    private func launch(_ extra: [String], waitForHome: Bool = true) {
        app = XCUIApplication()
        app.launchArguments = ["-MiBancoDemo", "-AppleLanguages", "(es)", "-AppleLocale", "es_ES"] + extra
        app.launch()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for name in ["Permitir", "Allow"] {
            let b = springboard.alerts.buttons[name]
            if b.waitForExistence(timeout: 1) { b.tap(); break }
        }
        if waitForHome {
            XCTAssertTrue(app.staticTexts["Tu dinero"].waitForExistence(timeout: 15), "Inicio no aparece")
            XCTAssertTrue(waitUntil(20) { !self.any("launch-layer").exists }, "El arranque no terminó")
        }
    }

    private func any(_ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id]
    }

    private func labeled(_ label: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    private func pairs(_ text: String) -> [String: String] {
        var out: [String: String] = [:]
        for pair in text.split(separator: ";") {
            let parts = pair.split(separator: "=", maxSplits: 1)
            if parts.count == 2 { out[String(parts[0])] = String(parts[1]) }
        }
        return out
    }

    private func homeProbe() -> [String: String] {
        let probe = app.descendants(matching: .any).matching(identifier: "home-probe").firstMatch
        guard probe.exists else { return [:] }
        return pairs(probe.value as? String ?? "")
    }

    /// El carrusel de tarjetas (su etiqueta acaba en «N de 4»).
    private func carousel() -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label ENDSWITH %@", " de 4")).firstMatch
    }

    private func scrollTo(_ element: XCUIElement, in container: XCUIElement? = nil, maxSwipes: Int = 8) {
        let host: XCUIElement = container ?? app
        var tries = 0
        while !(element.exists && element.isHittable) && tries < maxSwipes {
            host.swipeUp()
            tries += 1
        }
    }

    private func waitUntil(_ timeout: TimeInterval = 5, _ condition: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return condition()
    }

    // MARK: Pruebas

    /// 1. En la hoja de un movimiento, «Guardar» confirma la nota: la nota se ve y la acción pasa a «Editar nota».
    func testMovementDetailNoteSavesWithGuardarButton() throws {
        launch(["-MiBancoDemoDetail"])
        let sheet = app.scrollViews["movement-detail-scroll"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 15), "La hoja del movimiento no se abrió")

        let addNote = app.buttons["Añadir nota"]
        scrollTo(addNote, in: sheet)
        XCTAssertTrue(addNote.waitForExistence(timeout: 8), "Falta «Añadir nota»")
        addNote.tap()

        let field = any("movement-note-field")
        XCTAssertTrue(field.waitForExistence(timeout: 6), "No apareció el campo de la nota")
        field.tap()
        field.typeText("Compra semanal Onyx")

        let save = app.buttons["movement-note-save"]
        XCTAssertTrue(save.waitForExistence(timeout: 6), "Falta el botón «Guardar» de la nota")
        if !save.isHittable { sheet.swipeUp() }
        if save.isHittable {
            save.tap()
        } else {
            let done = app.buttons["movement-note-keyboard-done"]
            XCTAssertTrue(done.waitForExistence(timeout: 4), "Falta «Hecho» en el teclado")
            done.tap()
        }

        XCTAssertTrue(labeled("Compra semanal Onyx").waitForExistence(timeout: 8), "La nota guardada no se ve en la hoja")
        let editNote = app.buttons["Editar nota"]
        scrollTo(editNote, in: sheet)
        XCTAssertTrue(editNote.waitForExistence(timeout: 6), "Tras guardar, la acción debe pasar a «Editar nota»")
        XCTAssertFalse(any("movement-note-field").exists, "El campo de la nota debe cerrarse al guardar")
    }

    /// 2. Con el ojo cerrado, ninguna fila de Avisos lleva un porcentaje con cifra (SEC-06). La frase fija de la regla
    /// de presupuestos («Cuando llegas al 80 %…») no es un dato del dueño y se excluye.
    func testAlertsShowNoDigitPercentWhenEyeClosed() throws {
        launch(["-MiBancoDemoScreen", "avisos", "-MiBancoDemoPrivate"], waitForHome: false)
        XCTAssertTrue(app.navigationBars["Avisos"].waitForExistence(timeout: 20), "La pestaña Avisos no se abrió")
        Thread.sleep(forTimeInterval: 2)
        let ruleText = "Cuando llegas al 80 % y cuando te pasas."
        var leaks: [String] = []
        for element in app.descendants(matching: .any).allElementsBoundByIndex {
            let label = element.label
            guard !label.isEmpty, !label.contains(ruleText) else { continue }
            if label.range(of: #"[0-9][\u00A0\u202F ]?%"#, options: .regularExpression) != nil { leaks.append(label) }
        }
        XCTAssertTrue(leaks.isEmpty, "SEC-06: porcentajes con cifra en Avisos con el ojo cerrado: \(leaks.prefix(5))")
    }

    /// 3. En Cuentas y contactos, «Quitar IBAN» borra el IBAN guardado y quita el botón «Ver».
    func testAccountsRemoveIBANWorksCleanly() throws {
        launch(["-MiBancoDemoScreen", "ajustes", "-MiBancoDemoAccounts"], waitForHome: false)
        XCTAssertTrue(app.navigationBars["Cuentas y contactos"].waitForExistence(timeout: 15), "No se abrió Cuentas y contactos")

        let editIma = app.buttons["accounts-edit-iban-ima"]
        scrollTo(editIma)
        XCTAssertTrue(editIma.waitForExistence(timeout: 8), "Falta Editar de imagin")
        editIma.tap()

        let removeIma = app.buttons["accounts-remove-iban-ima"]
        scrollTo(removeIma)
        XCTAssertTrue(removeIma.waitForExistence(timeout: 6), "Falta «Quitar IBAN» de imagin")
        XCTAssertGreaterThanOrEqual(removeIma.frame.height, 44, "«Quitar IBAN» debe medir ≥ 44 pt de alto")
        removeIma.tap()

        XCTAssertTrue(waitUntil(8) { !self.app.buttons["accounts-reveal-iban-ima"].exists },
                      "El botón «Ver» de imagin debe desaparecer al quitar el IBAN")
        XCTAssertFalse(app.staticTexts["ES91 •••• 1332"].exists, "El IBAN enmascarado de imagin debe desaparecer")
        XCTAssertTrue(app.staticTexts["Sin IBAN guardado"].waitForExistence(timeout: 5), "Falta «Sin IBAN guardado»")
    }

    /// 4. Con Reducir movimiento, mantener pulsada la tarjeta abre el abanico sin levantarla (el contador sigue en 0).
    func testCardCarouselReduceMotionLongPressOpensFanWithoutLift() throws {
        launch(["-MiBancoReduceMotion", "-MiBancoDemoCardElements", "-MiBancoDemoHomeProbes"])
        XCTAssertTrue(carousel().waitForExistence(timeout: 10), "El carrusel de tarjetas no aparece")
        Thread.sleep(forTimeInterval: 1.0)

        carousel().coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).press(forDuration: 0.85)

        let closeFan = app.buttons["wallet-fan-close"]
        XCTAssertTrue(closeFan.waitForExistence(timeout: 8), "Con Reducir movimiento, mantener pulsada la tarjeta debe abrir el abanico")
        Thread.sleep(forTimeInterval: 1.0)
        closeFan.tap()
        XCTAssertTrue(waitUntil(6) { self.homeProbe()["abanico"] == "0" }, "«Cerrar» no cerró el abanico: \(homeProbe())")

        let lifts = any("card-lift-count")
        XCTAssertTrue(waitUntil(6) { lifts.exists && lifts.label == "0" },
                      "Con Reducir movimiento la tarjeta no debe levantarse (card-lift-count = \(lifts.exists ? lifts.label : "—"))")
    }
}
