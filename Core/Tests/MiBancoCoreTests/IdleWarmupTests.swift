import Foundation
import Testing
@testable import MiBancoCore

/// Tirones 2, ronda 2: construir antes, en reposo. Cuándo puede correr un trozo y qué hace la secuencia en cada fotograma.
@Suite struct IdleWarmupTests {
    private let quiet = IdleWarmInputs(shellSettled: true, homeEntranceOver: true)

    @Test func soloEnReposo() {
        #expect(IdleWarmPolicy.canRun(quiet))
        var locked = quiet
        locked.shellSettled = false
        #expect(!IdleWarmPolicy.canRun(locked), "con el bloqueo, su fundido, el arranque o la tapa, nunca")
        var entering = quiet
        entering.homeEntranceOver = false
        #expect(!IdleWarmPolicy.canRun(entering), "nunca durante la entrada de Inicio")
        var finger = quiet
        finger.fingersDown = 1
        #expect(!IdleWarmPolicy.canRun(finger), "nunca con un dedo en la pantalla")
        var scrolling = quiet
        scrolling.scrolling = true
        #expect(!IdleWarmPolicy.canRun(scrolling), "nunca con una lista arrastrándose o deslizándose")
        var flying = quiet
        flying.cardFlying = true
        #expect(!IdleWarmPolicy.canRun(flying), "nunca mientras vuela una tarjeta")
        var sheet = quiet
        sheet.sheetOpen = true
        #expect(!IdleWarmPolicy.canRun(sheet), "nunca con la hoja única abierta")
        var transition = quiet
        transition.transitionLeft = 0.3
        #expect(!IdleWarmPolicy.canRun(transition), "nunca durante una transición propia")
    }

    @Test func trasUnToqueSeEsperaAQueSeAsiente() {
        var touched = quiet
        touched.sinceLastTouch = 0.1
        #expect(!IdleWarmPolicy.canRun(touched))
        touched.sinceLastTouch = IdleWarmPolicy.quietAfterTouch
        #expect(IdleWarmPolicy.canRun(touched))
    }

    /// Regla 10: tras la entrada de Inicio (arranque o desbloqueo) se le deja en paz `restAfterHomeEntrance`.
    @Test func trasLaEntradaDeInicioSeLeDejaEnPaz() {
        var justEntered = quiet
        justEntered.sinceHomeEntrance = 0.4
        #expect(!IdleWarmPolicy.canRun(justEntered), "nunca justo tras la entrada de Inicio")
        justEntered.sinceHomeEntrance = IdleWarmPolicy.restAfterHomeEntrance - 0.01
        #expect(!IdleWarmPolicy.canRun(justEntered))
        justEntered.sinceHomeEntrance = IdleWarmPolicy.restAfterHomeEntrance
        #expect(IdleWarmPolicy.canRun(justEntered))
        #expect(IdleWarmPolicy.restAfterHomeEntrance >= 1.5, "la entrada acaba hacia 1–1,5 s y se miden 3 s")
    }

    @Test func nadaSeMueveEnLaPantalla() {
        var tilt = quiet
        tilt.sinceTilt = 0.03
        #expect(!IdleWarmPolicy.canRun(tilt), "nunca con la tarjeta inclinándose")
        tilt.sinceTilt = IdleWarmPolicy.quietAfterTouch
        #expect(IdleWarmPolicy.canRun(tilt), "la inclinación quieta deja")
        var roll = quiet
        roll.sinceRoll = 0.008
        #expect(!IdleWarmPolicy.canRun(roll), "nunca con una cifra rodando")
        roll.sinceRoll = IdleWarmPolicy.quietAfterTouch
        #expect(IdleWarmPolicy.canRun(roll))
        var animating = quiet
        animating.sinceAnimation = 0.2
        #expect(!IdleWarmPolicy.canRun(animating), "nunca con otra animación en curso")
        animating.sinceAnimation = 1
        #expect(IdleWarmPolicy.canRun(animating))
        // Todo quieto salvo una cosa: basta una para esperar.
        var mixed = quiet
        mixed.sinceTilt = 5
        mixed.sinceRoll = 5
        mixed.sinceAnimation = 0.1
        mixed.sinceLastTouch = 5
        #expect(!IdleWarmPolicy.canRun(mixed))
    }

    @Test func conLaTarjetaMoviendoseSinParaNingunTrozoCorre() {
        // El iPhone en la mano: la inclinación publica a 30 Hz sin parar. La secuencia espera siempre.
        var sequence = IdleWarmSequence(["a", "b"])
        var inputs = quiet
        for frame in 0..<600 {
            inputs.sinceTilt = Double(frame % 4) / 120
            #expect(sequence.frame(canRun: IdleWarmPolicy.canRun(inputs)) == .wait)
        }
        #expect(sequence.pending == ["a", "b"])
        inputs.sinceTilt = IdleWarmPolicy.quietAfterTouch
        #expect(sequence.frame(canRun: IdleWarmPolicy.canRun(inputs)) == .mount("a"))
    }

    @Test func cadaTrozoEnSuFotogramaYSeQuitaEnElSiguiente() {
        var sequence = IdleWarmSequence(["a", "b"])
        #expect(sequence.frame(canRun: true) == .mount("a"))
        // Aunque ya no se pueda (un dedo baja), lo montado se quita en el fotograma siguiente: nada se queda montado.
        #expect(sequence.frame(canRun: false) == .unmount("a"))
        // Un fotograma libre entre dos trozos.
        #expect(sequence.frame(canRun: true) == .wait)
        #expect(sequence.frame(canRun: true) == .mount("b"))
        #expect(sequence.frame(canRun: true) == .unmount("b"))
        #expect(sequence.frame(canRun: true) == .finished)
        #expect(sequence.isFinished)
        #expect(sequence.done == ["a", "b"])
    }

    @Test func unToqueAplazaLosQueFaltan() {
        var sequence = IdleWarmSequence(["a", "b"])
        #expect(sequence.frame(canRun: false) == .wait)
        #expect(sequence.frame(canRun: true) == .mount("a"))
        #expect(sequence.frame(canRun: true) == .unmount("a"))
        for _ in 0..<5 { #expect(sequence.frame(canRun: false) == .wait) }
        #expect(sequence.pending == ["b"])
        #expect(sequence.frame(canRun: true) == .mount("b"))
    }

    /// Al azar: nunca dos piezas montadas, nada se monta sin poder, cada pieza una sola vez, siempre se quita en el
    /// fotograma siguiente y al final no queda nada montado.
    @Test func alAzarNuncaDosNiSinPoder() {
        var rng = SystemRandomNumberGenerator()
        for _ in 0..<200 {
            let pieces = Array(0..<Int.random(in: 1...8, using: &rng))
            var sequence = IdleWarmSequence(pieces)
            var mounted: Int?
            var seen: [Int] = []
            var frames = 0
            while !sequence.isFinished && frames < 10_000 {
                frames += 1
                let can = Bool.random(using: &rng)
                switch sequence.frame(canRun: can) {
                case .mount(let p):
                    #expect(can)
                    #expect(mounted == nil)
                    mounted = p
                    seen.append(p)
                case .unmount(let p):
                    #expect(mounted == p)
                    mounted = nil
                case .wait:
                    #expect(mounted == nil)
                case .finished:
                    Issue.record("terminó con piezas pendientes")
                }
            }
            #expect(mounted == nil)
            #expect(seen == pieces)
        }
    }
}
