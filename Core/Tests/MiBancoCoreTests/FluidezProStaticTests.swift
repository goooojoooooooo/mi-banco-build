import Foundation
import Testing

/// Fluidez pro: guardas estructurales de los puntos cuyo coste el simulador no separa bien (puntos 3, 4, 5, 6, 7 y 9
/// del encargo, más M-2 de Animaciones). Todas nacen en rojo sobre el código de partida y pasan al verde con el arreglo.
@Suite struct FluidezProStaticTests {
    private static var repoRoot: URL {
        // Core/Tests/MiBancoCoreTests/FluidezProStaticTests.swift → subir 4 niveles hasta la raíz.
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private static func read(_ relativePath: String) throws -> String {
        try String(contentsOf: repoRoot.appendingPathComponent(relativePath), encoding: .utf8)
    }

    private static func codeLines(of source: String) -> [String] {
        source.components(separatedBy: .newlines).filter { line in
            let t = line.trimmingCharacters(in: .whitespaces)
            return !t.isEmpty && !t.hasPrefix("//")
        }
    }

    /// Punto 3: ninguna vista de `App/Views/` consulta `KeychainVault` ni `BankingCredentials.isReady` en `body`.
    @Test func ningunaVistaLeeElLlaveroNiIsReady() throws {
        let viewsURL = Self.repoRoot.appendingPathComponent("App/Views")
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: viewsURL, includingPropertiesForKeys: nil) else {
            Issue.record("No se pudo recorrer App/Views")
            return
        }
        var violations: [String] = []
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            let rel = url.path.replacingOccurrences(of: Self.repoRoot.path + "/", with: "")
            let text = try String(contentsOf: url, encoding: .utf8)
            for (idx, line) in text.components(separatedBy: .newlines).enumerated() {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("//") { continue }
                if trimmed.contains("KeychainVault") || trimmed.contains("BankingCredentials.isReady") {
                    violations.append("\(rel):\(idx + 1): \(trimmed)")
                }
            }
        }
        #expect(violations.isEmpty, "Vistas leyendo el Llavero o BankingCredentials.isReady: \(violations.joined(separator: " | "))")
    }

    /// Punto 4: `TimelineView` no envuelve `BankLinkView.body` ni `CardBack.body` enteros; solo la línea de estado.
    @Test func timelinePorMinutoAcotadoEnBancoYTarjeta() throws {
        let bank = try Self.read("App/Views/Banks/BankLinkView.swift")
        if let start = bank.range(of: "var body: some View"), let end = bank.range(of: ".navigationTitle(bank.displayName)") {
            let bodySlice = String(bank[start.lowerBound..<end.lowerBound])
            #expect(!bodySlice.contains("TimelineView("), "BankLinkView.body todavía envuelve la pantalla entera en TimelineView")
        } else {
            Issue.record("No se pudo localizar body de BankLinkView")
        }
        #expect(Self.codeLines(of: bank).contains { $0.contains("TimelineView(") },
                "BankLinkView sigue necesitando un TimelineView acotado a la línea de estado")

        let card = try Self.read("App/Views/Home/AccountCardView.swift")
        if let start = card.range(of: "private struct CardBack: View"), let end = card.range(of: "Text(\"Tus tres cuentas\")") {
            let cardSlice = String(card[start.lowerBound..<end.lowerBound])
            #expect(!cardSlice.contains("TimelineView("), "CardBack.body todavía envuelve la cara trasera entera en TimelineView")
        } else {
            Issue.record("No se pudo localizar CardBack en AccountCardView.swift")
        }
    }

    /// Punto 5: `DigitCell` en `RollingAmount.swift` no lleva `.mask(` propio; la máscara va una vez por importe y
    /// `.drawingGroup()` solo cuando está rodando (no en reposo).
    @Test func rollingAmountUnaSolaMascaraSinMascaraEnDigitCell() throws {
        let src = try Self.read("App/Design/RollingAmount.swift")
        guard let cellStart = src.range(of: "private struct DigitCell: View") else {
            Issue.record("No se encontró DigitCell en RollingAmount.swift")
            return
        }
        let afterCell = String(src[cellStart.lowerBound...])
        let cellEnd = afterCell.range(of: "private struct BulletCell") ?? afterCell.endIndex..<afterCell.endIndex
        let digitCellBody = String(afterCell[..<cellEnd.lowerBound])
        #expect(!digitCellBody.contains(".mask("), "DigitCell todavía aplica su propia .mask(LinearGradient) por dígito")
        #expect(src.contains(".drawingGroup(") || src.contains(".drawingGroup()"), "RollingAmount debe aplanar la fila en un pase solo mientras rueda")
    }

    /// Punto 6: `MotionTilt.swift` no usa `.linear(duration:` literal; usa un token de muelle del kit (`SpringToken.tilt`).
    @Test func motionTiltSinDuracionLinealLiteral() throws {
        let tilt = try Self.read("App/Design/Motion/MotionTilt.swift")
        let tiltLines = Self.codeLines(of: tilt)
        #expect(!tiltLines.contains { $0.contains(".linear(duration:") }, "MotionTilt todavía anima con .linear(duration:) en vez de un muelle del kit")
        let kit = try Self.read("App/Design/Motion/MotionKit.swift")
        #expect(kit.contains("case tilt"), "MotionKit.swift necesita un token SpringToken.tilt para la inclinación continua")
    }

    /// Punto 7: `upcomingCalendar(` no se calcula dentro de `UpcomingCalendarView.body`, ni `MoveMoneySheet` compara
    /// `model.state` entero en `.onChange(of: model.state)` ni calcula síncronamente en `.onAppear`.
    @Test func calendarioFueraDeBodyYOnAppearYSinCompararLedgerState() throws {
        let upcoming = try Self.read("App/Views/Spending/UpcomingCalendarView.swift")
        if let bodyRange = upcoming.range(of: "var body: some View") {
            let bodyTail = String(upcoming[bodyRange.lowerBound...])
            let endIdx = bodyTail.range(of: "private func buildBlocks")?.lowerBound ?? bodyTail.endIndex
            let bodyText = String(bodyTail[..<endIdx])
            let bodyCode = Self.codeLines(of: bodyText)
            #expect(!bodyCode.contains { $0.contains("upcomingCalendar(") }, "UpcomingCalendarView todavía llama a upcomingCalendar dentro de body")
        } else {
            Issue.record("No se encontró body en UpcomingCalendarView.swift")
        }

        let move = try Self.read("App/Views/MoveMoney/MoveMoneySheet.swift")
        let moveLines = Self.codeLines(of: move)
        #expect(!moveLines.contains { $0.contains(".onChange(of: model.state)") }, "MoveMoneySheet todavía compara model.state entero en .onChange")
        let callsInOnAppear = move.range(of: #"\.onAppear\s*\{[^}]*refreshUpcoming\("#, options: .regularExpression) != nil
        #expect(!callsInOnAppear, "MoveMoneySheet todavía calcula el calendario síncronamente en .onAppear")
    }

    /// Punto 9: `MerchantLogos.swift` observa por clave (diccionarios `@ObservationIgnored`) y decodifica aparte con
    /// `preparingForDisplay()`; `CategoryRow.swift` no usa `GeometryReader`.
    @Test func logosObservadosPorClaveYDecodificadosAparte() throws {
        let logos = try Self.read("App/Logos/MerchantLogos.swift")
        let logoLines = Self.codeLines(of: logos)
        #expect(logoLines.contains { $0.contains("preparingForDisplay()") }, "MerchantLogos todavía no prepara imágenes descargadas con preparingForDisplay() fuera del hilo principal")
        let hasGlobalObservedDownloaded = logoLines.contains { $0.contains("private var downloaded:") && !$0.contains("@ObservationIgnored") }
        #expect(!hasGlobalObservedDownloaded, "MerchantLogos todavía observa el diccionario downloaded entero")
        let hasGlobalRevision = logoLines.contains { $0.contains("private(set) var revision") }
        #expect(!hasGlobalRevision, "MerchantLogos todavía usa un contador global revision que invalida todas las filas")

        let categoryRow = try Self.read("App/Views/Spending/CategoryRow.swift")
        let catLines = Self.codeLines(of: categoryRow)
        #expect(!catLines.contains { $0.contains("GeometryReader") }, "CategoryRow no debe usar GeometryReader")
    }

    /// Animaciones M-2: `NyxListener.isAvailable` no instancia `makeBackend()` / `SFSpeechRecognizer` en cada evaluación.
    @Test func nyxListenerCacheaDisponibilidad() throws {
        let nyx = try Self.read("App/Nyx/NyxListener.swift")
        let lines = Self.codeLines(of: nyx)
        #expect(!lines.contains { $0.contains("static var isAvailable: Bool { makeBackend().isAvailable }") },
                "NyxListener.isAvailable todavía crea un SystemSpeechBackend nuevo en cada evaluación de body")
    }
}
