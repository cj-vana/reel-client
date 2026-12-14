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

/// Unified built-in Home shelf identifiers, including optional Seerr discovery and request shelves.
enum HomeShelfID: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case continueWatching
    case upNext
    case recentMovies
    case recentSeries
    case newEpisodes
    case seerrTrending
    case seerrRequests

    var id: String { rawValue }

    var isSeerrShelf: Bool {
        self == .seerrTrending || self == .seerrRequests
    }

    var legacyKind: HomeShelfKind? {
        switch self {
        case .continueWatching: .continueWatching
        case .upNext: .upNext
        case .recentMovies: .recentMovies
        case .recentSeries: .recentSeries
        case .newEpisodes: .newEpisodes
        case .seerrTrending, .seerrRequests: nil
        }
    }

    init(kind: HomeShelfKind) {
        switch kind {
        case .continueWatching: self = .continueWatching
        case .upNext: self = .upNext
        case .recentMovies: self = .recentMovies
        case .recentSeries: self = .recentSeries
        case .newEpisodes: self = .newEpisodes
        }
    }

    var title: String {
        switch self {
        case .continueWatching: HomeShelfKind.continueWatching.title
        case .upNext: HomeShelfKind.upNext.title
        case .recentMovies: HomeShelfKind.recentMovies.title
        case .recentSeries: HomeShelfKind.recentSeries.title
        case .newEpisodes: HomeShelfKind.newEpisodes.title
        case .seerrTrending: "Trending on Seerr"
        case .seerrRequests: "Active Requests & Downloads"
        }
    }

    var symbol: String {
        switch self {
        case .continueWatching: HomeShelfKind.continueWatching.symbol
        case .upNext: HomeShelfKind.upNext.symbol
        case .recentMovies: HomeShelfKind.recentMovies.symbol
        case .recentSeries: HomeShelfKind.recentSeries.symbol
        case .newEpisodes: HomeShelfKind.newEpisodes.symbol
        case .seerrTrending: "sparkle.magnifyingglass"
        case .seerrRequests: "arrow.down.circle"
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
    var fullShelfOrder: [HomeShelfID]? = nil
    var hiddenExtraShelves: Set<HomeShelfID> = []

    enum CodingKeys: String, CodingKey {
        case version, shelfOrder, hiddenShelves, pinnedShelves, fullShelfOrder, hiddenExtraShelves
    }

    init(
        version: Int = 1,
        shelfOrder: [HomeShelfKind] = HomeShelfKind.allCases,
        hiddenShelves: Set<HomeShelfKind> = [],
        pinnedShelves: [PinnedSmartShelf] = [],
        fullShelfOrder: [HomeShelfID]? = nil,
        hiddenExtraShelves: Set<HomeShelfID> = []
    ) {
        self.version = version
        self.shelfOrder = shelfOrder
        self.hiddenShelves = hiddenShelves
        self.pinnedShelves = pinnedShelves
        self.fullShelfOrder = fullShelfOrder
        self.hiddenExtraShelves = hiddenExtraShelves
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
        shelfOrder = try container.decodeIfPresent([HomeShelfKind].self, forKey: .shelfOrder) ?? HomeShelfKind.allCases
        hiddenShelves = try container.decodeIfPresent(Set<HomeShelfKind>.self, forKey: .hiddenShelves) ?? []
        pinnedShelves = try container.decodeIfPresent([PinnedSmartShelf].self, forKey: .pinnedShelves) ?? []
        fullShelfOrder = try container.decodeIfPresent([HomeShelfID].self, forKey: .fullShelfOrder)
        hiddenExtraShelves = try container.decodeIfPresent(Set<HomeShelfID>.self, forKey: .hiddenExtraShelves) ?? []
    }

    var visibleShelves: [HomeShelfKind] {
        normalized().shelfOrder.filter { !hiddenShelves.contains($0) }
    }

    var effectiveShelfOrder: [HomeShelfID] {
        let norm = normalized()
        if let full = norm.fullShelfOrder {
            return full
        }
        return norm.shelfOrder.map(HomeShelfID.init(kind:)) + [.seerrTrending, .seerrRequests]
    }

    func isHidden(_ shelf: HomeShelfID) -> Bool {
        if let legacy = shelf.legacyKind {
            return hiddenShelves.contains(legacy)
        }
        return hiddenExtraShelves.contains(shelf)
    }

    func visibleShelfIDs(seerrConnected: Bool) -> [HomeShelfID] {
        effectiveShelfOrder.filter { !isHidden($0) && (seerrConnected || !$0.isSeerrShelf) }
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

        if let rawFull = copy.fullShelfOrder {
            var seenIDs = Set<HomeShelfID>()
            var orderedIDs: [HomeShelfID] = []
            for id in rawFull where seenIDs.insert(id).inserted {
                orderedIDs.append(id)
            }
            for id in HomeShelfID.allCases where seenIDs.insert(id).inserted {
                orderedIDs.append(id)
            }
            copy.fullShelfOrder = orderedIDs
            copy.shelfOrder = orderedIDs.compactMap(\.legacyKind)
        } else {
            var seen = Set<HomeShelfKind>()
            var ordered: [HomeShelfKind] = []
            for shelf in copy.shelfOrder where seen.insert(shelf).inserted {
                ordered.append(shelf)
            }
            for shelf in HomeShelfKind.allCases where seen.insert(shelf).inserted {
                ordered.append(shelf)
            }
            copy.shelfOrder = ordered
        }

        copy.hiddenExtraShelves = copy.hiddenExtraShelves.filter(\.isSeerrShelf)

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
            config.fullShelfOrder = nil
            config.shelfOrder = order
        }
    }

    func moveShelves(from offsets: IndexSet, to destination: Int, for accountID: String) {
        mutate(for: accountID) { config in
            var order = config.normalized().shelfOrder
            moveElements(&order, from: offsets, to: destination)
            config.fullShelfOrder = nil
            config.shelfOrder = order
        }
    }

    func setShelfIDOrder(_ order: [HomeShelfID], for accountID: String) {
        mutate(for: accountID) { config in
            config.fullShelfOrder = order
        }
    }

    func moveShelfIDs(from offsets: IndexSet, to destination: Int, for accountID: String) {
        mutate(for: accountID) { config in
            var order = config.effectiveShelfOrder
            moveElements(&order, from: offsets, to: destination)
            config.fullShelfOrder = order
        }
    }

    func setShelfIDVisible(_ shelf: HomeShelfID, visible: Bool, for accountID: String) {
        if let legacy = shelf.legacyKind {
            setShelfVisible(legacy, visible: visible, for: accountID)
        } else {
            mutate(for: accountID) { config in
                if visible { config.hiddenExtraShelves.remove(shelf) }
                else { config.hiddenExtraShelves.insert(shelf) }
            }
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
            config.fullShelfOrder = nil
            config.hiddenExtraShelves = []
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
