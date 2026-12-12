import Foundation

enum SubtitleAudio {
    // Measure audio VLC already decodes, avoiding AVAssetReader's network/codec limits.
    @MainActor static func estimate(engine:PlaybackEngine,cues:[SubtitleCue],progress:@escaping (Int)->Void) async throws -> Double? {
        guard engine.isPlaying else { throw AppError.message("Inicia o vídeo numa cena com diálogo antes de analisar.") }
        let source = engine.sourceID
        var samples:[(Double,Double)] = [],stamps = Set<Int64>()
        var previous = engine.audioPlaybackTime
        for i in 0..<400 {
            try Task.checkCancellation()
            guard source == engine.sourceID else { throw CancellationError() }
            let current = engine.audioPlaybackTime
            guard engine.isPlaying,abs(current-previous)<1 else { throw AppError.message("A reprodução foi interrompida. Tenta novamente sem pausar nem avançar.") }
            previous = current
            if let sample = engine.audioMeasurement() { samples.append((sample.time,sample.energy));stamps.insert(sample.stamp) }
            if i>=60 && stamps.count<2 { throw AppError.message("Esta faixa não fornece medições de áudio ao VLC. Podes usar −/+ 0,1 s para ajustar manualmente.") }
            if i%10 == 0 { progress((400-i+9)/10) }
            try await Task.sleep(nanoseconds:100_000_000)
        }
        guard stamps.count>=20 else { throw AppError.message("O áudio não forneceu dados suficientes. Experimenta outra cena com diálogo.") }
        return SubtitleCore.estimate(samples:samples,cues:cues)
    }
}
