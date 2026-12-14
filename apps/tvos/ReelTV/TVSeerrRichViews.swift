import Foundation
import Observation
import SwiftUI

// MARK: - Helpers & Navigation Models

enum TVSeerrHelpers {
    static func filterTitles(_ titles: [SeerrTitle], hideAvailable: Bool) -> [SeerrTitle] {
        var seen: Set<String> = []
        return titles.filter { title in
            guard title.kind != nil, seen.insert(title.listingID).inserted else { return false }
            if hideAvailable && isFullyAvailable(title.mediaInfo) {
                return false
            }
            return true
        }
    }

    static func isFullyAvailable(_ mediaInfo: SeerrMediaInfo?) -> Bool {
        guard let mediaInfo else { return false }
        return mediaInfo.status(is4k: false) == 5 || mediaInfo.status(is4k: true) == 5
    }

    static func isAvailableInLibrary(_ mediaInfo: SeerrMediaInfo?) -> Bool {
        guard let mediaInfo else { return false }
        return [4, 5].contains(mediaInfo.status(is4k: false)) || [4, 5].contains(mediaInfo.status(is4k: true))
    }

    static func primaryStatusBadge(for title: SeerrTitle) -> (label: String, statusCode: Int)? {
        let standard = title.mediaInfo?.status(is4k: false) ?? 1
        if let label = SeerrMediaInfo.badgeLabel(standard) {
            return (label, standard)
        }
        let ultra = title.mediaInfo?.status(is4k: true) ?? 1
        if let label = SeerrMediaInfo.badgeLabel(ultra) {
            return (label, ultra)
        }
        return nil
    }

    static func has4kBadge(for title: SeerrTitle) -> Bool {
        let status4k = title.mediaInfo?.status(is4k: true) ?? 1
        return (2...5).contains(status4k)
    }

    static func heroCandidate(
        trending: [SeerrTitle],
        movies: [SeerrTitle],
        series: [SeerrTitle],
        hideAvailable: Bool
    ) -> SeerrTitle? {
        let pools = [
            filterTitles(trending, hideAvailable: hideAvailable),
            filterTitles(movies, hideAvailable: hideAvailable),
            filterTitles(series, hideAvailable: hideAvailable)
        ]
        for pool in pools {
            if let withBackdrop = pool.first(where: { $0.backdropPath != nil && !($0.overview ?? "").isEmpty }) {
                return withBackdrop
            }
        }
        for pool in pools {
            if let withBackdrop = pool.first(where: { $0.backdropPath != nil }) {
                return withBackdrop
            }
        }
        return pools.first(where: { !$0.isEmpty })?.first
    }

    static func mergedUpcoming(
        movies: [SeerrTitle],
        series: [SeerrTitle],
        hideAvailable: Bool
    ) -> [SeerrTitle] {
        let filtered = filterTitles(movies + series, hideAvailable: hideAvailable)
        return filtered.sorted { lhs, rhs in
            switch (lhs.releaseDateObject, rhs.releaseDateObject) {
            case let (l?, r?):
                if l != r { return l < r }
                return lhs.displayTitle.localizedCaseInsensitiveCompare(rhs.displayTitle) == .orderedAscending
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            case (nil, nil):
                return (lhs.voteAverage ?? 0) > (rhs.voteAverage ?? 0)
            }
        }
    }

    static func missingSeasons(
        jellyfinSeasons: [MediaItem],
        seerrTitle: SeerrTitle,
        is4k: Bool = false
    ) -> [SeerrSeason] {
        let ownedNumbers = Set(jellyfinSeasons.compactMap { $0.IndexNumber }.filter { $0 > 0 })
        let unavailable = seerrTitle.unavailableSeasons(is4k: is4k)
        return (seerrTitle.seasons ?? []).filter { season in
            season.seasonNumber > 0
                && !ownedNumbers.contains(season.seasonNumber)
                && !unavailable.contains(season.seasonNumber)
        }
    }

    static func missingCollectionParts(in collection: SeerrCollectionDetail, is4k: Bool = false) -> [SeerrTitle] {
        (collection.parts ?? []).filter { part in
            let status = part.mediaInfo?.status(is4k: is4k) ?? 1
            return ![2, 3, 5].contains(status)
        }
    }

    static func combinedFilmography(from credits: SeerrPersonCredits) -> [SeerrTitle] {
        var seen: Set<String> = []
        let merged = (credits.cast ?? []) + (credits.crew ?? [])
        return merged.filter { title in
            guard title.kind != nil else { return false }
            return seen.insert(title.listingID).inserted
        }.sorted { lhs, rhs in
            let ly = Int(lhs.year) ?? 0
            let ry = Int(rhs.year) ?? 0
            if ly != ry { return ly > ry }
            return (lhs.voteAverage ?? 0) > (rhs.voteAverage ?? 0)
        }
    }

    static func keyCrew(from credits: SeerrCredits?) -> [SeerrCrewMember] {
        let preferredJobs: Set<String> = ["Director", "Creator", "Executive Producer", "Writer", "Screenplay"]
        var seen: Set<Int> = []
        return (credits?.crew ?? []).filter { member in
            guard let job = member.job, preferredJobs.contains(job) else { return false }
            return seen.insert(member.id).inserted
        }
    }
}

enum TVSeerrCatalogSource: Hashable, Identifiable, Sendable {
    case genre(kind: SeerrMediaKind, genre: SeerrGenreSliderItem)
    case hub(SeerrCuratedHub)

    var id: String {
        switch self {
        case let .genre(kind, genre): "genre-\(kind.rawValue)-\(genre.id)"
        case let .hub(hub): "hub-\(hub.uniqueID)"
        }
    }

    var title: String {
        switch self {
        case let .genre(_, genre): genre.name
        case let .hub(hub): hub.name
        }
    }

    var subtitle: String {
        switch self {
        case let .genre(kind, _): kind == .movie ? "Movie genre" : "Series genre"
        case let .hub(hub): hub.kind == .movie ? "Film studio" : "TV network"
        }
    }

    var kind: SeerrMediaKind {
        switch self {
        case let .genre(kind, _): kind
        case let .hub(hub): hub.kind
        }
    }

    var symbol: String {
        switch self {
        case let .genre(kind, _): kind == .movie ? "film" : "tv"
        case let .hub(hub): hub.symbol
        }
    }

    var backdropURL: URL? {
        switch self {
        case let .genre(_, genre): SeerrTitle.posterURL(genre.backdropPath, backdrop: true)
        case .hub: nil
        }
    }
}

enum TVSeerrRoute: Hashable, Sendable {
    case title(SeerrTitle)
    case person(id: Int, name: String, profilePath: String?)
    case catalog(TVSeerrCatalogSource)
}

// MARK: - Reusable 10-Foot Seerr Components

struct TVSeerrStatusPill: View {
    let label: String
    let statusCode: Int

    private var fill: Color {
        switch statusCode {
        case 5: Color.reelBlue
        case 4: Color.reelBlue.opacity(0.28)
        case 3: Color.tvStar.opacity(0.26)
        default: Color.reelBackground.opacity(0.84)
        }
    }

    private var textColor: Color {
        statusCode == 5 ? Color.reelBackground : Color.reelText
    }

    private var borderColor: Color {
        switch statusCode {
        case 5: .clear
        case 4: Color.reelBlue.opacity(0.65)
        case 3: Color.tvStar.opacity(0.65)
        default: Color.white.opacity(0.22)
        }
    }

