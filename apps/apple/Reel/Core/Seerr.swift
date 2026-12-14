import Foundation
import Observation
import Security

enum SeerrMediaKind: String, Codable, CaseIterable, Sendable {
    case movie, tv
    var label: String { self == .movie ? "Movie" : "Series" }
}

struct SeerrUser: Codable, Hashable, Sendable {
    let id: Int
    var username: String?
    var jellyfinUsername: String?
    var displayName: String?
    var email: String?
    var avatar: String?
    var permissions: Int?
    var name: String { displayName ?? username ?? jellyfinUsername ?? email ?? "Seerr account" }
    func has(_ permission: Int) -> Bool { ((permissions ?? 0) & 2) != 0 || ((permissions ?? 0) & permission) != 0 }
    var isAdmin: Bool { has(2) }
    var canManageRequests: Bool { has(16) }
    var canAutoApprove: Bool { has(128) }
    var canCreateIssues: Bool { has(1_048_576) || has(4_194_304) }
    var canManageIssues: Bool { has(4_194_304) }
    var canViewIssues: Bool { has(4_194_304) || has(8_388_608) || has(1_048_576) }
    var canRequestAdvanced: Bool { has(2_097_152) }
    func canRequest(_ kind: SeerrMediaKind, is4k: Bool = false) -> Bool {
        if is4k { return has(1024) || has(kind == .movie ? 2048 : 4096) }
        return has(32) || has(kind == .movie ? 262144 : 524288)
    }
    func canCancel(_ request: SeerrRequest) -> Bool {
        request.status == 1 && (request.requestedBy?.id == id || has(16))
    }
    func canApproveOrDecline(_ request: SeerrRequest) -> Bool {
        request.status == 1 && canManageRequests
    }
    func canRetry(_ request: SeerrRequest) -> Bool {
        request.status == 4 && canManageRequests
    }
}

struct SeerrSeason: Codable, Hashable, Identifiable, Sendable {
    let seasonNumber: Int
    var name: String?
    var overview: String?
    var airDate: String?
    var posterPath: String?
    var episodeCount: Int?
    var status: Int?
    var status4k: Int?
    var id: Int { seasonNumber }
    var label: String { name ?? (seasonNumber == 0 ? "Specials" : "Season \(seasonNumber)") }
    var year: String { String((airDate ?? "").prefix(4)) }
}

struct SeerrDownloadEpisode: Codable, Hashable, Sendable {
    var seasonNumber: Int?
    var episodeNumber: Int?
    var title: String?
}

struct SeerrDownloadStatus: Codable, Hashable, Identifiable, Sendable {
    var externalId: Int?
    var title: String?
    var status: String?
    var trackedDownloadStatus: String?
    var size: Double?
    var sizeLeft: Double?
    var estimatedCompletionTime: String?
    var timeLeft: String?
    var episode: SeerrDownloadEpisode?

    var id: String {
        if let externalId { return "dl-\(externalId)" }
        return "\(title ?? "download")|\(status ?? "")|\(Int(sizeLeft ?? 0))"
    }

    var progress: Double? {
        guard let size, size > 0, let sizeLeft, sizeLeft >= 0 else { return nil }
        return min(1, max(0, (size - sizeLeft) / size))
    }

    var formattedRemaining: String? {
        guard let sizeLeft, sizeLeft > 0 else { return nil }
        return ByteCountFormatter.string(fromByteCount: Int64(sizeLeft), countStyle: .file) + " left"
    }

    var formattedETA: String? {
        if let timeLeft, !timeLeft.isEmpty, timeLeft != "00:00:00" {
            let parts = timeLeft.split(separator: ":").compactMap { Int($0) }
            if parts.count == 3 {
                let hours = parts[0], minutes = parts[1]
                if hours > 0 { return "\(hours)h \(minutes)m left" }
                if minutes > 0 { return "\(minutes)m left" }
                return "<1m left"
            }
        }
        guard let raw = estimatedCompletionTime,
              let date = (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(raw))
                ?? (try? Date.ISO8601FormatStyle().parse(raw)) else { return nil }
        let seconds = Int(date.timeIntervalSinceNow)
        guard seconds > 0 else { return "Finishing…" }
        let minutes = max(1, seconds / 60)
        if minutes < 60 { return "\(minutes)m left" }
        let hours = minutes / 60
        let rem = minutes % 60
        return rem > 0 ? "\(hours)h \(rem)m left" : "\(hours)h left"
    }

    var summaryText: String {
        var parts: [String] = []
        if let progress { parts.append("\(Int((progress * 100).rounded()))%") }
        if let remaining = formattedRemaining { parts.append(remaining) }
        if let eta = formattedETA { parts.append(eta) }
        if parts.isEmpty, let status, !status.isEmpty {
            return status.capitalized
        }
        return parts.joined(separator: " · ")
    }
}

struct SeerrMediaInfo: Codable, Hashable, Sendable {
    var id: Int?
    var tmdbId: Int?
    var tvdbId: Int?
    var imdbId: String?
    var mediaType: SeerrMediaKind?
    var status: Int?
    var status4k: Int?
    var jellyfinMediaId: String?
    var jellyfinMediaId4k: String?
    var requests: [SeerrRequest]?
    var seasons: [SeerrSeason]?
    var downloadStatus: [SeerrDownloadStatus]?
    var downloadStatus4k: [SeerrDownloadStatus]?
    var issues: [SeerrIssue]?

    func status(is4k: Bool) -> Int { (is4k ? status4k : status) ?? 1 }

