import Foundation

// MARK: - GameBanana API (apiv11)

/// A game page on GameBanana, as the search and subfeed return it.
struct GBGame: Decodable, Identifiable, Hashable {
    var _idRow: Int
    var _sName: String
    var _sAbbreviation: String?
    var _aPreviewMedia: GBPreview?

    var id: Int { _idRow }
    var iconURL: URL? { _aPreviewMedia?.image(of: "icon") }
}

struct GBUser: Decodable, Hashable {
    var _sName: String
}

struct GBCategory: Decodable, Hashable {
    var _sName: String
}

struct GBImage: Decodable, Hashable {
    var _sType: String?
    var _sUrl: String?
    var _sBaseUrl: String?
    var _sFile: String?
    var _sFile530: String?
    var _sFile220: String?

    func url(size: Int? = nil) -> URL? {
        if let _sUrl, let url = URL(string: _sUrl) { return url }
        guard let _sBaseUrl else { return nil }
        let file = size == 220 ? (_sFile220 ?? _sFile530 ?? _sFile) : (_sFile530 ?? _sFile)
        guard let file else { return nil }
        return URL(string: _sBaseUrl + "/" + file)
    }
}

struct GBPreview: Decodable, Hashable {
    var _aImages: [GBImage]?

    func image(of type: String) -> URL? {
        _aImages?.first { $0._sType == type }?.url()
    }

    /// A landscape screenshot for a card, the widest the API lists.
    var cardImage: URL? {
        guard let images = _aImages else { return nil }
        let screenshots = images.filter { $0._sType == "screenshot" }
        return (screenshots.first?.url(size: 530)) ?? screenshots.first?.url() ?? image(of: "icon")
    }

    var screenshots: [URL] {
        (_aImages ?? []).filter { $0._sType == "screenshot" }.compactMap { $0.url() }
    }
}

struct GBMod: Decodable, Identifiable, Hashable {
    var _idRow: Int
    var _sName: String
    var _sProfileUrl: String?
    var _tsDateAdded: Int?
    var _bHasFiles: Bool?
    var _aPreviewMedia: GBPreview?
    var _aSubmitter: GBUser?
    var _aRootCategory: GBCategory?
    var _aSubCategory: GBCategory?
    var _nLikeCount: Int?
    var _nViewCount: Int?
    var _sVersion: String?