    var body: some View {
        Text(label)
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(textColor)
            .padding(.horizontal, 11)
            .padding(.vertical, 5)
            .background(fill, in: Capsule())
            .overlay(Capsule().strokeBorder(borderColor, lineWidth: borderColor == .clear ? 0 : 1.2))
    }
}

struct TVSeerr4KPill: View {
    var body: some View {
        Text("4K")
            .font(.system(size: 15, weight: .bold))
            .foregroundStyle(Color.reelText)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(Color.reelBackground.opacity(0.86), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.reelBlue.opacity(0.75), lineWidth: 1.2))
    }
}

struct TVSeerrCountdownPill: View {
    let text: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "calendar")
                .font(.system(size: 14, weight: .semibold))
            Text(text)
                .font(.system(size: 16, weight: .semibold))
        }
        .foregroundStyle(Color.reelText)
        .padding(.horizontal, 11)
        .padding(.vertical, 5)
        .background(Color.reelBackground.opacity(0.86), in: Capsule())
        .overlay(Capsule().strokeBorder(Color.reelBlue.opacity(0.6), lineWidth: 1))
    }
}

struct TVSeerrPosterCard<Focus: ViewModifier>: View {
    let title: SeerrTitle
    var width: CGFloat? = nil
    var showCountdown = false
    var subtitleOverride: String? = nil
    var identifierPrefix = "seerrTitle-"
    let action: () -> Void
    var focus: Focus

    var body: some View {
        let badge = TVSeerrHelpers.primaryStatusBadge(for: title)
        let has4k = TVSeerrHelpers.has4kBadge(for: title)
        let countdown = showCountdown ? title.releaseCountdown() : nil

        VStack(alignment: .leading, spacing: 18) {
            Button(action: action) {
                TVRemoteArtwork(
                    url: SeerrTitle.posterURL(title.posterPath),
                    pixels: 480,
                    fallbackSymbol: title.kind == .tv ? "tv" : "film"
                )
                .aspectRatio(2.0 / 3, contentMode: .fit)
                .overlay(RoundedRectangle(cornerRadius: TVLayout.artworkRadius, style: .continuous).strokeBorder(Color.tvHairline, lineWidth: 1))
                .overlay(alignment: .topTrailing) {
                    if badge != nil || has4k {
                        VStack(alignment: .trailing, spacing: 6) {
                            if let badge {
                                TVSeerrStatusPill(label: badge.label, statusCode: badge.statusCode)
                            }
                            if has4k {
                                TVSeerr4KPill()
                            }
                        }
                        .padding(10)
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    if let countdown {
                        TVSeerrCountdownPill(text: countdown)
                            .padding(10)
                    }
                }
            }
            .buttonStyle(TVLiftStyle())
            .accessibilityLabel(title.displayTitle)
            .accessibilityValue(
                [title.kind?.label, title.year.isEmpty ? nil : title.year, badge?.label, has4k ? "4K" : nil, countdown]
                    .compactMap { $0 }
                    .joined(separator: ", ")
            )
            .accessibilityIdentifier(identifierPrefix + title.listingID)
            .modifier(focus)

            VStack(alignment: .leading, spacing: 4) {
                Text(title.displayTitle)
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(Color.reelText)
                    .lineLimit(1)
                let meta = subtitleOverride ?? [
                    title.kind?.label,
                    title.year.isEmpty ? nil : title.year,
                    title.voteAverage.flatMap { $0 > 0 ? String(format: "%.1f", $0) : nil }
                ]
                .compactMap { $0 }
                .joined(separator: " · ")
                if !meta.isEmpty {
                    Text(meta)
                        .font(.system(size: 20))
                        .foregroundStyle(Color.tvMuted)
                        .lineLimit(1)
                }
            }
            .accessibilityHidden(true)
        }
        .frame(width: width)
    }
}

extension TVSeerrPosterCard where Focus == EmptyModifier {
    init(
        title: SeerrTitle,
        width: CGFloat? = nil,
        showCountdown: Bool = false,
        subtitleOverride: String? = nil,
        identifierPrefix: String = "seerrTitle-",
        action: @escaping () -> Void
    ) {
        self.init(
            title: title,
            width: width,
            showCountdown: showCountdown,
            subtitleOverride: subtitleOverride,
            identifierPrefix: identifierPrefix,
            action: action,
            focus: EmptyModifier()
        )
    }
}

struct TVSeerrRatingsStrip: View {
    let ratings: SeerrCombinedRatings
    var compact = false

    var body: some View {
        if ratings.hasAnyRating {
            HStack(spacing: compact ? 16 : 20) {
                if let critics = ratings.rt?.criticsScore, critics > 0 {
                    let fresh = critics >= 60
                    let certified = ratings.rt?.criticsRating?.localizedCaseInsensitiveContains("certified") == true
                    ratingBadge(
                        symbol: certified ? "rosette" : (fresh ? "checkmark.seal.fill" : "exclamationmark.circle.fill"),
                        tint: fresh ? Color.reelBlue : Color.orange,
                        label: "RT Critics \(critics)%"
                    )
                }
                if let audience = ratings.rt?.audienceScore, audience > 0 {
                    let positive = audience >= 60
                    ratingBadge(
                        symbol: "person.2.fill",
                        tint: positive ? Color.reelBlue : Color.orange,
                        label: "Audience \(audience)%"
                    )
                }
                if let imdb = ratings.imdb?.criticsScore, imdb > 0 {
                    ratingBadge(
                        symbol: "star.fill",
                        tint: Color.tvStar,
                        label: String(format: "IMDb %.1f", imdb)
                    )
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("seerrRatingsStrip")
        }
    }

    private func ratingBadge(symbol: String, tint: Color, label: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: compact ? 17 : 19, weight: .semibold))
                .foregroundStyle(tint)
            Text(label)
                .font(.system(size: compact ? 19 : 21, weight: .semibold))
                .foregroundStyle(Color.reelText)
        }
        .padding(.horizontal, compact ? 14 : 16)
        .padding(.vertical, compact ? 7 : 9)
        .background(Color.reelSurfaceRaised.opacity(0.92), in: Capsule())
        .overlay(Capsule().strokeBorder(Color.tvHairline, lineWidth: 1))
    }
}

struct TVSeerrDownloadProgressList: View {
    let downloads: [SeerrDownloadStatus]
    var compact = false

    var body: some View {
        if !downloads.isEmpty {
            VStack(alignment: .leading, spacing: compact ? 10 : 14) {
                ForEach(downloads.prefix(compact ? 1 : 3)) { download in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 12) {
                            Image(systemName: "arrow.down.circle.fill")
                                .font(.system(size: compact ? 18 : 20, weight: .semibold))
                                .foregroundStyle(Color.reelBlue)
                            Text(downloadLabel(download))
                                .font(.system(size: compact ? 19 : 21, weight: .semibold))
                                .foregroundStyle(Color.reelText)
                                .lineLimit(1)
                            Spacer(minLength: 12)
                            if !download.summaryText.isEmpty {
                                Text(download.summaryText)
                                    .font(.system(size: compact ? 18 : 20, weight: .medium))
                                    .monospacedDigit()
                                    .foregroundStyle(Color.tvMuted)
                                    .lineLimit(1)
                            }
                        }
                        if let progress = download.progress {
                            TVProgressBar(progress: progress)
                        } else {
                            TVProgressBar(progress: 0.15)
                                .opacity(0.7)
                        }
                    }
                    .padding(.horizontal, compact ? 14 : 18)
                    .padding(.vertical, compact ? 10 : 14)
                    .background(Color.reelSurfaceRaised.opacity(0.92), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.tvHairline, lineWidth: 1))
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("seerrDownloadProgress")
        }
    }

    private func downloadLabel(_ download: SeerrDownloadStatus) -> String {
        if let ep = download.episode, let s = ep.seasonNumber, let e = ep.episodeNumber {
            let code = "S\(s) E\(e)"
            if let epTitle = ep.title, !epTitle.isEmpty { return "\(code) · \(epTitle)" }
            return code
        }
        if let title = download.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
            return title
        }
        return "Downloading"
    }
}

