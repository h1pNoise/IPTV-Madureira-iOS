import Foundation
import SwiftUI

enum MediaKind: String, CaseIterable { case live, movie, series }
extension Channel {
    var kind: MediaKind {
        if let contentType, let value = MediaKind(rawValue: contentType) { return value }
        let parts = url.pathComponents.map { $0.lowercased() }
        if parts.contains("series") { return .series }
        if parts.contains("movie") || ["mp4","mkv","avi","mov","m4v"].contains(url.pathExtension.lowercased()) { return .movie }
        return .live
    }
}

enum OnDemand {
    static func credentials(_ original: Access) -> Access? {
        if original.mode == "xtream" { return original }
        guard let url = try? Provider.validURL(original.server), let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let user = parts.queryItems?.first(where: { $0.name == "username" })?.value,
              let password = parts.queryItems?.first(where: { $0.name == "password" })?.value else { return nil }
        return Access(mode: "xtream", server: original.server, user: user, password: password)
    }
    static func endpoint(_ access: Access, action: String, extra: [URLQueryItem] = []) throws -> URL {
        var parts = URLComponents(url: try access.api(action: action), resolvingAgainstBaseURL: false)!
        parts.queryItems = (parts.queryItems ?? []) + extra
        return parts.url!
    }
    static func stream(_ access: Access, type: String, id: String, ext: String) throws -> URL {
        var base = try access.api(action: "")
        base.deleteLastPathComponent()
        var parts = URLComponents(url: base, resolvingAgainstBaseURL: false)!
        parts.query = nil
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/%?#")
        let segments = [type, access.user, access.password, id + "." + ext]
        parts.percentEncodedPath = parts.percentEncodedPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        parts.percentEncodedPath = "/" + ([parts.percentEncodedPath].filter { !$0.isEmpty } + segments.map { $0.addingPercentEncoding(withAllowedCharacters: allowed)! }).joined(separator: "/")
        return parts.url!
    }
    static func catalog(_ original: Access, kind: MediaKind) async throws -> [Channel] {
        guard let access = credentials(original) else { throw AppError.message("Esta lista M3U não fornece acesso ao catálogo Xtream. Só aparecem os filmes e episódios incluídos na lista.") }
        let movie = kind == .movie
        async let groupResult = Provider.json(endpoint(access, action: movie ? "get_vod_categories" : "get_series_categories"))
        let value = try await Provider.json(endpoint(access, action: movie ? "get_vod_streams" : "get_series"))
        guard let rows = value as? [[String: Any]] else { throw AppError.message("O fornecedor não disponibilizou este catálogo.") }
        let groups = (try? await groupResult) as? [[String: Any]] ?? []
        let names = Dictionary(groups.map { (Provider.string($0["category_id"]), Provider.string($0["category_name"])) }, uniquingKeysWith: { first,_ in first })
        return try rows.compactMap { row in
            try Task.checkCancellation()
            let id = Provider.string(row[movie ? "stream_id" : "series_id"])
            guard !id.isEmpty else { return nil }
            let ext = Provider.string(row["container_extension"])
            let url = try stream(access, type: movie ? "movie" : "series", id: id, ext: ext.isEmpty ? "mp4" : ext)
            return Channel(name: Provider.string(row["name"]), group: names[Provider.string(row["category_id"])] ?? "Sem categoria", url: url,
                logo: try? Provider.validURL(Provider.string(row[movie ? "stream_icon" : "cover"])), contentType: kind.rawValue, seriesID: movie ? nil : id)
        }
    }
    static func episodes(_ item: Channel, original: Access) async throws -> [Channel] {
        guard let id = item.seriesID, let access = credentials(original) else { return [item] }
        let data = try await Provider.json(endpoint(access, action: "get_series_info", extra: [URLQueryItem(name: "series_id", value: id)])) as? [String: Any]
        let seasons = data?["episodes"] as? [String: [[String: Any]]] ?? [:]
        var result: [Channel] = []
        for season in seasons.keys.sorted(by: { (Int($0) ?? 0) < (Int($1) ?? 0) }) {
            for row in (seasons[season] ?? []).sorted(by: { (Int(Provider.string($0["episode_num"])) ?? 0) < (Int(Provider.string($1["episode_num"])) ?? 0) }) {
                let id = Provider.string(row["id"]), ext = Provider.string(row["container_extension"]), episode = Provider.string(row["episode_num"])
                guard !id.isEmpty else { continue }
                let title = Provider.string(row["title"])
                let info = row["info"] as? [String: Any]
                result.append(Channel(name: title.isEmpty ? "\(item.name) · T\(season) E\(episode)" : title, group: "Temporada " + season,
                    url: try stream(access, type: "series", id: id, ext: ext.isEmpty ? "mp4" : ext),
                    logo: (try? Provider.validURL(Provider.string(info?["movie_image"]))) ?? item.logo,
                    contentType: "series", subtitleTitle: item.name, subtitleSeason: Int(season), subtitleEpisode: Int(episode)))
            }
        }
        if result.isEmpty { throw AppError.message("O fornecedor não devolveu episódios para esta série.") }
        return result
    }
}

