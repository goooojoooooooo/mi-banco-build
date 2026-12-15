import XCTest

/// Pruebas de interfaz de Nyx Fase 2 — N10 (botón flotante de presencia de Nyx y aviso dentro de la app).
final class NyxPresenceUITests: XCTestCase {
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

    private func waitFor(_ predicate: NSPredicate, _ object: Any, timeout: TimeInterval) -> Bool {
        let exp = XCTNSPredicateExpectation(predicate: predicate, object: object)
        return XCTWaiter().wait(for: [exp], timeout: timeout) == .completed
    }

    private func assertNyxButtonClearOfTabBar(tabName: String) {
        let nyx = app.buttons["nyx-button"]
        XCTAssertTrue(nyx.waitForExistence(timeout: 12), "Falta nyx-button en \(tabName)")
        XCTAssertTrue(nyx.isHittable, "nyx-button no es tocable en \(tabName)")
        let nyxFrame = nyx.frame
        XCTAssertGreaterThanOrEqual(nyxFrame.width, 44, "nyx-button mide menos de 44 pt de ancho en \(tabName)")
        XCTAssertGreaterThanOrEqual(nyxFrame.height, 44, "nyx-button mide menos de 44 pt de alto en \(tabName)")

        let tabBarButtons = app.tabBars.firstMatch.buttons
        for i in 0..<tabBarButtons.count {
            let tb = tabBarButtons.element(boundBy: i)
            guard tb.exists, !tb.frame.isEmpty else { continue }
            XCTAssertFalse(
                nyxFrame.intersects(tb.frame),
                "nyx-button (\(nyxFrame)) se solapa con la pestaña \(tb.label) (\(tb.frame)) en \(tabName)"
            )
        }
    }

    /// N10: el botón de Nyx aparece en las cuatro pestañas, es tocable y nunca se solapa con la barra de pestañas.
    func testElBotonEstaEnLasCuatroPestanas() throws {
        launch()
        XCTAssertTrue(app.staticTexts["Tu dinero"].waitForExistence(timeout: 20), "No cargó Inicio")
        assertNyxButtonClearOfTabBar(tabName: "Inicio")

        for tabName in ["Gasto", "Avisos", "Ajustes", "Inicio"] {
            let tab = app.tabBars.buttons[tabName]
            XCTAssertTrue(tab.waitForExistence(timeout: 6), "Falta la pestaña \(tabName)")
            tab.tap()
            assertNyxButtonClearOfTabBar(tabName: tabName)
        }
    }

    /// N10: tocar el botón flotante abre la hoja de Nyx en «Pregúntame» (`assistant-question-field`).
    func testElBotonAbreLaHojaEnPreguntame() throws {
        launch()
        let nyx = app.buttons["nyx-button"]
        XCTAssertTrue(nyx.waitForExistence(timeout: 20), "Falta nyx-button")
        nyx.tap()

        XCTAssertTrue(element("nyx-sheet-title").waitForExistence(timeout: 8), "No se abrió la hoja de Nyx")
        XCTAssertTrue(element("assistant-question-field").waitForExistence(timeout: 8),
                      "La hoja abierta desde nyx-button no muestra el campo Pregúntame")
        // Con la hoja abierta el botón flotante se oculta.
        XCTAssertFalse(nyx.exists && nyx.isHittable, "nyx-button no puede seguir tocable con la hoja abierta")
    }

    /// N10: el botón no aparece con el bloqueo delante ni dentro de los pasos de la guía de avisos.
    func testElBotonNoSaleEnLaGuiaNiConElBloqueo() throws {
        launch(["-MiBancoDemoLock", "-MiBancoDemoLockSeconds", "6"])
        let nyx = app.buttons["nyx-button"]
        let unlock = app.buttons["Desbloquear"]
        XCTAssertTrue(unlock.waitForExistence(timeout: 8), "No apareció la pantalla de bloqueo")
        XCTAssertFalse(nyx.exists && nyx.isHittable, "nyx-button no puede aparecer con el bloqueo delante")
        XCTAssertTrue(waitFor(NSPredicate(format: "exists == false"), unlock, timeout: 20), "El bloqueo de demo no se quitó")
        XCTAssertTrue(nyx.waitForExistence(timeout: 10), "Tras desbloquear debe aparecer nyx-button")

        app.terminate()

        launch(["-MiBancoDemoScreen", "ajustes", "-MiBancoDemoAlertsGuide", "rev", "1"])
        XCTAssertTrue(app.buttons["guide-next"].waitForExistence(timeout: 20), "No se abrió la guía de avisos")
        XCTAssertFalse(nyx.exists && nyx.isHittable, "nyx-button no debe aparecer en los pasos de la guía")
    }