// MARK: - Modal Wrapper with NavigationStack

struct TVSeerrDetailModal: View {
    let initialTitle: SeerrTitle
    let api: SeerrAPI
    let user: SeerrUser
    @Environment(\.dismiss) private var dismiss
    @State private var path: [TVSeerrRoute] = []

    var body: some View {
        NavigationStack(path: $path) {
            TVSeerrDetailView(
                initialTitle: initialTitle,
                api: api,
                user: user,
                onNavigate: { path.append($0) },
                onDismissAll: { dismiss() }
            )
            .navigationDestination(for: TVSeerrRoute.self) { route in
                switch route {
                case let .title(title):
                    TVSeerrDetailView(
                        initialTitle: title,
                        api: api,
                        user: user,
                        onNavigate: { path.append($0) },
                        onDismissAll: { dismiss() }
                    )
                case let .person(id, name, profilePath):
                    TVSeerrPersonView(
                        personID: id,
                        initialName: name,
                        initialProfilePath: profilePath,
                        api: api,
                        onOpenTitle: { path.append(.title($0)) },
                        onClose: { dismiss() }
                    )
                case let .catalog(source):
                    TVSeerrCatalogView(
                        source: source,
                        api: api,
                        onOpenTitle: { path.append(.title($0)) },
                        onClose: { dismiss() }
                    )
                }
            }
        }
        .background(Color.reelBackground.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .tint(Color.reelText)
    }
}

struct TVSeerrCatalogModal: View {
    let source: TVSeerrCatalogSource
    let api: SeerrAPI
    let user: SeerrUser
    @Environment(\.dismiss) private var dismiss
    @State private var path: [TVSeerrRoute] = []

    var body: some View {
        NavigationStack(path: $path) {
            TVSeerrCatalogView(
                source: source,
                api: api,
                onOpenTitle: { path.append(.title($0)) },
                onClose: { dismiss() }
            )
            .navigationDestination(for: TVSeerrRoute.self) { route in
                switch route {
                case let .title(title):
                    TVSeerrDetailView(
                        initialTitle: title,
                        api: api,
                        user: user,
                        onNavigate: { path.append($0) },
                        onDismissAll: { dismiss() }
                    )
                case let .person(id, name, profilePath):
                    TVSeerrPersonView(
                        personID: id,
                        initialName: name,
                        initialProfilePath: profilePath,
                        api: api,
                        onOpenTitle: { path.append(.title($0)) },
                        onClose: { dismiss() }
                    )
                case let .catalog(nested):
                    TVSeerrCatalogView(
                        source: nested,
                        api: api,
                        onOpenTitle: { path.append(.title($0)) },
                        onClose: { dismiss() }
                    )
                }
            }
        }
        .background(Color.reelBackground.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .tint(Color.reelText)
    }
}

// MARK: - Rich 10-Foot Seerr Detail View

struct TVSeerrDetailView: View {
    let initialTitle: SeerrTitle
    let api: SeerrAPI
    let user: SeerrUser
    let onNavigate: (TVSeerrRoute) -> Void
    let onDismissAll: () -> Void

    @Environment(TVCoordinator.self) private var coordinator
    @Environment(SeerrStore.self) private var seerr
    @State private var detail: SeerrTitle?
    @State private var ratings: SeerrCombinedRatings?
    @State private var collection: SeerrCollectionDetail?
    @State private var recommendations: [SeerrTitle] = []
    @State private var similar: [SeerrTitle] = []
    @State private var resolvedJellyfinItem: MediaItem?
    @State private var servers: [SeerrServiceServer] = []
    @State private var serviceDetail: SeerrServiceDetail?
    @State private var selectedServerID: Int?
    @State private var selectedProfileID: Int?
    @State private var selectedRootFolder: String?
    @State private var loading = false
    @State private var submitting = false
    @State private var requestingCollection = false
    @State private var is4k = false
    @State private var selectedSeasons: Set<Int> = []
    @State private var error: String?
    @State private var confirmation: String?
    @State private var reportingIssue = false

    private var active: SeerrTitle { detail ?? initialTitle }
    private var kind: SeerrMediaKind { active.kind ?? .movie }
    private var unavailableSeasons: Set<Int> { active.unavailableSeasons(is4k: is4k) }
    private var allSeasons: [SeerrSeason] { (active.seasons ?? []).filter { $0.seasonNumber > 0 } }
    private var availableSeasons: [SeerrSeason] { allSeasons.filter { !unavailableSeasons.contains($0.seasonNumber) } }
    private var activeDownloads: [SeerrDownloadStatus] { active.mediaInfo?.activeDownloads ?? [] }

    private var canSubmit: Bool {
        guard !submitting, !loading, !api.isSimulatorPreview, user.canRequest(kind, is4k: is4k) else { return false }
        if kind == .movie {
            let status = active.mediaInfo?.status(is4k: is4k) ?? 1
            return ![2, 3, 5].contains(status)
        }
        return !selectedSeasons.subtracting(unavailableSeasons).isEmpty
    }

    private var canReportIssue: Bool {
        guard user.canCreateIssues, let mediaID = active.mediaInfo?.id, mediaID > 0 else { return false }
        return TVSeerrHelpers.isAvailableInLibrary(active.mediaInfo)
    }

    private var filteredServers: [SeerrServiceServer] {
        let matching = servers.filter { ($0.is4k ?? false) == is4k }
        return matching.isEmpty ? servers : matching
    }

    private var requestOptions: SeerrRequestOptions? {
        guard user.canRequestAdvanced else { return nil }
        let options = SeerrRequestOptions(
            serverId: selectedServerID,
            profileId: selectedProfileID,
            rootFolder: selectedRootFolder,
            tags: nil
        )
        return options.isEmpty ? nil : options
    }

    var body: some View {
        ZStack {
            backdropLayer

            ScrollView {
                VStack(alignment: .leading, spacing: 44) {
                    heroHeader
                    if kind == .tv {
                        seasonPicker
                    }
                    if user.canRequestAdvanced && !filteredServers.isEmpty {
                        advancedOptionsSection
                    }
                    if let collection, let parts = collection.parts, parts.count > 1 {
                        collectionShelf(collection: collection, parts: parts)
                    }
                    castAndCrewShelf
                    if !recommendations.isEmpty {
                        relatedShelf(title: "Recommended", identifier: "seerrRecommendationsShelf", items: recommendations)
                    }
                    if !similar.isEmpty {
                        relatedShelf(title: "Similar titles", identifier: "seerrSimilarShelf", items: similar)
                    }
                }
                .padding(.vertical, 54)
            }
            .scrollClipDisabled()
        }
        .ignoresSafeArea(edges: .horizontal)
        .onChange(of: is4k) { _, _ in
            selectedSeasons = selectedSeasons.subtracting(unavailableSeasons)
            syncServerSelectionForQuality()
        }
        .onChange(of: selectedServerID) { _, newServerID in
            guard let newServerID else { return }
            Task { await loadServiceDetail(serverID: newServerID) }
        }
        .task(id: "\(initialTitle.id)|\(kind.rawValue)") {
            await loadAll()
        }
        .fullScreenCover(isPresented: $reportingIssue) {
            if let mediaID = active.mediaInfo?.id {
                TVSeerrReportIssueView(
                    title: active.displayTitle,
                    mediaID: mediaID,
                    kind: kind,
                    availableSeasons: allSeasons.map(\.seasonNumber),
                    initialSeason: 0,
                    initialEpisode: 0,
                    api: api
                )
            }
        }
    }

