import CryptoKit
import Foundation
import Observation

/// Built-in shelves that appear on Home, in their default order.
enum HomeShelfKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case continueWatching
    case upNext
    case recentMovies
    case recentSeries
    case newEpisodes

    var id: String { rawValue }

    var title: String {
        switch self {
        case .continueWatching: "Continue watching"
        case .upNext: "Up next"
        case .recentMovies: "Recently added movies"
        case .recentSeries: "Recently added series"
        case .newEpisodes: "New episodes"
        }
    }

    var symbol: String {
        switch self {
        case .continueWatching: "play.circle"
        case .upNext: "arrow.forward.circle"
        case .recentMovies: "film"
        case .recentSeries: "tv"
        case .newEpisodes: "sparkles.tv"
        }
    }
}

/// A saved Library filter or Collection pinned to Home and/or the iPad sidebar.
struct PinnedSmartShelf: Codable, Hashable, Identifiable, Sendable {
    let id: String
    var title: String
    var category: String
    var libraryID: String
    var libraryName: String?
    var genreID: String
    var genreName: String?
    var watchStatus: String
    var favoritesOnly: Bool
    var sort: LibrarySort
    var direction: LibrarySortDirection
    var parentID: String?
    var parentType: String?
    var pinToHome: Bool
    var pinToSidebar: Bool

    init(
        id: String? = nil,
        title: String,
        category: String = "All",
        libraryID: String = "",
        libraryName: String? = nil,
        genreID: String = "",
        genreName: String? = nil,
        watchStatus: String = "Any",
        favoritesOnly: Bool = false,
        sort: LibrarySort = .title,
        direction: LibrarySortDirection? = nil,
        parentID: String? = nil,
        parentType: String? = nil,
        pinToHome: Bool = true,
        pinToSidebar: Bool = true
    ) {
        let safeCategory = BrowseScope.categories.contains(category) ? category : "All"
        let safeWatch = ["Any", "Unwatched", "Watched"].contains(watchStatus) ? watchStatus : "Any"
        let safeSort = sort == .latestEpisodeAdded && safeCategory != "Series" ? .recentlyAdded : sort
        let safeDirection = direction ?? safeSort.defaultDirection
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.category = safeCategory
        self.libraryID = libraryID
        self.libraryName = libraryName
        self.genreID = genreID
        self.genreName = genreName
        self.watchStatus = safeWatch
        self.favoritesOnly = favoritesOnly
        self.sort = safeSort
        self.direction = safeDirection
        self.parentID = parentID
        self.parentType = parentType
        self.pinToHome = pinToHome
        self.pinToSidebar = pinToSidebar
        self.id = id ?? Self.makeSignature(
            category: safeCategory,
            libraryID: libraryID,
            genreID: genreID,
            watchStatus: safeWatch,
            favoritesOnly: favoritesOnly,
            parentID: parentID,
            parentType: parentType
        )
    }

    var signature: String {
        Self.makeSignature(
            category: category,
            libraryID: libraryID,
            genreID: genreID,
            watchStatus: watchStatus,
            favoritesOnly: favoritesOnly,
            parentID: parentID,
            parentType: parentType
        )
    }

