import XCTest

/// Tirones 2, diagnóstico (temporal, sin topes): abre Gasto y la pantalla del banco DOS veces con el muestreador de pilas
/// del hilo principal (`-MiBancoDemoHangSampler`) y deja en el registro qué llamadas ocupan cada hueco (`TIRONES2 pila …`).
/// Sirve para saber la causa antes de arreglarla; no es una prueba de la batería.
final class TironesDiagnosticoTests: XCTestCase {
    var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = true
    }

    private func launch(_ extra: [String]) {
        app = XCUIApplication()
        app.launchArguments = ["-MiBancoDemo", "-MiBancoDemoBigLedger", "-MiBancoDemoPerfJourneys",
                               "-MiBancoDemoHangSampler"] + extra + ["-AppleLanguages", "(es)", "-AppleLocale", "es_ES"]
        app.launch()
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

    private func journeyCount() -> Int {
        let text = (element("perf-journeys").value as? String) ?? ""
        guard text.hasPrefix("n=") else { return -1 }
        return Int(text.dropFirst(2).prefix { $0.isNumber }) ?? -1
    }

    private func measure(_ name: String, _ action: () -> Void) {
        XCTAssertTrue(waitUntil(10) { self.journeyCount() >= 0 }, "Falta la sonda de recorridos")
        let before = journeyCount()
        action()
        XCTAssertTrue(waitUntil(20) { self.journeyCount() > before }, "«\(name)»: la ventana de medida no se cerró")
        let text = (element("perf-journeys").value as? String) ?? ""
        let entry = text.components(separatedBy: " | ").first { $0.hasPrefix("\(before + 1):") } ?? "-"
        print("TIRONES2 diag \(name): \(entry)")
        let hangs = (element("perf-hangs").value as? String) ?? ""
        let stack = hangs.components(separatedBy: " || ").first { $0.hasPrefix("\(before + 1):") } ?? "-"
        for (i, part) in stack.components(separatedBy: " %% ").enumerated() {
            print("TIRONES2 pila \(name) [\(i)]: \(part)")
        }
    }

    func testGastoDosVeces() throws {
        launch([])
        XCTAssertTrue(app.staticTexts["Tu dinero"].waitForExistence(timeout: 30), "Inicio no aparece")
        let gasto = app.tabBars.buttons["Gasto"]
        let inicio = app.tabBars.buttons["Inicio"]
        XCTAssertTrue(gasto.waitForExistence(timeout: 10))
        measure("gasto 1") { gasto.tap() }
        measure("inicio") { inicio.tap() }
        measure("gasto 2") { gasto.tap() }
    }

    func testBancoDosVeces() throws {
        launch(["-MiBancoDemoCardMoment", "fan"])
        XCTAssertTrue(app.staticTexts["Tu dinero"].waitForExistence(timeout: 30), "Inicio no aparece")
        for round in 1...2 {
            let todo = app.buttons.matching(NSPredicate(format: "label == %@", "Todo")).firstMatch
            XCTAssertTrue(todo.waitForExistence(timeout: 20), "Falta el segmento «Todo»")
            measure("abanico \(round)") { todo.tap() }
            let card = app.buttons["wallet-card-rev"]
            XCTAssertTrue(waitUntil(20) { card.exists && card.isHittable }, "La tarjeta de Revolut no se puede tocar")
            measure("banco \(round)") {
                card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0)).withOffset(CGVector(dx: 0, dy: 20)).tap()
            }
            let back = app.buttons["bank-over-home-back"]
            XCTAssertTrue(back.waitForExistence(timeout: 20), "No se abrió la pantalla del banco")
            measure("volver \(round)") { back.tap() }
        }
    }
}
