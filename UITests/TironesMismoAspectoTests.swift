import XCTest

/// Tirones 2, ronda 2: lo que se cambió para que no cueste se ve igual que antes.
///
/// Regla 2: el gráfico del mes de Gasto, dibujado a mano, se ve como el de Swift Charts. Se abre Gasto
/// dos veces por caso (con `-MiBancoDemoChartReference`, el de antes; sin él, el de ahora) y se compara:
/// - dónde quedan las etiquetas de importe (en la imagen: cada línea de texto clara de la columna de la derecha): a 1 pt
///   como mucho;
/// - lo que dice VoiceOver (un solo elemento, la misma etiqueta y el mismo valor);
/// - la imagen del gráfico ya quieto (cuántos píxeles cambian; las dos imágenes van adjuntas).
/// Con el texto por defecto y el más grande, y con el sistema en claro y en oscuro (la app va siempre en oscuro).
///
/// Regla 3: la hoja del banco con la sombra pintada y la cabecera tapada por un trozo del fondo (sin máscara) se ve como
/// la de antes (`-MiBancoDemoSheetReference`), con la hoja parada en tres puntos del recorrido (`-MiBancoDemoSheetAt`).
final class TironesMismoAspectoTests: XCTestCase {
    var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = true
    }

    override func tearDown() {
        XCUIDevice.shared.appearance = .dark
        super.tearDown()
    }

    private struct Capture {
        var label: String
        var value: String
        var image: UIImage
    }

    private func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func waitUntil(_ timeout: TimeInterval, _ condition: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.3)
        }
        return condition()
    }

    private func capture(reference: Bool, size: String?) -> Capture? {
        app = XCUIApplication()
        var args = ["-MiBancoDemo", "-MiBancoDemoBigLedger", "-MiBancoDemoPerfJourneys"]
        if reference { args.append("-MiBancoDemoChartReference") }
        if let size { args += ["-UIPreferredContentSizeCategoryName", size] }
        app.launchArguments = args + ["-AppleLanguages", "(es)", "-AppleLocale", "es_ES"]
        app.launch()
        let layer = element("launch-layer")
        XCTAssertTrue(waitUntil(60) { !layer.exists }, "El arranque no terminó")
        let tab = app.tabBars.buttons["Gasto"]
        XCTAssertTrue(tab.waitForExistence(timeout: 30), "Falta la pestaña Gasto")
        tab.tap()
        let chart = element("gasto.grafico")
        guard chart.waitForExistence(timeout: 15) else {
            XCTFail("Gasto no tiene gráfico")
            return nil
        }
        // El gráfico ya quieto: dos imágenes seguidas iguales (el trazo, el punto y el anillo ya han acabado).
        var last = chart.screenshot().pngRepresentation
        var image = chart.screenshot().image
        XCTAssertTrue(waitUntil(15) {
            let now = chart.screenshot()
            defer { last = now.pngRepresentation; image = now.image }
            return now.pngRepresentation == last
        }, "El gráfico no se quedó quieto")
        let result = Capture(label: chart.label, value: (chart.value as? String) ?? "", image: image)
        app.terminate()
        return result
    }

    /// Las etiquetas de importe en la imagen del gráfico: cada banda de filas con texto claro (más de 90 de 255) en el
    /// 40 % de la derecha y por encima de la leyenda; su caja en puntos (x0, x1, y0, y1).
    private func labelBoxes(_ image: UIImage) -> [[Double]] {
        guard let cg = image.cgImage else { return [] }
        let w = cg.width, h = cg.height
        let data = rgba(cg)
        func bright(_ x: Int, _ y: Int) -> Bool {
            let i = (y * w + x) * 4
            return max(data[i], data[i + 1], data[i + 2]) > 90
        }
        let x0 = Int(Double(w) * 0.6)
        var bands: [(Int, Int)] = []
        for y in 0..<Int(Double(h) * 0.75) where (x0..<w).contains(where: { bright($0, y) }) {
            if let last = bands.last, y - last.1 <= 2 { bands[bands.count - 1].1 = y } else { bands.append((y, y)) }
        }
        let s = Double(image.scale)
        return bands.map { band in
            var lo = w, hi = 0
            for y in band.0...band.1 {
                for x in x0..<w where bright(x, y) {
                    lo = min(lo, x)
                    hi = max(hi, x)
                }
            }
            return [Double(lo) / s, Double(hi) / s, Double(band.0) / s, Double(band.1) / s]
        }
    }

    private func rgba(_ image: CGImage) -> [UInt8] {
        var data = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = CGContext(data: &data, width: image.width, height: image.height, bitsPerComponent: 8,
                                bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        context?.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return data
    }

    /// Píxeles que cambian (algún canal más de 24 de 255) entre dos imágenes del mismo tamaño.
    private func changedPixels(_ a: UIImage, _ b: UIImage) -> (changed: Int, total: Int, worst: Int)? {
        guard let ca = a.cgImage, let cb = b.cgImage, ca.width == cb.width, ca.height == cb.height else { return nil }
        let pa = rgba(ca), pb = rgba(cb)
        var changed = 0, worst = 0
        for i in stride(from: 0, to: pa.count, by: 4) {
            let d = max(abs(Int(pa[i]) - Int(pb[i])), abs(Int(pa[i + 1]) - Int(pb[i + 1])), abs(Int(pa[i + 2]) - Int(pb[i + 2])))
            if d > 24 { changed += 1 }
            worst = max(worst, d)
        }
        return (changed, ca.width * ca.height, worst)
    }

    private func compare(size: String?, appearance: XCUIDevice.Appearance) {
        XCUIDevice.shared.appearance = appearance
        let name = "\(size ?? "texto por defecto") · \(appearance == .dark ? "oscuro" : "claro")"
        guard let before = capture(reference: true, size: size), let after = capture(reference: false, size: size) else {
            return
        }
        for (label, image) in [("antes (Swift Charts)", before.image), ("ahora (a mano)", after.image)] {
            let attachment = XCTAttachment(image: image)
            attachment.name = "Gráfico · \(name) · \(label)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        let old = labelBoxes(before.image), new = labelBoxes(after.image)
        print("TIRONES2 gráfico \(name) etiquetas antes: \(old)")
        print("TIRONES2 gráfico \(name) etiquetas ahora: \(new)")
        XCTAssertFalse(old.isEmpty, "«\(name)»: no se encontraron las etiquetas")
        XCTAssertEqual(old.count, new.count, "«\(name)»: no salen las mismas etiquetas")
        for (a, b) in zip(old, new) {
            let worst = zip(a, b).map { abs($0 - $1) }.max() ?? 0
            XCTAssertLessThanOrEqual(worst, 1, "«\(name)»: una etiqueta se movió \(worst) pt: antes \(a), ahora \(b)")
        }
        XCTAssertEqual(before.label, after.label, "«\(name)»: VoiceOver no dice lo mismo")
        XCTAssertEqual(before.value, after.value, "«\(name)»: el valor para VoiceOver cambió")
        if let diff = changedPixels(before.image, after.image) {
            let share = Double(diff.changed) / Double(max(diff.total, 1)) * 100
            print("TIRONES2 gráfico \(name) píxeles que cambian: \(diff.changed) de \(diff.total) "
                  + "(\(String(format: "%.2f", share)) %), peor \(diff.worst)")
        } else {
            XCTFail("«\(name)»: las dos imágenes no tienen el mismo tamaño")
        }
    }

    // MARK: La hoja del banco

    private func sheetShot(reference: Bool, at: Double, sigma: Double?) -> UIImage? {
        app = XCUIApplication()
        var args = ["-MiBancoDemo", "-MiBancoDemoCardMoment", "fan", "-MiBancoDemoSheetAt", String(at)]
        if reference { args.append("-MiBancoDemoSheetReference") }
        if let sigma { args += ["-MiBancoDemoSheetSigma", String(sigma)] }
        app.launchArguments = args + ["-AppleLanguages", "(es)", "-AppleLocale", "es_ES"]
        app.launch()
        let layer = element("launch-layer")
        XCTAssertTrue(waitUntil(60) { !layer.exists }, "El arranque no terminó")
        let todo = app.buttons.matching(NSPredicate(format: "label == %@", "Todo")).firstMatch
        guard todo.waitForExistence(timeout: 30) else {
            XCTFail("Falta el segmento «Todo»")
            return nil
        }
        todo.tap()
        let card = app.buttons["wallet-card-rev"]
        guard waitUntil(20, { card.exists && card.isHittable }) else {
            XCTFail("La tarjeta de Revolut no se puede tocar")
            return nil
        }
        card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0)).withOffset(CGVector(dx: 0, dy: 20)).tap()
        // La pantalla del banco (con la hoja muy subida, la cabecera ya no existe para la accesibilidad).
        guard element("bank-screen-scroll").waitForExistence(timeout: 20) else {
            XCTFail("No se abrió el banco")
            return nil
        }
        // Quieta: dos capturas seguidas iguales (fuera la barra de estado, con su reloj).
        var last = Data()
        var image: UIImage?
        let still = waitUntil(20) {
            let now = XCUIScreen.main.screenshot()
            let cut = Self.belowStatusBar(now.image)
            defer { last = cut?.pngData() ?? Data(); image = cut }
            return cut?.pngData() == last
        }
        XCTAssertTrue(still, "La pantalla del banco no se quedó quieta")
        app.terminate()
        return image
    }

    /// La captura sin los 60 pt de arriba (la barra de estado y su reloj cambian entre lanzamientos).
    private static func belowStatusBar(_ image: UIImage) -> UIImage? {
        guard let cg = image.cgImage else { return nil }
        let cut = Int(60 * image.scale)
        guard let cropped = cg.cropping(to: CGRect(x: 0, y: cut, width: cg.width, height: cg.height - cut)) else { return nil }
        return UIImage(cgImage: cropped, scale: image.scale, orientation: .up)
    }

    private func attach(_ image: UIImage, _ name: String) {
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// La hoja parada en tres puntos del recorrido, con el sistema en oscuro y en claro: la de ahora (sombra pintada,
    /// cabecera tapada por un trozo del fondo) frente a la de antes. Cambia como mucho el 0,1 % de los píxeles (más de 24
    /// de 255 en algún canal); se escribe también la mayor diferencia.
    func testHojaPintadaComoLaDeAntes() throws {
        for appearance in [XCUIDevice.Appearance.dark, .light] {
            XCUIDevice.shared.appearance = appearance
            let mode = appearance == .dark ? "oscuro" : "claro"
            for at in [0.0, 0.5, 0.9] {
                guard let before = sheetShot(reference: true, at: at, sigma: nil),
                      let after = sheetShot(reference: false, at: at, sigma: nil) else { continue }
                attach(before, "Hoja · \(at) · \(mode) · antes")
                attach(after, "Hoja · \(at) · \(mode) · ahora")
                guard let diff = changedPixels(before, after) else {
                    XCTFail("Hoja en \(at), \(mode): las capturas no tienen el mismo tamaño")
                    continue
                }
                let share = Double(diff.changed) / Double(max(diff.total, 1)) * 100
                print("TIRONES2 hoja en \(at) · \(mode): píxeles que cambian \(diff.changed) de \(diff.total) "
                      + "(\(String(format: "%.3f", share)) %), peor \(diff.worst)")
                XCTAssertLessThanOrEqual(share, 0.1, "Hoja en \(at), \(mode): cambia el \(share) % de los píxeles")
            }
        }
    }

    func testGraficoAManoComoElDeAntes() throws {
        for size in [nil, "UICTContentSizeCategoryAccessibilityXXXL"] {
            for appearance in [XCUIDevice.Appearance.dark, .light] {
                compare(size: size, appearance: appearance)
            }
        }
    }
}