    static func makeSignature(
        category: String,
        libraryID: String,
        genreID: String,
        watchStatus: String,
        favoritesOnly: Bool,
        parentID: String?,
        parentType: String?
    ) -> String {
        let effectiveFavorites = favoritesOnly || category == "Favorites"
        let raw = [
            "cat=\(category)",
            "lib=\(libraryID)",
            "genre=\(genreID)",
            "watch=\(watchStatus)",
            "fav=\(effectiveFavorites ? "1" : "0")",
            "parent=\(parentID ?? "")",
            "ptype=\(parentType ?? "")"
        ].joined(separator: "|")
        let digest = SHA256.hash(data: Data(raw.utf8))
        return "pin-" + digest.prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    var query: LibraryQuery {
        LibraryQuery(
            search: "",
            category: category,
            sort: sort,
            direction: direction,
            libraryID: libraryID,
            genreID: genreID,
            watchStatus: watchStatus,
            favoritesOnly: favoritesOnly,
            parentID: parentID,
            parentType: parentType,
            isSearch: false
        )
    }

    var parentStub: MediaItem? {
        guard let parentID, !parentID.isEmpty else { return nil }
        return MediaItem(Id: parentID, Name: title, Type: parentType ?? "BoxSet")
    }

    var subtitle: String {
        if let parentType {
            switch parentType {
            case "BoxSet": return "Collection"
            case "Playlist": return "Playlist"
            default: return "Folder"
            }
        }
        var parts: [String] = []
        if let libraryName, !libraryName.isEmpty { parts.append(libraryName) }
        if category != "All" && category != "Favorites" { parts.append(category) }
        if let genreName, !genreName.isEmpty { parts.append(genreName) }
        if watchStatus != "Any" { parts.append(watchStatus) }
        if favoritesOnly || category == "Favorites" { parts.append("Favorites") }
        return parts.joined(separator: " · ")
    }

    var symbol: String {
        if let parentType {
            switch parentType {
            case "BoxSet": return "rectangle.stack"
            case "Playlist": return "text.badge.star"
            default: return "folder"
            }
        }
        if favoritesOnly || category == "Favorites" { return "heart" }
        switch category {
        case "Movies": return "film"
        case "Series": return "tv"
        case "Episodes": return "sparkles.tv"
        case "Collections": return "rectangle.stack"
        case "Playlists": return "text.badge.star"
        default: return "pin"
        }
    }

    /// Generates a plain display title when pinning from Library.
    static func suggestedTitle(
        category: String,
        libraryName: String?,
        genreName: String?,
        watchStatus: String,
        favoritesOnly: Bool,
        parentName: String?
    ) -> String {
        if let parentName = parentName?.trimmingCharacters(in: .whitespacesAndNewlines), !parentName.isEmpty {
            return parentName
        }
        var parts: [String] = []
        if watchStatus != "Any" { parts.append(watchStatus) }
        if favoritesOnly && category != "Favorites" { parts.append("Favorite") }
        if let genreName, !genreName.isEmpty { parts.append(genreName) }
        if let libraryName, !libraryName.isEmpty {
            parts.append(libraryName)
        } else if category != "All" {
            parts.append(category)
        }
        if parts.isEmpty { return "Library" }
        return parts.joined(separator: " ")
    }
}

/// Customizable Home screen order, visibility, and pinned smart shelves for one Jellyfin account.
struct HomeLayoutConfig: Codable, Equatable, Sendable {
    static let maxPinnedShelves = 24
    var version = 1
    var shelfOrder: [HomeShelfKind] = HomeShelfKind.allCases
    var hiddenShelves: Set<HomeShelfKind> = []
    var pinnedShelves: [PinnedSmartShelf] = []

    var visibleShelves: [HomeShelfKind] {
        normalized().shelfOrder.filter { !hiddenShelves.contains($0) }
    }

    var homePinnedShelves: [PinnedSmartShelf] {
        pinnedShelves.filter(\.pinToHome)
    }

    var sidebarPinnedShelves: [PinnedSmartShelf] {
        pinnedShelves.filter(\.pinToSidebar)
    }

    func normalized() -> HomeLayoutConfig {
        var copy = self
        copy.version = 1
        var seen = Set<HomeShelfKind>()
        var ordered: [HomeShelfKind] = []
        for shelf in copy.shelfOrder where seen.insert(shelf).inserted {
            ordered.append(shelf)
        }
        for shelf in HomeShelfKind.allCases where seen.insert(shelf).inserted {
            ordered.append(shelf)
        }
        copy.shelfOrder = ordered

        var seenPins = Set<String>()
        var dedupedPins: [PinnedSmartShelf] = []
        for pin in copy.pinnedShelves where !pin.title.isEmpty && seenPins.insert(pin.signature).inserted {
            dedupedPins.append(pin)
            if dedupedPins.count >= Self.maxPinnedShelves { break }
        }
        copy.pinnedShelves = dedupedPins
        return copy
    }
}

/// Persists customizable Home screen order and pinned Library shelves per Jellyfin account.
@MainActor @Observable final class HomePreferencesStore {
    static let shared = HomePreferencesStore()
    private static let keyPrefix = "reel.homeLayout.v1."

