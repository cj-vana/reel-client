import AVFoundation
import UIKit
import XCTest
@testable import ReelTV

@MainActor final class TVEnhancementsTests: XCTestCase {
    private func makeDefaults() throws -> (UserDefaults, String) {
        let suite = "TVEnhancementsTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        return (defaults, suite)
    }

    private func makeTestImage() -> UIImage {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8))
        return renderer.image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
    }

    func testDecodedImageCacheSyncClearsOnRevisionChange() {
        let cache = TVImageCache(totalCostLimit: 4 * 1024 * 1024, countLimit: 16)
        let firstRev = UUID(), secondRev = UUID()
        let image = makeTestImage()

        cache.sync(revision: firstRev)
        cache.store(image, forKey: "poster-1")
        XCTAssertNotNil(cache.image(forKey: "poster-1"))

        // Same revision keeps cached image.
        cache.sync(revision: firstRev)
        XCTAssertNotNil(cache.image(forKey: "poster-1"))

        // New session revision clears decoded images automatically.
        cache.sync(revision: secondRev)
        XCTAssertNil(cache.image(forKey: "poster-1"))

        cache.store(image, forKey: "poster-2")
        cache.clear()
        XCTAssertNil(cache.image(forKey: "poster-2"))
    }

    func testHomeLayoutReorderingHidingPersistenceAndIsolation() throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = TVHomeLayoutStore(defaults: defaults)
        store.activate(accountID: "acct-a")
        XCTAssertEqual(store.orderedRows, TVHomeRow.defaultOrder)
        XCTAssertTrue(store.isDefault)

        store.moveUp(.movies)
        XCTAssertEqual(store.orderedRows, [.resume, .movies, .next, .series, .episodes, .seerrTrending])
        store.moveDown(.resume)
        XCTAssertEqual(store.orderedRows, [.movies, .resume, .next, .series, .episodes, .seerrTrending])

        // Hide five rows, leaving one; hiding the last remaining visible row must be refused.
        for row in [TVHomeRow.resume, .next, .series, .episodes, .seerrTrending] {
            store.setHidden(row, hidden: true)
        }
        XCTAssertEqual(store.visibleRows, [.movies])
        XCTAssertFalse(store.canHide(.movies))
        store.setHidden(.movies, hidden: true)
        XCTAssertEqual(store.visibleRows, [.movies])

        // Reloading for same account restores custom order and hidden set.
        let reloaded = TVHomeLayoutStore(defaults: defaults)
        reloaded.activate(accountID: "acct-a")
        XCTAssertEqual(reloaded.orderedRows, [.movies, .resume, .next, .series, .episodes, .seerrTrending])
        XCTAssertEqual(reloaded.visibleRows, [.movies])

        // Legacy saved order without seerrTrending still appends the new shelf cleanly.
        let legacy = TVHomeLayoutPreferences(order: [.resume, .next, .movies, .series, .episodes], hidden: [])
        XCTAssertEqual(legacy.validated.order, TVHomeRow.defaultOrder)

        // Another account remains at defaults.
        reloaded.activate(accountID: "acct-b")
        XCTAssertEqual(reloaded.orderedRows, TVHomeRow.defaultOrder)
        XCTAssertTrue(reloaded.isDefault)

        // Clearing removes saved layout for that account.
        reloaded.clear(accountID: "acct-a")
        reloaded.activate(accountID: "acct-a")
        XCTAssertTrue(reloaded.isDefault)
    }

    func testLocalServerValidationLanFirstAndRemoteFallback() async throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let remote = URL(string: "https://media.example.com")!
        let account = Account(server: remote, token: "fixture-token", userID: "user-1", name: "Alex", serverName: "Home")
        let store = TVLocalServerStore(defaults: defaults)

        // Insecure public HTTP is rejected by JellyfinAPI.normalize.
        XCTAssertThrowsError(try store.setLocalURL("http://public.example.com:8096", for: account.id))

        // Without local URL configured, resolve returns primary immediately.
        let initial = await store.resolve(account: account) { _ in XCTFail("Probe should not run without local URL"); return false }
        XCTAssertEqual(initial, remote)
        XCTAssertEqual(store.routeState(for: account.id), .primary)

        // Save local .local address and probe reachable -> uses LAN.
        let saved = try store.setLocalURL("http://jellyfin.local:8096/", for: account.id)
        XCTAssertEqual(saved?.absoluteString, "http://jellyfin.local:8096")

        let lanResult = await store.resolve(account: account) { _ in true }
        XCTAssertEqual(lanResult.absoluteString, "http://jellyfin.local:8096")
        XCTAssertEqual(store.routeState(for: account.id), .localLAN)
        XCTAssertEqual(store.effectiveServer(for: account).absoluteString, "http://jellyfin.local:8096")

        // Probe unreachable -> falls back cleanly to remote URL.
        let fallbackResult = await store.resolve(account: account) { _ in false }
        XCTAssertEqual(fallbackResult, remote)
        XCTAssertEqual(store.routeState(for: account.id), .fallbackRemote)
        XCTAssertEqual(store.effectiveServer(for: account), remote)

        // Persistence across reload and clear on removal.
        let restored = TVLocalServerStore(defaults: defaults)
        XCTAssertEqual(restored.localURL(for: account.id)?.absoluteString, "http://jellyfin.local:8096")
        restored.clear(accountID: account.id)
        XCTAssertNil(restored.localURL(for: account.id))
    }

    func testIntroSkipMemoryPersistenceAndAccountClearing() throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let memory = TVIntroSkipMemory(defaults: defaults)
        XCTAssertFalse(memory.alwaysSkip(accountID: "acct-1", seriesID: "series-1"))
        XCTAssertTrue(memory.toggle(accountID: "acct-1", seriesID: "series-1"))
        XCTAssertTrue(memory.alwaysSkip(accountID: "acct-1", seriesID: "series-1"))
        XCTAssertFalse(memory.alwaysSkip(accountID: "acct-2", seriesID: "series-1"))
        memory.setAlwaysSkip(true, accountID: "acct-2", seriesID: "series-2")

        let reloaded = TVIntroSkipMemory(defaults: defaults)
        XCTAssertTrue(reloaded.alwaysSkip(accountID: "acct-1", seriesID: "series-1"))
        XCTAssertTrue(reloaded.alwaysSkip(accountID: "acct-2", seriesID: "series-2"))

        reloaded.clear(accountID: "acct-1")
        XCTAssertFalse(reloaded.alwaysSkip(accountID: "acct-1", seriesID: "series-1"))
        XCTAssertTrue(reloaded.alwaysSkip(accountID: "acct-2", seriesID: "series-2"))
    }

    func testABLoopStateMachineAndSwapBehavior() {
        var loop = TVABLoopState()
        XCTAssertFalse(loop.isActive)
        XCTAssertNil(loop.badgeText)

        loop.setA(12)
        XCTAssertFalse(loop.isActive)
        XCTAssertEqual(loop.badgeText, "Loop A 00:12 (set B)")

        loop.setB(25)
        XCTAssertTrue(loop.isActive)
        XCTAssertEqual(loop.badgeText, "Loop A 00:12 to B 00:25")
        XCTAssertNil(loop.loopTarget(at: 20))
        XCTAssertEqual(loop.loopTarget(at: 25), 12)
        XCTAssertEqual(loop.loopTarget(at: 26.2), 12)

        // Setting B before A swaps cleanly.
        loop.setA(40)
        loop.setB(10)
        XCTAssertEqual(loop.pointA, 10)
        XCTAssertEqual(loop.pointB, 40)
        XCTAssertTrue(loop.isActive)

        loop.clear()
        XCTAssertFalse(loop.hasAnyPoint)
        XCTAssertNil(loop.loopTarget(at: 50))
    }

    func testSubtitleStylePersistenceAndRules() throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertEqual(TVSubtitleStyle.load(defaults: defaults), .default)
        var style = TVSubtitleStyle()
        style.size = .large
        style.textColor = .yellow
        style.background = .solid
        style.edge = .uniform
        style.save(defaults: defaults)

        let restored = TVSubtitleStyle.load(defaults: defaults)
        XCTAssertEqual(restored, style)
        XCTAssertFalse(restored.isDefault)
        XCTAssertEqual(restored.textStyleRules().count, 1)
    }

    func testWebVTTParserAndTimingOffsetLookup() {
        let vtt = """
        WEBVTT

        1
        00:00:05.000 --> 00:00:08.500
        <i>Hello</i> &amp; welcome

        2
        01:02.000 --> 01:05.000 align:center
        Second line
        Continued
        """
        let cues = TVWebVTTParser.parse(vtt)
        XCTAssertEqual(cues.count, 2)
        XCTAssertEqual(cues[0].text, "Hello & welcome")
        XCTAssertEqual(cues[1].start, 62, accuracy: 0.001)
        XCTAssertEqual(cues[1].text, "Second line\nContinued")

        // In sync
        XCTAssertEqual(TVWebVTTParser.activeText(in: cues, at: 6.0, offsetSeconds: 0), "Hello & welcome")
        XCTAssertNil(TVWebVTTParser.activeText(in: cues, at: 9.0, offsetSeconds: 0))

        // Positive +1.5s offset delays subtitle appearance from [5.0, 8.5] to [6.5, 10.0]
        XCTAssertNil(TVWebVTTParser.activeText(in: cues, at: 6.0, offsetSeconds: 1.5))
        XCTAssertEqual(TVWebVTTParser.activeText(in: cues, at: 9.0, offsetSeconds: 1.5), "Hello & welcome")

        // Negative -1.0s offset advances subtitle appearance to [4.0, 7.5]
        XCTAssertEqual(TVWebVTTParser.activeText(in: cues, at: 4.5, offsetSeconds: -1.0), "Hello & welcome")
    }

    func testRemoteSubtitleDownloadBlockedInSimulatorPreview() async {
        let store = TVRemoteSubtitleStore()
        let api = JellyfinAPI(server: URL(string: "https://example.invalid")!, token: "qa-only", userID: "qa", deviceID: "tv-only")
        XCTAssertTrue(api.isSimulatorPreview)
        let option = TVRemoteSubtitleOption(Id: "sub-1", Name: "English", Format: "srt", ProviderName: "OpenSubtitles")
        let downloaded = await store.download(option, itemID: "movie-1", api: api)
        XCTAssertFalse(downloaded)
        XCTAssertEqual(store.error, ReelError.previewProtected.localizedDescription)
    }

    func testPlaybackStatsBitrateFormattingAndCapture() {
        XCTAssertEqual(TVPlaybackStats.formatBitrate(12_500_000), "12.5 Mbps")
        XCTAssertEqual(TVPlaybackStats.formatBitrate(640_000), "640 kbps")
        let controller = PlaybackController()
        let stats = TVPlaybackStats.capture(playback: controller)
        XCTAssertEqual(stats.rows.count, 7)
        XCTAssertEqual(stats.droppedFrames, 0)
    }

    func testRandomPickerAvoidsImmediateRepeat() {
        let first = MediaItem(Id: "a", Name: "Alpha")
        let second = MediaItem(Id: "b", Name: "Beta")
        XCTAssertNil(TVRandomPicker.pick(from: []))
        XCTAssertEqual(TVRandomPicker.pick(from: [first], excluding: "a")?.id, "a")
        for _ in 0..<10 {
            XCTAssertEqual(TVRandomPicker.pick(from: [first, second], excluding: "a")?.id, "b")
        }
    }

    func testSeerrVisibleModesRespectUserPermissions() {
        let regular = SeerrUser(id: 1, displayName: "Viewer", permissions: 32)
        XCTAssertEqual(
            TVSeerrMode.visibleModes(for: regular),
            [.discover, .movies, .series, .upcoming, .genres, .hubs, .myRequests]
        )

        let moderator = SeerrUser(id: 2, displayName: "Mod", permissions: 16)
        XCTAssertTrue(TVSeerrMode.visibleModes(for: moderator).contains(.manage))
        XCTAssertFalse(TVSeerrMode.visibleModes(for: moderator).contains(.issues))

        let reporter = SeerrUser(id: 3, displayName: "Reporter", permissions: 1_048_576)
        XCTAssertFalse(TVSeerrMode.visibleModes(for: reporter).contains(.manage))
        XCTAssertTrue(TVSeerrMode.visibleModes(for: reporter).contains(.issues))

        let admin = SeerrUser(id: 4, displayName: "Admin", permissions: 2)
        XCTAssertEqual(TVSeerrMode.visibleModes(for: admin), TVSeerrMode.allCases)
    }

    func testSeerrTitleFilteringAndStatusBadges() {
        let available = SeerrTitle(
            id: 10,
            mediaType: "movie",
            title: "Available Film",
            mediaInfo: SeerrMediaInfo(status: 5, status4k: 5)
        )
        let processing = SeerrTitle(
            id: 11,
            mediaType: "tv",
            name: "Processing Show",
            mediaInfo: SeerrMediaInfo(status: 3, status4k: 1)
        )
        let only4kPending = SeerrTitle(
            id: 12,
            mediaType: "movie",
            title: "Ultra Film",
            mediaInfo: SeerrMediaInfo(status: 1, status4k: 2)
        )
        let personEntry = SeerrTitle(id: 13, mediaType: "person", name: "Actor")
        let duplicate = SeerrTitle(id: 11, mediaType: "tv", name: "Processing Show")

        let all = TVSeerrHelpers.filterTitles([available, processing, only4kPending, personEntry, duplicate], hideAvailable: false)
        XCTAssertEqual(all.map(\.id), [10, 11, 12])

        let unowned = TVSeerrHelpers.filterTitles([available, processing, only4kPending, personEntry], hideAvailable: true)
        XCTAssertEqual(unowned.map(\.id), [11, 12])

        XCTAssertEqual(TVSeerrHelpers.primaryStatusBadge(for: available)?.label, "Available")
        XCTAssertEqual(TVSeerrHelpers.primaryStatusBadge(for: processing)?.label, "Processing")
        XCTAssertEqual(TVSeerrHelpers.primaryStatusBadge(for: only4kPending)?.label, "Pending")
        XCTAssertTrue(TVSeerrHelpers.has4kBadge(for: available))
        XCTAssertFalse(TVSeerrHelpers.has4kBadge(for: processing))
        XCTAssertTrue(TVSeerrHelpers.has4kBadge(for: only4kPending))
        XCTAssertTrue(TVSeerrHelpers.isAvailableInLibrary(available.mediaInfo))
        XCTAssertFalse(TVSeerrHelpers.isAvailableInLibrary(processing.mediaInfo))
    }

    func testSeerrHeroCandidateAndUpcomingMerge() {
        let noBackdrop = SeerrTitle(id: 1, mediaType: "movie", title: "Plain", overview: "Story")
        let availableHero = SeerrTitle(
            id: 2,
            mediaType: "movie",
            title: "Owned Hero",
            overview: "Already in library",
            backdropPath: "/owned.jpg",
            mediaInfo: SeerrMediaInfo(status: 5)
        )
        let freshHero = SeerrTitle(
            id: 3,
            mediaType: "tv",
            name: "Fresh Hero",
            overview: "Brand new series",
            backdropPath: "/fresh.jpg"
        )

        XCTAssertEqual(
            TVSeerrHelpers.heroCandidate(trending: [noBackdrop, availableHero], movies: [freshHero], series: [], hideAvailable: false)?.id,
            2
        )
        XCTAssertEqual(
            TVSeerrHelpers.heroCandidate(trending: [noBackdrop, availableHero], movies: [freshHero], series: [], hideAvailable: true)?.id,
            3
        )

        let laterMovie = SeerrTitle(id: 20, mediaType: "movie", title: "Later", releaseDate: "2027-08-15")
        let earlierSeries = SeerrTitle(id: 21, mediaType: "tv", name: "Sooner", firstAirDate: "2027-03-01")
        let undated = SeerrTitle(id: 22, mediaType: "movie", title: "TBD")
        let merged = TVSeerrHelpers.mergedUpcoming(movies: [laterMovie, undated], series: [earlierSeries], hideAvailable: false)
        XCTAssertEqual(merged.map(\.id), [21, 20, 22])
    }

    func testSeerrMissingSeasonsAndCollectionHelpers() {
        let jellyfinSeasons = [
            MediaItem(Id: "s0", Name: "Specials", IndexNumber: 0),
            MediaItem(Id: "s1", Name: "Season 1", IndexNumber: 1),
            MediaItem(Id: "s2", Name: "Season 2", IndexNumber: 2)
        ]
        let seerrShow = SeerrTitle(
            id: 99,
            mediaType: "tv",
            name: "Long Show",
            seasons: [
                SeerrSeason(seasonNumber: 0, name: "Specials"),
                SeerrSeason(seasonNumber: 1, name: "Season 1"),
                SeerrSeason(seasonNumber: 2, name: "Season 2"),
                SeerrSeason(seasonNumber: 3, name: "Season 3"),
                SeerrSeason(seasonNumber: 4, name: "Season 4")
            ],
            mediaInfo: SeerrMediaInfo(
                status: 4,
                seasons: [
                    SeerrSeason(seasonNumber: 3, status: 2)
                ]
            )
        )
        let missing = TVSeerrHelpers.missingSeasons(jellyfinSeasons: jellyfinSeasons, seerrTitle: seerrShow)
        XCTAssertEqual(missing.map(\.seasonNumber), [4])

        let collection = SeerrCollectionDetail(
            id: 500,
            name: "Trilogy",
            parts: [
                SeerrTitle(id: 501, mediaType: "movie", title: "Part 1", mediaInfo: SeerrMediaInfo(status: 5)),
                SeerrTitle(id: 502, mediaType: "movie", title: "Part 2", mediaInfo: SeerrMediaInfo(status: 2)),
                SeerrTitle(id: 503, mediaType: "movie", title: "Part 3", mediaInfo: SeerrMediaInfo(status: 1))
            ]
        )
        let missingParts = TVSeerrHelpers.missingCollectionParts(in: collection)
        XCTAssertEqual(missingParts.map(\.id), [503])
    }

    func testSeerrFilmographyKeyCrewAndCatalogSources() {
        let credits = SeerrPersonCredits(
            cast: [
                SeerrTitle(id: 1, mediaType: "movie", title: "Older", releaseDate: "2018-05-01", voteAverage: 7.2),
                SeerrTitle(id: 2, mediaType: "tv", name: "Newer", firstAirDate: "2024-09-10", voteAverage: 8.1)
            ],
            crew: [
                SeerrTitle(id: 2, mediaType: "tv", name: "Newer", firstAirDate: "2024-09-10", voteAverage: 8.1),
                SeerrTitle(id: 3, mediaType: "movie", title: "Middle", releaseDate: "2021-01-12", voteAverage: 6.5)
            ]
        )
        let combined = TVSeerrHelpers.combinedFilmography(from: credits)
        XCTAssertEqual(combined.map(\.id), [2, 3, 1])

        let crew = TVSeerrHelpers.keyCrew(from: SeerrCredits(cast: [], crew: [
            SeerrCrewMember(id: 7, name: "Director One", job: "Director"),
            SeerrCrewMember(id: 7, name: "Director One", job: "Writer"),
            SeerrCrewMember(id: 8, name: "Gaffer", job: "Lighting"),
            SeerrCrewMember(id: 9, name: "Showrunner", job: "Creator")
        ]))
        XCTAssertEqual(crew.map(\.id), [7, 9])

        let genreSource = TVSeerrCatalogSource.genre(
            kind: .movie,
            genre: SeerrGenreSliderItem(id: 878, name: "Science Fiction", backdrops: ["/scifi.jpg"])
        )
        XCTAssertEqual(genreSource.title, "Science Fiction")
        XCTAssertEqual(genreSource.subtitle, "Movie genre")
        XCTAssertEqual(genreSource.backdropURL?.absoluteString, "https://image.tmdb.org/t/p/w1280/scifi.jpg")

        let hubSource = TVSeerrCatalogSource.hub(SeerrCuratedHub.networks[0])
        XCTAssertEqual(hubSource.title, "Apple TV+")
        XCTAssertEqual(hubSource.kind, .tv)
        XCTAssertNil(hubSource.backdropURL)

        XCTAssertEqual(
            SeerrStore.suggestedServerURL(from: URL(string: "http://192.168.1.42:8096")),
            "http://192.168.1.42:5055"
        )
        XCTAssertEqual(
            SeerrStore.suggestedServerURL(from: URL(string: "https://media.example.com")),
            ""
        )
    }

    func testSeerrBrowseStorePreviewGuardsBlockMutations() async {
        let store = TVSeerrBrowseStore()
        let api = SeerrAPI(server: URL(string: "https://seerr.example.com")!, apiKey: "fixture-key")
        XCTAssertTrue(api.isSimulatorPreview)

        let admin = SeerrUser(id: 1, displayName: "Admin", permissions: 2)
        let pendingRequest = SeerrRequest(id: 101, status: 1, type: .movie, requestedBy: admin)
        let failedRequest = SeerrRequest(id: 102, status: 4, type: .movie, requestedBy: admin)
        let openIssue = SeerrIssue(id: 201, issueType: 1, status: 1)
        let seerrStore = SeerrStore()

        await store.cancelRequest(pendingRequest, api: api, user: admin, seerr: seerrStore)
        XCTAssertEqual(store.feedback, SeerrError.previewProtected.localizedDescription)

        await store.approveRequest(pendingRequest, api: api, user: admin, seerr: seerrStore)
        XCTAssertEqual(store.feedback, SeerrError.previewProtected.localizedDescription)

        await store.declineRequest(pendingRequest, api: api, user: admin, seerr: seerrStore)
        XCTAssertEqual(store.feedback, SeerrError.previewProtected.localizedDescription)

        await store.retryRequest(failedRequest, api: api, user: admin)
        XCTAssertEqual(store.feedback, SeerrError.previewProtected.localizedDescription)

        await store.toggleIssueResolved(openIssue, api: api, user: admin)
        XCTAssertEqual(store.feedback, SeerrError.previewProtected.localizedDescription)

        let commented = await store.commentOnIssue(openIssue, message: "Checking audio sync", api: api)
        XCTAssertFalse(commented)
        XCTAssertEqual(store.feedback, SeerrError.previewProtected.localizedDescription)
    }
}
