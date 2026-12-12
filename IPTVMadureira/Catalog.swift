import Foundation
import Combine
import Security
import CryptoKit

struct Access: Codable {
    var mode = "xtream"
    var server = ""
    var user = ""
    var password = ""

    var fingerprint: String {
        let data = (try? JSONEncoder().encode([mode, server, user, password])) ?? Data()
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    func api(action: String, stream: String? = nil) throws -> URL {
        var url = try Provider.validURL(server)
        if ["get.php", "player_api.php"].contains(url.lastPathComponent) {
            url.deleteLastPathComponent()
        }
        url.appendPathComponent("player_api.php")
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        parts.queryItems = [URLQueryItem(name: "username", value: user),
                            URLQueryItem(name: "password", value: password),
                            URLQueryItem(name: "action", value: action)]
        if let stream { parts.queryItems?.append(URLQueryItem(name: "stream_id", value: stream)) }
        return parts.url!
    }
}

struct Channel: Codable, Identifiable, Hashable {
    var name: String
    var group: String
    var url: URL
    var logo: URL?
    var streamID: String?
    var contentType: String?
    var seriesID: String?
    var subtitleTitle: String?
    var subtitleSeason: Int?
    var subtitleEpisode: Int?
    var id: String { name + "|" + group }
}

struct ChannelChoice: Identifiable {
    var variants: [Channel]
    var number = 0
    var id: String { variants[0].id }
    var channel: Channel { variants[0] }
}

enum AppError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        if case .message(let text) = self { return text }
        return nil
    }
}

enum AccessVault {
    private static let service = "pt.madureira.iptv.ios.access"
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: "provider"]
    }

    static func load() throws -> Access? {
        var request = query
        request[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else {
            throw AppError.message("Não foi possível recuperar o acesso guardado.")
        }
        return try JSONDecoder().decode(Access.self, from: data)
    }

    static func save(_ access: Access) throws {
        let data = try JSONEncoder().encode(access)
        let update = [kSecValueData as String: data]
        let status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else {
                throw AppError.message("Não foi possível guardar o acesso no iPhone.")
            }
        } else if status != errSecSuccess {
            throw AppError.message("Não foi possível atualizar o acesso guardado.")
        }
    }

    static func clear() { SecItemDelete(query as CFDictionary) }
}

struct CatalogSnapshot: Codable {
    let fingerprint: String
    let channels: [Channel]
}

enum CatalogDisk {
    static var file: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("catalog.json")
    }
    static func read(for access: Access) -> [Channel]? {
        guard let data = try? Data(contentsOf: file),
              let saved = try? JSONDecoder().decode(CatalogSnapshot.self, from: data),
              saved.fingerprint == access.fingerprint, !saved.channels.isEmpty else { return nil }
        return saved.channels
    }
    static func write(_ channels: [Channel], access: Access) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(CatalogSnapshot(fingerprint: access.fingerprint, channels: channels))
        var options: Data.WritingOptions = [.atomic]
        #if os(iOS)
        options.insert(.completeFileProtection)
        #endif
        try data.write(to: file, options: options)
        var url = file
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
    }
    static func clear() { try? FileManager.default.removeItem(at: file) }
}

enum Provider {
    static func validURL(_ text: String) throws -> URL {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              url.host != nil, url.user == nil, url.password == nil else {
            throw AppError.message("Introduz um endereço HTTP ou HTTPS válido.")
        }
        return url
    }

