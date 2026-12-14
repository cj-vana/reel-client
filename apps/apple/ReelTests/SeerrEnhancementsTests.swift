import XCTest
import UIKit
@testable import Reel

final class SeerrEnhancementsTests: XCTestCase {

    // MARK: - SeerrDownloadStatus Progress & ETA Formatting

    func testDownloadStatusProgressClampingETAAndSummaryText() {
        let active = SeerrDownloadStatus(
            externalId: 42,
            title: "Horizon Signal (2026)",
            status: "downloading",
            size: 10_000_000_000,
            sizeLeft: 2_500_000_000,
            timeLeft: "01:14:30"
        )
        XCTAssertEqual(active.id, "dl-42")
        XCTAssertEqual(active.progress ?? -1, 0.75, accuracy: 0.0001)
        XCTAssertNotNil(active.formattedRemaining)
        XCTAssertTrue(active.formattedRemaining?.hasSuffix(" left") == true)
        XCTAssertEqual(active.formattedETA, "1h 14m left")
        XCTAssertTrue(active.summaryText.contains("75%"))
        XCTAssertTrue(active.summaryText.contains("1h 14m left"))

        let subMinute = SeerrDownloadStatus(size: 1000, sizeLeft: 50, timeLeft: "00:00:25")
        XCTAssertEqual(subMinute.progress ?? -1, 0.95, accuracy: 0.0001)
        XCTAssertEqual(subMinute.formattedETA, "<1m left")

        let minutesOnly = SeerrDownloadStatus(size: 1000, sizeLeft: 500, timeLeft: "00:18:00")
        XCTAssertEqual(minutesOnly.formattedETA, "18m left")

        let pastISO = Date(timeIntervalSinceNow: -60).ISO8601Format()
        let finishing = SeerrDownloadStatus(size: 1000, sizeLeft: 0, estimatedCompletionTime: pastISO, timeLeft: "00:00:00")
        XCTAssertEqual(finishing.progress ?? -1, 1.0, accuracy: 0.0001)
        XCTAssertNil(finishing.formattedRemaining)
        XCTAssertEqual(finishing.formattedETA, "Finishing…")

        let futureISO = Date(timeIntervalSinceNow: 3 * 3600 + 20 * 60).ISO8601Format()
        let futureDownload = SeerrDownloadStatus(estimatedCompletionTime: futureISO)
        XCTAssertTrue(futureDownload.formattedETA?.hasPrefix("3h ") == true)

        // Clamps oversized sizeLeft cleanly to 0 and rejects zero size.
        let clamped = SeerrDownloadStatus(size: 500, sizeLeft: 900)
        XCTAssertEqual(clamped.progress ?? -1, 0.0, accuracy: 0.0001)
        let invalid = SeerrDownloadStatus(status: "queued", size: 0, sizeLeft: 100)
        XCTAssertNil(invalid.progress)
        XCTAssertTrue(invalid.summaryText.contains("left") || invalid.summaryText == "Queued")

        let statusOnly = SeerrDownloadStatus(status: "queued")
        XCTAssertEqual(statusOnly.summaryText, "Queued")
    }

    // MARK: - SeerrUser Permissions