struct OnDemandScreen: View {
    @ObservedObject var library: LibraryModel
    let kind: MediaKind
    @State private var items: [Channel] = []
    @State private var query = ""
    @State private var folder = ""
    @State private var loading = false
    @State private var message = ""
    @State private var series: Channel?
    @State private var playback: PlaybackSelection?
    private var filtered: [Channel] { items.filter { (folder.isEmpty || $0.group == folder) && (query.isEmpty || normalized($0.name).contains(normalized(query))) } }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if loading { ProgressView("A carregar o catálogo…") }
                if !message.isEmpty { Text(message).font(.caption).foregroundColor(.secondary) }
                Picker("Pasta", selection: $folder) {
                    Text("Todas as pastas").tag("")
                    ForEach(Array(Set(items.map(\.group))).sorted(), id: \.self) { Text($0).tag($0) }
                }.pickerStyle(.menu)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 135), spacing: 16)], spacing: 20) {
                    ForEach(filtered) { item in
                        Button {
                            if kind == .series && item.seriesID != nil { series = item }
                            else { playback = PlaybackSelection(queue: [ChannelChoice(variants: [item])], index: 0) }
                        } label: { PosterTile(item: item) }.buttonStyle(.plain)
                    }
                }
                if !loading && filtered.isEmpty { Text("Não existem títulos nesta seleção.").foregroundColor(.secondary) }
            }.padding()
        }.navigationTitle(kind == .movie ? "Filmes" : "Séries").searchable(text: $query, prompt: "Pesquisar títulos")
        .task {
            items = library.index?.allMedia.filter { $0.kind == kind } ?? []
            guard items.isEmpty else { return }
            loading = true
            do { items = try await OnDemand.catalog(library.access, kind: kind) } catch { message = error.localizedDescription }
            loading = false
        }
        .sheet(item: $series) { item in EpisodesScreen(library: library, series: item) }
        .fullScreenCover(item: $playback) { PlayerScreen(library: library, selection: $0) }
    }
}
struct PosterTile: View {
    let item: Channel
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            AsyncImage(url: item.logo) { image in image.resizable().scaledToFill() } placeholder: {
                ZStack { Color.gray.opacity(0.2); Image(systemName: "film").font(.largeTitle).foregroundColor(.cyan) }
            }.frame(height: 210).frame(maxWidth: .infinity).clipped().cornerRadius(12)
            Text(item.name).font(.subheadline.bold()).lineLimit(2).foregroundColor(.primary)
        }
    }
}
struct EpisodesScreen: View {
    @ObservedObject var library: LibraryModel
    let series: Channel
    @Environment(\.dismiss) private var dismiss
    @State private var episodes: [Channel] = []
    @State private var message = "A carregar episódios…"
    @State private var playback: PlaybackSelection?
    var body: some View {
        NavigationStack {
            List {
                if episodes.isEmpty { Text(message) }
                ForEach(Array(Set(episodes.map(\.group))).sorted(), id: \.self) { season in
                    Section(season) {
                        ForEach(episodes.filter { $0.group == season }) { episode in
                            Button(episode.name) { playback = PlaybackSelection(queue: episodes.map { ChannelChoice(variants: [$0]) }, index: episodes.firstIndex(of: episode) ?? 0) }
                        }
                    }
                }
            }.navigationTitle(series.name).toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fechar") { dismiss() } } }
            .task { do { episodes = try await OnDemand.episodes(series, original: library.access) } catch { message = error.localizedDescription } }
            .fullScreenCover(item: $playback) { PlayerScreen(library: library, selection: $0) }
        }
    }
}
