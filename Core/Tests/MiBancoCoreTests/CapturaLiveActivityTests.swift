import Testing
@testable import MiBancoCore

/// Ronda 2 (I-3): al acabar de grabar la pantalla, la Live Activity enseña las cifras de AHORA o ninguna; nunca unas
/// viejas. Un estado de juguete en lugar del de ActivityKit.
@Suite struct CapturaLiveActivityTests {
    struct Estado: Equatable, Sendable {
        var saldo: Int?
        var total: Int?
        var tapado: Bool
    }

    let abierto = Estado(saldo: 100, total: 300, tapado: false)
    let tapado = Estado(saldo: nil, total: nil, tapado: true)

    @Test func sinCambiosVuelvenLasCifrasDeAntes() {
        var s = LiveActivityCaptureStash<Estado>()
        s.captureStarted(id: "a", open: abierto, masked: tapado)
        #expect(s.captureEnded(id: "a", current: tapado, eyeClosed: false) == .figures(abierto))
        #expect(s.entries.isEmpty)
    }

    /// El caso de la revisión: la corrección de saldo deja el estado tapado idéntico; al acabar no puede volver el viejo.
    @Test func correccionDeSaldoDuranteLaGrabacionVuelveConLaCifraNueva() {
        var s = LiveActivityCaptureStash<Estado>()
        s.captureStarted(id: "a", open: abierto, masked: tapado)
        s.updated(id: "a", masked: tapado) { var o = $0; o.saldo = 250; o.total = 450; return o }
        let fin = s.captureEnded(id: "a", current: tapado, eyeClosed: false)
        #expect(fin == .figures(Estado(saldo: 250, total: 450, tapado: false)))
        #expect(fin != .figures(abierto))
    }

    /// Una actualización que no cambia cifras (otro banco) deja volver las de antes, que siguen siendo las de ahora.
    @Test func actualizacionSinCambiosDejaLasMismasCifras() {
        var s = LiveActivityCaptureStash<Estado>()
        s.captureStarted(id: "a", open: abierto, masked: tapado)
        s.updated(id: "a", masked: tapado) { $0 }
        #expect(s.captureEnded(id: "a", current: tapado, eyeClosed: false) == .figures(abierto))
    }

    /// La otra carrera: un `show` de un movimiento nuevo llega entre la lectura del estado de antes y el tapado; su
    /// versión con cifras es la nueva y no la puede pisar la de antes.
    @Test func unMovimientoEntreLeerYTaparNoSePisa() {
        var s = LiveActivityCaptureStash<Estado>()
        let nuevo = Estado(saldo: 80, total: 280, tapado: false)
        let nuevoTapado = Estado(saldo: nil, total: nil, tapado: true)
        s.shown(id: "a", open: nuevo, masked: nuevoTapado)
        s.captureStarted(id: "a", open: abierto, masked: tapado)
        #expect(s.captureEnded(id: "a", current: nuevoTapado, eyeClosed: false) == .figures(nuevo))
    }

    @Test func unMovimientoDuranteLaGrabacionVuelveConSusCifras() {
        var s = LiveActivityCaptureStash<Estado>()
        let nuevo = Estado(saldo: 80, total: 280, tapado: false)
        s.captureStarted(id: "a", open: abierto, masked: tapado)
        s.shown(id: "a", open: nuevo, masked: tapado)
        #expect(s.captureEnded(id: "a", current: tapado, eyeClosed: false) == .figures(nuevo))
    }

    @Test func movimientoConElOjoDelDuenoCerradoVuelveSinCifras() {
        var s = LiveActivityCaptureStash<Estado>()
        s.captureStarted(id: "a", open: abierto, masked: tapado)
        s.shown(id: "a", open: nil, masked: tapado)
        #expect(s.captureEnded(id: "a", current: tapado, eyeClosed: false) == .noFigures)
    }