    var preferredJellyfinID: String? {
        for candidate in [jellyfinMediaId, jellyfinMediaId4k] {
            guard let candidate else { continue }
            let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, trimmed.utf8.count <= 256,
               trimmed.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95 }) {
                return trimmed
            }
        }
        return nil
    }

    var activeDownloads: [SeerrDownloadStatus] {
        (downloadStatus ?? []) + (downloadStatus4k ?? [])
    }

    static func label(_ status: Int) -> String {
        switch status {
        case 2: "Requested"
        case 3: "Processing"
        case 4: "Partly available"
        case 5: "Available"
        case 6: "Unavailable"
        case 7: "Removed"
        default: "Not in your library"
        }
    }

    static func badgeLabel(_ status: Int) -> String? {
        switch status {
        case 2: "Pending"
        case 3: "Processing"
        case 4: "Partial"
        case 5: "Available"
        default: nil
        }
    }
}

struct SeerrRequest: Codable, Hashable, Identifiable, Sendable {
    let id: Int
    let status: Int
    var type: SeerrMediaKind?
    var is4k: Bool?
    var media: SeerrMediaInfo?
    var requestedBy: SeerrUser?
    var modifiedBy: SeerrUser?
    var seasons: [SeerrSeason]?
    var createdAt: String?
    var updatedAt: String?
    var serverId: Int?
    var profileId: Int?
    var rootFolder: String?
    var kind: SeerrMediaKind? { type ?? media?.mediaType }
    var statusLabel: String {
        switch status {
        case 1: "Awaiting approval"
        case 2: media?.status(is4k: is4k == true) == 5 ? "Available" : "Approved"
        case 3: "Declined"
        case 4: "Failed"
        case 5: "Completed"
        default: "Unknown status"
        }
    }
}

struct SeerrGenre: Codable, Hashable, Identifiable, Sendable {
    let id: Int
    let name: String
}

struct SeerrGenreSliderItem: Codable, Hashable, Identifiable, Sendable {
    let id: Int
    let name: String
    var backdrops: [String]?
    var backdropPath: String? { backdrops?.first }
}

struct SeerrNamedEntity: Codable, Hashable, Identifiable, Sendable {
    let id: Int
    let name: String
    var logoPath: String?
}

struct SeerrCastMember: Codable, Hashable, Identifiable, Sendable {
    let id: Int
    let name: String
    var character: String?
    var profilePath: String?
    var order: Int?
}

struct SeerrCrewMember: Codable, Hashable, Identifiable, Sendable {
    let id: Int
    let name: String
    var job: String?
    var department: String?
    var profilePath: String?
    var uniqueKey: String { "\(id)-\(job ?? department ?? "")" }
}

struct SeerrCredits: Codable, Hashable, Sendable {
    var cast: [SeerrCastMember]?
    var crew: [SeerrCrewMember]?
}

struct SeerrCollectionRef: Codable, Hashable, Identifiable, Sendable {
    let id: Int
    let name: String
    var posterPath: String?
    var backdropPath: String?
}

struct SeerrCollectionDetail: Codable, Hashable, Identifiable, Sendable {
    let id: Int
    let name: String
    var overview: String?
    var posterPath: String?
    var backdropPath: String?
    var parts: [SeerrTitle]?
}

struct SeerrRelatedVideo: Codable, Hashable, Identifiable, Sendable {
    var url: String?
    var key: String?
    var name: String?
    var type: String?
    var site: String?

    var id: String { key ?? url ?? name ?? "video" }

    var validatedYouTubeKey: String? {
        let candidate: String?
        if let key, !key.isEmpty {
            candidate = key
        } else if let url, let components = URLComponents(string: url) {
            if components.host?.lowercased().contains("youtu.be") == true {
                candidate = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            } else {
                candidate = components.queryItems?.first(where: { $0.name == "v" })?.value
            }
        } else {
            candidate = nil
        }
        guard let candidate, (6...24).contains(candidate.utf8.count),
              candidate.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95 }) else {
            return nil
        }
        return candidate
    }

    var watchURL: URL? {
        guard let ytKey = validatedYouTubeKey else { return nil }
        return URL(string: "https://www.youtube.com/watch?v=\(ytKey)")
    }

    var embedURL: URL? {
        guard let ytKey = validatedYouTubeKey else { return nil }
        return URL(string: "https://www.youtube-nocookie.com/embed/\(ytKey)?autoplay=1&playsinline=1&rel=0")
    }

    var thumbnailURL: URL? {
        guard let ytKey = validatedYouTubeKey else { return nil }
        return URL(string: "https://img.youtube.com/vi/\(ytKey)/hqdefault.jpg")
    }
}

struct SeerrContentRatings: Codable, Hashable, Sendable {
    struct Entry: Codable, Hashable, Sendable {
        var iso_3166_1: String?
        var rating: String?
    }
    var results: [Entry]?
}

struct SeerrReleases: Codable, Hashable, Sendable {
    struct ReleaseDate: Codable, Hashable, Sendable {
        var certification: String?
    }
    struct Entry: Codable, Hashable, Sendable {
        var iso_3166_1: String?
        var release_dates: [ReleaseDate]?
    }
    var results: [Entry]?
}

struct SeerrTitle: Codable, Hashable, Identifiable, Sendable {
    let id: Int
    var mediaType: String?
    var title: String?
    var name: String?
    var tagline: String?
    var overview: String?
    var status: String?
    var posterPath: String?
    var backdropPath: String?
    var releaseDate: String?
    var firstAirDate: String?
    var voteAverage: Double?
    var runtime: Int?
    var episodeRunTime: [Int]?
    var numberOfSeasons: Int?
    var numberOfEpisodes: Int?
    var genres: [SeerrGenre]?
    var seasons: [SeerrSeason]?
    var credits: SeerrCredits?
    var collection: SeerrCollectionRef?
    var relatedVideos: [SeerrRelatedVideo]?
    var networks: [SeerrNamedEntity]?
    var productionCompanies: [SeerrNamedEntity]?
    var contentRatings: SeerrContentRatings?
    var releases: SeerrReleases?
    var mediaInfo: SeerrMediaInfo?
    var character: String?
    var job: String?

