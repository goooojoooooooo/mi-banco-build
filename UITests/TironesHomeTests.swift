import XCTest

/// Tirones: abrir Inicio tras el bloqueo con el libro grande (1.500+ movimientos en 8 meses, remunerada e inversiones) y
/// las consultas a bancos que llegan mientras Inicio se monta, como en el iPhone del dueño. Mide con la sonda de DEBUG
/// (`perf-probe`): cuántas veces se rehace la instantánea tras desbloquear, cuánto ocupa cada una el hilo principal y el
/// peor hueco entre fotogramas en los 3 s siguientes. Las cifras del simulador no son las del iPhone (y esta compilación
/// es de depuración, más lenta): los topes separan «rehecha en el hilo principal en plena entrada» de «rehecha aparte y
/// publicada una vez».
final class TironesHomeTests: XCTestCase {
    var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func pairs(_ text: String) -> [String: String] {
        var out: [String: String] = [:]
        for pair in text.split(separator: ";") {
            let parts = pair.split(separator: "=", maxSplits: 1)
            if parts.count == 2 { out[String(parts[0])] = String(parts[1]) }
        }
        return out
    }

    private func waitUntil(_ timeout: TimeInterval, _ condition: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.25)
        }
        return condition()
    }

    /// Bloqueo → Inicio con el libro grande y las consultas de la apertura; devuelve la sonda ya cerrada.
    private func openHomeAfterUnlock(bigLedger: Bool = true, extra: [String] = []) -> [String: String] {
        app = XCUIApplication()
        app.launchArguments = ["-MiBancoDemo", "-MiBancoDemoPerfProbe", "-MiBancoDemoOpenSync",
                               "-MiBancoDemoLock", "-AppleLanguages", "(es)", "-AppleLocale", "es_ES"]
            + (bigLedger ? ["-MiBancoDemoBigLedger"] : []) + extra
        app.launch()
        // El bloqueo de demo se quita solo a los ~4 s y la sonda se cierra 3 s después del montaje.
        XCTAssertTrue(app.staticTexts["Tu dinero"].waitForExistence(timeout: 40), "Inicio no aparece tras el bloqueo")
        let probe = app.descendants(matching: .any).matching(identifier: "perf-probe").firstMatch
        XCTAssertTrue(waitUntil(60) { probe.exists && ((probe.value as? String) ?? "").hasPrefix("listo=1") },
                      "La sonda de tirones no se cerró: «\((probe.value as? String) ?? "-")»")
        return pairs((probe.value as? String) ?? "")
    }

    /// Referencia (sin topes): lo mismo con el libro pequeño de las capturas, para separar lo que cuesta el volumen de
    /// datos de lo que cuesta la entrada en sí en este simulador.
    func testElLibroPequenoComoReferencia() throws {
        let p = openHomeAfterUnlock(bigLedger: false)
        print("TIRONES-UI-PEQUENO " + p.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " "))
        XCTAssertEqual(p["listo"], "1")
    }

    /// Referencia (sin topes), ronda 2: la misma entrada con el muestreador de pilas del hilo principal
    /// (`-MiBancoDemoHangSampler`): qué llamadas ocupan los huecos más largos tras desbloquear.
    func testInicioTrasElBloqueoConPilasComoReferencia() throws {
        let p = openHomeAfterUnlock(extra: ["-MiBancoDemoHangSampler"])
        print("TIRONES-UI-PILAS " + p.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " "))
        let hangs = app.descendants(matching: .any).matching(identifier: "perf-hangs").firstMatch
        XCTAssertTrue(hangs.waitForExistence(timeout: 10), "Falta el elemento de las pilas")
        print("TIRONES-UI-PILAS-HUECOS " + ((hangs.value as? String) ?? "-"))
        XCTAssertEqual(p["listo"], "1")
    }

    /// Ronda 1, C1: una consulta a un banco termina (su relectura aparte lee el almacén aún SIN el pago) y 50 ms después
    /// llega un pago con la app abierta. Al final el pago tiene que estar en el libro, en la lista y con «Te quedan»: la
    /// relectura vieja nunca puede tapar la llegada.
    func testCarreraUnaLlegadaEnPlenaRelecturaNoSePierde() throws {
        let p = openHomeAfterUnlock(extra: ["-MiBancoDemoRaceArrival"])
        let summary = p.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
        print("TIRONES-UI-LLEGADA " + summary)
        XCTAssertEqual(p["llegada"], "libro,lista,teQuedan", "La llegada en plena relectura: \(summary)")
    }

    /// Tras desbloquear (con dos consultas a bancos que cambian el libro mientras Inicio se monta): la instantánea se
    /// rehace UNA vez, fuera del hilo principal, y ningún fotograma se queda colgado.
    func testInicioTrasElBloqueoNoDaTirones() throws {
        let p = openHomeAfterUnlock()
        let summary = p.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
        let attachment = XCTAttachment(string: summary)
        attachment.name = "Sonda de tirones"
        attachment.lifetime = .keepAlways
        add(attachment)
        // Las cifras también en el registro de CI (pase o no la prueba), para comparar antes y después.
        print("TIRONES-UI " + summary)
        let builds = Int(p["reconstrucciones"] ?? "") ?? -1
        let mainMax = Int(p["principalMaxMs"] ?? "") ?? -1
        let worstGap = Int(p["peorHuecoMs"] ?? "") ?? -1
        XCTAssertTrue((0...1).contains(builds), "Instantáneas rehechas tras desbloquear (tope 1): \(summary)")
        XCTAssertTrue((0...8).contains(mainMax), "Hilo principal por reconstrucción (tope 8 ms): \(summary)")
        // Ronda 1 (m4): tope de vuelta a 170 ms. Con el arreglo de la carcasa (fin del fundido y del vuelo sin recorrer Inicio)
        // el peor hueco medido fue de ~120 ms, dentro del destapado de la barra de pestañas (también con el libro pequeño);
        // en rojo, con el libro grande, el peor fue de 1.362 ms.
        XCTAssertTrue((0...170).contains(worstGap), "Peor hueco entre fotogramas en la entrada (tope 170 ms): \(summary)")
        // Con el hilo principal libre, en 3 s caben unos 180 fotogramas a 60 Hz (en rojo salieron 18).
        XCTAssertGreaterThan(Int(p["fotogramas"] ?? "") ?? 0, 100, "Fotogramas medidos en 3 s: \(summary)")
    }
}
