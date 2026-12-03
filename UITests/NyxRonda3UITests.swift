import XCTest

/// Ronda 3 de Nyx fase 2: la franja de Inicio no deja pasar toques a la fila escondida debajo (N-1) y una inactiva del
/// dueño dentro de la gracia del permiso para la escucha (N-2). Ronda 4 (R3-1): la respuesta de «Pregúntame» se enseña
/// una vez por motivo (al llegar o al empezar a leerla) y después la lista se queda quieta.
final class NyxRonda3UITests: XCTestCase {
    var app: XCUIApplication!

    /// Ventana de observación deliberada para «no pasa nada» (un detalle o unas acciones de fila tardan menos en salir).
    private static let nothingHappensWindow: TimeInterval = 1.5

    override func setUpWithError() throws {
        continueAfterFailure = false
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

    private func waitUntil(_ timeout: TimeInterval, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.15)
        }
        return condition()
    }

    private func attachEvidence(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "captura \(name)"
        shot.lifetime = .keepAlways
        add(shot)
        let tree = XCTAttachment(string: app.debugDescription)
        tree.name = "árbol \(name)"
        tree.lifetime = .keepAlways
        add(tree)
    }

    // MARK: - N-1

    /// El marco de la franja de la pestaña que se ve (sonda DEBUG `nyx-dock-slot`, «minX;minY;maxX;maxY;…»).
    private func dockFrame() -> CGRect? {
        let nyx = app.buttons["nyx-button"]
        let frames: [CGRect] = app.descendants(matching: .any).matching(identifier: "nyx-dock-slot").allElementsBoundByIndex
            .compactMap { el in
                guard el.exists else { return nil }
                let n = ((el.value as? String) ?? "").split(separator: ";").compactMap { Double($0) }
                guard n.count == 6 else { return nil }
                return CGRect(x: n[0], y: n[1], width: n[2] - n[0], height: n[3] - n[1])
            }
        if nyx.exists, let mine = frames.first(where: { $0.insetBy(dx: -1, dy: -1).contains(nyx.frame) }) { return mine }
        return frames.first
    }

    /// Una fila de movimiento (de la lista, se vea o no) cuyo marco contiene `point`.
    private func rowUnder(_ point: CGPoint) -> XCUIElement? {
        app.descendants(matching: .any).matching(identifier: "movementRow").allElementsBoundByIndex
            .first { $0.exists && $0.frame.contains(point) }
    }

    private func at(_ point: CGPoint) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: point.x, dy: point.y))
    }

    /// «La fila recibió el toque» = se abre su detalle (`movement-detail-scroll`) o salen sus acciones (`row-action-…`).
    /// «No pasó nada» = ninguna de las dos cosas en toda la ventana de observación.
    private func rowReacted(within window: TimeInterval) -> String? {
        let detail = element("movement-detail-scroll")
        let actions = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "row-action-")).firstMatch
        let deadline = Date().addingTimeInterval(window)
        while Date() < deadline {
            if detail.exists { return "se abrió el detalle de la fila" }
            if actions.exists { return "salieron las acciones de la fila (\(actions.identifier))" }
            Thread.sleep(forTimeInterval: 0.1)
        }
        return nil
    }

    /// Toca y desliza en `point` (sobre la franja) y comprueba que la fila escondida debajo no se entera.
    private func assertStripSwallows(_ point: CGPoint, swipeFrom: CGPoint, swipeTo: CGPoint, context: String) {
        guard rowUnder(point) != nil else {
            return XCTFail("\(context): no hay ninguna fila detrás de \(point); la prueba no miraría nada")
        }
        at(point).tap()
        if let what = rowReacted(within: Self.nothingHappensWindow) {
            attachEvidence("toque \(context)")
            return XCTFail("\(context): un toque en la franja en \(point) llegó a la fila escondida: \(what)")
        }
        at(swipeFrom).press(forDuration: 0.05, thenDragTo: at(swipeTo), withVelocity: .default, thenHoldForDuration: 0.1)
        if let what = rowReacted(within: Self.nothingHappensWindow) {
            attachEvidence("deslizar \(context)")
            return XCTFail("\(context): deslizar sobre la franja llegó a la fila escondida: \(what)")
        }
    }

    /// N-1: en Inicio, con una fila detrás de la franja, ni un toque ni un deslizamiento sobre el negro (a la izquierda
    /// del círculo) llegan a ella; con la barra encogida, tampoco en el hueco junto a la barra. Y como control, un toque
    /// en una fila que se ve SÍ abre su detalle (así se sabe que la prueba distingue las dos cosas).
    func testUnToqueEnLaFranjaDeInicioNoLlegaALaFilaDeDebajo() throws {
        launch()
        let nyx = app.buttons["nyx-button"]
        XCTAssertTrue(nyx.waitForExistence(timeout: 20), "Falta nyx-button en Inicio")
        XCTAssertTrue(waitUntil(10) { self.dockFrame() != nil }, "Falta la sonda de la franja")
        // Una fila detrás de la franja: se baja la lista despacio hasta que la haya.
        var dock = dockFrame()!
        var point = CGPoint(x: 30, y: dock.midY)
        for _ in 0..<4 where rowUnder(point) == nil {
            app.swipeUp(velocity: .slow)
            _ = waitUntil(2) { self.dockFrame() != nil }
            dock = dockFrame() ?? dock
            point = CGPoint(x: 30, y: dock.midY)
        }
        let circleLeft = nyx.exists ? nyx.frame.minX : dock.maxX - 60
        assertStripSwallows(point,
                            swipeFrom: CGPoint(x: circleLeft - 16, y: dock.midY),
                            swipeTo: CGPoint(x: 20, y: dock.midY),
                            context: "franja de Inicio")

        // Barra encogida: se baja hasta que la pestaña de Inicio diga «Collapsed» y se mira el hueco junto a ella.
        // 47150522358: con barridos enteros la lista llegaba al final y detrás del hueco ya no quedaba fila; se baja a
        // tramos cortos y se para en cuanto la barra está encogida Y hay una fila detrás del hueco.
        let homeTab = app.tabBars.buttons["Inicio"]
        let window = app.windows.firstMatch.frame
        func collapsed() -> Bool { ((homeTab.value as? String) ?? "").contains("Collapsed") }
        func gapPoint() -> CGPoint { CGPoint(x: window.midX, y: homeTab.frame.midY) }
        for _ in 0..<16 where !(collapsed() && rowUnder(gapPoint()) != nil) {
            at(CGPoint(x: window.midX, y: window.midY + 60))
                .press(forDuration: 0.05, thenDragTo: at(CGPoint(x: window.midX, y: window.midY - 60)),
                       withVelocity: .slow, thenHoldForDuration: 0.3)
        }
        XCTAssertTrue(waitUntil(3) { collapsed() },
                      "La barra no llegó a encogerse: la prueba no miraría el hueco")
        let bar = homeTab.frame
        let gap = gapPoint()
        assertStripSwallows(gap,
                            swipeFrom: CGPoint(x: window.midX + 80, y: bar.midY),
                            swipeTo: CGPoint(x: bar.maxX + 20, y: bar.midY),
                            context: "hueco junto a la barra encogida")

        // Control: una fila a la vista sí recibe el toque.
        let visible = app.descendants(matching: .any).matching(identifier: "movementRow").allElementsBoundByIndex
            .first { $0.exists && $0.frame.minY > 200 && $0.frame.maxY < (dockFrame()?.minY ?? 700) - 4 }
        guard let visible else { return XCTFail("No hay una fila a la vista para el control") }
        visible.tap()
        XCTAssertTrue(element("movement-detail-scroll").waitForExistence(timeout: 6),
                      "Control: tocar una fila a la vista no abrió su detalle (la prueba no distinguiría nada)")
    }

    // MARK: - N-2

    private func micProbe() -> String {
        let probe = element("nyx-mic-probe")
        return probe.exists ? ((probe.value as? String) ?? "") : "sin-sonda"
    }

    private func openNyxAndTapMic() {
        let nyx = app.buttons["nyx-button"]
        XCTAssertTrue(nyx.waitForExistence(timeout: 20), "Falta nyx-button")
        nyx.tap()
        XCTAssertTrue(element("nyx-sheet-title").waitForExistence(timeout: 8), "No se abrió la hoja de Nyx")
        let mic = app.buttons["nyx-mic"]
        let scroller = app.scrollViews["briefing-scroll"].exists ? app.scrollViews["briefing-scroll"] : app.scrollViews.firstMatch
        for _ in 0..<8 where !(mic.exists && mic.isHittable) { scroller.swipeUp() }
        XCTAssertTrue(mic.waitForExistence(timeout: 8), "Falta nyx-mic")
        mic.tap()
    }

    /// N-2: tras «Permitir», Nyx escucha; dentro de la gracia el dueño abre el Centro de control y se queda (inactiva sin
    /// activa detrás). La escucha se para antes de que pase la gracia más un margen, y la hoja sigue abierta.
    func testUnaInactivaSinVueltaDentroDeLaGraciaParaLaEscucha() throws {
        launch(["-MiBancoDemoNyxMicFakePrompt", "-MiBancoDemoNyxMicUserInactive"])
        openNyxAndTapMic()
        XCTAssertTrue(waitUntil(10) { self.micProbe().contains("escuchando=1") },
                      "Tras el permiso, Nyx no llegó a escuchar: \(micProbe())")
        // Gracia (1 s) + margen: la inactiva llega 0,5 s después de la activa.
        let stopped = waitUntil(3) { self.micProbe().contains("escuchando=0") }
        if !stopped { attachEvidence("escucha con inactiva sin vuelta") }
        XCTAssertTrue(stopped, "Con la escena inactiva y sin volver a activa, Nyx siguió escuchando: \(micProbe())")
        XCTAssertTrue(element("nyx-sheet-title").exists, "La hoja de Nyx se cerró (debía quedarse)")
    }
    // MARK: - NyxVoiceUITests (47088328266)

    /// Ronda 3: la respuesta de «Pregúntame» queda justo encima de la barra de abajo (la app la pone ahí al llegar). Al
    /// tocar «Escuchar», las barras de voz hacen crecer la barra de abajo; su «Parar» tiene que seguir recibiendo el
    /// toque (en 47088328266 quedó bajo el degradado de la barra y no volvió a «Escuchar»).
    func testElPararDeLaRespuestaSigueATiroConLasBarrasDeVoz() throws {
        launch(["-MiBancoDemoBriefing", "busy", "-MiBancoDemoNyx", "daily-focus"])
        XCTAssertTrue(element("nyx-sheet-title").waitForExistence(timeout: 20), "No se abrió la hoja de Nyx")
        let field = app.textFields["assistant-question-field"]
        let scroller = app.scrollViews["briefing-scroll"]
        for _ in 0..<8 where !(field.exists && field.isHittable) { scroller.swipeUp() }
        XCTAssertTrue(field.waitForExistence(timeout: 8), "Falta el campo Pregúntame")
        field.tap()
        field.typeText("¿Cuánto llevo en Mercadona?")
        app.buttons["assistant-send"].tap()
        let listen = app.buttons["nyx-listen-answer"]
        let done = app.buttons["briefing-done"]
        XCTAssertTrue(listen.waitForExistence(timeout: 10), "Falta nyx-listen-answer")
        // Quieta: el mismo marco dos veces seguidas, con la barra de abajo ya de vuelta (sin teclado).
        var last = CGRect.null
        XCTAssertTrue(waitUntil(8) {
            let now = listen.frame
            defer { last = now }
            return done.exists && now == last && !now.isEmpty
        }, "La respuesta no se quedó quieta")
        // 47129437057: la respuesta se quedaba debajo de «Vale» y su «Escuchar» cerraba la hoja. Entera encima.
        let card = element("assistant-answer-card")
        XCTAssertTrue(waitUntil(4) { card.exists && card.frame.maxY <= done.frame.minY },
                      "La respuesta quedó debajo de «Vale» (\(card.frame) / \(done.frame))")
        // El caso que importa: la respuesta justo encima de la barra (si no, la prueba no miraría nada).
        XCTAssertGreaterThan(listen.frame.maxY, done.frame.minY - 80,
                             "La respuesta no quedó junto a la barra de abajo (\(listen.frame) / \(done.frame))")
        listen.tap()
        XCTAssertTrue(waitUntil(6) { listen.exists && listen.label == "Parar" }, "nyx-listen-answer no pasó a Parar")
        listen.tap()
        let back = waitUntil(6) { listen.exists && listen.label == "Escuchar" }
        if !back { attachEvidence("parar de la respuesta") }
        XCTAssertTrue(back, "Con las barras de voz, el «Parar» de la respuesta no recibió el toque (\(listen.frame) / \(done.frame))")
    }

    // MARK: - Ronda 4 (R3-1): la respuesta se enseña una vez por motivo y después la lista se queda quieta

    /// Sonda DEBUG `nyx-reveal-probe` («porEnsenar=0|1;subidas=N»): si hay una respuesta por enseñar y cuántas veces ha
    /// subido la lista para enseñarla desde que se abrió la hoja.
    private func revealProbeText() -> String {
        let probe = element("nyx-reveal-probe")
        return probe.exists ? ((probe.value as? String) ?? "") : "sin-sonda"
    }

    private func revealProbe() -> (pending: Bool, lifts: Int)? {
        var fields: [String: Int] = [:]
        for part in revealProbeText().split(separator: ";") {
            let pair = part.split(separator: "=")
            if pair.count == 2, let number = Int(pair[1]) { fields[String(pair[0])] = number }
        }
        guard let pending = fields["porEnsenar"], let lifts = fields["subidas"] else { return nil }
        return (pending == 1, lifts)
    }

    /// Quieto: el mismo marco en dos lecturas seguidas.
    private func waitUntilStill(_ el: XCUIElement, _ timeout: TimeInterval = 8) -> Bool {
        var last = CGRect.null
        return waitUntil(timeout) {
            let now = el.exists ? el.frame : CGRect.null
            defer { last = now }
            return !now.isNull && !now.isEmpty && now == last
        }
    }

    /// La respuesta, ya quieta: entera encima de «Vale» y junto a la barra de abajo (la app la ha dejado ahí).
    private func answerShownNextToTheBar() -> XCUIElement {
        let card = element("assistant-answer-card")
        let done = app.buttons["briefing-done"]
        XCTAssertTrue(card.waitForExistence(timeout: 10), "No llegó la respuesta")
        XCTAssertTrue(waitUntil(8) { done.exists } && waitUntilStill(card), "La respuesta no se quedó quieta")
        XCTAssertTrue(waitUntil(4) { card.frame.maxY <= done.frame.minY },
                      "La respuesta quedó debajo de «Vale» (\(card.frame) / \(done.frame))")
        XCTAssertGreaterThan(card.frame.maxY, done.frame.minY - 80,
                             "La respuesta no quedó junto a la barra de abajo: la prueba no miraría nada (\(card.frame) / \(done.frame))")
        return card
    }

    /// Pregunta escribiendo: la respuesta llega mientras se va el teclado (el camino de la ronda 3).
    private func askByTyping() -> XCUIElement {
        XCTAssertTrue(element("nyx-sheet-title").waitForExistence(timeout: 20), "No se abrió la hoja de Nyx")
        let field = app.textFields["assistant-question-field"]
        let scroller = app.scrollViews["briefing-scroll"]
        for _ in 0..<8 where !(field.exists && field.isHittable) { scroller.swipeUp() }
        XCTAssertTrue(field.waitForExistence(timeout: 8), "Falta el campo Pregúntame")
        field.tap()
        field.typeText("¿Cuánto llevo en Mercadona?")
        app.buttons["assistant-send"].tap()
        return answerShownNextToTheBar()
    }

    /// Pregunta con la primera ficha, sin teclado y con la lista al final: la respuesta llega debajo de las fichas,
    /// tapada por la barra de abajo.
    private func askWithAChipFromTheBottom() -> XCUIElement {
        XCTAssertTrue(element("nyx-sheet-title").waitForExistence(timeout: 20), "No se abrió la hoja de Nyx")
        let scroller = app.scrollViews["briefing-scroll"]
        let chip = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "assistant-chip-")).firstMatch
        // Hasta el final de la lista: la ficha deja de moverse entre dos barridos.
        var last = CGRect.null
        for _ in 0..<12 {
            scroller.swipeUp()
            let now = chip.exists ? chip.frame : CGRect.null
            if !now.isNull, now == last { break }
            last = now
        }
        XCTAssertTrue(chip.exists && chip.isHittable, "Falta una ficha de pregunta a tiro al final de la lista")
        chip.tap()
        return answerShownNextToTheBar()
    }

    /// R3-1, el caso que se ve: con la respuesta ya enseñada, el dueño toca el micrófono sin permiso y la explicación
    /// aparece ENCIMA de la respuesta (el contenido crece). La lista no se mueve: la respuesta baja con el contenido y el
    /// micrófono que acaba de tocar sigue donde estaba. En 2b33058 la respuesta seguía «por enseñar» para siempre y la
    /// lista volvía a subir hasta ella, llevándose de debajo del dedo lo que el dueño acababa de tocar.
    func testConLaRespuestaYaEnsenadaLoQueCreceEncimaNoMueveLaLista() throws {
        launch(["-MiBancoDemoBriefing", "busy", "-MiBancoDemoNyx", "daily-focus",
                "-MiBancoDemoNyxMicFakePrompt", "-MiBancoDemoNyxMicFakeDeny"])
        let card = askByTyping()
        let mic = app.buttons["nyx-mic"]
        XCTAssertTrue(mic.exists && mic.isHittable, "El micrófono no está a tiro junto a la respuesta")
        let micBefore = mic.frame
        let cardBefore = card.frame
        let liftsBefore = revealProbe()?.lifts

        mic.tap()
        let explanation = element("nyx-mic-denied")
        XCTAssertTrue(explanation.waitForExistence(timeout: 8),
                      "No salió la explicación del permiso: el contenido no creció y la prueba no miraría nada")
        XCTAssertTrue(waitUntilStill(mic) && waitUntilStill(card), "La lista no se quedó quieta")

        let micAfter = mic.frame
        if abs(micAfter.minY - micBefore.minY) > 1 { attachEvidence("la lista vuelve a la respuesta") }
        XCTAssertEqual(micAfter.minY, micBefore.minY, accuracy: 1,
                       "Al crecer el contenido encima de la respuesta ya enseñada, la lista volvió a subir hasta ella: el "
                       + "micrófono pasó de y=\(micBefore.minY) a y=\(micAfter.minY) (sonda: \(revealProbeText()))")
        XCTAssertEqual(revealProbe()?.lifts, liftsBefore,
                       "La lista volvió a subir para enseñar una respuesta que ya estaba enseñada (sonda: \(revealProbeText()))")
        // Y la prueba miró algo: el contenido creció de verdad encima de la respuesta, que ha bajado con él.
        XCTAssertGreaterThan(card.frame.maxY, cardBefore.maxY + 40,
                             "La explicación no empujó la respuesta hacia abajo (\(cardBefore) → \(card.frame))")
    }

    /// R3-1, la causa: la respuesta deja de estar «por enseñar» en cuanto queda enseñada. Al llegar (con el teclado
    /// yéndose) y otra vez al empezar a leerla (con la barra de abajo ya crecida por las barras de voz), aunque la
    /// lectura siga. En 2b33058 seguía «por enseñar» hasta que el dueño arrastrara la lista o escribiera.
    func testLaRespuestaYaEnsenadaDejaDeEstarPorEnsenar() throws {
        launch(["-MiBancoDemoBriefing", "busy", "-MiBancoDemoNyx", "daily-focus"])
        _ = askByTyping()
        XCTAssertNotNil(revealProbe(), "Falta la sonda nyx-reveal-probe (\(revealProbeText()))")
        XCTAssertTrue(waitUntil(6) { self.revealProbe()?.pending == false },
                      "La respuesta, ya entera encima de la barra de abajo y sin teclado, sigue «por enseñar» "
                      + "(\(revealProbeText())): cualquier cambio posterior volvería a mover la lista")

        let listen = app.buttons["nyx-listen-answer"]
        let done = app.buttons["briefing-done"]
        listen.tap()
        XCTAssertTrue(waitUntil(6) { listen.exists && listen.label == "Parar" }, "nyx-listen-answer no pasó a Parar")
        let finished = waitUntil(6) { self.revealProbe()?.pending == false }
        XCTAssertTrue(finished && listen.label == "Parar",
                      "Con la lectura en marcha y la barra de abajo ya crecida, la respuesta sigue «por enseñar» "
                      + "(\(revealProbeText()); botón: \(listen.label))")
        // El arreglo de la ronda 3 sigue en pie: con las barras de voz, el «Parar» recibe el toque.
        XCTAssertTrue(waitUntilStill(listen), "La respuesta no se quedó quieta con las barras de voz")
        listen.tap()
        let back = waitUntil(6) { listen.exists && listen.label == "Escuchar" }
        if !back { attachEvidence("parar de la respuesta, ronda 4") }
        XCTAssertTrue(back, "Con las barras de voz, el «Parar» de la respuesta no recibió el toque (\(listen.frame) / \(done.frame))")
        XCTAssertEqual(revealProbe()?.pending, false, "Al parar la lectura, la respuesta volvió a quedar «por enseñar»")
    }

    /// R3-1, el camino sin teclado y lo que pide la re-revisión: la respuesta llega tapada al final de la lista, se
    /// enseña y deja de estar «por enseñar»; después, «Ver lo que he visto» lleva la lista a «Lo que he visto» y ahí se
    /// queda, también cuando el dueño actúa en una fila que encoge y vuelve a crecer («Descartar» y «Deshacer»).
    func testTrasLaRespuestaVerLoQueHeVistoAcabaEnLaListaYActuarEnUnaFilaNoLaMueve() throws {
        launch(["-MiBancoDemoBriefing", "busy", "-MiBancoDemoNyx", "seen-list"])
        let card = askWithAChipFromTheBottom()
        XCTAssertTrue(waitUntil(6) { self.revealProbe()?.pending == false },
                      "La respuesta, ya entera encima de la barra de abajo, sigue «por enseñar» (\(revealProbeText()))")
        let lifts = revealProbe()?.lifts

        // Hacia arriba a tramos cortos (sin llegar al principio de la hoja) hasta que «Ver lo que he visto» quede a tiro.
        let scroller = app.scrollViews["briefing-scroll"]
        let done = app.buttons["briefing-done"]
        let see = app.buttons["nyx-see-what-i-saw"]
        func atHand(_ el: XCUIElement) -> Bool {
            el.exists && el.isHittable && el.frame.minY > scroller.frame.minY + 40 && el.frame.maxY < done.frame.minY - 10
        }
        func shortDrag(from: CGFloat, to: CGFloat) {
            scroller.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: from))
                .press(forDuration: 0.05, thenDragTo: scroller.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: to)))
        }
        for _ in 0..<30 where !atHand(see) { shortDrag(from: 0.38, to: 0.62) }
        XCTAssertTrue(atHand(see), "No se llegó a «Ver lo que he visto»")
        see.tap()

        let list = element("nyx-seen-list")
        XCTAssertTrue(list.waitForExistence(timeout: 6) && waitUntilStill(list), "«Lo que he visto» no se quedó quieta")
        let top = scroller.frame.minY
        if !(list.frame.minY >= top - 20 && list.frame.minY <= top + 140) { attachEvidence("ver lo que he visto") }
        XCTAssertTrue(list.frame.minY >= top - 20 && list.frame.minY <= top + 140,
                      "«Ver lo que he visto» no dejó la lista arriba: \(list.frame) con la hoja en \(scroller.frame) "
                      + "(sonda: \(revealProbeText()))")
        XCTAssertGreaterThan(card.frame.minY, done.frame.minY,
                             "La respuesta debía quedar lejos, debajo de la barra (\(card.frame)): la prueba no miraría nada")

        // La fila de Zara: «Descartar» la encoge y «Deshacer» la hace crecer otra vez. La lista sigue donde estaba.
        let dismiss = app.buttons["nyx-dismiss-unusualPayment|zara-demo"]
        for _ in 0..<6 where !atHand(dismiss) { shortDrag(from: 0.62, to: 0.38) }
        XCTAssertTrue(atHand(dismiss) && waitUntilStill(list), "La fila de Zara no quedó a tiro en «Lo que he visto»")
        let listTop = list.frame.minY
        dismiss.tap()
        let undo = app.buttons["nyx-undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5), "Falta «Deshacer» tras descartar")
        undo.tap()
        XCTAssertTrue(dismiss.waitForExistence(timeout: 5), "Al deshacer no volvió la fila")
        XCTAssertTrue(waitUntilStill(list), "«Lo que he visto» no se quedó quieta tras deshacer")
        if abs(list.frame.minY - listTop) > 1 { attachEvidence("fila que crece") }
        XCTAssertEqual(list.frame.minY, listTop, accuracy: 1,
                       "Al crecer una fila, la lista se movió hacia la respuesta (sonda: \(revealProbeText()))")
        XCTAssertEqual(revealProbe()?.lifts, lifts,
                       "La lista volvió a subir para enseñar una respuesta ya enseñada (sonda: \(revealProbeText()))")
        XCTAssertEqual(revealProbe()?.pending, false, "La respuesta volvió a quedar «por enseñar» (\(revealProbeText()))")
    }
}
