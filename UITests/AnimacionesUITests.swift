import XCTest

/// Ronda «Animaciones que aportan» (vídeos): una prueba por pieza, con la sonda DEBUG `animaciones-probe`
/// (`-MiBancoDemoAnimProbe`, solo recuentos) y las demos de siempre.
final class AnimacionesUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    private func launch(_ extra: [String]) {
        app = XCUIApplication()
        app.launchArguments = ["-MiBancoDemo", "-MiBancoDemoAnimProbe"] + extra
            + ["-AppleLanguages", "(es)", "-AppleLocale", "es_ES"]
        app.launch()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for name in ["Permitir", "Allow"] {
            let b = springboard.alerts.buttons[name]
            if b.waitForExistence(timeout: 2) { b.tap(); break }
        }
    }

    @MainActor
    private func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    @MainActor
    private func waitUntil(_ timeout: TimeInterval = 8, _ condition: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return condition()
    }

    /// «remuneradaRuedas=0;…» → diccionario.
    @MainActor
    private func probe() -> [String: String] {
        let value = element("animaciones-probe").value as? String ?? ""
        var out: [String: String] = [:]
        for pair in value.split(separator: ";") {
            let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
            if parts.count == 2 { out[parts[0]] = parts[1] }
        }
        return out
    }

    @MainActor
    private func count(_ key: String) -> Int { Int(probe()[key] ?? "") ?? -1 }

    // MARK: 2 · La remunerada: la cifra rueda cuando cambia

    private let savingsBase = ["-MiBancoDemoSavings", "-MiBancoDemoToday", "2026-11-18"]

    /// La fila de la remunerada en Ajustes, desplazando hasta que se vea.
    @MainActor
    private func savingsRow() -> XCUIElement {
        let row = app.buttons["settings-savings"]
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 15), "La app no arrancó")
        var tries = 0
        while !(row.waitForExistence(timeout: 2) && row.isHittable) && tries < 6 {
            app.swipeUp()
            tries += 1
        }
        XCTAssertTrue(row.exists && row.isHittable, "Falta la fila de la cuenta remunerada en Ajustes › Saldos")
        return row
    }

    /// Guardar un saldo nuevo en la hoja: la fila NO rueda mientras la hoja la tapa; rueda una vez cuando la hoja ya se ha
    /// ido, y traza su ✓ una vez. Al aparecer la fila no rueda nada.
    @MainActor
    func testSavingsFigureRollsAfterTheSheetAndConfirmsOnce() {
        launch(savingsBase + ["-MiBancoDemoScreen", "ajustes"])
        let row = savingsRow()
        XCTAssertTrue(row.label.contains("5.100,00 euros"), "La fila no enseña el saldo de la demo: \(row.label)")
        XCTAssertEqual(count("remuneradaRuedas"), 0, "La cifra rodó al aparecer la fila")
        XCTAssertEqual(count("remuneradaChecks"), 0)

        row.tap()
        let balance = app.textFields["savings-balance-field"]
        XCTAssertTrue(balance.waitForExistence(timeout: 5), "No se abrió la hoja de la cuenta remunerada")
        balance.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.5)).tap()
        balance.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 16) + "6000")
        app.buttons["savings-save"].tap()

        XCTAssertTrue(waitUntil(8) { self.count("remuneradaRuedas") == 1 }, "La cifra no rodó tras guardar: \(probe())")
        XCTAssertFalse(balance.exists, "La cifra rodó con la hoja aún encima (no se habría visto)")
        XCTAssertTrue(waitUntil(6) { row.label.contains("6.000,00 euros") }, "La fila no enseña el saldo nuevo: \(row.label)")
        XCTAssertEqual(count("remuneradaChecks"), 1, "La fila no confirmó el saldo nuevo con su ✓")
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(count("remuneradaRuedas"), 1, "La cifra rodó más de una vez")
        XCTAssertEqual(count("remuneradaChecks"), 1, "El ✓ se trazó más de una vez")
    }

    /// Responder «No, súmalo» con la fila a la vista: rueda en el acto. Con el ojo cerrado (el del dueño o el de la
    /// grabación de pantalla) rueda igual por dentro, pero ninguna cifra llega a verse, ni en un instante.
    @MainActor
    func testSavingsFigureRollsAtSightAndNeverShowsDigitsWithTheEyeClosed() {
        for eye in [[], ["-MiBancoDemoPrivate"], ["-MiBancoDemoCapture"]] {
            launch(savingsBase + ["-MiBancoDemoScreen", "ajustes", "-MiBancoDemoSavingsConfirm",
                                  "-MiBancoDemoPersistSavingsAnswers", "-MiBancoDemoSavingsAnswersReset",
                                  "-MiBancoMotionScale", "4"] + eye)
            let row = savingsRow()
            let add = app.buttons["savings-confirm-add"]
            var tries = 0
            while !(add.waitForExistence(timeout: 2) && add.isHittable) && tries < 4 {
                app.swipeUp()
                tries += 1
            }
            XCTAssertTrue(add.isHittable, "Falta «No, súmalo» (\(eye))")
            XCTAssertEqual(count("remuneradaRuedas"), 0, "La cifra rodó al aparecer (\(eye))")
            add.tap()
            if eye.isEmpty {
                XCTAssertTrue(waitUntil(6) { self.count("remuneradaRuedas") == 1 }, "No rodó a la vista: \(probe())")
                XCTAssertTrue(waitUntil(8) { row.label.contains("5.120,00 euros") }, "No llegó al saldo nuevo: \(row.label)")
            } else {
                // A cámara lenta (×4) la rodada dura casi 2 s: se mira la fila durante 3 s.
                let end = Date().addingTimeInterval(3)
                while Date() < end {
                    let label = row.label
                    XCTAssertNil(label.rangeOfCharacter(from: .decimalDigits), "Una cifra a la vista con el ojo cerrado (\(eye)): \(label)")
                    Thread.sleep(forTimeInterval: 0.1)
                }
                XCTAssertEqual(count("remuneradaRuedas"), 1, "El cambio no pasó por la cifra (\(eye)): \(probe())")
                XCTAssertTrue(row.label.contains("importe oculto"), "La fila no dice «importe oculto» (\(eye)): \(row.label)")
            }
            app.terminate()
        }
    }

    // MARK: 3 · Respuesta al toque

    /// Las filas de Ajustes que antes no respondían se hunden al tocarlas (`RowPressStyle`), y siguen abriendo lo suyo con
    /// sus identificadores de siempre.
    @MainActor
    func testSettingsRowsSinkWhenPressed() {
        launch(savingsBase + ["-MiBancoDemoScreen", "ajustes"])
        let accounts = app.buttons["settings-accounts"]
        let row = savingsRow()
        var tries = 0
        while !(accounts.exists && accounts.isHittable) && tries < 4 {
            app.swipeUp()
            tries += 1
        }
        XCTAssertTrue(accounts.isHittable, "Falta «Cuentas y contactos»")
        let before = count("pulsaciones")
        XCTAssertGreaterThanOrEqual(before, 0, "Falta la sonda")
        accounts.press(forDuration: 0.6)
        XCTAssertTrue(waitUntil(4) { self.count("pulsaciones") > before }, "«Cuentas y contactos» no se hunde al tocarla")
        XCTAssertTrue(app.buttons["accounts-add-payee"].waitForExistence(timeout: 6), "«Cuentas y contactos» ya no abre")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        XCTAssertTrue(row.waitForExistence(timeout: 6))
        let afterAccounts = count("pulsaciones")
        row.press(forDuration: 0.6)
        XCTAssertTrue(waitUntil(4) { self.count("pulsaciones") > afterAccounts }, "La fila de la remunerada no se hunde")
        XCTAssertTrue(app.textFields["savings-balance-field"].waitForExistence(timeout: 6), "La fila ya no abre su hoja")
    }

    // MARK: 4 · Nyx escuchando: el nivel de la voz

    /// Abre Nyx desde Ajustes (así la sonda de Ajustes sigue a la vista al cerrar la hoja) y llega al micrófono.
    @MainActor
    private func openNyxMic() -> XCUIElement {
        let nyx = app.buttons["nyx-button"]
        XCTAssertTrue(nyx.waitForExistence(timeout: 30), "Falta nyx-button")
        nyx.tap()
        let mic = app.buttons["nyx-mic"]
        let scroller = app.scrollViews["briefing-scroll"].exists ? app.scrollViews["briefing-scroll"] : app.scrollViews.firstMatch
        for _ in 0..<8 where !(mic.exists && mic.isHittable) { scroller.swipeUp() }
        XCTAssertTrue(mic.waitForExistence(timeout: 8) && mic.isHittable, "Falta nyx-mic")
        return mic
    }

    /// Elementos con un importe en su etiqueta (menos la sonda). Uno nuevo en cada consulta: se envía al actor principal.
    @MainActor
    private func moneyShown() -> NSPredicate {
        NSPredicate(format: "label MATCHES %@ AND NOT (identifier CONTAINS %@)", ".*[0-9]+,[0-9]{2}.*", "probe")
    }

    @MainActor
    private func level(_ key: String) -> Double { Double(probe()[key] ?? "") ?? -1 }

    /// Mientras Nyx escucha, el nivel sale de la voz (simulada por el mismo medidor): callado, 0; al hablar, sube. Se
    /// publica a menudo y la hoja NO se recalcula con cada nivel. Al parar (otro toque o al cerrar la hoja) vuelve a 0 y
    /// no se publica nada más.
    @MainActor
    func testNyxVoiceLevelFollowsTheVoiceOnlyWhileListening() {
        launch(["-MiBancoDemoScreen", "ajustes", "-MiBancoDemoNyxVoiceLevel"])
        let mic = openNyxMic()
        XCTAssertEqual(level("nivelVoz"), 0, "Hay nivel de voz antes de escuchar")
        mic.tap()
        XCTAssertTrue(waitUntil(6) { (mic.value as? String) == "escuchando" }, "No empezó a escuchar")
        XCTAssertLessThan(level("nivelVoz"), 0.05, "En el silencio inicial las barras no están bajas")
        XCTAssertTrue(waitUntil(6) { self.level("picoVoz") >= 0.5 }, "Al hablar el nivel no sube: \(probe())")
        let publishes = count("nivelesVoz")
        let bodies = count("cuerposHoja")
        Thread.sleep(forTimeInterval: 2)
        let published = count("nivelesVoz") - publishes
        XCTAssertGreaterThanOrEqual(published, 20, "El nivel casi no se publica: \(published) en 2 s")
        XCTAssertLessThanOrEqual(published, 64, "El nivel se publica más de 30 veces por segundo: \(published) en 2 s")
        XCTAssertLessThan(count("cuerposHoja") - bodies, 6, "La hoja se recalcula con cada nivel de voz")

        // Parar con otro toque: a cero, y nada más.
        mic.tap()
        XCTAssertTrue(waitUntil(4) { (mic.value as? String) != "escuchando" }, "No dejó de escuchar")
        XCTAssertTrue(waitUntil(2) { self.level("nivelVoz") == 0 }, "El nivel no volvió a 0 al parar: \(probe())")
        let after = count("nivelesVoz")
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(count("nivelesVoz"), after, "Se publica nivel sin escuchar")

        // Escuchar otra vez y cerrar la hoja: también a cero.
        mic.tap()
        XCTAssertTrue(waitUntil(6) { (mic.value as? String) == "escuchando" }, "No volvió a escuchar")
        XCTAssertTrue(waitUntil(6) { self.level("nivelVoz") >= 0.3 }, "Al hablar otra vez el nivel no sube: \(probe())")
        let done = app.buttons["briefing-done"]
        if done.exists && done.isHittable { done.tap() } else { app.swipeDown(velocity: .fast) }
        XCTAssertTrue(waitUntil(6) { !mic.exists }, "La hoja no se cerró")
        XCTAssertTrue(waitUntil(2) { self.level("nivelVoz") == 0 }, "Al cerrar la hoja el nivel no volvió a 0: \(probe())")
        let closed = count("nivelesVoz")
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(count("nivelesVoz"), closed, "Se publica nivel con la hoja cerrada")
    }

    /// Con el ojo cerrado (el del dueño o el de la grabación) escuchar no enseña ninguna cifra de importe en la hoja.
    @MainActor
    func testNyxListeningShowsNoAmountsWithTheEyeClosed() {
        for eye in [["-MiBancoDemoPrivate"], ["-MiBancoDemoCapture"]] {
            launch(["-MiBancoDemoScreen", "ajustes", "-MiBancoDemoNyxVoiceLevel"] + eye)
            let mic = openNyxMic()
            mic.tap()
            XCTAssertTrue(waitUntil(6) { self.level("picoVoz") >= 0.5 }, "No escucha la voz (\(eye)): \(probe())")
            let shown = app.descendants(matching: .any).matching(moneyShown()).allElementsBoundByIndex.map { $0.label }
            XCTAssertEqual(shown, [], "Con el ojo cerrado se ven importes mientras Nyx escucha (\(eye))")
            app.terminate()
        }
    }

    // MARK: 5 · Dos momentos raros

    /// Avisos sin novedades: el ✓ del sello se traza una vez al aparecer el vacío, y no otra vez al volver a la pestaña.
    @MainActor
    func testEmptyAlertsSealDrawsOnceNotOnEveryTabSwitch() {
        launch(["-MiBancoDemoScreen", "avisos", "-MiBancoDemoAnimNoInsights"])
        let empty = app.staticTexts["Todo en orden. Aquí verás lo que merece tu atención."]
        XCTAssertTrue(empty.waitForExistence(timeout: 30), "Avisos no enseña su vacío")
        XCTAssertTrue(waitUntil(6) { self.count("sello") == 1 }, "El sello no se trazó: \(probe())")
        app.tabBars.buttons["Inicio"].tap()
        Thread.sleep(forTimeInterval: 1)
        app.tabBars.buttons["Avisos"].tap()
        XCTAssertTrue(empty.waitForExistence(timeout: 6), "Avisos no volvió")
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(count("sello"), 1, "El sello se volvió a trazar al cambiar de pestaña")
    }

    /// «Nada nuevo que importar» traza el mismo ✓ que una importación hecha, una vez, y sigue siendo un botón apagado.
    @MainActor
    func testNothingNewToImportDrawsTheCheck() {
        launch(["-MiBancoDemoScreen", "ajustes", "-MiBancoDemoImport", "-MiBancoDemoAnimNothingNew"])
        let confirm = app.buttons["import-confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 20), "Falta el botón de la vista previa")
        XCTAssertTrue(waitUntil(6) { confirm.label == "Nada nuevo que importar" }, "No es «Nada nuevo»: \(confirm.label)")
        XCTAssertFalse(confirm.isEnabled, "«Nada nuevo que importar» debe seguir apagado")
        XCTAssertTrue(waitUntil(8) { self.count("nadaNuevo") == 1 }, "No se trazó el ✓: \(probe())")
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(count("nadaNuevo"), 1, "El ✓ se trazó más de una vez")
    }
}
