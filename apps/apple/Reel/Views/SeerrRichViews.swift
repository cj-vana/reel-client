import SwiftUI
import ImageIO
import SafariServices

// MARK: - Zero-Flash TMDB Artwork Cache

/// Thread-safe in-memory decoded image cache (64 MB) for TMDB posters, backdrops,
/// portraits, and trailer thumbnails so scrolling Seerr views renders with zero flash.
final class SeerrArtworkCache: @unchecked Sendable {
    static let shared = SeerrArtworkCache()
    private let cache = NSCache<NSString, UIImage>()

    private init() {
        cache.totalCostLimit = 64 * 1024 * 1024
        cache.countLimit = 260
        NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.clear()
        }
    }

    func image(forKey key: String) -> UIImage? {
        cache.object(forKey: key as NSString)
    }

    func store(_ image: UIImage, forKey key: String) {
        let pixels = Int(image.size.width * image.scale * image.size.height * image.scale)
        cache.setObject(image, forKey: key as NSString, cost: max(1, pixels * 4))
    }

    func clear() {
        cache.removeAllObjects()
    }
}

struct SeerrArtwork: View {
    let path: String?
    var backdrop = false
    let accountID: String
    var placeholderSymbol: String = "film"
    @State private var image: UIImage?
    @State private var loadedKey = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var cacheKey: String? {
        guard let url = SeerrTitle.posterURL(path, backdrop: backdrop) else { return nil }
        return "\(accountID)|\(backdrop ? "b" : "p")|\(url.absoluteString)"
    }

    private var displayedImage: UIImage? {
        guard let key = cacheKey else { return nil }
        if loadedKey == key, let image { return image }
        return SeerrArtworkCache.shared.image(forKey: key)
    }

    var body: some View {
        let resolved = displayedImage
        Color.reelSurface
            .overlay {
                if let resolved {
                    Image(uiImage: resolved).resizable().scaledToFill()
                } else {
                    LinearGradient(
                        colors: [Color.reelSurfaceRaised, Color.reelSurface],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    Image(systemName: placeholderSymbol)
                        .font(.system(size: 28, weight: .ultraLight))
                        .foregroundStyle(.white.opacity(0.16))
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: resolved != nil)
            .clipped()
            .contentShape(Rectangle())
            .accessibilityHidden(true)
            .task(id: cacheKey ?? "empty|\(accountID)|\(backdrop)") {
                guard let key = cacheKey, let url = SeerrTitle.posterURL(path, backdrop: backdrop) else {
                    image = nil
                    loadedKey = ""
                    return
                }
                if let hit = SeerrArtworkCache.shared.image(forKey: key) {
                    image = hit
                    loadedKey = key
                    return
                }
                if loadedKey != key {
                    image = nil
                    loadedKey = ""
                }
                do {
                    let data = try await ArtworkPipeline.shared.data(
                        request: URLRequest(url: url),
                        userID: "seerr|" + accountID,
                        server: URL(string: "https://image.tmdb.org")!
                    )
                    try Task.checkCancellation()
                    let size = backdrop ? 1280 : 500
                    let bitmap = await Task.detached(priority: .utility) {
                        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil as CGImage? }
                        return CGImageSourceCreateThumbnailAtIndex(
                            source,
                            0,
                            [
                                kCGImageSourceCreateThumbnailFromImageAlways: true,
                                kCGImageSourceThumbnailMaxPixelSize: size,
                                kCGImageSourceCreateThumbnailWithTransform: true
                            ] as CFDictionary
                        )
                    }.value
                    try Task.checkCancellation()
                    guard cacheKey == key else { return }
                    if let bitmap {
                        let decoded = UIImage(cgImage: bitmap)
                        SeerrArtworkCache.shared.store(decoded, forKey: key)
                        image = decoded
                        loadedKey = key
                    }
                } catch { }
            }
    }
}

struct SeerrYouTubeThumbnail: View {
    let url: URL?
    let accountID: String
    @State private var image: UIImage?
    @State private var loadedKey = ""

    private var cacheKey: String? {
        guard let url else { return nil }
        return "\(accountID)|yt|\(url.absoluteString)"
    }

    private var displayedImage: UIImage? {
        guard let key = cacheKey else { return nil }
        if loadedKey == key, let image { return image }
        return SeerrArtworkCache.shared.image(forKey: key)
    }

    var body: some View {
        let resolved = displayedImage
        Color.reelSurface
            .overlay {
                if let resolved {
                    Image(uiImage: resolved).resizable().scaledToFill()
                } else {
                    LinearGradient(
                        colors: [Color.reelSurfaceRaised, Color.reelSurface],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    Image(systemName: "play.rectangle")
                        .font(.title2.weight(.light))
                        .foregroundStyle(.white.opacity(0.2))
                }
            }
            .clipped()
            .accessibilityHidden(true)
            .task(id: cacheKey ?? "yt-empty") {
                guard let key = cacheKey, let url else { return }
                if let hit = SeerrArtworkCache.shared.image(forKey: key) {
                    image = hit
                    loadedKey = key
                    return
                }
                do {
                    let data = try await ArtworkPipeline.shared.data(
                        request: URLRequest(url: url),
                        userID: "seerr-yt|" + accountID,
                        server: URL(string: "https://img.youtube.com")!
                    )
                    try Task.checkCancellation()
                    let bitmap = await Task.detached(priority: .utility) {
                        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil as CGImage? }
                        return CGImageSourceCreateThumbnailAtIndex(
                            source,
                            0,
                            [
                                kCGImageSourceCreateThumbnailFromImageAlways: true,
                                kCGImageSourceThumbnailMaxPixelSize: 640,
                                kCGImageSourceCreateThumbnailWithTransform: true
                            ] as CFDictionary
                        )
                    }.value
                    try Task.checkCancellation()
                    guard cacheKey == key else { return }
                    if let bitmap {
                        let decoded = UIImage(cgImage: bitmap)
                        SeerrArtworkCache.shared.store(decoded, forKey: key)
                        image = decoded
                        loadedKey = key
                    }
                } catch { }
            }
    }
}

// MARK: - Glass Status Badges & Poster Card

enum SeerrStatusPalette {
    static let available = Color(red: 0.24, green: 0.82, blue: 0.56)
    static let processing = Color(red: 0.28, green: 0.78, blue: 0.94)
    static let pending = Color(red: 0.96, green: 0.72, blue: 0.28)
    static let partial = Color(red: 0.56, green: 0.58, blue: 0.98)
    static let declined = Color(red: 0.94, green: 0.42, blue: 0.42)

    static func badge(for status: Int) -> (label: String, symbol: String, color: Color)? {
        switch status {
        case 5: ("Available", "checkmark.circle.fill", available)
        case 3: ("Processing", "bolt.fill", processing)
        case 2: ("Pending", "clock.fill", pending)
        case 4: ("Partial", "circle.lefthalf.filled", partial)
        default: nil
        }
    }

    static func requestBadge(for request: SeerrRequest) -> (label: String, symbol: String, color: Color) {
        switch request.status {
        case 1: ("Pending", "clock.fill", pending)
        case 2:
            if request.media?.status(is4k: request.is4k == true) == 5 {
                ("Available", "checkmark.circle.fill", available)
            } else {
                ("Approved", "bolt.fill", processing)
            }
        case 3: ("Declined", "xmark.circle.fill", declined)
        case 4: ("Failed", "exclamationmark.triangle.fill", .orange)
        case 5: ("Completed", "checkmark.circle.fill", available)
        default: ("Unknown", "questionmark.circle", Color.reelMuted)
        }
    }
}

struct SeerrGlassPill: View {
    let text: String
    var symbol: String? = nil
    var tint: Color = .reelBlue

    var body: some View {
        HStack(spacing: 4) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(tint)
            }
            Text(text)
                .font(.caption2.weight(.bold))
                .foregroundStyle(Color.reelText)
                .lineLimit(1)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .background(.black.opacity(0.72), in: Capsule())
        .overlay(Capsule().strokeBorder(tint.opacity(0.45), lineWidth: 1))
    }
}

struct SeerrPosterCard: View {
    let title: SeerrTitle
    let accountID: String
    var width: CGFloat? = nil
    var subtitleOverride: String? = nil
    var showMediaStatusLine = false

