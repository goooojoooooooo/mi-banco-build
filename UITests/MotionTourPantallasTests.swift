import XCTest

/// Ráfagas del lote «Pantallas» (`motion-video -f tour_class=MotionTourPantallasTests`):
/// - `pantallas-vuelo`: «Tus tarjetas» se abre y la tarjeta de Revolut vuela hasta la cabecera de su banco (×10);
/// - `pantallas-vuelo-reducir`: lo mismo con Reducir movimiento (sin viaje: un fundido);
/// - `pantallas-aviso-ampliado`: la vista del aviso ampliado del tamaño que pide la extensión (×4);
/// - `pantallas-volver`: la app vuelve de segundo plano (×4).
final class MotionTourPantallasTests: MotionTourCase {
    private func openFanAndPickRevolut(name: String, extra: [String], frames: Int, every: TimeInterval) {
        launch(["-MiBancoDemoCardElements", "-MiBancoDemoCardMoment", "fan"] + extra, scale: 10)
        XCTAssertTrue(app.staticTexts["Tu dinero"].waitForExistence(timeout: 60), "Inicio no aparece")
        let layer = app.descendants(matching: .any).matching(identifier: "launch-layer").firstMatch
        let deadline = Date().addingTimeInterval(90)
        while layer.exists && Date() < deadline { Thread.sleep(forTimeInterval: 0.2) }
        // `-MiBancoDemoCardMoment fan`: tocar el segmento ya elegido («Todo») abre «Tus tarjetas» (también con Reducir
        // movimiento, donde mantener pulsada la tarjeta no la levanta).
        let todo = app.buttons.matching(NSPredicate(format: "label == %@", "Todo")).firstMatch
        XCTAssertTrue(todo.waitForExistence(timeout: 20), "Falta el segmento «Todo»")
        todo.tap()
        burst(name + "-abre", frames: 16, every: 0.25)
        let card = app.buttons["wallet-card-rev"]
        XCTAssertTrue(card.waitForExistence(timeout: 30), "Falta la tarjeta de Revolut en el abanico")
        let ready = Date().addingTimeInterval(30)
        while !card.isHittable && Date() < ready { Thread.sleep(forTimeInterval: 0.2) }
        card.tap()
        burst(name, frames: frames, every: every)
    }

    func testCardFlight() throws {
        openFanAndPickRevolut(name: "pantallas-vuelo", extra: [], frames: 48, every: 0.25)
    }

    func testCardFlightReduceMotion() throws {
        openFanAndPickRevolut(name: "pantallas-vuelo-reducir", extra: ["-MiBancoReduceMotion"], frames: 16, every: 0.25)
    }

    func testExpandedAlert() throws {
        launch(["-MiBancoDemoExpandedAlert"], scale: 4)
        burst("pantallas-aviso-ampliado", frames: 16, every: 0.25)
        XCTAssertTrue(app.staticTexts["Prueba"].waitForExistence(timeout: 10), "El aviso ampliado no enseña el comercio")
    }

    func testReturnFromBackground() throws {
        launch([], scale: 4)
        XCTAssertTrue(app.staticTexts["Tu dinero"].waitForExistence(timeout: 60), "Inicio no aparece")
        Thread.sleep(forTimeInterval: 4)
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 2)
        app.activate()
        burst("pantallas-volver", frames: 16, every: 0.2)
    }
}