    func testSeerrUserAdminIssueAdvancedAndQueuePermissions() {
        let admin = SeerrUser(id: 1, username: "admin", permissions: 2)
        XCTAssertTrue(admin.isAdmin)
        XCTAssertTrue(admin.canManageRequests)
        XCTAssertTrue(admin.canAutoApprove)
        XCTAssertTrue(admin.canCreateIssues)
        XCTAssertTrue(admin.canManageIssues)
        XCTAssertTrue(admin.canViewIssues)
        XCTAssertTrue(admin.canRequestAdvanced)
        XCTAssertTrue(admin.canRequest(.movie, is4k: true))
        XCTAssertTrue(admin.canRequest(.tv, is4k: true))

        let viewer = SeerrUser(id: 2, username: "viewer", permissions: 32)
        XCTAssertFalse(viewer.isAdmin)
        XCTAssertFalse(viewer.canManageRequests)
        XCTAssertFalse(viewer.canAutoApprove)
        XCTAssertFalse(viewer.canCreateIssues)
        XCTAssertFalse(viewer.canManageIssues)
        XCTAssertFalse(viewer.canViewIssues)
        XCTAssertFalse(viewer.canRequestAdvanced)
        XCTAssertTrue(viewer.canRequest(.movie))
        XCTAssertFalse(viewer.canRequest(.movie, is4k: true))

        let issueCreator = SeerrUser(id: 3, permissions: 1_048_576)
        XCTAssertTrue(issueCreator.canCreateIssues)
        XCTAssertTrue(issueCreator.canViewIssues)
        XCTAssertFalse(issueCreator.canManageIssues)

        let issueManager = SeerrUser(id: 4, permissions: 4_194_304)
        XCTAssertTrue(issueManager.canCreateIssues)
        XCTAssertTrue(issueManager.canManageIssues)
        XCTAssertTrue(issueManager.canViewIssues)

        let advancedRequester = SeerrUser(id: 5, permissions: 2_097_152 | 32 | 128)
        XCTAssertTrue(advancedRequester.canRequestAdvanced)
        XCTAssertTrue(advancedRequester.canAutoApprove)
        XCTAssertFalse(advancedRequester.canManageRequests)

        let manager = SeerrUser(id: 6, permissions: 16)
        let pendingByViewer = SeerrRequest(id: 10, status: 1, requestedBy: viewer)
        let approvedByViewer = SeerrRequest(id: 11, status: 2, requestedBy: viewer)
        let failedByViewer = SeerrRequest(id: 12, status: 4, requestedBy: viewer)

        XCTAssertTrue(manager.canApproveOrDecline(pendingByViewer))
        XCTAssertFalse(manager.canApproveOrDecline(approvedByViewer))
        XCTAssertTrue(manager.canRetry(failedByViewer))
        XCTAssertFalse(manager.canRetry(pendingByViewer))
        XCTAssertTrue(manager.canCancel(pendingByViewer))
        XCTAssertFalse(viewer.canApproveOrDecline(pendingByViewer))
        XCTAssertFalse(viewer.canRetry(failedByViewer))
        XCTAssertTrue(viewer.canCancel(pendingByViewer))
    }

    // MARK: - SeerrRelatedVideo YouTube Key Validation

    func testRelatedVideoYouTubeValidationAndXSSRejection() {
        let byKey = SeerrRelatedVideo(key: "dQw4w9WgXcQ", name: "Official Trailer", type: "Trailer", site: "YouTube")
        XCTAssertEqual(byKey.validatedYouTubeKey, "dQw4w9WgXcQ")
        XCTAssertEqual(byKey.watchURL?.absoluteString, "https://www.youtube.com/watch?v=dQw4w9WgXcQ")
        XCTAssertEqual(byKey.embedURL?.absoluteString, "https://www.youtube-nocookie.com/embed/dQw4w9WgXcQ?autoplay=1&playsinline=1&rel=0")
        XCTAssertEqual(byKey.thumbnailURL?.absoluteString, "https://img.youtube.com/vi/dQw4w9WgXcQ/hqdefault.jpg")

        let byWatchURL = SeerrRelatedVideo(url: "https://www.youtube.com/watch?v=AbCdEf_1234", type: "Trailer")
        XCTAssertEqual(byWatchURL.validatedYouTubeKey, "AbCdEf_1234")

        let byShortURL = SeerrRelatedVideo(url: "https://youtu.be/XyZ-9876543", type: "Teaser")
        XCTAssertEqual(byShortURL.validatedYouTubeKey, "XyZ-9876543")

        // Reject XSS, path traversal, query injection, invalid lengths, and non-YouTube URLs.
        let unsafeCandidates: [SeerrRelatedVideo] = [
            SeerrRelatedVideo(url: "javascript:alert(1)"),
            SeerrRelatedVideo(key: "<script>alert(1)</script>"),
            SeerrRelatedVideo(key: "../etc/passwd"),
            SeerrRelatedVideo(key: "abc123&autoplay=1"),
            SeerrRelatedVideo(key: "short"),
            SeerrRelatedVideo(key: String(repeating: "a", count: 30)),
            SeerrRelatedVideo(url: "https://evil.example.com/embed/1234567890"),
            SeerrRelatedVideo(url: "https://vimeo.com/123456789")
        ]
        for candidate in unsafeCandidates {
            XCTAssertNil(candidate.validatedYouTubeKey, "Rejected candidate should produce nil key: \(candidate)")
            XCTAssertNil(candidate.watchURL)
            XCTAssertNil(candidate.embedURL)
            XCTAssertNil(candidate.thumbnailURL)
        }
    }

