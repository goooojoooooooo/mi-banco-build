import Foundation
import Testing
@testable import MiBancoCore

/// Pruebas unitarias en Core de Fluidez pro (punto 3: bandera en memoria de credenciales; punto 8: resumen de fluidez).
@Suite struct FluidezProCoreTests {
    @Test func banderaCredencialesSigueGuardarYBorrarSinReconsultarAlLeer() {
        let state = CredentialsReadyState()
        #expect(!state.isReady)

        var queries = 0
        let first = state.refresh {
            queries += 1
            return false
        }
        #expect(!first)
        #expect(!state.isReady)
        #expect(queries == 1)

        // Leer muchas veces nunca vuelve a preguntar al Llavero.
        for _ in 0..<10 { _ = state.isReady }
        #expect(queries == 1)

        // Guardar marca listo en memoria.
        state.markSaved()
        #expect(state.isReady)
        #expect(queries == 1)

        // Borrar todo («Olvidar todo») limpia la bandera en memoria.
        state.markCleared()
        #expect(!state.isReady)
        #expect(state.isLoaded)
        #expect(queries == 1)
    }

    @Test func banderaCredencialesArrancaSinCargarYNoDejaQueUnRefrescoTardioPiseGuardar() {
        let state = CredentialsReadyState()
        #expect(!state.isLoaded)
        #expect(!state.isReady)

        // Un refresco de arranque comienza con el Llavero vacío, pero el dueño guarda la clave antes de terminar.
        let token = state.beginRefresh()
        state.markSaved()
        #expect(state.isLoaded)
        #expect(state.isReady)

        let effective = state.finishRefresh(false, expectedGeneration: token)
        #expect(effective)
        #expect(state.isReady)
    }

    @Test func resumenFluidezVacioYFluidoA120Hz() {
        let empty = FluidityCalculator.summarize(gapsMs: [], windowSeconds: 2.0)
        #expect(empty == FluidityReading(worstGapMs: 0, framesOver8ms: 0, hitchMsPerSec: 0, sampleCount: 0))

        // 240 fotogramas clavados a 8,33 ms (2 s perfectos a 120 Hz): 0 >8,3 ms y 0 ms/s.
        let smooth = FluidityCalculator.summarize(gapsMs: Array(repeating: 8.33, count: 240), windowSeconds: 2.0)
        #expect(smooth.worstGapMs == 8)
        #expect(smooth.framesOver8ms == 0)
        #expect(smooth.hitchMsPerSec == 0)
        #expect(smooth.sampleCount == 240)
    }

    @Test func resumenFluidezDetectaHuecosYMideHitchRatio() {
        // Dos huecos largos (25 ms y 48,333 ms) en una ventana de 2 s a 120 Hz.
        var gaps = Array(repeating: 8.33, count: 100)
        gaps.append(contentsOf: [25.0, 48.333])
        let reading = FluidityCalculator.summarize(gapsMs: gaps, windowSeconds: 2.0)
        #expect(reading.worstGapMs == 48)
        #expect(reading.framesOver8ms == 2)
        // Exceso: (25 - 8.333) + (48.333 - 8.333) = 56.667 ms / 2 s = 28.3 ms/s
        #expect(abs(reading.hitchMsPerSec - 28.3) < 0.2)
        #expect(reading.formattedSummary.contains("48 ms"))
        #expect(!reading.formattedSummary.contains("€"))
    }

    @Test func nombresDeRecorridosSonFijosYSinDatosPersonales() {
        for journey in FluidityJourney.allCases {
            #expect(!journey.title.isEmpty)
            #expect(!journey.title.contains("€"))
        }
    }
}
