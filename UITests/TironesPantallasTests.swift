import XCTest

/// Tirones 2: los tirones que quedaban fuera del arranque de Inicio, con el libro grande (1.500+ movimientos en 8 meses)
/// y la misma sonda de DEBUG que `TironesHomeTests`. Cada toque o arrastre de la prueba abre una ventana de medida de
/// 2,5 s (`-MiBancoDemoPerfJourneys`): el peor hueco entre fotogramas, cuántas veces se rehace la instantánea y cuánto
/// ocupa el hilo principal. Mismo tope que Inicio: 170 ms. Las cifras del simulador no son las del iPhone (y esta
/// compilación es de depuración, más lenta); van en el registro de CI (`TIRONES2 …`), pase o no la prueba.
/// Va en serie, sin otro simulador al lado (ver `ui-tests.yml`): con dos simuladores a la vez, los huecos son del Mac.
final class TironesPantallasTests: XCTestCase {
    var app: XCUIApplication!

    /// El mismo tope que el peor hueco de Inicio (`TironesHomeTests`).
    static let worstGapCap = 170
    /// El mismo tope que el hilo principal por reconstrucción en Inicio.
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

    // MARK: Ayudas

    private func launch(_ extra: [String]) {
        app = XCUIApplication()
        app.launchArguments = ["-MiBancoDemo", "-MiBancoDemoBigLedger", "-MiBancoDemoPerfJourneys"] + extra
            + ["-AppleLanguages", "(es)", "-AppleLocale", "es_ES"]
        app.launch()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for name in ["Permitir", "Allow"] {
            let b = springboard.alerts.buttons[name]
            if b.waitForExistence(timeout: 2) { b.tap(); break }
        }
        // La capa del arranque se salta con un toque: se espera a que se vaya sola, sin tocar.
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
            Thread.sleep(forTimeInterval: 0.5)
        }
        return condition()
    }

    private var journeys: XCUIElement { element("perf-journeys") }

    /// «n=2 | 1:peorHuecoMs=…,… | 2:…» → número de recorridos cerrados.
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

    /// Un toque o un arrastre: espera a que se cierre su ventana de medida y devuelve sus cifras (también al registro).
    @discardableResult
    private func measure(_ name: String, _ action: () -> Void) -> [String: String] {
        XCTAssertTrue(waitUntil(10) { self.journeys.exists && self.journeyCount() >= 0 }, "Falta la sonda de recorridos")
        let before = journeyCount()
        action()
        XCTAssertTrue(waitUntil(20) { self.journeyCount() > before }, "«\(name)»: la ventana de medida no se cerró")
        let p = journey(before + 1)
        let summary = p.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
        print("TIRONES2 \(name): \(summary)")
        let attachment = XCTAttachment(string: "\(name): \(summary)")
        attachment.name = "Tirones 2 · \(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
        return p
    }

    private func int(_ p: [String: String], _ key: String) -> Int { Int(p[key] ?? "") ?? -1 }

    /// Peor hueco dentro del tope y, si se dice, exactamente esas reconstrucciones (y ninguna larga en el hilo principal).
    private func assertSmooth(_ name: String, _ p: [String: String], builds: Int = 0) {
        let summary = p.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
        XCTAssertTrue((0...Self.worstGapCap).contains(int(p, "peorHuecoMs")),
                      "«\(name)»: peor hueco entre fotogramas (tope \(Self.worstGapCap) ms): \(summary)")
        XCTAssertEqual(int(p, "reconstrucciones"), builds, "«\(name)»: instantáneas rehechas: \(summary)")
        XCTAssertTrue((0...Self.mainPerBuildCap).contains(int(p, "principalMaxMs")),
                      "«\(name)»: hilo principal por reconstrucción (tope \(Self.mainPerBuildCap) ms): \(summary)")
    }

    /// Arrastra la pantalla en vertical, sin inercia de más (fracciones del alto de la pantalla).
    private func drag(from: CGFloat, to: CGFloat) {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: from))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: to))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: 900, thenHoldForDuration: 0.1)
    }

    // MARK: 1. Ajustes › «Avisos al instante»

    /// Abrir «Avisos al instante» desde Ajustes (233 ms en el vídeo del dueño antes de que empezara el empuje).
    func testAvisosAlInstanteSeAbreSinTirones() throws {
        launch(["-MiBancoDemoScreen", "ajustes"])
        XCTAssertTrue(app.navigationBars["Ajustes"].waitForExistence(timeout: 20), "Ajustes no apareció")
        let link = app.buttons["settings-alerts-guide"]
        XCTAssertTrue(link.waitForExistence(timeout: 10) && link.isHittable, "Falta «Avisos al instante»")
        let p = measure("avisos") { link.tap() }
        XCTAssertTrue(app.buttons["guide-track-revolut"].waitForExistence(timeout: 10), "No se abrió la lista de guías")
        assertSmooth("avisos", p)
    }

    // MARK: 2. La pantalla del banco

    /// Abrir un banco desde el abanico de Inicio (la tarjeta vuela a la cabecera) y subir y deslizar su lista.
    func testPantallaDelBancoSinTirones() throws {
        launch(["-MiBancoDemoCardMoment", "fan"])
        XCTAssertTrue(app.staticTexts["Tu dinero"].waitForExistence(timeout: 30), "Inicio no aparece")
        let todo = app.buttons.matching(NSPredicate(format: "label == %@", "Todo")).firstMatch
        XCTAssertTrue(todo.waitForExistence(timeout: 20), "Falta el segmento «Todo»")
        let fan = measure("abanico") { todo.tap() }
        XCTAssertTrue(app.staticTexts["Tus tarjetas"].waitForExistence(timeout: 20), "No se abrió el abanico")
        let card = app.buttons["wallet-card-rev"]
        XCTAssertTrue(waitUntil(20) { card.exists && card.isHittable }, "La tarjeta de Revolut no se puede tocar")
        // Su franja visible es la de arriba: se toca a 20 pt del borde, sobre su nombre.
        let open = measure("banco") {
            card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0)).withOffset(CGVector(dx: 0, dy: 20)).tap()
        }
        let header = element("bank-header-balance")
        XCTAssertTrue(waitUntil(20) { header.exists && header.isHittable }, "No se abrió la pantalla del banco")
        let rows = app.buttons.matching(identifier: "movementRow")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 10), "La hoja del banco no enseña movimientos")
        let dock = measure("banco, subir la hoja") { drag(from: 0.72, to: 0.18) }
        XCTAssertTrue(element("bank-mini-title").waitForExistence(timeout: 8), "La hoja no se acopló")
        let list = measure("banco, deslizar la lista") { app.swipeUp() }
        assertSmooth("abanico", fan)
        assertSmooth("banco", open)
        assertSmooth("banco, subir la hoja", dock)
        assertSmooth("banco, deslizar la lista", list)
    }

    // MARK: 3. Gasto con listas largas

    /// Abrir Gasto, deslizarlo, abrir una categoría con cientos de pagos y deslizar su lista.
    func testGastoConListasLargasSinTirones() throws {
        launch([])
        XCTAssertTrue(app.staticTexts["Tu dinero"].waitForExistence(timeout: 30), "Inicio no aparece")
        let tab = app.tabBars.buttons["Gasto"]
        XCTAssertTrue(tab.waitForExistence(timeout: 10))
        let open = measure("gasto") { tab.tap() }
        XCTAssertTrue(element("gasto.total").waitForExistence(timeout: 10), "La pestaña Gasto no se abrió")
        let scroll = measure("gasto, deslizar") { app.swipeUp() }
        let row = element("gasto.fila.comerFuera")
        XCTAssertTrue(waitUntil(10) { row.exists && row.isHittable }, "No se ve la fila de Comer fuera")
        let category = measure("categoría") { row.tap() }
        XCTAssertTrue(element("categoria.total").waitForExistence(timeout: 10), "No se abrió la categoría")
        let list = measure("categoría, deslizar") { app.swipeUp() }
        let more = measure("categoría, deslizar otra vez") { app.swipeUp() }
        assertSmooth("gasto", open)
        assertSmooth("gasto, deslizar", scroll)
        assertSmooth("categoría", category)
        assertSmooth("categoría, deslizar", list)
        assertSmooth("categoría, deslizar otra vez", more)
    }

    // MARK: 4. Cambios del dueño

    /// Cambiar la categoría de un pago y marcarlo como traspaso entre tus cuentas: el cambio se ve en el acto, la
    /// instantánea se rehace UNA vez y no en el hilo principal.
    func testCambiosDelDuenoSinTirones() throws {
        launch([])
        XCTAssertTrue(app.staticTexts["Tu dinero"].waitForExistence(timeout: 30), "Inicio no aparece")
        let row = app.buttons.matching(identifier: "movementRow").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        let sheet = measure("hoja del movimiento") { row.tap() }
        let chip = app.buttons["category-chip"]
        XCTAssertTrue(chip.waitForExistence(timeout: 10), "La hoja no tiene la fila de categoría")
        // Tocar la categoría que ya tiene no cambia nada: se elige otra.
        let (raw, name) = chip.label.contains("Comer fuera") ? ("supermercado", "Supermercado") : ("comerFuera", "Comer fuera")
        measure("rejilla de categorías") { chip.tap() }
        let tile = app.buttons["category-tile-\(raw)"]
        XCTAssertTrue(tile.waitForExistence(timeout: 5), "No se desplegó la rejilla")
        let chosen = measure("categoría elegida") { tile.tap() }
        XCTAssertEqual(chip.label, "Categoría: \(name)", "La categoría elegida no se ve")
        let transfer = element("own-transfer-toggle")
        if !(transfer.exists && transfer.isHittable) { measure("hoja, deslizar") { drag(from: 0.75, to: 0.45) } }
        XCTAssertTrue(transfer.waitForExistence(timeout: 5) && transfer.isHittable, "Falta «Traspaso entre tus cuentas»")
        let marked = measure("marcado como traspaso") { transfer.tap() }
        XCTAssertFalse(chip.exists, "Marcado como traspaso, la categoría sigue en la hoja")
        print("TIRONES2 referencia hoja=\(sheet["peorHuecoMs"] ?? "-")")
        assertSmooth("categoría elegida", chosen, builds: 1)
        assertSmooth("marcado como traspaso", marked, builds: 1)
        // Lo que se adelantó en el acto es lo mismo que trae la instantánea entera al llegar.
        XCTAssertEqual(chosen["parche"], "igual", "«categoría elegida»: lo adelantado no coincide con la instantánea entera")
        XCTAssertEqual(marked["parche"], "igual", "«marcado como traspaso»: lo adelantado no coincide con la instantánea entera")
    }

    /// Guardar un presupuesto (se guarda al pasar al campo siguiente): su estado cambia en el acto y la instantánea se
    /// rehace UNA vez, no en el hilo principal.
    func testPresupuestoSinTirones() throws {
        launch([])
        XCTAssertTrue(app.staticTexts["Tu dinero"].waitForExistence(timeout: 30), "Inicio no aparece")
        app.tabBars.buttons["Gasto"].tap()
        let link = element("gasto.presupuestos")
        XCTAssertTrue(link.waitForExistence(timeout: 10), "Falta Presupuestos en Gasto")
        for _ in 0..<5 where !link.isHittable { app.swipeUp() }
        link.tap()
        let field = app.textFields["presupuestos.cat.supermercado"]
        let month = app.textFields["presupuestos.mes"]
        XCTAssertTrue(field.waitForExistence(timeout: 10) && month.exists, "No se ve Presupuestos")
        // Referencia (sin tope): el primer foco de un campo de texto saca el teclado por primera vez.
        let focus = measure("presupuesto, tocar el campo") { field.tap() }
        print("TIRONES2 referencia primer foco=\(focus["peorHuecoMs"] ?? "-")")
        field.typeText("100")
        XCTAssertTrue(waitUntil(5) { month.isHittable }, "El presupuesto del mes no se puede tocar")
        let saved = measure("presupuesto guardado") { month.tap() }
        XCTAssertTrue(waitUntil(10) { ((field.value as? String) ?? "").contains("100") }, "El presupuesto no se ve en su campo")
        assertSmooth("presupuesto guardado", saved, builds: 1)
        XCTAssertEqual(saved["parche"], "igual", "«presupuesto guardado»: lo adelantado no coincide con la instantánea entera")
    }

    // MARK: 5. Día nuevo y 6. desbloqueo con la escena inactiva (sonda de Inicio, como `TironesHomeTests`)

    private func pairs(_ text: String) -> [String: String] {
        var out: [String: String] = [:]
        for pair in text.split(separator: ";") {
            let parts = pair.split(separator: "=", maxSplits: 1)
            if parts.count == 2 { out[String(parts[0])] = String(parts[1]) }
        }
        return out
    }

    private func openHomeAfterUnlock(_ extra: [String]) -> [String: String] {
        app = XCUIApplication()
        app.launchArguments = ["-MiBancoDemo", "-MiBancoDemoPerfProbe", "-MiBancoDemoOpenSync", "-MiBancoDemoLock",
                               "-MiBancoDemoBigLedger", "-AppleLanguages", "(es)", "-AppleLocale", "es_ES"] + extra
        app.launch()
        XCTAssertTrue(app.staticTexts["Tu dinero"].waitForExistence(timeout: 40), "Inicio no aparece tras el bloqueo")
        let probe = element("perf-probe")
        XCTAssertTrue(waitUntil(60) { probe.exists && ((probe.value as? String) ?? "").hasPrefix("listo=1") },
                      "La sonda de tirones no se cerró: «\((probe.value as? String) ?? "-")»")
        return pairs((probe.value as? String) ?? "")
    }

    private func assertHomeSmooth(_ name: String, _ p: [String: String]) {
        let summary = p.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
        print("TIRONES2 \(name): \(summary)")
        XCTAssertTrue((0...1).contains(int(p, "reconstrucciones")), "«\(name)»: instantáneas rehechas (tope 1): \(summary)")
        XCTAssertTrue((0...Self.mainPerBuildCap).contains(int(p, "principalMaxMs")),
                      "«\(name)»: hilo principal por reconstrucción (tope \(Self.mainPerBuildCap) ms): \(summary)")
        XCTAssertTrue((0...Self.worstGapCap).contains(int(p, "peorHuecoMs")),
                      "«\(name)»: peor hueco entre fotogramas (tope \(Self.worstGapCap) ms): \(summary)")
    }

    /// Volver pasada la medianoche: la instantánea de ayer se rehace con el día de hoy ANTES de montar Inicio, y no en el
    /// hilo principal (la relectura empieza al volver, con el bloqueo aún puesto, como en el iPhone).
    func testDiaNuevoAlDesbloquearSinTirones() throws {
        let p = openHomeAfterUnlock(["-MiBancoDemoNewDay"])
        XCTAssertEqual(p["montadoHoy"], "1", "Inicio se montó con la instantánea de ayer")
        assertHomeSmooth("día nuevo", p)
    }

    /// Referencia (sin topes): lo mismo, pero si la relectura no ha empezado al desbloquear (`-MiBancoDemoNewDay tarde`).
    func testDiaNuevoConLaRelecturaTardeComoReferencia() throws {
        let p = openHomeAfterUnlock(["-MiBancoDemoNewDay", "tarde"])
        let summary = p.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
        print("TIRONES2 día nuevo, relectura tarde: \(summary)")
        XCTAssertEqual(p["montadoHoy"], "1", "Inicio se montó con la instantánea de ayer")
    }

    /// El desbloqueo como en el iPhone: Face ID acaba con la escena inactiva, Inicio se monta bajo la tapa y la tapa se
    /// quita al volver a activa (`-MiBancoDemoUnlockInactive`). Al quitarse, ningún fotograma colgado.
    func testDesbloqueoConLaEscenaInactivaSinTirones() throws {
        let p = openHomeAfterUnlock(["-MiBancoDemoUnlockInactive", "0.6"])
        assertHomeSmooth("desbloqueo con la escena inactiva", p)
    }
}