    var kind: SeerrMediaKind? { mediaType.flatMap(SeerrMediaKind.init(rawValue:)) }
    var displayTitle: String { title ?? name ?? "Untitled" }
    var year: String { String((releaseDate ?? firstAirDate ?? "").prefix(4)) }
    var listingID: String { (mediaType ?? "unknown") + "-" + String(id) }

    var runtimeText: String? {
        let minutes = runtime ?? episodeRunTime?.first
        guard let minutes, minutes > 0 else { return nil }
        if minutes < 60 { return "\(minutes)m" }
        let hours = minutes / 60, rem = minutes % 60
        return rem == 0 ? "\(hours)h" : "\(hours)h \(rem)m"
    }

    var certification: String? {
        if let tvEntries = contentRatings?.results {
            if let us = tvEntries.first(where: { $0.iso_3166_1 == "US" && !($0.rating ?? "").isEmpty })?.rating { return us }
            if let any = tvEntries.first(where: { !($0.rating ?? "").isEmpty })?.rating { return any }
        }
        if let movieEntries = releases?.results {
            if let us = movieEntries.first(where: { $0.iso_3166_1 == "US" })?.release_dates?.first(where: { !($0.certification ?? "").isEmpty })?.certification {
                return us
            }
            for entry in movieEntries {
                if let cert = entry.release_dates?.first(where: { !($0.certification ?? "").isEmpty })?.certification {
                    return cert
                }
            }
        }
        return nil
    }

    var officialTrailers: [SeerrRelatedVideo] {
        let valid = (relatedVideos ?? []).filter { $0.validatedYouTubeKey != nil }
        return valid.sorted { lhs, rhs in
            let lScore = lhs.type?.lowercased() == "trailer" ? 0 : (lhs.type?.lowercased() == "teaser" ? 1 : 2)
            let rScore = rhs.type?.lowercased() == "trailer" ? 0 : (rhs.type?.lowercased() == "teaser" ? 1 : 2)
            return lScore < rScore
        }
    }

    var releaseDateObject: Date? {
        guard let raw = releaseDate ?? firstAirDate, raw.count >= 10 else { return nil }
        let parts = raw.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    func releaseCountdown(from reference: Date = Date()) -> String? {
        guard let date = releaseDateObject else { return nil }
        let calendar = Calendar(identifier: .gregorian)
        let start = calendar.startOfDay(for: reference)
        let target = calendar.startOfDay(for: date)
        guard let days = calendar.dateComponents([.day], from: start, to: target).day, days > 0 else { return nil }
        if days == 1 { return "Tomorrow" }
        if days <= 45 { return "In \(days) days" }
        return date.formatted(.dateTime.month(.abbreviated).year())
    }

    func unavailableSeasons(is4k: Bool) -> Set<Int> {
        var numbers = Set((mediaInfo?.seasons ?? []).filter { (2...5).contains((is4k ? $0.status4k : $0.status) ?? 1) }.map(\.seasonNumber))
        for request in mediaInfo?.requests ?? [] where (request.is4k ?? false) == is4k && [1, 2, 4].contains(request.status) {
            numbers.formUnion((request.seasons ?? []).map(\.seasonNumber))
        }
        return numbers
    }

    static func posterURL(_ path: String?, backdrop: Bool = false) -> URL? {
        guard let path, path.hasPrefix("/"), !path.hasPrefix("//"),
              !path.contains("?"), !path.contains("#"), !path.contains("..") else { return nil }
        return URL(string: "https://image.tmdb.org/t/p/" + (backdrop ? "w1280" : "w500") + path)
    }
}

struct SeerrRottenTomatoesRating: Codable, Hashable, Sendable {
    var title: String?
    var year: Int?
    var criticsRating: String?
    var criticsScore: Int?
    var audienceRating: String?
    var audienceScore: Int?
    var url: String?
}

struct SeerrIMDbRating: Codable, Hashable, Sendable {
    var title: String?
    var url: String?
    var criticsScore: Double?
}

struct SeerrCombinedRatings: Codable, Hashable, Sendable {
    var rt: SeerrRottenTomatoesRating?
    var imdb: SeerrIMDbRating?

    var hasAnyRating: Bool {
        (rt?.criticsScore ?? 0) > 0 || (rt?.audienceScore ?? 0) > 0 || (imdb?.criticsScore ?? 0) > 0
    }
}

struct SeerrPersonDetail: Codable, Hashable, Identifiable, Sendable {
    let id: Int
    let name: String
    var biography: String?
    var birthday: String?
    var deathday: String?
    var placeOfBirth: String?
    var profilePath: String?
    var knownForDepartment: String?
}

struct SeerrPersonCredits: Codable, Hashable, Sendable {
    var cast: [SeerrTitle]?
    var crew: [SeerrTitle]?
}

enum SeerrIssueType: Int, Codable, CaseIterable, Identifiable, Sendable {
    case video = 1
    case audio = 2
    case subtitle = 3
    case other = 4

