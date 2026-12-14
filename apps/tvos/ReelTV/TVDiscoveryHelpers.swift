import Foundation

/// Random selection helpers for "Surprise me" (library) and "Random episode" (series).
enum TVRandomPicker {
    /// Picks a random item, avoiding repeating `lastID` when more than one choice exists.
    static func pick(from items: [MediaItem], excluding lastID: String? = nil) -> MediaItem? {
        guard !items.isEmpty else { return nil }
        if items.count == 1 { return items[0] }
        let candidates = lastID.map { id in items.filter { $0.id != id } } ?? items
        return (candidates.isEmpty ? items : candidates).randomElement()
    }

    /// Queries the server with `sortBy = "Random"` using the active `LibraryQuery` filters so Surprise me
    /// honors filters across the full library, falling back cleanly to the currently loaded items.
    static func pickFromLibrary(
        api: JellyfinAPI,
        query: LibraryQuery,
        loadedItems: [MediaItem],
        excluding lastID: String? = nil
    ) async -> MediaItem? {
        if query.isPlaylist {
            return pick(from: loadedItems, excluding: lastID)
        }
        var params = query.parameters(start: 0, limit: 6)
        params["sortBy"] = "Random"
        params.removeValue(forKey: "sortOrder")
        if let page = try? await api.page(query.path, query: params),
           let chosen = pick(from: page.Items, excluding: lastID) {
            return chosen
        }
        return pick(from: loadedItems, excluding: lastID)
    }

    /// Picks a random episode across the entire series (falling back to currently loaded episodes).
    static func pickRandomEpisode(
        api: JellyfinAPI,
        seriesID: String,
        loadedEpisodes: [MediaItem],
        excluding lastID: String? = nil
    ) async -> MediaItem? {
        let query: [String: String] = [
            "sortBy": "Random",
            "limit": "6",
            "isMissing": "false"
        ]
        if let page = try? await api.page("Shows/\(seriesID)/Episodes", query: query),
           let chosen = pick(from: page.Items.filter { $0.Type == "Episode" }, excluding: lastID) {
            return chosen
        }
        return pick(from: loadedEpisodes, excluding: lastID)
    }
}