    /// N10: el aviso de Nyx dentro de la app (`nyx-banner`) se toca y abre la hoja en su mensaje.
    func testElAvisoDeNyxSeTocaYAbreSuMensaje() throws {
        launch(["-MiBancoDemoNyx", "banner", "-MiBancoMotionScale", "2"])
        let banner = element("nyx-banner")
        XCTAssertTrue(banner.waitForExistence(timeout: 20), "No apareció nyx-banner")

        let openBtn = element("nyx-banner-open")
        XCTAssertTrue(openBtn.waitForExistence(timeout: 6), "Falta el botón principal del banner de Nyx")
        openBtn.tap()

        XCTAssertTrue(element("nyx-sheet-title").waitForExistence(timeout: 8), "Tocar nyx-banner no abrió la hoja de Nyx")
        XCTAssertTrue(element("nyx-seen-list").waitForExistence(timeout: 8), "Falta «Lo que he visto» tras tocar el banner")
        let row = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'nyx-message-shortfall|'"))
            .firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8), "No se mostró el mensaje del aviso tocado")
    }

    /// N10: el aviso de Nyx dentro de la app se descarta deslizándolo hacia arriba.
    func testElAvisoDeNyxSeDescartaDeslizando() throws {
        launch(["-MiBancoDemoNyx", "banner"])
        let banner = element("nyx-banner")
        XCTAssertTrue(banner.waitForExistence(timeout: 20), "No apareció nyx-banner")

        banner.swipeUp()
        XCTAssertTrue(waitFor(NSPredicate(format: "exists == false"), banner, timeout: 4),
                      "Deslizar hacia arriba no descartó nyx-banner")
    }

    /// N10 (privacidad ojo cerrado): con el ojo cerrado el aviso dentro de la app no expone ningún dígito, «€» ni «%».
    func testElAvisoDeNyxConOjoCerradoNoLlevaCifras() throws {
        launch(["-MiBancoDemoNyx", "banner", "-MiBancoDemoPrivate"])
        let banner = element("nyx-banner")
        XCTAssertTrue(banner.waitForExistence(timeout: 20), "No apareció nyx-banner en modo privado")

        let lbl = banner.label
        XCTAssertFalse(lbl.contains(where: \.isNumber), "nyx-banner expone dígitos con ojo cerrado: \(lbl)")
        XCTAssertFalse(lbl.contains("€"), "nyx-banner expone € con ojo cerrado: \(lbl)")
        XCTAssertFalse(lbl.contains("%"), "nyx-banner expone % con ojo cerrado: \(lbl)")
        let children = banner.descendants(matching: .any)
        XCTAssertGreaterThan(children.count, 0, "nyx-banner debe exponer sus elementos internos")
        for i in 0..<children.count {
            let child = children.element(boundBy: i)
            let cLbl = child.label
            XCTAssertFalse(cLbl.contains(where: \.isNumber), "Elemento del banner expone dígitos con ojo cerrado: \(cLbl)")
            XCTAssertFalse(cLbl.contains("€"), "Elemento del banner expone € con ojo cerrado: \(cLbl)")
            XCTAssertFalse(cLbl.contains("%"), "Elemento del banner expone % con ojo cerrado: \(cLbl)")
        }
    }

    /// Ronda 1 (I-6 de la revisión A y m-8 de la B): baja hasta el final de la pestaña y comprueba que ningún control
    /// ni texto queda debajo del botón flotante de Nyx.
    private func assertNothingUnderNyxButtonAtBottom(_ context: String) {
        let nyx = app.buttons["nyx-button"]
        XCTAssertTrue(nyx.waitForExistence(timeout: 12), "Falta nyx-button en \(context)")
        for _ in 0..<30 { app.swipeUp(velocity: .fast) }
        Thread.sleep(forTimeInterval: 1.0)
        let nyxFrame = nyx.frame
        let tabBar = app.tabBars.firstMatch
        let tabTop = tabBar.exists && !tabBar.frame.isEmpty ? tabBar.frame.minY : app.windows.firstMatch.frame.maxY
        var checked = 0
        for query in [app.buttons, app.switches, app.textFields, app.staticTexts] {
            for el in query.allElementsBoundByIndex {
                guard el.exists, el.identifier != "nyx-button" else { continue }
                let f = el.frame
                guard !f.isEmpty, f.minY < tabTop - 1, f != nyxFrame else { continue }
                checked += 1
                XCTAssertFalse(f.intersects(nyxFrame.insetBy(dx: 2, dy: 2)),
                               "En \(context), «\(el.label)» (\(el.identifier)) queda debajo de nyx-button: \(f) frente a \(nyxFrame)")
            }
        }
        XCTAssertGreaterThan(checked, 0, "No se comprobó ningún elemento en \(context)")
    }

    /// Ronda 1 (I-6): al final de Ajustes y de Gasto, el botón de Nyx no tapa ningún control ni texto, también con la
    /// letra de accesibilidad más grande (AX-XXXL).
    func testElBotonNuncaTapaUnControlAlFinalDeLaLista() throws {
        for extra in [[String](), ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]] {
            launch(extra)
            let size = extra.isEmpty ? "tamaño normal" : "AX-XXXL"
            XCTAssertTrue(app.buttons["nyx-button"].waitForExistence(timeout: 20), "Falta nyx-button (\(size))")
            for tabName in ["Ajustes", "Gasto"] {
                // Al bajar del todo, la barra de pestañas se encoge en una pastilla (iOS 26): tocarla o subir la lista la despliega.
                let tab = app.tabBars.buttons[tabName]
                if !(tab.exists && tab.isHittable) {
                    let collapsed = app.tabBars.buttons.firstMatch
                    if collapsed.exists && collapsed.isHittable { collapsed.tap() }
                }
                for _ in 0..<6 where !(tab.exists && tab.isHittable) { app.swipeDown(velocity: .fast) }
                XCTAssertTrue(tab.waitForExistence(timeout: 6), "Falta la pestaña \(tabName)")
                tab.tap()
                assertNothingUnderNyxButtonAtBottom("\(tabName) (\(size))")
            }
            app.terminate()
        }
    }

    /// Ronda 1 (I-2 e I-4 de la revisión A): el aviso dentro de la app solo queda como «Te lo dije en la app» y gasta
    /// cupo cuando de verdad se enseña.
    func testElAvisoSoloCuentaCuandoSeEnsena() throws {
        launch(["-MiBancoDemoNyx", "banner", "-MiBancoMotionScale", "2"])
        XCTAssertTrue(element("nyx-banner").waitForExistence(timeout: 20), "No apareció nyx-banner")
        let probe = element("nyx-engine-probe")
        XCTAssertTrue(probe.waitForExistence(timeout: 6), "Falta la sonda del motor de Nyx")
        let deadline = Date().addingTimeInterval(8)
        var value = ""
        while Date() < deadline {
            value = (probe.value as? String) ?? ""
            if value.contains("guardadas=banner") && value.contains("interrupciones=1") { break }
            Thread.sleep(forTimeInterval: 0.2)
        }
        XCTAssertTrue(value.contains("guardadas=banner"), "El aviso enseñado no quedó como «Te lo dije en la app»: \(value)")
        XCTAssertTrue(value.contains("interrupciones=1"), "El aviso enseñado no gastó exactamente una interrupción: \(value)")
    }

    /// Ronda 1 (segunda retomada): mientras la lista se desplaza, el botón de Nyx nunca queda encima de un importe, una
    /// marca, un botón o un interruptor que se vea: va en su franja opaca (`nyx-dock`) a lo ancho de la pantalla, y lo
    /// que cae detrás de la franja no se puede tocar (no está a la vista). Inicio (columna de importes) y Ajustes
    /// («Solo lo urgente», interruptores), a tamaño normal y con AX-XXXL + Reducir movimiento + ojo cerrado.
    func testElBotonNuncaQuedaEncimaDeUnaFilaAlDesplazar() throws {
        let configs: [(String, [String])] = [
            ("tamaño normal", []),
            ("AX-XXXL, Reducir movimiento y ojo cerrado",
             ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
              "-MiBancoReduceMotion", "-MiBancoDemoPrivate"]),
        ]
        for (size, extra) in configs {
            launch(extra)
            XCTAssertTrue(app.buttons["nyx-button"].waitForExistence(timeout: 20), "Falta nyx-button (\(size))")
            // Ronda 2 (m-7): las cuatro pestañas.
            for tabName in ["Inicio", "Gasto", "Avisos", "Ajustes"] {
                let tab = app.tabBars.buttons[tabName]
                for _ in 0..<4 where !(tab.exists && tab.isHittable) { app.swipeDown(velocity: .fast) }
                XCTAssertTrue(tab.waitForExistence(timeout: 6), "Falta la pestaña \(tabName)")
                tab.tap()
                var checkedSteps = 0
                for step in 0..<4 {
                    if step > 0 { app.swipeUp(velocity: .slow) }
                    Thread.sleep(forTimeInterval: 0.6)
                    if assertNothingVisibleUnderNyxButton("\(tabName), paso \(step) (\(size))") { checkedSteps += 1 }
                }
                XCTAssertGreaterThan(checkedSteps, 0, "No se comprobó ningún paso en \(tabName) (\(size))")
            }
            app.terminate()
        }
    }

    /// true si el botón estaba a la vista y se comprobó. El botón va dentro de su franja (opaca, a lo ancho de la pantalla
    /// y encima de la barra de pestañas), así que lo que pasa por debajo del círculo queda tapado por la franja, no por el
    /// botón. (XCUITest no ve que una vista sin accesibilidad tape a otra: `isHittable` no sirve para esto; lo opaco de la
    /// franja se mira en las hojas de `motion-video`.)
    @discardableResult
    private func assertNothingVisibleUnderNyxButton(_ context: String) -> Bool {
        let nyx = app.buttons["nyx-button"]
        guard nyx.exists, nyx.isHittable else { return false }
        let nyxFrame = nyx.frame
        // Ronda 2: el sitio de la franja (su negro llega hasta abajo, detrás de la barra: el contenedor `nyx-dock` mide
        // también eso).
        // Las pestañas de detrás también guardan su sitio: vale el de la pestaña que se ve (el que lleva el círculo).
        let mine = allDockSlots().first { $0.frame.insetBy(dx: -1, dy: -1).contains(nyxFrame) }
        XCTAssertNotNil(mine, "El botón no va dentro del sitio de su franja en \(context)")
        guard let slot = mine else { return true }
        let dockFrame = slot.frame
        let window = app.windows.firstMatch.frame
        XCTAssertTrue(dockFrame.insetBy(dx: -1, dy: -1).contains(nyxFrame),
                      "En \(context) el botón (\(nyxFrame)) no va dentro de su franja (\(dockFrame))")
        XCTAssertLessThanOrEqual(dockFrame.minX, window.minX + 1, "En \(context) la franja no empieza en el borde izquierdo")
        XCTAssertGreaterThanOrEqual(dockFrame.maxX, window.maxX - 1, "En \(context) la franja no llega al borde derecho")
        // La franja va encima de la barra de pestañas (desplegada o encogida), nunca encima de ella.
        let tabBar = app.tabBars.firstMatch
        if tabBar.exists, !tabBar.frame.isEmpty {
            XCTAssertLessThanOrEqual(dockFrame.maxY, tabBar.frame.minY + 1,
                                     "En \(context) la franja (\(dockFrame)) se mete en la barra de pestañas (\(tabBar.frame))")
        }
        // El círculo deja aire dentro de la franja por arriba: lo que asoma por encima de la franja no llega al botón.
        XCTAssertGreaterThanOrEqual(nyxFrame.minY, dockFrame.minY + 4,
                                    "En \(context) el botón toca el borde de arriba de su franja")
        return true
    }

    // MARK: - Ronda 2

    /// La sonda de la franja (solo DEBUG): un punto que dice su marco y hasta dónde llega su negro
    /// («minX,minY,maxX,maxY,bandaAbajo,pintaNegro»).
    private struct DockSlot {
        let frame: CGRect
        let bandBottom: CGFloat
        let drawsBackground: Bool
    }

    private func parseSlot(_ value: String) -> DockSlot? {
        let n = value.split(separator: ";").compactMap { Double($0) }
        guard n.count == 6 else { return nil }
        return DockSlot(frame: CGRect(x: n[0], y: n[1], width: n[2] - n[0], height: n[3] - n[1]),
                        bandBottom: CGFloat(n[4]), drawsBackground: n[5] == 1)
    }

    /// Todas las franjas (cada pestaña guarda la suya); la que importa es la que lleva el círculo.
    private func allDockSlots() -> [DockSlot] {
        app.descendants(matching: .any).matching(identifier: "nyx-dock-slot").allElementsBoundByIndex
            .compactMap { $0.exists ? parseSlot(($0.value as? String) ?? "") : nil }
    }

    /// La franja de la pestaña que se ve: la que lleva el círculo si se ve; si no, la primera.
    private func visibleDockSlot() -> DockSlot? {
        let nyx = app.buttons["nyx-button"]
        let slots = allDockSlots()
        if nyx.exists, let mine = slots.first(where: { $0.frame.insetBy(dx: -1, dy: -1).contains(nyx.frame) }) {
            return mine
        }
        return slots.first
    }

    private func dockSlotFrame() -> CGRect? {
        visibleDockSlot()?.frame
    }

    /// La fila de movimiento más baja que se ve ahora en Inicio (su índice y su marco).
    private func lowestVisibleMovementRow() -> (index: Int, frame: CGRect)? {
        let rows = app.descendants(matching: .any).matching(identifier: "movementRow").allElementsBoundByIndex
        let window = app.windows.firstMatch.frame
        var best: (index: Int, frame: CGRect)?
        for (i, row) in rows.enumerated() where row.exists {
            let f = row.frame
            guard !f.isEmpty, f.maxY < window.maxY, f.minY > 0 else { continue }
            if let current = best, current.frame.minY >= f.minY { continue }
            best = (index: i, frame: f)
        }
        return best
    }

    private func movementRowFrame(_ index: Int) -> CGRect {
        app.descendants(matching: .any).matching(identifier: "movementRow").element(boundBy: index).frame
    }

    private func waitUntilTrue(_ timeout: TimeInterval, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.15)
        }
        return condition()
    }

    /// Ronda 2 (I-3): abrir y cerrar una hoja (el círculo se oculta y vuelve) no mueve la lista de Inicio ni la franja,
    /// con la lista al final (donde un cambio del hueco de abajo sí la movería). Con Reducir movimiento.
    func testLaFranjaNoMueveLaListaAlAbrirYCerrarUnaHoja() throws {
        launch(["-MiBancoReduceMotion"])
        let nyx = app.buttons["nyx-button"]
        XCTAssertTrue(nyx.waitForExistence(timeout: 20), "Falta nyx-button")
        for _ in 0..<8 { app.swipeUp() }
        for _ in 0..<4 where !(nyx.exists && nyx.isHittable) { app.swipeDown(velocity: .slow) }
        Thread.sleep(forTimeInterval: 1.0)
        guard let row = lowestVisibleMovementRow(), let slot0 = dockSlotFrame() else {
            return XCTFail("No hay filas de movimientos a la vista o falta el sitio de la franja")
        }
        nyx.tap()
        XCTAssertTrue(element("nyx-sheet-title").waitForExistence(timeout: 8), "No se abrió la hoja de Nyx")
        Thread.sleep(forTimeInterval: 1.0)
        let rowOpen = movementRowFrame(row.index)
        app.buttons["briefing-close"].tap()
        XCTAssertTrue(nyx.waitForExistence(timeout: 8), "El botón no volvió al cerrar la hoja")
        Thread.sleep(forTimeInterval: 1.0)
        let rowClosed = movementRowFrame(row.index)
        let slot1 = dockSlotFrame()
        XCTAssertEqual(rowOpen.minY, row.frame.minY, accuracy: 1, "Con la hoja abierta, la lista de Inicio se movió")
        XCTAssertEqual(rowClosed.minY, row.frame.minY, accuracy: 1, "Al cerrar la hoja, la lista de Inicio se movió")
        XCTAssertEqual(slot1?.minY ?? -1, slot0.minY, accuracy: 1, "La franja cambió de sitio")
    }

    /// Ronda 2 (I-1 e I-3): al acabar el desbloqueo (fin del fundido) la franja ya estaba en su sitio: no aparece de
    /// golpe ni empuja nada. Se mide su sitio desde que Inicio se ve hasta pasado el fundido, con Reducir movimiento.
    func testLaFranjaYaEstaEnSuSitioAlAcabarElDesbloqueo() throws {
        launch(["-MiBancoDemoLock", "-MiBancoReduceMotion"])
        XCTAssertTrue(waitUntilTrue(20) { self.dockSlotFrame() != nil }, "El sitio de la franja no aparece tras desbloquear")
        var ys: [CGFloat] = []
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline {
            if let f = dockSlotFrame() { ys.append(f.minY) }
            Thread.sleep(forTimeInterval: 0.15)
        }
        XCTAssertTrue(app.buttons["nyx-button"].waitForExistence(timeout: 6), "El botón no apareció tras desbloquear")
        XCTAssertFalse(ys.isEmpty, "No se midió el sitio de la franja")
        XCTAssertLessThanOrEqual((ys.max() ?? 0) - (ys.min() ?? 0), 1, "La franja se movió al acabar el desbloqueo: \(ys)")
    }

    /// Ronda 2 (I-2): con el banco abierto encima de Inicio, el botón de Nyx no existe para VoiceOver (ni se toca).
    func testConElBancoEncimaDeInicioNoHayBotonDeNyx() throws {
        launch(["-MiBancoDemoCardElements"])
        XCTAssertTrue(app.buttons["nyx-button"].waitForExistence(timeout: 20), "Falta nyx-button en Inicio")
        let carousel = app.descendants(matching: .any).matching(NSPredicate(format: "label ENDSWITH %@", " de 4")).firstMatch
        XCTAssertTrue(carousel.waitForExistence(timeout: 20), "Falta el carrusel")
        carousel.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).press(forDuration: 1.6)
        XCTAssertTrue(app.staticTexts["Tus tarjetas"].waitForExistence(timeout: 10), "No se abrió el abanico")
        let card = app.buttons["wallet-card-rev"]
        XCTAssertTrue(waitUntilTrue(10) { card.exists && card.isHittable }, "La tarjeta de Revolut no se puede tocar")
        card.tap()
        let back = app.buttons["bank-over-home-back"]
        XCTAssertTrue(back.waitForExistence(timeout: 10), "El banco no se abrió encima de Inicio")
        Thread.sleep(forTimeInterval: 1.0)
        XCTAssertFalse(app.buttons["nyx-button"].exists, "Con el banco encima de Inicio, VoiceOver llega al botón de Nyx")
        back.tap()
        XCTAssertTrue(app.buttons["nyx-button"].waitForExistence(timeout: 10), "El botón no volvió al cerrar el banco")
    }

    /// Ronda 2 (m-2): con la barra de pestañas encogida, el negro de la franja llega hasta abajo del todo: entre la
    /// franja y la barra no asoma ninguna fila. Ajustes con la letra más grande.
    func testConLaBarraEncogidaLaFranjaLlegaHastaAbajo() throws {
        launch(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        XCTAssertTrue(app.buttons["nyx-button"].waitForExistence(timeout: 20), "Falta nyx-button")
        app.tabBars.buttons["Ajustes"].tap()
        for _ in 0..<5 { app.swipeUp() }
        Thread.sleep(forTimeInterval: 1.0)
        let collapsed = !app.tabBars.buttons["Inicio"].exists
            || ((app.tabBars.buttons["Ajustes"].value as? String) ?? "").contains("Collapsed")
        guard let slot = visibleDockSlot() else { return XCTFail("Falta la franja del botón en Ajustes") }
        XCTAssertTrue(slot.drawsBackground, "En Ajustes la franja no pinta su negro")
        let window = app.windows.firstMatch.frame
        XCTAssertGreaterThanOrEqual(slot.bandBottom, window.maxY - 1,
                                    "El negro de la franja (hasta \(slot.bandBottom)) no llega abajo del todo (\(window)); barra encogida: \(collapsed)")
        XCTAssertTrue(collapsed, "La barra no llegó a encogerse: la prueba no miró el caso")
    }
}
