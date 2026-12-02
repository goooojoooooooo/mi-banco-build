import XCTest

/// Pruebas de interfaz de Nyx Fase 2 — N14 (accesibilidad VoiceOver con ojo cerrado y tamaño de letra AX-XXXL).
final class NyxAccessibilityUITests: XCTestCase {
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

    private func isClearlyVisible(_ target: XCUIElement) -> Bool {
        guard target.exists, target.isHittable else { return false }
        let frame = target.frame
        guard !frame.isEmpty else { return false }
        let done = app.buttons["briefing-done"]
        let bottomLimit = (done.exists && !done.frame.isEmpty) ? done.frame.minY - 16 : app.windows.firstMatch.frame.height - 140
        return frame.minY > 100 && frame.maxY < bottomLimit
    }

    private func scrollTo(_ target: XCUIElement, in container: XCUIElement? = nil, swipes: Int = 10) {
        let scroller: XCUIElement = container ?? (app.scrollViews["briefing-scroll"].exists ? app.scrollViews["briefing-scroll"] : app.scrollViews.firstMatch)
        for _ in 0..<swipes {
            if isClearlyVisible(target) { return }
            if target.exists && !target.frame.isEmpty && target.frame.minY <= 100 {
                scroller.swipeDown()
            } else {
                scroller.swipeUp()
            }
        }
        for _ in 0..<swipes {
            if isClearlyVisible(target) { return }
            scroller.swipeDown()
        }
    }

    private func assertNoDigits(_ text: String, context: String) {
        XCTAssertFalse(text.contains(where: \.isNumber), "\(context) contiene dígitos con el ojo cerrado: \(text)")
        XCTAssertFalse(text.contains("€"), "\(context) contiene € con el ojo cerrado: \(text)")
        XCTAssertFalse(text.contains("%"), "\(context) contiene % con el ojo cerrado: \(text)")
    }

    /// Ronda 1 (I-2 de la revisión B): con el ojo cerrado, NINGÚN dígito en la hoja de Nyx: puesta al día (apertura,
    /// titular y secciones), tarjeta del foco, «Lo que he visto», tarjeta de respuesta, aviso dentro de la app y el
    /// valor del botón. Se recorren todas las etiquetas y valores de la hoja, bajando de arriba abajo.
    /// (Las fichas de preguntas sugeridas son preguntas del dueño, no datos: no entran.)
    @MainActor
    private func sheetTextsWhileScrolling() -> [(id: String, text: String)] {
        let debugProbeIDs: Set<String> = ["briefing-drawn-line", "briefing-entrance", "nyx-spoken-text", "nyx-engine-probe",
                                          "nyx-mic-probe"]
        // La lista de la hoja se busca de nuevo en cada paso (SwiftUI puede rehacerla al llegar el resumen).
        // Siempre la de la hoja (la que lleva el título «Nyx»), nunca una lista de la pestaña de detrás.
        func scroller() -> XCUIElement {
            let named = app.scrollViews["briefing-scroll"]
            return named.exists ? named : app.scrollViews.containing(.any, identifier: "nyx-sheet-title").firstMatch
        }
        XCTAssertTrue(scroller().waitForExistence(timeout: 10), "Falta la lista de la hoja de Nyx")
        var seen: [String: (id: String, text: String)] = [:]
        // Una sola foto del árbol por paso (`snapshot()`): leer elemento a elemento con `element(boundBy:)` vuelve a
        // resolver la consulta cada vez y pasaba del tope de 7 minutos.
        var skippedSymbols: Set<String> = []
        func collect() {
            // Ronda 2: si la foto del árbol falla, la prueba falla (antes se tragaba el error y no miraba nada).
            let root: any XCUIElementSnapshot
            do {
                root = try scroller().snapshot()
            } catch {
                XCTFail("No se pudo tomar la foto del árbol de la hoja de Nyx: \(error)")
                return
            }
            var stack: [any XCUIElementSnapshot] = [root]
            while let el = stack.popLast() {
                stack.append(contentsOf: el.children)
                let id = el.identifier
                if debugProbeIDs.contains(id) || id.hasPrefix("assistant-chip") { continue }
                // Ronda 2: solo se salta un símbolo SF decorativo cuyo NOMBRE no lleva cifras («chevron.right»,
                // «xmark»...): su descripción automática sigue en el árbol de XCUITest aunque VoiceOver no la lea.
                // Uno con cifras en el nombre («1.circle», «speaker.wave.2») se mira como cualquier texto.
                if el.elementType == .image, id.contains("."), !id.contains(where: \.isNumber) {
                    skippedSymbols.insert(id)
                    continue
                }
                for text in [el.label, (el.value as? String) ?? ""] where !text.isEmpty {
                    seen["\(id)|\(text)"] = (id, text)
                }
            }
        }
        // Ronda 2: se sube SOLO hasta ver el título. Con la hoja ya arriba, un swipeDown es el arrastre que la cierra
        // (así falló 46775806140: tras el primero el árbol ya era Inicio sin hoja y el segundo no encontraba la lista).
        let sheetTitle = element("nyx-sheet-title")
        for _ in 0..<8 where !(sheetTitle.exists && sheetTitle.isHittable) { scroller().swipeDown() }
        XCTAssertTrue(sheetTitle.exists && sheetTitle.isHittable, "La hoja de Nyx no está arriba del todo antes de recorrerla")
        collect()
        for _ in 0..<10 {
            scroller().swipeUp()
            collect()
        }
        // Qué símbolos se saltaron y por qué (queda en el resultado de la prueba).
        let note = XCTAttachment(string: "Símbolos SF decorativos sin cifras en el nombre, no leídos: "
                                 + skippedSymbols.sorted().joined(separator: ", "))
        note.lifetime = .keepAlways
        add(note)
        return Array(seen.values)
    }

