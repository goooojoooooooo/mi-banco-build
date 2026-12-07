import XCTest

/// Plan 12: la cuenta remunerada de Revolut. Con la demo `-MiBancoDemoSavings` (5.000,00 € puestos hace 3 minutos al
/// 2,00 % y un traspaso de 100,00 € después), Ajustes › Saldos la enseña bajo Revolut como «estimado», el total de Inicio
/// la suma, el ojo cerrado la tapa entera (también el interés) y corregir el saldo cambia la fila y el total.
final class SavingsAccountUITests: XCTestCase {
    /// Total de la demo sin la remunerada: 340,20 + 1.284,55 + 2.150,00 €.
    private let banksTotal = 377_475

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launch(_ extra: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        // Día fijo (a mediodía): ningún cambio de día entre la base y ahora, así los intereses estimados son 0,00 €.
        // `-MiBancoDemoCardElements`: el carrusel deja ver a XCUITest la cifra grande de «Todo» (`card-hero-all`).
        app.launchArguments = ["-MiBancoDemo", "-MiBancoDemoSavings", "-MiBancoDemoToday", "2026-11-18",
                               "-MiBancoDemoCardElements"] + extra
            + ["-AppleLanguages", "(es)", "-AppleLocale", "es_ES"]
        app.launch()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for name in ["Permitir", "Allow"] {
            let b = springboard.alerts.buttons[name]
            if b.waitForExistence(timeout: 2) { b.tap(); break }
        }
        return app
    }

    private func eurosLabel(_ cents: Int) -> String {
        let euros = cents / 100
        let thousands = euros >= 1_000 ? "\(euros / 1_000)." + String(format: "%03d", euros % 1_000) : "\(euros)"
        return thousands + "," + String(format: "%02d", cents % 100) + " euros"
    }