    // MARK: - SeerrTitle Certification, Runtime, Trailers & Release Countdown

    func testTitleCertificationRuntimeTrailersAndReleaseCountdown() {
        var movie = SeerrTitle(
            id: 101,
            mediaType: "movie",
            title: "Orbital Echo",
            runtime: 138,
            relatedVideos: [
                SeerrRelatedVideo(key: "clipKey12345", name: "Clip", type: "Clip"),
                SeerrRelatedVideo(key: "bad<xss>", name: "Invalid", type: "Trailer"),
                SeerrRelatedVideo(key: "teaserKey123", name: "Teaser", type: "Teaser"),
                SeerrRelatedVideo(key: "trailerKey12", name: "Main Trailer", type: "Trailer")
            ],
            releases: SeerrReleases(results: [
                .init(iso_3166_1: "GB", release_dates: [.init(certification: "12A")]),
                .init(iso_3166_1: "US", release_dates: [.init(certification: ""), .init(certification: "PG-13")])
            ])
        )
        XCTAssertEqual(movie.certification, "PG-13")
        XCTAssertEqual(movie.runtimeText, "2h 18m")
        XCTAssertEqual(movie.officialTrailers.map(\.validatedYouTubeKey), ["trailerKey12", "teaserKey123", "clipKey12345"])

        let series = SeerrTitle(
            id: 201,
            mediaType: "tv",
            name: "Night Watch",
            episodeRunTime: [48],
            contentRatings: SeerrContentRatings(results: [
                .init(iso_3166_1: "DE", rating: "16"),
                .init(iso_3166_1: "US", rating: "TV-MA")
            ])
        )
        XCTAssertEqual(series.certification, "TV-MA")
        XCTAssertEqual(series.runtimeText, "48m")

        // Fallback to non-US certification when US entry is missing.
        let nonUS = SeerrTitle(
            id: 202,
            mediaType: "tv",
            contentRatings: SeerrContentRatings(results: [.init(iso_3166_1: "GB", rating: "15")])
        )
        XCTAssertEqual(nonUS.certification, "15")

        // Release countdown formatting from fixed reference date.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let reference = calendar.date(from: DateComponents(year: 2026, month: 6, day: 1))!

        movie.releaseDate = "2026-06-02"
        XCTAssertEqual(movie.releaseCountdown(from: reference), "Tomorrow")

        movie.releaseDate = "2026-06-13"
        XCTAssertEqual(movie.releaseCountdown(from: reference), "In 12 days")

        movie.releaseDate = "2026-11-20"
        let farCountdown = movie.releaseCountdown(from: reference)
        XCTAssertNotNil(farCountdown)
        XCTAssertTrue(farCountdown?.contains("2026") == true)

        movie.releaseDate = "2026-06-01"
        XCTAssertNil(movie.releaseCountdown(from: reference))

        movie.releaseDate = "2025-01-15"
        XCTAssertNil(movie.releaseCountdown(from: reference))
    }

    // MARK: - SeerrDiscoverFilter Query Params

