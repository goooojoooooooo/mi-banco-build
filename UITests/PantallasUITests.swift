import XCTest

/// Tres fallos que el dueño vio en su iPhone (lote «Pantallas»):
/// - al mantener pulsado un aviso de Onyx (en la app o en la pantalla bloqueada) salía una plataforma VACÍA: la vista del
///   aviso ampliado tiene que pedir un alto con sentido (`-MiBancoDemoExpandedAlert`, la misma vista y la misma medida
///   que la extensión);
/// - al abrir un banco desde «Tus tarjetas», la tarjeta que vuela se quedaba sin cara (en blanco) y había fotogramas sin
///   nada: se le tienen que ver el logo y el nombre en cada fotograma del vuelo;
/// - con Reducir movimiento la tarjeta no viaja.
/// Sondas: `pantallas-probe` («vueloFotogramas=…;vueloEnBlanco=…;vuelosAcabados=…;avisoAlto=…») y `launch-probe`.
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

    /// La plataforma del aviso ampliado del iPhone se quedaba en la proporción inicial (0,6) y vacía: la extensión no
    /// llegaba a dibujar. La medida del contenido tiene que ser un alto normal (ni cero, ni infinito, ni disparatado) y
    /// el aviso tiene que verse con su comercio.
    func testExpandedAlertAsksForASaneHeight() throws {
        launch(["-MiBancoDemoExpandedAlert"])
        XCTAssertTrue(element("pantallas-probe").waitForExistence(timeout: 30), "Falta la sonda del aviso ampliado")
        XCTAssertTrue(waitUntil(20) { self.pantallas()["avisoAlto"] != "-" }, "El aviso no se midió: \(pantallas())")
        let raw = pantallas()["avisoAlto"] ?? ""
        let height = Double(raw)
        XCTAssertNotNil(height, "La medida del aviso ampliado no es un alto: «\(raw)»")
        if let height {
            XCTAssertGreaterThanOrEqual(height, 150, "El aviso ampliado pide un alto demasiado pequeño: \(raw)")
            XCTAssertLessThanOrEqual(height, 900, "El aviso ampliado pide un alto disparatado: \(raw)")
        }
        let merchant = app.staticTexts["Prueba"]
        XCTAssertTrue(merchant.waitForExistence(timeout: 10), "El aviso ampliado no enseña el comercio")
        XCTAssertTrue(waitUntil(10) { merchant.isHittable }, "El comercio del aviso ampliado no está a la vista")
    }

    /// Abre «Tus tarjetas» (a ×10) y toca la tarjeta de Revolut.
    private func openRevolutFromTheFan(_ extra: [String]) {
        launch(["-MiBancoDemoCardElements", "-MiBancoDemoHomeProbes", "-MiBancoDemoCardMoment", "fan",
                "-MiBancoMotionScale", "10"] + extra)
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
        card.tap()
    }

    /// La copia que vuela enseña su cara (logo y nombre) en TODOS los fotogramas del vuelo: nunca una tarjeta en blanco
    /// ni un hueco sin nada entre la cara y el fondo. Y sigue aterrizando como antes: la cabecera del banco no se ve
    /// antes de que se pose la tarjeta y la copia no se funde sin destino.
    func testFlownCardKeepsItsFaceAllTheWay() throws {
        openRevolutFromTheFan([])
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
        let p = pantallas()
        XCTAssertGreaterThan(Int(p["vueloFotogramas"] ?? "") ?? 0, 5, "No se dibujó el vuelo: \(p)")
        XCTAssertEqual(p["vueloEnBlanco"], "0", "La tarjeta voló sin su cara (en blanco) en algunos fotogramas: \(p)")
        XCTAssertTrue(waitUntil(15) { header.exists && header.isHittable }, "Aterrizada la tarjeta, la cabecera no aparece")
    }

    /// Con Reducir movimiento la tarjeta no viaja: ningún fotograma de vuelo, y el banco se abre igual.
    func testReduceMotionCardDoesNotTravel() throws {
        openRevolutFromTheFan(["-MiBancoReduceMotion"])
        let header = element("bank-header-balance")
        XCTAssertTrue(waitUntil(20) { header.exists && header.isHittable }, "Con Reducir movimiento no se abrió el banco")
        XCTAssertEqual(pantallas()["vueloFotogramas"], "0", "Con Reducir movimiento la tarjeta voló: \(pantallas())")
    }
}
