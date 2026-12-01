import XCTest

/// Saldo 2 ronda 1: la nota de Ajustes › Bancos que dice al dueño cómo se pone al día cada banco. Demo con reloj fijo
/// (`-MiBancoDemoRefreshNote`): Revolut se actualiza al abrir; imagin es un banco limitado (4 consultas al día).
final class BankRefreshNoteUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launch(_ variant: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-MiBancoDemo", "-MiBancoDemoScreen", "ajustes", "-MiBancoDemoBanks",
                               "-MiBancoDemoRefreshNote", variant, "-AppleLanguages", "(es)", "-AppleLocale", "es_ES"]
        app.launch()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for name in ["Permitir", "Allow"] {
            let b = springboard.alerts.buttons[name]
            if b.waitForExistence(timeout: 2) { b.tap(); break }
        }
        return app
    }

    /// El texto se ve y VoiceOver lo lee dentro de la fila del banco.
    private func assertNote(_ app: XCUIApplication, bank: String, _ text: String, file: StaticString = #filePath, line: UInt = #line) {
        let row = app.buttons["settings-bank-\(bank)"]
        XCTAssertTrue(row.waitForExistence(timeout: 15), "Falta la fila de \(bank)", file: file, line: line)
        XCTAssertTrue(
            // Con predicado: XCUITest no acepta un identificador de más de 128 caracteres.
            app.staticTexts.matching(NSPredicate(format: "label == %@", text)).firstMatch.waitForExistence(timeout: 10),
            "No se ve la nota de \(bank): \(text)", file: file, line: line)
        XCTAssertTrue(row.label.contains(text), "VoiceOver no lee la nota de \(bank). Lee: \(row.label)", file: file, line: line)
    }

    func testLimitedBankSaysWhenTheNextOpenWillRefresh() {
        let app = launch("limited")
        assertNote(app, bank: "rev", "Se actualiza al abrir la app")
        assertNote(app, bank: "ima",
                   "Este banco solo deja 4 consultas al día. Onyx consulta al abrir cada pocas horas; la próxima, a partir de las 16:30. Puedes actualizar a mano cuando quieras.")
    }

    func testLimitedBankWithTheFourUsedSaysWhenItCanBeRefreshedAgain() {
        let app = launch("full")
        assertNote(app, bank: "rev", "Se actualiza al abrir la app")
        assertNote(app, bank: "ima",
                   "Este banco solo deja 4 consultas al día y ya se han hecho las 4. La próxima, a partir de mañana a las 08:00, al abrir la app o a mano.")
    }

    func testLimitedBankWithTheFourUsedAndDifferentTimesForHandAndOpen() {
        let app = launch("fullSplit")
        assertNote(app, bank: "ima",
                   "Este banco solo deja 4 consultas al día y ya se han hecho las 4. Podrás actualizar a mano a partir de mañana a las 09:00; al abrir la app, a partir de mañana a las 10:00.")
    }

    func testLimitedBankWhoseNextOpenIsTomorrow() {
        let app = launch("tomorrow")
        assertNote(app, bank: "ima",
                   "Este banco solo deja 4 consultas al día. Onyx consulta al abrir cada pocas horas; la próxima, a partir de mañana a las 08:00. Puedes actualizar a mano cuando quieras.")
    }

    func testLimitedBankThatWillRefreshOnTheNextOpen() {
        let app = launch("now")
        assertNote(app, bank: "ima",
                   "Este banco solo deja 4 consultas al día. Onyx consulta al abrir cada pocas horas; la próxima, en cuanto vuelvas a abrir la app. Puedes actualizar a mano cuando quieras.")
    }
}
