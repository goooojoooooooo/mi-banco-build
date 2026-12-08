import XCTest

/// Toques reales sobre la guía de avisos: abrirla desde Ajustes, avanzar, retroceder, ayuda y «Abrir Atajos».
final class GuideUITests: XCTestCase {
    /// Pasos de la guía rápida de Revolut (6 pasos con «Pasar aviso a Onyx»).
    static let revolutSteps = 6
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
        app = XCUIApplication()
        app.launchArguments = ["-MiBancoDemo", "-MiBancoDemoScreen", "ajustes", "-AppleLanguages", "(es)", "-AppleLocale", "es_ES"]
        app.launch()
    }

    /// El contador lleva identificador, así que se lee su etiqueta («Parte 1 de 4 · Paso 3 de 6»), no se busca por texto.
    private func waitForStep(_ n: Int, _ message: String, total: Int = GuideUITests.revolutSteps,
                             partEnds: [Int] = [2, 3, 4]) {
        let counter = app.descendants(matching: .any).matching(identifier: "guide-step-counter").firstMatch
        if !counter.waitForExistence(timeout: 10) {
            // Si falla, el árbol de accesibilidad (en una línea) queda en el registro para ver qué había en pantalla.
            let tree = app.debugDescription.replacingOccurrences(of: "\n", with: " | ")
            XCTFail("\(message). Árbol: \(tree.prefix(6000))")
            return
        }
        // Partes de la guía de Revolut: pasos 1–2, 3, 4 y 5–6 (Apple Pay: 1–7, 8–10, 11–15 y 16–20).
        let part = (partEnds.firstIndex { n <= $0 } ?? partEnds.count) + 1
        let expected = "Parte \(part) de 4 · Paso \(n) de \(total)"
        let reached = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", expected), object: counter)
        XCTAssertEqual(XCTWaiter().wait(for: [reached], timeout: 6), .completed, "\(message) (se esperaba «\(expected)»)")
    }

    /// «Avisos» es la primera sección de Ajustes: la fila de la guía se ve al abrir, sin deslizar.
    private func alertsGuideLink() -> XCUIElement {
        XCTAssertTrue(app.navigationBars["Ajustes"].waitForExistence(timeout: 15), "Ajustes no apareció")
        let link = app.buttons["settings-alerts-guide"]
        XCTAssertTrue(link.waitForExistence(timeout: 5), "Ajustes no muestra «Avisos al instante»")
        XCTAssertTrue(link.isHittable, "«Avisos al instante» no se puede tocar sin deslizar")
        return link
    }

    /// Avisos va lo primero en Ajustes (encima de Bancos y de «Cuentas y contactos»): la fila se ve y se toca nada más
    /// abrir, sin deslizar, y abre la lista de guías.
    func testAlertsRowIsFirstInSettings() throws {
        XCTAssertTrue(app.navigationBars["Ajustes"].waitForExistence(timeout: 15), "Ajustes no apareció")
        let link = app.buttons["settings-alerts-guide"]
        XCTAssertTrue(link.waitForExistence(timeout: 10), "Falta «Avisos al instante» en Ajustes")
        XCTAssertTrue(link.isHittable, "«Avisos al instante» no se ve sin deslizar")
        let bank = app.buttons["settings-bank-rev"]
        XCTAssertTrue(bank.waitForExistence(timeout: 5), "Falta la fila de Revolut en Bancos")
        // Bancos va antes que Saldos (donde está «Cuentas y contactos»): encima de Bancos es encima de las dos.
        XCTAssertLessThan(link.frame.maxY, bank.frame.minY, "Avisos debe ir encima de Bancos")
        link.tap()
        XCTAssertTrue(app.buttons["guide-track-revolut"].waitForExistence(timeout: 5), "La fila no abrió la lista de guías")
    }

    private func openRevolutGuide() {
        let link = alertsGuideLink()
        link.tap()
        let revolut = app.buttons["guide-track-revolut"]
        XCTAssertTrue(revolut.waitForExistence(timeout: 5), "La lista de guías no aparece")
        revolut.tap()
        waitForStep(1, "No abrió el paso 1")
    }

    func testStepsAndHelp() throws {
        openRevolutGuide()
        let next = app.buttons["guide-next"]
        XCTAssertTrue(next.exists)
        next.tap()
        waitForStep(2, "Siguiente no avanzó al paso 2")
        next.tap()
        waitForStep(3, "Siguiente no avanzó al paso 3")

        let back = app.buttons["guide-back"]
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        back.tap()
        waitForStep(2, "Atrás no volvió al paso 2")
        next.tap()
        waitForStep(3, "Siguiente no avanzó otra vez al paso 3")

        XCTAssertFalse(app.staticTexts["guide-help-text"].exists)
        let help = app.buttons["guide-help"]
        XCTAssertTrue(help.waitForExistence(timeout: 5))
        help.tap()
        XCTAssertTrue(app.staticTexts["guide-help-text"].waitForExistence(timeout: 5), "La ayuda no se abrió")
        XCTAssertTrue(app.buttons["guide-open-shortcuts"].exists, "Falta el botón «Abrir Atajos»")
    }

    func testListHasOneApplePayGuidePerBank() throws {
        let link = alertsGuideLink()
        link.tap()
        for id in ["guide-track-walletImagin", "guide-track-walletRevolut", "guide-track-walletTradeRepublic"] {
            XCTAssertTrue(app.buttons[id].waitForExistence(timeout: 5), "Falta la guía de Apple Pay: \(id)")
        }
    }

    private let base = ["-MiBancoDemo", "-MiBancoDemoScreen", "ajustes", "-AppleLanguages", "(es)", "-AppleLocale", "es_ES"]

    private func openList() {
        let link = alertsGuideLink()
        link.tap()
    }

    private func waitForApplePayStep(_ n: Int, _ message: String) {
        waitForStep(n, message, total: 20, partEnds: [7, 10, 15])
    }

    /// iOS puede cerrar la app mientras él está en Atajos: al volver, la guía sigue en el mismo paso. Se prueba con una
    /// guía que en los datos de demo no ha recibido ningún aviso (la fila de la lista muestra entonces dónde se quedó).
    func testGuideResumesAfterRelaunch() throws {
        app.terminate()
        let persist = base + ["-MiBancoDemoPersistGuide"]
        app.launchArguments = persist + ["-MiBancoDemoGuideReset"]
        app.launch()
        openList()
        let track = app.buttons["guide-track-walletRevolut"]
        XCTAssertTrue(track.waitForExistence(timeout: 5), "La lista de guías no aparece")
        track.tap()
        waitForApplePayStep(1, "No abrió el paso 1")
        let next = app.buttons["guide-next"]
        for step in 2...4 {
            next.tap()
            waitForApplePayStep(step, "No llegó al paso \(step)")
        }
        XCTAssertFalse(app.buttons["guide-restart"].exists, "«Empezar desde el principio» solo se ofrece al retomar")

        app.terminate()
        app.launchArguments = persist
        app.launch()
        openList()
        let row = app.buttons["guide-track-walletRevolut"]
        XCTAssertTrue(row.waitForExistence(timeout: 5), "La lista de guías no aparece")
        XCTAssertTrue(row.label.contains("Vas por el paso 4 de 20"), "La lista no dice dónde se quedó: \(row.label)")
        row.tap()
        waitForApplePayStep(4, "No retomó en el paso 4 tras reiniciar")
        let restart = app.buttons["guide-restart"]
        XCTAssertTrue(restart.waitForExistence(timeout: 5), "Falta «Empezar desde el principio»")
        restart.tap()
        waitForApplePayStep(1, "«Empezar desde el principio» no volvió al paso 1")

        // Y tras otro cierre la guía abre en el paso 1, sin retomar nada.
        app.terminate()
        app.launchArguments = persist
        app.launch()
        openList()
        let again = app.buttons["guide-track-walletRevolut"]
        XCTAssertTrue(again.waitForExistence(timeout: 5), "La lista de guías no aparece")
        XCTAssertFalse(again.label.contains("Vas por el paso"), "No debería quedar nada que retomar: \(again.label)")
        again.tap()
        waitForApplePayStep(1, "Tras empezar de nuevo debía abrir el paso 1")
        XCTAssertFalse(app.buttons["guide-restart"].exists, "No debería ofrecer empezar de nuevo en el paso 1")
    }

    /// Retomando una guía en un paso con mucho texto, lo que él necesita se ve sin deslizar: la ayuda se puede tocar y la
    /// instrucción entera queda por encima de «Abrir Atajos».
    func testResumedStepFitsWithoutScrolling() throws {
        for step in [5, 6] {
            app.terminate()
            app.launchArguments = base + ["-MiBancoDemoGuideSeed", "rev", String(step)]
            app.launch()
            waitForStep(step, "No retomó en el paso \(step)")
            let help = app.buttons["guide-help"]
            XCTAssertTrue(help.waitForExistence(timeout: 5), "Falta «¿No te sale esto?» en el paso \(step)")
            XCTAssertTrue(help.isHittable, "«¿No te sale esto?» no se ve sin deslizar en el paso \(step)")
            let instruction = app.staticTexts["guide-instruction"]
            XCTAssertTrue(instruction.exists, "Falta la instrucción en el paso \(step)")
            let open = app.buttons["guide-open-shortcuts"]
            XCTAssertTrue(open.exists)
            XCTAssertLessThanOrEqual(instruction.frame.maxY, open.frame.minY,
                                     "La instrucción del paso \(step) queda bajo «Abrir Atajos»")
            XCTAssertLessThanOrEqual(help.frame.maxY, open.frame.minY, "La ayuda del paso \(step) queda bajo «Abrir Atajos»")
            let restart = app.buttons["guide-restart"]
            XCTAssertTrue(restart.exists, "Falta «Empezar desde el principio» al retomar el paso \(step)")
            XCTAssertLessThanOrEqual(restart.frame.maxY, open.frame.minY,
                                     "«Empezar desde el principio» del paso \(step) queda bajo «Abrir Atajos»")
        }
    }

    /// «Empezar desde el principio» no se ofrece en el primer paso, tampoco si se vuelve atrás hasta él.
    func testRestartIsNotOfferedOnStepOne() throws {
        app.terminate()
        app.launchArguments = base + ["-MiBancoDemoGuideSeed", "rev", "4"]
        app.launch()
        waitForStep(4, "No retomó en el paso 4")
        XCTAssertTrue(app.buttons["guide-restart"].waitForExistence(timeout: 5))
        let back = app.buttons["guide-back"]
        for step in [3, 2, 1] {
            back.tap()
            waitForStep(step, "Atrás no llegó al paso \(step)")
        }
        XCTAssertFalse(app.buttons["guide-restart"].exists, "«Empezar desde el principio» sigue en el paso 1")
    }

    /// Espera (sin deslizar nada) a que se cumpla algo que lee posiciones: el contenido puede estar aún deslizándose.
    private func eventually(_ timeout: TimeInterval = 4, _ condition: @escaping () -> Bool) -> Bool {
        let met = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
        return XCTWaiter().wait(for: [met], timeout: timeout) == .completed
    }

    /// Abre un paso por el camino de retomar (con un paso guardado), con más argumentos si hacen falta.
    private func launchResumed(_ track: String, _ step: Int, extra: [String] = []) {
        app.terminate()
        app.launchArguments = base + extra + ["-MiBancoDemoGuideSeed", track, String(step)]
        app.launch()
    }

    /// Arriba de lo visible del paso: el final de la cabecera fija. Lo que protege es que la ayuda y la instrucción
    /// empiecen por DEBAJO de la cabecera (no escondidas bajo ella). Antes se sumaba el alto exacto de los puntos de
    /// avance (8 + 6 pt bajo «guide-step-part»): un detalle de dibujo que impedía cambiar los puntos por los nodos de la
    /// línea B. Ahora: el final del elemento más bajo de la cabecera que se ve, más el margen de debajo (12 pt).
    /// m-6 (lote final): hoy existen `guide-step-part` y `guide-step-counter`; `guide-stepper` (la línea de nodos) se le
    /// pide a la línea B y cuenta en cuanto exista. Si no existe NINGUNO, la prueba falla (antes valía 0 y pasaba).
    private func visibleTop(file: StaticString = #filePath, line: UInt = #line) -> CGFloat {
        let ids = ["guide-step-part", "guide-step-counter", "guide-stepper"]
        let bottoms = ids.map { app.descendants(matching: .any).matching(identifier: $0).firstMatch }
            .filter { $0.exists }
            .map { $0.frame.maxY }
        guard let bottom = bottoms.max() else {
            XCTFail("La cabecera del paso no tiene ninguno de \(ids): no se sabe dónde acaba", file: file, line: line)
            return 12
        }
        return bottom + 12
    }

    /// Abre «¿No te sale esto?» sin deslizar nada y comprueba que se ve (G28): si es más baja que lo visible, entera por
    /// encima del margen de los botones (`open.minY - 12`, sin recortar ni los 12 pt de relleno); si es más alta, su
    /// principio dentro de lo visible y, tras deslizar una vez, su final.
    private func assertOpeningHelpShowsIt(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        let help = app.buttons["guide-help"]
        XCTAssertTrue(help.waitForExistence(timeout: 5), "Falta «¿No te sale esto?» (\(name))", file: file, line: line)
        help.tap()
        let text = app.staticTexts["guide-help-text"]
        XCTAssertTrue(text.waitForExistence(timeout: 5), "La ayuda no se abrió (\(name))", file: file, line: line)
        let open = app.buttons["guide-open-shortcuts"]
        let top = visibleTop(file: file, line: line)
        // H: lo visible entre la cabecera y los botones fijos (que llevan 12 pt de margen encima de «Abrir Atajos»).
        let visible = open.frame.minY - 12 - top
        let drawing = app.descendants(matching: .any).matching(identifier: "guide-drawing").firstMatch
        if text.frame.height <= visible {
            XCTAssertTrue(eventually(4) { text.frame.maxY <= open.frame.minY - 12 && text.frame.minY >= top - 1 },
                          "La ayuda abierta no se ve entera sin deslizar (\(name)): ayuda \(text.frame), botón \(open.frame), arriba \(top)",
                          file: file, line: line)
        } else {
            XCTAssertTrue(eventually(4) { text.frame.minY >= top - 1 && text.frame.minY + 34 <= open.frame.minY },
                          "El principio de la ayuda no se ve sin deslizar (\(name)): ayuda \(text.frame), botón \(open.frame), arriba \(top)",
                          file: file, line: line)
            app.swipeUp()
            XCTAssertTrue(eventually(4) { text.frame.maxY <= open.frame.minY - 12 },
                          "El final de la ayuda no se alcanza deslizando (\(name)): ayuda \(text.frame), botón \(open.frame)",
                          file: file, line: line)
        }
        let drawingInfo = drawing.exists ? String(format: "%.1f pt", drawing.frame.height) : "oculto"
        let measure = String(format: "G28 (%@): ayuda alto %.1f, maxY %.1f vs open.minY %.1f (tope %.1f), dibujo %@",
                             name, text.frame.height, text.frame.maxY, open.frame.minY, open.frame.minY - 12, drawingInfo)
        XCTContext.runActivity(named: measure) { _ in }
    }

    /// Abrir «¿No te sale esto?» siempre la enseña (G28), retomando el paso 6 de Revolut.
    func testOpeningHelpShowsIt() throws {
        launchResumed("rev", 6)
        waitForStep(6, "No retomó rev en el paso 6")
        assertOpeningHelpShowsIt("rev 6 retomado")
    }

    /// La ayuda más larga (Apple Pay de imagin, paso 6, retomado): se ve entera al abrirla (el dibujo cede el sitio).
    func testOpeningLongestHelpShowsIt() throws {
        launchResumed("wallet", 6)
        waitForApplePayStep(6, "No retomó wallet en el paso 6")
        assertOpeningHelpShowsIt("wallet 6 retomado")
    }

    /// Un paso nuevo (sin retomar) que cabe justo: al abrir la ayuda, el dibujo cede el sitio y la ayuda entera queda
    /// por encima de «Abrir Atajos» sin deslizar.
    func testOpeningHelpOnFreshStepShowsIt() throws {
        app.terminate()
        app.launchArguments = base + ["-MiBancoDemoAlertsGuide", "rev", "6"]
        app.launch()
        waitForStep(6, "No abrió rev en el paso 6")
        XCTAssertFalse(app.buttons["guide-restart"].exists, "Este paso no debía abrirse retomando")
        assertOpeningHelpShowsIt("rev 6 nuevo")
    }

    /// Cerrar la ayuda devuelve el paso exactamente a su sitio (G28 / I2): primero se afirma que al abrirla la ayuda se
    /// vio de verdad y el dibujo cedió su sitio, y después que al cerrarla tanto el título como el dibujo vuelven a su sitio
    /// (±1 pt) y la instrucción empieza dentro de lo visible. Con letra de accesibilidad (G30 M3) el dibujo va debajo y no se
    /// mueve: allí solo se comprueba lo que sí puede fallar (el principio de la ayuda se ve al abrir y desaparece al cerrar).
    func testClosingHelpPutsTheStepBack() throws {
        // 1. Tamaño normal (dibujo arriba): el dibujo cede su sitio al abrir y vuelve exactamente al cerrar.
        launchResumed("wallet", 6)
        waitForApplePayStep(6, "No retomó wallet en el paso 6")
        let title = app.staticTexts["guide-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5), "Falta el título")
        let drawing = app.descendants(matching: .any).matching(identifier: "guide-drawing").firstMatch
        XCTAssertTrue(drawing.exists, "Falta el dibujo antes de abrir la ayuda")
        let beforeTitle = title.frame.minY
        let beforeDrawing = drawing.frame.height
        let help = app.buttons["guide-help"]
        let open = app.buttons["guide-open-shortcuts"]
        let top = visibleTop()

        help.tap()
        let text = app.staticTexts["guide-help-text"]
        XCTAssertTrue(text.waitForExistence(timeout: 5), "La ayuda no se abrió")
        XCTAssertTrue(eventually(4) { text.frame.maxY <= open.frame.minY - 12 && text.frame.minY >= top - 1 },
                      "La ayuda no se vio entera al abrirla: ayuda \(text.frame), botón \(open.frame), arriba \(top)")
        XCTAssertTrue(eventually(4) { !drawing.exists || drawing.frame.height < beforeDrawing - 1 },
                      "El dibujo no cedió sitio al abrir la ayuda: antes \(beforeDrawing), ahora \(drawing.frame.height)")

        help.tap()
        XCTAssertTrue(eventually(4) { !text.exists }, "La ayuda no se cerró")
        let instruction = app.staticTexts["guide-instruction"]
        XCTAssertTrue(eventually(4) { abs(title.frame.minY - beforeTitle) <= 1 },
                      "Al cerrar la ayuda el título no vuelve a su sitio: antes \(beforeTitle), ahora \(title.frame)")
        XCTAssertTrue(eventually(4) { drawing.exists && abs(drawing.frame.height - beforeDrawing) <= 1 },
                      "Al cerrar la ayuda el dibujo no vuelve a su alto: antes \(beforeDrawing), ahora existe=\(drawing.exists) alto=\(drawing.frame.height)")
        XCTAssertTrue(instruction.frame.minY >= top - 1 && instruction.frame.minY < open.frame.minY,
                      "Al cerrar la ayuda la instrucción no empieza en lo visible: \(instruction.frame), arriba \(top)")

        // 2. Letra de accesibilidad (texto arriba): al abrir se ve el principio de la ayuda y al cerrar se oculta.
        launchResumed("wallet", 6, extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityM"])
        waitForApplePayStep(6, "No retomó wallet en el paso 6 (accesibilidad)")
        let axHelp = app.buttons["guide-help"]
        let axOpen = app.buttons["guide-open-shortcuts"]
        let axTop = visibleTop()
        axHelp.tap()
        let axText = app.staticTexts["guide-help-text"]
        XCTAssertTrue(axText.waitForExistence(timeout: 5), "La ayuda no se abrió (accesibilidad)")
        XCTAssertTrue(eventually(4) { axText.frame.minY >= axTop - 1 && axText.frame.minY + 34 <= axOpen.frame.minY },
                      "El principio de la ayuda no se vio al abrirla (accesibilidad): ayuda \(axText.frame), botón \(axOpen.frame)")
        axHelp.tap()
        XCTAssertTrue(eventually(4) { !axText.exists }, "La ayuda no se cerró (accesibilidad)")
    }

    /// Con el texto arriba (letra de accesibilidad), VoiceOver lee en el orden de la pantalla (G27): lo imprescindible,
    /// «Empezar desde el principio» y el dibujo al final.
    @MainActor
    func testTextFirstReadsInScreenOrder() throws {
        launchResumed("rev", 6, extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityM"])
        waitForStep(6, "No retomó rev en el paso 6")
        let instruction = app.staticTexts["guide-instruction"]
        let drawing = app.descendants(matching: .any).matching(identifier: "guide-drawing").firstMatch
        XCTAssertTrue(instruction.waitForExistence(timeout: 5) && drawing.exists, "Falta la instrucción o el dibujo")
        XCTAssertLessThan(instruction.frame.minY, drawing.frame.minY, "Con letra de accesibilidad el texto debía ir arriba")
        // Orden del árbol de accesibilidad (el que sigue VoiceOver), en profundidad.
        var order: [String] = []
        func walk(_ node: XCUIElementSnapshot) {
            if !node.identifier.isEmpty { order.append(node.identifier) }
            node.children.forEach(walk)
        }
        walk(try app.snapshot())
        let ids = ["guide-instruction", "guide-help", "guide-restart", "guide-drawing"]
        let positions = ids.map { order.firstIndex(of: $0) }
        XCTAssertFalse(positions.contains(nil), "Faltan piezas en el árbol: \(order)")
        let found = positions.compactMap { $0 }
        XCTAssertEqual(found, found.sorted(), "VoiceOver no lee en el orden de la pantalla: \(order)")
    }

    /// Con letra más grande (sin ser de accesibilidad), retomando el paso 6: la instrucción entera y «¿No te sale
    /// esto?» siguen por encima de «Abrir Atajos» sin deslizar.
    func testResumedStepFitsAtLargerText() throws {
        for size in ["UICTContentSizeCategoryXL", "UICTContentSizeCategoryXXXL"] {
            launchResumed("rev", 6, extra: ["-UIPreferredContentSizeCategoryName", size])
            waitForStep(6, "No retomó en el paso 6 (\(size))")
            let help = app.buttons["guide-help"]
            XCTAssertTrue(help.waitForExistence(timeout: 5), "Falta «¿No te sale esto?» (\(size))")
            XCTAssertTrue(help.isHittable, "«¿No te sale esto?» no se ve sin deslizar (\(size))")
            let instruction = app.staticTexts["guide-instruction"]
            XCTAssertTrue(instruction.exists, "Falta la instrucción (\(size))")
            let open = app.buttons["guide-open-shortcuts"]
            XCTAssertTrue(open.exists)
            XCTAssertLessThanOrEqual(instruction.frame.maxY, open.frame.minY, "La instrucción queda bajo «Abrir Atajos» (\(size))")
            XCTAssertLessThanOrEqual(help.frame.maxY, open.frame.minY, "La ayuda queda bajo «Abrir Atajos» (\(size))")
        }
    }

    /// Desliza hacia arriba hasta que el elemento se pueda tocar (como mucho 8 veces).
    private func scrollTo(_ element: XCUIElement) {
        for _ in 0..<8 where !(element.exists && element.isHittable) {
            app.swipeUp()
        }
    }

    /// «Últimos avisos»: una línea por banco y otra «Sin identificar», con lo que hizo Onyx y sin importes.
    func testNoticeLogShowsEachBank() throws {
        app.terminate()
        app.launchArguments = base + ["-MiBancoDemoNoticeLog"]
        app.launch()
        openList()
        let ids = ["rev", "ima", "tr", "none"]
        let last = app.descendants(matching: .any).matching(identifier: "notice-log-none").firstMatch
        scrollTo(last)
        for id in ids {
            let row = app.descendants(matching: .any).matching(identifier: "notice-log-\(id)").firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 5), "Falta la línea de «Últimos avisos»: \(id)")
        }
        let rev = app.descendants(matching: .any).matching(identifier: "notice-log-rev").firstMatch
        XCTAssertTrue(rev.label.contains("Revolut") && rev.label.contains("apuntado"), "Revolut: \(rev.label)")
        XCTAssertTrue(last.label.contains("Sin identificar") && last.label.contains("sin identificar"), "Sin identificar: \(last.label)")
        let ima = app.descendants(matching: .any).matching(identifier: "notice-log-ima").firstMatch
        XCTAssertTrue(ima.label.contains("Aún no ha llegado ningún aviso"), "imagin: \(ima.label)")
        // Sin cifras: ni importes ni saldos en ninguna línea (la hora sí lleva dígitos, así que se mira el «€»).
        for id in ids {
            let row = app.descendants(matching: .any).matching(identifier: "notice-log-\(id)").firstMatch
            XCTAssertFalse(row.label.contains("€"), "\(id): \(row.label)")
        }
    }

    /// «Probar aviso» dos veces seguidas deja UN solo aviso de prueba (el segundo sustituye al primero y la Live
    /// Activity no lanza su propia alerta).
    func testTestNoticeIsPostedOnce() throws {
        app.terminate()
        app.launchArguments = base + ["-MiBancoDemoTestNoticeProbe"]
        app.launch()
        openList()
        let button = app.buttons["Probar aviso"]
        scrollTo(button)
        XCTAssertTrue(button.waitForExistence(timeout: 5), "Falta «Probar aviso»")
        let probe = app.descendants(matching: .any).matching(identifier: "test-notice-probe").firstMatch
        XCTAssertTrue(probe.waitForExistence(timeout: 5), "Falta la sonda del aviso de prueba")

        button.tap()
        // Si sale el permiso de notificaciones, el monitor lo acepta con la siguiente interacción.
        app.navigationBars.firstMatch.tap()
        let sent = app.staticTexts["Aviso de prueba enviado. Mantenlo pulsado para verlo en grande."]
        let denied = app.staticTexts["Activa las notificaciones de Onyx en Ajustes del iPhone."]
        let reached = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in sent.exists || denied.exists }, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [reached], timeout: 15), .completed, "«Probar aviso» no respondió")
        if denied.exists { throw XCTSkip("Sin permiso de notificaciones en este simulador") }

        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: button)
        XCTAssertEqual(XCTWaiter().wait(for: [enabled], timeout: 10), .completed)
        button.tap()
        let one = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "1"), object: probe)
        XCTAssertEqual(XCTWaiter().wait(for: [one], timeout: 10), .completed, "Sonda: \(String(describing: probe.value))")
        // Y sigue en uno pasado un rato (no llega un segundo aviso tarde).
        _ = XCTWaiter().wait(for: [XCTestExpectation(description: "espera")], timeout: 3)
        XCTAssertEqual(probe.value as? String, "1", "Se publicó más de un aviso de prueba")
    }

    /// «Probar Isla Dinámica» aparece justo debajo de «Probar aviso» y cumple el alto mínimo táctil.
    func testLiveActivityTestButtonExists() throws {
        openList()
        let island = app.buttons["test-live-activity-button"]
        scrollTo(island)
        XCTAssertTrue(island.waitForExistence(timeout: 5), "Falta «Probar Isla Dinámica» en Avisos al instante")
        XCTAssertTrue(island.isHittable, "«Probar Isla Dinámica» no se puede tocar")
        XCTAssertGreaterThanOrEqual(island.frame.height, 44, "El botón no llega a 44 pt: \(island.frame)")
    }

    func testLastStepIsDone() throws {
        openRevolutGuide()
        let next = app.buttons["guide-next"]
        for step in 2...Self.revolutSteps {
            next.tap()
            waitForStep(step, "No llegó al paso \(step)")
        }
        XCTAssertEqual(next.label, "Hecho")
        next.tap()
        XCTAssertTrue(app.buttons["guide-track-revolut"].waitForExistence(timeout: 5), "«Hecho» no volvió a la lista")
    }
}