    private var status: Int { title.mediaInfo?.status(is4k: false) ?? 1 }
    private var status4k: Int { title.mediaInfo?.status(is4k: true) ?? 1 }
    private var countdown: String? {
        guard status != 5 else { return nil }
        return title.releaseCountdown()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            posterImage
                .overlay(alignment: .topLeading) {
                    if let badge = SeerrStatusPalette.badge(for: status) {
                        SeerrGlassPill(text: badge.label, symbol: badge.symbol, tint: badge.color)
                            .padding(7)
                    } else if let countdown {
                        SeerrGlassPill(text: countdown, symbol: "calendar", tint: Color.reelBlue)
                            .padding(7)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if (2...5).contains(status4k) {
                        SeerrGlassPill(text: "4K", tint: Color.reelBlue)
                            .padding(7)
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    if let rating = title.voteAverage, rating > 0 {
                        HStack(spacing: 3) {
                            Image(systemName: "star.fill")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(Color.reelStar)
                            Text(String(format: "%.1f", rating))
                                .font(.caption2.weight(.bold))
                                .monospacedDigit()
                                .foregroundStyle(Color.reelText)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(.black.opacity(0.72), in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
                        .padding(7)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: ReelRadius.artwork, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: ReelRadius.artwork, style: .continuous)
                        .strokeBorder(Color.reelHairline, lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.32), radius: 10, y: 5)

            Text(title.displayTitle)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.reelText)
                .lineLimit(2)
                .multilineTextAlignment(.leading)

            Text(subtitleOverride ?? [title.kind?.label ?? "", title.year].filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.caption)
                .foregroundStyle(Color.reelMuted)
                .lineLimit(1)

            if showMediaStatusLine, let info = title.mediaInfo {
                Text(SeerrMediaInfo.label(info.status(is4k: false)))
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(SeerrStatusPalette.badge(for: status)?.color ?? Color.reelBlue)
                    .lineLimit(1)
            }
        }
        .frame(width: width, alignment: .leading)
        .frame(maxWidth: width == nil ? .infinity : nil, alignment: .leading)
        .contentShape(Rectangle())
    }

    @ViewBuilder private var posterImage: some View {
        let placeholder = title.kind == .tv ? "tv" : "film"
        if let width {
            SeerrArtwork(path: title.posterPath, accountID: accountID, placeholderSymbol: placeholder)
                .frame(width: width, height: width * 1.5)
        } else {
            SeerrArtwork(path: title.posterPath, accountID: accountID, placeholderSymbol: placeholder)
                .aspectRatio(2 / 3, contentMode: .fit)
        }
    }
}

// MARK: - Live Radarr / Sonarr Download Progress Card

struct SeerrDownloadProgressCard: View {
    let downloads: [SeerrDownloadStatus]
    var compact = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 8 : 12) {
            if !compact {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(SeerrStatusPalette.processing)
                    Text(downloads.count == 1 ? "Downloading now" : "\(downloads.count) active downloads")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.reelText)
                    Spacer()
                }
            }
            ForEach(downloads.prefix(compact ? 1 : 4)) { download in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text(downloadHeadline(download))
                            .font(compact ? .caption.weight(.semibold) : .footnote.weight(.semibold))
                            .foregroundStyle(Color.reelText)
                            .lineLimit(1)
                        Spacer(minLength: 6)
                        if let progress = download.progress {
                            Text("\(Int((progress * 100).rounded()))%")
                                .font(.caption2.weight(.bold))
                                .monospacedDigit()
                                .foregroundStyle(SeerrStatusPalette.processing)
                        }
                    }
                    GeometryReader { geometry in
                        let ratio = min(1, max(0.03, download.progress ?? 0.15))
                        Capsule()
                            .fill(Color.white.opacity(0.14))
                            .overlay(alignment: .leading) {
                                Capsule()
                                    .fill(
                                        LinearGradient(
                                            colors: [SeerrStatusPalette.processing, Color.reelBlue],
                                            startPoint: .leading,
                                            endPoint: .trailing
                                        )
                                    )
                                    .frame(width: max(8, geometry.size.width * ratio))
                                    .animation(reduceMotion ? nil : .easeOut(duration: 0.35), value: ratio)
                            }
                    }
                    .frame(height: compact ? 5 : 6)

                    if !download.summaryText.isEmpty {
                        Text(download.summaryText)
                            .font(.caption2)
                            .foregroundStyle(Color.reelMuted)
                            .monospacedDigit()
                            .lineLimit(1)
                    }
                }
            }
        }
        .padding(compact ? 10 : 14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: ReelRadius.control, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: ReelRadius.control, style: .continuous)
                .strokeBorder(SeerrStatusPalette.processing.opacity(0.32), lineWidth: 1)
        )
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("seerrDownloadProgress")
    }

    private func downloadHeadline(_ download: SeerrDownloadStatus) -> String {
        if let episode = download.episode, let s = episode.seasonNumber, let e = episode.episodeNumber {
            let suffix = (episode.title?.isEmpty == false) ? " \(episode.title!)" : ""
            return "S\(s) E\(e)\(suffix)"
        }
        if let title = download.title, !title.isEmpty { return title }
        return download.status?.capitalized ?? "Downloading"
    }
}

// MARK: - Multi-Source Ratings Strip

struct SeerrRatingsStrip: View {
    var tmdbRating: Double? = nil
    let ratings: SeerrCombinedRatings?

    private var hasTMDB: Bool { (tmdbRating ?? 0) > 0 }
    private var hasCritics: Bool { (ratings?.rt?.criticsScore ?? 0) > 0 }
    private var hasAudience: Bool { (ratings?.rt?.audienceScore ?? 0) > 0 }
    private var hasIMDb: Bool { (ratings?.imdb?.criticsScore ?? 0) > 0 }
    var hasAny: Bool { hasTMDB || hasCritics || hasAudience || hasIMDb }

    var body: some View {
        if hasAny {
            WrapLayout(spacing: 8, lineSpacing: 8) {
                if let tmdbRating, tmdbRating > 0 {
                    ratingChip(
                        symbol: "star.fill",
                        tint: Color.reelStar,
                        value: String(format: "%.1f", tmdbRating),
                        source: "TMDB"
                    )
                }
                if let score = ratings?.rt?.criticsScore, score > 0 {
                    let fresh = (ratings?.rt?.criticsRating?.lowercased() != "rotten") && score >= 60
                    ratingChip(
                        symbol: fresh ? "flame.fill" : "drop.fill",
                        tint: fresh ? Color(red: 0.96, green: 0.36, blue: 0.32) : Color(red: 0.54, green: 0.78, blue: 0.38),
                        value: "\(score)%",
                        source: "Critics"
                    )
                }
                if let score = ratings?.rt?.audienceScore, score > 0 {
                    ratingChip(
                        symbol: "person.2.fill",
                        tint: Color(red: 0.96, green: 0.64, blue: 0.32),
                        value: "\(score)%",
                        source: "Audience"
                    )
                }
                if let score = ratings?.imdb?.criticsScore, score > 0 {
                    ratingChip(
                        symbol: "film.fill",
                        tint: Color(red: 0.96, green: 0.78, blue: 0.24),
                        value: String(format: "%.1f", score),
                        source: "IMDb"
                    )
                }
            }
            .accessibilityIdentifier("seerrRatingsStrip")
        }
    }

    private func ratingChip(symbol: String, tint: Color, value: String, source: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol)
                .font(.caption2.weight(.bold))
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            Text(value)
                .font(.caption.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(Color.reelText)
            Text(source)
                .font(.caption2.weight(.medium))
                .foregroundStyle(Color.reelMuted)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.reelSurfaceRaised, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.reelHairline, lineWidth: 1))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(source) \(value)")
    }
}

// MARK: - In-App Trailer Viewer & Rail

struct SeerrTrailerSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let configuration = SFSafariViewController.Configuration()
        configuration.entersReaderIfAvailable = false
        configuration.barCollapsingEnabled = true
        let controller = SFSafariViewController(url: url, configuration: configuration)
        controller.dismissButtonStyle = .close
        return controller
    }

    func updateUIViewController(_ uiViewController: SFSafariViewController, context: Context) {}
}

struct SeerrTrailersRail: View {
    let trailers: [SeerrRelatedVideo]
    let accountID: String
    let onSelect: (SeerrRelatedVideo) -> Void

    var body: some View {
        if !trailers.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("Trailers & clips")
                    .font(.title3.weight(.bold))
                    .tracking(-0.3)
                    .foregroundStyle(Color.reelText)
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(trailers.prefix(8)) { video in
                            Button {
                                ReelHaptics.light()
                                onSelect(video)
                            } label: {
                                VStack(alignment: .leading, spacing: 7) {
                                    ZStack {
                                        SeerrYouTubeThumbnail(url: video.thumbnailURL, accountID: accountID)
                                            .frame(width: 224, height: 126)
                                        LinearGradient(
                                            colors: [.clear, .black.opacity(0.55)],
                                            startPoint: .center,
                                            endPoint: .bottom
                                        )
                                        Image(systemName: "play.fill")
                                            .font(.system(size: 16, weight: .bold))
                                            .foregroundStyle(.white)
                                            .frame(width: 44, height: 44)
                                            .background(.ultraThinMaterial, in: Circle())
                                            .overlay(Circle().strokeBorder(Color.white.opacity(0.25), lineWidth: 1))
                                    }
                                    .frame(width: 224, height: 126)
                                    .overlay(alignment: .topLeading) {
                                        if let type = video.type, !type.isEmpty {
                                            SeerrGlassPill(text: type, tint: Color.reelBlue)
                                                .padding(8)
                                        }
                                    }
                                    .clipShape(RoundedRectangle(cornerRadius: ReelRadius.artwork, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: ReelRadius.artwork, style: .continuous)
                                            .strokeBorder(Color.reelHairline, lineWidth: 1)
                                    )

                                    Text(video.name ?? video.type ?? "Trailer")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(Color.reelText)
                                        .lineLimit(1)
                                        .frame(width: 224, alignment: .leading)
                                }
                            }
                            .buttonStyle(ReelCardButtonStyle())
                            .accessibilityIdentifier("seerrTrailer-\(video.id)")
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.viewAligned)
                .scrollIndicators(.hidden)
            }
        }
    }
}

// MARK: - Discover Filters Sheet

struct SeerrDiscoverFiltersSheet: View {
    let kind: SeerrMediaKind
    let genres: [SeerrGenreSliderItem]
    @Binding var filter: SeerrDiscoverFilter
    @Environment(\.dismiss) private var dismiss

    private static let fallbackMovieGenres: [SeerrGenre] = [
        .init(id: 28, name: "Action"), .init(id: 12, name: "Adventure"), .init(id: 16, name: "Animation"),
        .init(id: 35, name: "Comedy"), .init(id: 80, name: "Crime"), .init(id: 99, name: "Documentary"),
        .init(id: 18, name: "Drama"), .init(id: 14, name: "Fantasy"), .init(id: 27, name: "Horror"),
        .init(id: 9648, name: "Mystery"), .init(id: 10749, name: "Romance"), .init(id: 878, name: "Sci-Fi"),
        .init(id: 53, name: "Thriller")
    ]
    private static let fallbackTVGenres: [SeerrGenre] = [
        .init(id: 10759, name: "Action & Adventure"), .init(id: 16, name: "Animation"), .init(id: 35, name: "Comedy"),
        .init(id: 80, name: "Crime"), .init(id: 99, name: "Documentary"), .init(id: 18, name: "Drama"),
        .init(id: 9648, name: "Mystery"), .init(id: 10765, name: "Sci-Fi & Fantasy")
    ]

