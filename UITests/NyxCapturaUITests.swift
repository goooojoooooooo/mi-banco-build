import XCTest

/// Unión Nyx + seguridad (I-1): una respuesta de Nyx que ya está en pantalla obedece al ojo efectivo EN CUANTO cambia.
/// Si la pantalla empieza a grabarse (o a duplicarse) con la hoja abierta, el nombre de una persona y la cifra se van de
/// la respuesta; al acabar la grabación, vuelven tal cual. La grabación se simula con `-MiBancoDemoCaptureSwitch`, que
/// cambia el rasgo de captura de la escena (el mismo camino que una grabación de verdad), con la hoja ya abierta.
/// El dueño no tiene ningún control del ojo dentro de la hoja (el de Inicio y el de Ajustes quedan debajo), así que el
/// único cambio del ojo con la hoja abierta es el de la grabación.
final class NyxCapturaUITests: XCTestCase {
    var app: XCUIApplication!

    /// El nombre inventado del pago grande de la demo (`-MiBancoDemoNyxPerson`) y su importe (600,00 €).
    private let personName = "Nombre Inventado"
    private let amountDigits = "600"

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-MiBancoDemo", "-MiBancoDemoNyx", "seen-list", "-MiBancoDemoNyxPerson",
                               "-MiBancoDemoCaptureSwitch", "-AppleLanguages", "(es)", "-AppleLocale", "es_ES"]
        app.launch()
    }

    private func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    /// Espera a que se cumpla una condición (la comprueba hasta el plazo; nunca espera un tiempo fijo en su lugar).
    private func waitUntil(_ timeout: TimeInterval = 12, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.15))
        }
        return condition()
    }

    private func openNyx() {
        let nyx = app.buttons["nyx-button"]
        XCTAssertTrue(nyx.waitForExistence(timeout: 20), "Falta nyx-button")
        nyx.tap()
        XCTAssertTrue(element("nyx-sheet-title").waitForExistence(timeout: 8), "No se abrió la hoja de Nyx")
    }

    private func ask(_ question: String) {
        let field = app.textFields["assistant-question-field"]
        let scroller = app.scrollViews["briefing-scroll"].exists ? app.scrollViews["briefing-scroll"] : app.scrollViews.firstMatch
        for _ in 0..<8 where !(field.exists && field.isHittable) {
            scroller.swipeUp()
        }
        XCTAssertTrue(field.waitForExistence(timeout: 8), "Falta el campo Pregúntame")
        field.tap()
        field.typeText(question)
        let send = app.buttons["assistant-send"]
        XCTAssertTrue(send.waitForExistence(timeout: 5), "Falta el botón Preguntar")
        send.tap()
    }

    private func answerCardText() -> String {
        let card = element("assistant-answer-card")
        guard card.exists else { return "" }
        let children = card.descendants(matching: .any)
        var labels: [String] = []
        for i in 0..<children.count {
            let label = children.element(boundBy: i).label
            if !label.isEmpty { labels.append(label) }
        }
        return labels.joined(separator: " ")
    }

    /// Cuántos elementos de toda la pantalla dicen el nombre (en su etiqueta o en su valor).
    private func elementsNamingPerson() -> Int {
        let predicate = NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", "Inventado", "Inventado")
        return app.descendants(matching: .any).matching(predicate).count
    }

    private func captureSwitch() -> XCUIElement {
        let control = element("demo-capture-switch")
        XCTAssertTrue(control.waitForExistence(timeout: 6), "Falta el interruptor de grabación simulada de la hoja")
        return control
    }

    private func switchValue() -> String { (element("demo-capture-switch").value as? String) ?? "" }

    func testElNombreYLaCifraSeVanAlEmpezarLaGrabacionConLaHojaAbiertaYVuelvenAlAcabar() throws {
        openNyx()
        XCTAssertTrue(waitUntil { self.switchValue().contains("ojo=abierto") }, "La hoja no empieza con el ojo abierto: \(switchValue())")

        ask("¿Qué has visto?")
        XCTAssertTrue(waitUntil {
            let text = self.answerCardText()
            return text.contains(self.personName) && text.contains(self.amountDigits)
        }, "Con el ojo abierto, la respuesta no nombra a la persona con su importe: \(answerCardText())")

        // Empieza la grabación con la hoja (y la respuesta) en pantalla.
        captureSwitch().tap()
        XCTAssertTrue(waitUntil { self.switchValue().contains("grabando=si") && self.switchValue().contains("ojo=cerrado") },
                      "La grabación no llegó a la hoja abierta: \(switchValue())")
        XCTAssertTrue(waitUntil { self.answerCardText().contains("Esto es lo que he visto") },
                      "La respuesta desapareció al empezar la grabación: \(answerCardText())")
        let recorded = answerCardText()
        XCTAssertFalse(recorded.contains("Nombre") || recorded.contains("Inventado"),
                       "Grabando, la respuesta sigue diciendo el nombre: \(recorded)")
        XCTAssertFalse(recorded.contains(where: \.isNumber), "Grabando, la respuesta lleva cifras: \(recorded)")
        XCTAssertEqual(elementsNamingPerson(), 0, "Grabando, el nombre sigue en algún sitio de la pantalla")

        // Acaba la grabación: el dueño vuelve a ver lo que habría visto.
        captureSwitch().tap()
        XCTAssertTrue(waitUntil { self.switchValue().contains("grabando=no") && self.switchValue().contains("ojo=abierto") },
                      "La grabación no acabó en la hoja: \(switchValue())")
        XCTAssertTrue(waitUntil {
            let text = self.answerCardText()
            return text.contains(self.personName) && text.contains(self.amountDigits)
        }, "Al acabar la grabación, el nombre y el importe no vuelven: \(answerCardText())")
    }
}
