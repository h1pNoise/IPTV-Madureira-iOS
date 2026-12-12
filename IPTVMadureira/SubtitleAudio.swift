import Foundation
import AVFoundation

enum SubtitleAudio {
    static func estimate(url:URL,position:Double,cues:[SubtitleCue]) async throws -> Double? {
        let asset = AVURLAsset(url:url)
        let tracks = try await asset.loadTracks(withMediaType:.audio)
        guard let track = tracks.first else { throw AppError.message("Esta origem não permite analisar a faixa de áudio. Usa o ajuste manual.") }
        try Task.checkCancellation()
        let analysis = Task.detached(priority:.utility) { () throws -> Double? in
            let reader = try AVAssetReader(asset:asset)
            let output = AVAssetReaderTrackOutput(track:track,outputSettings:[AVFormatIDKey:kAudioFormatLinearPCM,AVSampleRateKey:8000,AVNumberOfChannelsKey:1,AVLinearPCMBitDepthKey:16,AVLinearPCMIsFloatKey:false,AVLinearPCMIsNonInterleaved:false])
            guard reader.canAdd(output) else { throw AppError.message("Este formato não permite analisar o áudio no iPhone.") }
            reader.add(output)
            let start = max(0,position-12)
            reader.timeRange = CMTimeRange(start:CMTime(seconds:start,preferredTimescale:1000),duration:CMTime(seconds:40,preferredTimescale:1000))
            guard reader.startReading() else { throw AppError.message("Este fornecedor/formato não permite analisar uma amostra de áudio. Usa o atraso manual.") }
            defer { reader.cancelReading() }
            let deadline = Date().addingTimeInterval(60)
            var energy = [Double](repeating:0,count:400),counts = [Int](repeating:0,count:400)
            while reader.status == .reading {
                try Task.checkCancellation()
                guard Date()<deadline else { throw AppError.message("A análise demorou demasiado. Usa o atraso manual.") }
                guard let sample = output.copyNextSampleBuffer() else { break }
                guard let buffer = CMSampleBufferGetDataBuffer(sample) else { continue }
                let count = CMBlockBufferGetDataLength(buffer)
                guard count>0,count<4*1024*1024 else { continue }
                var bytes = [UInt8](repeating:0,count:count)
                let status = bytes.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(buffer,atOffset:0,dataLength:count,destination:$0.baseAddress!) }
                guard status == kCMBlockBufferNoErr else { continue }
                let timestamp = CMSampleBufferGetPresentationTimeStamp(sample).seconds
                for i in stride(from:0,to:count-1,by:2) {
                    let value = Double(Int16(bitPattern:UInt16(bytes[i]) | UInt16(bytes[i+1])<<8))/32768
                    let bin = Int(floor((timestamp+Double(i/2)/8000-start)*10))
                    if bin>=0 && bin<400 { energy[bin]+=value*value;counts[bin]+=1 }
                }
            }
            if reader.status == .failed { throw AppError.message("O iOS não conseguiu analisar esta origem. Usa o ajuste manual.") }
            let samples:[(Double,Double)] = counts.indices.filter { counts[$0]>0 }.map { (start+(Double($0)+0.5)/10,sqrt(energy[$0]/Double(counts[$0]))) }
            return SubtitleCore.estimate(samples:samples,cues:cues)
        }
        return try await withTaskCancellationHandler(operation: { try await analysis.value },onCancel: { analysis.cancel() })
    }
}
