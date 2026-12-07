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

    // MARK: 1 · La pantalla de un banco: la llegada, como en Inicio

    /// Abre la pantalla de un banco tocando su fila en Ajustes › Bancos (la demo trae Revolut e imagin conectados). El
    /// pago de demo llega a imagin.
    @MainActor
    private func openBank(_ id: String, _ extra: [String]) {
        launch(["-MiBancoDemoScreen", "ajustes", "-MiBancoDemoBanks"] + extra)
        tapBankRow(id)
    }

    @MainActor
    private func tapBankRow(_ id: String) {
        let row = app.buttons["settings-bank-\(id)"]
        XCTAssertTrue(row.waitForExistence(timeout: 20), "Falta la fila del banco en Ajustes")
        XCTAssertTrue(waitUntil(5) { row.isHittable }, "La fila del banco no se puede tocar")
        row.tap()
        XCTAssertTrue(element("bank-movements-title").waitForExistence(timeout: 10), "No se abrió la pantalla del banco")
    }

    /// Un movimiento que llega con la pantalla del banco a la vista cae en su lista con el fondo de «nuevo», que se apaga
    /// tras el momento (1,6 s), como en Inicio. Al abrir la pantalla nada cae, y al volver a abrirla tampoco.
    @MainActor
    func testBankScreenArrivalDropsTheRowLikeHome() {
        openBank("ima", ["-MiBancoDemoAnimBankArrival", "6"])
        XCTAssertEqual(count("bancoNuevas"), 0, "Una fila cayó como nueva al abrir la pantalla: \(probe())")
        XCTAssertTrue(waitUntil(15) { self.count("bancoLlegadas") == 1 }, "La pantalla no vio la llegada: \(probe())")
        XCTAssertTrue(waitUntil(6) { self.count("bancoNuevas") == 1 }, "La fila nueva no cayó: \(probe())")
        XCTAssertEqual(count("bancoApagadas"), 0, "El fondo se apagó en el acto: \(probe())")
        XCTAssertTrue(waitUntil(6) { self.count("bancoApagadas") == 1 }, "El fondo de «nuevo» no se apagó: \(probe())")

        // Volver y abrir otra vez: la fila ya está en la lista y no vuelve a caer. Antes, que se vaya el aviso de la
        // llegada (sale fuera de Inicio y tapa la barra de navegación).
        let banner = element("in-app-banner")
        XCTAssertTrue(waitUntil(15) { !banner.exists }, "El aviso de la llegada no se fue")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        tapBankRow("ima")
        XCTAssertFalse(waitUntil(2) { self.count("bancoNuevas") != 1 }, "Al volver a abrir, una fila cayó otra vez: \(probe())")
    }

    /// Despacio y soltando en parado: la hoja se acopla y el título pequeño entra en la barra.
    @MainActor
    private func dockSheet() {
        let balance = element("bank-header-balance")
        XCTAssertTrue(waitUntil(10) { balance.exists && balance.isHittable }, "El saldo grande no está a la vista")
        let mini = element("bank-mini-title")
        var tries = 0
        while !mini.exists && tries < 3 {
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.70))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: 70, thenHoldForDuration: 0.7)
            _ = mini.waitForExistence(timeout: 4)
            tries += 1
        }
        XCTAssertTrue(mini.exists, "La hoja no se acopló: falta el título pequeño")
    }

    /// Con la hoja acoplada, el saldo del título pequeño rueda cuando llega el movimiento (al aparecer, no). Con el ojo
    /// cerrado (el del dueño o el de la grabación) rueda por dentro, pero ni el título ni las filas enseñan una cifra.
    /// Y nunca se ven a la vez el saldo grande y el pequeño.
    @MainActor
    func testBankMiniTitleRollsOnArrivalAndNeverShowsDigitsWithTheEyeClosed() {
        let money = ".*[0-9]+,[0-9]{2}.*"
        for eye in [[], ["-MiBancoDemoPrivate"], ["-MiBancoDemoCapture"]] {
            openBank("ima", ["-MiBancoDemoAnimBankArrival", "1", "-MiBancoDemoAnimBankArrivalDocked",
                             "-MiBancoMotionScale", "4"] + eye)
            dockSheet()
            let mini = element("bank-mini-title")
            let before = mini.label
            XCTAssertEqual(count("bancoTituloRuedas"), 0, "El saldo pequeño rodó al aparecer (\(eye))")
            XCTAssertTrue(waitUntil(20) { self.count("bancoLlegadas") == 1 }, "No llegó el movimiento (\(eye)): \(probe())")
            XCTAssertTrue(waitUntil(6) { self.count("bancoTituloRuedas") == 1 }, "El saldo pequeño no rodó (\(eye)): \(probe())")
            let big = element("bank-header-balance")
            XCTAssertFalse(big.exists && big.isHittable, "Se ven a la vez los dos saldos (\(eye))")
            if eye.isEmpty {
                XCTAssertTrue(waitUntil(8) { mini.label != before }, "El título pequeño no enseña el saldo nuevo: \(mini.label)")
            } else {
                // A cámara lenta (×4) la rodada dura casi 2 s: se mira durante 3 s.
                let end = Date().addingTimeInterval(3)
                while Date() < end {
                    XCTAssertFalse(mini.label.range(of: money, options: .regularExpression) != nil,
                                   "Una cifra en el título pequeño con el ojo cerrado (\(eye)): \(mini.label)")
                    XCTAssertTrue(mini.label.contains("importe oculto"), "El título no dice «importe oculto» (\(eye)): \(mini.label)")
                    let rows = app.buttons.matching(identifier: "movementRow").allElementsBoundByIndex.map { $0.label }
                    XCTAssertEqual(rows.filter { $0.range(of: money, options: .regularExpression) != nil }, [],
                                   "Una fila enseña una cifra con el ojo cerrado (\(eye))")
                    Thread.sleep(forTimeInterval: 0.3)
                }
            }
            app.terminate()
        }
    }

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

    /// El mismo marco dos veces seguidas.
    @MainActor
    private func waitUntilStill(_ el: XCUIElement, _ timeout: TimeInterval = 8) -> Bool {
        var last = CGRect.null
        return waitUntil(timeout) {
            let now = el.exists ? el.frame : CGRect.null
            defer { last = now }
            return !now.isNull && !now.isEmpty && now == last
        }
    }

    /// Con una respuesta ya enseñada junto a la barra de abajo (el montaje de `NyxRonda3UITests`), escuchar enseña unas
    /// barras compactas junto al micrófono y NADA se mueve ni crece: ni la lista, ni la barra de abajo, ni «Vale», ni la
    /// respuesta, ni el micrófono; al parar, tampoco. Con el ojo cerrado (el del dueño o el de la grabación), igual y sin
    /// ninguna cifra a la vista.
    @MainActor
    func testNyxListeningWaveMovesNothingWithAnAnswerShown() {
        for eye in [[], ["-MiBancoDemoPrivate"], ["-MiBancoDemoCapture"]] {
            launch(["-MiBancoDemoBriefing", "busy", "-MiBancoDemoNyx", "daily-focus", "-MiBancoDemoNyxVoiceLevel"] + eye)
            XCTAssertTrue(element("nyx-sheet-title").waitForExistence(timeout: 20), "No se abrió la hoja de Nyx (\(eye))")
            let field = app.textFields["assistant-question-field"]
            let scroller = app.scrollViews["briefing-scroll"]
            let done = app.buttons["briefing-done"]
            let clearOfBar = { (el: XCUIElement) -> Bool in
                guard el.exists, el.isHittable, !el.frame.isEmpty else { return false }
                let bottom = (done.exists && !done.frame.isEmpty) ? done.frame.minY - 16 : self.app.windows.firstMatch.frame.height - 140
                return el.frame.minY > 110 && el.frame.maxY < bottom
            }
            for _ in 0..<10 where !clearOfBar(field) {
                if field.exists && !field.frame.isEmpty && field.frame.minY <= 110 {
                    scroller.swipeDown()
                } else if field.exists && field.isHittable {
                    let start = scroller.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.68))
                    let end = scroller.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.38))
                    start.press(forDuration: 0.05, thenDragTo: end)
                } else {
                    scroller.swipeUp()
                }
            }
            XCTAssertTrue(field.waitForExistence(timeout: 8), "Falta el campo Pregúntame (\(eye))")
            field.tap()
            if !app.keyboards.firstMatch.waitForExistence(timeout: 3) {
                field.tap()
                _ = app.keyboards.firstMatch.waitForExistence(timeout: 3)
            }
            field.typeText("¿Cuánto llevo en Mercadona?")
            app.buttons["assistant-send"].tap()

            let card = element("assistant-answer-card")
            let mic = app.buttons["nyx-mic"]
            XCTAssertTrue(card.waitForExistence(timeout: 10), "No llegó la respuesta (\(eye))")
            XCTAssertTrue(waitUntil(8) { done.exists } && waitUntilStill(card), "La respuesta no se quedó quieta (\(eye))")
            XCTAssertTrue(waitUntil(4) { card.frame.maxY <= done.frame.minY }, "La respuesta quedó debajo de «Vale» (\(eye))")
            XCTAssertGreaterThan(card.frame.maxY, done.frame.minY - 80,
                                 "La respuesta no quedó junto a la barra de abajo: la prueba no miraría nada (\(eye))")
            XCTAssertTrue(mic.exists && mic.isHittable, "El micrófono no está a tiro junto a la respuesta (\(eye))")
            XCTAssertTrue(waitUntilStill(mic), "El micrófono no se quedó quieto (\(eye))")

            let before = (card: card.frame, mic: mic.frame, done: done.frame,
                          bar: count("barraNyx"), list: count("listaNyx"))
            XCTAssertNotEqual(before.bar, -1, "La sonda no dice dónde está la barra de abajo: \(probe())")
            let check = { (when: String) in
                XCTAssertEqual(self.count("barraNyx"), before.bar, "\(when): la barra de abajo cambió de alto (\(eye)): \(self.probe())")
                XCTAssertEqual(self.count("listaNyx"), before.list, "\(when): la lista se movió (\(eye)): \(self.probe())")
                XCTAssertEqual(card.frame.minY, before.card.minY, accuracy: 1, "\(when): la respuesta se movió (\(eye))")
                XCTAssertEqual(card.frame.maxY, before.card.maxY, accuracy: 1, "\(when): la respuesta cambió de alto (\(eye))")
                XCTAssertEqual(mic.frame.minY, before.mic.minY, accuracy: 1, "\(when): el micrófono se movió (\(eye))")
                XCTAssertEqual(done.frame, before.done, "\(when): «Vale» se movió (\(eye))")
                XCTAssertEqual(done.label, "Vale", "\(when): «Vale» perdió su texto (\(eye))")
            }

            mic.tap()
            XCTAssertTrue(waitUntil(6) { (mic.value as? String) == "escuchando" }, "No empezó a escuchar (\(eye))")
            XCTAssertTrue(waitUntil(6) { self.count("ondasEscucha") == 1 }, "No aparecieron las barras de la escucha: \(probe())")
            XCTAssertTrue(waitUntil(6) { self.level("picoVoz") >= 0.5 }, "Las barras no tienen voz que seguir (\(eye)): \(probe())")
            check("Escuchando")
            if !eye.isEmpty {
                let shown = app.descendants(matching: .any).matching(moneyShown()).allElementsBoundByIndex.map { $0.label }
                XCTAssertEqual(shown, [], "Con el ojo cerrado se ven importes mientras Nyx escucha (\(eye))")
            }

            mic.tap()
            XCTAssertTrue(waitUntil(6) { (mic.value as? String) != "escuchando" }, "No dejó de escuchar (\(eye))")
            XCTAssertTrue(waitUntil(2) { self.level("nivelVoz") == 0 }, "El nivel no volvió a 0 al parar: \(probe())")
            XCTAssertTrue(waitUntilStill(card), "La respuesta no se quedó quieta al parar (\(eye))")
            check("Al parar")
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
