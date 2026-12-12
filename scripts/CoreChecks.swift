import Foundation

@main
struct CoreChecks {
    static func main() throws {
        let base = URL(string: "https://example.com/folder/list.m3u")!
        let sample = """
        #EXTM3U
        #EXTINF:-1 tvg-name="RTP 1" group-title="Portugal, geral",RTP 1 HD
        ../live/test.ts?token=a%26b
        #EXTINF:-1 group-title="PT",SIC
        https://example.com/live/sic.ts
        #EXTINF:-1,Bloqueado
        javascript:alert(1)
        """
        let channels = try Provider.parseM3U(Data(sample.utf8), base: base)
        precondition(channels.count == 2, "Unsafe stream must be rejected")
        precondition(channels[0].group == "Portugal, geral", "Comma in quoted M3U metadata")
        precondition(channels[0].name == "RTP 1 HD")
        precondition(channels[0].url.absoluteString == "https://example.com/live/test.ts?token=a%26b")
        precondition(isPortugal("PT | Geral"))
        precondition(normalized("Emissão") == "emissao")
        let stream = Provider.streamURL(base: URL(string: "https://example.com/sub/")!, user: "user/name", password: "p/a&ss#%", id: "10")
        let path = URLComponents(url: stream, resolvingAgainstBaseURL: false)!.percentEncodedPath
        precondition(path == "/sub/live/user%2Fname/p%2Fa&ss%23%25/10.ts", "Credentials must stay in their path segments")
        let access = Access(mode: "xtream", server: "https://example.com/sub/get.php?old=1", user: "a&b", password: "s=e c")
        let endpoint = try access.api(action: "get_live_streams")
        let parts = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)!
        precondition(parts.path == "/sub/player_api.php")
        precondition(parts.queryItems?.first(where: { $0.name == "username" })?.value == "a&b")
        precondition(parts.queryItems?.first(where: { $0.name == "password" })?.value == "s=e c")
        let fullHD = Channel(name: "PT RTP 1 FHD 50fps", group: "PT", url: base)
        let ultraHD = Channel(name: "PT RTP 1 4K 25fps", group: "PT", url: URL(string: "https://example.com/4k.ts")!)
        let index = CatalogIndex([ultraHD, fullHD])
        precondition(index.portugal.count == 1, "Portugal channels must group their variants")
        precondition(index.portugal[0].channel.name == fullHD.name, "Smooth frame rate preferred")
        precondition(index.portugal[0].variants.count == 2)
        do {
            _ = try Provider.parseM3U(Data("<html>Denied</html>".utf8), base: base)
            fatalError("An HTML error page must not become a playlist")
        } catch AppError.message { }
        print("Native catalog checks passed")
        let movie = Channel(name:"Filme",group:"PT",url:URL(string:"https://example.com/movie/u/p/1.mp4")!)
        let liveCinema = Channel(name:"Cinema TV",group:"Movies",url:URL(string:"https://example.com/live/u/p/1.ts")!)
        precondition(movie.kind == .movie && liveCinema.kind == .live)
        precondition(CatalogIndex([movie,liveCinema]).channels.count == 1)
        precondition(CatalogIndex([movie,liveCinema]).allMedia.count == 2)
        let oldJSON = #"{"name":"Canal","group":"PT","url":"https://example.com/live/1.ts"}"#
        let oldChannel = try JSONDecoder().decode(Channel.self,from:Data(oldJSON.utf8))
        precondition(oldChannel.kind == .live)
        let srt = "1\r\n00:00:01,000 --> 00:00:02,400\r\nOlá\r\n\r\n2\r\n00:00:04,000 --> 00:00:06,000\r\n<b>Outra fala</b>"
        let parsed = SubtitleCore.parse(srt)
        precondition(parsed.count == 2 && parsed[1].text == "Outra fala")
        precondition(SubtitleCore.text(parsed,time:1.5,delay:2).isEmpty)
        precondition(SubtitleCore.text(parsed,time:3.5,delay:2) == "Olá")
        precondition(SubtitleCore.parse("<html>Erro</html>").isEmpty)
        let times:[(Double,Double)] = [(1,2.4),(4,6),(8,9),(11,14),(16,17),(19,22),(25,26),(28,31)]
        let cues = times.map { SubtitleCue(start:$0.0,end:$0.1,text:"Fala") }
        for delay in [2.4,-1.8] {
            let samples = (0..<350).map { i -> (Double,Double) in let t = Double(i)/10;return (t,SubtitleCore.text(cues,time:t,delay:delay).isEmpty ? 0.005:0.2) }
            precondition(abs((SubtitleCore.estimate(samples:samples,cues:cues) ?? 999)-delay)<0.15)
        }
        precondition(SubtitleCore.estimate(samples:(0..<350).map { (Double($0)/10,0) },cues:cues) == nil)
        let source = URL(string:"https://api.opensubtitles.com/api/v1/subtitles?query=Example")!
        precondition(OSRedirectRules.allowed(from:source,to:URL(string:"https://vip-api.opensubtitles.com/api/v1/subtitles?query=example")!))
        for target in ["http://api.opensubtitles.com/api/v1/subtitles", "https://evil.example/api/v1/subtitles", "https://api.opensubtitles.com/api/v1/login", "https://user:password@api.opensubtitles.com/api/v1/subtitles", "https://api.opensubtitles.com:444/api/v1/subtitles"] {
            precondition(!OSRedirectRules.allowed(from:source,to:URL(string:target)!))
        }
        let canonical = OSRedirectRules.canonical([URLQueryItem(name:"query",value:"Example Film"),URLQueryItem(name:"languages",value:"pt-PT")])
        precondition(canonical.map(\.name) == ["languages","query"] && canonical[0].value == "pt-pt" && canonical[1].value == "example film")
        print("OpenSubtitles canonical query and safe redirect checks passed")
        let captionY = SubtitleCore.center(fraction:0.72,length:589,extent:40,inset:190)
        precondition(captionY+20 <= 589-190-12, "Captions must remain above the controls")
        precondition(abs(SubtitleCore.center(fraction:0.72,length:589,extent:40)-589*0.72)<0.001)
        precondition(SubtitleCore.center(fraction:0,length:1000,extent:200)>=108)
        precondition(SubtitleCore.center(fraction:1,length:1000,extent:200)<=888)
        print("Subtitle safe placement checks passed")
        precondition(abs((SubtitleCore.measurementOffset(dateNanoseconds:10_400_000_000,nowTicks:240_000_000,numerator:125,denominator:3) ?? 999)-0.4)<0.001)
        precondition(SubtitleCore.measurementOffset(dateNanoseconds:10_400_000_000,nowTicks:10_000_000_000,numerator:1,denominator:1) == 0.4)
        precondition(SubtitleCore.measurementOffset(dateNanoseconds:0,nowTicks:10_000_000_000,numerator:1,denominator:1) == nil)
        print("VLC nanosecond timing checks passed for ARM and Intel timebases")
        print("VOD classification, old cache compatibility, SRT and synchronization checks passed")
    }
}
