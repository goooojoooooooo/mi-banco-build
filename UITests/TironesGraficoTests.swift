import XCTest

/// Tirones 2, ronda 2 (regla 2): el gráfico del mes de Gasto, dibujado a mano, se ve como el de Swift Charts. Se abre Gasto
/// dos veces por caso (con `-MiBancoDemoChartReference`, el de antes; sin él, el de ahora) y se compara:
/// - dónde quedan el área del dibujo y cada etiqueta (`perf-grafico`): a 1 pt como mucho;
/// - lo que dice VoiceOver (un solo elemento, la misma etiqueta y el mismo valor);
/// - la imagen del gráfico ya quieto (cuántos píxeles cambian; las dos imágenes van adjuntas).
/// Con el texto por defecto y el más grande, y con el sistema en claro y en oscuro (la app va siempre en oscuro).
final class TironesGraficoTests: XCTestCase {
    var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = true
    }

    override func tearDown() {
        XCUIDevice.shared.appearance = .dark
        super.tearDown()
    }

    private struct Capture {
        var frames: [String: [Double]]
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
        let probe = element("perf-grafico")
        XCTAssertTrue(waitUntil(10) { ((probe.value as? String) ?? "").contains("plot=") }, "Falta la sonda del gráfico")
        var frames: [String: [Double]] = [:]
        for pair in ((probe.value as? String) ?? "").split(separator: ";") {
            let kv = pair.split(separator: "=", maxSplits: 1)
            guard kv.count == 2 else { continue }
            frames[String(kv[0])] = kv[1].split(separator: ",").compactMap { Double($0) }
        }
        let result = Capture(frames: frames, label: chart.label, value: (chart.value as? String) ?? "", image: image)
        app.terminate()
        return result
    }

    /// Píxeles que cambian (algún canal más de 24 de 255) entre dos imágenes del mismo tamaño.
    private func changedPixels(_ a: UIImage, _ b: UIImage) -> (changed: Int, total: Int)? {
        guard let ca = a.cgImage, let cb = b.cgImage, ca.width == cb.width, ca.height == cb.height else { return nil }
        func rgba(_ image: CGImage) -> [UInt8] {
            var data = [UInt8](repeating: 0, count: image.width * image.height * 4)
            let context = CGContext(data: &data, width: image.width, height: image.height, bitsPerComponent: 8,
                                    bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            context?.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return data
        }
        let pa = rgba(ca), pb = rgba(cb)
        var changed = 0
        for i in stride(from: 0, to: pa.count, by: 4) {
            let d = (0..<3).map { abs(Int(pa[i + $0]) - Int(pb[i + $0])) }.max() ?? 0
            if d > 24 { changed += 1 }
        }
        return (changed, ca.width * ca.height)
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
        print("TIRONES2 gráfico \(name) antes: \(before.frames.sorted { $0.key < $1.key })")
        print("TIRONES2 gráfico \(name) ahora: \(after.frames.sorted { $0.key < $1.key })")
        XCTAssertEqual(Set(before.frames.keys), Set(after.frames.keys), "«\(name)»: no salen las mismas piezas")
        for (key, old) in before.frames {
            guard let new = after.frames[key], new.count == 4, old.count == 4 else { continue }
            let worst = zip(old, new).map { abs($0 - $1) }.max() ?? 0
            XCTAssertLessThanOrEqual(worst, 1, "«\(name)»: «\(key)» se movió \(worst) pt: antes \(old), ahora \(new)")
        }
        XCTAssertEqual(before.label, after.label, "«\(name)»: VoiceOver no dice lo mismo")
        XCTAssertEqual(before.value, after.value, "«\(name)»: el valor para VoiceOver cambió")
        if let diff = changedPixels(before.image, after.image) {
            let share = Double(diff.changed) / Double(max(diff.total, 1)) * 100
            print("TIRONES2 gráfico \(name) píxeles que cambian: \(diff.changed) de \(diff.total) (\(String(format: "%.2f", share)) %)")
        } else {
            XCTFail("«\(name)»: las dos imágenes no tienen el mismo tamaño")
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
