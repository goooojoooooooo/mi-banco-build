import XCTest

/// Los fallos que el dueño vio en su iPhone (lote «Pantallas») y la ronda 1 de su revisión:
/// - el aviso ampliado (`-MiBancoDemoExpandedAlert`: la vista de la extensión al alto que ella pide, y debajo el texto
///   del aviso que pone el sistema): la extensión solo añade lo que el texto no dice, con el ojo cerrado no enseña ni
///   importes ni el nombre del comercio (puede ser una persona), y si no tiene nada que añadir no ocupa sitio;
/// - el vuelo de «Tus tarjetas»: vuela la tarjeta tocada, con su rótulo a la vista en cada fotograma; al posarse, su
///   rótulo cae sobre el de la cabecera y su saldo pequeño ya se ha ido;
/// - con Reducir movimiento la tarjeta no viaja.
/// Sondas: `pantallas-probe` y `launch-probe`.
final class PantallasUITests: XCTestCase {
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
        app.launchArguments = ["-MiBancoDemo"] + extra + ["-AppleLanguages", "(es)", "-AppleLocale", "es_ES"]
        app.launch()
    }

    private func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func waitUntil(_ timeout: TimeInterval = 5, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.1)
        }
        return condition()
    }

    private func read(_ id: String) -> [String: String] {
        let value = element(id).value as? String ?? ""
        var out: [String: String] = [:]
        for pair in value.split(separator: ";") {
            let parts = pair.split(separator: "=", maxSplits: 1)
            if parts.count == 2 { out[String(parts[0])] = String(parts[1]) }
        }
        return out
    }

    private func pantallas() -> [String: String] { read("pantallas-probe") }
    private func shell() -> [String: String] { read("launch-probe") }

    // MARK: Aviso ampliado

    /// Abre la vista previa del aviso ampliado y devuelve los textos que dibuja la EXTENSIÓN (no los del sistema).
    private func extensionTexts(_ extra: [String]) -> [String] {
        launch(["-MiBancoDemoExpandedAlert"] + extra)
        XCTAssertTrue(element("pantallas-probe").waitForExistence(timeout: 30), "Falta la sonda del aviso ampliado")
        XCTAssertTrue(waitUntil(20) { self.pantallas()["avisoAlto"] != "-" }, "El aviso no se midió: \(pantallas())")
        XCTAssertTrue(element("expanded-alert-default").waitForExistence(timeout: 10), "Falta el texto del aviso")
        Thread.sleep(forTimeInterval: 1.5)
        let view = element("expanded-alert")
        guard view.exists else { return [] }
        return view.descendants(matching: .any).allElementsBoundByIndex.flatMap { el -> [String] in
            [el.label, el.value as? String ?? ""].filter { !$0.isEmpty }
        }
    }

    /// Con el ojo abierto, la extensión no repite el título ni el cuerpo del aviso (el importe del pago, «Te quedan» y el
    /// saldo ya están en el texto del sistema, justo debajo): solo añade el historial del comercio y lo gastado hoy.
    func testExpandedAlertAddsOnlyWhatTheTextDoesNotSay() throws {
        let texts = extensionTexts([])
        XCTAssertFalse(texts.isEmpty, "La extensión no enseña nada aunque tiene qué añadir")
        let joined = texts.joined(separator: " | ")
        XCTAssertFalse(joined.contains("Te quedan"), "La extensión repite «Te quedan» del texto del aviso: \(joined)")
        XCTAssertFalse(joined.contains("327,70"), "La extensión repite el saldo del texto del aviso: \(joined)")
        XCTAssertFalse(joined.contains("12,50"), "La extensión repite el importe del pago: \(joined)")
        XCTAssertTrue(joined.contains("Hoy has gastado"), "La extensión no añade lo gastado hoy: \(joined)")
        XCTAssertTrue(joined.contains("3 compras"), "La extensión no añade el historial del comercio: \(joined)")
    }

    /// Con el ojo cerrado, la extensión no enseña ningún importe ni el nombre del comercio (puede ser una persona).
    func testExpandedAlertWithTheEyeClosedShowsNoAmountNorName() throws {
        let texts = extensionTexts(["-MiBancoDemoPrivate"])
        let joined = texts.joined(separator: " | ")
        XCTAssertFalse(joined.contains("Prueba"), "Con el ojo cerrado la extensión enseña el nombre del comercio: \(joined)")
        XCTAssertNil(joined.range(of: #"\d,\d{2}"#, options: .regularExpression),
                     "Con el ojo cerrado la extensión enseña un importe: \(joined)")
        // Ronda 2: ningún dígito (ni el número de compras) y la tienda sin nombre.
        XCTAssertNil(joined.range(of: #"\d"#, options: .regularExpression),
                     "Con el ojo cerrado la extensión enseña un número: \(joined)")
        XCTAssertTrue(joined.contains("Este mes en este comercio"), "Con el ojo cerrado, la tienda es «este comercio»: \(joined)")
        XCTAssertTrue(joined.contains("varias compras"), "Con el ojo cerrado, las compras sin número: \(joined)")
    }

    /// Con el ojo abierto y una tienda: su nombre y el número de compras.
    func testExpandedAlertForAShopWithTheEyeOpenNamesIt() throws {
        let joined = extensionTexts([]).joined(separator: " | ")
        XCTAssertTrue(joined.contains("Este mes en Prueba"), "Con el ojo abierto falta la tienda: \(joined)")
        XCTAssertTrue(joined.contains("3 compras"), "Con el ojo abierto falta el número de compras: \(joined)")
    }

    /// Un pago a una persona: la franja nunca habla de «comercio» ni cuenta «compras», ni con el ojo abierto ni cerrado;
    /// con el ojo cerrado, tampoco su nombre ni un número.
    func testExpandedAlertForAPersonNeverSaysShopOrPurchases() throws {
        for eye in [[String](), ["-MiBancoDemoPrivate"]] {
            let joined = extensionTexts(["-MiBancoDemoExpandedAlertPerson"] + eye).joined(separator: " | ")
            XCTAssertFalse(joined.contains("comercio"), "Con una persona la extensión dice «comercio» (\(eye)): \(joined)")
            XCTAssertFalse(joined.contains("compra"), "Con una persona la extensión cuenta compras (\(eye)): \(joined)")
            if !eye.isEmpty {
                XCTAssertFalse(joined.contains("Nombre Inventado"), "Con el ojo cerrado sale el nombre de la persona: \(joined)")
                XCTAssertNil(joined.range(of: #"\d"#, options: .regularExpression), "Con el ojo cerrado sale un número: \(joined)")
            }
            app.terminate()
        }
    }

    /// Sin contraparte conocida: ni «comercio» ni «compras» (no se sabe si es una tienda).
    func testExpandedAlertForAnUnknownCounterpartyNeverSaysShop() throws {
        for eye in [[String](), ["-MiBancoDemoPrivate"]] {
            let joined = extensionTexts(["-MiBancoDemoExpandedAlertUnnamed"] + eye).joined(separator: " | ")
            XCTAssertFalse(joined.contains("comercio"), "Sin contraparte la extensión dice «comercio» (\(eye)): \(joined)")
            XCTAssertFalse(joined.contains("compra"), "Sin contraparte la extensión cuenta compras (\(eye)): \(joined)")
            app.terminate()
        }
    }

    /// Sin historial ni gasto de hoy, la extensión no tiene nada que añadir: pide un alto mínimo (nada de plataforma
    /// vacía encima del texto).
    func testExpandedAlertWithNothingToAddTakesNoRoom() throws {
        _ = extensionTexts(["-MiBancoDemoExpandedAlertBare"])
        let raw = pantallas()["avisoAlto"] ?? ""
        let height = Double(raw) ?? .infinity
        XCTAssertLessThanOrEqual(height, 2, "Sin nada que añadir, la extensión pide un alto de \(raw) pt")
    }

    // MARK: Vuelo de «Tus tarjetas»

    /// Abre «Tus tarjetas» (a ×10) y toca la franja VISIBLE de la tarjeta de Revolut (la de debajo tapa su centro).
    /// `scale`: el multiplicador de tiempo (`-MiBancoMotionScale`; 1 = a velocidad real).
    private func openRevolutFromTheFan(_ extra: [String], scale: String = "10") {
        launch(["-MiBancoDemoCardElements", "-MiBancoDemoHomeProbes", "-MiBancoDemoCardMoment", "fan",
                "-MiBancoMotionScale", scale] + extra)
        XCTAssertTrue(app.staticTexts["Tu dinero"].waitForExistence(timeout: 30), "Inicio no aparece")
        XCTAssertTrue(waitUntil(90) { !self.element("launch-layer").exists }, "El arranque no terminó")
        // `-MiBancoDemoCardMoment fan`: tocar el segmento ya elegido («Todo») abre «Tus tarjetas» (también con Reducir
        // movimiento, donde mantener pulsada la tarjeta no la levanta).
        let todo = app.buttons.matching(NSPredicate(format: "label == %@", "Todo")).firstMatch
        XCTAssertTrue(todo.waitForExistence(timeout: 20), "Falta el segmento «Todo»")
        todo.tap()
        XCTAssertTrue(app.staticTexts["Tus tarjetas"].waitForExistence(timeout: 30), "No se abrió el abanico")
        let card = app.buttons["wallet-card-rev"]
        XCTAssertTrue(card.waitForExistence(timeout: 20), "Falta la tarjeta de Revolut en el abanico")
        XCTAssertTrue(waitUntil(30) { card.isHittable }, "La tarjeta de Revolut no se puede tocar")
        Thread.sleep(forTimeInterval: 2)
        // Su franja visible es la de arriba (78 pt de 168): se toca a 20 pt del borde, sobre su nombre.
        card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0)).withOffset(CGVector(dx: 0, dy: 20)).tap()
    }

    /// Espera al aterrizaje y comprueba lo de siempre: la cabecera no se ve antes y la copia no se funde sin destino.
    /// `withBalance: false` (`-MiBancoDemoRevolutNoBalance`): la cabecera no tiene saldo, y se comprueba que no lo tenga.
    private func landRevolut(withBalance: Bool = true) -> [String: String] {
        let header = element("bank-header-balance")
        var seenBeforeLanding = false
        let landed = waitUntil(40) {
            if header.exists, header.isHittable, self.shell()["aterrizajesTarjeta"] == "0" { seenBeforeLanding = true }
            return self.shell()["aterrizajesTarjeta"] == "1"
        }
        XCTAssertTrue(landed, "La tarjeta no aterrizó en la cabecera: \(shell())")
        XCTAssertFalse(seenBeforeLanding, "La cabecera del banco se vio antes de que aterrizara la tarjeta")
        XCTAssertEqual(shell()["vuelosSinDestino"], "0", "La copia se fundió sin llegar a la cabecera: \(shell())")
        XCTAssertTrue(waitUntil(20) { (Int(self.pantallas()["vuelosAcabados"] ?? "") ?? 0) >= 1 },
                      "El vuelo no acabó: \(pantallas())")
        if withBalance {
            XCTAssertTrue(waitUntil(15) { header.exists && header.isHittable },
                          "Aterrizada la tarjeta, la cabecera no aparece")
        } else {
            Thread.sleep(forTimeInterval: 1)
            XCTAssertFalse(header.exists, "Revolut sin saldo enseña saldo en su cabecera")
        }
        return pantallas()
    }

    /// Vuela la tarjeta tocada (Revolut), con su rótulo (logo y nombre) a la vista en TODOS los fotogramas del vuelo.
    func testFlownCardKeepsItsFaceAllTheWay() throws {
        openRevolutFromTheFan([])
        let p = landRevolut()
        XCTAssertEqual(p["vueloBanco"], "rev", "No voló (ni se abrió) la tarjeta tocada: \(p)")
        XCTAssertGreaterThan(Int(p["vueloFotogramas"] ?? "") ?? 0, 5, "No se dibujó el vuelo: \(p)")
        XCTAssertEqual(p["vueloEnBlanco"], "0", "La tarjeta voló sin su cara (en blanco) en algunos fotogramas: \(p)")
    }

    /// Al posarse, el rótulo de la copia cae justo sobre el de la cabecera (nunca dos nombres desplazados) y su saldo
    /// pequeño ya se ha apagado (nunca a la vez que el saldo grande de la cabecera).
    func testLandingHasNoDoubleExposure() throws {
        assertLandingHasNoDoubleExposure([])
    }

    /// Cierre, ronda 2: la prueba del rótulo doble puede fallar. Con `-MiBancoDemoLandingLabelShifted` la copia se posa
    /// 4 pt por debajo del rótulo de la cabecera (un rótulo doble de verdad en el fundido cruzado). Se espera
    /// exactamente ese fallo (estricto; cualquier otro, no).
    func testLandingProbeCatchesAShiftedLabel() throws {
        let options = XCTExpectedFailure.Options()
        options.issueMatcher = { $0.compactDescription.contains("el rótulo de la copia y el de la cabecera no coinciden") }
        continueAfterFailure = true
        XCTExpectFailure("Con el rótulo desplazado, la prueba del rótulo doble tiene que fallar", options: options) {
            assertLandingHasNoDoubleExposure(["-MiBancoDemoLandingLabelShifted"])
        }
    }

    /// El desfase se mide en el primer fotograma del fundido cruzado, el que enseña a la vez los dos rótulos (cierre,
    /// ronda 2: antes se medía el último fotograma sin fundir, que podía ir en el rebote del muelle, batería 46708314450).
    /// Cierre, ronda 3: lo que se comprueba es el MAYOR desfase en todo el fundido cruzado (los dos rótulos a la vista),
    /// no una sola muestra (sonda `desfaseMax`, con su `dx` / `dy`, qué rótulo se movió y la traza).
    @discardableResult
    private func assertLandingHasNoDoubleExposure(_ extra: [String]) -> [String: String] {
        openRevolutFromTheFan(extra)
        let p = landRevolut()
        // Las cifras también en el registro de CI (pase o no la prueba), para comparar corridas.
        // Solo cifras de geometría (pt, ms, avance): nada de importes ni de nombres.
        let geometry = ["desfaseMax", "desfaseDx", "desfaseDy", "desfaseMaxEn", "desfaseRotulo", "derivaCopia",
                        "derivaCabecera", "derivaCapa", "deslizCopia", "saltoCopia", "kAlPosar", "largoRuta", "huecoAlPosar",
                        "rotuloQueSeMueve", "relojNotas", "relojPasada", "relojPasadaEnBanda", "relojKMax"]
        print("PANTALLAS-ROTULOS " + geometry.map { "\($0)=\(p[$0] ?? "-")" }.joined(separator: " "))
        let offset = Double(p["desfaseMax"] ?? "") ?? .infinity
        XCTAssertLessThanOrEqual(offset, 1.5, "Al posarse, el rótulo de la copia y el de la cabecera no coinciden: \(p)")
        XCTAssertEqual(p["saldoPequenoAlPosarse"], "0", "Al posarse, el saldo pequeño de la copia aún se ve: \(p)")
        // Cierre, ronda 3: sin cambiar un rótulo doble por un salto: la copia no salta más de 1 pt al empezar el fundido.
        let jump = Double(p["saltoCopia"] ?? "") ?? .infinity
        XCTAssertLessThanOrEqual(jump, 1.0, "Al empezar el fundido, el rótulo de la copia salta: \(p)")
        // Cierre, ronda 3: con los dos a la vista van juntos: la copia no se desliza respecto a la cabecera en el fundido
        // (batería 46748115423 y peor aterrizaje: la copia se deslizaba lo que le pilló el rebote, hasta 1,6 pt).
        // Tope 0,3 pt (arreglos, M-5): clavada, la copia solo se separa lo que se mueva la cabecera entre dos ajustes de
        // la ruta (0,0–0,1 en todas las corridas de la ronda 3); con el posado de antes en el borde de la tolerancia
        // (0,8 pt) se deslizaba 0,4 pt respecto a la cabecera, que también asienta (corrida 46879735953).
        let slide = Double(p["deslizCopia"] ?? "") ?? .infinity
        XCTAssertLessThanOrEqual(slide, 0.3,"Durante el fundido, el rótulo de la copia se desliza sobre el de la cabecera: \(p)")
        return p
    }

    /// Cierre, ronda 3: el peor caso que acepta la regla del aterrizaje (`-MiBancoDemoLandAtTheToleranceEdge`: la copia
    /// se posa pasada la llegada, en el rebote, con su rótulo en el borde de la tolerancia, como pasaba con el simulador
    /// cargado: batería 46748115423) tampoco deja dos rótulos separados en ningún fotograma del fundido.
    /// Cierre, ronda 3 (arreglos, I-1): y se comprueba que de verdad se posó en ese peor caso, pasada la llegada y en el
    /// borde de la tolerancia (0,6–0,8 pt): un aterrizaje benigno (justo al cruzar la llegada) no la deja en verde.
    /// El borde se busca saliendo de la banda, no de vuelta del pico: SwiftUI da el muelle por acabado (salta a 1) antes
    /// de que el rebote vuelva a la banda (corridas 46873078048 y 46875259571: posada en 1,0000).
    func testLandingAtTheEdgeOfTheToleranceHasNoDoubleExposure() throws {
        assertLandsAtTheEdgeOfTheTolerance(assertLandingHasNoDoubleExposure(worstLanding))
    }

    /// El peor aterrizaje: pasada la llegada, con el rótulo en el borde de la tolerancia.
    private let worstLanding = ["-MiBancoDemoLandAtTheToleranceEdge"]

    /// Cierre, ronda 3 (arreglos, I-1): la prueba del peor aterrizaje puede fallar, y por lo que debe. Con el defecto de
    /// antes de 99c4f5c (`-MiBancoDemoOldLandingSlide`: la copia no se clava al fundirse) y posada en el borde de la
    /// tolerancia, la copia se desliza sobre la cabecera con los dos a la vista. Se espera exactamente ese fallo
    /// (estricto; que no se posara en el borde, o cualquier otro, no).
    func testLandingProbeCatchesTheOldSlideAtTheEdge() throws {
        let options = XCTExpectedFailure.Options()
        options.issueMatcher = { $0.compactDescription.contains("el rótulo de la copia se desliza sobre el de la cabecera") }
        continueAfterFailure = true
        XCTExpectFailure("Con el posado de antes, en el borde de la tolerancia la copia se desliza", options: options) {
            assertLandsAtTheEdgeOfTheTolerance(
                assertLandingHasNoDoubleExposure(worstLanding + ["-MiBancoDemoOldLandingSlide"]))
        }
    }

    /// Se posó pasada la llegada (en el rebote) y con el rótulo dibujado en el borde de la tolerancia del aterrizaje.
    private func assertLandsAtTheEdgeOfTheTolerance(_ p: [String: String]) {
        let k = Double(p["kAlPosar"] ?? "") ?? 0
        XCTAssertGreaterThan(k, 1, "El peor aterrizaje no se posó pasada la llegada: \(p)")
        let gap = Double(p["huecoAlPosar"] ?? "") ?? 0
        XCTAssertTrue((0.6...0.8).contains(gap), "El peor aterrizaje no se posó en el borde de la tolerancia: \(p)")
    }

    /// Ronda 2 (N-1) y ronda 3 (R-1, R-3): al posarse, la tarjeta queda centrada en la PANTALLA (los dos márgenes
    /// iguales: ninguna esquina cortada ni hueco a un lado), casi a su ancho (nunca aplastada) y el fundido empieza en
    /// cuanto llega (sin tiempo muerto con la tarjeta quieta).
    func testLandingIsCenteredAndWithoutDeadTime() throws {
        openRevolutFromTheFan([])
        let p = landRevolut()
        assertCenteredOnScreen(p)
        let rest = Double(p["esperaAlPosar"] ?? "") ?? .infinity
        XCTAssertLessThanOrEqual(rest, 60, "Al posarse, la tarjeta se queda quieta antes del fundido (ms reales): \(p)")
    }

    /// Cierre, ronda 3 (arreglos, I-2): con «Expresivo» y a velocidad real (el muelle rebota ~3,6 % y cruza la llegada
    /// a ~110 pt/s), el fundido empieza en cuanto la copia llega: el rebote no la retrasa.
    func testExpressiveLandingIsNotDelayedByTheOvershoot() throws {
        assertExpressiveLandingWithoutDeadTime([])
    }

    /// Cierre, ronda 3 (arreglos, I-2): lo mismo cuando el bucle del vuelo no ve ningún fotograma de la banda de la
    /// tolerancia al cruzar (`-MiBancoDemoLandingMissesTheBand`): la copia no hace el rebote entero antes de posarse.
    func testExpressiveLandingIsNotDelayedWhenTheLoopMissesTheBand() throws {
        assertExpressiveLandingWithoutDeadTime(["-MiBancoDemoLandingMissesTheBand"])
    }

    /// Mismo tope que `testLandingIsCenteredAndWithoutDeadTime` (60 ms reales quieta antes del fundido).
    private func assertExpressiveLandingWithoutDeadTime(_ extra: [String]) {
        openRevolutFromTheFan(["-MiBancoMotionLevel", "expressive"] + extra, scale: "1")
        let p = landRevolut()
        // Solo cifras de geometría y de tiempo (pt, avance, ms): nada de importes ni de nombres.
        let figures = ["esperaAlPosar", "kAlPosar", "huecoAlPosar", "largoRuta", "saltoCopia", "desfaseMax", "relojNotas",
                       "relojPasada", "relojPasadaEnBanda", "relojKMax"]
        print("PANTALLAS-ROTULOS expresivo " + figures.map { "\($0)=\(p[$0] ?? "-")" }.joined(separator: " "))
        let rest = Double(p["esperaAlPosar"] ?? "") ?? .infinity
        XCTAssertLessThanOrEqual(rest, 60, "Al posarse, la tarjeta se queda quieta antes del fundido (ms reales): \(p)")
    }

    /// Ronda 3 (R-1): lo mismo con un banco sin saldo («Sin conectar»), cuya cabecera no tiene la cifra que la estiraba.
    func testLandingWithoutBalanceIsCentered() throws {
        openRevolutFromTheFan(["-MiBancoDemoRevolutNoBalance"])
        let p = landRevolut(withBalance: false)
        XCTAssertEqual(p["vueloBanco"], "rev", "No voló la tarjeta de Revolut: \(p)")
        assertCenteredOnScreen(p)
    }

    /// La prueba del posado puede fallar: con el defecto de antes (`-MiBancoDemoOldLandingSquash`, la cabecera al ancho
    /// de su texto y la escala sin límite) un banco sin saldo se posa aplastado a la izquierda.
    func testLandingProbeCatchesASquashedCard() throws {
        let options = XCTExpectedFailure.Options()
        options.issueMatcher = {
            $0.compactDescription.contains("no queda centrada en la pantalla")
                || $0.compactDescription.contains("se posa aplastada")
        }
        continueAfterFailure = true
        XCTExpectFailure("Con el posado de antes, sin saldo se aplasta a la izquierda", options: options) {
            openRevolutFromTheFan(["-MiBancoDemoRevolutNoBalance", "-MiBancoDemoOldLandingSquash"])
            assertCenteredOnScreen(landRevolut(withBalance: false))
        }
    }

    /// La prueba del tiempo muerto puede fallar: con el defecto de la ronda 1 (`-MiBancoDemoOldLandingWait`, un plazo
    /// fijo antes del fundido) la tarjeta se queda quieta al posarse.
    func testLandingProbeCatchesDeadTime() throws {
        let options = XCTExpectedFailure.Options()
        options.issueMatcher = { $0.compactDescription.contains("se queda quieta antes del fundido") }
        continueAfterFailure = true
        XCTExpectFailure("Con la espera de antes, la tarjeta se queda quieta", options: options) {
            openRevolutFromTheFan(["-MiBancoDemoOldLandingWait"])
            let p = landRevolut()
            let rest = Double(p["esperaAlPosar"] ?? "") ?? .infinity
            XCTAssertLessThanOrEqual(rest, 60, "Al posarse, la tarjeta se queda quieta antes del fundido (ms reales): \(p)")
        }
    }

    /// Centrada en la pantalla (márgenes iguales a 1,5 pt) y al menos al 85 % de su ancho (posada mide ~98 %).
    private func assertCenteredOnScreen(_ p: [String: String]) {
        let asymmetry = Double(p["asimetria"] ?? "") ?? .infinity
        XCTAssertLessThanOrEqual(asymmetry, 1.5, "Al posarse, la tarjeta no queda centrada en la pantalla: \(p)")
        let width = Double(p["anchoTarjeta"] ?? "") ?? 0
        XCTAssertGreaterThanOrEqual(width, 85, "Al posarse, la tarjeta se posa aplastada (ancho en % de la pantalla): \(p)")
    }

    /// La sonda del saldo pequeño puede fallar: con el defecto de antes (`-MiBancoDemoOldFlightBalance`, el saldo se
    /// queda a la vista) la prueba tiene que fallar por el saldo, y solo por eso.
    func testSmallBalanceProbeCanFail() throws {
        let options = XCTExpectedFailure.Options()
        options.issueMatcher = { $0.compactDescription.contains("el saldo pequeño de la copia aún se ve") }
        continueAfterFailure = true
        XCTExpectFailure("Con el saldo de antes, se ve al posarse", options: options) {
            openRevolutFromTheFan(["-MiBancoDemoOldFlightBalance"])
            let p = landRevolut()
            XCTAssertEqual(p["saldoPequenoAlPosarse"], "0", "Al posarse, el saldo pequeño de la copia aún se ve: \(p)")
        }
    }

    /// La sonda del vuelo puede fallar: con el defecto de antes (`-MiBancoDemoOldFlightFace`, la cara se apaga antes del
    /// 34 %) la prueba del vuelo tiene que fallar por la cara en blanco, y solo por eso.
    func testFlightProbeCatchesABlankFace() throws {
        let options = XCTExpectedFailure.Options()
        options.issueMatcher = { $0.compactDescription.contains("La tarjeta voló sin su cara") }
        continueAfterFailure = true
        XCTExpectFailure("Con la cara de antes, el vuelo debe salir en blanco", options: options) {
            openRevolutFromTheFan(["-MiBancoDemoOldFlightFace"])
            let p = landRevolut()
            XCTAssertEqual(p["vueloEnBlanco"], "0", "La tarjeta voló sin su cara (en blanco) en algunos fotogramas: \(p)")
        }
    }

    /// Con Reducir movimiento la tarjeta no viaja: ningún fotograma de vuelo, y el banco se abre.
    func testReduceMotionCardDoesNotTravel() throws {
        openRevolutFromTheFan(["-MiBancoReduceMotion"])
        let header = element("bank-header-balance")
        XCTAssertTrue(waitUntil(20) { header.exists && header.isHittable }, "Con Reducir movimiento no se abrió el banco")
        XCTAssertEqual(pantallas()["vueloFotogramas"], "0", "Con Reducir movimiento la tarjeta voló: \(pantallas())")
    }
}