    private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id]
    }

    private func waitUntil(_ timeout: TimeInterval = 6, _ condition: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.25)
        }
        return condition()
    }

    /// Unión con Nyx fase 2: la franja del botón de Nyx tapa el pie de la lista, así que a veces hay que desplazar hasta
    /// la fila de la remunerada, y al desplazar la barra de pestañas de iOS 26 se encoge (solo la pestaña de Ajustes).
    /// Antes de tocar «Inicio» se despliega tocando la pestaña encogida (y, si no basta, con arrastres lentos).
    /// Ronda 2 (46878143314): con cuatro arrastres crecientes y dos barridos la barra volvía justo en el último cuando
    /// pasaba; en el fallo no volvió y al final la app estaba en el selector de apps (árbol de SpringBoard, sin informe
    /// de cierre de la app). Ahora: hasta ocho arrastres lentos iguales, sin barridos, parando si la app deja el primer
    /// plano, y si falla queda una captura de pantalla, el estado de la app y su árbol.
    private func goHome(_ app: XCUIApplication) {
        let home = app.tabBars.buttons["Inicio"]
        // Ronda 2 (46976146192): con Ajustes ya arriba del todo (título grande) la barra seguía encogida; los arrastres
        // solo estiraban el borde. Encogida, la barra deja una sola pestaña con valor «Collapsed»: tocarla la despliega.
        let collapsed = app.tabBars.buttons.matching(NSPredicate(format: "value == %@", "Collapsed")).firstMatch
        if !(home.exists && home.isHittable) && collapsed.exists {
            collapsed.tap()
            _ = waitUntil(3) { home.exists && home.isHittable }
        }
        var drags = 0
        while !(home.exists && home.isHittable) && drags < 8 && app.state == .runningForeground {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
                .press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)),
                       withVelocity: .slow, thenHoldForDuration: 0.3)
            drags += 1
        }
        if !(home.exists && home.isHittable) {
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            shot.name = "Barra encogida al volver a Inicio"
            shot.lifetime = .keepAlways
            add(shot)
            let tree = XCTAttachment(string: "estado=\(app.state.rawValue) arrastres=\(drags) " + app.debugDescription)
            tree.name = "Estado y árbol de la app"
            tree.lifetime = .keepAlways
            add(tree)
        }
        XCTAssertEqual(app.state, .runningForeground, "La app dejó el primer plano al desplegar la barra (\(drags) arrastres)")
        XCTAssertTrue(home.exists && home.isHittable, "La barra de pestañas sigue encogida tras \(drags) arrastres: no se puede volver a Inicio")
        home.tap()
    }

    /// La fila de la remunerada en Ajustes, desplazando hasta que se vea.
    private func savingsRow(_ app: XCUIApplication) -> XCUIElement {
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

    func testRowUnderRevolutIsEstimatedAndCountsInTotal() {
        let app = launch(["-MiBancoDemoScreen", "ajustes"])
        let row = savingsRow(app)
        XCTAssertTrue(row.label.contains("Cuenta remunerada"), "La fila no se llama «Cuenta remunerada»: \(row.label)")
        XCTAssertTrue(row.label.contains("estimado"), "La fila no dice «estimado»: \(row.label)")
        XCTAssertTrue(row.label.contains("2,00"), "La fila no enseña el interés anual: \(row.label)")
        XCTAssertTrue(row.label.contains("5.100,00 euros"), "La fila no suma el traspaso a la base: \(row.label)")
        // Va justo debajo de Revolut en la lista de saldos.
        let saldoRev = app.textFields["Saldo de Revolut"]
        if saldoRev.exists {
            XCTAssertLessThan(saldoRev.frame.minY, row.frame.minY, "La remunerada debe ir debajo de Revolut")
        }

        goHome(app)
        let hero = any(app, "card-hero-all")
        XCTAssertTrue(hero.waitForExistence(timeout: 8), "Falta la cifra grande de «Todo»")
        let expected = eurosLabel(banksTotal + 510_000)
        XCTAssertTrue(waitUntil(8) { hero.label == expected }, "El total no incluye la remunerada: \(hero.label), se esperaba \(expected)")
    }

    func testEyeClosedHidesBalanceAndRate() {
        let app = launch(["-MiBancoDemoScreen", "ajustes", "-MiBancoDemoPrivate"])
        let row = savingsRow(app)
        XCTAssertTrue(row.label.contains("estimado"), "La fila no dice «estimado»: \(row.label)")
        XCTAssertTrue(row.label.contains("importe oculto"), "Con el ojo cerrado el saldo no está oculto: \(row.label)")
        XCTAssertNil(row.label.rangeOfCharacter(from: .decimalDigits), "Con el ojo cerrado la fila lleva cifras: \(row.label)")

        // La hoja tampoco enseña cifras: los dos campos llevan la máscara.
        row.tap()
        let balance = app.textFields["savings-balance-field"]
        XCTAssertTrue(balance.waitForExistence(timeout: 5), "No se abrió la hoja de la cuenta remunerada")
        let rate = app.textFields["savings-rate-field"]
        for field in [balance, rate] {
            let shown = (field.value as? String) ?? ""
            XCTAssertNil(shown.rangeOfCharacter(from: .decimalDigits), "Un campo enseña cifras con el ojo cerrado: \(shown)")
        }
        app.buttons["Cancelar"].tap()

        goHome(app)
        let hero = any(app, "card-hero-all")
        XCTAssertTrue(hero.waitForExistence(timeout: 8), "Falta la cifra grande de «Todo»")
        XCTAssertEqual(hero.label, "importe oculto", "El total no está oculto con el ojo cerrado")
    }

    func testCorrectingTheBalanceUpdatesRowAndTotal() {
        let app = launch(["-MiBancoDemoScreen", "ajustes"])
        savingsRow(app).tap()
        let balance = app.textFields["savings-balance-field"]
        XCTAssertTrue(balance.waitForExistence(timeout: 5), "No se abrió la hoja de la cuenta remunerada")
        XCTAssertEqual(balance.label, "Saldo de hoy", "Falta el campo «Saldo de hoy»")
        XCTAssertEqual(app.textFields["savings-rate-field"].label, "Interés anual (opcional)",
                       "Falta el campo «Interés anual (opcional)»")
        XCTAssertTrue(app.staticTexts["Cuenta remunerada"].exists, "Falta el título de la hoja")
        // Al final del texto, borrar lo que hay y escribir el saldo real.
        balance.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.5)).tap()
        balance.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 16) + "6000")
        app.buttons["savings-save"].tap()

        let row = app.buttons["settings-savings"]
        XCTAssertTrue(waitUntil(6) { row.exists && row.label.contains("6.000,00 euros") },
                      "La fila no enseña el saldo corregido: \(row.label)")
        XCTAssertTrue(row.label.contains("estimado"), "La fila corregida no dice «estimado»: \(row.label)")

        goHome(app)
        let hero = any(app, "card-hero-all")
        XCTAssertTrue(hero.waitForExistence(timeout: 8), "Falta la cifra grande de «Todo»")
        let expected = eurosLabel(banksTotal + 600_000)
        XCTAssertTrue(waitUntil(8) { hero.label == expected }, "El total no sigue a la corrección: \(hero.label), se esperaba \(expected)")
    }

    /// Ronda 1: la tarjeta «Todo» enseña la remunerada en su línea (las columnas y esa línea suman la cifra grande) y
    /// VoiceOver cuenta cuatro cuentas.
    func testTodoCardShowsSavingsLine() {
        let app = launch([])
        let hero = any(app, "card-hero-all")
        XCTAssertTrue(hero.waitForExistence(timeout: 15), "Falta la cifra grande de «Todo»")
        let line = any(app, "card-savings")
        XCTAssertTrue(line.waitForExistence(timeout: 8), "La tarjeta «Todo» no enseña la cuenta remunerada")
        XCTAssertTrue(waitUntil(8) { line.label == self.eurosLabel(510_000) }, "La línea de la remunerada no dice su saldo: \(line.label)")
        XCTAssertTrue(waitUntil(8) { hero.label == self.eurosLabel(self.banksTotal + 510_000) },
                      "La cifra grande no es la suma de las columnas y la remunerada: \(hero.label)")
        let label = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Remunerada · estimado")).firstMatch
        XCTAssertTrue(label.exists, "La línea no dice «estimado»")
        let carousel = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "en cuatro cuentas")).firstMatch
        XCTAssertTrue(carousel.waitForExistence(timeout: 5), "VoiceOver no cuenta cuatro cuentas en «Todo»")
    }

    /// Ronda 1: quitar la remunerada se confirma dentro de la hoja; después la fila vuelve a ofrecer ponerla y el total ya
    /// no la suma.
    func testRemovingTheSavingsAccount() {
        let app = launch(["-MiBancoDemoScreen", "ajustes"])
        savingsRow(app).tap()
        let remove = app.buttons["savings-remove"]
        XCTAssertTrue(remove.waitForExistence(timeout: 5), "Falta «Quitar cuenta remunerada»")
        remove.tap()
        let confirm = app.buttons["savings-remove-confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "Quitar no pide confirmación en la hoja")
        confirm.tap()
        let row = app.buttons["settings-savings"]
        XCTAssertTrue(waitUntil(6) { row.exists && row.label.contains("Añadir cuenta remunerada") },
                      "La fila no vuelve a ofrecer ponerla: \(row.label)")
        goHome(app)
        let hero = any(app, "card-hero-all")
        XCTAssertTrue(hero.waitForExistence(timeout: 8), "Falta la cifra grande de «Todo»")
        XCTAssertTrue(waitUntil(8) { hero.label == self.eurosLabel(self.banksTotal) }, "El total sigue sumando la remunerada: \(hero.label)")
        XCTAssertFalse(any(app, "card-savings").exists, "La tarjeta «Todo» sigue enseñando la remunerada")
    }

    /// Ronda 1: con el ojo cerrado el campo del interés dice «interés oculto» y el interés se puede quitar igual.
    func testEyeClosedRateCanBeCleared() {
        let app = launch(["-MiBancoDemoScreen", "ajustes", "-MiBancoDemoPrivate"])
        let row = savingsRow(app)
        XCTAssertTrue(row.label.contains("anual"), "La fila no enseña que hay interés: \(row.label)")
        row.tap()
        let rate = app.textFields["savings-rate-field"]
        XCTAssertTrue(rate.waitForExistence(timeout: 5), "No se abrió la hoja de la cuenta remunerada")
        XCTAssertEqual(rate.value as? String, "interés oculto", "VoiceOver no dice que es el interés")
        app.buttons["savings-no-rate"].tap()
        app.buttons["savings-save"].tap()
        XCTAssertTrue(waitUntil(6) { row.exists && !row.label.contains("anual") }, "El interés no se quitó: \(row.label)")
        XCTAssertNil(row.label.rangeOfCharacter(from: .decimalDigits), "Con el ojo cerrado la fila lleva cifras: \(row.label)")
    }

    // MARK: Remunerada 2 · traspasos por confirmar

    /// La demo `-MiBancoDemoSavingsConfirm` añade un traspaso de 20,00 € a la remunerada del mismo día que la base, que solo
    /// llegó como fila de solo día después de ponerla: no se suma solo, se pregunta.
    private func launchConfirm(_ extra: [String], reset: Bool = true) -> XCUIApplication {
        launch(["-MiBancoDemoScreen", "ajustes", "-MiBancoDemoSavingsConfirm", "-MiBancoDemoPersistSavingsAnswers"]
               + (reset ? ["-MiBancoDemoSavingsAnswersReset"] : []) + extra)
    }

    /// La pregunta bajo la fila de la remunerada, desplazando hasta que se vean sus dos respuestas.
    private func confirmPrompt(_ app: XCUIApplication) -> XCUIElement {
        _ = savingsRow(app)
        let prompt = any(app, "savings-confirm")
        let add = app.buttons["savings-confirm-add"]
        var tries = 0
        while !(add.waitForExistence(timeout: 2) && add.isHittable) && tries < 4 {
            app.swipeUp()
            tries += 1
        }
        XCTAssertTrue(prompt.exists, "Falta la pregunta del traspaso por confirmar")
        XCTAssertTrue(add.exists && add.isHittable, "Falta «No, súmalo»")
        XCTAssertTrue(app.buttons["savings-confirm-included"].isHittable, "Falta «Sí, ya estaba»")
        return prompt
    }

    func testSameDayTransferIsAskedAndAddingItPersists() {
        var app = launchConfirm([])
        let prompt = confirmPrompt(app)
        XCTAssertTrue(prompt.label.contains("ya estaba en el saldo que pusiste?"), "La pregunta no se entiende: \(prompt.label)")
        XCTAssertTrue(prompt.label.contains("Entra en la remunerada"), "No dice hacia dónde va: \(prompt.label)")
        XCTAssertTrue(prompt.label.contains("El traspaso de 20,00"), "La pregunta no dice qué traspaso es: \(prompt.label)")
        XCTAssertTrue(prompt.label.contains("de hoy"), "La pregunta no dice de qué día es: \(prompt.label)")
        XCTAssertTrue(prompt.label.contains("To Cuenta Remunerada"), "No dice el nombre del movimiento: \(prompt.label)")
        // Por confirmar: la fila aún no lo suma.
        let row = app.buttons["settings-savings"]
        XCTAssertTrue(row.label.contains("5.100,00 euros"), "Un traspaso por confirmar ya mueve el saldo: \(row.label)")
        XCTAssertEqual(app.buttons["savings-confirm-add"].label, "No, súmalo al saldo")
        XCTAssertEqual(app.buttons["savings-confirm-included"].label, "Sí, ya estaba en el saldo")

        app.buttons["savings-confirm-add"].tap()
        XCTAssertTrue(waitUntil(6) { row.label.contains("5.120,00 euros") }, "«No, súmalo» no lo suma: \(row.label)")
        XCTAssertTrue(waitUntil(6) { !self.any(app, "savings-confirm").exists }, "La pregunta sigue tras responder")

        // Tras cerrar y abrir la app, la respuesta sigue: ni pregunta ni cambia el saldo.
        app.terminate()
        app = launchConfirm([], reset: false)
        let again = savingsRow(app)
        XCTAssertTrue(waitUntil(6) { again.label.contains("5.120,00 euros") }, "La respuesta no se guardó: \(again.label)")
        XCTAssertFalse(any(app, "savings-confirm").exists, "Vuelve a preguntar tras reiniciar")
    }

    func testAnsweringAlreadyIncludedNeverAddsIt() {
        let app = launchConfirm([])
        _ = confirmPrompt(app)
        app.buttons["savings-confirm-included"].tap()
        let row = app.buttons["settings-savings"]
        XCTAssertTrue(waitUntil(6) { !self.any(app, "savings-confirm").exists }, "La pregunta sigue tras responder")
        XCTAssertTrue(row.label.contains("5.100,00 euros"), "«Sí, ya estaba» lo ha sumado: \(row.label)")
    }

    func testEyeClosedPromptHasNoDigits() {
        let app = launchConfirm(["-MiBancoDemoPrivate"])
        let prompt = confirmPrompt(app)
        XCTAssertTrue(prompt.label.contains("¿El traspaso de hoy ya estaba"), "La pregunta cambió con el ojo cerrado: \(prompt.label)")
        XCTAssertNil(prompt.label.rangeOfCharacter(from: .decimalDigits), "La pregunta lleva cifras con el ojo cerrado: \(prompt.label)")
        // Se puede responder igual, y la fila sigue sin cifras.
        app.buttons["savings-confirm-add"].tap()
        let row = app.buttons["settings-savings"]
        XCTAssertTrue(waitUntil(6) { !self.any(app, "savings-confirm").exists }, "La pregunta sigue tras responder")
        XCTAssertNil(row.label.rangeOfCharacter(from: .decimalDigits), "Con el ojo cerrado la fila lleva cifras: \(row.label)")
    }

    // MARK: Remunerada 2, ronda 1 · el editor e Inicio

    /// Abre la hoja de la remunerada desde Ajustes.
    private func openEditor(_ app: XCUIApplication) {
        savingsRow(app).tap()
        XCTAssertTrue(app.textFields["savings-balance-field"].waitForExistence(timeout: 5), "No se abrió la hoja")
    }

    func testEditorShowsTheQuestionAndSavingUnchangedKeepsIt() {
        let app = launchConfirm([])
        openEditor(app)
        let inSheet = any(app, "savings-editor-confirm")
        XCTAssertTrue(inSheet.waitForExistence(timeout: 5), "La hoja no enseña el traspaso por confirmar")
        XCTAssertTrue(app.buttons["savings-editor-confirm-add"].exists, "Falta «No, súmalo» en la hoja")
        XCTAssertFalse(any(app, "savings-absorbs-pending").exists, "Avisa de base nueva sin haber cambiado el saldo")
        // Guardar sin tocar nada: misma base, la pregunta sigue.
        app.buttons["savings-save"].tap()
        let row = app.buttons["settings-savings"]
        XCTAssertTrue(waitUntil(6) { row.exists && row.isHittable }, "La hoja no se cerró")
        XCTAssertTrue(row.label.contains("5.100,00 euros"), "Guardar sin cambios movió el saldo: \(row.label)")
        _ = confirmPrompt(app)
    }

    func testAnsweringInsideTheEditorAndSaving() {
        let app = launchConfirm([])
        openEditor(app)
        let add = app.buttons["savings-editor-confirm-add"]
        XCTAssertTrue(add.waitForExistence(timeout: 5), "Falta «No, súmalo» en la hoja")
        add.tap()
        XCTAssertTrue(waitUntil(6) { !self.any(app, "savings-editor-confirm").exists }, "La pregunta sigue en la hoja")
        // El campo sigue a la cifra nueva: guardar ahora no deshace el traspaso sumado.
        let balance = app.textFields["savings-balance-field"]
        XCTAssertTrue(waitUntil(6) { ((balance.value as? String) ?? "").contains("5.120,00") },
                      "El campo no sigue al saldo nuevo: \(String(describing: balance.value))")
        app.buttons["savings-save"].tap()
        let row = app.buttons["settings-savings"]
        XCTAssertTrue(waitUntil(6) { row.exists && row.label.contains("5.120,00 euros") }, "Se perdió el traspaso sumado: \(row.label)")
        XCTAssertFalse(any(app, "savings-confirm").exists, "Vuelve a preguntar")
    }

    func testANewBalanceInTheEditorSaysItIncludesThePendingTransfers() {
        let app = launchConfirm([])
        openEditor(app)
        let balance = app.textFields["savings-balance-field"]
        balance.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.5)).tap()
        balance.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 16) + "5200")
        let note = any(app, "savings-absorbs-pending")
        XCTAssertTrue(note.waitForExistence(timeout: 5), "No avisa de que el saldo nuevo incluye los traspasos")
        XCTAssertEqual(note.label, "El saldo que pongas ahora ya incluye estos traspasos.")
        app.buttons["savings-save"].tap()
        let row = app.buttons["settings-savings"]
        XCTAssertTrue(waitUntil(6) { row.exists && row.label.contains("5.200,00 euros") }, "No guardó el saldo nuevo: \(row.label)")
        XCTAssertFalse(any(app, "savings-confirm").exists, "La base nueva ya los incluye: no debe preguntar")
    }

    func testHomeSaysThereIsATransferToConfirm() {
        let app = launch(["-MiBancoDemoSavingsConfirm", "-MiBancoDemoPersistSavingsAnswers", "-MiBancoDemoSavingsAnswersReset"])
        let link = any(app, "card-savings-confirm")
        XCTAssertTrue(link.waitForExistence(timeout: 15), "«Todo» no dice que hay un traspaso por confirmar")
        XCTAssertEqual(link.label, "Hay un traspaso con la remunerada por confirmar. Abre Ajustes.")
        link.tap()
        // Ronda 2: cae delante de la pregunta, sin tener que desplazarse.
        let add = app.buttons["savings-confirm-add"]
        XCTAssertTrue(waitUntil(8) { add.exists && add.isHittable }, "Tras el enlace, «No, súmalo» no está a la vista")
        XCTAssertTrue(app.buttons["savings-confirm-included"].isHittable, "Tras el enlace, «Sí, ya estaba» no está a la vista")
    }

    /// Ronda 2: aunque Ajustes se quedara desplazado hasta abajo, el enlace de «Todo» lleva hasta la pregunta.
    func testHomeLinkLandsOnTheQuestionFromAScrolledSettings() {
        let app = launch(["-MiBancoDemoSavingsConfirm", "-MiBancoDemoPersistSavingsAnswers", "-MiBancoDemoSavingsAnswersReset"])
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 15), "La app no arrancó")
        app.tabBars.buttons["Ajustes"].tap()
        // Unión con Nyx fase 2: Ajustes es más largo (sección «Nyx»): para quedarse «desplazado hasta abajo» hacen falta
        // más barridos que los 5 de antes. Tras bajar, la barra de pestañas de iOS 26 se queda encogida (solo «Ajustes»):
        // se despliega con un arrastre CORTO y lento hacia abajo (unas décimas de pantalla, sin inercia), nunca con
        // barridos rápidos que pueden devolver la lista arriba.
        for _ in 0..<12 { app.swipeUp() }
        let home = app.tabBars.buttons["Inicio"]
        for _ in 0..<3 where !(home.exists && home.isHittable) {
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
            let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.53))
            from.press(forDuration: 0.1, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.3)
        }
        // Ronda 2 (I-4 de la re-revisión B): justo antes de cambiar de pestaña, Ajustes sigue desplazado (la fila de la
        // remunerada, la primera sección, no está a la vista): si no, la prueba no miraría nada.
        let savingsRow = app.buttons["settings-savings"]
        XCTAssertFalse(savingsRow.exists && savingsRow.isHittable,
                       "Ajustes ya no está desplazado antes de ir a Inicio: la prueba no comprobaría el enlace")
        XCTAssertTrue(home.exists && home.isHittable, "La barra de pestañas sigue encogida tras el arrastre corto")
        home.tap()
        let link = any(app, "card-savings-confirm")
        XCTAssertTrue(link.waitForExistence(timeout: 8), "«Todo» no dice que hay un traspaso por confirmar")
        link.tap()
        let add = app.buttons["savings-confirm-add"]
        XCTAssertTrue(waitUntil(8) { add.exists && add.isHittable }, "El enlace no lleva hasta la pregunta")
    }

    /// Ronda 3: con la ficha de un banco abierta en Ajustes, el enlace de «Todo» la cierra y deja la pregunta a la vista.
    func testHomeLinkClosesAnOpenBankDetailAndShowsTheQuestion() {
        let app = launch(["-MiBancoDemoSavingsConfirm", "-MiBancoDemoPersistSavingsAnswers", "-MiBancoDemoSavingsAnswersReset",
                          "-MiBancoDemoBanks"])
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 15), "La app no arrancó")
        app.tabBars.buttons["Ajustes"].tap()
        let imaRow = app.buttons["settings-bank-ima"]
        XCTAssertTrue(imaRow.waitForExistence(timeout: 10), "Falta la fila de imagin en Ajustes › Bancos")
        imaRow.tap()
        XCTAssertTrue(waitUntil(8) { !imaRow.isHittable }, "No se abrió la ficha del banco")
        goHome(app)
        let link = any(app, "card-savings-confirm")
        XCTAssertTrue(link.waitForExistence(timeout: 8), "«Todo» no dice que hay un traspaso por confirmar")
        link.tap()
        let add = app.buttons["savings-confirm-add"]
        XCTAssertTrue(waitUntil(10) { add.exists && add.isHittable }, "La ficha del banco tapa la pregunta tras el enlace")
        XCTAssertTrue(app.buttons["savings-confirm-included"].isHittable, "«Sí, ya estaba» no está a la vista")
    }

    /// Ronda 2: con letra de accesibilidad el enlace no se corta y no pisa la línea de la remunerada.
    func testHomeLinkAtAccessibilitySizes() {
        let app = launch(["-MiBancoDemoSavingsConfirm", "-MiBancoDemoPersistSavingsAnswers", "-MiBancoDemoSavingsAnswersReset",
                          "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        let link = any(app, "card-savings-confirm")
        XCTAssertTrue(link.waitForExistence(timeout: 15), "«Todo» no dice que hay un traspaso por confirmar")
        let line = any(app, "card-savings")
        XCTAssertTrue(line.waitForExistence(timeout: 8), "Falta la línea de la remunerada")
        XCTAssertGreaterThanOrEqual(link.frame.height, 44, "El enlace mide menos de 44 pt")
        XCTAssertGreaterThanOrEqual(link.frame.minY, line.frame.maxY - 1, "El enlace pisa la línea de la remunerada")
    }

    /// Ronda 2: cambiar solo el interés avisa de que la estimación se rehace desde el día del saldo.
    func testChangingOnlyTheRateSaysTheEstimateIsRecalculated() {
        let app = launch(["-MiBancoDemoScreen", "ajustes"])
        savingsRow(app).tap()
        let rate = app.textFields["savings-rate-field"]
        XCTAssertTrue(rate.waitForExistence(timeout: 5), "No se abrió la hoja")
        XCTAssertFalse(any(app, "savings-rate-recalc").exists, "Avisa sin haber cambiado el interés")
        rate.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.5)).tap()
        rate.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 8) + "3")
        let note = any(app, "savings-rate-recalc")
        XCTAssertTrue(note.waitForExistence(timeout: 5), "No dice que la estimación se recalcula")
        XCTAssertEqual(note.label, "Con el interés nuevo, la estimación se recalcula desde el día en que pusiste el saldo.")
    }

    func testHomeLineHasNoDigitsWithTheEyeClosed() {
        let app = launch(["-MiBancoDemoSavingsConfirm", "-MiBancoDemoPersistSavingsAnswers", "-MiBancoDemoSavingsAnswersReset",
                          "-MiBancoDemoPrivate"])
        let link = any(app, "card-savings-confirm")
        XCTAssertTrue(link.waitForExistence(timeout: 15), "«Todo» no dice que hay traspasos por confirmar")
        XCTAssertNil(link.label.rangeOfCharacter(from: .decimalDigits), "La línea lleva cifras con el ojo cerrado: \(link.label)")
        let shown = app.staticTexts["Traspasos por confirmar"]
        XCTAssertTrue(shown.exists || link.label.contains("traspasos"), "La línea no dice «Traspasos por confirmar»")
    }
}