    private var genreChoices: [SeerrGenre] {
        if !genres.isEmpty {
            return genres.map { SeerrGenre(id: $0.id, name: $0.name) }
        }
        return kind == .movie ? Self.fallbackMovieGenres : Self.fallbackTVGenres
    }

    private let ratingOptions: [(label: String, value: Double?)] = [
        ("Any", nil), ("6+", 6.0), ("7+", 7.0), ("8+", 8.0)
    ]
    private let yearOptions: [(label: String, value: Int?)] = [
        ("Any", nil), ("2026", 2026), ("2025", 2025), ("2024", 2024), ("2020+", 2020), ("2010+", 2010), ("2000+", 2000)
    ]

    var body: some View {
        NavigationStack {
            Form {
                Section("Sort by") {
                    Picker("Sort", selection: $filter.sortBy) {
                        ForEach(SeerrDiscoverSort.choices(for: kind)) { choice in
                            Text(choice.label).tag(choice)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
                .listRowBackground(Color.reelSurface)

                Section("Genre") {
                    Picker("Genre", selection: $filter.genreID) {
                        Text("All genres").tag(nil as Int?)
                        ForEach(genreChoices) { genre in
                            Text(genre.name).tag(Optional(genre.id))
                        }
                    }
                }
                .listRowBackground(Color.reelSurface)

                Section("Minimum rating") {
                    HStack(spacing: 8) {
                        ForEach(ratingOptions, id: \.label) { option in
                            let selected = filter.minRating == option.value
                            Button {
                                ReelHaptics.selection()
                                filter.minRating = option.value
                            } label: {
                                Text(option.label)
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity, minHeight: 38)
                                    .foregroundStyle(selected ? Color.reelBackground : Color.reelText)
                                    .background(selected ? Color.reelBlue : Color.reelFill, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)
                }
                .listRowBackground(Color.reelSurface)

                Section("Release year") {
                    WrapLayout(spacing: 8, lineSpacing: 8) {
                        ForEach(yearOptions, id: \.label) { option in
                            let selected = filter.yearFrom == option.value
                            Button {
                                ReelHaptics.selection()
                                filter.yearFrom = option.value
                            } label: {
                                Text(option.label)
                                    .font(.subheadline.weight(.semibold))
                                    .padding(.horizontal, 14)
                                    .frame(minHeight: 36)
                                    .foregroundStyle(selected ? Color.reelBackground : Color.reelText)
                                    .background(selected ? Color.reelBlue : Color.reelFill, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)
                }
                .listRowBackground(Color.reelSurface)

                Section {
                    Toggle("Hide already available", isOn: $filter.hideAvailable)
                        .tint(Color.reelBlue)
                        .accessibilityIdentifier("seerrFilterHideAvailable")
                } footer: {
                    Text("Hides movies and series that are already in your Jellyfin library.")
                }
                .listRowBackground(Color.reelSurface)

                if filter.isActive {
                    Section {
                        Button("Reset filters", role: .destructive) {
                            ReelHaptics.light()
                            filter = SeerrDiscoverFilter()
                        }
                        .accessibilityIdentifier("seerrFilterReset")
                    }
                    .listRowBackground(Color.reelSurface)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.reelBackground)
            .navigationTitle("Discover filters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("seerrFilterDone")
                }
            }
            .toolbarMinimizationBehavior(.never, for: .navigationBar)
        }
        .clearOfCrease()
        .preferredColorScheme(.dark)
        .presentationDetents([.medium, .large])
    }
}

// MARK: - Genre & Studio / Network Catalog Views

private struct SeerrBrowseSummaryCard: View {
    let loadedCount: Int
    let visibleCount: Int
    let availableCount: Int
    let loading: Bool
    var minHeight: CGFloat = 118
    @Binding var hideAvailable: Bool

    private var headline: String {
        if loading && loadedCount == 0 { return "Loading catalog…" }
        if hideAvailable {
            return "\(visibleCount) of \(loadedCount) shown"
        }
        return "\(loadedCount) \(loadedCount == 1 ? "title" : "titles") loaded"
    }

    private var detail: String {
        if loading && loadedCount == 0 {
            return "Fetching titles from Seerr"
        }
        if availableCount > 0 {
            return hideAvailable
                ? "\(availableCount) already in your library hidden"
                : "\(availableCount) already in your library"
        }
        return "Tap any title to view or request"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Catalog filter")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.reelBlue)
                Text(headline)
                    .font(.headline)
                    .foregroundStyle(Color.reelText)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(Color.reelMuted)
                    .lineLimit(2)
            }

            Spacer(minLength: 4)

            Button {
                ReelHaptics.selection()
                hideAvailable.toggle()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: hideAvailable ? "eye.slash.fill" : "eye")
                        .font(.caption.weight(.semibold))
                    Text("Hide already available")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                .padding(.horizontal, 14)
                .frame(minHeight: 36)
                .foregroundStyle(hideAvailable ? Color.reelBackground : Color.reelText)
                .background(hideAvailable ? Color.reelBlue : Color.reelFill, in: Capsule())
                .overlay(Capsule().strokeBorder(hideAvailable ? Color.clear : Color.reelHairline, lineWidth: 1))
            }
            .buttonStyle(ReelCardButtonStyle(scale: 0.97))
            .accessibilityValue(hideAvailable ? "On" : "Off")
            .accessibilityAddTraits(hideAvailable ? .isSelected : [])
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: minHeight, maxHeight: .infinity, alignment: .leading)
        .background(Color.reelSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.reelHairline, lineWidth: 1))
    }
}

struct SeerrGenreBrowseView: View {
    let genre: SeerrGenreSliderItem
    let kind: SeerrMediaKind
    let api: SeerrAPI
    let user: SeerrUser
    let accountID: String

    @Environment(\.foldCrease) private var foldCrease
    @Environment(\.onFoldable) private var onFoldable
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var titles: [SeerrTitle] = []
    @State private var page = 0
    @State private var totalPages = 1
    @State private var loading = false
    @State private var hideAvailable = false
    @State private var error: String?

    private var availableCount: Int {
        titles.filter { ($0.mediaInfo?.status(is4k: false) ?? 1) == 5 }.count
    }

    private var visibleTitles: [SeerrTitle] {
        hideAvailable ? titles.filter { ($0.mediaInfo?.status(is4k: false) ?? 1) != 5 } : titles
    }

    var body: some View {
        GeometryReader { geometry in
            let spread = FoldSpread(crease: foldCrease, in: geometry.frame(in: .global))
            let pageWidth = spread.map { $0.leadingWidth - FoldSpread.gutter }
            let margin = AdaptiveLayout.margin(regular: horizontalSizeClass == .regular, width: geometry.size.width)
            let minimum: CGFloat = horizontalSizeClass == .regular
                ? (spread == nil && onFoldable ? 136 : 156)
                : 148
            let grid = PosterGrid.resolve(
                availableWidth: geometry.size.width,
                margin: margin,
                minimum: minimum,
                spacing: 16,
                single: false,
                spread: spread
            )
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let spread, !dynamicTypeSize.isAccessibilitySize {
                        let leftWidth = max(0, spread.leadingWidth - FoldSpread.gutter)
                        let rightWidth = max(0, geometry.size.width - spread.trailingStart - FoldSpread.gutter)
                        let creaseGap = spread.crease.width + 2 * FoldSpread.gutter
                        HStack(alignment: .top, spacing: 0) {
                            genreBannerCard(minHeight: 144)
                                .padding(.leading, margin)
                                .frame(width: leftWidth, alignment: .leading)

                            Color.clear.frame(width: creaseGap)

                            SeerrBrowseSummaryCard(
                                loadedCount: titles.count,
                                visibleCount: visibleTitles.count,
                                availableCount: availableCount,
                                loading: loading,
                                minHeight: 144,
                                hideAvailable: $hideAvailable
                            )
                            .padding(.trailing, margin)
                            .frame(width: rightWidth, alignment: .leading)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    } else if let backdrop = genre.backdropPath {
                        SeerrArtwork(path: backdrop, backdrop: true, accountID: accountID)
                            .frame(height: 150)
                            .overlay {
                                LinearGradient(
                                    colors: [.black.opacity(0.25), Color.reelBackground.opacity(0.92)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            }
                            .overlay(alignment: .bottomLeading) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(kind == .movie ? "Movies genre" : "Series genre")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(Color.reelBlue)
                                    Text(genre.name)
                                        .font(.title.bold())
                                        .foregroundStyle(Color.reelText)
                                }
                                .padding(18)
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .padding(.leading, margin)
                            .padding(.trailing, spread == nil ? margin : 0)
                            .frame(width: pageWidth, alignment: .leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    if loading && titles.isEmpty {
                        ProgressView("Loading \(genre.name)…")
                            .frame(width: pageWidth)
                            .frame(maxWidth: .infinity, minHeight: 240, alignment: pageWidth == nil ? .center : .leading)
                    } else if let error, titles.isEmpty {
                        FailureView(message: error) { Task { await load(reset: true) } }
                            .frame(width: pageWidth)
                            .frame(maxWidth: .infinity, alignment: pageWidth == nil ? .center : .leading)
                    } else if visibleTitles.isEmpty {
                        ContentUnavailableView(
                            "No titles found",
                            systemImage: "film",
                            description: Text(hideAvailable ? "Every title loaded in \(genre.name) is already in your library." : "Seerr returned no titles for \(genre.name).")
                        )
                        .frame(width: pageWidth)
                        .frame(maxWidth: .infinity, minHeight: 240, alignment: pageWidth == nil ? .center : .leading)
                    } else {
                        LazyVGrid(columns: grid.columns(spacing: 16), alignment: .leading, spacing: 22) {
                            ForEach(visibleTitles, id: \.listingID) { title in
                                NavigationLink {
                                    SeerrDetailView(initial: title, api: api, user: user, accountID: accountID)
                                } label: {
                                    SeerrPosterCard(title: title, accountID: accountID, width: grid.width)
                                }
                                .buttonStyle(ReelCardButtonStyle())
                            }
                        }
                        .padding(.leading, grid.leadingInset)
                        .padding(.horizontal, margin)
                        .frame(maxWidth: .infinity, alignment: .leading)

                        if page < totalPages {
                            HStack {
                                Spacer()
                                Button("Load more titles") { Task { await load(reset: false) } }
                                    .buttonStyle(QuietButton())
                                    .disabled(loading)
                                Spacer()
                            }
                            .padding(.vertical, 8)
                            .frame(width: pageWidth)
                            .frame(maxWidth: .infinity, alignment: pageWidth == nil ? .center : .leading)
                        }
                    }
                }
                .padding(.vertical, 16)
            }
            .refreshable { await load(reset: true) }
        }
        .reelCanvas()
        .navigationTitle(genre.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    ReelHaptics.selection()
                    hideAvailable.toggle()
                } label: {
                    Image(systemName: hideAvailable ? "eye.slash.fill" : "eye")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(hideAvailable ? Color.reelBlue : Color.reelText)
                        .frame(width: 30, height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(hideAvailable ? "Show already available titles" : "Hide already available titles")
            }
        }
        .task { await load(reset: true) }
    }

    private func genreBannerCard(minHeight: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(kind == .movie ? "Movies genre" : "Series genre")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.reelBlue)
            Text(genre.name)
                .font(.title.bold())
                .foregroundStyle(Color.reelText)
                .lineLimit(2)
                .minimumScaleFactor(0.85)
        }
        .padding(18)
        .frame(maxWidth: .infinity, minHeight: minHeight, maxHeight: .infinity, alignment: .bottomLeading)
        .background {
            if let backdrop = genre.backdropPath {
                SeerrArtwork(path: backdrop, backdrop: true, accountID: accountID)
                    .overlay {
                        LinearGradient(
                            colors: [.black.opacity(0.25), Color.reelBackground.opacity(0.92)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    }
            } else {
                LinearGradient(
                    colors: [Color.reelSurfaceRaised, Color.reelSurface],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.reelHairline, lineWidth: 1))
    }

    private func load(reset: Bool) async {
        loading = true
        error = nil
        if reset {
            titles = []
            page = 0
            totalPages = 1
        }
        defer { loading = false }
        do {
            let result = try await api.discoverByGenre(kind: kind, genreID: genre.id, page: page + 1)
            try Task.checkCancellation()
            let existing = Set(titles.map(\.listingID))
            titles.append(contentsOf: result.results.filter { $0.kind != nil && !existing.contains($0.listingID) })
            page = result.page
            totalPages = min(500, result.totalPages)
        } catch is CancellationError { }
        catch { self.error = error.localizedDescription }
    }
}

struct SeerrCuratedHubBrowseView: View {
    let hub: SeerrCuratedHub
    let api: SeerrAPI
    let user: SeerrUser
    let accountID: String

    @Environment(\.foldCrease) private var foldCrease
    @Environment(\.onFoldable) private var onFoldable
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var titles: [SeerrTitle] = []
    @State private var page = 0
    @State private var totalPages = 1
    @State private var loading = false
    @State private var hideAvailable = false
    @State private var error: String?

    private var availableCount: Int {
        titles.filter { ($0.mediaInfo?.status(is4k: false) ?? 1) == 5 }.count
    }

    private var visibleTitles: [SeerrTitle] {
        hideAvailable ? titles.filter { ($0.mediaInfo?.status(is4k: false) ?? 1) != 5 } : titles
    }

    var body: some View {
        GeometryReader { geometry in
            let spread = FoldSpread(crease: foldCrease, in: geometry.frame(in: .global))
            let pageWidth = spread.map { $0.leadingWidth - FoldSpread.gutter }
            let margin = AdaptiveLayout.margin(regular: horizontalSizeClass == .regular, width: geometry.size.width)
            let minimum: CGFloat = horizontalSizeClass == .regular
                ? (spread == nil && onFoldable ? 136 : 156)
                : 148
            let grid = PosterGrid.resolve(
                availableWidth: geometry.size.width,
                margin: margin,
                minimum: minimum,
                spacing: 16,
                single: false,
                spread: spread
            )
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let spread, !dynamicTypeSize.isAccessibilitySize {
                        let leftWidth = max(0, spread.leadingWidth - FoldSpread.gutter)
                        let rightWidth = max(0, geometry.size.width - spread.trailingStart - FoldSpread.gutter)
                        let creaseGap = spread.crease.width + 2 * FoldSpread.gutter
                        HStack(alignment: .top, spacing: 0) {
                            hubBannerCard(minHeight: 118)
                                .padding(.leading, margin)
                                .frame(width: leftWidth, alignment: .leading)

                            Color.clear.frame(width: creaseGap)

                            SeerrBrowseSummaryCard(
                                loadedCount: titles.count,
                                visibleCount: visibleTitles.count,
                                availableCount: availableCount,
                                loading: loading,
                                minHeight: 118,
                                hideAvailable: $hideAvailable
                            )
                            .padding(.trailing, margin)
                            .frame(width: rightWidth, alignment: .leading)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    } else {
                        hubBannerCard()
                            .padding(.leading, margin)
                            .padding(.trailing, spread == nil ? margin : 0)
                            .frame(width: pageWidth, alignment: .leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    if loading && titles.isEmpty {
                        ProgressView("Loading \(hub.name)…")
                            .frame(width: pageWidth)
                            .frame(maxWidth: .infinity, minHeight: 240, alignment: pageWidth == nil ? .center : .leading)
                    } else if let error, titles.isEmpty {
                        FailureView(message: error) { Task { await load(reset: true) } }
                            .frame(width: pageWidth)
                            .frame(maxWidth: .infinity, alignment: pageWidth == nil ? .center : .leading)
                    } else if visibleTitles.isEmpty {
                        ContentUnavailableView(
                            "No titles found",
                            systemImage: hub.symbol,
                            description: Text(hideAvailable && !titles.isEmpty ? "Every title loaded for \(hub.name) is already in your library." : "No titles are currently listed for \(hub.name).")
                        )
                        .frame(width: pageWidth)
                        .frame(maxWidth: .infinity, minHeight: 240, alignment: pageWidth == nil ? .center : .leading)
                    } else {
                        LazyVGrid(columns: grid.columns(spacing: 16), alignment: .leading, spacing: 22) {
                            ForEach(visibleTitles, id: \.listingID) { title in
                                NavigationLink {
                                    SeerrDetailView(initial: title, api: api, user: user, accountID: accountID)
                                } label: {
                                    SeerrPosterCard(title: title, accountID: accountID, width: grid.width)
                                }
                                .buttonStyle(ReelCardButtonStyle())
                            }
                        }
                        .padding(.leading, grid.leadingInset)
                        .padding(.horizontal, margin)
                        .frame(maxWidth: .infinity, alignment: .leading)

                        if page < totalPages {
                            HStack {
                                Spacer()
                                Button("Load more titles") { Task { await load(reset: false) } }
                                    .buttonStyle(QuietButton())
                                    .disabled(loading)
                                Spacer()
                            }
                            .padding(.vertical, 8)
                            .frame(width: pageWidth)
                            .frame(maxWidth: .infinity, alignment: pageWidth == nil ? .center : .leading)
                        }
                    }
                }
                .padding(.vertical, 16)
            }
            .refreshable { await load(reset: true) }
        }
        .reelCanvas()
        .navigationTitle(hub.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    ReelHaptics.selection()
                    hideAvailable.toggle()
                } label: {
                    Image(systemName: hideAvailable ? "eye.slash.fill" : "eye")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(hideAvailable ? Color.reelBlue : Color.reelText)
                        .frame(width: 30, height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(hideAvailable ? "Show already available titles" : "Hide already available titles")
            }
        }
        .task { await load(reset: true) }
    }

    private func hubBannerCard(minHeight: CGFloat? = nil) -> some View {
        HStack(spacing: 14) {
            Image(systemName: hub.symbol)
                .font(.title2.weight(.semibold))
                .foregroundStyle(Color.reelBlue)
                .frame(width: 48, height: 48)
                .background(Color.reelBlue.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(hub.kind == .movie ? "Studio catalog" : "Network catalog")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.reelBlue)
                Text(hub.name)
                    .font(.title2.bold())
                    .foregroundStyle(Color.reelText)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: minHeight, maxHeight: minHeight == nil ? nil : .infinity, alignment: .leading)
        .background(Color.reelSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.reelHairline, lineWidth: 1))
    }

    private func load(reset: Bool) async {
        loading = true
        error = nil
        if reset {
            titles = []
            page = 0
            totalPages = 1
        }
        defer { loading = false }
        do {
            let result: SeerrResults
            if hub.kind == .movie {
                result = try await api.discoverByStudio(studioID: hub.id, page: page + 1)
            } else {
                result = try await api.discoverByNetwork(networkID: hub.id, page: page + 1)
            }
            try Task.checkCancellation()
            let existing = Set(titles.map(\.listingID))
            titles.append(contentsOf: result.results.filter { $0.kind != nil && !existing.contains($0.listingID) })
            page = result.page
            totalPages = min(500, result.totalPages)
        } catch is CancellationError { }
        catch { self.error = error.localizedDescription }
    }
}

// MARK: - Franchise / Collection View

struct SeerrCollectionView: View {
    let collectionID: Int
    let initialName: String
    var initialDetail: SeerrCollectionDetail? = nil
    let api: SeerrAPI
    let user: SeerrUser
    let accountID: String

    @Environment(Session.self) private var session
    @Environment(\.foldCrease) private var foldCrease
    @Environment(\.onFoldable) private var onFoldable
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var detail: SeerrCollectionDetail?
    @State private var resolvedItems: [Int: MediaItem] = [:]
    @State private var loading = false
    @State private var requestingAll = false
    @State private var confirmingRequestAll = false
    @State private var statusMessage: String?
    @State private var error: String?

    private var current: SeerrCollectionDetail? { detail ?? initialDetail }

    private var sortedParts: [SeerrTitle] {
        (current?.parts ?? []).sorted { lhs, rhs in
            let lDate = lhs.releaseDate ?? "9999-99-99"
            let rDate = rhs.releaseDate ?? "9999-99-99"
            return lDate < rDate
        }
    }

    private var ownedCount: Int {
        sortedParts.filter { ($0.mediaInfo?.status(is4k: false) ?? 1) == 5 || resolvedItems[$0.id] != nil }.count
    }

    private var missingRequestable: [SeerrTitle] {
        sortedParts.filter { title in
            let status = title.mediaInfo?.status(is4k: false) ?? 1
            return ![2, 3, 4, 5].contains(status) && resolvedItems[title.id] == nil
        }
    }

    var body: some View {
        GeometryReader { geometry in
            let spread = FoldSpread(crease: foldCrease, in: geometry.frame(in: .global))
            let margin = AdaptiveLayout.margin(regular: horizontalSizeClass == .regular, width: geometry.size.width)
            if let spread, !dynamicTypeSize.isAccessibilitySize {
                let leftWidth = max(0, spread.leadingWidth - FoldSpread.gutter)
                let rightWidth = max(0, geometry.size.width - spread.trailingStart - FoldSpread.gutter)
                let creaseGap = spread.crease.width + 2 * FoldSpread.gutter
                let compactPage = leftWidth < 360
                HStack(alignment: .top, spacing: 0) {
                    ScrollView {
                        collectionHeaderContent(heroHeight: compactPage ? 184 : 210, compactPage: compactPage)
                            .padding(.leading, margin)
                            .padding(.trailing, 0)
                            .padding(.vertical, 20)
                    }
                    .frame(width: leftWidth)
                    .clipped()
                    .refreshable { await load() }

                    Color.clear.frame(width: creaseGap)

                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text("Movies in this collection")
                                    .font(.title3.weight(.bold))
                                    .tracking(-0.3)
                                    .foregroundStyle(Color.reelText)
                                Spacer(minLength: 0)
                                if !sortedParts.isEmpty {
                                    Text("\(sortedParts.count)")
                                        .font(.caption.weight(.semibold))
                                        .monospacedDigit()
                                        .foregroundStyle(Color.reelMuted)
                                }
                            }

                            if loading && sortedParts.isEmpty {
                                ProgressView("Loading collection…")
                                    .frame(maxWidth: .infinity, minHeight: 180)
                            } else if sortedParts.isEmpty {
                                ContentUnavailableView(
                                    "No movies listed",
                                    systemImage: "film.stack",
                                    description: Text("Seerr didn’t list any movies for this collection.")
                                )
                                .frame(maxWidth: .infinity, minHeight: 180)
                            } else {
                                LazyVStack(alignment: .leading, spacing: 12) {
                                    ForEach(sortedParts, id: \.listingID) { part in
                                        collectionRow(part, compact: rightWidth < 360)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                }
                            }
                        }
                        .padding(.leading, 0)
                        .padding(.trailing, margin)
                        .padding(.vertical, 20)
                    }
                    .frame(width: rightWidth)
                    .clipped()
                    .refreshable { await load() }
                }
            } else {
                let pageWidth = spread.map { $0.leadingWidth - FoldSpread.gutter }
                let minimum: CGFloat = horizontalSizeClass == .regular
                    ? (spread == nil && onFoldable ? 136 : 156)
                    : 148
                let grid = PosterGrid.resolve(
                    availableWidth: geometry.size.width,
                    margin: margin,
                    minimum: minimum,
                    spacing: 14,
                    single: true,
                    spread: spread,
                    rowMinimum: dynamicTypeSize.isAccessibilitySize ? nil : 340
                )
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        collectionHeaderContent(heroHeight: 210, compactPage: false)
                            .padding(.leading, margin)
                            .padding(.trailing, spread == nil ? margin : 0)
                            .frame(width: pageWidth, alignment: .leading)
                            .frame(maxWidth: .infinity, alignment: .leading)

                        if loading && sortedParts.isEmpty {
                            ProgressView("Loading collection…")
                                .frame(width: pageWidth)
                                .frame(maxWidth: .infinity, minHeight: 160, alignment: pageWidth == nil ? .center : .leading)
                        } else if !sortedParts.isEmpty {
                            VStack(alignment: .leading, spacing: 14) {
                                Text("Movies in this collection")
                                    .font(.title3.weight(.bold))
                                    .tracking(-0.3)
                                    .foregroundStyle(Color.reelText)
                                    .padding(.leading, margin)
                                    .padding(.trailing, spread == nil ? margin : 0)
                                    .frame(width: pageWidth, alignment: .leading)
                                    .frame(maxWidth: .infinity, alignment: .leading)

                                LazyVGrid(columns: grid.columns(spacing: 14), alignment: .leading, spacing: 12) {
                                    ForEach(sortedParts, id: \.listingID) { part in
                                        collectionRow(part)
                                            .frame(width: grid.width, alignment: .leading)
                                    }
                                }
                                .padding(.leading, grid.leadingInset)
                                .padding(.horizontal, margin)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                    .padding(.vertical, 20)
                }
                .refreshable { await load() }
            }
        }
        .reelCanvas()
        .navigationTitle(current?.name ?? initialName)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .confirmationDialog(
            "Request \(missingRequestable.count) missing movies?",
            isPresented: $confirmingRequestAll,
            titleVisibility: .visible
        ) {
            Button("Send requests") {
                Task { await requestAllMissing() }
            }
        } message: {
            Text("Seerr will submit a request for each movie in \(current?.name ?? initialName) that isn’t already in your library or requested.")
        }
    }

    private func collectionHeaderContent(heroHeight: CGFloat, compactPage: Bool) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            if let backdrop = current?.backdropPath ?? current?.posterPath {
                SeerrArtwork(path: backdrop, backdrop: true, accountID: accountID)
                    .frame(height: heroHeight)
                    .overlay {
                        LinearGradient(
                            colors: [.black.opacity(0.25), Color.reelBackground],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    }
                    .overlay(alignment: .bottomLeading) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Collection")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color.reelBlue)
                            Text(current?.name ?? initialName)
                                .font(compactPage ? .title2.bold() : .title.bold())
                                .foregroundStyle(Color.reelText)
                                .lineLimit(3)
                        }
                        .padding(compactPage ? 16 : 20)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.reelHairline, lineWidth: 1))
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Collection")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.reelBlue)
                    Text(current?.name ?? initialName)
                        .font(compactPage ? .title2.bold() : .largeTitle.bold())
                        .foregroundStyle(Color.reelText)
                }
            }

            if !sortedParts.isEmpty {
                let ratio = Double(ownedCount) / Double(sortedParts.count)
                let complete = ownedCount == sortedParts.count
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Text("\(ownedCount) of \(sortedParts.count) in your library")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.reelText)
                        Spacer(minLength: 4)
                        Text(complete ? "Complete" : "\(Int((ratio * 100).rounded()))%")
                            .font(.caption.weight(.bold))
                            .monospacedDigit()
                            .foregroundStyle(complete ? SeerrStatusPalette.available : Color.reelBlue)
                    }
                    GeometryReader { bar in
                        Capsule()
                            .fill(Color.white.opacity(0.14))
                            .overlay(alignment: .leading) {
                                if ratio > 0 {
                                    Capsule()
                                        .fill(complete ? SeerrStatusPalette.available : Color.reelBlue)
                                        .frame(width: max(8, bar.size.width * ratio))
                                }
                            }
                    }
                    .frame(height: 6)
                }
                .padding(14)
                .background(Color.reelSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.reelHairline, lineWidth: 1))
                .accessibilityElement(children: .combine)
            }

            if let overview = current?.overview, !overview.isEmpty {
                Text(overview)
                    .font(.body)
                    .foregroundStyle(Color.reelMuted)
                    .lineSpacing(4)
            }

            if !missingRequestable.isEmpty && user.canRequest(.movie) {
                Button {
                    confirmingRequestAll = true
                } label: {
                    HStack {
                        if requestingAll { ProgressView() }
                        Label(
                            missingRequestable.count == 1 ? "Request 1 missing movie" : "Request all \(missingRequestable.count) missing",
                            systemImage: "plus.circle.fill"
                        )
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(PrimaryButton())
                .disabled(requestingAll || api.isSimulatorPreview)
                .accessibilityIdentifier("seerrCollectionRequestAll")
            }

            if api.isSimulatorPreview {
                Label("Simulator preview · request changes are read-only", systemImage: "eye")
                    .font(.caption)
                    .foregroundStyle(Color.reelBlue)
            }

            if let statusMessage {
                Label(statusMessage, systemImage: "checkmark.circle.fill")
                    .font(.subheadline)
                    .foregroundStyle(Color.reelBlue)
            }

            if let error {
                VStack(alignment: .leading, spacing: 8) {
                    Text(error).font(.footnote).foregroundStyle(.orange)
                    Button("Try again") { Task { await load() } }
                        .font(.subheadline.weight(.semibold))
                }
            }
        }
    }

    private func collectionRow(_ part: SeerrTitle, compact: Bool = false) -> some View {
        let status = part.mediaInfo?.status(is4k: false) ?? 1
        let jellyfinItem = resolvedItems[part.id]
        let posterWidth: CGFloat = compact ? 54 : 62
        return HStack(spacing: compact ? 12 : 14) {
            NavigationLink {
                if let jellyfinItem {
                    DetailView(item: jellyfinItem)
                } else {
                    SeerrDetailView(initial: part, api: api, user: user, accountID: accountID)
                }
            } label: {
                HStack(spacing: compact ? 12 : 14) {
                    SeerrArtwork(path: part.posterPath, accountID: accountID)
                        .frame(width: posterWidth, height: posterWidth * 1.5)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    VStack(alignment: .leading, spacing: 6) {
                        Text(part.displayTitle)
                            .font(compact ? .subheadline.weight(.semibold) : .headline)
                            .foregroundStyle(Color.reelText)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        HStack(spacing: 8) {
                            if !part.year.isEmpty {
                                Text(part.year)
                                    .font(.caption)
                                    .foregroundStyle(Color.reelMuted)
                            }
                            if let rating = part.voteAverage, rating > 0 {
                                Label(String(format: "%.1f", rating), systemImage: "star.fill")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Color.reelStar)
                            }
                        }
                        if jellyfinItem != nil {
                            SeerrGlassPill(text: "Watch in Reel", symbol: "play.fill", tint: SeerrStatusPalette.available)
                        } else if let badge = SeerrStatusPalette.badge(for: status) {
                            SeerrGlassPill(text: badge.label, symbol: badge.symbol, tint: badge.color)
                        } else {
                            SeerrGlassPill(
                                text: compact ? "Tap to request" : "Missing · Tap to request",
                                symbol: "plus.circle",
                                tint: Color.reelBlue
                            )
                        }
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.reelTertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .background(Color.reelSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.reelHairline, lineWidth: 1))
    }

    private func load() async {
        loading = true
        error = nil
        defer { loading = false }
        do {
            let loaded = try await api.collection(id: collectionID)
            try Task.checkCancellation()
            detail = loaded
            await resolveOwnedParts(loaded.parts ?? [])
        } catch is CancellationError { }
        catch { self.error = error.localizedDescription }
    }

    private func resolveOwnedParts(_ parts: [SeerrTitle]) async {
        guard let jellyfinAPI = session.api else { return }
        var matches: [Int: MediaItem] = [:]
        await withTaskGroup(of: (Int, MediaItem?).self) { group in
            for part in parts {
                let status = part.mediaInfo?.status(is4k: false) ?? 1
                let status4k = part.mediaInfo?.status(is4k: true) ?? 1
                guard status == 5 || status == 4 || status4k == 5 || status4k == 4 else { continue }
                group.addTask {
                    let item = await jellyfinAPI.resolveSeerrMedia(mediaInfo: part.mediaInfo, tmdbID: part.id, kind: .movie)
                    return (part.id, item)
                }
            }
            for await (id, item) in group {
                if let item { matches[id] = item }
            }
        }
        guard !Task.isCancelled else { return }
        resolvedItems = matches
    }

    private func requestAllMissing() async {
        guard !api.isSimulatorPreview else { return }
        let targets = missingRequestable
        guard !targets.isEmpty else { return }
        requestingAll = true
        error = nil
        statusMessage = nil
        defer { requestingAll = false }
        var sent = 0
        var firstError: String?
        for target in targets {
            do {
                _ = try await api.create(title: target, kind: .movie, seasons: [], is4k: false, user: user)
                sent += 1
            } catch is CancellationError {
                return
            } catch {
                if firstError == nil { firstError = error.localizedDescription }
            }
        }
        if sent > 0 {
            ReelHaptics.success()
            statusMessage = sent == 1 ? "Requested 1 missing movie." : "Requested \(sent) missing movies."
        }
        if let firstError {
            error = firstError
        }
        await load()
    }
}

// MARK: - Cast & Crew Person View

struct SeerrPersonView: View {
    let personID: Int
    let initialName: String
    let initialProfilePath: String?
    let api: SeerrAPI
    let user: SeerrUser
    let accountID: String

    @Environment(\.foldCrease) private var foldCrease
    @Environment(\.onFoldable) private var onFoldable
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var person: SeerrPersonDetail?
    @State private var credits: SeerrPersonCredits?
    @State private var filter = "All"
    @State private var bioExpanded = false
    @State private var loading = true
    @State private var error: String?

    private var filmography: [SeerrTitle] {
        var seen = Set<String>()
        var combined: [SeerrTitle] = []
        for entry in (credits?.cast ?? []) + (credits?.crew ?? []) {
            guard entry.kind != nil, seen.insert(entry.listingID).inserted else { continue }
            combined.append(entry)
        }
        let filtered: [SeerrTitle]
        switch filter {
        case "Movies": filtered = combined.filter { $0.kind == .movie }
        case "Series": filtered = combined.filter { $0.kind == .tv }
        default: filtered = combined
        }
        return filtered.sorted { lhs, rhs in
            let lYear = Int(lhs.year) ?? 0
            let rYear = Int(rhs.year) ?? 0
            if lYear != rYear { return lYear > rYear }
            return (lhs.voteAverage ?? 0) > (rhs.voteAverage ?? 0)
        }
    }

    var body: some View {
        GeometryReader { geometry in
            let spread = FoldSpread(crease: foldCrease, in: geometry.frame(in: .global))
            let margin = AdaptiveLayout.margin(regular: horizontalSizeClass == .regular, width: geometry.size.width)
            if let spread, !dynamicTypeSize.isAccessibilitySize {
                let leftWidth = max(0, spread.leadingWidth - FoldSpread.gutter)
                let rightWidth = max(0, geometry.size.width - spread.trailingStart - FoldSpread.gutter)
                let creaseGap = spread.crease.width + 2 * FoldSpread.gutter
                let compactPage = leftWidth < 360
                let rightContentWidth = max(0, rightWidth - margin)
                let rightGrid = PosterGrid.resolve(
                    availableWidth: rightContentWidth,
                    margin: 0,
                    minimum: 128,
                    spacing: 14,
                    single: false,
                    spread: nil
                )
                HStack(alignment: .top, spacing: 0) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 20) {
                            personProfileSection(portraitSize: compactPage ? 88 : 104, compactPage: compactPage)

                            if !loading || credits != nil {
                                VStack(alignment: .leading, spacing: 10) {
                                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                                        Text("Filter credits")
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(Color.reelText)
                                        Spacer(minLength: 0)
                                        Text("\(filmography.count) \(filmography.count == 1 ? "credit" : "credits")")
                                            .font(.caption)
                                            .monospacedDigit()
                                            .foregroundStyle(Color.reelMuted)
                                    }
                                    WrapLayout(spacing: 8, lineSpacing: 8) {
                                        personFilterPills
                                    }
                                }
                                .padding(14)
                                .background(Color.reelSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.reelHairline, lineWidth: 1))
                            }
                        }
                        .padding(.leading, margin)
                        .padding(.trailing, 0)
                        .padding(.vertical, 20)
                    }
                    .frame(width: leftWidth)
                    .clipped()
                    .refreshable { await load() }

                    Color.clear.frame(width: creaseGap)

                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            if loading && credits == nil {
                                ProgressView("Loading filmography…")
                                    .frame(maxWidth: .infinity, minHeight: 220)
                            } else if let error, credits == nil {
                                FailureView(message: error) { Task { await load() } }
                                    .frame(maxWidth: .infinity)
                            } else if filmography.isEmpty {
                                ContentUnavailableView("No credits found", systemImage: "film")
                                    .frame(maxWidth: .infinity, minHeight: 220)
                            } else {
                                Text(filter == "All" ? "Filmography" : filter)
                                    .font(.title3.weight(.bold))
                                    .tracking(-0.3)
                                    .foregroundStyle(Color.reelText)

                                LazyVGrid(columns: rightGrid.columns(spacing: 14), alignment: .leading, spacing: 20) {
                                    ForEach(filmography, id: \.listingID) { credit in
                                        NavigationLink {
                                            SeerrDetailView(initial: credit, api: api, user: user, accountID: accountID)
                                        } label: {
                                            SeerrPosterCard(
                                                title: credit,
                                                accountID: accountID,
                                                width: rightGrid.width,
                                                subtitleOverride: creditSubtitle(credit)
                                            )
                                        }
                                        .buttonStyle(ReelCardButtonStyle())
                                    }
                                }
                            }
                        }
                        .padding(.leading, 0)
                        .padding(.trailing, margin)
                        .padding(.vertical, 20)
                    }
                    .frame(width: rightWidth)
                    .clipped()
                    .refreshable { await load() }
                }
            } else {
                let pageWidth = spread.map { $0.leadingWidth - FoldSpread.gutter }
                let minimum: CGFloat = horizontalSizeClass == .regular
                    ? (spread == nil && onFoldable ? 136 : 156)
                    : 144
                let grid = PosterGrid.resolve(
                    availableWidth: geometry.size.width,
                    margin: margin,
                    minimum: minimum,
                    spacing: 16,
                    single: false,
                    spread: spread
                )
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        personProfileSection(portraitSize: 104, compactPage: false)
                            .padding(.leading, margin)
                            .padding(.trailing, spread == nil ? margin : 0)
                            .frame(width: pageWidth, alignment: .leading)
                            .frame(maxWidth: .infinity, alignment: .leading)

                        if loading && credits == nil {
                            ProgressView("Loading filmography…")
                                .frame(width: pageWidth)
                                .frame(maxWidth: .infinity, minHeight: 180, alignment: pageWidth == nil ? .center : .leading)
                        } else if let error, credits == nil {
                            FailureView(message: error) { Task { await load() } }
                                .frame(width: pageWidth)
                                .frame(maxWidth: .infinity, alignment: pageWidth == nil ? .center : .leading)
                        } else {
                            HStack(spacing: 8) {
                                personFilterPills
                                Spacer(minLength: 0)
                                Text("\(filmography.count) \(filmography.count == 1 ? "credit" : "credits")")
                                    .font(.caption)
                                    .monospacedDigit()
                                    .foregroundStyle(Color.reelMuted)
                            }
                            .padding(.leading, margin)
                            .padding(.trailing, spread == nil ? margin : 0)
                            .frame(width: pageWidth, alignment: .leading)
                            .frame(maxWidth: .infinity, alignment: .leading)

                            if filmography.isEmpty {
                                ContentUnavailableView("No credits found", systemImage: "film")
                                    .frame(width: pageWidth)
                                    .frame(maxWidth: .infinity, minHeight: 180, alignment: pageWidth == nil ? .center : .leading)
                            } else {
                                LazyVGrid(columns: grid.columns(spacing: 16), alignment: .leading, spacing: 22) {
                                    ForEach(filmography, id: \.listingID) { credit in
                                        NavigationLink {
                                            SeerrDetailView(initial: credit, api: api, user: user, accountID: accountID)
                                        } label: {
                                            SeerrPosterCard(
                                                title: credit,
                                                accountID: accountID,
                                                width: grid.width,
                                                subtitleOverride: creditSubtitle(credit)
                                            )
                                        }
                                        .buttonStyle(ReelCardButtonStyle())
                                    }
                                }
                                .padding(.leading, grid.leadingInset)
                                .padding(.horizontal, margin)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                    .padding(.vertical, 20)
                }
                .refreshable { await load() }
            }
        }
        .reelCanvas()
        .navigationTitle(person?.name ?? initialName)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func personProfileSection(portraitSize: CGFloat, compactPage: Bool) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top, spacing: compactPage ? 14 : 18) {
                SeerrArtwork(
                    path: person?.profilePath ?? initialProfilePath,
                    accountID: accountID,
                    placeholderSymbol: "person.fill"
                )
                .frame(width: portraitSize, height: portraitSize)
                .clipShape(Circle())
                .overlay(Circle().strokeBorder(Color.reelHairlineStrong, lineWidth: 1))

                VStack(alignment: .leading, spacing: 6) {
                    Text(person?.name ?? initialName)
                        .font(compactPage ? .title3.bold() : .title2.bold())
                        .foregroundStyle(Color.reelText)
                    if let dept = person?.knownForDepartment, !dept.isEmpty {
                        Text(dept)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Color.reelBlue)
                    }
                    if let place = person?.placeOfBirth, !place.isEmpty {
                        Text(place)
                            .font(.caption)
                            .foregroundStyle(Color.reelMuted)
                    }
                    if let birthday = person?.birthday, !birthday.isEmpty {
                        Text("Born \(birthday)")
                            .font(.caption)
                            .foregroundStyle(Color.reelMuted)
                    }
                }
                Spacer(minLength: 0)
            }

            if let bio = person?.biography, !bio.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(bio)
                        .font(.subheadline)
                        .foregroundStyle(Color.reelText.opacity(0.84))
                        .lineLimit(bioExpanded ? nil : 4)
                        .lineSpacing(3)
                    Button(bioExpanded ? "Show less" : "Read more") {
                        bioExpanded.toggle()
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.reelBlue)
                }
                .frame(maxWidth: 680, alignment: .leading)
            }
        }
    }

    private var personFilterPills: some View {
        ForEach(["All", "Movies", "Series"], id: \.self) { option in
            let selected = filter == option
            Button {
                ReelHaptics.selection()
                filter = option
            } label: {
                Text(option)
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 14)
                    .frame(minHeight: 36)
                    .foregroundStyle(selected ? Color.reelBackground : Color.reelText)
                    .background(selected ? Color.reelBlue : Color.reelFill, in: Capsule())
            }
            .buttonStyle(.plain)
        }
    }

    private func creditSubtitle(_ credit: SeerrTitle) -> String {
        let role = (credit.character?.isEmpty == false) ? credit.character : credit.job
        return [credit.year, role].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func load() async {
        loading = true
        error = nil
        defer { loading = false }
        do {
            async let detailTask = try? api.person(id: personID)
            let creditsResult = try await api.personCredits(id: personID)
            let personResult = await detailTask
            try Task.checkCancellation()
            person = personResult
            credits = creditsResult
        } catch is CancellationError { }
        catch { self.error = error.localizedDescription }
    }
}