    private var backdropLayer: some View {
        ZStack {
            Color.reelBackground
            TVRemoteArtwork(
                url: SeerrTitle.posterURL(active.backdropPath ?? active.posterPath, backdrop: active.backdropPath != nil),
                pixels: 1920,
                fallbackSymbol: kind == .tv ? "tv" : "film"
            )
            .opacity(active.backdropPath == nil ? 0.35 : 0.72)
            .blur(radius: active.backdropPath == nil ? 36 : 0)
            LinearGradient(
                stops: [
                    .init(color: Color.reelBackground.opacity(0.95), location: 0),
                    .init(color: Color.reelBackground.opacity(0.78), location: 0.48),
                    .init(color: Color.reelBackground.opacity(0.28), location: 1)
                ],
                startPoint: .leading,
                endPoint: .trailing
            )
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0.25),
                    .init(color: Color.reelBackground.opacity(0.84), location: 0.65),
                    .init(color: Color.reelBackground, location: 0.96)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    private var heroHeader: some View {
        HStack(alignment: .top, spacing: 46) {
            TVRemoteArtwork(
                url: SeerrTitle.posterURL(active.posterPath),
                pixels: 540,
                fallbackSymbol: kind == .tv ? "tv" : "film"
            )
            .frame(width: 270, height: 405)
            .clipShape(RoundedRectangle(cornerRadius: TVLayout.artworkRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: TVLayout.artworkRadius, style: .continuous).strokeBorder(Color.tvHairline, lineWidth: 1))

            VStack(alignment: .leading, spacing: 18) {
                if let genres = active.genres, !genres.isEmpty {
                    Text(genres.prefix(3).map(\.name).joined(separator: " · "))
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(Color.tvMuted)
                        .lineLimit(1)
                }

                Text(active.displayTitle)
                    .font(.system(size: 56, weight: .bold))
                    .tracking(-0.9)
                    .lineLimit(2)
                    .accessibilityIdentifier("seerrDetailTitle")

                if let tagline = active.tagline?.trimmingCharacters(in: .whitespacesAndNewlines), !tagline.isEmpty {
                    Text(tagline)
                        .font(.system(size: 24, weight: .medium))
                        .italic()
                        .foregroundStyle(Color.reelText.opacity(0.76))
                        .lineLimit(2)
                }

                metadataRow

                if let ratings, ratings.hasAnyRating {
                    TVSeerrRatingsStrip(ratings: ratings)
                }

                if let overview = active.overview?.trimmingCharacters(in: .whitespacesAndNewlines), !overview.isEmpty {
                    Text(overview)
                        .font(.system(size: 25))
                        .foregroundStyle(Color.reelText.opacity(0.86))
                        .lineLimit(5)
                        .frame(maxWidth: 1060, alignment: .leading)
                }

                if !activeDownloads.isEmpty {
                    TVSeerrDownloadProgressList(downloads: activeDownloads)
                        .frame(maxWidth: 940)
                }

                if user.canRequest(kind, is4k: true) {
                    Toggle("Request 4K quality", isOn: $is4k)
                        .frame(maxWidth: 460)
                        .accessibilityIdentifier("seerr4kToggle")
                }

                if api.isSimulatorPreview {
                    Label(SeerrError.previewProtected.localizedDescription, systemImage: "lock")
                        .font(.system(size: 22))
                        .foregroundStyle(Color.tvMuted)
                }

                if let error {
                    Text(error)
                        .font(.system(size: 23))
                        .foregroundStyle(.orange)
                        .accessibilityIdentifier("seerrSubmitError")
                }

                if let confirmation {
                    Text(confirmation)
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(Color.reelBlue)
                        .accessibilityIdentifier("seerrSubmitConfirmation")
                }

                primaryActions
            }
        }
        .padding(.horizontal, TVLayout.margin)
    }

    private var metadataRow: some View {
        let statusCode = active.mediaInfo?.status(is4k: is4k) ?? 1
        let countdown = active.releaseCountdown()
        return HStack(spacing: 18) {
            Text(kind.label)
            if !active.year.isEmpty { Text(active.year) }
            if let cert = active.certification {
                Text(cert)
                    .font(.system(size: 18, weight: .semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 3)
                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.reelText.opacity(0.36), lineWidth: 1.5))
            }
            if let runtime = active.runtimeText {
                Text(runtime)
            } else if kind == .tv, let count = active.numberOfSeasons, count > 0 {
                Text(count == 1 ? "1 season" : "\(count) seasons")
            }
            if let score = active.voteAverage, score > 0 {
                HStack(spacing: 6) {
                    Image(systemName: "star.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(Color.tvStar)
                    Text(String(format: "%.1f", score))
                        .foregroundStyle(Color.reelText)
                }
            }
            if let badge = SeerrMediaInfo.badgeLabel(statusCode) {
                TVSeerrStatusPill(label: badge, statusCode: statusCode)
            } else {
                Text(SeerrMediaInfo.label(statusCode))
                    .foregroundStyle(Color.tvTertiary)
            }
            if TVSeerrHelpers.has4kBadge(for: active) {
                TVSeerr4KPill()
            }
            if let countdown {
                TVSeerrCountdownPill(text: countdown)
            }
        }
        .font(.system(size: 24, weight: .medium))
        .foregroundStyle(Color.tvMuted)
    }

    private var primaryActions: some View {
        HStack(spacing: 22) {
            if let resolved = resolvedJellyfinItem {
                Button {
                    onDismissAll()
                    coordinator.detail(resolved)
                } label: {
                    Label("Watch in Reel", systemImage: "play.tv.fill")
                }
                .accessibilityIdentifier("seerrWatchInReel")

                if !resolved.isSeries {
                    Button {
                        let target = resolved
                        let owner = coordinator
                        onDismissAll()
                        Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(350))
                            await owner.play(target)
                        }
                    } label: {
                        Label(resolved.resumeTicks > 0 ? "Resume" : "Play now", systemImage: "play.fill")
                    }
                    .accessibilityIdentifier("seerrPlayInReel")
                }
            }

            Button {
                Task { await submit() }
            } label: {
                HStack(spacing: 12) {
                    if submitting { ProgressView() }
                    Text(submitting ? "Sending request…" : requestButtonLabel)
                }
            }
            .disabled(!canSubmit)
            .accessibilityIdentifier("submitSeerrRequest")

            if canReportIssue {
                Button {
                    reportingIssue = true
                } label: {
                    Label("Report issue", systemImage: "exclamationmark.bubble")
                }
                .accessibilityIdentifier("seerrReportIssue")
            }

            Button("Close") { onDismissAll() }
                .accessibilityIdentifier("closeSeerrDetail")
        }
        .font(.system(size: 24, weight: .semibold))
        .padding(.top, 8)
        .focusSection()
    }

