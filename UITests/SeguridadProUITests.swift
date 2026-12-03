import XCTest

/// Seguridad como en las apps profesionales (estudio de seguridad pro):
/// - C-1: la guía aconseja descargar «En mi iPhone» y, tras guardar la clave, pide borrar el `.pem` (con el nombre del
///   archivo) antes de conectar; Ajustes lo recuerda una vez a quien ya conectó.
/// - C-3: Ajustes › Avisos avisa cuando las previsualizaciones están en «Siempre».
/// - C-4: con el bloqueo de la app delante, un aviso no sale como banner.
/// - C-6: mientras se graba o se duplica la pantalla, los importes se dibujan como con el ojo cerrado.
final class SeguridadProUITests: XCTestCase {
    var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launch(_ extra: [String]) {
        app = XCUIApplication()
        app.launchArguments = ["-MiBancoDemo"] + extra + ["-AppleLanguages", "(es)", "-AppleLocale", "es_ES"]
        app.launch()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for name in ["Permitir", "Allow"] {
            let b = springboard.alerts.buttons[name]
            if b.waitForExistence(timeout: 2) { b.tap(); break }
        }
    }

    private func any(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func text(containing fragment: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", fragment)).firstMatch
    }

    private func probe() -> String {
        (any("security-probe").value as? String) ?? ""
    }

    private func waitUntil(_ timeout: TimeInterval, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return condition()
    }

    private func openGuideStepFour() {
        XCTAssertTrue(app.staticTexts["Paso 1 de 4"].waitForExistence(timeout: 15), "No se abrió la guía de conexión")
        let next = app.buttons["guide-next"]
        for step in 2...4 {
            next.tap()
            XCTAssertTrue(app.staticTexts["Paso \(step) de 4"].waitForExistence(timeout: 5), "No llegó al paso \(step)")
        }
    }

    // MARK: - C-1

    func testGuiaAconsejaDescargarEnElIPhone() {
        launch(["-MiBancoDemoScreen", "ajustes", "-MiBancoDemoGuide"])
        XCTAssertTrue(app.staticTexts["Paso 1 de 4"].waitForExistence(timeout: 15))
        app.buttons["guide-next"].tap()
        XCTAssertTrue(app.staticTexts["Paso 2 de 4"].waitForExistence(timeout: 5))
        XCTAssertTrue(text(containing: "«En mi iPhone»").waitForExistence(timeout: 5),
                      "El paso 2 debe aconsejar las descargas de Safari «En mi iPhone» antes de registrar")
    }

    func testGuardarClavePideBorrarElPemYSePuedeBorrarConConfirmacion() {
        launch(["-MiBancoDemoScreen", "ajustes", "-MiBancoDemoGuide", "-MiBancoDemoGuideKey"])
        openGuideStepFour()
        let save = app.buttons["Guardar"]
        XCTAssertTrue(save.waitForExistence(timeout: 6))
        save.tap()

        XCTAssertTrue(any("guide-key-cleanup").waitForExistence(timeout: 8), "Tras guardar falta el paso de borrar el .pem")
        XCTAssertTrue(text(containing: "demo-clave.pem").exists, "El paso de borrado debe nombrar el archivo elegido")
        XCTAssertTrue(text(containing: "Eliminados recientemente").exists, "Falta «Eliminados recientemente»")
        XCTAssertFalse(app.buttons["Conectar Revolut"].exists, "El paso de borrado no se puede saltar en silencio")

        let delete = app.buttons["guide-key-delete"]
        XCTAssertTrue(delete.waitForExistence(timeout: 5), "Falta el botón para borrar el archivo")
        delete.tap()
        let confirm = app.buttons["guide-key-delete-confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "Borrar el archivo debe pedir confirmación")
        XCTAssertFalse(text(containing: "Borrado de Archivos").exists, "Se borró antes de confirmar")
        confirm.tap()
        XCTAssertTrue(text(containing: "Borrado de Archivos").waitForExistence(timeout: 8), "Falta la comprobación de que se borró")

        let done = app.buttons["guide-key-cleanup-done"]
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        done.tap()
        XCTAssertTrue(app.buttons["Conectar Revolut"].waitForExistence(timeout: 8), "Tras el borrado deben salir los botones de conexión")
        XCTAssertFalse(any("guide-key-cleanup").exists)
    }

    func testRecordatorioDelPemEnAjustesSeDescartaUnaVez() {
        launch(["-MiBancoDemoScreen", "ajustes", "-MiBancoDemoBanks", "-MiBancoDemoKeyFileReminder"])
        let reminder = any("settings-key-file-reminder")
        XCTAssertTrue(reminder.waitForExistence(timeout: 15), "Falta el recordatorio de borrar el .pem")
        XCTAssertTrue(text(containing: "Eliminados recientemente").exists)
        let ok = app.buttons["settings-key-file-reminder-ok"]
        XCTAssertTrue(ok.waitForExistence(timeout: 5))
        ok.tap()
        XCTAssertTrue(waitUntil(5) { !reminder.exists }, "El recordatorio no se fue al descartarlo")
    }

    func testSinRecordatorioSinLaBanderaDeDemo() {
        launch(["-MiBancoDemoScreen", "ajustes", "-MiBancoDemoBanks"])
        XCTAssertTrue(app.buttons["settings-bank-rev"].waitForExistence(timeout: 15))
        XCTAssertFalse(any("settings-key-file-reminder").exists)
    }

    // MARK: - C-3

    func testPrevisualizacionesSiempreAvisaEnAjustes() {
        launch(["-MiBancoDemoScreen", "ajustes", "-MiBancoDemoPreviewsAlways"])
        XCTAssertTrue(any("settings-previews-warning").waitForExistence(timeout: 15),
                      "Con previsualizaciones «Siempre» Ajustes › Avisos debe avisar")
        XCTAssertTrue(text(containing: "Si está desbloqueado").exists, "Debe recomendar «Si está desbloqueado»")
        XCTAssertTrue(app.buttons["settings-previews-open"].exists, "Falta el enlace a los ajustes de avisos del sistema")
    }

    func testPrevisualizacionesSinSiempreNoAvisa() {
        launch(["-MiBancoDemoScreen", "ajustes"])
        XCTAssertTrue(app.buttons["settings-alerts-guide"].waitForExistence(timeout: 15))
        XCTAssertFalse(any("settings-previews-warning").exists)
    }

    // MARK: - C-4

    func testConElBloqueoDelanteNoHayBanner() {
        launch(["-MiBancoDemoLock", "-MiBancoDemoLockSeconds", "10", "-MiBancoDemoSecurityProbe"])
        XCTAssertTrue(any("security-probe").waitForExistence(timeout: 10), "Falta la sonda de seguridad")
        XCTAssertTrue(waitUntil(5) { probe().contains("avisoBanner=no") }, "Con el bloqueo delante salió banner: \(probe())")
        XCTAssertTrue(waitUntil(40) { probe().contains("avisoBanner=si") }, "Ya desbloqueada debe volver el banner: \(probe())")
    }

    // MARK: - C-6

    func testGrabandoLaPantallaLosImportesSeTapan() {
        launch(["-MiBancoDemoCardElements", "-MiBancoDemoCapture", "-MiBancoDemoCaptureEnds", "12",
                "-MiBancoDemoSecurityProbe"])
        let hidden = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@ AND label ENDSWITH %@", "importe oculto", " de 4")).firstMatch
        XCTAssertTrue(hidden.waitForExistence(timeout: 10), "Mientras se graba, la cifra debe estar tapada")
        XCTAssertTrue(waitUntil(3) { probe().contains("ojoGuardado=abierto") && probe().contains("ojo=cerrado") },
                      "El ojo guardado no debe cambiar: \(probe())")
        XCTAssertTrue(waitUntil(30) { probe().contains("ojo=abierto") }, "Al acabar la grabación el ojo no volvió: \(probe())")
        let shown = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@ AND label ENDSWITH %@", "euros", " de 4")).firstMatch
        XCTAssertTrue(shown.waitForExistence(timeout: 10), "Al acabar la grabación vuelven las cifras")
    }
}
