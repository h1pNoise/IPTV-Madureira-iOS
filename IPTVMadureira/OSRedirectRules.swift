import Foundation

enum OSRedirectRules {
    static let apiHosts = ["api.opensubtitles.com","vip-api.opensubtitles.com"]
    static let downloadHosts = ["opensubtitles.com","www.opensubtitles.com","dl.opensubtitles.com"]
    static func allowed(from:URL,to:URL) -> Bool {
        guard from.scheme == "https",to.scheme == "https",to.user == nil,to.password == nil,
              to.port == nil || to.port == 443,to.fragment == nil else { return false }
        if apiHosts.contains(from.host?.lowercased() ?? "") {
            return apiHosts.contains(to.host?.lowercased() ?? "") && from.path == "/api/v1/subtitles" && to.path == from.path
        }
        return downloadHosts.contains(from.host?.lowercased() ?? "") && downloadHosts.contains(to.host?.lowercased() ?? "")
    }
    static func canonical(_ query:[URLQueryItem]) -> [URLQueryItem] {
        query.map { URLQueryItem(name:$0.name.lowercased(),value:$0.value?.lowercased()) }.sorted { $0.name < $1.name }
    }
}