    func testDiscoverFilterQueryItemsAndSortMapping() {
        let defaultFilter = SeerrDiscoverFilter()
        XCTAssertFalse(defaultFilter.isActive)
        XCTAssertEqual(defaultFilter.queryItems(kind: .movie, page: 0), ["page": "1"])

        let movieFilter = SeerrDiscoverFilter(
            genreID: 878,
            minRating: 7.5,
            yearFrom: 2022,
            sortBy: .firstAirDateDesc,
            hideAvailable: true
        )
        XCTAssertTrue(movieFilter.isActive)
        let movieParams = movieFilter.queryItems(kind: .movie, page: 2)
        XCTAssertEqual(movieParams["page"], "2")
        XCTAssertEqual(movieParams["genre"], "878")
        XCTAssertEqual(movieParams["voteAverageGte"], "7.5")
        XCTAssertEqual(movieParams["primaryReleaseDateGte"], "2022-01-01")
        XCTAssertEqual(movieParams["sortBy"], "primary_release_date.desc")

        let tvFilter = SeerrDiscoverFilter(
            genreID: 18,
            minRating: 8.0,
            yearFrom: 2024,
            sortBy: .releaseDateDesc
        )
        let tvParams = tvFilter.queryItems(kind: .tv, page: 3)
        XCTAssertEqual(tvParams["page"], "3")
        XCTAssertEqual(tvParams["genre"], "18")
        XCTAssertEqual(tvParams["voteAverageGte"], "8.0")
        XCTAssertEqual(tvParams["firstAirDateGte"], "2024-01-01")
        XCTAssertEqual(tvParams["sortBy"], "first_air_date.desc")
    }

    // MARK: - SeerrMediaInfo.preferredJellyfinID Sanitization

    func testMediaInfoPreferredJellyfinIDSanitization() {
        let validPrimary = SeerrMediaInfo(jellyfinMediaId: "  abc123-def_456  ", jellyfinMediaId4k: "fallback4k")
        XCTAssertEqual(validPrimary.preferredJellyfinID, "abc123-def_456")

        let fallbackTo4k = SeerrMediaInfo(jellyfinMediaId: "../escape/path", jellyfinMediaId4k: "item_4k_99")
        XCTAssertEqual(fallbackTo4k.preferredJellyfinID, "item_4k_99")

        let rejectsUnsafe = [
            "../etc/passwd",
            "id with spaces",
            "id?query=1",
            "id/slash",
            "   ",
            String(repeating: "x", count: 257)
        ]
        for candidate in rejectsUnsafe {
            let info = SeerrMediaInfo(jellyfinMediaId: candidate, jellyfinMediaId4k: candidate)
            XCTAssertNil(info.preferredJellyfinID, "Unsafe Jellyfin ID must be rejected: \(candidate)")
        }
    }

    // MARK: - MediaItem ProviderIds & seerrKind Parsing

    func testMediaItemProviderIdsAndSeerrKindParsing() {
        let movie = MediaItem(
            Id: "m1",
            Name: "Starlight",
            Type: "Movie",
            ProviderIds: ["Tmdb": " 550 ", "Imdb": " tt0137523 ", "Tvdb": "999"]
        )
        XCTAssertEqual(movie.tmdbID, 550)
        XCTAssertEqual(movie.imdbID, "tt0137523")
        XCTAssertEqual(movie.tvdbID, 999)
        XCTAssertEqual(movie.seerrKind, .movie)

        let lowercaseTV = MediaItem(
            Id: "s1",
            Name: "Chronicle",
            Type: "Series",
            ProviderIds: ["tmdb": "1399", "imdb": "tt0944947", "tvdb": "121361"]
        )
        XCTAssertEqual(lowercaseTV.tmdbID, 1399)
        XCTAssertEqual(lowercaseTV.imdbID, "tt0944947")
        XCTAssertEqual(lowercaseTV.tvdbID, 121361)
        XCTAssertEqual(lowercaseTV.seerrKind, .tv)

        let episode = MediaItem(Id: "e1", Name: "Pilot", Type: "Episode", ProviderIds: ["TMDB": "2468"])
        XCTAssertEqual(episode.tmdbID, 2468)
        XCTAssertEqual(episode.seerrKind, .tv)

        let invalid = MediaItem(
            Id: "a1",
            Name: "Track",
            Type: "Audio",
            ProviderIds: ["Tmdb": "0", "Imdb": "   ", "Tvdb": "not-a-number"]
        )
        XCTAssertNil(invalid.tmdbID)
        XCTAssertNil(invalid.imdbID)
        XCTAssertNil(invalid.tvdbID)
        XCTAssertNil(invalid.seerrKind)
    }