    var id: Int { _idRow }
    var imageURL: URL? { _aPreviewMedia?.cardImage }
    var author: String? { _aSubmitter?._sName }
    var profileURL: URL? { _sProfileUrl.flatMap(URL.init(string:)) }
    var category: String? {
        let parts = [_aRootCategory?._sName, _aSubCategory?._sName].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

struct GBMetadata: Decodable {
    var _nRecordCount: Int?
    var _nPerpage: Int?
    var _bIsComplete: Bool?
}

struct GBFeed: Decodable {
    var _aMetadata: GBMetadata?
    var _aRecords: [GBMod]?
}

struct GBGameFeed: Decodable {
    var _aMetadata: GBMetadata?
    var _aRecords: [GBGame]?
}

struct GBGameRef: Decodable {
    var _idRow: Int
    var _sName: String
}

struct GBFile: Decodable, Identifiable, Hashable {
    var _idRow: Int
    var _sFile: String
    var _nFilesize: Int64?
    var _sDownloadUrl: String

    var id: Int { _idRow }
    var downloadURL: URL? { URL(string: _sDownloadUrl) }
    var sizeLabel: String {
        guard let _nFilesize else { return "" }
        return ByteCountFormatter.string(fromByteCount: _nFilesize, countStyle: .file)
    }
}

struct GBModDetail: Decodable {
    var _idRow: Int
    var _sName: String
    var _sText: String?
    var _aFiles: [GBFile]?
    var _aGame: GBGameRef?
    var _aSubmitter: GBUser?
    var _aRootCategory: GBCategory?
    var _aSubCategory: GBCategory?
    var _nLikeCount: Int?
    var _nViewCount: Int?
    var _nDownloadCount: Int?
    var _sVersion: String?
    var _aPreviewMedia: GBPreview?

    var author: String? { _aSubmitter?._sName }
    var images: [URL] { _aPreviewMedia?.screenshots ?? [] }
    var category: String? {
        let parts = [_aRootCategory?._sName, _aSubCategory?._sName].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// The submission text with tags and entities removed, short enough for a sheet.
    var plainText: String {
        guard var text = _sText else { return "" }
        text = text.replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: .regularExpression)
        text = text.replacingOccurrences(of: "</p>", with: "\n")
        text = text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: "&amp;", with: "&")
        text = text.replacingOccurrences(of: "&quot;", with: "\"")
        text = text.replacingOccurrences(of: "&#039;", with: "'")
        text = text.replacingOccurrences(of: "&lt;", with: "<")
        text = text.replacingOccurrences(of: "&gt;", with: ">")
        text = text.replacingOccurrences(of: "&nbsp;", with: " ")
        text = text.replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// A GameBanana page chosen for one Switch title ID.
struct GBLink: Codable, Hashable {
    var gameID: Int
    var name: String
    var iconURL: String?
}

enum GameBananaError: Error, LocalizedError {
    case message(String)
    var errorDescription: String? {
        if case .message(let text) = self { return text }
        return nil
    }
}

@MainActor
final class GameBanana: ObservableObject {
    enum Sort: String, CaseIterable, Identifiable {
        case newest = "new"
        case popular = "default"
        var id: String { rawValue }
        var label: String {
            switch self {
            case .newest: return L.t("Nouveautés", "Newest")
            case .popular: return L.t("Populaires", "Popular")
            }
        }
    }

    @Published private(set) var isBusy = false

    private var cache: [String: (Date, Data)] = [:]
    private let session: URLSession

    init() {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 25
        configuration.httpAdditionalHeaders = [
            "User-Agent": "NXNStudio/1.0 (macOS mod browser)",
            "Accept": "application/json",
        ]
        session = URLSession(configuration: configuration)
    }

    // MARK: Endpoints

    func searchGames(_ query: String) async throws -> [GBGame] {
        let term = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? query
        let url = URL(string: "https://gamebanana.com/apiv11/Util/Search/Results?_sSearchString=\(term)&_sModelName=Game&_nPerpage=15")!
        return try await get(url, as: GBGameFeed.self)._aRecords ?? []
    }

    func mods(game: Int, page: Int, sort: Sort) async throws -> GBFeed {
        let url = URL(string: "https://gamebanana.com/apiv11/Game/\(game)/Subfeed?_nPage=\(page)&_sSort=\(sort.rawValue)&_csvModelInclusions=Mod&_nPerpage=15")!
        return try await get(url, as: GBFeed.self)
    }

    func searchMods(game: Int, query: String, page: Int) async throws -> GBFeed {
        let term = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? query
        let url = URL(string: "https://gamebanana.com/apiv11/Util/Search/Results?_sModelName=Mod&_sSearchString=\(term)&_idGameRow=\(game)&_nPage=\(page)&_nPerpage=15")!
        return try await get(url, as: GBFeed.self)
    }

    func detail(mod: Int) async throws -> GBModDetail {
        let url = URL(string: "https://gamebanana.com/apiv11/Mod/\(mod)/ProfilePage")!
        return try await get(url, as: GBModDetail.self)
    }

    // MARK: Transport

    private func get<T: Decodable>(_ url: URL, as type: T.Type) async throws -> T {
        let key = url.absoluteString
        if let (date, data) = cache[key], Date().timeIntervalSince(date) < 600 {
            return try JSONDecoder().decode(T.self, from: data)
        }

        isBusy = true
        defer { isBusy = false }

        var request = URLRequest(url: url)
        request.timeoutInterval = 25
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw GameBananaError.message(L.t("GameBanana ne répond pas (code \((response as? HTTPURLResponse)?.statusCode ?? -1)).",
                                              "GameBanana did not answer (status \((response as? HTTPURLResponse)?.statusCode ?? -1))."))
        }
        guard data.count < 20 << 20 else {
            throw GameBananaError.message(L.t("Réponse GameBanana trop volumineuse.", "GameBanana response is too large."))
        }
        let decoded = try JSONDecoder().decode(T.self, from: data)
        cache[key] = (Date(), data)
        return decoded
    }

    // MARK: Matching

    /// GameBanana has no all-time popularity sort for a game: the "default"
    /// feed mixes featured old mods with new ones. This ranks such a pool by
    /// likes, then views, so a Popular tab surfaces liked mods rather than the
    /// newest list again. One entry per mod.
    nonisolated static func rankedByLikes(_ mods: [GBMod]) -> [GBMod] {
        var byID: [Int: GBMod] = [:]
        for mod in mods { byID[mod.id] = mod }
        return byID.values.sorted {
            let left = ($0._nLikeCount ?? 0, $0._nViewCount ?? 0, $0._tsDateAdded ?? 0)
            let right = ($1._nLikeCount ?? 0, $1._nViewCount ?? 0, $1._tsDateAdded ?? 0)
            if left.0 != right.0 { return left.0 > right.0 }
            if left.1 != right.1 { return left.1 > right.1 }
            return left.2 > right.2
        }
    }

    /// The GameBanana page that names this game exactly, else the closest one
    /// above 0.9 (GameBanana lists platform variants separately).
    nonisolated static func bestGame(for name: String, in games: [GBGame]) -> GBGame? {
        let target = TitleMatcher.normalize(name)
        if let exact = games.first(where: { TitleMatcher.normalize($0._sName) == target }) {
            return exact
        }
        let scored = games
            .map { ($0, TitleMatcher.score(candidate: $0._sName, target: name)) }
            .filter { $0.1 >= 0.9 }
            .sorted { $0.1 > $1.1 }
        return scored.first?.0
    }
}
