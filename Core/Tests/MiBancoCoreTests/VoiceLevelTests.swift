import Testing
@testable import MiBancoCore

/// Animaciones (ronda «vídeos»): el nivel de la voz que siguen las barras mientras Nyx escucha.
@Suite struct VoiceLevelTests {
    private func rms(_ samples: [Float]) -> Float {
        samples.withUnsafeBufferPointer { VoiceLevelMeter.rms($0) }
    }

    @Test func rmsOfSilenceAndOfAFullSquareWave() {
        #expect(rms([]) == 0)
        #expect(rms([0, 0, 0, 0]) == 0)
        #expect(rms([1, -1, 1, -1]) == 1)
        #expect(rms([.nan, 0]) == 0)
    }

    @Test func normalizedGoesFromTheFloorToTheCeiling() {
        #expect(VoiceLevelMeter.normalized(rms: 0) == 0)
        #expect(VoiceLevelMeter.normalized(rms: .nan) == 0)
        // −60 dB (por debajo del suelo) → 0; −10 dB o más → 1; −30 dB, a medio camino.
        #expect(VoiceLevelMeter.normalized(rms: 0.001) == 0)
        #expect(VoiceLevelMeter.normalized(rms: 1) == 1)
        let middle = VoiceLevelMeter.normalized(rms: 0.0316228)
        #expect(abs(middle - 0.5) < 0.01)
    }

    @Test func publishesAtMostThirtyTimesASecond() {
        var meter = VoiceLevelMeter()
        // Búferes de 1024 muestras a 48 kHz: uno cada 21,3 ms durante 1 s.
        var published = 0
        var t = 0.0
        while t < 1 {
            if meter.feed(rms: 0.1, at: t) != nil { published += 1 }
            t += 1024.0 / 48_000
        }
        #expect(published <= 30)
        #expect(published >= 20)
    }

    @Test func silenceStaysAtZeroAndSpeechRisesQuicklyThenDecaysSlower() {
        var meter = VoiceLevelMeter()
        var t = 0.0
        for _ in 0..<20 {
            _ = meter.feed(rms: 0, at: t)
            t += 0.021
        }
        #expect(meter.level == 0)
        _ = meter.feed(rms: 1, at: t)
        let afterOneLoud = meter.level
        #expect(afterOneLoud >= 0.6)
        t += 0.021
        _ = meter.feed(rms: 0, at: t)
        let afterOneQuiet = meter.level
        // Baja, pero menos de lo que subió en un búfer.
        #expect(afterOneQuiet < afterOneLoud)
        #expect(afterOneLoud - afterOneQuiet < afterOneLoud * 0.6)
    }

    @Test func resetGoesBackToZeroAndPublishesAtOnce() {
        var meter = VoiceLevelMeter()
        _ = meter.feed(rms: 1, at: 0)
        #expect(meter.level > 0)
        meter.reset()
        #expect(meter.level == 0)
        #expect(meter.feed(rms: 0, at: 0.001) == 0)
    }

    @Test func listeningBarsAreFlatInSilenceAndTheSpeakingShapeAtFullVoice() {
        for bar in 0..<28 {
            for time in stride(from: 0.0, to: 2.0, by: 0.137) {
                #expect(VoiceBars.listening(bar: bar, time: time, voice: 0) == VoiceBars.silent)
                #expect(abs(VoiceBars.listening(bar: bar, time: time, voice: 1) - VoiceBars.shape(bar: bar, time: time)) < 1e-12)
                let half = VoiceBars.listening(bar: bar, time: time, voice: 0.5)
                #expect(half >= VoiceBars.silent - 1e-12)
                #expect(half <= VoiceBars.shape(bar: bar, time: time) + 1e-12)
            }
        }
        #expect(VoiceBars.listening(bar: 3, time: 1, voice: .nan) == VoiceBars.silent)
        #expect(abs(VoiceBars.listening(bar: 3, time: 1, voice: 7) - VoiceBars.shape(bar: 3, time: 1)) < 1e-12)
    }
}
