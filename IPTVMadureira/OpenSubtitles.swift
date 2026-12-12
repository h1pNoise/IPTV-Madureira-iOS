import Foundation
import SwiftUI
import Security

struct OSCredentials: Codable {
    var key = "", token = "", host = "api.opensubtitles.com", user = ""
}
enum OSVault {
    static var query: [String: Any] { [kSecClass as String:kSecClassGenericPassword, kSecAttrService as String:"pt.madureira.iptv.opensubtitles",kSecAttrAccount as String:"session"] }
    static func load() -> OSCredentials? {
        var q = query; q[kSecReturnData as String] = true
        var value: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary,&value) == errSecSuccess, let data = value as? Data else { return nil }
        return try? JSONDecoder().decode(OSCredentials.self,from:data)
    }
    static func clear() { SecItemDelete(query as CFDictionary) }
    static func save(_ value: OSCredentials) throws {
        let data = try JSONEncoder().encode(value)
        let status = SecItemUpdate(query as CFDictionary,[kSecValueData as String:data] as CFDictionary)
        if status == errSecItemNotFound {
            var item = query;item[kSecValueData as String] = data;item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            guard SecItemAdd(item as CFDictionary,nil) == errSecSuccess else { throw AppError.message("A sessão está ligada, mas não foi possível guardá-la no Keychain.") }
        } else if status != errSecSuccess { throw AppError.message("Não foi possível guardar a sessão.") }
    }
}
@MainActor final class OpenSubtitleAccount: ObservableObject {
    @Published var credentials = OSVault.load() ?? OSCredentials()
    @Published var remember = OSVault.load() != nil
    private(set) var revision = UUID()
    func disconnect() { revision = UUID();credentials = OSCredentials(); OSVault.clear() }
    func connect(key: String,user: String,password: String) async throws {
        let version = revision
        let result = try await OSService.api(OSCredentials(key:key),path:"login",body:["username":user,"password":password])
        try Task.checkCancellation()
        guard version == revision else { return }
        let token = Provider.string(result["token"]), host = Provider.string(result["base_url"])
        guard !token.isEmpty, token.utf8.count <= 4096,token.unicodeScalars.allSatisfy({ $0.value >= 33 && $0.value <= 126 }) else { throw AppError.message("Resposta de autenticação inválida.") }
        let allowed = ["api.opensubtitles.com","vip-api.opensubtitles.com"]
        let nextHost = host.isEmpty ? "api.opensubtitles.com" : host
        guard allowed.contains(nextHost) else { throw AppError.message("O OpenSubtitles devolveu um servidor inesperado.") }
        credentials = OSCredentials(key:key,token:token,host:nextHost,user:user)
        if remember { try OSVault.save(credentials) } else { OSVault.clear() }
    }
}
final class OSNoRedirect: NSObject, URLSessionTaskDelegate {
    private var redirects: [Int:Int] = [:]
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard let original = task.originalRequest,let from = original.url,let to = request.url,
              (original.httpMethod ?? "GET") == "GET",OSRedirectRules.allowed(from:from,to:to),
              redirects[task.taskIdentifier,default:0]<3 else { completionHandler(nil);return }
        redirects[task.taskIdentifier,default:0]+=1
        var next = request
        // URLSession may strip Authorization on host changes. Restore it only after strict validation.
        for field in ["Api-Key","Authorization","User-Agent","Accept"] { next.setValue(original.value(forHTTPHeaderField:field),forHTTPHeaderField:field) }
        completionHandler(next)
    }
}
enum OSService {
    static let hosts = ["api.opensubtitles.com","vip-api.opensubtitles.com"]
    static func data(_ request: URLRequest) async throws -> Data {
        let config = URLSessionConfiguration.ephemeral;config.timeoutIntervalForRequest = 20;config.timeoutIntervalForResource = 35
        let session = URLSession(configuration:config,delegate:OSNoRedirect(),delegateQueue:nil)
        defer { session.invalidateAndCancel() }
        let (bytes,response) = try await session.bytes(for:request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let text = [401:"A sessão expirou ou os dados de acesso não estão corretos.",403:"A chave API foi recusada ou não tens permissão.",406:"A quota de descargas foi atingida.",429:"Demasiados pedidos. Aguarda e tenta novamente."][status] ?? "O OpenSubtitles recusou o pedido (HTTP \(status))."
            throw AppError.message(text)
        }
        guard response.expectedContentLength <= 2*1024*1024 else { throw AppError.message("A resposta ultrapassa 2 MB.") }
        var data = Data()
        for try await byte in bytes { try Task.checkCancellation();guard data.count < 2*1024*1024 else { throw AppError.message("A resposta ultrapassa 2 MB.") };data.append(byte) }
        return data
    }
    static func api(_ account: OSCredentials,path:String,query:[URLQueryItem] = [],body:[String:Any]? = nil) async throws -> [String:Any] {
        guard hosts.contains(account.host),["login","subtitles","download"].contains(path),account.key.count >= 8,account.key.count <= 512,
              account.key.unicodeScalars.allSatisfy({ $0.value >= 33 && $0.value <= 126 }) else { throw AppError.message("Introduz uma chave API válida na conta OpenSubtitles.") }
        var parts = URLComponents(string:"https://\(account.host)/api/v1/\(path)")!
        if !query.isEmpty { parts.queryItems = OSRedirectRules.canonical(query) }
        var request = URLRequest(url:parts.url!);request.setValue(account.key,forHTTPHeaderField:"Api-Key");request.setValue("IPTVMadureira v1.1",forHTTPHeaderField:"User-Agent");request.setValue("application/json",forHTTPHeaderField:"Accept")
        if !account.token.isEmpty { request.setValue("Bearer " + account.token,forHTTPHeaderField:"Authorization") }
        if let body { request.httpMethod = "POST";request.setValue("application/json",forHTTPHeaderField:"Content-Type");request.httpBody = try JSONSerialization.data(withJSONObject:body) }
        let value = try await data(request)
        guard let json = try JSONSerialization.jsonObject(with:value) as? [String:Any] else { throw AppError.message("Resposta OpenSubtitles inválida.") };return json
    }
    static func download(_ account: OSCredentials,id:Int) async throws -> String {
        let value = try await api(account,path:"download",body:["file_id":id,"sub_format":"srt"])
        guard let url = URL(string:Provider.string(value["link"])),url.scheme == "https",url.user == nil,url.password == nil,
              ["opensubtitles.com","www.opensubtitles.com","dl.opensubtitles.com"].contains(url.host?.lowercased() ?? "") else { throw AppError.message("Endereço de legenda inesperado.") }
        // Credentials must never be forwarded to the download link.
        let result = try await data(URLRequest(url:url))
        guard let text = String(data:result,encoding:.utf8),text.contains("-->") else { throw AppError.message("A resposta não contém uma legenda SRT válida.") };return text
    }
}
struct OSAccountScreen: View {
    @EnvironmentObject private var account: OpenSubtitleAccount
    @Environment(\.dismiss) private var dismiss
    @State private var key = ""
    @State private var user = ""
    @State private var password = ""
    @State private var message = ""
    @State private var loading = false
    @State private var task: Task<Void,Never>?
    var body: some View {
        NavigationStack {
            Form {
                Section("Conta OpenSubtitles.com") {
                    TextField("Chave API pessoal",text:$key).textInputAutocapitalization(.never).autocorrectionDisabled().privacySensitive()
                    TextField("Utilizador",text:$user).textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("Palavra-passe",text:$password)
                    Toggle("Guardar sessão neste iPhone",isOn:$account.remember)
                    Button("Ligar conta") {
                        loading = true;message = ""
                        task = Task { do { try await account.connect(key:key.trimmingCharacters(in:.whitespacesAndNewlines),user:user,password:password);password = "";message = "Conta ligada." } catch { message = error is AppError ? error.localizedDescription : "Não foi possível ligar. Verifica a ligação e os dados da conta." };loading = false }
                    }.disabled(loading)
                    if loading { ProgressView() }
                    Text(account.credentials.token.isEmpty ? "Conta não ligada." : "Ligado como \(account.credentials.user)").font(.caption)
                    Button("Desligar e apagar sessão",role:.destructive) { task?.cancel();account.disconnect();key = "";user = "";password = "" }
                }
                Section("Como obter a chave API") {
                    Text("Entra em OpenSubtitles.com, abre API Consumers e regista uma aplicação para uso pessoal. Copia a chave para o campo acima. Cada utilizador usa a sua chave.")
                    Link("Obter a minha chave API",destination:URL(string:"https://www.opensubtitles.com/en/consumers")!)
                    Text("A palavra-passe só é usada no login. A chave e o token ficam no Keychain se ativares Guardar sessão. Selecionar uma legenda para descarregar consome quota da conta.").font(.caption)
                }
                if !message.isEmpty { Text(message).foregroundColor(.secondary) }
            }.navigationTitle("OpenSubtitles").toolbar { ToolbarItem(placement:.confirmationAction) { Button("Fechar") { dismiss() } } }
            .onAppear { key = account.credentials.key;user = account.credentials.user }
            .onDisappear { task?.cancel();password = "" }
        }
    }
}
struct OSMatch: Identifiable { let id: Int;let name: String;let language: String }
struct OSSearchScreen: View {
    @EnvironmentObject private var account: OpenSubtitleAccount
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var engine: PlaybackEngine
    let channel: Channel
    @State private var title = ""
    @State private var language = "pt-PT"
    @State private var season = ""
    @State private var episode = ""
    @State private var message = ""
    @State private var matches: [OSMatch] = []
    @State private var busy = false
    @State private var showAccount = false
    @State private var task: Task<Void,Never>?
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button(account.credentials.token.isEmpty ? "Ligar conta OpenSubtitles" : "Conta: " + account.credentials.user) { showAccount = true }
                    TextField("Título",text:$title)
                    Picker("Idioma",selection:$language) { Text("Português PT").tag("pt-PT");Text("Português BR").tag("pt-BR");Text("Inglês").tag("en");Text("Espanhol").tag("es") }
                    TextField("Temporada (opcional)",text:$season).keyboardType(.numberPad)
                    TextField("Episódio (opcional)",text:$episode).keyboardType(.numberPad)
                    Button("Pesquisar legendas") { search() }.disabled(busy || account.credentials.token.isEmpty)
                    if busy { ProgressView() }
                    Text(message).font(.caption)
                }
                Section("Escolhe uma legenda · consome uma descarga") {
                    ForEach(matches) { match in Button {
                        busy = true
                        let source = engine.sourceID,version = account.revision,credentials = account.credentials
                        task = Task { do { let text = try await OSService.download(credentials,id:match.id);try Task.checkCancellation();guard source == engine.sourceID,version == account.revision else { busy = false;return };try engine.loadCaptions(text);message = "Legenda aplicada. Ajusta posição/tamanho/atraso no HUD." } catch { message = error is AppError ? error.localizedDescription : "Não foi possível descarregar esta legenda." };busy = false }
                    } label: { VStack(alignment:.leading) { Text("Aplicar · " + match.name);Text(match.language).font(.caption) } }.disabled(busy) }
                }
            }.navigationTitle("OpenSubtitles").toolbar { ToolbarItem(placement:.confirmationAction) { Button("Fechar") { dismiss() } } }
            .onAppear { title = channel.subtitleTitle ?? channel.name;season = channel.subtitleSeason.map(String.init) ?? "";episode = channel.subtitleEpisode.map(String.init) ?? "" }
            .onDisappear { task?.cancel() }
            .sheet(isPresented:$showAccount) { OSAccountScreen() }
        }
    }
    private func search() {
        let source = engine.sourceID, version = account.revision, credentials = account.credentials
        guard !title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { message = "Introduz um título.";return }
        var query = [URLQueryItem(name:"query",value:title.trimmingCharacters(in:.whitespacesAndNewlines)),URLQueryItem(name:"languages",value:language)]
        for (key,value) in [("season_number",season),("episode_number",episode)] { if !value.isEmpty { guard let number = Int(value),number>0,number<10000 else { message = "Temporada ou episódio inválido.";return };query.append(URLQueryItem(name:key,value:value)) } }
        busy = true;matches = [];message = ""
        task = Task { do {
            let response = try await OSService.api(credentials,path:"subtitles",query:query);try Task.checkCancellation();guard source == engine.sourceID,version == account.revision else { busy = false;return }
            var seen = Set<Int>()
            for row in response["data"] as? [[String:Any]] ?? [] {
                let info = row["attributes"] as? [String:Any] ?? [:]
                for file in info["files"] as? [[String:Any]] ?? [] { if let id = Int(Provider.string(file["file_id"])),seen.insert(id).inserted,matches.count<60 { matches.append(OSMatch(id:id,name:Provider.string(file["file_name"]),language:Provider.string(info["language"]))) } }
            }
            message = matches.isEmpty ? "Não foram encontradas legendas. Experimenta outro título ou idioma." : "\(matches.count) legendas encontradas."
        } catch { message = error is AppError ? error.localizedDescription : "Não foi possível pesquisar as legendas." };busy = false }
    }
}