    // MARK: - Suggested Seerr Server URL & Home Seerr Shelves

    @MainActor
    func testSuggestedServerURLAndHomeSeerrShelfPreferences() throws {
        XCTAssertEqual(
            SeerrStore.suggestedServerURL(from: URL(string: "http://192.168.1.50:8096")),
            "http://192.168.1.50:5055"
        )
        XCTAssertEqual(
            SeerrStore.suggestedServerURL(from: URL(string: "https://127.0.0.1:8920")),
            "https://127.0.0.1:5055"
        )
        XCTAssertEqual(
            SeerrStore.suggestedServerURL(from: URL(string: "https://media.example.com")),
            ""
        )

        let suiteName = "Reel.SeerrHomeTests." + UUID().uuidString
        defer { UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName) }
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let store = HomePreferencesStore(defaults: defaults)
        let account = "http://127.0.0.1:18766|seerr-home"

        // Disconnected: Seerr shelves are hidden automatically.
        let disconnectedVisible = store.config(for: account).visibleShelfIDs(seerrConnected: false)
        XCTAssertFalse(disconnectedVisible.contains(.seerrTrending))
        XCTAssertFalse(disconnectedVisible.contains(.seerrRequests))

        // Connected: both Seerr shelves appear by default.
        let connectedVisible = store.config(for: account).visibleShelfIDs(seerrConnected: true)
        XCTAssertTrue(connectedVisible.contains(.seerrTrending))
        XCTAssertTrue(connectedVisible.contains(.seerrRequests))

        // Hide seerrRequests and move seerrTrending to top; verify persistence and reset.
        store.setShelfIDVisible(.seerrRequests, visible: false, for: account)
        if let idx = store.config(for: account).effectiveShelfOrder.firstIndex(of: .seerrTrending) {
            store.moveShelfIDs(from: IndexSet(integer: idx), to: 0, for: account)
        }
        let reloaded = HomePreferencesStore(defaults: defaults)
        let updated = reloaded.config(for: account).visibleShelfIDs(seerrConnected: true)
        XCTAssertEqual(updated.first, .seerrTrending)
        XCTAssertFalse(updated.contains(.seerrRequests))

        reloaded.resetBuiltInShelves(for: account)
        XCTAssertEqual(reloaded.config(for: account).effectiveShelfOrder, HomeShelfID.allCases)
        XCTAssertTrue(reloaded.config(for: account).visibleShelfIDs(seerrConnected: true).contains(.seerrRequests))

        // Verify legacy v1 JSON without fullShelfOrder decodes cleanly.
        let legacyJSON = Data("""
        {"version":1,"shelfOrder":["recentMovies","continueWatching"],"hiddenShelves":["newEpisodes"],"pinnedShelves":[]}
        """.utf8)
        let decoded = try JSONDecoder().decode(HomeLayoutConfig.self, from: legacyJSON).normalized()
        XCTAssertEqual(decoded.shelfOrder.prefix(2), [.recentMovies, .continueWatching])
        XCTAssertTrue(decoded.hiddenShelves.contains(.newEpisodes))
        XCTAssertTrue(decoded.visibleShelfIDs(seerrConnected: true).contains(.seerrTrending))
    }

    func testSeerrArtworkCacheStoreRetrieveAndClear() {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4))
        let sample = renderer.image { ctx in
            UIColor.systemTeal.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        }
        let key = "unit-test-seerr-art-" + UUID().uuidString
        SeerrArtworkCache.shared.store(sample, forKey: key)
        XCTAssertNotNil(SeerrArtworkCache.shared.image(forKey: key))
        SeerrArtworkCache.shared.clear()
        XCTAssertNil(SeerrArtworkCache.shared.image(forKey: key))
    }
}