    var id: Int { rawValue }
    var label: String {
        switch self {
        case .video: "Video"
        case .audio: "Audio"
        case .subtitle: "Subtitles"
        case .other: "Other"
        }
    }
    var symbol: String {
        switch self {
        case .video: "film"
        case .audio: "speaker.wave.2"
        case .subtitle: "captions.bubble"
        case .other: "exclamationmark.bubble"
        }
    }
    var prompt: String {
        switch self {
        case .video: "Describe the video issue (stuttering, wrong file, low quality…)"
        case .audio: "Describe the audio issue (out of sync, missing language, no sound…)"
        case .subtitle: "Describe the subtitle issue (missing, wrong timing, wrong language…)"
        case .other: "Describe the problem with this title…"
        }
    }
}

struct SeerrIssueComment: Codable, Hashable, Identifiable, Sendable {
    let id: Int
    let message: String
    var user: SeerrUser?
    var createdAt: String?
}

struct SeerrIssue: Codable, Hashable, Identifiable, Sendable {
    let id: Int
    let issueType: Int
    let status: Int
    var problemSeason: Int?
    var problemEpisode: Int?
    var createdAt: String?
    var updatedAt: String?
    var createdBy: SeerrUser?
    var modifiedBy: SeerrUser?
    var media: SeerrMediaInfo?
    var comments: [SeerrIssueComment]?

    var type: SeerrIssueType { SeerrIssueType(rawValue: issueType) ?? .other }
    var isOpen: Bool { status == 1 }
    var statusLabel: String { isOpen ? "Open" : "Resolved" }
    var scopeLabel: String? {
        if let season = problemSeason, season > 0 {
            if let episode = problemEpisode, episode > 0 { return "S\(season) E\(episode)" }
            return "Season \(season)"
        }
        return nil
    }
}

struct SeerrIssueResults: Decodable, Sendable {
    struct PageInfo: Decodable, Sendable { let results: Int; let pages: Int? }
    let pageInfo: PageInfo
    let results: [SeerrIssue]
}

struct SeerrRequestCount: Decodable, Sendable {
    var total: Int?
    var movie: Int?
    var tv: Int?
    var pending: Int?
    var approved: Int?
    var declined: Int?
    var processing: Int?
    var available: Int?
}

struct SeerrServiceServer: Codable, Hashable, Identifiable, Sendable {
    let id: Int
    let name: String
    var is4k: Bool?
    var isDefault: Bool?
    var activeProfileId: Int?
    var activeDirectory: String?
}

struct SeerrQualityProfile: Codable, Hashable, Identifiable, Sendable {
    let id: Int
    let name: String
}

struct SeerrRootFolder: Codable, Hashable, Identifiable, Sendable {
    var id: Int?
    let path: String
    var freeSpace: Int64?
    var stableID: String { path }
}

struct SeerrServiceTag: Codable, Hashable, Identifiable, Sendable {
    let id: Int
    let label: String
}

struct SeerrServiceDetail: Codable, Hashable, Sendable {
    var server: SeerrServiceServer?
    var profiles: [SeerrQualityProfile]?
    var rootFolders: [SeerrRootFolder]?
    var tags: [SeerrServiceTag]?
}

struct SeerrRequestOptions: Hashable, Sendable {
    var serverId: Int?
    var profileId: Int?
    var rootFolder: String?
    var tags: [Int]?

    var isEmpty: Bool {
        serverId == nil && profileId == nil && (rootFolder?.isEmpty ?? true) && (tags?.isEmpty ?? true)
    }
}

enum SeerrDiscoverSort: String, CaseIterable, Identifiable, Sendable {
    case popularityDesc = "popularity.desc"
    case ratingDesc = "vote_average.desc"
    case releaseDateDesc = "primary_release_date.desc"
    case firstAirDateDesc = "first_air_date.desc"

    var id: String { rawValue }
    var label: String {
        switch self {
        case .popularityDesc: "Most popular"
        case .ratingDesc: "Highest rated"
        case .releaseDateDesc, .firstAirDateDesc: "Newest releases"
        }
    }

    static func choices(for kind: SeerrMediaKind) -> [SeerrDiscoverSort] {
        [.popularityDesc, .ratingDesc, kind == .movie ? .releaseDateDesc : .firstAirDateDesc]
    }
}

struct SeerrDiscoverFilter: Equatable, Hashable, Sendable {
    var genreID: Int?
    var minRating: Double?
    var yearFrom: Int?
    var sortBy: SeerrDiscoverSort = .popularityDesc
    var hideAvailable = false

    var isActive: Bool {
        genreID != nil || minRating != nil || yearFrom != nil || sortBy != .popularityDesc || hideAvailable
    }

    func queryItems(kind: SeerrMediaKind, page: Int) -> [String: String] {
        var query: [String: String] = ["page": String(max(1, page))]
        if let genreID { query["genre"] = String(genreID) }
        if let minRating, minRating > 0 { query["voteAverageGte"] = String(format: "%.1f", minRating) }
        if let yearFrom, yearFrom >= 1900 {
            let key = kind == .movie ? "primaryReleaseDateGte" : "firstAirDateGte"
            query[key] = "\(yearFrom)-01-01"
        }
        if sortBy != .popularityDesc {
            let mapped: SeerrDiscoverSort
            if kind == .tv && sortBy == .releaseDateDesc { mapped = .firstAirDateDesc }
            else if kind == .movie && sortBy == .firstAirDateDesc { mapped = .releaseDateDesc }
            else { mapped = sortBy }
            query["sortBy"] = mapped.rawValue
        }
        return query
    }
}

struct SeerrCuratedHub: Identifiable, Hashable, Sendable {
    let id: Int
    let name: String
    let kind: SeerrMediaKind
    let symbol: String

    var uniqueID: String { "\(kind.rawValue)-\(id)" }

