import Foundation
import Testing
@testable import MiBancoCore

/// Tirones ronda 1 (C1): una relectura hecha aparte nunca publica algo más viejo que lo que ya se ve.
@Suite struct ReloadGateTests {
    private let sync = ReloadRequest(afterSync: true)
    private let scene = ReloadRequest(scene: true)

    /// La carrera de la revisión: termina una consulta (su lectura empieza sin el pago), llega un pago y se anuncia, y la
    /// lectura vieja vuelve antes de que el pago aterrice. No se publica; se lee otra vez cuando el pago ya está.
    @Test func unaLlegadaDuranteUnaLecturaNoSeTapa() {
        var gate = ReloadGate()
        #expect(gate.request(sync) == .read(sync))
        gate.arrivalAnnounced()
        let finished = gate.readFinished()
        #expect(finished.verdict == .discard)
        #expect(finished.next == .idle, "con la llegada esperando no se empieza otra lectura")
        #expect(gate.arrivalLanded() == .read(sync), "aterrizada la llegada, se repite la lectura")
        #expect(gate.readFinished() == .init(.publish, .idle))
    }

    @Test func unaLecturaTerminadaDespuesDeOtraPublicacionSeRepite() {
        var gate = ReloadGate()
        #expect(gate.request(scene) == .read(scene))
        // Un cambio del dueño se publica mientras tanto.
        #expect(gate.published() == .idle)
        #expect(gate.readFinished() == .init(.discard, .read(scene)))
        #expect(gate.readFinished() == .init(.publish, .idle))
    }

    /// Dos relecturas que acabarían «al revés»: solo hay una en marcha a la vez y la que llega con una generación vieja se
    /// tira (la cola guarda lo pedido y se lee otra vez sobre lo nuevo).
    @Test func dosRelecturasFueraDeOrdenNoPublicanLaVieja() {
        var gate = ReloadGate()
        #expect(gate.request(sync) == .read(sync))
        #expect(gate.request(scene) == .idle, "la segunda espera a la primera")
        gate.arrivalAnnounced()
        #expect(gate.arrivalLanded() == .idle)
        #expect(gate.readFinished() == .init(.discard, .read(ReloadRequest(scene: true, afterSync: true))))
        #expect(gate.readFinished() == .init(.publish, .idle))
    }

