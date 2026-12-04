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

    /// Elementos de la hoja de Nyx (su lista y la tarjeta de la respuesta) que dicen `word` en la etiqueta o en el valor:
    /// lo que ve la pantalla y lo que lee VoiceOver.
    @MainActor
    private func sheetElementsSaying(_ word: String) -> Int {
        let predicate = NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", word, word)
        return app.scrollViews["briefing-scroll"].descendants(matching: .any).matching(predicate).count
            + element("assistant-answer-card").descendants(matching: .any).matching(predicate).count
    }

    @MainActor
    private func captureSwitchValue() -> String { (element("demo-capture-switch").value as? String) ?? "" }

    /// Asistente y ojo (A): con el ojo abierto, «¿Qué ingresos han entrado este mes?» nombra a la persona del Bizum de la
    /// demo con su importe.
    @MainActor
    func testConElOjoAbiertoLosIngresosNombranALaPersona() throws {
        launch(["-MiBancoDemoToday", "2026-11-20"])
        openNyxFromButton()

        ask("¿Qué ingresos han entrado este mes?")
        XCTAssertTrue(waitUntil(10) {
            let text = self.answerCardText()
            return text.contains("Laura") && text.contains("20")
        }, "Con el ojo abierto, los ingresos no nombran a la persona con su importe: \(answerCardText())")
    }

    /// Asistente y ojo (A, D4): con el ojo del dueño cerrado, la misma respuesta no nombra a la persona en ningún elemento
    /// de la hoja (etiqueta ni valor); empieza y acaba una grabación con la respuesta delante y el ojo SIGUE cerrado (el
    /// del dueño manda): el nombre no vuelve.
    @MainActor
    func testConElOjoCerradoLosIngresosNoNombranALaPersonaNiAlAcabarUnaGrabacion() throws {
        launch(["-MiBancoDemoToday", "2026-11-20", "-MiBancoDemoPrivate", "-MiBancoDemoCaptureSwitch"])
        openNyxFromButton()
        let control = element("demo-capture-switch")
        XCTAssertTrue(control.waitForExistence(timeout: 6), "Falta el interruptor de grabación simulada")
        XCTAssertTrue(waitUntil { self.captureSwitchValue() == "grabando=no;ojo=cerrado" },
                      "La hoja no empieza con el ojo del dueño cerrado: \(captureSwitchValue())")

        ask("¿Qué ingresos han entrado este mes?")
        XCTAssertTrue(waitUntil(10) { self.answerCardText().contains("Ingreso de una persona") },
                      "Con el ojo cerrado, los ingresos no dicen «Ingreso de una persona»: \(answerCardText())")
        XCTAssertFalse(answerCardText().contains("Laura"), "Con el ojo cerrado, la respuesta nombra a la persona: \(answerCardText())")
        XCTAssertEqual(sheetElementsSaying("Laura"), 0, "Con el ojo cerrado, algún elemento de la hoja nombra a la persona")

        control.tap()
        XCTAssertTrue(waitUntil { self.captureSwitchValue() == "grabando=si;ojo=cerrado" },
                      "La grabación no llegó a la hoja: \(captureSwitchValue())")
        control.tap()
        XCTAssertTrue(waitUntil { self.captureSwitchValue() == "grabando=no;ojo=cerrado" },
                      "Al acabar la grabación el ojo no sigue cerrado: \(captureSwitchValue())")
        XCTAssertTrue(answerCardText().contains("Ingreso de una persona"), "La respuesta cambió: \(answerCardText())")
        XCTAssertFalse(answerCardText().contains("Laura"), "Al acabar la grabación vuelve el nombre: \(answerCardText())")
        XCTAssertEqual(sheetElementsSaying("Laura"), 0, "Al acabar la grabación, algún elemento de la hoja nombra a la persona")
    }

    /// La tarjeta «Falta saldo para un cobro» de la demo (`-MiBancoDemoCardPerson`): baja por la hoja hasta encontrarla y
    /// devuelve su etiqueta y las de todo lo que lleva dentro (lo que ve la pantalla y lee VoiceOver).
    @MainActor
    private func shortfallCardText() -> String {
        let card = element("card-open-shortfall")
        let scroller = app.scrollViews["briefing-scroll"]
        for _ in 0..<10 where !(card.exists && card.isHittable) {
            scroller.swipeUp()
        }
        XCTAssertTrue(card.waitForExistence(timeout: 8), "Falta la tarjeta de falta de saldo")
        var labels = [card.label]
        let children = card.descendants(matching: .any)
        for i in 0..<children.count {
            let child = children.element(boundBy: i)
            labels.append(child.label)
            if let value = child.value as? String { labels.append(value) }
        }
        return labels.joined(separator: " ")
    }

    /// Asistente y ojo, ronda 1 (C1): con el ojo abierto, la tarjeta «Te puede interesar» de un pago a una persona la nombra.
    @MainActor
    func testConElOjoAbiertoLaTarjetaDeFaltaDeSaldoNombraALaPersona() throws {
        launch(["-MiBancoDemoCardPerson"])
        openNyxFromButton()
        let text = shortfallCardText()
        XCTAssertTrue(text.contains("Inventado"), "Con el ojo abierto, la tarjeta no nombra a la persona: \(text)")
    }

    /// Asistente y ojo, ronda 1 (C1): con el ojo cerrado, ni la tarjeta ni ningún elemento de la hoja nombran a la persona.
    @MainActor
    func testConElOjoCerradoLaTarjetaDeFaltaDeSaldoNoNombraALaPersona() throws {
        launch(["-MiBancoDemoCardPerson", "-MiBancoDemoPrivate"])
        openNyxFromButton()
        let text = shortfallCardText()
        XCTAssertTrue(text.contains("una persona"), "Con el ojo cerrado, la tarjeta no dice «una persona»: \(text)")
        XCTAssertFalse(text.contains("Inventado"), "Con el ojo cerrado, la tarjeta nombra a la persona: \(text)")
        XCTAssertEqual(sheetElementsSaying("Inventado"), 0, "Con el ojo cerrado, algún elemento de la hoja nombra a la persona")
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
        // Si el aviso sigue delante a los 2 s (el toque no llegó), se acepta una vez más.
        if !waitUntil(2, { !alert.exists }) {
            let allow = alert.buttons.matching(identifier: "Permitir").firstMatch
            if allow.exists { allow.tap() } else if alert.buttons.count > 0 { alert.buttons.element(boundBy: alert.buttons.count - 1).tap() }
        }

        // Ronda 2 (R-1): primero la hoja (distingue «hoja cerrada» de «árbol no disponible»), luego la sonda.
        let sheetStays = waitUntil(3) { self.element("nyx-sheet-title").exists }
        let listening = sheetStays && waitUntil(10) { self.probeValue().contains("escuchando=1") }
        if !sheetStays || !listening { attachFailureEvidence("permiso real") }
        XCTAssertTrue(sheetStays, "La hoja de Nyx se cerró tras aceptar el permiso (sonda: \(probeValue()))")
        XCTAssertTrue(listening, "Tras aceptar el permiso, Nyx no escucha con la hoja delante: \(probeValue())")
        // Pasado el parpadeo de la escena al quitarse el aviso, la hoja sigue.
        Thread.sleep(forTimeInterval: 1.5)
        if !element("nyx-sheet-title").exists { attachFailureEvidence("permiso real, tras el parpadeo") }
        XCTAssertTrue(element("nyx-sheet-title").exists, "La hoja de Nyx se cerró después del permiso")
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

    /// Ronda 2: captura y árbol de accesibilidad cuando falla una prueba del permiso (se guardan siempre).
    private func attachFailureEvidence(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "captura \(name)"
        shot.lifetime = .keepAlways
        add(shot)
        let tree = XCTAttachment(string: app.debugDescription)
        tree.name = "árbol \(name)"
        tree.lifetime = .keepAlways
        add(tree)
    }

    /// Ronda 2 (R-1): la respuesta al permiso llega, la escena vuelve a activa y DESPUÉS parpadea a inactiva (como el
    /// aviso de SpringBoard al desmontarse en el simulador de CI). Esa inactiva tardía no cierra la hoja.
    func testUnaInactivaTardiaTrasElPermisoNoCierraLaHoja() throws {
        launch(["-MiBancoDemoNyxMicFakePrompt", "-MiBancoDemoNyxMicLateInactive"])
        openNyxFromButton()
        let mic = scrollToMic()
        mic.tap()
        XCTAssertTrue(waitUntil(10) { self.probeValue().contains("escuchando=1") },
                      "Tras el permiso, Nyx no escucha con la hoja delante: \(probeValue())")
        // Ventana deliberada: más larga que la gracia (1 s) tras la inactiva tardía, para que la comprobación de la
        // ronda 3 (N-2) ya haya pasado y se vea que, con la activa de vuelta, la escucha sigue.
        Thread.sleep(forTimeInterval: 2.5)
        if !element("nyx-sheet-title").exists { attachFailureEvidence("inactiva tardía") }
        XCTAssertTrue(element("nyx-sheet-title").exists, "La inactiva tardía tras el permiso cerró la hoja de Nyx")
        XCTAssertTrue(probeValue().contains("escuchando=1"), "La inactiva tardía paró la escucha: \(probeValue())")
    }

    /// Ronda 2 (R-1, rama denegada): «No permitir» y luego la inactiva tardía: la hoja sigue y explica el permiso.
    func testUnaInactivaTardiaTrasDenegarNoCierraLaHoja() throws {
        launch(["-MiBancoDemoNyxMicFakePrompt", "-MiBancoDemoNyxMicLateInactive", "-MiBancoDemoNyxMicFakeDeny"])
        openNyxFromButton()
        let mic = scrollToMic()
        mic.tap()
        XCTAssertTrue(element("nyx-mic-denied").waitForExistence(timeout: 8), "Falta la explicación tras denegar")
        Thread.sleep(forTimeInterval: 1.5)
        if !element("nyx-sheet-title").exists { attachFailureEvidence("inactiva tardía tras denegar") }
        XCTAssertTrue(element("nyx-sheet-title").exists, "La inactiva tardía tras denegar cerró la hoja de Nyx")
    }

    /// Ronda 2: la regla de siempre sigue: ir de verdad al segundo plano justo después del permiso lo cierra todo.
    func testIrAlSegundoPlanoTrasElPermisoCierraLaHoja() throws {
        launch(["-MiBancoDemoNyxMicFakePrompt", "-MiBancoDemoNyxMicLateInactive"])
        openNyxFromButton()
        let mic = scrollToMic()
        mic.tap()
        XCTAssertTrue(waitUntil(10) { self.probeValue().contains("escuchando=1") }, "No llegó a escuchar")
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 1.5)
        app.activate()
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertFalse(element("nyx-sheet-title").exists, "Tras ir al segundo plano la hoja de Nyx debía cerrarse")
    }

    /// Ronda 2 (m-E): si tras «Permitir» la escena no vuelve a activa en 3 s, la hoja lo dice (no se queda callada).
    func testSiNoVuelveAActivaTrasElPermisoLaHojaLoDice() throws {
        launch(["-MiBancoDemoNyxMicFakePrompt", "-MiBancoDemoNyxMicNoActive"])
        openNyxFromButton()
        let mic = scrollToMic()
        mic.tap()
        let retry = element("nyx-mic-retry")
        let shown = retry.waitForExistence(timeout: 10)
        if !shown { attachFailureEvidence("escena que no vuelve") }
        XCTAssertTrue(shown, "La hoja no explica que hay que volver a tocar el micrófono (sonda: \(probeValue()))")
        XCTAssertTrue(retry.label.contains("micrófono"), "Explicación inesperada: \(retry.label)")
        XCTAssertTrue(element("nyx-sheet-title").exists, "La hoja de Nyx se cerró")
    }
}