    static let networks: [SeerrCuratedHub] = [
        .init(id: 2552, name: "Apple TV+", kind: .tv, symbol: "appletv"),
        .init(id: 49, name: "HBO", kind: .tv, symbol: "sparkles.tv"),
        .init(id: 213, name: "Netflix", kind: .tv, symbol: "play.tv"),
        .init(id: 88, name: "FX", kind: .tv, symbol: "tv"),
        .init(id: 2739, name: "Disney+", kind: .tv, symbol: "wand.and.stars"),
        .init(id: 453, name: "Hulu", kind: .tv, symbol: "rectangle.on.rectangle"),
        .init(id: 1024, name: "Prime Video", kind: .tv, symbol: "play.square"),
        .init(id: 174, name: "AMC", kind: .tv, symbol: "film")
    ]

    static let studios: [SeerrCuratedHub] = [
        .init(id: 41077, name: "A24", kind: .movie, symbol: "camera.aperture"),
        .init(id: 3, name: "Pixar", kind: .movie, symbol: "sun.max"),
        .init(id: 420, name: "Marvel", kind: .movie, symbol: "bolt.shield"),
        .init(id: 10342, name: "Studio Ghibli", kind: .movie, symbol: "wind"),
        .init(id: 174, name: "Warner Bros.", kind: .movie, symbol: "film.stack"),
        .init(id: 33, name: "Universal", kind: .movie, symbol: "globe"),
        .init(id: 4, name: "Paramount", kind: .movie, symbol: "mountain.2"),
        .init(id: 5, name: "Columbia", kind: .movie, symbol: "sparkles")
    ]
}

struct SeerrResults: Decodable, Sendable {
    let page: Int
    let totalPages: Int
    let totalResults: Int?
    let results: [SeerrTitle]
}
struct SeerrRequestResults: Decodable, Sendable {
    struct PageInfo: Decodable, Sendable { let results: Int; let pages: Int? }
    let pageInfo: PageInfo
    let results: [SeerrRequest]
}
struct SeerrQuota: Decodable, Sendable {
    struct Limit: Decodable, Sendable {
        var limit: Int?
        var remaining: Int?
        var restricted: Bool?
    }
    let movie: Limit
    let tv: Limit
    func remaining(for kind: SeerrMediaKind) -> Limit { kind == .movie ? movie : tv }
}

struct SeerrConnection: Codable, Equatable, Sendable {
    let server: URL
    let apiKey: String?
    let sessionCookie: String?
    let user: SeerrUser
}

enum SeerrError: LocalizedError, Equatable {
    case signIn, permission, duplicate, noSeasons, invalidResponse, unavailable, previewProtected, invalidSelection, storage
    var errorDescription: String? {
        switch self {
        case .signIn: "Seerr didn’t accept this sign-in, or its session expired. Connect again."
        case .permission: "Seerr denied this action. Check your account permissions, request quota and any blocked titles."
        case .duplicate: "This title or these seasons already have a request. Refresh to see its status."
        case .noSeasons: "These seasons are already available or requested. Refresh and choose other seasons."
        case .invalidResponse: "Seerr returned a response Reel couldn’t read. Check the server address and version."
        case .unavailable: "Seerr couldn’t confirm the action. Check your connection and refresh the status before trying again."
        case .previewProtected: "Simulator preview can browse Seerr using an API key. Sign-in and request changes are disabled for real servers."
        case .invalidSelection: "Choose a movie or at least one available season to request."
        case .storage: "Reel couldn’t save this Seerr connection securely. Unlock the device and try again."
        }
    }
}

enum SeerrSecureStore {
    private static func query(_ accountID: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: ReelIdentity.service("seerr"), kSecAttrAccount as String: accountID]
    }
    static func read(accountID: String) throws -> SeerrConnection? {
        var query = query(accountID)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data,
              let connection = try? JSONDecoder().decode(SeerrConnection.self, from: data) else { throw SeerrError.storage }
        return connection
    }
    static func save(_ connection: SeerrConnection, accountID: String) throws {
        let data = try JSONEncoder().encode(connection)
        let attributes: [String: Any] = [kSecValueData as String: data, kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        let result = SecItemUpdate(query(accountID) as CFDictionary, attributes as CFDictionary)
        if result == errSecItemNotFound {
            guard SecItemAdd(query(accountID).merging(attributes) { _, value in value } as CFDictionary, nil) == errSecSuccess else { throw SeerrError.storage }
        } else if result != errSecSuccess { throw SeerrError.storage }
    }
    static func remove(accountID: String) throws {
        let result = SecItemDelete(query(accountID) as CFDictionary)
        guard result == errSecSuccess || result == errSecItemNotFound else { throw SeerrError.storage }
    }
}

struct SeerrAPI: Sendable {
    let server: URL
    let apiKey: String?
    let sessionCookie: String?
    static let transport: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration, delegate: SameOriginRedirects(), delegateQueue: nil)
    }()
    init(server: URL, apiKey: String? = nil, sessionCookie: String? = nil) {
        self.server = server; self.apiKey = apiKey; self.sessionCookie = sessionCookie
    }
    init(connection: SeerrConnection) { self.init(server: connection.server, apiKey: connection.apiKey, sessionCookie: connection.sessionCookie) }
    var isSimulatorPreview: Bool { JellyfinAPI.previewProtected(server: server) }
    func request(_ path: String, query: [String: String] = [:], method: String = "GET", body: Data? = nil) -> URLRequest {
        var components = URLComponents(url: server, resolvingAgainstBaseURL: false)!
        components.path += "/api/v1/" + path
        components.queryItems = query.isEmpty ? nil : query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        var request = URLRequest(url: components.url!)
        request.timeoutInterval = 20
        request.httpMethod = method
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        if let apiKey { request.setValue(apiKey, forHTTPHeaderField: "X-Api-Key") }
        if let sessionCookie { request.setValue(sessionCookie, forHTTPHeaderField: "Cookie") }
        return request
    }
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        guard let url = request.url, JellyfinAPI.sameOrigin(url, server) else { throw SeerrError.invalidResponse }
        if isSimulatorPreview && !["GET", "HEAD"].contains(request.httpMethod ?? "GET") { throw SeerrError.previewProtected }
        do {
            let (data, response) = try await Self.transport.data(for: request, delegate: SameOriginRedirects(server: server))
            guard let response = response as? HTTPURLResponse,
                  response.url.map({ JellyfinAPI.sameOrigin($0, server) }) == true else { throw SeerrError.invalidResponse }
            switch response.statusCode {
            case 200, 201, 204: return (data, response)
            case 202: throw SeerrError.noSeasons
            case 401: throw SeerrError.signIn
            case 403: throw url.path.contains("/auth/") ? SeerrError.signIn : SeerrError.permission
            case 409: throw SeerrError.duplicate
            default: throw SeerrError.unavailable
            }
        } catch is CancellationError { throw CancellationError() }
        catch let error as URLError where error.code == .cancelled { throw CancellationError() }
        catch let error as SeerrError { throw error }
        catch { throw SeerrError.unavailable }
    }
    func decode<T: Decodable & Sendable>(_ request: URLRequest) async throws -> T {
        let (data, _) = try await send(request)
        guard let value = try? JSONDecoder().decode(T.self, from: data) else { throw SeerrError.invalidResponse }
        return value
    }

    // MARK: - Auth & Discovery

    func currentUser() async throws -> SeerrUser { try await decode(request("auth/me")) }
    func browse(query: String = "", page: Int = 1) async throws -> SeerrResults {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return try await decode(request(query.isEmpty ? "discover/trending" : "search", query: query.isEmpty ? ["page": String(max(1, page))] : ["query": query, "page": String(max(1, page))]))
    }

    func discoverMovies(page: Int = 1, filter: SeerrDiscoverFilter = .init()) async throws -> SeerrResults {
        let raw: SeerrResults = try await decode(request("discover/movies", query: filter.queryItems(kind: .movie, page: page)))
        return SeerrResults(page: raw.page, totalPages: raw.totalPages, totalResults: raw.totalResults, results: raw.results.map { withKind($0, .movie) })
    }

    func discoverUpcomingMovies(page: Int = 1) async throws -> SeerrResults {
        let raw: SeerrResults = try await decode(request("discover/movies/upcoming", query: ["page": String(max(1, page))]))
        return SeerrResults(page: raw.page, totalPages: raw.totalPages, totalResults: raw.totalResults, results: raw.results.map { withKind($0, .movie) })
    }

    func discoverTV(page: Int = 1, filter: SeerrDiscoverFilter = .init()) async throws -> SeerrResults {
        let raw: SeerrResults = try await decode(request("discover/tv", query: filter.queryItems(kind: .tv, page: page)))
        return SeerrResults(page: raw.page, totalPages: raw.totalPages, totalResults: raw.totalResults, results: raw.results.map { withKind($0, .tv) })
    }

    func discoverUpcomingTV(page: Int = 1) async throws -> SeerrResults {
        let raw: SeerrResults = try await decode(request("discover/tv/upcoming", query: ["page": String(max(1, page))]))
        return SeerrResults(page: raw.page, totalPages: raw.totalPages, totalResults: raw.totalResults, results: raw.results.map { withKind($0, .tv) })
    }

    func discoverWatchlist(page: Int = 1) async throws -> SeerrResults {
        try await decode(request("discover/watchlist", query: ["page": String(max(1, page))]))
    }

    func genreSliders(kind: SeerrMediaKind) async throws -> [SeerrGenreSliderItem] {
        try await decode(request("discover/genreslider/\(kind.rawValue)"))
    }

    func discoverByGenre(kind: SeerrMediaKind, genreID: Int, page: Int = 1) async throws -> SeerrResults {
        let path = kind == .movie ? "discover/movies/genre/\(genreID)" : "discover/tv/genre/\(genreID)"
        let raw: SeerrResults = try await decode(request(path, query: ["page": String(max(1, page))]))
        return SeerrResults(page: raw.page, totalPages: raw.totalPages, totalResults: raw.totalResults, results: raw.results.map { withKind($0, kind) })
    }

    func discoverByStudio(studioID: Int, page: Int = 1) async throws -> SeerrResults {
        let raw: SeerrResults = try await decode(request("discover/movies/studio/\(studioID)", query: ["page": String(max(1, page))]))
        return SeerrResults(page: raw.page, totalPages: raw.totalPages, totalResults: raw.totalResults, results: raw.results.map { withKind($0, .movie) })
    }

    func discoverByNetwork(networkID: Int, page: Int = 1) async throws -> SeerrResults {
        let raw: SeerrResults = try await decode(request("discover/tv/network/\(networkID)", query: ["page": String(max(1, page))]))
        return SeerrResults(page: raw.page, totalPages: raw.totalPages, totalResults: raw.totalResults, results: raw.results.map { withKind($0, .tv) })
    }

    // MARK: - Rich Metadata, Ratings, Recommendations, Collections & People

    func detail(id: Int, kind: SeerrMediaKind) async throws -> SeerrTitle {
        var title: SeerrTitle = try await decode(request("\(kind.rawValue)/\(id)"))
        title.mediaType = kind.rawValue
        return title
    }

    func ratings(id: Int, kind: SeerrMediaKind) async throws -> SeerrCombinedRatings {
        if kind == .movie {
            return try await decode(request("movie/\(id)/ratingscombined"))
        }
        let rt: SeerrRottenTomatoesRating = try await decode(request("tv/\(id)/ratings"))
        return SeerrCombinedRatings(rt: rt, imdb: nil)
    }

    func recommendations(id: Int, kind: SeerrMediaKind, page: Int = 1) async throws -> SeerrResults {
        let raw: SeerrResults = try await decode(request("\(kind.rawValue)/\(id)/recommendations", query: ["page": String(max(1, page))]))
        return SeerrResults(page: raw.page, totalPages: raw.totalPages, totalResults: raw.totalResults, results: raw.results.map { withKind($0, kind) })
    }

    func similar(id: Int, kind: SeerrMediaKind, page: Int = 1) async throws -> SeerrResults {
        let raw: SeerrResults = try await decode(request("\(kind.rawValue)/\(id)/similar", query: ["page": String(max(1, page))]))
        return SeerrResults(page: raw.page, totalPages: raw.totalPages, totalResults: raw.totalResults, results: raw.results.map { withKind($0, kind) })
    }

    func collection(id: Int) async throws -> SeerrCollectionDetail {
        var detail: SeerrCollectionDetail = try await decode(request("collection/\(id)"))
        detail.parts = detail.parts?.map { withKind($0, .movie) }
        return detail
    }

    func person(id: Int) async throws -> SeerrPersonDetail {
        try await decode(request("person/\(id)"))
    }

    func personCredits(id: Int) async throws -> SeerrPersonCredits {
        try await decode(request("person/\(id)/combined_credits"))
    }

    // MARK: - Requests, Admin Queue & Services

    func myRequests(userID: Int, skip: Int = 0) async throws -> SeerrRequestResults {
        try await decode(request("user/\(userID)/requests", query: ["take": "20", "skip": String(max(0, skip))]))
    }

    func allRequests(filter: String = "all", skip: Int = 0, take: Int = 20) async throws -> SeerrRequestResults {
        try await decode(request("request", query: [
            "filter": filter,
            "sort": "added",
            "take": String(max(1, min(50, take))),
            "skip": String(max(0, skip))
        ]))
    }

    func requestCount() async throws -> SeerrRequestCount {
        try await decode(request("request/count"))
    }

    func quota(userID: Int) async throws -> SeerrQuota { try await decode(request("user/\(userID)/quota")) }

    func create(title: SeerrTitle, kind: SeerrMediaKind, seasons: Set<Int>, is4k: Bool, user: SeerrUser, options: SeerrRequestOptions? = nil) async throws -> SeerrRequest {
        guard user.canRequest(kind, is4k: is4k) else { throw SeerrError.permission }
        guard title.id > 0, kind == .movie || (!seasons.isEmpty && seasons.allSatisfy({ $0 >= 0 })) else { throw SeerrError.invalidSelection }
        var body: [String: Any] = ["mediaType": kind.rawValue, "mediaId": title.id, "is4k": is4k]
        if kind == .tv { body["seasons"] = seasons.sorted() }
        if let options, user.canRequestAdvanced {
            if let serverId = options.serverId { body["serverId"] = serverId }
            if let profileId = options.profileId { body["profileId"] = profileId }
            if let rootFolder = options.rootFolder, !rootFolder.isEmpty { body["rootFolder"] = rootFolder }
            if let tags = options.tags, !tags.isEmpty { body["tags"] = tags }
        }
        return try await decode(request("request", method: "POST", body: JSONSerialization.data(withJSONObject: body)))
    }

    func cancel(_ request: SeerrRequest, user: SeerrUser) async throws {
        guard user.canCancel(request) else { throw SeerrError.permission }
        _ = try await send(self.request("request/\(request.id)", method: "DELETE"))
    }

    func approve(_ request: SeerrRequest, user: SeerrUser) async throws -> SeerrRequest {
        guard user.canApproveOrDecline(request) else { throw SeerrError.permission }
        return try await decode(self.request("request/\(request.id)/approve", method: "POST"))
    }

    func decline(_ request: SeerrRequest, user: SeerrUser) async throws -> SeerrRequest {
        guard user.canApproveOrDecline(request) else { throw SeerrError.permission }
        return try await decode(self.request("request/\(request.id)/decline", method: "POST"))
    }

    func retry(_ request: SeerrRequest, user: SeerrUser) async throws -> SeerrRequest {
        guard user.canRetry(request) else { throw SeerrError.permission }
        return try await decode(self.request("request/\(request.id)/retry", method: "POST"))
    }

    func serviceServers(kind: SeerrMediaKind) async throws -> [SeerrServiceServer] {
        try await decode(request("service/\(kind == .movie ? "radarr" : "sonarr")"))
    }

    func serviceDetail(kind: SeerrMediaKind, serverID: Int) async throws -> SeerrServiceDetail {
        try await decode(request("service/\(kind == .movie ? "radarr" : "sonarr")/\(serverID)"))
    }

    // MARK: - Issues

    func issues(filter: String = "open", skip: Int = 0, take: Int = 20) async throws -> SeerrIssueResults {
        try await decode(request("issue", query: [
            "filter": filter,
            "sort": "added",
            "take": String(max(1, min(50, take))),
            "skip": String(max(0, skip))
        ]))
    }

    func createIssue(mediaID: Int, type: SeerrIssueType, message: String, problemSeason: Int = 0, problemEpisode: Int = 0) async throws -> SeerrIssue {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard mediaID > 0, !trimmed.isEmpty else { throw SeerrError.invalidSelection }
        let body: [String: Any] = [
            "issueType": type.rawValue,
            "message": trimmed,
            "mediaId": mediaID,
            "problemSeason": max(0, problemSeason),
            "problemEpisode": max(0, problemEpisode)
        ]
        return try await decode(request("issue", method: "POST", body: JSONSerialization.data(withJSONObject: body)))
    }

    func commentIssue(issueID: Int, message: String) async throws -> SeerrIssue {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard issueID > 0, !trimmed.isEmpty else { throw SeerrError.invalidSelection }
        let body = try JSONSerialization.data(withJSONObject: ["message": trimmed])
        return try await decode(request("issue/\(issueID)/comment", method: "POST", body: body))
    }

    func setIssueResolved(issueID: Int, resolved: Bool, user: SeerrUser) async throws -> SeerrIssue {
        guard user.canManageIssues else { throw SeerrError.permission }
        return try await decode(request("issue/\(issueID)/\(resolved ? "resolved" : "open")", method: "POST"))
    }

    // MARK: - Login Helpers

    func jellyfinLogin(username: String, password: String) async throws -> SeerrConnection {
        let data = try JSONSerialization.data(withJSONObject: ["username": username, "password": password])
        return try await cookieLogin(path: "auth/jellyfin", body: data)
    }

    func localLogin(email: String, password: String) async throws -> SeerrConnection {
        let data = try JSONSerialization.data(withJSONObject: ["email": email, "password": password])
        return try await cookieLogin(path: "auth/local", body: data)
    }

    private func cookieLogin(path: String, body: Data) async throws -> SeerrConnection {
        let (responseBody, response) = try await send(request(path, method: "POST", body: body))
        guard let user = try? JSONDecoder().decode(SeerrUser.self, from: responseBody) else { throw SeerrError.invalidResponse }
        let headers = response.allHeaderFields.reduce(into: [String: String]()) { result, pair in
            if let key = pair.key as? String, let value = pair.value as? String { result[key] = value }
        }
        guard let cookie = HTTPCookie.cookies(withResponseHeaderFields: headers, for: server).first(where: { $0.name == "connect.sid" }),
              !cookie.value.isEmpty else { throw SeerrError.signIn }
        return SeerrConnection(server: server, apiKey: nil, sessionCookie: cookie.name + "=" + cookie.value, user: user)
    }

    private func withKind(_ title: SeerrTitle, _ kind: SeerrMediaKind) -> SeerrTitle {
        var copy = title
        if copy.mediaType == nil { copy.mediaType = kind.rawValue }
        return copy
    }
}

