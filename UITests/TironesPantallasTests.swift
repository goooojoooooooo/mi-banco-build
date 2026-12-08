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

    /// La ficha «Categoría» se toca cuando el dueño la ve: el grupo que la lleva empezó a verse (`detail-group-0`).
    /// Mientras está tapado (el importe aún vuela) no recibe toques, y eso no es un fallo.
    private func categoryGroupShows() -> Bool {
        let group = element("detail-group-0")
        return waitUntil(20) { ((group.value as? String) ?? "").hasPrefix("seVe=1") }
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
        if !(row.exists && row.isHittable) {
            if row.exists && row.frame.minY < app.frame.midY {
                for _ in 0..<2 where !(row.exists && row.isHittable) { app.swipeDown() }
            }
            for _ in 0..<3 where !(row.exists && row.isHittable) { app.swipeUp() }
            for _ in 0..<3 where !(row.exists && row.isHittable) { app.swipeDown() }
        }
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
        XCTAssertTrue(categoryGroupShows(), "El grupo de «Categoría» no empezó a verse")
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
        let saved = saveBudget(launching: [], name: "presupuesto guardado")
        assertSmooth("presupuesto guardado", saved, builds: 1)
        // Ronda 2 (punto 4): Inicio, oculto en otra pestaña, no se vuelve a evaluar por un cambio que no enseña.
        XCTAssertEqual(saved["inicio"], "0", "«presupuesto guardado»: Inicio se volvió a evaluar estando oculto")
        XCTAssertEqual(saved["parche"], "igual", "«presupuesto guardado»: lo adelantado no coincide con la instantánea entera")
    }

    /// Referencia (sin tope), ronda 2: el mismo recorrido con el muestreador de pilas (`-MiBancoDemoHangSampler`): qué
    /// hace el hilo principal en el hueco del guardado (trabajando, esperando a otro proceso o libre en su bucle) y
    /// cuándo caen lo adelantado (`cambio`) y la instantánea entera (`entera`).
    func testPresupuestoConPilasComoReferencia() throws {
        saveBudget(launching: ["-MiBancoDemoHangSampler"], name: "presupuesto guardado, pilas", stacks: true)
    }

    /// Referencia (sin tope), ronda 2: qué parte del hueco del guardado es guardar y qué parte es cambiar de campo. Tras
    /// el primer guardado (Supermercado → mes), un segundo guardado (mes → Supermercado) y dos cambios de campo SIN
    /// guardar (nada escrito), todos con pilas.
    func testPresupuestoPorPartesComoReferencia() throws {
        saveBudget(launching: ["-MiBancoDemoHangSampler"], name: "presupuesto, primer guardado", stacks: true)
        let field = app.textFields["presupuestos.cat.supermercado"]
        let month = app.textFields["presupuestos.mes"]
        month.typeText("200")
        XCTAssertTrue(waitUntil(5) { field.isHittable }, "Supermercado no se puede tocar")
        measureWithStacks("presupuesto, segundo guardado") { field.tap() }
        XCTAssertTrue(waitUntil(10) { ((month.value as? String) ?? "").contains("200") }, "El segundo presupuesto no se ve")
        XCTAssertTrue(waitUntil(5) { month.isHittable }, "El mes no se puede tocar")
        measureWithStacks("presupuesto, cambiar de campo sin guardar") { month.tap() }
        XCTAssertTrue(waitUntil(5) { field.isHittable }, "Supermercado no se puede tocar")
        measureWithStacks("presupuesto, cambiar de campo sin guardar otra vez") { field.tap() }
    }

    /// Inicio → Gasto → Presupuestos; escribe 100 en Supermercado y pasa al campo del mes (eso guarda): las cifras del
    /// guardado. El primer foco va aparte (saca el teclado por primera vez; referencia sin tope).
    @discardableResult
    private func saveBudget(launching extra: [String], name: String, stacks: Bool = false) -> [String: String] {
        launch(extra)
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
        let saved: [String: String]
        if stacks {
            saved = measureWithStacks(name) { month.tap() }
        } else {
            saved = measure(name) { month.tap() }
        }
        XCTAssertTrue(waitUntil(10) { ((field.value as? String) ?? "").contains("100") }, "El presupuesto no se ve en su campo")
        return saved
    }

    /// Rojo de 47210511389 («No se desplegó la rejilla»): la ficha «Categoría» de la hoja del movimiento recibe el primer
    /// toque en cuanto su grupo empieza a verse. Hasta ahora el grupo solo recibía toques al acabar su entrada (su
    /// retardo y el muelle `enter` posado a la vista, ~0,29 s): un toque con la ficha ya a la vista, entrando, no hacía
    /// nada. Con la cámara lenta de la demo (`-MiBancoMotionScale 6`) esa entrada dura ~1,7 s: se toca la ficha en cuanto
    /// su grupo empieza a verse (`detail-group-0`: «seVe=1»).
    func testCategoriaRespondeEnCuantoSuGrupoSeVe() throws {
        launch(["-MiBancoMotionScale", "6"])
        XCTAssertTrue(app.staticTexts["Tu dinero"].waitForExistence(timeout: 60), "Inicio no aparece")
        let row = app.buttons.matching(identifier: "movementRow").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20) && waitUntil(30, { row.isHittable }), "No hay filas que tocar")
        row.tap()
        let group = element("detail-group-0")
        XCTAssertTrue(waitUntil(30) { ((group.value as? String) ?? "").hasPrefix("seVe=1") },
                      "El grupo de «Categoría» no empezó a verse: \((group.value as? String) ?? "-")")
        print("TIRONES2 grupo al tocar la ficha: \((group.value as? String) ?? "-")")
        let chip = app.buttons["category-chip"]
        XCTAssertTrue(chip.exists, "La hoja no tiene la fila de categoría")
        let raw = chip.label.contains("Comer fuera") ? "supermercado" : "comerFuera"
        chip.tap()
        XCTAssertTrue(app.buttons["category-tile-\(raw)"].waitForExistence(timeout: 10),
                      "La ficha «Categoría», ya a la vista, no respondió al primer toque")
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

    // MARK: Ronda 2: construir antes, en reposo

    /// Lo que publicó la construcción adelantada (`perf-warm`): «hecho=…;sujeto=…;cortes=…;peorCorteMs=…;antes=…;despues=…».
    private func warm() -> [String: String] { pairs((element("perf-warm").value as? String) ?? "") }

    private func printWarm(_ name: String) {
        let text = (element("perf-warm").value as? String) ?? "-"
        print("TIRONES2 calentar \(name): \(text)")
        let attachment = XCTAttachment(string: text)
        attachment.name = "Tirones 2 · calentar · \(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Cada trozo cabe en el tope (100 ms en el simulador de CI) y, al acabar, nada del libro ni de fuera cambió: ni la
    /// generación del libro, ni los avisos sin leer, ni los movimientos, ni refrescos de bancos, conexiones, reinicios
    /// del conector o peticiones de red.
    func testConstruccionAdelantadaEnTrozosEInerte() throws {
        launch([])
        XCTAssertTrue(app.staticTexts["Tu dinero"].waitForExistence(timeout: 30), "Inicio no aparece")
        XCTAssertTrue(waitUntil(60) { self.warm()["hecho"] == "1" }, "La construcción adelantada no terminó: \(warm())")
        printWarm("en reposo")
        let w = warm()
        XCTAssertNotEqual(w["cortes"], "-", "No corrió ningún trozo: \(w)")
        XCTAssertEqual(w["cortes"]?.split(separator: ",").count, 16, "No corrieron los dieciséis trozos: \(w)")
        XCTAssertTrue((0...100).contains(Int(w["peorCorteMs"] ?? "") ?? -1), "Un trozo pasó de 100 ms: \(w)")
        // Regla 7 (B): Inicio quieto tras su entrada, sin tocar nada. Ningún trozo empieza con algo moviéndose, y los
        // trozos no esperan más de 2 s de fotogramas una vez acabada la entrada: lo único que puede frenarlos entonces es
        // lo que la entrada deja en marcha (cifras que acaban de rodar) más los 0,5 s de calma. Si algo de Inicio se
        // animara siempre en reposo, «esperas» crecería sin fin y esto fallaría (y «porque» dice qué fue).
        XCTAssertEqual(w["moviendo"], "0", "Un trozo empezó con algo moviéndose: \(w)")
        let hz = Int(w["hz"] ?? "") ?? 0
        XCTAssertGreaterThan(hz, 0, "Falta la frecuencia del enlace: \(w)")
        XCTAssertLessThanOrEqual(Int(w["esperas"] ?? "") ?? Int.max, 2 * hz, "Los trozos esperaron demasiado en reposo: \(w)")
        XCTAssertNotEqual(w["antes"], "-", "Falta lo de antes: \(w)")
        XCTAssertEqual(w["antes"], w["despues"], "La construcción adelantada cambió algo del libro o de fuera: \(w)")
    }

    /// Todas las piezas montadas a la vez y quietas (`-MiBancoDemoWarmHold`): no se ven, no se tocan, no duplican ningún
    /// identificador y, con el ojo cerrado, no dibujan ninguna cifra.
    func testConstruccionAdelantadaNoSeVeNiSeToca() throws {
        launch(["-MiBancoDemoWarmHold", "-MiBancoDemoPrivate", "-MiBancoDemoDrawnText"])
        XCTAssertTrue(app.staticTexts["Tu dinero"].waitForExistence(timeout: 30), "Inicio no aparece")
        XCTAssertTrue(waitUntil(60) { self.warm()["sujeto"] == "1" }, "Las piezas no se montaron: \(warm())")
        printWarm("sujeto")
        // En Inicio no hay banco abierto, ni Gasto, ni Presupuestos: cualquiera de estos sería de lo montado.
        for id in ["bank-header-balance", "bank-over-home-back", "bank-mini-title", "gasto.total", "gasto.grafico",
                   "gasto.presupuestos", "presupuestos.mes", "categoria.total"] {
            XCTAssertEqual(app.descendants(matching: .any).matching(identifier: id).count, 0,
                           "«\(id)» se ve desde Inicio con las piezas montadas")
        }
        XCTAssertEqual(app.navigationBars.matching(identifier: "Gasto").count, 0, "La barra de Gasto se ve desde Inicio")
        let audit = app.descendants(matching: .any).matching(identifier: "drawn-text-audit").firstMatch
        XCTAssertTrue(audit.exists, "Falta la sonda de lo dibujado")
        XCTAssertEqual(pairs(audit.label)["conCifras"], "0", "Con el ojo cerrado se dibujó una cifra: \(audit.label)")
        // Lo de encima se sigue tocando y, en Gasto, cada identificador está una sola vez.
        let tab = app.tabBars.buttons["Gasto"]
        XCTAssertTrue(tab.waitForExistence(timeout: 10) && tab.isHittable, "La pestaña Gasto no se puede tocar")
        tab.tap()
        let total = element("gasto.total")
        XCTAssertTrue(waitUntil(10) { total.exists && total.isHittable }, "Gasto no se abrió o no se puede tocar")
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "gasto.total").count, 1,
                       "«gasto.total» está dos veces")
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "gasto.grafico").count, 1,
                       "«gasto.grafico» está dos veces")
        if audit.exists {
            XCTAssertEqual(pairs(audit.label)["conCifras"], "0", "Con el ojo cerrado se dibujó una cifra: \(audit.label)")
        }
    }

    /// No se movió (a): deslizar Inicio con todos los trozos pendientes; corren después, en reposo, sin tirones.
    func testDeslizarInicioMientrasSeCalientaSinTirones() throws {
        launch(["-MiBancoDemoWarmSplit", "-", "1"])
        XCTAssertTrue(app.staticTexts["Tu dinero"].waitForExistence(timeout: 30), "Inicio no aparece")
        let p = measure("inicio, deslizar calentando") { app.swipeUp() }
        printWarm("tras deslizar")
        XCTAssertEqual(p["calentar"], "16", "Al deslizar no estaban los dieciséis trozos pendientes: \(p)")
        assertSmooth("inicio, deslizar calentando", p)
    }

    /// No se movió (b): tocar una tarjeta del abanico con trozos pendientes (los de Gasto y el presupuesto): el vuelo
    /// empieza con ellos pendientes y la pantalla del banco se abre sin tirones.
    func testTarjetaDelAbanicoMientrasSeCalientaSinTirones() throws {
        launch(["-MiBancoDemoCardMoment", "fan", "-MiBancoDemoWarmSplit", "banco", "2"])
        XCTAssertTrue(app.staticTexts["Tu dinero"].waitForExistence(timeout: 30), "Inicio no aparece")
        let todo = app.buttons.matching(NSPredicate(format: "label == %@", "Todo")).firstMatch
        XCTAssertTrue(todo.waitForExistence(timeout: 20), "Falta el segmento «Todo»")
        XCTAssertTrue(waitUntil(30) { (self.warm()["cortes"] ?? "").contains("banco:") }, "No se calentó el banco: \(warm())")
        todo.tap()
        XCTAssertTrue(app.staticTexts["Tus tarjetas"].waitForExistence(timeout: 20), "No se abrió el abanico")
        let card = app.buttons["wallet-card-rev"]
        XCTAssertTrue(waitUntil(20) { card.exists && card.isHittable }, "La tarjeta de Revolut no se puede tocar")
        let open = measure("banco calentando") {
            card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0)).withOffset(CGVector(dx: 0, dy: 20)).tap()
        }
        let header = element("bank-header-balance")
        XCTAssertTrue(waitUntil(20) { header.exists && header.isHittable }, "No se abrió la pantalla del banco")
        printWarm("tras el banco")
        XCTAssertEqual(open["calentar"], "7", "Al tocar la tarjeta no estaban pendientes los siete de Gasto, presupuesto y Mover dinero: \(open)")
        assertSmooth("banco calentando", open)
    }

    /// No se movió (c): cambiar a Gasto con los últimos trozos pendientes (los del presupuesto) sin tirones.
    func testGastoMientrasSeCalientaSinTirones() throws {
        launch(["-MiBancoDemoWarmSplit", "gasto", "1"])
        XCTAssertTrue(app.staticTexts["Tu dinero"].waitForExistence(timeout: 30), "Inicio no aparece")
        XCTAssertTrue(waitUntil(30) { (self.warm()["cortes"] ?? "").contains("gasto:") }, "No se calentó Gasto: \(warm())")
        let tab = app.tabBars.buttons["Gasto"]
        XCTAssertTrue(tab.waitForExistence(timeout: 10))
        let open = measure("gasto calentando") { tab.tap() }
        XCTAssertTrue(element("gasto.total").waitForExistence(timeout: 10), "La pestaña Gasto no se abrió")
        printWarm("tras Gasto")
        XCTAssertEqual(open["calentar"], "3", "Al cambiar a Gasto no estaban pendientes los tres trozos del presupuesto y Mover dinero: \(open)")
        assertSmooth("gasto calentando", open)
    }

    /// Regla 7: con la tarjeta inclinándose (el barrido de la demo, 6 s: en el simulador no hay sensores) y todos los
    /// trozos pendientes, ninguno corre mientras dura el barrido; corren después, en reposo. Sin tirones en el barrido.
    func testInclinacionConTrozosPendientesNoCorta() throws {
        launch(["-MiBancoDemoCardMoment", "tilt", "-MiBancoDemoWarmSplit", "-", "1"])
        XCTAssertTrue(app.staticTexts["Tu dinero"].waitForExistence(timeout: 30), "Inicio no aparece")
        let todo = app.buttons.matching(NSPredicate(format: "label == %@", "Todo")).firstMatch
        XCTAssertTrue(todo.waitForExistence(timeout: 20), "Falta el segmento «Todo»")
        let start = Date()
        let p = measure("inclinación calentando") { todo.tap() }
        XCTAssertEqual(p["calentar"], "16", "Al empezar el barrido no estaban los dieciséis trozos pendientes: \(p)")
        XCTAssertEqual(p["cortes"], "0", "Corrió un trozo con la tarjeta inclinándose: \(p)")
        // El barrido sigue hasta los 6 s: hasta entonces, ningún trozo (si el toque vuelve ya pasado, no hay nada que mirar
        // aquí: lo dice la ventana de medida y «moviendo»).
        while Date().timeIntervalSince(start) < 5 {
            XCTAssertEqual(warm()["cortes"] ?? "-", "-", "Corrió un trozo con la tarjeta inclinándose: \(warm())")
            Thread.sleep(forTimeInterval: 0.5)
        }
        XCTAssertTrue(waitUntil(60) { self.warm()["hecho"] == "1" }, "Tras el barrido no se calentó: \(warm())")
        printWarm("tras la inclinación")
        XCTAssertEqual(warm()["moviendo"], "0", "Un trozo empezó con algo moviéndose: \(warm())")
        assertSmooth("inclinación calentando", p)
    }

    /// Regla 7: una llegada escalonada (el saldo rueda y la fila nueva entra) con todos los trozos pendientes: ningún
    /// trozo empieza con algo moviéndose, y la llegada va sin tirones.
    func testLlegadaConTrozosPendientesNoCorta() throws {
        launch(["-MiBancoDemoCardMoment", "arrival", "-MiBancoDemoWarmSplit", "-", "1"])
        XCTAssertTrue(app.staticTexts["Tu dinero"].waitForExistence(timeout: 30), "Inicio no aparece")
        let todo = app.buttons.matching(NSPredicate(format: "label == %@", "Todo")).firstMatch
        XCTAssertTrue(todo.waitForExistence(timeout: 20), "Falta el segmento «Todo»")
        let p = measure("llegada calentando") { todo.tap() }
        XCTAssertEqual(p["calentar"], "16", "Al llegar el pago no estaban los dieciséis trozos pendientes: \(p)")
        XCTAssertTrue(waitUntil(60) { self.warm()["hecho"] == "1" }, "Tras la llegada no se calentó: \(warm())")
        printWarm("tras la llegada")
        XCTAssertEqual(warm()["moviendo"], "0", "Un trozo empezó con algo moviéndose: \(warm())")
        XCTAssertTrue((0...Self.worstGapCap).contains(int(p, "peorHuecoMs")),
                      "«llegada calentando»: peor hueco entre fotogramas (tope \(Self.worstGapCap) ms): \(p)")
    }

    /// Regla 2: cambiar de mes tres veces en Gasto (cada cambio monta el bloque del mes de nuevo, `.id(page)`, con su
    /// gráfico): cada cambio sin tirones.
    func testCambiarDeMesTresVecesSinTirones() throws {
        launch([])
        XCTAssertTrue(app.staticTexts["Tu dinero"].waitForExistence(timeout: 30), "Inicio no aparece")
        XCTAssertTrue(waitUntil(60) { self.warm()["hecho"] == "1" }, "La construcción adelantada no terminó: \(warm())")
        app.tabBars.buttons["Gasto"].tap()
        let month = element("gasto.mes")
        let previous = app.buttons["gasto.mesAnterior"]
        XCTAssertTrue(month.waitForExistence(timeout: 10) && previous.waitForExistence(timeout: 10), "Gasto no se abrió")
        XCTAssertTrue(element("gasto.grafico").waitForExistence(timeout: 10), "Gasto no tiene gráfico")
        var results: [(String, [String: String])] = []
        for i in 1...3 {
            let before = month.label
            XCTAssertTrue(waitUntil(5) { previous.isEnabled && previous.isHittable }, "No se puede ir al mes anterior")
            let p = measure("cambiar de mes \(i)") { previous.tap() }
            XCTAssertTrue(waitUntil(5) { month.label != before }, "El mes no cambió")
            results.append(("cambiar de mes \(i)", p))
        }
        for (name, p) in results {
            XCTAssertTrue((0...Self.worstGapCap).contains(int(p, "peorHuecoMs")),
                          "«\(name)»: peor hueco entre fotogramas (tope \(Self.worstGapCap) ms): \(p)")
        }
    }

    /// Referencia (sin tope): abrir Gasto sin el gráfico del mes (`-MiBancoDemoNoChart`), para saber cuánto del primer
    /// dibujo de Gasto es del gráfico (Swift Charts).
    func testGastoSinElGraficoComoReferencia() throws {
        launch(["-MiBancoDemoNoChart"])
        XCTAssertTrue(app.staticTexts["Tu dinero"].waitForExistence(timeout: 30), "Inicio no aparece")
        XCTAssertTrue(waitUntil(60) { self.warm()["hecho"] == "1" }, "La construcción adelantada no terminó: \(warm())")
        let tab = app.tabBars.buttons["Gasto"]
        XCTAssertTrue(tab.waitForExistence(timeout: 10))
        let open = measure("gasto sin gráfico") { tab.tap() }
        XCTAssertTrue(element("gasto.total").waitForExistence(timeout: 10), "La pestaña Gasto no se abrió")
        print("TIRONES2 referencia gasto sin gráfico=\(open["peorHuecoMs"] ?? "-")")
    }

    /// Referencia (sin tope), regla 10: abrir Gasto ya calentado solo con su mitad de arriba, solo con la de abajo y sin
    /// ninguna (`-MiBancoDemoSpendingPart`): cuánto del primer hueco es de cada parte y cuánto es el cambio de pestaña.
    func testGastoPorPartesComoReferencia() throws {
        for part in ["arriba", "abajo", "nada", "entera"] {
            // Con el muestreador de pilas: qué ocupa el hilo principal en cada caso.
            launch(["-MiBancoDemoHangSampler"] + (part == "entera" ? [] : ["-MiBancoDemoSpendingPart", part]))
            XCTAssertTrue(app.staticTexts["Tu dinero"].waitForExistence(timeout: 30), "Inicio no aparece")
            XCTAssertTrue(waitUntil(60) { self.warm()["hecho"] == "1" }, "La construcción adelantada no terminó: \(warm())")
            let tab = app.tabBars.buttons["Gasto"]
            XCTAssertTrue(tab.waitForExistence(timeout: 10))
            let open = measureWithStacks("gasto solo \(part)") { tab.tap() }
            print("TIRONES2 referencia gasto solo \(part)=\(open["peorHuecoMs"] ?? "-")")
            if part == "entera" {
                // La segunda vez (la pestaña ya hecha) y la primera de otra pestaña: lo que es de abrir una pestaña nueva.
                app.tabBars.buttons["Inicio"].tap()
                XCTAssertTrue(app.staticTexts["Tu dinero"].waitForExistence(timeout: 10), "Inicio no vuelve")
                XCTAssertTrue(waitUntil(10) { self.journeyCount() >= 2 }, "La ventana de la vuelta a Inicio no se cerró")
                measureWithStacks("gasto, segunda vez") { tab.tap() }
                XCTAssertTrue(element("gasto.total").waitForExistence(timeout: 10), "Gasto no vuelve")
                measureWithStacks("avisos, primera vez") { app.tabBars.buttons["Avisos"].tap() }
            }
            app.terminate()
        }
    }

    /// Mide y escribe las pilas del recorrido (con `-MiBancoDemoHangSampler` en el arranque).
    @discardableResult private func measureWithStacks(_ name: String, _ action: () -> Void) -> [String: String] {
        let before = journeyCount()
        let p = measure(name, action)
        let hangs = (element("perf-hangs").value as? String) ?? ""
        let stack = hangs.components(separatedBy: " || ").filter { $0.hasPrefix("\(before + 1):") }.joined(separator: " || ")
        for (i, part) in stack.components(separatedBy: " %% ").enumerated() {
            print("TIRONES2 pila \(name) [\(i)]: \(part)")
        }
        return p
    }

    /// Abrir Gasto con el muestreador de pilas del hilo principal (`-MiBancoDemoHangSampler`): qué llamadas ocupan el
    /// hueco que queda. Regla 8: lo montado en reposo se DIBUJA de verdad (no solo se construye): ya calentado, al abrir
    /// Gasto no aparece la compilación de un estado de render (`render_pipeline_state`). Antes, como referencia, lo mismo
    /// sin calentar (los trozos esperan a un toque que no llega: `-MiBancoDemoWarmSplit - 99`).
    func testGastoCalentadoConLasPilasComoReferencia() throws {
        var found: [String: Bool] = [:]
        // Regla 2: la primera apertura sin calentar con el gráfico de antes (Swift Charts) se midió en el run 47158296332
        // (344 ms, con compilación de un estado de render); el gráfico de antes ya no está en la app.
        for (name, extra) in [("sin calentar", ["-MiBancoDemoWarmSplit", "-", "99"]),
                              ("calentado sin el presupuesto", ["-MiBancoDemoWarmSplit", "gasto", "1"]),
                              ("calentado salvo la última pieza", ["-MiBancoDemoWarmSplit", "campo", "1"]), ("calentado", [])] {
            // Cada arranque con la caché de sombreadores vacía: lo compilado en el arranque anterior no se esconde.
            launch(["-MiBancoDemoHangSampler", "-MiBancoDemoFreshShaders"] + extra)
            XCTAssertTrue(app.staticTexts["Tu dinero"].waitForExistence(timeout: 30), "Inicio no aparece")
            if extra.isEmpty {
                XCTAssertTrue(waitUntil(60) { self.warm()["hecho"] == "1" }, "La construcción adelantada no terminó: \(warm())")
            } else if extra.count == 3, extra[1] != "-" {
                let last = extra[1] + ":"
                XCTAssertTrue(waitUntil(40) { (self.warm()["cortes"] ?? "").contains(last) }, "No se calentó «\(last)»: \(warm())")
            }
            let tab = app.tabBars.buttons["Gasto"]
            XCTAssertTrue(tab.waitForExistence(timeout: 10))
            let before = journeyCount()
            measure("gasto \(name), pilas") { tab.tap() }
            let hangs = (element("perf-hangs").value as? String) ?? ""
            let stack = hangs.components(separatedBy: " || ").filter { $0.hasPrefix("\(before + 1):") }.joined(separator: " || ")
            for (i, part) in stack.components(separatedBy: " %% ").enumerated() {
                print("TIRONES2 pila gasto \(name) [\(i)]: \(part)")
            }
            found[name] = stack.contains("render_pipeline")
            print("TIRONES2 gasto \(name): compilación de estado de render \(found[name] == true ? "SÍ" : "no")")
            app.terminate()
        }
        XCTAssertEqual(found["calentado"], false, "Ya calentado, al abrir Gasto se compila un estado de render: lo montado no se dibujó")
    }

    /// Regla 8 para el fundido de arriba del banco: la caché de sombreadores de Metal se borra al arrancar
    /// (`-MiBancoDemoFreshShaders`, como recién instalada: si no, lo compilado por una prueba anterior lo esconde).
    /// - Sin calentar (`-MiBancoDemoWarmSplit - 99`, el iPhone que nunca se queda quieto): el primer arrastre de la hoja
    ///   paga el primer dibujo del fundido. Es el peor caso honrado: se escribe su hueco, sin tope.
    /// - Calentado: lo montado en reposo ya pintó el fundido; al subir la hoja no se compila ningún estado de render.
    func testSubirLaHojaCalentadaSinCompilar() throws {
        var found: [String: Bool] = [:]
        for (name, extra) in [("sin calentar", ["-MiBancoDemoWarmSplit", "-", "99"]), ("calentado", [])] {
            launch(["-MiBancoDemoHangSampler", "-MiBancoDemoFreshShaders", "-MiBancoDemoCardMoment", "fan"] + extra)
            XCTAssertTrue(app.staticTexts["Tu dinero"].waitForExistence(timeout: 30), "Inicio no aparece")
            if !extra.contains("-MiBancoDemoWarmSplit") {
                XCTAssertTrue(waitUntil(60) { self.warm()["hecho"] == "1" }, "La construcción adelantada no terminó: \(warm())")
            }
            print("TIRONES2 subir la hoja \(name): cachés de sombreadores borradas \(warm()["sombreadores"] ?? "-")")
            let todo = app.buttons.matching(NSPredicate(format: "label == %@", "Todo")).firstMatch
            XCTAssertTrue(todo.waitForExistence(timeout: 20), "Falta el segmento «Todo»")
            todo.tap()
            let card = app.buttons["wallet-card-rev"]
            XCTAssertTrue(waitUntil(20) { card.exists && card.isHittable }, "La tarjeta de Revolut no se puede tocar")
            card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0)).withOffset(CGVector(dx: 0, dy: 20)).tap()
            let header = element("bank-header-balance")
            XCTAssertTrue(waitUntil(20) { header.exists && header.isHittable }, "No se abrió la pantalla del banco")
            XCTAssertTrue(app.buttons.matching(identifier: "movementRow").firstMatch.waitForExistence(timeout: 10))
            let before = journeyCount()
            measure("subir la hoja \(name), pilas") { drag(from: 0.72, to: 0.18) }
            let hangs = (element("perf-hangs").value as? String) ?? ""
            let stack = hangs.components(separatedBy: " || ").filter { $0.hasPrefix("\(before + 1):") }.joined(separator: " || ")
            found[name] = stack.contains("render_pipeline")
            print("TIRONES2 subir la hoja \(name): compilación de estado de render \(found[name] == true ? "SÍ" : "no")")
            app.terminate()
        }
        XCTAssertEqual(found["calentado"], false, "Ya calentado, al subir la hoja se compila un estado de render")
    }

    /// Referencia (sin tope): el mismo recorrido que `testPantallaDelBancoSinTirones` (abanico, banco, subir la hoja,
    /// los tres medidos), con el muestreador de pilas: qué ocupa el hueco al subir la hoja.
    func testSubirLaHojaComoElRecorridoConPilasComoReferencia() throws {
        launch(["-MiBancoDemoHangSampler", "-MiBancoDemoCardMoment", "fan"])
        XCTAssertTrue(app.staticTexts["Tu dinero"].waitForExistence(timeout: 30), "Inicio no aparece")
        let todo = app.buttons.matching(NSPredicate(format: "label == %@", "Todo")).firstMatch
        XCTAssertTrue(todo.waitForExistence(timeout: 20), "Falta el segmento «Todo»")
        measure("abanico, pilas") { todo.tap() }
        let card = app.buttons["wallet-card-rev"]
        XCTAssertTrue(waitUntil(20) { card.exists && card.isHittable }, "La tarjeta de Revolut no se puede tocar")
        let opening = journeyCount()
        measure("banco, pilas") {
            card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0)).withOffset(CGVector(dx: 0, dy: 20)).tap()
        }
        let openHangs = (element("perf-hangs").value as? String) ?? ""
        let openStack = openHangs.components(separatedBy: " || ").filter { $0.hasPrefix("\(opening + 1):") }
            .joined(separator: " || ")
        for (i, part) in openStack.components(separatedBy: " %% ").enumerated() {
            print("TIRONES2 pila banco, recorrido [\(i)]: \(part)")
        }
        let header = element("bank-header-balance")
        XCTAssertTrue(waitUntil(20) { header.exists && header.isHittable }, "No se abrió la pantalla del banco")
        XCTAssertTrue(app.buttons.matching(identifier: "movementRow").firstMatch.waitForExistence(timeout: 10))
        let before = journeyCount()
        measure("banco, subir la hoja, pilas") { drag(from: 0.72, to: 0.18) }
        let hangs = (element("perf-hangs").value as? String) ?? ""
        let stack = hangs.components(separatedBy: " || ").filter { $0.hasPrefix("\(before + 1):") }.joined(separator: " || ")
        for (i, part) in stack.components(separatedBy: " %% ").enumerated() {
            print("TIRONES2 pila subir la hoja, recorrido [\(i)]: \(part)")
        }
        print("TIRONES2 subir la hoja, recorrido: compilación de estado de render \(stack.contains("render_pipeline") ? "SÍ" : "no")")
    }

    /// Referencia (punto 5, sin tope): lo que tardaba en el hilo principal el almacén de verdad (`FileStore` en un fichero
    /// temporal con el libro grande) por cada cambio del dueño (leer, decodificar, codificar y escribir: `almacenMs`), lo
    /// que queda ahora en el hilo principal (pedir la escritura aparte: `almacenPedirMs`) y lo que tarda la cola aparte.
    func testAlmacenDeVerdadPorCambioComoReferencia() throws {
        launch(["-MiBancoDemoStoreTiming"])
        XCTAssertTrue(app.staticTexts["Tu dinero"].waitForExistence(timeout: 30), "Inicio no aparece")
        let row = app.buttons.matching(identifier: "movementRow").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        let chip = app.buttons["category-chip"]
        XCTAssertTrue(chip.waitForExistence(timeout: 10), "La hoja no tiene la fila de categoría")
        XCTAssertTrue(categoryGroupShows(), "El grupo de «Categoría» no empezó a verse")
        let raw = chip.label.contains("Comer fuera") ? "supermercado" : "comerFuera"
        chip.tap()
        let tile = app.buttons["category-tile-\(raw)"]
        XCTAssertTrue(tile.waitForExistence(timeout: 5), "No se desplegó la rejilla")
        let chosen = measure("almacén, categoría elegida") { tile.tap() }
        print("TIRONES2 almacén de verdad por cambio: en el hilo principal antes=\(chosen["almacenMs"] ?? "-") ms, "
              + "ahora=\(chosen["almacenPedirMs"] ?? "-") ms; aparte=\(chosen["almacenAparteMs"] ?? "-") ms")
        XCTAssertNotEqual(chosen["almacenMs"] ?? "-", "-", "No se midió el almacén en el hilo principal")
        XCTAssertNotEqual(chosen["almacenPedirMs"] ?? "-", "-", "No se midió la escritura aparte")
    }
}