    @MainActor
    func testVoiceOverNoLeeCifrasConElOjoCerradoEnNyx() throws {
        // 1. Puesta al día de la mañana con foco («Para tener en cuenta») en privado.
        launch(["-MiBancoDemoBriefing", "busy", "-MiBancoDemoNyx", "daily-focus", "-MiBancoDemoPrivate"])
        let title = element("nyx-sheet-title")
        XCTAssertTrue(title.waitForExistence(timeout: 20), "No se abrió la hoja de Nyx en modo privado")
        XCTAssertEqual(title.label, "Nyx", "El título de la hoja del asistente debe ser Nyx")
        XCTAssertTrue(element("nyx-focus").waitForExistence(timeout: 8), "Falta la tarjeta del foco")
        let morning = sheetTextsWhileScrolling()
        XCTAssertTrue(morning.contains { $0.id.hasPrefix("briefing-") }, "No se inspeccionó la puesta al día")
        XCTAssertTrue(morning.contains { $0.id.hasPrefix("nyx-") }, "No se inspeccionó ningún elemento de Nyx")
        for item in morning {
            assertNoDigits(item.text, context: "Puesta al día \(item.id)")
        }

        // 2. «Lo que he visto» y una respuesta («¿Cuánto llevo en Mercadona?») en privado.
        app.terminate()
        launch(["-MiBancoDemoNyx", "seen-list", "-MiBancoDemoPrivate"])
        let nyxButton = app.buttons["nyx-button"]
        XCTAssertTrue(nyxButton.waitForExistence(timeout: 20), "Falta nyx-button")
        if let val = nyxButton.value as? String, !val.isEmpty {
            assertNoDigits(val, context: "Valor de nyx-button")
        }
        nyxButton.tap()
        XCTAssertTrue(element("nyx-sheet-title").waitForExistence(timeout: 8), "No se abrió la hoja de Nyx")
        let field = app.textFields["assistant-question-field"]
        let scroller = app.scrollViews["briefing-scroll"]
        for _ in 0..<8 where !(field.exists && field.isHittable) { scroller.swipeUp() }
        XCTAssertTrue(field.waitForExistence(timeout: 8), "Falta el campo Pregúntame")
        field.tap()
        field.typeText("¿Cuánto llevo en Mercadona?")
        app.buttons["assistant-send"].tap()
        let card = element("assistant-answer-card")
        XCTAssertTrue(card.waitForExistence(timeout: 12), "No llegó la tarjeta de respuesta")
        let seenAndAnswer = sheetTextsWhileScrolling()
        XCTAssertTrue(seenAndAnswer.contains { $0.id.hasPrefix("nyx-message-") || $0.id.hasPrefix("nyx-seen") },
                      "No se inspeccionó «Lo que he visto»")
        var cardTexts: [String] = []
        if let cardSnapshot = try? card.snapshot() {
            var stack: [any XCUIElementSnapshot] = [cardSnapshot]
            while let el = stack.popLast() {
                stack.append(contentsOf: el.children)
                if !el.label.isEmpty { cardTexts.append(el.label) }
            }
        }
        XCTAssertFalse(cardTexts.isEmpty, "La tarjeta de respuesta no tiene texto")
        for text in cardTexts {
            assertNoDigits(text, context: "Tarjeta de respuesta")
        }
        for item in seenAndAnswer {
            assertNoDigits(item.text, context: "Hoja de Nyx \(item.id)")
        }

        // 3. Aviso de Nyx dentro de la app con el ojo cerrado: cero dígitos en todos sus elementos.
        app.terminate()
        launch(["-MiBancoDemoNyx", "banner", "-MiBancoDemoPrivate", "-MiBancoMotionScale", "2"])
        let banner = element("nyx-banner")
        XCTAssertTrue(banner.waitForExistence(timeout: 20), "No apareció nyx-banner en privado")
        var checkedBanner = 0
        if let bannerSnapshot = try? banner.snapshot() {
            var stack: [any XCUIElementSnapshot] = [bannerSnapshot]
            while let child = stack.popLast() {
                stack.append(contentsOf: child.children)
                if !child.label.isEmpty {
                    checkedBanner += 1
                    assertNoDigits(child.label, context: "Aviso \(child.identifier)")
                }
            }
        }
        XCTAssertGreaterThan(checkedBanner, 0, "No se inspeccionó ningún texto dentro de nyx-banner")
    }

