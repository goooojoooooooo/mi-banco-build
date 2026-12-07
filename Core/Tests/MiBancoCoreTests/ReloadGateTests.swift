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

    // MARK: Tirones 2 (punto 4): cambios del dueño con la instantánea hecha aparte

    @Test func laInstantaneaDeUnCambioSePublicaSiNadaEsMasNuevo() {
        var gate = ReloadGate()
        let (step, token) = gate.editPublished()
        #expect(step == .idle)
        #expect(gate.editBuildLands(token))
        #expect(gate.editBuildLanded() == .idle)
        #expect(!gate.editBuildLands(token), "una vez publicada, ya no vale otra vez")
    }

    @Test func laInstantaneaDeUnCambioViejoNoTapaOtroCambio() {
        var gate = ReloadGate()
        let first = gate.editPublished().token
        let second = gate.editPublished().token
        #expect(!gate.editBuildLands(first), "la del primer cambio ya es vieja")
        #expect(gate.editBuildLands(second))
    }

    @Test func laInstantaneaDeUnCambioNoTapaUnaLlegadaNiUnaRelectura() {
        var gate = ReloadGate()
        let token = gate.editPublished().token
        gate.arrivalAnnounced()
        #expect(!gate.editBuildLands(token), "con una llegada anunciada después, no")
        _ = gate.arrivalLanded()
        #expect(!gate.editBuildLands(token))

        var other = ReloadGate()
        let (step, mine) = other.editPublished()
        #expect(step == .idle)
        #expect(other.request(sync) == .read(sync))
        #expect(other.readFinished() == .init(.publish, .idle))
        #expect(!other.editBuildLands(mine), "una relectura publicada después la deja vieja")
    }

    /// Una lectura empezada ANTES del cambio se tira (como con `published`); una empezada después del cambio se tira si
    /// la instantánea del cambio se publica antes que ella, y se repite.
    @Test func lasLecturasAlrededorDeUnCambio() {
        var gate = ReloadGate()
        #expect(gate.request(scene) == .read(scene))
        let (step, token) = gate.editPublished()
        #expect(step == .idle, "con una lectura en marcha no se empieza otra")
        #expect(gate.readFinished() == .init(.discard, .read(scene)), "la de antes del cambio se tira y se repite")
        #expect(gate.editBuildLands(token))
        #expect(gate.editBuildLanded() == .idle)
        #expect(gate.readFinished() == .init(.discard, .read(scene)), "empezó antes de publicarse la instantánea")
        #expect(gate.readFinished() == .init(.publish, .idle))
    }

    /// La simulación de arriba con cambios del dueño cuya instantánea entera llega más tarde: lo que se ve nunca va hacia
    /// atrás (ni el estado, que se publica en el acto, ni la instantánea, que llega después o se tira).
    @Test func conCambiosDelDuenoNadaSePublicaMasViejo() {
        var random = BigLedgerFixture.Random(seed: 0x5EED_0002)
        for _ in 0..<400 {
            var gate = ReloadGate()
            var store = 0
            var screen = 0
            var readValue: Int?
            var staged: Int?
            var builds: [(token: Int, value: Int)] = []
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
            func landBuild() {
                guard !builds.isEmpty else { return }
                let build = builds.removeFirst()
                guard gate.editBuildLands(build.token) else { return }
                #expect(build.value >= screen, "la instantánea de un cambio (\(build.value)) tapó \(screen)")
                screen = build.value
                run(gate.editBuildLanded())
            }
            for _ in 0..<60 {
                switch random.int(0...6) {
                case 0:
                    store += 1
                    run(gate.request(sync))
                case 1:
                    run(gate.request(scene))
                case 2:
                    // Un cambio del dueño: el estado (y lo que se ve de él) en el acto; la instantánea entera, después.
                    store += 1
                    staged = nil
                    screen = store
                    let (step, token) = gate.editPublished()
                    builds.append((token, store))
                    run(step)
                case 3:
                    store += 1
                    staged = store
                    gate.arrivalAnnounced()
                case 4:
                    finishRead()
                case 5:
                    landBuild()
                default:
                    land()
                }
            }
            for _ in 0..<10 {
                land()
                landBuild()
                finishRead()
            }
            #expect(readValue == nil && staged == nil)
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