// MARK: - Report an Issue Sheet (Shared by SeerrDetail, DetailView, PlayerStreamControls)

struct SeerrReportIssueSheet: View {
    let titleName: String
    let kind: SeerrMediaKind
    let api: SeerrAPI
    let initialMediaID: Int?
    let tmdbID: Int?
    let initialSeason: Int
    let initialEpisode: Int
    var onSubmitted: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var resolvedMediaID: Int?
    @State private var resolving = false
    @State private var issueType: SeerrIssueType = .video
    @State private var message = ""
    @State private var problemSeason: Int
    @State private var problemEpisode: Int
    @State private var submitting = false
    @State private var error: String?
    @State private var submitted = false

    init(
        titleName: String,
        kind: SeerrMediaKind,
        api: SeerrAPI,
        mediaID: Int? = nil,
        tmdbID: Int? = nil,
        problemSeason: Int = 0,
        problemEpisode: Int = 0,
        onSubmitted: (() -> Void)? = nil
    ) {
        self.titleName = titleName
        self.kind = kind
        self.api = api
        self.initialMediaID = mediaID
        self.tmdbID = tmdbID
        self.initialSeason = max(0, problemSeason)
        self.initialEpisode = max(0, problemEpisode)
        self.onSubmitted = onSubmitted
        _resolvedMediaID = State(initialValue: mediaID)
        _problemSeason = State(initialValue: max(0, problemSeason))
        _problemEpisode = State(initialValue: max(0, problemEpisode))
    }