    /// N14: en tamaño de letra de accesibilidad máximo (AX-XXXL), `nyx-button` mantiene su tamaño y es tocable,
    /// el botón «Escuchar» del foco pasa debajo del título sin recorte horizontal y las acciones de los mensajes
    /// son tocables sin salirse de la pantalla.
    func testTamanoDeLetraDeAccesibilidad() throws {
        let axArgs = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]

        // 1. Puesta al día con foco en AX-XXXL: botón «Escuchar» debajo del título y sin recorte horizontal.
        launch(["-MiBancoDemoBriefing", "busy", "-MiBancoDemoNyx", "daily-focus"] + axArgs)
        XCTAssertTrue(element("nyx-sheet-title").waitForExistence(timeout: 20), "No se abrió la hoja de Nyx en AX-XXXL")
        let windowFrame = app.windows.firstMatch.frame

        let focusListen = app.buttons["nyx-listen-focus"]
        scrollTo(focusListen)
        XCTAssertTrue(focusListen.waitForExistence(timeout: 8), "Falta nyx-listen-focus en AX-XXXL")
        XCTAssertTrue(focusListen.isHittable, "nyx-listen-focus no es tocable en AX-XXXL")
        XCTAssertLessThanOrEqual(focusListen.frame.maxX, windowFrame.maxX + 1, "nyx-listen-focus se recorta por la derecha en AX-XXXL")
        XCTAssertGreaterThanOrEqual(focusListen.frame.minX, windowFrame.minX - 1, "nyx-listen-focus se recorta por la izquierda en AX-XXXL")

        let focusTitle = element("nyx-focus").staticTexts["Un cobro que no cabe"]
        XCTAssertTrue(focusTitle.waitForExistence(timeout: 6), "Falta el título del foco en AX-XXXL")
        XCTAssertGreaterThanOrEqual(
            focusListen.frame.minY,
            focusTitle.frame.maxY - 4,
            "En AX-XXXL nyx-listen-focus debería apilarse debajo del título para no apretarlo (título: \(focusTitle.frame), botón: \(focusListen.frame))"
        )

        // Cerrar la hoja y verificar que nyx-button conserva 52 pt y es tocable sin recorte.
        app.buttons["briefing-close"].tap()
        let nyxButton = app.buttons["nyx-button"]
        XCTAssertTrue(nyxButton.waitForExistence(timeout: 10), "Falta nyx-button en AX-XXXL")
        XCTAssertTrue(nyxButton.isHittable, "nyx-button no es tocable en AX-XXXL")
        XCTAssertGreaterThanOrEqual(nyxButton.frame.width, 44, "nyx-button mide menos de 44 pt en AX-XXXL")
        XCTAssertLessThanOrEqual(nyxButton.frame.width, 64, "nyx-button creció por encima de 52 pt en AX-XXXL")
        XCTAssertLessThanOrEqual(nyxButton.frame.maxX, windowFrame.maxX + 1, "nyx-button se sale de la pantalla en AX-XXXL")

        // 2. Lista «Lo que he visto» en AX-XXXL: los botones de acción y Descartar son tocables sin recorte horizontal.
        app.terminate()
        launch(["-MiBancoDemoNyx", "seen-list"] + axArgs)
        let nyxBtn2 = app.buttons["nyx-button"]
        XCTAssertTrue(nyxBtn2.waitForExistence(timeout: 20), "Falta nyx-button en seen-list AX-XXXL")
        nyxBtn2.tap()
        XCTAssertTrue(element("nyx-sheet-title").waitForExistence(timeout: 8), "No se abrió la hoja de Nyx en seen-list AX-XXXL")

        let win2 = app.windows.firstMatch.frame
        let firstAction = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'nyx-action-'")).firstMatch
        scrollTo(firstAction)
        XCTAssertTrue(firstAction.waitForExistence(timeout: 8), "Falta un botón nyx-action-* en AX-XXXL")
        XCTAssertTrue(firstAction.isHittable, "nyx-action-* no es tocable en AX-XXXL")
        XCTAssertLessThanOrEqual(firstAction.frame.maxX, win2.maxX + 1, "nyx-action-* se recorta horizontalmente en AX-XXXL")
        XCTAssertGreaterThanOrEqual(firstAction.frame.minX, win2.minX - 1, "nyx-action-* se sale por la izquierda en AX-XXXL")

        let firstDismiss = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'nyx-dismiss-'")).firstMatch
        scrollTo(firstDismiss)
        XCTAssertTrue(firstDismiss.waitForExistence(timeout: 8), "Falta nyx-dismiss-* en AX-XXXL")
        XCTAssertTrue(firstDismiss.isHittable, "nyx-dismiss-* no es tocable en AX-XXXL")
        XCTAssertLessThanOrEqual(firstDismiss.frame.maxX, win2.maxX + 1, "nyx-dismiss-* se recorta horizontalmente en AX-XXXL")
    }
}
