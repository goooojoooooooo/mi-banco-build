import XCTest

/// Fluidez pro: pruebas de recorridos y sondas estructurales para los puntos 1, 2, 4, 7 y 8 del encargo.
/// Va en serie en la fase de tirones (ver `ui-tests.yml`) para que ningún otro simulador contamine los huecos.
final class FluidezProTests: XCTestCase {
    var app: XCUIApplication!
    static let worstGapCap = 170
    static let mainPerBuildCap = 8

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

    private func launch(_ extra: [String] = []) {
        app = XCUIApplication()
        app.launchArguments = ["-MiBancoDemo", "-MiBancoDemoBigLedger", "-MiBancoDemoPerfJourneys",
                               "-MiBancoDemoFluidezProbe"] + extra
            + ["-AppleLanguages", "(es)", "-AppleLocale", "es_ES"]
        app.launch()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for name in ["Permitir", "Allow"] {
            let b = springboard.alerts.buttons[name]
            if b.waitForExistence(timeout: 2) { b.tap(); break }
        }
        let layer = element("launch-layer")
        XCTAssertTrue(waitUntil(60) { !layer.exists }, "El arranque no terminó")
    }

    private func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func waitUntil(_ timeout: TimeInterval, _ condition: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.25)
        }
        return condition()
    }

    private var journeys: XCUIElement { element("perf-journeys") }

    private func journeyCount() -> Int {
        let text = (journeys.value as? String) ?? ""
        guard text.hasPrefix("n=") else { return -1 }
        return Int(text.dropFirst(2).prefix { $0.isNumber }) ?? -1
    }

    private func journey(_ number: Int) -> [String: String] {
        let text = (journeys.value as? String) ?? ""
        let parts = text.components(separatedBy: " | ")
        guard let entry = parts.first(where: { $0.hasPrefix("\(number):") }) else { return [:] }
        var out: [String: String] = [:]
        for pair in entry.dropFirst("\(number):".count).split(separator: ",") {
            let kv = pair.split(separator: "=", maxSplits: 1)
            if kv.count == 2 { out[String(kv[0])] = String(kv[1]) }
        }
        return out
    }

    private func fluidez() -> [String: Int] {
        let text = (element("perf-fluidez").value as? String) ?? ""
        var out: [String: Int] = [:]
        for pair in text.split(separator: ";") {
            let kv = pair.split(separator: "=", maxSplits: 1)
            if kv.count == 2, let v = Int(kv[1]) { out[String(kv[0])] = v }
        }
        return out
    }

    @discardableResult
    private func measure(_ name: String, _ action: () -> Void) -> [String: String] {
        XCTAssertTrue(waitUntil(10) { self.journeys.exists && self.journeyCount() >= 0 }, "Falta la sonda de recorridos")
        let before = journeyCount()
        action()
        XCTAssertTrue(waitUntil(20) { self.journeyCount() > before }, "«\(name)»: la ventana de medida no se cerró")
        let p = journey(before + 1)
        let summary = p.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
        print("FLUIDEZPRO \(name): \(summary)")
        return p
    }

    private func int(_ p: [String: String], _ key: String) -> Int { Int(p[key] ?? "") ?? -1 }

    private func assertSmooth(_ name: String, _ p: [String: String], builds: Int = 0) {
        let summary = p.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
        XCTAssertTrue((0...Self.worstGapCap).contains(int(p, "peorHuecoMs")),
                      "«\(name)»: peor hueco (tope \(Self.worstGapCap) ms): \(summary)")
        XCTAssertEqual(int(p, "reconstrucciones"), builds, "«\(name)»: reconstrucciones: \(summary)")
        XCTAssertTrue((0...Self.mainPerBuildCap).contains(int(p, "principalMaxMs")),
                      "«\(name)»: hilo principal (tope \(Self.mainPerBuildCap) ms): \(summary)")
    }

    private func tapFanCard(_ id: String) {
        let card = app.buttons["wallet-card-\(id)"]
        XCTAssertTrue(waitUntil(20) { card.exists && card.isHittable }, "Falta tarjeta \(id) en el abanico")
        card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0)).withOffset(CGVector(dx: 0, dy: 20)).tap()
    }

    private func openFan() {
        let todo = app.buttons.matching(NSPredicate(format: "label == %@", "Todo")).firstMatch
        XCTAssertTrue(todo.waitForExistence(timeout: 20), "Falta el segmento «Todo»")
        todo.tap()
        XCTAssertTrue(app.staticTexts["Tus tarjetas"].waitForExistence(timeout: 20), "No se abrió el abanico")
    }

    private func closeBankOverHome() {
        let back = app.buttons["bank-over-home-back"]
        XCTAssertTrue(back.waitForExistence(timeout: 10), "Falta el botón «Inicio» para volver del banco")
        back.tap()
        XCTAssertTrue(app.staticTexts["Tu dinero"].waitForExistence(timeout: 15), "No volvió a Inicio")
    }

    private func scrollTo(_ el: XCUIElement, maxSwipes: Int = 8) {
        for _ in 0..<maxSwipes where !(el.exists && el.isHittable) {
            app.swipeUp()
        }
    }

    /// Cambia de pestaña aunque en iOS 26 (Liquid Glass) la barra se haya encogido a una píldora colapsada tras deslizar.
    private func tapTab(_ name: String) {
        let button = app.tabBars.buttons[name]
        if !(button.exists && button.isHittable) {
            let collapsed = app.tabBars.buttons.firstMatch
            if collapsed.waitForExistence(timeout: 5) {
                collapsed.tap()
                Thread.sleep(forTimeInterval: 0.4)
            }
        }
        XCTAssertTrue(button.waitForExistence(timeout: 10), "Falta la pestaña «\(name)»")
        button.tap()
    }

    // MARK: Punto 1 · Capa del banco siempre montada

    /// Abrir Revolut, volver, abrir Revolut una segunda vez y luego imagin: la pila de navegación se monta UNA sola vez
    /// (nunca se destruye ni recrea), la segunda apertura y el cambio de banco van sin tirones y el estado se reinicia.
    func testBancoSegundaVezYOtroBancoReutilizanLaPilaYSinTirones() throws {
        launch(["-MiBancoDemoCardMoment", "fan"])
        XCTAssertTrue(app.staticTexts["Tu dinero"].waitForExistence(timeout: 30), "Inicio no aparece")

        // 1.ª apertura: Revolut
        openFan()
        tapFanCard("rev")
        XCTAssertTrue(element("bank-header-balance").waitForExistence(timeout: 20), "No abrió Revolut la 1.ª vez")
        closeBankOverHome()

        // 2.ª apertura: Revolut otra vez
        openFan()
        let second = measure("banco, segunda vez") { self.tapFanCard("rev") }
        XCTAssertTrue(element("bank-header-balance").waitForExistence(timeout: 20), "No abrió Revolut la 2.ª vez")
        closeBankOverHome()

        // 3.ª apertura: otro banco (imagin)
        openFan()
        let other = measure("banco, otro banco") { self.tapFanCard("ima") }
        let header = element("bank-header-balance")
        XCTAssertTrue(header.waitForExistence(timeout: 20), "No abrió imagin")
        XCTAssertTrue(header.label.localizedCaseInsensitiveContains("imagin"),
                      "Al cambiar a otro banco no se reinició la cabecera: «\(header.label)»")

        let probe = fluidez()
        print("FLUIDEZPRO punto1 sonda=\(probe)")
        XCTAssertEqual(probe["pilaBanco"], 1,
                       "La NavigationStack del banco sobre Inicio debe montarse una sola vez y reutilizarse: \(probe)")
        assertSmooth("banco, segunda vez", second)
        assertSmooth("banco, otro banco", other)
    }

    // MARK: Punto 2 · Pestañas ocultas no se reevalúan y se actualizan al volver

    /// Visitar Gasto, Avisos y Ajustes (TabView los deja vivos) y volver a Inicio para editar un pago:
    /// 0 cuerpos de pestañas ocultas durante la publicación; al volver a Gasto el cambio es visible en el acto.
    func testPestanasOcultasNoSeReevaluanAlEditarYSeActualizanAlVolver() throws {
        launch()
        XCTAssertTrue(app.staticTexts["Tu dinero"].waitForExistence(timeout: 30), "Inicio no aparece")

        // Visitar las 3 pestañas para que TabView las mantenga vivas.
        tapTab("Gasto")
        XCTAssertTrue(element("gasto.total").waitForExistence(timeout: 15), "No abrió Gasto")
        app.swipeUp()
        var beforeGastoRows: [String: String] = [:]
        for cat in ["supermercado", "comerFuera"] {
            let catRow = element("gasto.fila.\(cat)")
            if catRow.waitForExistence(timeout: 3) { beforeGastoRows[cat] = catRow.label }
        }
        tapTab("Avisos")
        XCTAssertTrue(app.navigationBars["Avisos"].waitForExistence(timeout: 15), "No abrió Avisos")
        tapTab("Ajustes")
        XCTAssertTrue(app.navigationBars["Ajustes"].waitForExistence(timeout: 15), "No abrió Ajustes")
        tapTab("Inicio")
        XCTAssertTrue(app.staticTexts["Tu dinero"].waitForExistence(timeout: 15), "No volvió a Inicio")

        // Dar un respiro para asentar el cambio de pestaña y tomar la línea base de ocultas.
        Thread.sleep(forTimeInterval: 1.0)
        let before = fluidez()

        // Editar categoría de un pago en Inicio (publica cambio adelantado + instantánea entera).
        let row = app.buttons.matching(identifier: "movementRow").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "Falta una fila en Inicio")
        row.tap()
        let chip = app.buttons["category-chip"]
        XCTAssertTrue(chip.waitForExistence(timeout: 10), "Falta la ficha de categoría")
        let group = element("detail-group-0")
        XCTAssertTrue(waitUntil(15) { ((group.value as? String) ?? "").hasPrefix("seVe=1") }, "El grupo no se vio")
        let raw = chip.label.contains("Comer fuera") ? "supermercado" : "comerFuera"
        chip.tap()
        let tile = app.buttons["category-tile-\(raw)"]
        XCTAssertTrue(tile.waitForExistence(timeout: 5), "No se desplegó la rejilla")
        _ = measure("editar categoria con pestanas ocultas") { tile.tap() }
        // Cerrar detalle (la hoja va por delante del aviso sin leer de Inicio, que también tiene botón «Cerrar»).
        let closeDetail = app.buttons["Cerrar"].firstMatch
        if closeDetail.exists { closeDetail.tap() }

        let after = fluidez()
        let dGasto = (after["ocultaGasto"] ?? 0) - (before["ocultaGasto"] ?? 0)
        let dAvisos = (after["ocultaAvisos"] ?? 0) - (before["ocultaAvisos"] ?? 0)
        let dAjustes = (after["ocultaAjustes"] ?? 0) - (before["ocultaAjustes"] ?? 0)
        print("FLUIDEZPRO punto2 deltas gasto=\(dGasto) avisos=\(dAvisos) ajustes=\(dAjustes)")
        XCTAssertEqual(dGasto, 0, "Gasto oculto se reevaluó \(dGasto) veces al editar en Inicio")
        XCTAssertEqual(dAvisos, 0, "Avisos oculto se reevaluó \(dAvisos) veces al editar en Inicio")
        XCTAssertEqual(dAjustes, 0, "Ajustes oculto se reevaluó \(dAjustes) veces al editar en Inicio")

        // Comprobación funcional 1 (Gasto): al volver a Gasto el cambio de categoría es visible de inmediato.
        tapTab("Gasto")
        XCTAssertTrue(app.navigationBars["Gasto"].waitForExistence(timeout: 10), "Gasto no cargó al volver")
        if let oldLabel = beforeGastoRows[raw] {
            let updatedRow = element("gasto.fila.\(raw)")
            XCTAssertTrue(updatedRow.waitForExistence(timeout: 5), "Falta la fila \(raw) al volver a Gasto")
            XCTAssertNotEqual(updatedRow.label, oldLabel,
                              "Al volver a Gasto la fila \(raw) siguió con el importe viejo: \(oldLabel)")
        }

        // Recorrido de presupuesto (I-6): entrar en Presupuestos y fijar un límite de 1 € en la categoría editada arriba
        // (garantizado superado). Ni Avisos ni Ajustes (ocultos) ni la raíz de Gasto (tapada) deben reevaluarse.
        let budgetsLink = element("gasto.presupuestos")
        scrollTo(budgetsLink, maxSwipes: 6)
        XCTAssertTrue(budgetsLink.waitForExistence(timeout: 8) && budgetsLink.isHittable, "Falta «Presupuestos» en Gasto")
        budgetsLink.tap()
        let budgetField = app.textFields["presupuestos.cat.\(raw)"]
        let expectedCategory = raw == "supermercado" ? "Supermercado" : "Comer fuera"
        let monthField = app.textFields["presupuestos.mes"]
        scrollTo(budgetField, maxSwipes: 4)
        XCTAssertTrue(budgetField.waitForExistence(timeout: 10) && monthField.exists, "No se abrió Presupuestos")
        // El campo alinea a la derecha (AmountField): tocar el borde derecho borra el límite previo («450,00 €» / «200,00 €»).
        budgetField.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.5)).tap()
        budgetField.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 16) + "1")
        XCTAssertTrue(waitUntil(5) { monthField.isHittable }, "El campo del presupuesto del mes no se puede tocar")
        Thread.sleep(forTimeInterval: 0.5)
        let beforeBudget = fluidez()
        _ = measure("guardar presupuesto con pestanas ocultas") { monthField.tap() }
        XCTAssertTrue(waitUntil(10) { ((budgetField.value as? String) ?? "").hasPrefix("1,00") },
                      "El presupuesto no se guardó como 1,00 €: \(String(describing: budgetField.value))")
        let afterBudget = fluidez()
        let bGasto = (afterBudget["ocultaGasto"] ?? 0) - (beforeBudget["ocultaGasto"] ?? 0)
        let bAvisos = (afterBudget["ocultaAvisos"] ?? 0) - (beforeBudget["ocultaAvisos"] ?? 0)
        let bAjustes = (afterBudget["ocultaAjustes"] ?? 0) - (beforeBudget["ocultaAjustes"] ?? 0)
        print("FLUIDEZPRO punto2 presupuesto deltas gasto=\(bGasto) avisos=\(bAvisos) ajustes=\(bAjustes)")
        XCTAssertEqual(bGasto, 0, "Gasto tapado por Presupuestos se reevaluó \(bGasto) veces al guardar presupuesto")
        XCTAssertEqual(bAvisos, 0, "Avisos oculto se reevaluó \(bAvisos) veces al guardar presupuesto")
        XCTAssertEqual(bAjustes, 0, "Ajustes oculto se reevaluó \(bAjustes) veces al guardar presupuesto")

        // Comprobación funcional 2 (Avisos): al volver a Avisos el aviso del presupuesto recién guardado ya está a la vista.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        tapTab("Avisos")
        XCTAssertTrue(app.navigationBars["Avisos"].waitForExistence(timeout: 10), "Avisos no cargó al volver")
        let budgetAlert = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS[c] %@", expectedCategory))
            .firstMatch
        XCTAssertTrue(budgetAlert.waitForExistence(timeout: 8),
                      "Al volver a Avisos no aparece el aviso del presupuesto de \(expectedCategory)")

        // Comprobación funcional 3 (Ajustes): cerrar el ojo en Inicio y volver a Ajustes refleja el estado vivo de inmediato.
        tapTab("Inicio")
        let eye = app.buttons["Ocultar importes"]
        XCTAssertTrue(eye.waitForExistence(timeout: 8), "Falta el ojo en Inicio")
        eye.tap()
        tapTab("Ajustes")
        XCTAssertTrue(app.navigationBars["Ajustes"].waitForExistence(timeout: 10), "Ajustes no cargó al volver")
        let privacySwitch = app.switches["settings-private-mode"]
        scrollTo(privacySwitch, maxSwipes: 6)
        XCTAssertTrue(privacySwitch.waitForExistence(timeout: 8), "Falta «Modo privado» en Ajustes")
        XCTAssertEqual((privacySwitch.value as? String), "1", "Al volver a Ajustes «Modo privado» no refleja el cambio hecho en Inicio")
    }

    // MARK: Punto 4 · TimelineView de cada minuto acotado

    /// Con `-MiBancoDemoFastMinuteTick` (el reloj por minuto avanza cada 2 s), abrir un banco y esperar 5 s:
    /// solo se reevalúa la línea de estado (`bancoEstado`), nunca el cuerpo entero de `BankLinkView` (`bancoCuerpos`).
    func testRelojMinutoSoloReevaluaLaLineaDeEstadoDelBanco() throws {
        launch(["-MiBancoDemoScreen", "ajustes", "-MiBancoDemoBanks", "-MiBancoDemoFastMinuteTick"])
        let row = app.buttons["settings-bank-rev"]
        XCTAssertTrue(row.waitForExistence(timeout: 20), "Falta la fila de Revolut en Ajustes")
        row.tap()
        XCTAssertTrue(element("bank-movements-title").waitForExistence(timeout: 15), "No abrió la pantalla del banco")

        Thread.sleep(forTimeInterval: 1.0)
        let before = fluidez()
        Thread.sleep(forTimeInterval: 5.0)
        let after = fluidez()
        let dBody = (after["bancoCuerpos"] ?? 0) - (before["bancoCuerpos"] ?? 0)
        let dStatus = (after["bancoEstado"] ?? 0) - (before["bancoEstado"] ?? 0)
        print("FLUIDEZPRO punto4 tick cuerpo=\(dBody) estado=\(dStatus)")
        XCTAssertGreaterThanOrEqual(dStatus, 1, "El reloj de la línea de estado no avanzó en 5 s: \(after)")
        XCTAssertEqual(dBody, 0, "Un tick de minuto reevaluó el cuerpo entero de BankLinkView (\(dBody) veces)")
    }

    // MARK: Punto 7 · Próximos cobros y Mover dinero sin cálculo en body ni onAppear

    /// Abrir «Próximos cobros» y «Mover dinero»: bajo el tope de 170 ms y sin llamadas síncronas en `body` / `onAppear`.
    func testProximosCobrosYMoverDineroSeAbrenSinTironesYFueraDeBody() throws {
        launch()
        XCTAssertTrue(app.staticTexts["Tu dinero"].waitForExistence(timeout: 30), "Inicio no aparece")

        // Mover dinero desde Inicio
        let move = app.buttons["Mover dinero"]
        XCTAssertTrue(move.waitForExistence(timeout: 15), "Falta el botón «Mover dinero»")
        let moveMeasure = measure("mover dinero") { move.tap() }
        XCTAssertTrue(app.navigationBars["Mover dinero"].waitForExistence(timeout: 10), "No se abrió «Mover dinero»")
        app.navigationBars["Mover dinero"].buttons["Cerrar"].tap()

        // Próximos cobros desde Gasto
        tapTab("Gasto")
        XCTAssertTrue(element("gasto.total").waitForExistence(timeout: 15), "No se abrió Gasto")
        let upcomingLink = element("gasto.proximos")
        scrollTo(upcomingLink)
        XCTAssertTrue(upcomingLink.waitForExistence(timeout: 10) && upcomingLink.isHittable, "Falta «Próximos cobros»")
        let upcomingMeasure = measure("proximos cobros") { upcomingLink.tap() }
        XCTAssertTrue(element("upcoming-calendar-scroll").waitForExistence(timeout: 15), "No se abrió «Próximos cobros»")

        let probe = fluidez()
        print("FLUIDEZPRO punto7 sonda=\(probe)")
        XCTAssertEqual(probe["calendarioBody"], 0, "UpcomingCalendarView todavía calculó el calendario en body: \(probe)")
        XCTAssertEqual(probe["moverOnAppear"], 0, "MoveMoneySheet todavía calculó el calendario en onAppear: \(probe)")
        assertSmooth("proximos cobros", upcomingMeasure)
        assertSmooth("mover dinero", moveMeasure)
    }

    // MARK: Punto 8 · Interruptor «Medir fluidez» en Ajustes (Release)

    /// En Ajustes › Diagnóstico: «Medir fluidez» arranca apagado (0 enlace de fotogramas); al encenderlo mide recorridos
    /// con nombres fijos y cifras sin datos personales; al apagarlo detiene el enlace; al relanzar vuelve a estar apagado.
    func testMedirFluidezApagadoSinCosteYEncendidoMuestraRecorridosSinDatosPersonales() throws {
        launch(["-MiBancoDemoScreen", "ajustes"])
        XCTAssertTrue(app.navigationBars["Ajustes"].waitForExistence(timeout: 20), "No abrió Ajustes")
        let toggle = app.switches["settings-fluidity-toggle"]
        scrollTo(toggle, maxSwipes: 12)
        XCTAssertTrue(toggle.waitForExistence(timeout: 8), "Falta el interruptor «Medir fluidez» en Ajustes")
        XCTAssertEqual((toggle.value as? String), "0", "«Medir fluidez» debe empezar apagado por defecto")
        XCTAssertEqual(fluidez()["fluidezEnlace"], 0, "Con el interruptor apagado no puede haber ningún CADisplayLink activo")

        // Encender y recorrer Gasto + Inicio
        toggle.tap()
        XCTAssertTrue(waitUntil(5) { (toggle.value as? String) == "1" }, "No se encendió «Medir fluidez»")
        XCTAssertTrue(waitUntil(5) { self.fluidez()["fluidezEnlace"] == 1 }, "Al encender debe arrancar el medidor")

        tapTab("Gasto")
        XCTAssertTrue(element("gasto.total").waitForExistence(timeout: 10), "No abrió Gasto")
        Thread.sleep(forTimeInterval: 2.0)
        tapTab("Ajustes")
        XCTAssertTrue(app.navigationBars["Ajustes"].waitForExistence(timeout: 10), "No volvió a Ajustes")

        let panel = element("settings-fluidity-panel")
        scrollTo(panel, maxSwipes: 12)
        XCTAssertTrue(panel.waitForExistence(timeout: 8), "Falta el panel de lecturas de fluidez")
        let text = panel.label + " " + ((panel.value as? String) ?? "")
        XCTAssertTrue(text.contains("Gasto"), "El panel no muestra el recorrido medido («Gasto»): \(text)")
        XCTAssertTrue(text.contains("ms"), "El panel no muestra cifras en ms: \(text)")
        XCTAssertFalse(text.contains("€"), "El panel de fluidez nunca puede mostrar importes: \(text)")
        XCTAssertFalse(text.localizedCaseInsensitiveContains("Mercadona"),
                       "El panel de fluidez nunca puede mostrar comercios: \(text)")

        // Apagar: el enlace de fotogramas se detiene en el acto
        scrollTo(toggle, maxSwipes: 6)
        toggle.tap()
        XCTAssertTrue(waitUntil(5) { self.fluidez()["fluidezEnlace"] == 0 }, "Al apagar debe detener el CADisplayLink")

        // Relanzar en frío: arranca apagado de nuevo (nunca persistido)
        app.terminate()
        launch(["-MiBancoDemoScreen", "ajustes"])
        XCTAssertTrue(app.navigationBars["Ajustes"].waitForExistence(timeout: 20), "No reabrió Ajustes")
        let toggleAfter = app.switches["settings-fluidity-toggle"]
        scrollTo(toggleAfter, maxSwipes: 12)
        XCTAssertTrue(toggleAfter.waitForExistence(timeout: 8), "Falta el interruptor tras relanzar")
        XCTAssertEqual((toggleAfter.value as? String), "0", "«Medir fluidez» debe volver a estar apagado tras arranque en frío")
        XCTAssertEqual(fluidez()["fluidezEnlace"], 0, "Tras arranque en frío no puede haber CADisplayLink activo")
    }
}