    private(set) var revision = 0
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var cache: [String: HomeLayoutConfig] = [:]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    private static func storageKey(for accountID: String) -> String {
        let digest = SHA256.hash(data: Data(accountID.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
        return keyPrefix + digest
    }

    func config(for accountID: String?) -> HomeLayoutConfig {
        guard let accountID, !accountID.isEmpty else { return HomeLayoutConfig() }
        // Read revision so SwiftUI views track changes cleanly.
        _ = revision
        if let cached = cache[accountID] { return cached }
        let loaded = readFromDefaults(accountID: accountID)
        cache[accountID] = loaded
        return loaded
    }

    func setShelfOrder(_ order: [HomeShelfKind], for accountID: String) {
        mutate(for: accountID) { config in
            config.shelfOrder = order
        }
    }

    func moveShelves(from offsets: IndexSet, to destination: Int, for accountID: String) {
        mutate(for: accountID) { config in
            var order = config.normalized().shelfOrder
            moveElements(&order, from: offsets, to: destination)
            config.shelfOrder = order
        }
    }

    func setShelfVisible(_ shelf: HomeShelfKind, visible: Bool, for accountID: String) {
        mutate(for: accountID) { config in
            if visible { config.hiddenShelves.remove(shelf) }
            else { config.hiddenShelves.insert(shelf) }
        }
    }

    func toggleShelf(_ shelf: HomeShelfKind, for accountID: String) {
        let current = config(for: accountID)
        setShelfVisible(shelf, visible: current.hiddenShelves.contains(shelf), for: accountID)
    }

    func isPinned(signature: String, for accountID: String?) -> Bool {
        guard let accountID, !accountID.isEmpty else { return false }
        return config(for: accountID).pinnedShelves.contains { $0.signature == signature }
    }

    func pin(_ shelf: PinnedSmartShelf, for accountID: String) {
        guard !shelf.title.isEmpty else { return }
        mutate(for: accountID) { config in
            if let index = config.pinnedShelves.firstIndex(where: { $0.signature == shelf.signature }) {
                config.pinnedShelves[index] = shelf
            } else if config.pinnedShelves.count < HomeLayoutConfig.maxPinnedShelves {
                config.pinnedShelves.append(shelf)
            }
        }
    }

    func unpin(id: String, for accountID: String) {
        mutate(for: accountID) { config in
            config.pinnedShelves.removeAll { $0.id == id }
        }
    }

    func unpin(signature: String, for accountID: String) {
        mutate(for: accountID) { config in
            config.pinnedShelves.removeAll { $0.signature == signature }
        }
    }

    func setPinDestinations(id: String, home: Bool, sidebar: Bool, for accountID: String) {
        mutate(for: accountID) { config in
            guard let index = config.pinnedShelves.firstIndex(where: { $0.id == id }) else { return }
            if !home && !sidebar {
                config.pinnedShelves.remove(at: index)
            } else {
                config.pinnedShelves[index].pinToHome = home
                config.pinnedShelves[index].pinToSidebar = sidebar
            }
        }
    }

    func movePinnedShelves(from offsets: IndexSet, to destination: Int, for accountID: String) {
        mutate(for: accountID) { config in
            var pins = config.pinnedShelves
            moveElements(&pins, from: offsets, to: destination)
            config.pinnedShelves = pins
        }
    }

    func resetBuiltInShelves(for accountID: String) {
        mutate(for: accountID) { config in
            config.shelfOrder = HomeShelfKind.allCases
            config.hiddenShelves = []
        }
    }

    func resetAll(for accountID: String) {
        guard !accountID.isEmpty else { return }
        let replacement = HomeLayoutConfig()
        cache[accountID] = replacement
        defaults.removeObject(forKey: Self.storageKey(for: accountID))
        revision += 1
    }

    func removeAccount(_ accountID: String) {
        guard !accountID.isEmpty else { return }
        cache[accountID] = nil
        defaults.removeObject(forKey: Self.storageKey(for: accountID))
        revision += 1
    }

    private func mutate(for accountID: String, _ transform: (inout HomeLayoutConfig) -> Void) {
        guard !accountID.isEmpty else { return }
        var current = cache[accountID] ?? readFromDefaults(accountID: accountID)
        transform(&current)
        let normalized = current.normalized()
        cache[accountID] = normalized
        if let data = try? JSONEncoder().encode(normalized) {
            defaults.set(data, forKey: Self.storageKey(for: accountID))
        }
        revision += 1
    }

    private func readFromDefaults(accountID: String) -> HomeLayoutConfig {
        guard let data = defaults.data(forKey: Self.storageKey(for: accountID)),
              let decoded = try? JSONDecoder().decode(HomeLayoutConfig.self, from: data) else {
            return HomeLayoutConfig()
        }
        return decoded.normalized()
    }

    /// SwiftUI-free array reorder matching `RangeReplaceableCollection.move(fromOffsets:toOffset:)`.
    private func moveElements<T>(_ array: inout [T], from offsets: IndexSet, to destination: Int) {
        let validOffsets = offsets.filter { $0 >= 0 && $0 < array.count }
        guard !validOffsets.isEmpty else { return }
        let moving = validOffsets.map { array[$0] }
        let removedBeforeDestination = validOffsets.filter { $0 < destination }.count
        for index in validOffsets.sorted(by: >) {
            array.remove(at: index)
        }
        let target = max(0, min(array.count, destination - removedBeforeDestination))
        array.insert(contentsOf: moving, at: target)
    }
}

/// Computes alphabetical quick-jump buckets for Library lists sorted by Title.
enum AlphabetIndex {
    static let letters: [String] = ["#"] + (65...90).compactMap { UnicodeScalar($0).map { String($0) } }

    /// Normalizes a title the same way Jellyfin constructs SortName (stripping leading articles).
    static func bucket(for title: String) -> String {
        var trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowered = trimmed.lowercased()
        for prefix in ["the ", "a ", "an "] where lowered.hasPrefix(prefix) && trimmed.count > prefix.count {
            trimmed = String(trimmed.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            break
        }
        let folded = trimmed.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        guard let scalar = folded.unicodeScalars.first(where: { CharacterSet.alphanumerics.contains($0) }) else {
            return "#"
        }
        let upper = String(scalar).uppercased()
        if let ascii = upper.unicodeScalars.first?.value, (65...90).contains(ascii) {
            return upper
        }
        return "#"
    }

    /// Maps each available bucket letter to the first matching item's listingID.
    static func anchors(for items: [MediaItem]) -> [String: String] {
        var result: [String: String] = [:]
        for item in items {
            let key = bucket(for: item.title)
            if result[key] == nil {
                result[key] = item.listingID
            }
        }
        return result
    }

    /// Letters in visual rail order (A to Z for ascending, Z to A for descending).
    static func orderedLetters(direction: LibrarySortDirection) -> [String] {
        direction == .ascending ? letters : Array(letters.reversed())
    }

    /// Resolves the target listingID for a scrubbed letter, falling back to the nearest populated letter.
    static func nearestAnchor(for letter: String, in anchors: [String: String], direction: LibrarySortDirection) -> (letter: String, listingID: String)? {
        if let exact = anchors[letter] { return (letter, exact) }
        let ordered = orderedLetters(direction: direction)
        guard let index = ordered.firstIndex(of: letter) else { return nil }
        for distance in 1..<ordered.count {
            if index + distance < ordered.count {
                let candidate = ordered[index + distance]
                if let target = anchors[candidate] { return (candidate, target) }
            }
            if index - distance >= 0 {
                let candidate = ordered[index - distance]
                if let target = anchors[candidate] { return (candidate, target) }
            }
        }
        return nil
    }
}

/// Safe URL scheme builder for handing off a direct stream to an installed external player on iOS.
enum ExternalPlayerApp: String, CaseIterable, Identifiable, Sendable {
    case infuse
    case vlc
    case outplayer

    var id: String { rawValue }

    var name: String {
        switch self {
        case .infuse: "Infuse"
        case .vlc: "VLC"
        case .outplayer: "Outplayer"
        }
    }

    var symbol: String {
        switch self {
        case .infuse: "play.rectangle.on.rectangle"
        case .vlc: "cone"
        case .outplayer: "arrow.up.forward.app"
        }
    }

    private static let rfc3986Unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    /// Builds a direct stream URL for the given Jellyfin item, refusing preview-protected servers and cross-origin endpoints.
    static func directStreamURL(item: MediaItem, source: MediaSource?, api: JellyfinAPI) -> URL? {
        guard !api.isSimulatorPreview, item.Type != "TvChannel", !item.isSeries, !item.isContainer else { return nil }
        guard !item.id.isEmpty, item.id.utf8.count <= 256,
              item.id.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95 }) else { return nil }
        guard let token = api.token, !token.isEmpty else { return nil }
        var query: [String: String] = ["static": "true", "ApiKey": token]
        if let sourceID = source?.Id, !sourceID.isEmpty {
            query["mediaSourceId"] = sourceID
        }
        let endpoint = api.url("Videos/\(item.id)/stream", query: query)
        guard JellyfinAPI.sameOrigin(endpoint, api.server),
              let parts = URLComponents(url: endpoint, resolvingAgainstBaseURL: false),
              parts.user == nil, parts.password == nil else { return nil }
        return endpoint
    }

    /// Encodes a validated stream URL into the external player's launch URL scheme.
    func handoffURL(for streamURL: URL) -> URL? {
        guard let scheme = streamURL.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = streamURL.host, !host.isEmpty,
              let parts = URLComponents(url: streamURL, resolvingAgainstBaseURL: false),
              parts.user == nil, parts.password == nil else { return nil }
        let raw = streamURL.absoluteString
        switch self {
        case .infuse:
            guard let encoded = raw.addingPercentEncoding(withAllowedCharacters: Self.rfc3986Unreserved) else { return nil }
            var components = URLComponents()
            components.scheme = "infuse"
            components.host = "x-callback-url"
            components.path = "/play"
            components.percentEncodedQuery = "url=\(encoded)"
            return components.url
        case .vlc:
            guard let encoded = raw.addingPercentEncoding(withAllowedCharacters: Self.rfc3986Unreserved) else { return nil }
            var components = URLComponents()
            components.scheme = "vlc-x-callback"
            components.host = "x-callback-url"
            components.path = "/stream"
            components.percentEncodedQuery = "url=\(encoded)"
            return components.url
        case .outplayer:
            return URL(string: "outplayer://" + raw)
        }
    }
}
