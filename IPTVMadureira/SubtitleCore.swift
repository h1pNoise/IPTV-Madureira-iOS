import Foundation

struct SubtitleCue: Equatable { let start: Double;let end: Double;let text: String }
enum SubtitleCore {
    static func measurementOffset(dateNanoseconds:Double,nowTicks:Double,numerator:Double,denominator:Double) -> Double? {
        guard denominator>0 else { return nil }
        let delta = (dateNanoseconds-nowTicks*numerator/denominator)/1_000_000_000
        return delta.isFinite && delta > -2 && delta < 3 ? delta:nil
    }
    static func center(fraction:Double,length:Double,extent:Double,inset:Double = 0) -> Double {
        let half = max(0,extent)/2
        let minimum = min(length/2,half+8)
        let maximum = max(minimum,length-max(0,inset)-half-12)
        return max(minimum,min(maximum,length*max(0,min(1,fraction))))
    }
    static func parse(_ raw: String) -> [SubtitleCue] {
        let text = raw.replacingOccurrences(of:"\r",with:"").replacingOccurrences(of:"\u{FEFF}",with:"")
        let pattern = #"(?m)^((?:\d{1,}:)?\d{2}:\d{2}[,.]\d{3})\s+-->\s+((?:\d{1,}:)?\d{2}:\d{2}[,.]\d{3})[^\n]*\n([\s\S]*?)(?=\n\s*\n|\z)"#
        guard let regex = try? NSRegularExpression(pattern:pattern) else { return [] }
        let source = text as NSString
        return regex.matches(in:text,range:NSRange(location:0,length:source.length)).compactMap { match in
            func seconds(_ value:String) -> Double { let p = value.replacingOccurrences(of:",",with:".").split(separator:":").compactMap { Double($0) };return p.count == 3 ? p[0]*3600+p[1]*60+p[2] : p.count == 2 ? p[0]*60+p[1] : 0 }
            let start = seconds(source.substring(with:match.range(at:1))),end = seconds(source.substring(with:match.range(at:2)))
            guard end>start else { return nil }
            let text = source.substring(with:match.range(at:3)).replacingOccurrences(of:#"<[^>]*>"#,with:"",options:.regularExpression)
                .replacingOccurrences(of:"&amp;",with:"&").replacingOccurrences(of:"&lt;",with:"<").replacingOccurrences(of:"&gt;",with:">").replacingOccurrences(of:"&quot;",with:"\"")
            return SubtitleCue(start:start,end:end,text:text)
        }.sorted { $0.start < $1.start }
    }
    static func text(_ cues:[SubtitleCue],time:Double,delay:Double) -> String { cues.filter { $0.start<=time-delay && $0.end>time-delay }.map(\.text).joined(separator:"\n") }
    static func estimate(samples:[(Double,Double)],cues allCues:[SubtitleCue]) -> Double? {
        guard samples.count>=180,allCues.count>=4,let first = samples.first,let last = samples.last else { return nil }
        let cues = allCues.filter { $0.end>=first.0-13 && $0.start<=last.0+13 }
        let sorted = samples.map { $0.1 }.sorted(),low = sorted[Int(Double(samples.count)*0.15)],high = sorted[Int(Double(samples.count)*0.85)]
        guard high-low>0.002 else { return nil }
        let speech = samples.map { $0.1>low+(high-low)*0.35 ? 1.0:0.0 },n = Double(samples.count)
        let mean = speech.reduce(0,+)/n
        guard mean>0.12,mean<0.88 else { return nil }
        var scores:[(Double,Double)] = []
        for step in -120...120 {
            let delay = Double(step)/10;var active = 0.0,agree = 0.0
            for (i,sample) in samples.enumerated() { if cues.contains(where:{ $0.start<=sample.0-delay && $0.end>sample.0-delay }) { active+=1;agree+=speech[i] } }
            let sub = active/n,variance = mean*(1-mean)*sub*(1-sub)
            if sub>0.1 && sub<0.9 && variance>0 { scores.append((delay,(agree/n-mean*sub)/sqrt(variance))) }
        }
        scores.sort { $0.1>$1.1 }
        guard let best = scores.first,best.1>=0.35,abs(best.0)<11.9,let other = scores.first(where:{ abs($0.0-best.0)>1.5 }),best.1-other.1>=0.08 else { return nil }
        return best.0
    }
}