    private var requestButtonLabel: String {
        let status = active.mediaInfo?.status(is4k: is4k) ?? 1
        if kind == .movie {
            if status == 5 { return is4k ? "Available in 4K" : "Available" }
            if status == 3 { return "Processing" }
            if status == 2 { return "Requested" }
            return is4k ? "Request movie in 4K" : "Request movie"
        }
        let count = selectedSeasons.subtracting(unavailableSeasons).count
        if count == 0 { return "Request series" }
        let suffix = is4k ? " in 4K" : ""
        return count == 1 ? "Request 1 season\(suffix)" : "Request \(count) seasons\(suffix)"
    }

    // MARK: Season Picker

    @ViewBuilder private var seasonPicker: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 24) {
                Text("Seasons")
                    .font(.system(size: 30, weight: .bold))
                    .tracking(-0.3)
                if !availableSeasons.isEmpty {
                    Button(selectedSeasons.count == availableSeasons.count ? "Clear selection" : "Select all available") {
                        if selectedSeasons.count == availableSeasons.count {
                            selectedSeasons = []
                        } else {
                            selectedSeasons = Set(availableSeasons.map(\.seasonNumber))
                        }
                    }
                    .font(.system(size: 22, weight: .semibold))
                    .accessibilityIdentifier("seerrSelectAllSeasons")
                }
            }
            .padding(.horizontal, TVLayout.margin)
            .focusSection()