    static func download(_ url: URL) async throws -> (Data, URL) {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        request.setValue("IPTVMadureira/1.0 iOS", forHTTPHeaderField: "User-Agent")
        let (file, response) = try await URLSession.shared.download(for: request)
        defer { try? FileManager.default.removeItem(at: file) }
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw AppError.message("O fornecedor recusou o pedido (HTTP \(status)).")
        }
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        guard ((attributes[.size] as? NSNumber)?.intValue ?? Int.max) <= 128 * 1024 * 1024 else {
            throw AppError.message("A lista ultrapassa o limite de 128 MB.")
        }
        return (try Data(contentsOf: file), response.url ?? url)
    }

    static func json(_ url: URL) async throws -> Any {
        let (data, _) = try await download(url)
        do { return try JSONSerialization.jsonObject(with: data) }
        catch { throw AppError.message("O fornecedor devolveu uma resposta inválida. Confirma o endereço e o acesso.") }
    }

    static func load(_ access: Access) async throws -> [Channel] {
        if access.mode == "m3u" {
            let (data, resolved) = try await download(validURL(access.server))
            return try parseM3U(data, base: resolved)
        }
        guard !access.user.isEmpty && !access.password.isEmpty else {
            throw AppError.message("Introduz o utilizador e a palavra-passe.")
        }
        async let categories = json(access.api(action: "get_live_categories"))
        let streams: Any
        do { streams = try await json(access.api(action: "get_live_streams")) }
        catch {
            // Some providers expose M3U but reject their Xtream catalog endpoint.
            var parts = URLComponents(url: try access.api(action: ""), resolvingAgainstBaseURL: false)!
            parts.path = parts.path.replacingOccurrences(of: "player_api.php", with: "get.php")
            parts.queryItems = [URLQueryItem(name: "username", value: access.user), URLQueryItem(name: "password", value: access.password),
                                URLQueryItem(name: "type", value: "m3u_plus"), URLQueryItem(name: "output", value: "ts")]
            let (data, base) = try await download(parts.url!)
            return try parseM3U(data, base: base)
        }
        guard let rows = streams as? [[String: Any]] else { throw AppError.message("A lista Xtream não contém canais válidos.") }
        let groups = (try? await categories) as? [[String: Any]] ?? []
        var names: [String: String] = [:]
        for group in groups { names[string(group["category_id"])] = string(group["category_name"]) }
        var base = try access.api(action: "")
        base.deleteLastPathComponent()
        var components = URLComponents(url: base, resolvingAgainstBaseURL: false)!
        components.query = nil
        base = components.url!
        return try rows.compactMap { row in
            try Task.checkCancellation()
            let id = string(row["stream_id"])
            guard !id.isEmpty else { return nil }
            let stream = streamURL(base: base, user: access.user, password: access.password, id: id)
            return Channel(name: string(row["name"]), group: names[string(row["category_id"])] ?? "Sem categoria", url: stream,
                           logo: try? validURL(string(row["stream_icon"])), streamID: id)
        }
    }

    static func string(_ value: Any?) -> String {
        if let text = value as? String { return text }
        if let number = value as? NSNumber { return number.stringValue }
        return ""
    }

    static func streamURL(base: URL, user: String, password: String, id: String) -> URL {
        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#%"))
        let path = [user, password, id + ".ts"].map { $0.addingPercentEncoding(withAllowedCharacters: allowed)! }
        var parts = URLComponents(url: base, resolvingAgainstBaseURL: false)!
        parts.percentEncodedPath = parts.percentEncodedPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        parts.percentEncodedPath = "/" + ([parts.percentEncodedPath, "live"].filter { !$0.isEmpty } + path).joined(separator: "/")
        return parts.url!
    }

    static func parseM3U(_ data: Data, base: URL) throws -> [Channel] {
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1),
              text.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}"))).hasPrefix("#EXTM3U") else {
            throw AppError.message("A resposta não é uma lista M3U válida.")
        }
        let attributes = try NSRegularExpression(pattern: #"([\w-]+)="([^"]*)""#)
        var metadata: (String, String, URL?)?
        var channels: [Channel] = []
        var lineNumber = 0
        for raw in text.split(whereSeparator: \.isNewline) {
            lineNumber += 1
            if lineNumber % 1000 == 0 { try Task.checkCancellation() }
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("#EXTINF:") {
                let source = line as NSString
                var values: [String: String] = [:]
                var lastAttribute = 0
                for match in attributes.matches(in: line, range: NSRange(location: 0, length: source.length)) {
                    values[source.substring(with: match.range(at: 1))] = source.substring(with: match.range(at: 2))
                    lastAttribute = NSMaxRange(match.range)
                }
                let tail = source.substring(from: lastAttribute)
                let name = tail.firstIndex(of: ",").map { String(tail[tail.index(after: $0)...]).trimmingCharacters(in: .whitespaces) }
                metadata = (name.flatMap { $0.isEmpty ? nil : $0 } ?? values["tvg-name"] ?? "Canal",
                            values["group-title"] ?? "Sem categoria", values["tvg-logo"].flatMap { try? validURL($0) })
            } else if !line.isEmpty && !line.hasPrefix("#"), let info = metadata {
                if let resolved = URL(string: line, relativeTo: base)?.absoluteURL,
                   let stream = try? validURL(resolved.absoluteString) {
                    channels.append(Channel(name: info.0, group: info.1, url: stream, logo: info.2))
                }
                metadata = nil
            }
        }
        return channels
    }
}

