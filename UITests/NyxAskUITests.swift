import XCTest

/// Pruebas de interfaz de Nyx Fase 2 — N11 (preguntar a Nyx por texto o voz, preguntas seguidas y privacidad `m-11`).
final class NyxAskUITests: XCTestCase {
    var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        addUIInterruptionMonitor(withDescription: "Alerta del sistema") { alert in
            for name in ["Permitir", "Allow", "OK", "Aceptar", "Not Now", "Ahora no"] {
                let b = alert.buttons.matching(identifier: name).firstMatch
                if b.exists { b.tap(); return true }
            }
            return false
        }
        app = XCUIApplication()
    }

    private func launch(_ extra: [String] = []) {
        app = XCUIApplication()
        app.launchArguments = ["-MiBancoDemo"] + extra + ["-AppleLanguages", "(es)", "-AppleLocale", "es_ES"]
        app.launch()
    }

    private func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func waitUntil(_ timeout: TimeInterval = 12, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.15)
        }
        return condition()
    }

    private func openNyxFromButton() {
        let nyx = app.buttons["nyx-button"]
        XCTAssertTrue(nyx.waitForExistence(timeout: 20), "Falta nyx-button")
        nyx.tap()
        XCTAssertTrue(element("nyx-sheet-title").waitForExistence(timeout: 8), "No se abrió la hoja de Nyx")
    }

    private func ask(_ question: String) {
        let field = app.textFields["assistant-question-field"]
        let scroller = app.scrollViews["briefing-scroll"].exists ? app.scrollViews["briefing-scroll"] : app.scrollViews.firstMatch
        for _ in 0..<8 where !(field.exists && field.isHittable) {
            scroller.swipeUp()
        }
        XCTAssertTrue(field.waitForExistence(timeout: 8), "Falta el campo Pregúntame")
        field.tap()
        field.typeText(question)
        let send = app.buttons["assistant-send"]
        XCTAssertTrue(send.waitForExistence(timeout: 5), "Falta el botón Preguntar")
        send.tap()
    }

    private func answerCardText() -> String {
        let card = element("assistant-answer-card")
        guard card.exists else { return "" }
        let children = card.descendants(matching: .any)
        var labels: [String] = []
        for i in 0..<children.count {
            let label = children.element(boundBy: i).label
            if !label.isEmpty { labels.append(label) }
        }
        return labels.joined(separator: " ")
    }

    /// N11: «¿Cuánto llevo en Mercadona?» seguido de «¿y el mes pasado?» responde con el mes anterior (octubre).
    func testPreguntaSeguidaElMesPasado() throws {
        launch(["-MiBancoDemoToday", "2026-11-20"])
        openNyxFromButton()

        ask("¿Cuánto llevo en Mercadona?")
        XCTAssertTrue(waitUntil(10) { self.answerCardText().localizedCaseInsensitiveContains("Mercadona") },
                      "La primera respuesta no menciona Mercadona: \(answerCardText())")

        ask("¿y el mes pasado?")
        XCTAssertTrue(waitUntil(10) {
            let text = self.answerCardText()
            return text.localizedCaseInsensitiveContains("El mes pasado")
                && text.localizedCaseInsensitiveContains("oct")
                && text.localizedCaseInsensitiveContains("Mercadona")
        }, "La pregunta seguida no mantuvo Mercadona en el mes anterior: \(answerCardText())")
    }

    /// N11: «¿Qué has visto?» contesta con los mensajes de «Lo que he visto».
    func testQueHasVisto() throws {
        launch(["-MiBancoDemoNyx", "seen-list"])
        openNyxFromButton()

        ask("¿Qué has visto?")
        XCTAssertTrue(waitUntil(10) {
            let text = self.answerCardText()
            return text.contains("Esto es lo que he visto")
                && (text.contains("Netflix") || text.contains("Zara"))
        }, "«¿Qué has visto?» no devolvió las observaciones recientes: \(answerCardText())")
    }

    /// N11 (`m-11`): con el ojo cerrado, «¿Qué has visto?» no filtra ningún dígito, «€» ni «%».
    func testQueHasVistoConOjoCerradoSinCifras() throws {
        launch(["-MiBancoDemoNyx", "seen-list", "-MiBancoDemoPrivate"])
        openNyxFromButton()

        ask("¿Qué has visto?")
        XCTAssertTrue(waitUntil(10) { self.answerCardText().contains("Esto es lo que he visto") },
                      "«¿Qué has visto?» en privado no contestó: \(answerCardText())")

        let text = answerCardText()
        XCTAssertFalse(text.contains(where: \.isNumber), "«¿Qué has visto?» en privado contiene dígitos: \(text)")
        XCTAssertFalse(text.contains("€"), "«¿Qué has visto?» en privado contiene €: \(text)")
        XCTAssertFalse(text.contains("%"), "«¿Qué has visto?» en privado contiene %: \(text)")
    }

    /// N11: al cerrar y reabrir la hoja de Nyx, la conversación anterior se olvida («¿y el mes pasado?» no se une a Mercadona).
    func testLaConversacionSeOlvidaAlCerrar() throws {
        launch(["-MiBancoDemoToday", "2026-11-20"])
        openNyxFromButton()

        ask("¿Cuánto llevo en Mercadona?")
        XCTAssertTrue(waitUntil(10) { self.answerCardText().localizedCaseInsensitiveContains("Mercadona") },
                      "La primera respuesta no menciona Mercadona: \(answerCardText())")

        let close = app.buttons["briefing-close"]
        XCTAssertTrue(close.waitForExistence(timeout: 6), "Falta el botón Cerrar de la hoja")
        close.tap()
        XCTAssertTrue(waitUntil(8) { !close.exists }, "No se cerró la hoja de Nyx")

        openNyxFromButton()
        ask("¿y el mes pasado?")
        XCTAssertTrue(waitUntil(10) { !self.answerCardText().isEmpty }, "No apareció tarjeta de respuesta tras reabrir")
        XCTAssertFalse(answerCardText().localizedCaseInsensitiveContains("Mercadona"),
                       "Tras cerrar y reabrir, Nyx recordó Mercadona de la conversación anterior: \(answerCardText())")
    }

    /// N11: sin transcripción local disponible no aparece el botón de micrófono (`nyx-mic`); con ella disponible, sí.
    func testSinTranscripcionNoHayMicrofono() throws {
        launch(["-MiBancoDemoNyxNoSpeech"])
        openNyxFromButton()

        let field = app.textFields["assistant-question-field"]
        let scroller = app.scrollViews["briefing-scroll"].exists ? app.scrollViews["briefing-scroll"] : app.scrollViews.firstMatch
        for _ in 0..<8 where !field.exists { scroller.swipeUp() }
        XCTAssertTrue(field.waitForExistence(timeout: 8), "Falta el campo Pregúntame")
        XCTAssertFalse(app.buttons["nyx-mic"].exists, "Sin transcripción local no debe existir nyx-mic")

        app.terminate()

        launch()
        openNyxFromButton()
        let fieldAfter = app.textFields["assistant-question-field"]
        let scrollerAfter = app.scrollViews["briefing-scroll"].exists ? app.scrollViews["briefing-scroll"] : app.scrollViews.firstMatch
        for _ in 0..<8 where !fieldAfter.exists { scrollerAfter.swipeUp() }
        XCTAssertTrue(app.buttons["nyx-mic"].waitForExistence(timeout: 6), "Con transcripción disponible falta nyx-mic")
    }

    private func scrollToMic() -> XCUIElement {
        let mic = app.buttons["nyx-mic"]
        let scroller = app.scrollViews["briefing-scroll"].exists ? app.scrollViews["briefing-scroll"] : app.scrollViews.firstMatch
        for _ in 0..<8 where !(mic.exists && mic.isHittable) { scroller.swipeUp() }
        XCTAssertTrue(mic.waitForExistence(timeout: 8), "Falta nyx-mic")
        return mic
    }

    private func probeValue() -> String {
        let probe = element("nyx-mic-probe")
        return probe.exists ? ((probe.value as? String) ?? "") : "sin-sonda"
    }

    /// Ronda 1 (C-1): el primer toque del micrófono pide el permiso del sistema (su aviso pone la escena en inactiva).
    /// La hoja de Nyx NO se cierra, y al aceptar, Nyx escucha con la hoja delante. Usa el permiso de micrófono REAL del
    /// simulador (`-MiBancoDemoNyxMicPrompt`); el reconocedor es de mentira (nunca toca el audio).
    func testElPermisoDelMicrofonoNoCierraLaHoja() throws {
        app = XCUIApplication()
        app.resetAuthorizationStatus(for: .microphone)
        app.launchArguments = ["-MiBancoDemo", "-MiBancoDemoNyxMicPrompt", "-AppleLanguages", "(es)", "-AppleLocale", "es_ES"]
        app.launch()
        openNyxFromButton()
        let mic = scrollToMic()
        mic.tap()

        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let alert = springboard.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 10), "No apareció el aviso del sistema que pide el micrófono")
        // Con el aviso delante, la hoja sigue ahí (la escena está inactiva).
        XCTAssertTrue(element("nyx-sheet-title").exists, "La hoja de Nyx se cerró con el aviso del permiso delante")
        var tapped = false
        for name in ["Permitir", "Allow", "OK", "Aceptar"] {
            let b = alert.buttons.matching(identifier: name).firstMatch
            if b.exists { b.tap(); tapped = true; break }
        }
        if !tapped { alert.buttons.element(boundBy: alert.buttons.count - 1).tap() }
        // Si el aviso sigue delante (el toque no llegó), se vuelve a aceptar: mientras está, la app no ve su hoja.
        for _ in 0..<3 where alert.waitForExistence(timeout: 1.5) {
            let allow = alert.buttons.matching(identifier: "Permitir").firstMatch
            if allow.exists { allow.tap() } else if alert.buttons.count > 0 { alert.buttons.element(boundBy: alert.buttons.count - 1).tap() }
        }

        let listening = waitUntil(10) { self.probeValue().contains("escuchando=1") }
        if !listening {
            // Diagnóstico temporal (ronda 1): qué hay en pantalla cuando falta la sonda.
            let diag = app.descendants(matching: .any).matching(identifier: "nyx-diag").firstMatch
            print("NYXDIAG-TEST sucesos: \((diag.value as? String) ?? "sin-diag")")
            print("NYXDIAG-TEST app: \(app.debugDescription)")
            print("NYXDIAG-TEST springboard: \(springboard.debugDescription)")
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            shot.lifetime = .keepAlways
            add(shot)
        }
        XCTAssertTrue(listening, "Tras aceptar el permiso, Nyx no escucha con la hoja delante: \(probeValue())")
        XCTAssertTrue(element("nyx-sheet-title").exists, "La hoja de Nyx se cerró al pedir el permiso")
        XCTAssertEqual(mic.label, "Parar de escuchar")
    }

    /// Ronda 1 (C-1): en el simulador el aviso del permiso no pone la escena en inactiva; aquí se simula lo que hace en
    /// el iPhone (`-MiBancoDemoNyxMicFakePrompt`: inactiva, se acepta, y la escena vuelve a activa un instante después).
    /// La hoja no se cierra y Nyx escucha cuando la escena ya está activa.
    func testLaInactivaDelAvisoDePermisoNoCierraLaHoja() throws {
        launch(["-MiBancoDemoNyxMicFakePrompt"])
        openNyxFromButton()
        let mic = scrollToMic()
        mic.tap()
        XCTAssertTrue(waitUntil(10) { self.probeValue().contains("escuchando=1") },
                      "Tras el permiso, Nyx no escucha con la hoja delante: \(probeValue())")
        XCTAssertFalse(probeValue().contains("inactivas=0"),
                       "La escena simulada no pasó a inactiva: la prueba no cubrió el camino (\(probeValue()))")
        XCTAssertTrue(element("nyx-sheet-title").exists, "La inactiva del aviso del permiso cerró la hoja de Nyx")
        XCTAssertEqual(mic.label, "Parar de escuchar")
    }

    /// Ronda 1 (I-1 de la revisión B): con el permiso del micrófono denegado, el botón lo dice, la hoja explica en
    /// palabras sencillas cómo activarlo en Ajustes del iPhone, y escribir sigue funcionando.
    func testSinPermisoDelMicrofonoLoExplicaYSePuedeEscribir() throws {
        launch(["-MiBancoDemoNyxMicDenied", "-MiBancoDemoToday", "2026-11-20"])
        openNyxFromButton()
        let mic = scrollToMic()
        XCTAssertEqual(mic.value as? String, "sin permiso", "El micrófono no enseña que falta el permiso")
        let explanation = element("nyx-mic-denied")
        XCTAssertTrue(explanation.waitForExistence(timeout: 6), "Falta la explicación del permiso denegado")
        XCTAssertTrue(explanation.label.contains("Ajustes"), "La explicación no dice dónde activarlo: \(explanation.label)")
        XCTAssertTrue(app.buttons["nyx-mic-settings"].exists, "Falta el botón para abrir Ajustes")
        mic.tap()
        XCTAssertTrue(element("nyx-sheet-title").exists, "Tocar el micrófono sin permiso cerró la hoja")
        XCTAssertTrue(probeValue().contains("escuchando=0"), "Sin permiso no debe escuchar: \(probeValue())")

        ask("¿Cuánto llevo en Mercadona?")
        XCTAssertTrue(waitUntil(10) { self.answerCardText().localizedCaseInsensitiveContains("Mercadona") },
                      "Sin permiso de micrófono, escribir dejó de funcionar: \(answerCardText())")
    }
}