            if loading && allSeasons.isEmpty {
                ProgressView("Loading seasons…")
                    .padding(.horizontal, TVLayout.margin)
            } else if allSeasons.isEmpty {
                Text("Season details aren’t available yet.")
                    .font(.system(size: 24))
                    .foregroundStyle(Color.tvMuted)
                    .padding(.horizontal, TVLayout.margin)
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: 20) {
                        ForEach(allSeasons) { season in
                            let taken = unavailableSeasons.contains(season.seasonNumber)
                            let picked = selectedSeasons.contains(season.seasonNumber)
                            let seasonStatus = seasonStatusLabel(season.seasonNumber)
                            Button {
                                guard !taken else { return }
                                if picked { selectedSeasons.remove(season.seasonNumber) }
                                else { selectedSeasons.insert(season.seasonNumber) }
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: taken ? "checkmark.seal.fill" : (picked ? "checkmark.circle.fill" : "circle"))
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(season.label)
                                        let detailParts = [
                                            season.episodeCount.flatMap { $0 > 0 ? "\($0) eps" : nil },
                                            seasonStatus ?? (season.year.isEmpty ? nil : season.year)
                                        ].compactMap { $0 }.joined(separator: " · ")
                                        if !detailParts.isEmpty {
                                            Text(detailParts)
                                                .font(.system(size: 17, weight: .regular))
                                                .opacity(0.8)
                                        }
                                    }
                                }
                            }
                            .buttonStyle(TVChipStyle(selected: picked || taken))
                            .disabled(taken)
                            .accessibilityIdentifier("seerrSeason-\(season.seasonNumber)")
                        }
                    }
                    .padding(.vertical, 12)
                }
                .contentMargins(.horizontal, TVLayout.margin, for: .scrollContent)
                .scrollClipDisabled()
                .focusSection()
            }
        }
    }

    private func seasonStatusLabel(_ number: Int) -> String? {
        guard let infoSeason = active.mediaInfo?.seasons?.first(where: { $0.seasonNumber == number }) else {
            return unavailableSeasons.contains(number) ? "Requested" : nil
        }
        let code = (is4k ? infoSeason.status4k : infoSeason.status) ?? 1
        return SeerrMediaInfo.badgeLabel(code)
    }

    // MARK: Advanced Radarr / Sonarr Picker

    private var advancedOptionsSection: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(kind == .movie ? "Radarr options" : "Sonarr options")
                .font(.system(size: 30, weight: .bold))
                .tracking(-0.3)

            HStack(spacing: 22) {
                Menu("Server: " + (filteredServers.first(where: { $0.id == selectedServerID })?.name ?? "Default")) {
                    ForEach(filteredServers) { server in
                        Button(server.name + (server.is4k == true ? " (4K)" : "")) {
                            selectedServerID = server.id
                        }
                    }
                }
                .accessibilityIdentifier("seerrServerPicker")

                if let profiles = serviceDetail?.profiles, !profiles.isEmpty {
                    Menu("Profile: " + (profiles.first(where: { $0.id == selectedProfileID })?.name ?? "Default")) {
                        ForEach(profiles) { profile in
                            Button(profile.name) {
                                selectedProfileID = profile.id
                            }
                        }
                    }
                    .accessibilityIdentifier("seerrProfilePicker")
                }

                if let folders = serviceDetail?.rootFolders, !folders.isEmpty {
                    Menu("Folder: " + shortFolderName(selectedRootFolder)) {
                        ForEach(folders, id: \.stableID) { folder in
                            Button(folder.path) {
                                selectedRootFolder = folder.path
                            }
                        }
                    }
                    .accessibilityIdentifier("seerrRootFolderPicker")
                }
            }
            .font(.system(size: 22, weight: .semibold))
            .focusSection()
        }
        .padding(.horizontal, TVLayout.margin)
    }

    private func shortFolderName(_ path: String?) -> String {
        guard let path, !path.isEmpty else { return "Default" }
        return URL(fileURLWithPath: path).lastPathComponent.isEmpty ? path : URL(fileURLWithPath: path).lastPathComponent
    }

    // MARK: Franchise Collection Shelf

    private func collectionShelf(collection: SeerrCollectionDetail, parts: [SeerrTitle]) -> some View {
        let missing = TVSeerrHelpers.missingCollectionParts(in: collection, is4k: is4k)
        return TVShelf(title: collection.name, identifier: "seerrCollectionShelf") {
            if !missing.isEmpty && user.canRequest(.movie, is4k: is4k) {
                Button(requestingCollection ? "Requesting…" : "Request all missing (\(missing.count))") {
                    Task { await requestAllMissing(missing) }
                }
                .font(.system(size: 22, weight: .semibold))
                .disabled(requestingCollection || api.isSimulatorPreview)
                .accessibilityIdentifier("seerrRequestCollection")
            }
        } content: {
            ForEach(parts, id: \.listingID) { part in
                TVSeerrPosterCard(
                    title: part,
                    width: TVLayout.posterWidth,
                    identifierPrefix: "seerrCollection-"
                ) {
                    if part.id != active.id {
                        onNavigate(.title(part))
                    }
                }
            }
        }
    }

    // MARK: Cast & Crew Shelf

    @ViewBuilder private var castAndCrewShelf: some View {
        let cast = Array((active.credits?.cast ?? []).prefix(18))
        let crew = Array(TVSeerrHelpers.keyCrew(from: active.credits).prefix(6))
        if !cast.isEmpty || !crew.isEmpty {
            TVShelf(title: "Cast & Crew", identifier: "seerrCastShelf") {
                ForEach(cast) { member in
                    personCard(id: member.id, name: member.name, role: member.character, profilePath: member.profilePath)
                }
                ForEach(crew, id: \.uniqueKey) { member in
                    personCard(id: member.id, name: member.name, role: member.job, profilePath: member.profilePath)
                }
            }
        }
    }

    private func personCard(id: Int, name: String, role: String?, profilePath: String?) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Button {
                onNavigate(.person(id: id, name: name, profilePath: profilePath))
            } label: {
                TVRemoteArtwork(
                    url: SeerrTitle.posterURL(profilePath),
                    pixels: 360,
                    fallbackSymbol: "person.fill"
                )
                .aspectRatio(2.0 / 3, contentMode: .fit)
                .overlay(RoundedRectangle(cornerRadius: TVLayout.artworkRadius, style: .continuous).strokeBorder(Color.tvHairline, lineWidth: 1))
            }
            .buttonStyle(TVLiftStyle())
            .accessibilityLabel(name)
            .accessibilityValue(role ?? "")
            .accessibilityIdentifier("seerrPerson-\(id)")

            VStack(alignment: .leading, spacing: 4) {
                Text(name)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(Color.reelText)
                    .lineLimit(1)
                if let role = role?.trimmingCharacters(in: .whitespacesAndNewlines), !role.isEmpty {
                    Text(role)
                        .font(.system(size: 19))
                        .foregroundStyle(Color.tvMuted)
                        .lineLimit(1)
                }
            }
            .accessibilityHidden(true)
        }
        .frame(width: 200)
    }

    // MARK: Related Shelves

    private func relatedShelf(title: String, identifier: String, items: [SeerrTitle]) -> some View {
        TVShelf(title: title, identifier: identifier) {
            ForEach(items.prefix(18), id: \.listingID) { item in
                TVSeerrPosterCard(
                    title: item,
                    width: TVLayout.posterWidth,
                    identifierPrefix: "seerrRelated-"
                ) {
                    onNavigate(.title(item))
                }
            }
        }
    }

    // MARK: Loading & Actions

    private func loadAll() async {
        loading = true
        defer { loading = false }

        async let detailTask: SeerrTitle? = try? api.detail(id: initialTitle.id, kind: kind)
        async let ratingsTask: SeerrCombinedRatings? = try? api.ratings(id: initialTitle.id, kind: kind)
        async let recsTask: SeerrResults? = try? api.recommendations(id: initialTitle.id, kind: kind)
        async let simTask: SeerrResults? = try? api.similar(id: initialTitle.id, kind: kind)
        async let serversTask: [SeerrServiceServer]? = user.canRequestAdvanced ? (try? api.serviceServers(kind: kind)) : nil

        let fetchedDetail = await detailTask
        let fetchedRatings = await ratingsTask
        let fetchedRecs = await recsTask
        let fetchedSim = await simTask
        let fetchedServers = await serversTask

        guard !Task.isCancelled else { return }

        if let fetchedDetail {
            detail = fetchedDetail
            let unavailable = fetchedDetail.unavailableSeasons(is4k: is4k)
            let defaults = (fetchedDetail.seasons ?? []).filter { $0.seasonNumber > 0 && !unavailable.contains($0.seasonNumber) }
            selectedSeasons = Set(defaults.map(\.seasonNumber))
        }
        if let fetchedRatings, fetchedRatings.hasAnyRating {
            ratings = fetchedRatings
        }
        recommendations = TVSeerrHelpers.filterTitles(fetchedRecs?.results ?? [], hideAvailable: false)
        similar = TVSeerrHelpers.filterTitles(fetchedSim?.results ?? [], hideAvailable: false)

        if let fetchedServers, !fetchedServers.isEmpty {
            servers = fetchedServers
            syncServerSelectionForQuality()
        }

        let currentTitle = fetchedDetail ?? initialTitle
        let targetKind = kind
        let targetID = currentTitle.id
        let targetMediaInfo = currentTitle.mediaInfo
        let collectionID = targetKind == .movie ? currentTitle.collection?.id : nil
        let jellyfinAPI = TVSeerrHelpers.isAvailableInLibrary(targetMediaInfo) ? coordinator.activeAPI : nil
        let seerrAPI = api

        async let collectionTask: SeerrCollectionDetail? = Self.fetchCollection(id: collectionID, api: seerrAPI)
        async let resolveTask: MediaItem? = Self.resolveJellyfin(api: jellyfinAPI, mediaInfo: targetMediaInfo, tmdbID: targetID, kind: targetKind)

        let fetchedCollection = await collectionTask
        let fetchedJellyfin = await resolveTask
        guard !Task.isCancelled else { return }
        collection = fetchedCollection
        resolvedJellyfinItem = fetchedJellyfin
    }

    private nonisolated static func fetchCollection(id: Int?, api: SeerrAPI) async -> SeerrCollectionDetail? {
        guard let id else { return nil }
        return try? await api.collection(id: id)
    }

    private nonisolated static func resolveJellyfin(
        api: JellyfinAPI?,
        mediaInfo: SeerrMediaInfo?,
        tmdbID: Int,
        kind: SeerrMediaKind
    ) async -> MediaItem? {
        guard let api else { return nil }
        return await api.resolveSeerrMedia(mediaInfo: mediaInfo, tmdbID: tmdbID, kind: kind)
    }

    private func syncServerSelectionForQuality() {
        guard !filteredServers.isEmpty else {
            selectedServerID = nil
            selectedProfileID = nil
            selectedRootFolder = nil
            serviceDetail = nil
            return
        }
        let chosen = filteredServers.first(where: { $0.isDefault == true }) ?? filteredServers[0]
        if selectedServerID != chosen.id {
            selectedServerID = chosen.id
        } else {
            Task { await loadServiceDetail(serverID: chosen.id) }
        }
    }

    private func loadServiceDetail(serverID: Int) async {
        guard let fetched = try? await api.serviceDetail(kind: kind, serverID: serverID), !Task.isCancelled else { return }
        serviceDetail = fetched
        selectedProfileID = fetched.server?.activeProfileId ?? fetched.profiles?.first?.id
        selectedRootFolder = fetched.server?.activeDirectory ?? fetched.rootFolders?.first?.path
    }

    private func submit() async {
        guard canSubmit else { return }
        submitting = true
        error = nil
        confirmation = nil
        defer { submitting = false }
        do {
            let seasons = kind == .tv ? selectedSeasons.subtracting(unavailableSeasons) : []
            _ = try await api.create(title: active, kind: kind, seasons: seasons, is4k: is4k, user: user, options: requestOptions)
            confirmation = "Request sent to Seerr."
            await seerr.refreshPendingCount()
            await loadAll()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func requestAllMissing(_ missing: [SeerrTitle]) async {
        guard !requestingCollection, !missing.isEmpty else { return }
        guard !api.isSimulatorPreview else {
            error = SeerrError.previewProtected.localizedDescription
            return
        }
        requestingCollection = true
        error = nil
        confirmation = nil
        defer { requestingCollection = false }
        var sent = 0
        var firstError: String?
        for movie in missing {
            do {
                _ = try await api.create(title: movie, kind: .movie, seasons: [], is4k: is4k, user: user, options: requestOptions)
                sent += 1
            } catch {
                if firstError == nil { firstError = error.localizedDescription }
            }
        }
        if sent > 0 {
            confirmation = sent == 1 ? "Requested 1 missing movie." : "Requested \(sent) missing movies."
            await seerr.refreshPendingCount()
            if let colID = active.collection?.id, let updated = try? await api.collection(id: colID) {
                collection = updated
            }
        }
        if let firstError {
            error = firstError
        }
    }
}

// MARK: - 10-Foot Seerr Person Filmography View

struct TVSeerrPersonView: View {
    let personID: Int
    let initialName: String
    let initialProfilePath: String?
    let api: SeerrAPI
    let onOpenTitle: (SeerrTitle) -> Void
    let onClose: () -> Void

    @State private var detail: SeerrPersonDetail?
    @State private var filmography: [SeerrTitle] = []
    @State private var loading = false
    @State private var error: String?
    @State private var refresh = 0

    private var personName: String { detail?.name ?? initialName }
    private var profilePath: String? { detail?.profilePath ?? initialProfilePath }

    private var factLine: String {
        var parts: [String] = []
        if let dept = detail?.knownForDepartment, !dept.isEmpty { parts.append(dept) }
        if let born = detail?.birthday, !born.isEmpty { parts.append("Born \(born)") }
        if let place = detail?.placeOfBirth, !place.isEmpty { parts.append(place) }
        if !filmography.isEmpty {
            parts.append(filmography.count == 1 ? "1 title" : "\(filmography.count) titles")
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 44) {
                header
                content
            }
            .padding(.horizontal, TVLayout.margin)
            .padding(.top, 48)
            .padding(.bottom, 90)
        }
        .scrollClipDisabled()
        .ignoresSafeArea(edges: .horizontal)
        .background(Color.reelBackground.ignoresSafeArea())
        .task(id: "\(personID)|\(refresh)") {
            await load()
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 44) {
            TVRemoteArtwork(
                url: SeerrTitle.posterURL(profilePath),
                pixels: 480,
                fallbackSymbol: "person.fill"
            )
            .frame(width: 220, height: 320)
            .clipShape(RoundedRectangle(cornerRadius: TVLayout.artworkRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: TVLayout.artworkRadius, style: .continuous).strokeBorder(Color.tvHairline, lineWidth: 1))

            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top) {
                    Text(personName)
                        .font(.system(size: 54, weight: .bold))
                        .tracking(-0.8)
                        .lineLimit(2)
                        .accessibilityIdentifier("seerrPersonTitle")
                    Spacer()
                    Button("Close", action: onClose)
                        .font(.system(size: 23, weight: .semibold))
                        .accessibilityIdentifier("closeSeerrPerson")
                }
                .focusSection()

                if !factLine.isEmpty {
                    Text(factLine)
                        .font(.system(size: 24, weight: .medium))
                        .foregroundStyle(Color.tvMuted)
                }

                if let bio = detail?.biography?.trimmingCharacters(in: .whitespacesAndNewlines), !bio.isEmpty {
                    Text(bio)
                        .font(.system(size: 24))
                        .foregroundStyle(Color.reelText.opacity(0.84))
                        .lineLimit(5)
                        .frame(maxWidth: 1120, alignment: .leading)
                }
            }
        }
    }

    @ViewBuilder private var content: some View {
        if loading && filmography.isEmpty {
            TVSkeletonGrid(wide: false)
                .accessibilityIdentifier("seerrPersonLoading")
        } else if let error, filmography.isEmpty {
            TVFailure(title: "Filmography couldn’t load.", message: error) { refresh += 1 }
        } else if filmography.isEmpty {
            TVEmpty(
                title: "No titles found.",
                message: "Seerr didn’t list any movies or series for \(personName).",
                symbol: "person.crop.rectangle"
            )
        } else {
            VStack(alignment: .leading, spacing: 24) {
                Text("Filmography")
                    .font(.system(size: 32, weight: .bold))
                    .tracking(-0.3)
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 230, maximum: 310), spacing: 35, alignment: .top)],
                    alignment: .leading,
                    spacing: 40
                ) {
                    ForEach(filmography, id: \.listingID) { title in
                        let roleSubtitle = title.character?.trimmingCharacters(in: .whitespacesAndNewlines)
                            ?? title.job?.trimmingCharacters(in: .whitespacesAndNewlines)
                        let subtitle = [
                            title.year.isEmpty ? nil : title.year,
                            (roleSubtitle?.isEmpty == false) ? roleSubtitle : title.kind?.label
                        ].compactMap { $0 }.joined(separator: " · ")
                        TVSeerrPosterCard(
                            title: title,
                            subtitleOverride: subtitle.isEmpty ? nil : subtitle,
                            identifierPrefix: "seerrCredit-"
                        ) {
                            onOpenTitle(title)
                        }
                    }
                }
                .focusSection()
                .accessibilityIdentifier("seerrPersonGrid")
            }
        }
    }

    private func load() async {
        loading = true
        error = nil
        defer { loading = false }
        async let personTask: SeerrPersonDetail? = try? api.person(id: personID)
        do {
            let credits = try await api.personCredits(id: personID)
            let fetchedPerson = await personTask
            guard !Task.isCancelled else { return }
            detail = fetchedPerson
            filmography = TVSeerrHelpers.combinedFilmography(from: credits)
        } catch is CancellationError {
        } catch {
            detail = await personTask
            self.error = error.localizedDescription
        }
    }
}