    private var activeMediaID: Int? {
        if let id = resolvedMediaID, id > 0 { return id }
        return nil
    }

    private var canSubmit: Bool {
        !api.isSimulatorPreview && !submitting && !resolving && activeMediaID != nil
            && !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 12) {
                        Image(systemName: kind == .movie ? "film" : "tv")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(Color.reelBlue)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(titleName)
                                .font(.headline)
                                .foregroundStyle(Color.reelText)
                            if kind == .tv && problemSeason > 0 {
                                Text(problemEpisode > 0 ? "Season \(problemSeason) · Episode \(problemEpisode)" : "Season \(problemSeason)")
                                    .font(.caption)
                                    .foregroundStyle(Color.reelBlue)
                            } else {
                                Text(kind.label)
                                    .font(.caption)
                                    .foregroundStyle(Color.reelMuted)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
                .listRowBackground(Color.reelSurface)

                if resolving {
                    Section {
                        HStack(spacing: 12) {
                            ProgressView()
                            Text("Matching title on Seerr…")
                                .font(.subheadline)
                                .foregroundStyle(Color.reelMuted)
                        }
                    }
                    .listRowBackground(Color.reelSurface)
                } else if activeMediaID == nil {
                    Section {
                        Text("This title isn’t tracked on your Seerr server yet, so an issue can’t be filed here.")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                    .listRowBackground(Color.reelSurface)
                }

                Section("Issue category") {
                    WrapLayout(spacing: 8, lineSpacing: 8) {
                        ForEach(SeerrIssueType.allCases) { choice in
                            let selected = issueType == choice
                            Button {
                                ReelHaptics.selection()
                                issueType = choice
                            } label: {
                                Label(choice.label, systemImage: choice.symbol)
                                    .font(.subheadline.weight(.semibold))
                                    .padding(.horizontal, 12)
                                    .frame(minHeight: 38)
                                    .foregroundStyle(selected ? Color.reelBackground : Color.reelText)
                                    .background(selected ? Color.reelBlue : Color.reelFill, in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("seerrIssueType-\(choice.rawValue)")
                        }
                    }
                    .padding(.vertical, 4)
                }
                .listRowBackground(Color.reelSurface)

                if kind == .tv {
                    Section("Affected episode (optional)") {
                        Stepper("Season: \(problemSeason == 0 ? "All" : "\(problemSeason)")", value: $problemSeason, in: 0...99)
                        if problemSeason > 0 {
                            Stepper("Episode: \(problemEpisode == 0 ? "All" : "\(problemEpisode)")", value: $problemEpisode, in: 0...999)
                        }
                    }
                    .listRowBackground(Color.reelSurface)
                }

                Section("Details") {
                    ZStack(alignment: .topLeading) {
                        if message.isEmpty {
                            Text(issueType.prompt)
                                .font(.subheadline)
                                .foregroundStyle(Color.reelTertiary)
                                .padding(.top, 8)
                                .padding(.leading, 4)
                        }
                        TextEditor(text: $message)
                            .frame(minHeight: 110)
                            .scrollContentBackground(.hidden)
                            .accessibilityIdentifier("seerrIssueMessage")
                    }
                }
                .listRowBackground(Color.reelSurface)

                if api.isSimulatorPreview {
                    Section {
                        Label("Simulator preview · submitting issues is disabled for real servers.", systemImage: "eye")
                            .font(.footnote)
                            .foregroundStyle(Color.reelBlue)
                    }
                    .listRowBackground(Color.reelSurface)
                }

                if let error {
                    Section {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                    .listRowBackground(Color.reelSurface)
                }

                if submitted {
                    Section {
                        Label("Issue sent to Seerr.", systemImage: "checkmark.circle.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.reelBlue)
                    }
                    .listRowBackground(Color.reelSurface)
                }

                Section {
                    Button {
                        Task { await submit() }
                    } label: {
                        HStack {
                            if submitting { ProgressView() }
                            Label(submitting ? "Sending…" : "Submit issue", systemImage: "paperplane.fill")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .disabled(!canSubmit)
                    .accessibilityIdentifier("seerrIssueSubmit")
                }
                .listRowBackground(Color.reelSurface)
            }
            .scrollContentBackground(.hidden)
            .background(Color.reelBackground)
            .navigationTitle("Report an issue")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .toolbarMinimizationBehavior(.never, for: .navigationBar)
        }
        .clearOfCrease()
        .preferredColorScheme(.dark)
        .task { await resolveMediaIfNeeded() }
    }

    private func resolveMediaIfNeeded() async {
        guard resolvedMediaID == nil, let tmdbID, tmdbID > 0 else { return }
        resolving = true
        defer { resolving = false }
        if let detail = try? await api.detail(id: tmdbID, kind: kind), let id = detail.mediaInfo?.id, id > 0 {
            resolvedMediaID = id
        }
    }

    private func submit() async {
        guard let mediaID = activeMediaID, canSubmit else { return }
        submitting = true
        error = nil
        defer { submitting = false }
        do {
            _ = try await api.createIssue(
                mediaID: mediaID,
                type: issueType,
                message: message,
                problemSeason: kind == .tv ? problemSeason : 0,
                problemEpisode: kind == .tv && problemSeason > 0 ? problemEpisode : 0
            )
            ReelHaptics.success()
            submitted = true
            onSubmitted?()
            try? await Task.sleep(for: .milliseconds(650))
            dismiss()
        } catch is CancellationError { }
        catch { self.error = error.localizedDescription }
    }
}

// MARK: - Issue Detail & Comments Thread

struct SeerrIssueDetailView: View {
    let initialIssue: SeerrIssue
    let api: SeerrAPI
    let user: SeerrUser
    let accountID: String
    var embeddedInSplitView: Bool = false
    var onChanged: (() -> Void)? = nil

    @Environment(\.foldCrease) private var foldCrease
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var issue: SeerrIssue
    @State private var title: SeerrTitle?
    @State private var replyText = ""
    @State private var busy = false
    @State private var error: String?

    init(issue: SeerrIssue, api: SeerrAPI, user: SeerrUser, accountID: String, embeddedInSplitView: Bool = false, onChanged: (() -> Void)? = nil) {
        self.initialIssue = issue
        self.api = api
        self.user = user
        self.accountID = accountID
        self.embeddedInSplitView = embeddedInSplitView
        self.onChanged = onChanged
        _issue = State(initialValue: issue)
    }

    var body: some View {
        Group {
            if embeddedInSplitView {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        issueSummarySection(compact: true)
                        issueThreadSection
                    }
                    .padding(16)
                }
                .reelCanvas()
            } else {
                GeometryReader { geometry in
                    let spread = FoldSpread(crease: foldCrease, in: geometry.frame(in: .global))
                    let margin = AdaptiveLayout.margin(regular: horizontalSizeClass == .regular, width: geometry.size.width)
                    if let spread, !dynamicTypeSize.isAccessibilitySize {
                        let leftWidth = max(0, spread.leadingWidth - FoldSpread.gutter)
                        let rightWidth = max(0, geometry.size.width - spread.trailingStart - FoldSpread.gutter)
                        let creaseGap = spread.crease.width + 2 * FoldSpread.gutter
                        HStack(alignment: .top, spacing: 0) {
                            ScrollView {
                                issueSummarySection(compact: leftWidth < 360)
                                    .padding(.leading, margin)
                                    .padding(.trailing, 0)
                                    .padding(.vertical, 20)
                            }
                            .frame(width: leftWidth)
                            .clipped()

                            Color.clear.frame(width: creaseGap)

                            ScrollView {
                                issueThreadSection
                                    .padding(.leading, 0)
                                    .padding(.trailing, margin)
                                    .padding(.vertical, 20)
                            }
                            .frame(width: rightWidth)
                            .clipped()
                        }
                    } else {
                        let pageWidth = spread.map { $0.leadingWidth - FoldSpread.gutter }
                        ScrollView {
                            VStack(alignment: .leading, spacing: 20) {
                                issueSummarySection(compact: false)
                                issueThreadSection
                            }
                            .padding(20)
                            .frame(width: pageWidth, alignment: .leading)
                            .frame(maxWidth: pageWidth == nil ? 760 : nil, alignment: .leading)
                            .frame(maxWidth: .infinity, alignment: pageWidth == nil ? .center : .leading)
                        }
                    }
                }
                .reelCanvas()
                .navigationTitle("Issue #\(issue.id)")
                .navigationBarTitleDisplayMode(.inline)
            }
        }
        .onChange(of: initialIssue) { _, updated in
            issue = updated
        }
        .task(id: initialIssue.id) {
            if let tmdbID = issue.media?.tmdbId, let kind = issue.media?.mediaType {
                title = try? await api.detail(id: tmdbID, kind: kind)
            }
        }
    }

    private func issueSummarySection(compact: Bool) -> some View {
        let posterWidth: CGFloat = compact ? 64 : 72
        return VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: compact ? 12 : 14) {
                SeerrArtwork(path: title?.posterPath, accountID: accountID)
                    .frame(width: posterWidth, height: posterWidth * 1.5)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 8) {
                    Text(title?.displayTitle ?? "Issue #\(issue.id)")
                        .font(compact ? .headline : .title3.bold())
                        .foregroundStyle(Color.reelText)
                        .fixedSize(horizontal: false, vertical: true)
                    WrapLayout(spacing: 6, lineSpacing: 6) {
                        SeerrGlassPill(
                            text: issue.statusLabel,
                            symbol: issue.isOpen ? "exclamationmark.circle.fill" : "checkmark.circle.fill",
                            tint: issue.isOpen ? .orange : SeerrStatusPalette.available
                        )
                        SeerrGlassPill(text: issue.type.label, symbol: issue.type.symbol, tint: Color.reelBlue)
                        if let scope = issue.scopeLabel {
                            SeerrGlassPill(text: scope, tint: Color.reelMuted)
                        }
                    }
                    if let reporter = issue.createdBy?.name {
                        Text("Reported by \(reporter)")
                            .font(.caption)
                            .foregroundStyle(Color.reelMuted)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .background(Color.reelSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.reelHairline, lineWidth: 1))

            if user.canManageIssues {
                Button {
                    Task { await toggleResolved() }
                } label: {
                    HStack {
                        if busy { ProgressView() }
                        Label(issue.isOpen ? "Mark as resolved" : "Reopen issue",
                              systemImage: issue.isOpen ? "checkmark.circle.fill" : "arrow.uturn.backward.circle")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(QuietButton())
                .disabled(busy || api.isSimulatorPreview)
                .accessibilityIdentifier("seerrIssueToggleResolve")
            }

            if let error {
                Text(error).font(.footnote).foregroundStyle(.orange)
            }
        }
    }

    private var issueThreadSection: some View {
        let comments = issue.comments ?? []
        return VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("Comments")
                        .font(.headline)
                        .foregroundStyle(Color.reelText)
                    Spacer(minLength: 0)
                    if !comments.isEmpty {
                        Text("\(comments.count)")
                            .font(.caption.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(Color.reelMuted)
                    }
                }

                if comments.isEmpty {
                    Text("No comments yet.")
                        .font(.subheadline)
                        .foregroundStyle(Color.reelMuted)
                } else {
                    ForEach(comments) { comment in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(comment.user?.name ?? "Seerr user")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Color.reelBlue)
                                Spacer()
                            }
                            Text(comment.message)
                                .font(.subheadline)
                                .foregroundStyle(Color.reelText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.reelSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.reelHairline, lineWidth: 1))
                    }
                }
            }

            if !api.isSimulatorPreview {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Add a comment")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.reelText)
                    TextField("Write a reply…", text: $replyText, axis: .vertical)
                        .lineLimit(2...5)
                        .padding(12)
                        .background(Color.reelSurfaceRaised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.reelHairline, lineWidth: 1))
                        .accessibilityIdentifier("seerrIssueReplyField")
                    Button {
                        Task { await sendComment() }
                    } label: {
                        Label("Post reply", systemImage: "paperplane")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(PrimaryButton())
                    .disabled(busy || replyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("seerrIssueReplySend")
                }
            } else {
                Label("Simulator preview · replies and status changes are read-only", systemImage: "eye")
                    .font(.caption)
                    .foregroundStyle(Color.reelBlue)
            }
        }
    }

    private func sendComment() async {
        let trimmed = replyText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !api.isSimulatorPreview else { return }
        busy = true
        error = nil
        defer { busy = false }
        do {
            issue = try await api.commentIssue(issueID: issue.id, message: trimmed)
            replyText = ""
            ReelHaptics.success()
            onChanged?()
        } catch is CancellationError { }
        catch { self.error = error.localizedDescription }
    }

    private func toggleResolved() async {
        guard user.canManageIssues, !api.isSimulatorPreview else { return }
        busy = true
        error = nil
        defer { busy = false }
        do {
            issue = try await api.setIssueResolved(issueID: issue.id, resolved: issue.isOpen, user: user)
            ReelHaptics.success()
            onChanged?()
        } catch is CancellationError { }
        catch { self.error = error.localizedDescription }
    }
}
