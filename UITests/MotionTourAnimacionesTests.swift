import XCTest

/// Ráfagas visuales de «Animaciones que aportan» (`motion-video -f tour_class=MotionTourAnimacionesTests`):
/// - 1 · Un movimiento llega con la pantalla de un banco abierta: la fila cae con su fondo; y, con la hoja acoplada,
///   el saldo del título pequeño rueda.
/// - 2 · La cifra de la remunerada rueda tras guardar en su hoja, con el ✓.
/// - 4 · Nyx escuchando: las barras compactas junto al micrófono siguen la voz (simulada).
/// - 5 · El sello de Avisos vacío y «Nada nuevo que importar» trazan su ✓.
final class MotionTourAnimacionesTests: MotionTourCase {

    @MainActor
    private func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    @MainActor
    private func openBank(_ id: String, _ extra: [String]) {
        launch(["-MiBancoDemoScreen", "ajustes", "-MiBancoDemoBanks"] + extra, scale: 2)
        let row = app.buttons["settings-bank-\(id)"]
        XCTAssertTrue(row.waitForExistence(timeout: 20), "Falta la fila del banco en Ajustes")
        row.tap()
        XCTAssertTrue(element("bank-movements-title").waitForExistence(timeout: 10), "No se abrió la pantalla del banco")
    }

    /// 1 · La fila nueva cae en la lista del banco (la llegada sale a los 3 s de abrir la pantalla).
    @MainActor
    func testBancoLlegada() throws {
        openBank("ima", ["-MiBancoDemoAnimBankArrival", "3"])
        Thread.sleep(forTimeInterval: 2.2)
        burst("animaciones-banco-llegada", frames: 24, every: 0.25)
    }

    /// 1 · Con la hoja acoplada, el saldo del título pequeño rueda al llegar el movimiento.
    @MainActor
    func testBancoTituloPequeno() throws {
        openBank("ima", ["-MiBancoDemoAnimBankArrival", "1", "-MiBancoDemoAnimBankArrivalDocked"])
        let mini = element("bank-mini-title")
        for _ in 0..<3 where !mini.exists {
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.70))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: 70, thenHoldForDuration: 0.7)
            _ = mini.waitForExistence(timeout: 4)
        }
        XCTAssertTrue(mini.exists, "La hoja no se acopló")
        burst("animaciones-banco-titulo", frames: 20, every: 0.25)
    }

    /// 2 · Guardar un saldo nuevo: la hoja baja y la cifra rueda con su ✓.
    @MainActor
    func testRemunerada() throws {
        launch(["-MiBancoDemoSavings", "-MiBancoDemoToday", "2026-11-18", "-MiBancoDemoScreen", "ajustes"], scale: 2)
        let row = app.buttons["settings-savings"]
        for _ in 0..<6 where !(row.exists && row.isHittable) { app.swipeUp() }
        XCTAssertTrue(row.isHittable, "Falta la fila de la remunerada")
        row.tap()
        let balance = app.textFields["savings-balance-field"]
        XCTAssertTrue(balance.waitForExistence(timeout: 5), "No se abrió la hoja")
        balance.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.5)).tap()
        balance.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 16) + "6000")
        app.buttons["savings-save"].tap()
        burst("animaciones-remunerada", frames: 20, every: 0.25)
    }

    /// 4 · Nyx escuchando: 2 s callado (barras bajas) y luego la voz.
    @MainActor
    func testNyxEscuchando() throws {
        launch(["-MiBancoDemoScreen", "ajustes", "-MiBancoDemoNyxVoiceLevel"], scale: 2)
        let nyx = app.buttons["nyx-button"]
        XCTAssertTrue(nyx.waitForExistence(timeout: 30), "Falta nyx-button")
        nyx.tap()
        let mic = app.buttons["nyx-mic"]
        for _ in 0..<8 where !(mic.exists && mic.isHittable) { app.swipeUp() }
        XCTAssertTrue(mic.isHittable, "Falta nyx-mic")
        mic.tap()
        burst("animaciones-nyx-escucha", frames: 24, every: 0.25)
    }

    /// 5 · Avisos sin novedades: el sello traza su ✓.
    @MainActor
    func testSelloAvisos() throws {
        launch(["-MiBancoDemoScreen", "avisos", "-MiBancoDemoAnimNoInsights"], scale: 2)
        burst("animaciones-sello-avisos", frames: 16, every: 0.25)
    }

    /// 5 · «Nada nuevo que importar» traza su ✓ cuando llegan las acciones.
    @MainActor
    func testNadaNuevo() throws {
        launch(["-MiBancoDemoScreen", "ajustes", "-MiBancoDemoImport", "-MiBancoDemoAnimNothingNew"], scale: 2)
        XCTAssertTrue(app.buttons["import-confirm"].waitForExistence(timeout: 20), "Falta la vista previa")
        burst("animaciones-nada-nuevo", frames: 16, every: 0.25)
    }
}