// MARK: - 10-Foot Genre / Studio / Network Catalog View

struct TVSeerrCatalogView: View {
    let source: TVSeerrCatalogSource
    let api: SeerrAPI
    let onOpenTitle: (SeerrTitle) -> Void
    let onClose: () -> Void

    @State private var titles: [SeerrTitle] = []
    @State private var page = 1
    @State private var totalPages = 1
    @State private var loading = false
    @State private var loadingMore = false
    @State private var hideAvailable = false
    @State private var error: String?
    @State private var refresh = 0

    private var displayedTitles: [SeerrTitle] {
        TVSeerrHelpers.filterTitles(titles, hideAvailable: hideAvailable)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 36) {
                header

                if loading && titles.isEmpty {
                    TVSkeletonGrid(wide: false)
                        .accessibilityIdentifier("seerrCatalogLoading")
                } else if let error, titles.isEmpty {
                    TVFailure(title: "This catalog couldn’t load.", message: error) { refresh += 1 }
                } else if displayedTitles.isEmpty {
                    TVEmpty(
                        title: hideAvailable ? "All loaded titles are available." : "No titles found.",
                        message: hideAvailable ? "Turn off Hide available to see titles already in your library." : "Try another genre or studio.",
                        symbol: source.symbol
                    )
                } else {
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 230, maximum: 310), spacing: 35, alignment: .top)],
                        alignment: .leading,
                        spacing: 40
                    ) {
                        ForEach(displayedTitles, id: \.listingID) { title in
                            TVSeerrPosterCard(title: title, identifierPrefix: "seerrCatalogTitle-") {
                                onOpenTitle(title)
                            }
                        }
                    }
                    .focusSection()
                    .accessibilityIdentifier("seerrCatalogGrid")

                    if page < totalPages {
                        Button(loadingMore ? "Loading…" : "Load more titles") {
                            Task { await load(page: page + 1, append: true) }
                        }
                        .font(.system(size: 24, weight: .semibold))
                        .disabled(loadingMore)
                        .accessibilityIdentifier("seerrCatalogLoadMore")
                    }
                }
            }
            .padding(.horizontal, TVLayout.margin)
            .padding(.top, 48)
            .padding(.bottom, 90)
        }
        .scrollClipDisabled()
        .ignoresSafeArea(edges: .horizontal)
        .background(Color.reelBackground.ignoresSafeArea())
        .task(id: "\(source.id)|\(refresh)") {
            await load(page: 1, append: false)
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 28) {
            ZStack {
                if let url = source.backdropURL {
                    TVRemoteArtwork(url: url, pixels: 400, fallbackSymbol: source.symbol)
                } else {
                    Color.reelSurfaceRaised
                    Image(systemName: source.symbol)
                        .font(.system(size: 40, weight: .medium))
                        .foregroundStyle(Color.reelBlue)
                }
            }
            .frame(width: 112, height: 112)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.tvHairline, lineWidth: 1))

            VStack(alignment: .leading, spacing: 8) {
                Text(source.subtitle)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(Color.tvMuted)
                Text(source.title)
                    .font(.system(size: 52, weight: .bold))
                    .tracking(-0.7)
                    .accessibilityIdentifier("seerrCatalogTitle")
            }

            Spacer()

            HStack(spacing: 20) {
                Button {
                    hideAvailable.toggle()
                } label: {
                    Label("Hide available", systemImage: hideAvailable ? "checkmark.circle.fill" : "eye.slash")
                }
                .buttonStyle(TVChipStyle(selected: hideAvailable))
                .accessibilityIdentifier("seerrCatalogHideAvailable")

                Button("Close", action: onClose)
                    .accessibilityIdentifier("closeSeerrCatalog")
            }
            .font(.system(size: 23, weight: .semibold))
        }
        .focusSection()
    }

    private func load(page targetPage: Int, append: Bool) async {
        if append {
            guard !loadingMore else { return }
            loadingMore = true
        } else {
            loading = true
            error = nil
        }
        defer {
            loading = false
            loadingMore = false
        }
        do {
            let results: SeerrResults
            switch source {
            case let .genre(kind, genre):
                results = try await api.discoverByGenre(kind: kind, genreID: genre.id, page: targetPage)
            case let .hub(hub):
                if hub.kind == .movie {
                    results = try await api.discoverByStudio(studioID: hub.id, page: targetPage)
                } else {
                    results = try await api.discoverByNetwork(networkID: hub.id, page: targetPage)
                }
            }
            guard !Task.isCancelled else { return }
            page = results.page
            totalPages = max(1, results.totalPages)
            if append {
                titles.append(contentsOf: results.results)
            } else {
                titles = results.results
            }
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: - 10-Foot Report Issue Sheet

struct TVSeerrReportIssueView: View {
    let title: String
    let mediaID: Int
    let kind: SeerrMediaKind
    var availableSeasons: [Int] = []
    var initialSeason = 0
    var initialEpisode = 0
    let api: SeerrAPI

    @Environment(\.dismiss) private var dismiss
    @State private var issueType: SeerrIssueType = .video
    @State private var problemSeason = 0
    @State private var problemEpisode = 0
    @State private var message = ""
    @State private var submitting = false
    @State private var error: String?
    @State private var confirmation: String?

    private var trimmedMessage: String {
        message.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canSubmit: Bool {
        !submitting && !api.isSimulatorPreview && mediaID > 0 && !trimmedMessage.isEmpty
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Report issue")
                        .font(.system(size: 52, weight: .bold))
                        .tracking(-0.7)
                        .accessibilityIdentifier("seerrReportIssueTitle")
                    Text("Tell your server admin about a playback or subtitle problem with \(title).")
                        .font(.system(size: 26))
                        .foregroundStyle(Color.tvMuted)
                }

                VStack(alignment: .leading, spacing: 16) {
                    Text("Issue type")
                        .font(.system(size: 26, weight: .bold))
                    HStack(spacing: 20) {
                        ForEach(SeerrIssueType.allCases) { type in
                            Button {
                                issueType = type
                            } label: {
                                Label(type.label, systemImage: type.symbol)
                            }
                            .buttonStyle(TVChipStyle(selected: issueType == type))
                            .accessibilityIdentifier("seerrIssueType-\(type.rawValue)")
                        }
                    }
                    .font(.system(size: 23, weight: .semibold))
                    .focusSection()
                }

                if kind == .tv {
                    HStack(spacing: 26) {
                        let seasonChoices = availableSeasons.isEmpty ? Array(1...20) : availableSeasons
                        Menu("Season: " + (problemSeason > 0 ? "Season \(problemSeason)" : "All seasons")) {
                            Button("All seasons") { problemSeason = 0; problemEpisode = 0 }
                            ForEach(seasonChoices, id: \.self) { season in
                                Button("Season \(season)") { problemSeason = season }
                            }
                        }
                        .accessibilityIdentifier("seerrIssueSeason")

                        if problemSeason > 0 {
                            Menu("Episode: " + (problemEpisode > 0 ? "Episode \(problemEpisode)" : "Whole season")) {
                                Button("Whole season") { problemEpisode = 0 }
                                ForEach(1...30, id: \.self) { episode in
                                    Button("Episode \(episode)") { problemEpisode = episode }
                                }
                            }
                            .accessibilityIdentifier("seerrIssueEpisode")
                        }
                    }
                    .font(.system(size: 23, weight: .semibold))
                    .focusSection()
                }

                VStack(alignment: .leading, spacing: 12) {
                    Text("Details")
                        .font(.system(size: 26, weight: .bold))
                    TextField("", text: $message, prompt: Text(issueType.prompt).foregroundStyle(Color.tvFieldPlaceholder))
                        .font(.system(size: 27, weight: .medium))
                        .frame(maxWidth: 1120)
                        .background(Capsule().fill(Color(red: 0.2, green: 0.2, blue: 0.224)))
                        .accessibilityIdentifier("seerrIssueMessage")
                }
                .focusSection()

                if api.isSimulatorPreview {
                    Label(SeerrError.previewProtected.localizedDescription, systemImage: "lock")
                        .font(.system(size: 23))
                        .foregroundStyle(Color.tvMuted)
                        .accessibilityIdentifier("seerrIssuePreviewNotice")
                }

                if let error {
                    Text(error)
                        .font(.system(size: 23))
                        .foregroundStyle(.orange)
                        .accessibilityIdentifier("seerrIssueError")
                }

                if let confirmation {
                    Text(confirmation)
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(Color.reelBlue)
                        .accessibilityIdentifier("seerrIssueConfirmation")
                }

                HStack(spacing: 24) {
                    Button {
                        Task { await submit() }
                    } label: {
                        HStack(spacing: 12) {
                            if submitting { ProgressView() }
                            Text(submitting ? "Sending report…" : "Submit report")
                        }
                    }
                    .disabled(!canSubmit)
                    .accessibilityIdentifier("submitSeerrIssue")

                    Button("Close") { dismiss() }
                        .accessibilityIdentifier("closeSeerrIssue")
                }
                .font(.system(size: 25, weight: .semibold))
                .padding(.top, 10)
                .focusSection()
            }
            .frame(maxWidth: 1320, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, TVLayout.margin)
            .padding(.vertical, 60)
        }
        .scrollClipDisabled()
        .ignoresSafeArea(edges: .horizontal)
        .background(Color.reelBackground.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .tint(Color.reelText)
        .onAppear {
            problemSeason = max(0, initialSeason)
            problemEpisode = problemSeason > 0 ? max(0, initialEpisode) : 0
        }
        .onExitCommand { dismiss() }
    }

    private func submit() async {
        guard canSubmit else { return }
        submitting = true
        error = nil
        confirmation = nil
        defer { submitting = false }
        do {
            _ = try await api.createIssue(
                mediaID: mediaID,
                type: issueType,
                message: trimmedMessage,
                problemSeason: kind == .tv ? problemSeason : 0,
                problemEpisode: kind == .tv && problemSeason > 0 ? problemEpisode : 0
            )
            confirmation = "Issue reported to Seerr."
            message = ""
        } catch {
            self.error = error.localizedDescription
        }
    }
}