    /// Cerrar el ojo borra las cifras (SEC-06): aunque luego lo abra antes de acabar, no vuelven las guardadas.
    @Test func ojoCerradoDuranteLaGrabacionNoDejaVolverCifras() {
        var s = LiveActivityCaptureStash<Estado>()
        s.captureStarted(id: "a", open: abierto, masked: tapado)
        s.ownerClosedEye()
        #expect(s.captureEnded(id: "a", current: tapado, eyeClosed: false) == .noFigures)
    }

    @Test func ojoCerradoAlAcabarNoVuelvenCifras() {
        var s = LiveActivityCaptureStash<Estado>()
        s.captureStarted(id: "a", open: abierto, masked: tapado)
        #expect(s.captureEnded(id: "a", current: tapado, eyeClosed: true) == .noFigures)
    }

    @Test func actividadCambiadaPorOtroCaminoVuelveSinCifras() {
        var s = LiveActivityCaptureStash<Estado>()
        s.captureStarted(id: "a", open: abierto, masked: tapado)
        let otro = Estado(saldo: nil, total: nil, tapado: false)
        #expect(s.captureEnded(id: "a", current: otro, eyeClosed: false) == .noFigures)
    }

    @Test func actualizacionTrasCerrarElOjoSigueSinCifras() {
        var s = LiveActivityCaptureStash<Estado>()
        s.captureStarted(id: "a", open: abierto, masked: tapado)
        s.ownerClosedEye()
        s.updated(id: "a", masked: tapado) { var o = $0; o.saldo = 250; return o }
        #expect(s.captureEnded(id: "a", current: tapado, eyeClosed: false) == .noFigures)
    }

    @Test func sinEntradaNoHayCifras() {
        var s = LiveActivityCaptureStash<Estado>()
        #expect(s.captureEnded(id: "a", current: tapado, eyeClosed: false) == .noFigures)
    }

    /// Seguridad pro (N-1): si una corrección de saldo llega antes de `captureStarted`, nunca se restaura un estado previo.
    @Test func actualizacionAntesDeCaptureStartedNoRestauraCifrasViejas() {
        var s = LiveActivityCaptureStash<Estado>()
        s.updated(id: "a", masked: tapado) { var o = $0; o.saldo = 250; return o }
        s.captureStarted(id: "a", open: abierto, masked: tapado)
        #expect(s.captureEnded(id: "a", current: tapado, eyeClosed: false) == .noFigures)
    }

    /// Invariante con todas las secuencias cortas: lo que vuelve es la última versión con cifras o nada.
    @Test func lasCifrasQueVuelvenSonSiempreLasUltimas() {
        enum Paso: CaseIterable { case actualizar, mostrar, mostrarOjoCerrado, cerrarOjo }
        for a in Paso.allCases { for b in Paso.allCases { for c in Paso.allCases {
            var s = LiveActivityCaptureStash<Estado>()
            s.captureStarted(id: "a", open: abierto, masked: tapado)
            var ultima: Estado? = abierto
            var saldo = 100
            for paso in [a, b, c] {
                saldo += 10
                let n = saldo
                switch paso {
                case .actualizar:
                    s.updated(id: "a", masked: tapado) { var o = $0; o.saldo = n; return o }
                    ultima = ultima.map { var o = $0; o.saldo = n; return o }
                case .mostrar:
                    let nuevo = Estado(saldo: n, total: nil, tapado: false)
                    s.shown(id: "a", open: nuevo, masked: tapado)
                    ultima = nuevo
                case .mostrarOjoCerrado:
                    s.shown(id: "a", open: nil, masked: tapado)
                    ultima = nil
                case .cerrarOjo:
                    s.ownerClosedEye()
                    ultima = nil
                }
            }
            let fin = s.captureEnded(id: "a", current: tapado, eyeClosed: false)
            #expect(fin == (ultima.map { .figures($0) } ?? .noFigures), "\([a, b, c])")
        } } }
    }
}