    @Test func nPeticionesSeguidasDanUnaSolaLecturaMas() {
        var gate = ReloadGate()
        #expect(gate.request(scene) == .read(scene))
        for _ in 0..<10 { #expect(gate.request(sync) == .idle) }
        #expect(gate.request(scene) == .idle)
        var reads = 0
        var step = gate.readFinished().next
        while case .read = step {
            reads += 1
            step = gate.readFinished().next
        }
        #expect(reads == 1)
        #expect(gate.pending.isEmpty && gate.reading == nil)
    }

    /// Una lectura lista que espera a la entrada se deja sin publicar cuando llega otra petición: se lee otra vez con todo,
    /// y al final hay una sola publicación.
    @Test func unaLecturaQueEsperaSeRehaceConLoNuevo() {
        var gate = ReloadGate()
        #expect(gate.request(scene) == .read(scene))
        #expect(gate.abandonReadAndRequest(sync) == .read(ReloadRequest(scene: true, afterSync: true)))
        #expect(gate.readFinished() == .init(.publish, .idle))
        #expect(gate.pending.isEmpty && gate.reading == nil)
    }

    /// I1: la publicación espera a la entrada solo si hay algo que publicar, vale, la entrada sigue y no cambió el día; con
    /// Reducir movimiento o solo fundidos no se espera nada.
    @Test func cuandoEsperaLaPublicacionALaEntrada() {
        var gate = ReloadGate()
        _ = gate.request(scene)
        #expect(gate.waitsForEntrance(publishesSomething: true, dayChanged: false, entranceEndsIn: 0.8))
        #expect(!gate.waitsForEntrance(publishesSomething: true, dayChanged: true, entranceEndsIn: 0.8), "día nuevo: ya")
        #expect(!gate.waitsForEntrance(publishesSomething: false, dayChanged: false, entranceEndsIn: 0.8))
        #expect(!gate.waitsForEntrance(publishesSomething: true, dayChanged: false, entranceEndsIn: nil))
        #expect(!gate.waitsForEntrance(publishesSomething: true, dayChanged: false, entranceEndsIn: -0.1))
        gate.arrivalAnnounced()
        #expect(!gate.waitsForEntrance(publishesSomething: true, dayChanged: false, entranceEndsIn: 0.8), "vieja: se tira ya")
        #expect(ReloadGate.entranceHold(entranceSeconds: 1.4, fadesOnly: true) == 0)
        #expect(ReloadGate.entranceHold(entranceSeconds: 1.4, fadesOnly: false) == 1.4)
    }

    @Test func sinPeticionesNoSeLee() {
        var gate = ReloadGate()
        #expect(gate.readFinished().next == .idle)
        #expect(gate.published() == .idle)
        #expect(gate.arrivalLanded() == .idle)
    }

    @Test func noSeEmpiezaALeerConUnaLlegadaEsperando() {
        var gate = ReloadGate()
        gate.arrivalAnnounced()
        #expect(gate.request(sync) == .idle)
        #expect(!gate.readingIsCurrent)
        #expect(gate.arrivalLanded() == .read(sync))
        #expect(gate.readingIsCurrent)
    }

    /// Un cambio del dueño durante la espera de una llegada la deja sin efecto (ya va en lo publicado) y no bloquea nada.
    @Test func unCambioDelDuenoLiberaLaLlegada() {
        var gate = ReloadGate()
        gate.arrivalAnnounced()
        #expect(gate.request(sync) == .idle)
        #expect(gate.published() == .read(sync))
        #expect(!gate.arrivalStaged)
    }

    /// Simulación con un almacén que cambia: escrituras de bancos (piden releer), cambios del dueño (publican en el acto
    /// lo que hay en el almacén), llegadas (se anuncian con lo que hay y aterrizan después) y lecturas que tardan (leen el
    /// almacén al empezar). Miles de órdenes al azar: lo que se ve nunca va hacia atrás y, al calmarse, es lo último.
    @Test func nadaSePublicaMasViejoQueLoQueSeVe() {
        var random = BigLedgerFixture.Random(seed: 0x5EED_0001)
        for _ in 0..<400 {
            var gate = ReloadGate()
            var store = 0
            var screen = 0
            var readValue: Int?
            var staged: Int?
            func run(_ step: ReloadGate.Step) {
                if case .read = step { readValue = store }
            }
            func finishRead() {
                guard let value = readValue else { return }
                readValue = nil
                let outcome = gate.readFinished()
                if outcome.verdict == .publish {
                    #expect(value >= screen, "se publicó \(value) con \(screen) a la vista")
                    screen = value
                }
                run(outcome.next)
            }
            func land() {
                guard let value = staged else { return }
                staged = nil
                #expect(value >= screen)
                screen = value
                run(gate.arrivalLanded())
            }
            for _ in 0..<60 {
                switch random.int(0...5) {
                case 0:
                    store += 1
                    run(gate.request(sync))
                case 1:
                    run(gate.request(scene))
                case 2:
                    store += 1
                    staged = nil
                    screen = store
                    run(gate.published())
                case 3:
                    store += 1
                    staged = store
                    gate.arrivalAnnounced()
                case 4:
                    finishRead()
                default:
                    land()
                }
            }
            // Calma: aterriza lo que quede y se terminan las lecturas.
            for _ in 0..<10 {
                land()
                finishRead()
            }
            #expect(readValue == nil && staged == nil)
            // Lo último escrito por un banco o una llegada llega siempre a la pantalla si alguien pidió releer después.
            #expect(screen <= store)
        }
    }

    @Test func convergeAlUltimoValorTrasUnaConsulta() {
        var gate = ReloadGate()
        var store = 1
        var screen = 0
        var readValue: Int?
        if case .read = gate.request(sync) { readValue = store }
        store = 2
        gate.arrivalAnnounced()
        let staged = store
        store = 3
        if case .read = gate.request(sync) { readValue = store }
        #expect(gate.readFinished() == .init(.discard, .idle))
        screen = staged
        if case .read = gate.arrivalLanded() { readValue = store }
        let outcome = gate.readFinished()
        #expect(outcome.verdict == .publish)
        if outcome.verdict == .publish, let value = readValue { screen = value }
        #expect(screen == 3 && outcome.next == .idle)
    }
}