func normalized(_ text: String) -> String {
    text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "pt_PT"))
}

func replacing(_ text: String, _ pattern: String, _ template: String = "") -> String {
    text.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
}

func isPortugal(_ text: String) -> Bool {
    text.contains("🇵🇹") || normalized(text).range(of: #"\b(pt|prt|por|portugal|portuguesa?)\b"#, options: .regularExpression) != nil
}

struct NosLineup: Decodable {
    var positions: [String: Int]
    var aliases: [String: String]
}

struct CatalogIndex {
    let channels: [Channel]
    let allMedia: [Channel]
    let byID: [String: Channel]
    let folders: [String]
    let groups: [String: [Channel]]
    let portugal: [ChannelChoice]

    init(_ allChannels: [Channel]) {
        allMedia = allChannels
        let channels = allChannels.filter { $0.kind == .live }
        self.channels = channels
        byID = Dictionary(channels.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        groups = Dictionary(grouping: channels, by: \.group)
        folders = groups.keys.sorted {
            if isPortugal($0) != isPortugal($1) { return isPortugal($0) }
            return $0.localizedStandardCompare($1) == .orderedAscending
        }
        let resource = Bundle.main.url(forResource: "nos-lineup", withExtension: "json")
        let lineup = resource.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(NosLineup.self, from: $0) }
        var variants: [String: [Channel]] = [:]
        for channel in channels {
            let name = normalized(channel.name)
            if name.range(of: #"^\s*[\[({|: -]*(br|brazil|brasil|uk|us|usa|es|esp|fr|fra|de|it)[\])}|: -]"#, options: .regularExpression) != nil { continue }
            var key = name.replacingOccurrences(of: "+", with: "plus")
            key = replacing(key, #"\b(cnn|mtv)\s+portugal\b"#, "$1portugal")
            key = replacing(key, #"[\[({]\s*([a-d]|\d{1,2})\s*[\])}]"#, " ")
            key = replacing(key, #"(?<![a-z])(8k|4k|uhd|fhd|full\s*hd|hd|sd|2160p?|1080[pi]?|720[pi]?|576[pi]?|480[pi]?)([-/]?(50|60)(fps)?)?(?![a-z])"#, " ")
            key = replacing(key, #"\b(pt|prt|por|portugal|portuguesa?|hevc|avc|[xh][ .-]?26[45]|hdr10?|dolby|\d+\s*fps|fps\d+|vip|premium|back[ -]?up|low|raw|original)\b"#, " ")
            key = replacing(key, "[^a-z0-9]")
            key = replacing(key, "(uhd|fhd|fullhd|hd|sd|4k|8k|h265|h264|hevc|1080p|720p|2160p)$")
            key = lineup?.aliases[key] ?? key
            if !key.isEmpty && (lineup?.positions[key] != nil || isPortugal(channel.name) || isPortugal(channel.group)) {
                variants[key, default: []].append(channel)
            }
        }
        portugal = variants.map { key, list in
            // Prefer a high frame rate before resolution for smoother live playback.
            let sorted = list.sorted { Self.score($0) > Self.score($1) }
            var seen = Set<URL>()
            return ChannelChoice(variants: sorted.filter { seen.insert($0.url).inserted }, number: lineup?.positions[key] ?? 0)
        }.sorted {
            let a = $0.number == 0 ? Int.max : $0.number
            let b = $1.number == 0 ? Int.max : $1.number
            return a == b ? $0.channel.name.localizedStandardCompare($1.channel.name) == .orderedAscending : a < b
        }
    }

    private static func score(_ channel: Channel) -> Int {
        let text = normalized(channel.name + " " + channel.group)
        let smooth = text.range(of: #"(50|60)\s*fps|fps\s*(50|60)|(hd|fhd)[ -]?(50|60)\b"#, options: .regularExpression) != nil
        let resolution = text.contains("4k") || text.contains("uhd") ? 2160 : text.contains("fhd") || text.contains("1080") ? 1080 : text.contains("hd") ? 720 : 576
        return (smooth ? 10000 : 0) + resolution
    }
}

@MainActor
final class LibraryModel: ObservableObject {
    @Published var index: CatalogIndex?
    @Published var busy = false
    @Published var message: String?
    @Published var access = Access()
    @Published var favorites = Set(UserDefaults.standard.stringArray(forKey: "favorites") ?? [])
    @Published var recent = UserDefaults.standard.stringArray(forKey: "recentChannels") ?? []
    private var restored = false
    private var connection: Task<Void, Never>?

    func restore() async {
        guard !restored else { return }
        restored = true
        do {
            if let saved = try AccessVault.load() {
                access = saved
                connect(useCache: true)
            }
        } catch { message = error.localizedDescription }
    }

    func connect(useCache: Bool = false) {
        guard !busy else { return }
        busy = true
        message = nil
        let input = access
        connection = Task {
            do {
                let result = try await Task.detached(priority: .userInitiated) { () -> CatalogIndex in
                    if useCache, let cached = CatalogDisk.read(for: input) { return CatalogIndex(cached) }
                    let channels = try await Provider.load(input)
                    guard !channels.isEmpty else { throw AppError.message("A lista não contém canais.") }
                    return CatalogIndex(channels)
                }.value
                try Task.checkCancellation()
                var warning: String?
                do { try AccessVault.save(input) }
                catch { warning = error.localizedDescription }
                if warning == nil {
                    do {
                        try await Task.detached { try CatalogDisk.write(result.allMedia, access: input) }.value
                    } catch { warning = "O acesso ficou guardado. A lista terá de ser descarregada ao voltar a abrir a app." }
                }
                index = result
                message = warning
            } catch is CancellationError {
            } catch { message = error.localizedDescription }
            busy = false
        }
    }

    func toggleFavorite(_ id: String) {
        if favorites.contains(id) { favorites.remove(id) } else { favorites.insert(id) }
        UserDefaults.standard.set(Array(favorites), forKey: "favorites")
    }

    func remember(_ id: String) {
        guard recent.first != id else { return }
        recent.removeAll { $0 == id }
        recent.insert(id, at: 0)
        recent = Array(recent.prefix(30))
        UserDefaults.standard.set(recent, forKey: "recentChannels")
    }

    func clearRecent() {
        recent = []
        UserDefaults.standard.removeObject(forKey: "recentChannels")
    }

    func signOut(forget: Bool) {
        connection?.cancel()
        connection = nil
        index = nil
        if forget {
            AccessVault.clear()
            CatalogDisk.clear()
            access = Access()
        }
    }
}
