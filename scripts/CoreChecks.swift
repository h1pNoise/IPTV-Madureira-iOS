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
    }
}