@MainActor @Observable final class SeerrStore {
    private(set) var connection: SeerrConnection?
    private(set) var connecting = false
    private(set) var pendingCount = 0
    private(set) var revision = 0
    var error: String?
    private var accountID: String?
    private var generation = UUID()
    var api: SeerrAPI? { connection.map(SeerrAPI.init(connection:)) }
    var isConnected: Bool { connection != nil }

    func restore(accountID: String) {
        generation = UUID(); self.accountID = accountID; connection = nil; connecting = false; pendingCount = 0; error = nil
        do { connection = try SeerrSecureStore.read(accountID: accountID) }
        catch { self.error = error.localizedDescription }
        revision += 1
    }

    func clear() {
        generation = UUID(); accountID = nil; connection = nil; connecting = false; pendingCount = 0; error = nil
        revision += 1
    }

    func connect(server: String, key: String, username: String, password: String, usingKey: Bool, accountID: String) async throws {
        let current = generation
        connecting = true
        defer { if generation == current { connecting = false } }
        let url = try JellyfinAPI.normalize(server)
        let connection: SeerrConnection
        if usingKey {
            let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty, !key.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) else { throw SeerrError.signIn }
            let user = try await SeerrAPI(server: url, apiKey: key).currentUser()
            connection = SeerrConnection(server: url, apiKey: key, sessionCookie: nil, user: user)
        } else {
            guard !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw SeerrError.signIn }
            connection = try await SeerrAPI(server: url).jellyfinLogin(username: username.trimmingCharacters(in: .whitespacesAndNewlines), password: password)
        }
        try Task.checkCancellation()
        guard generation == current, self.accountID == accountID else { throw CancellationError() }
        try SeerrSecureStore.save(connection, accountID: accountID)
        self.connection = connection
        error = nil
        revision += 1
    }

    func connectLocal(server: String, email: String, password: String, accountID: String) async throws {
        let current = generation
        connecting = true
        defer { if generation == current { connecting = false } }
        let url = try JellyfinAPI.normalize(server)
        let cleanedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedEmail.isEmpty, !password.isEmpty else { throw SeerrError.signIn }
        let connection = try await SeerrAPI(server: url).localLogin(email: cleanedEmail, password: password)
        try Task.checkCancellation()
        guard generation == current, self.accountID == accountID else { throw CancellationError() }
        try SeerrSecureStore.save(connection, accountID: accountID)
        self.connection = connection
        error = nil
        revision += 1
    }

    func refreshPendingCount() async {
        guard let api, let user = connection?.user, user.canManageRequests else {
            pendingCount = 0
            return
        }
        let current = generation
        if let count = try? await api.requestCount(), generation == current {
            pendingCount = max(0, count.pending ?? 0)
        }
    }

    func disconnect() throws {
        guard let accountID else { return }
        try SeerrSecureStore.remove(accountID: accountID)
        generation = UUID(); connecting = false; connection = nil; pendingCount = 0; error = nil
        revision += 1
    }

    static func suggestedServerURL(from jellyfinServer: URL?) -> String {
        guard let jellyfinServer, let host = jellyfinServer.host, !host.isEmpty else { return "" }
        let scheme = jellyfinServer.scheme?.lowercased() == "https" ? "https" : "http"
        if JellyfinAPI.isPrivateHost(host) {
            return "\(scheme)://\(host):5055"
        }
        return ""
    }
}
