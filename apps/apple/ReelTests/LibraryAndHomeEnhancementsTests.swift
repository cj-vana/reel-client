import XCTest
@testable import Reel

@MainActor final class LibraryAndHomeEnhancementsTests: XCTestCase {
    private var suites: [String] = []
    private var tempDirs: [URL] = []

    override func tearDown() async throws {
        for suite in suites {
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        }
        suites.removeAll()
        for dir in tempDirs {
            try? FileManager.default.removeItem(at: dir)
        }
        tempDirs.removeAll()
        try await super.tearDown()
    }

    private func makeDefaults() throws -> UserDefaults {
        let name = "Reel.LibraryHomeTests." + UUID().uuidString
        suites.append(name)
        return try XCTUnwrap(UserDefaults(suiteName: name))
    }

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("reel-tests-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        tempDirs.append(dir)
        return dir
    }

    // MARK: - HomePreferencesStore & PinnedSmartShelf

    func testHomePreferencesDefaultOrderReorderHideAndResetPersistAcrossStores() throws {
        let defaults = try makeDefaults()
        let accountA = "http://127.0.0.1:18766|user-a"
        let accountB = "http://127.0.0.1:18766|user-b"

        let store = HomePreferencesStore(defaults: defaults)
        XCTAssertEqual(store.config(for: accountA).visibleShelves, HomeShelfKind.allCases)

        store.moveShelves(from: IndexSet(integer: 3), to: 0, for: accountA)
        store.setShelfVisible(.newEpisodes, visible: false, for: accountA)

        let expectedVisible: [HomeShelfKind] = [.recentSeries, .continueWatching, .upNext, .recentMovies]
        XCTAssertEqual(store.config(for: accountA).visibleShelves, expectedVisible)
        // Account B stays completely isolated.
        XCTAssertEqual(store.config(for: accountB).visibleShelves, HomeShelfKind.allCases)

        // Reloading from UserDefaults preserves order and hidden shelves.
        let reloaded = HomePreferencesStore(defaults: defaults)
        XCTAssertEqual(reloaded.config(for: accountA).visibleShelves, expectedVisible)
        XCTAssertTrue(reloaded.config(for: accountA).hiddenShelves.contains(.newEpisodes))

        // Pin a shelf, then reset built-in shelves: pins stay intact while built-ins return to defaults.
        let pin = PinnedSmartShelf(title: "Unwatched Sci-Fi", category: "Movies", genreID: "genre-scifi", genreName: "Sci-Fi", watchStatus: "Unwatched")
        reloaded.pin(pin, for: accountA)
        reloaded.resetBuiltInShelves(for: accountA)
        XCTAssertEqual(reloaded.config(for: accountA).visibleShelves, HomeShelfKind.allCases)
        XCTAssertEqual(reloaded.config(for: accountA).pinnedShelves.count, 1)

        reloaded.removeAccount(accountA)
        XCTAssertEqual(reloaded.config(for: accountA).pinnedShelves.count, 0)
    }

    func testHomeLayoutConfigNormalizesDuplicatesAndMissingShelves() {
        let broken = HomeLayoutConfig(
            shelfOrder: [.recentMovies, .recentMovies, .continueWatching],
            hiddenShelves: [.upNext],
            pinnedShelves: [
                PinnedSmartShelf(title: "Favorites", category: "Favorites"),
                PinnedSmartShelf(title: "Favorites Again", category: "Favorites")
            ]
        ).normalized()

        XCTAssertEqual(broken.shelfOrder.count, HomeShelfKind.allCases.count)
        XCTAssertEqual(Set(broken.shelfOrder), Set(HomeShelfKind.allCases))
        XCTAssertEqual(broken.shelfOrder.prefix(2), [.recentMovies, .continueWatching])
        XCTAssertEqual(broken.pinnedShelves.count, 1)
    }

    func testPinnedSmartShelfQueryParametersDestinationsAndSuggestedTitle() throws {
        let defaults = try makeDefaults()
        let store = HomePreferencesStore(defaults: defaults)
        let account = "http://127.0.0.1:18766|user-pins"

        let title = PinnedSmartShelf.suggestedTitle(
            category: "Movies",
            libraryName: "4K Films",
            genreName: "Drama",
            watchStatus: "Unwatched",
            favoritesOnly: true,
            parentName: nil
        )
        XCTAssertEqual(title, "Unwatched Favorite Drama 4K Films")

        let shelf = PinnedSmartShelf(
            title: title,
            category: "Movies",
            libraryID: "lib-4k",
            libraryName: "4K Films",
            genreID: "genre-drama",
            genreName: "Drama",
            watchStatus: "Unwatched",
            favoritesOnly: true,
            sort: .recentlyAdded,
            direction: .descending
        )
        let params = shelf.query.parameters(start: 0, limit: 18)
        XCTAssertEqual(params["parentId"], "lib-4k")
        XCTAssertEqual(params["genreIds"], "genre-drama")
        XCTAssertEqual(params["isPlayed"], "false")
        XCTAssertEqual(params["filters"], "IsFavorite")
        XCTAssertEqual(params["includeItemTypes"], "Movie")
        XCTAssertEqual(params["sortBy"], "DateCreated,SortName")

        store.pin(shelf, for: account)
        XCTAssertTrue(store.isPinned(signature: shelf.signature, for: account))
        XCTAssertEqual(store.config(for: account).homePinnedShelves.count, 1)
        XCTAssertEqual(store.config(for: account).sidebarPinnedShelves.count, 1)

        // Hide from Home, keep in Sidebar.
        store.setPinDestinations(id: shelf.id, home: false, sidebar: true, for: account)
        XCTAssertEqual(store.config(for: account).homePinnedShelves.count, 0)
        XCTAssertEqual(store.config(for: account).sidebarPinnedShelves.count, 1)

        // Turning off both destinations unpins cleanly.
        store.setPinDestinations(id: shelf.id, home: false, sidebar: false, for: account)
        XCTAssertFalse(store.isPinned(signature: shelf.signature, for: account))
        XCTAssertTrue(store.config(for: account).pinnedShelves.isEmpty)

        // Pinned collection uses BoxSet parent stub and symbol.
        let collection = PinnedSmartShelf(title: "Studio Ghibli", parentID: "box-1", parentType: "BoxSet")
        XCTAssertEqual(collection.parentStub?.id, "box-1")
        XCTAssertEqual(collection.subtitle, "Collection")
        XCTAssertEqual(collection.symbol, "rectangle.stack")
        XCTAssertEqual(collection.query.parameters(start: 0)["parentId"], "box-1")
    }

    // MARK: - AlphabetIndex

    func testAlphabetIndexBucketsStripArticlesHandleDiacriticsAndResolveNearest() {
        XCTAssertEqual(AlphabetIndex.bucket(for: "The Matrix"), "M")
        XCTAssertEqual(AlphabetIndex.bucket(for: "A Quiet Place"), "Q")
        XCTAssertEqual(AlphabetIndex.bucket(for: "An American Tail"), "A")
        XCTAssertEqual(AlphabetIndex.bucket(for: "2001: A Space Odyssey"), "#")
        XCTAssertEqual(AlphabetIndex.bucket(for: "Élite"), "E")
        XCTAssertEqual(AlphabetIndex.bucket(for: "   "), "#")

        let items = [
            MediaItem(Id: "1", Name: "2001", Type: "Movie"),
            MediaItem(Id: "2", Name: "Alien", Type: "Movie"),
            MediaItem(Id: "3", Name: "Amadeus", Type: "Movie"),
            MediaItem(Id: "4", Name: "The Matrix", Type: "Movie"),
            MediaItem(Id: "5", Name: "Zodiac", Type: "Movie")
        ]
        let anchors = AlphabetIndex.anchors(for: items)
        XCTAssertEqual(anchors["#"], "1")
        XCTAssertEqual(anchors["A"], "2") // First matching item wins.
        XCTAssertEqual(anchors["M"], "4")
        XCTAssertEqual(anchors["Z"], "5")

        let exact = AlphabetIndex.nearestAnchor(for: "M", in: anchors, direction: .ascending)
        XCTAssertEqual(exact?.letter, "M")
        XCTAssertEqual(exact?.listingID, "4")

        // Empty letter "L" resolves to nearest populated letter "M" when ascending.
        let nearest = AlphabetIndex.nearestAnchor(for: "L", in: anchors, direction: .ascending)
        XCTAssertEqual(nearest?.letter, "M")
        XCTAssertEqual(nearest?.listingID, "4")

        // Descending order reverses the rail.
        let descendingLetters = AlphabetIndex.orderedLetters(direction: .descending)
        XCTAssertEqual(descendingLetters.first, "Z")
        XCTAssertEqual(descendingLetters.last, "#")
    }

    // MARK: - Smart Offline Queue & Auto-Delete Watched Downloads

    func testNextUnwatchedEpisodesAndAutoDeleteWatchedDownloads() throws {
        let dir = try makeTempDir()
        let defaults = try makeDefaults()
        let downloads = Downloads(directory: dir, defaults: defaults)
        XCTAssertTrue(downloads.storageReady)
        XCTAssertFalse(downloads.autoDeleteWatched)

        let server = try XCTUnwrap(URL(string: "http://127.0.0.1:18766"))
        let account = Account(server: server, token: "fixture-token", userID: "user-1", name: "Alex", serverName: "Demo")
        let compatibleSource = MediaSource(
            Id: "src-1",
            Container: "mp4",
            MediaStreams: [
                MediaStream(Index: 0, Type: "Video", Codec: "h264"),
                MediaStream(Index: 1, Type: "Audio", Codec: "aac")
            ]
        )
        let mkvSource = MediaSource(
            Id: "src-2",
            Container: "mkv",
            MediaStreams: [
                MediaStream(Index: 0, Type: "Video", Codec: "h264"),
                MediaStream(Index: 1, Type: "Audio", Codec: "aac")
            ]
        )

        // Seed an already downloaded episode into the manifest to verify skipping and auto-delete.
        let ep1 = MediaItem(Id: "ep-1", Name: "Pilot", Type: "Episode", UserData: UserData(Played: true), MediaSources: [compatibleSource])
        let ep2 = MediaItem(Id: "ep-2", Name: "Second", Type: "Episode", UserData: UserData(Played: false), MediaSources: [compatibleSource])
        let ep3 = MediaItem(Id: "ep-3", Name: "Third", Type: "Episode", UserData: UserData(Played: false), MediaSources: [mkvSource])
        let ep4 = MediaItem(Id: "ep-4", Name: "Fourth", Type: "Episode", UserData: UserData(Played: false), MediaSources: [compatibleSource])
        let ep5 = MediaItem(Id: "ep-5", Name: "Fifth", Type: "Episode", UserData: UserData(Played: false), MediaSources: [compatibleSource])
        let ep6 = MediaItem(Id: "ep-6", Name: "Sixth", Type: "Episode", UserData: UserData(Played: false), MediaSources: [compatibleSource])

        let savedID = UUID()
        let savedFilename = savedID.uuidString + ".mp4"
        let savedFileURL = dir.appendingPathComponent(savedFilename)
        try Data("synthetic-video".utf8).write(to: savedFileURL)
        let savedEntry = DownloadedItem(id: savedID, accountID: account.id, item: Downloads.snapshot(ep2), filename: savedFilename, bytes: 15)
        try JSONEncoder().encode([savedEntry]).write(to: dir.appendingPathComponent("library.json"))
        downloads.recoverStorage()
        XCTAssertEqual(downloads.items.count, 1)

        // Default next 3 unwatched skips ep1 (played) and ep2 (already saved), returning ep3, ep4, ep5.
        let nextThree = downloads.nextUnwatchedEpisodes(from: [ep1, ep2, ep3, ep4, ep5, ep6], limit: 3, account: account)
        XCTAssertEqual(nextThree.map(\.id), ["ep-3", "ep-4", "ep-5"])

        // Compatible-only mode also skips ep3 (mkv), returning ep4, ep5, ep6.
        let compatibleThree = downloads.nextUnwatchedEpisodes(from: [ep1, ep2, ep3, ep4, ep5, ep6], limit: 3, account: account, compatibleOnly: true)
        XCTAssertEqual(compatibleThree.map(\.id), ["ep-4", "ep-5", "ep-6"])

        // Remote server is preview-protected in debug/simulator builds: downloadNextUnwatched queues nothing.
        let remoteURL = try XCTUnwrap(URL(string: "https://media.example.com"))
        let remoteAccount = Account(server: remoteURL, token: "fixture-token", userID: "user-1", name: "Alex", serverName: "Remote")
        let remoteAPI = JellyfinAPI(server: remoteURL, token: "fixture-token", userID: "user-1", deviceID: "dev-1")
        XCTAssertEqual(downloads.downloadNextUnwatched([ep4, ep5], count: 3, account: remoteAccount, api: remoteAPI, optimized: true), 0)

        // Auto-delete OFF: finishing ep2 keeps the file.
        XCTAssertFalse(downloads.removeIfAutoDeleteEnabled(accountID: account.id, itemID: ep2.id))
        XCTAssertEqual(downloads.items.count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: savedFileURL.path))

        // Auto-delete ON: finishing ep2 cleanly removes both the manifest row and file on disk.
        downloads.autoDeleteWatched = true
        XCTAssertTrue(downloads.removeIfAutoDeleteEnabled(accountID: account.id, itemID: ep2.id))
        XCTAssertTrue(downloads.items.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: savedFileURL.path))
    }

    // MARK: - External Player Handoff

    func testExternalPlayerHandoffValidatesPreviewGuardPathAndEncoding() throws {
        let loopback = try XCTUnwrap(URL(string: "http://127.0.0.1:18766"))
        let remote = try XCTUnwrap(URL(string: "https://jellyfin.example.com"))
        let loopbackAPI = JellyfinAPI(server: loopback, token: "fixture-token", userID: "u1", deviceID: "d1")
        let remoteAPI = JellyfinAPI(server: remote, token: "fixture-token", userID: "u1", deviceID: "d1")

        let movie = MediaItem(Id: "movie-42", Name: "Sample", Type: "Movie")
        let series = MediaItem(Id: "series-1", Name: "Show", Type: "Series")
        let channel = MediaItem(Id: "ch-1", Name: "News", Type: "TvChannel")
        let unsafeItem = MediaItem(Id: "../etc/passwd", Name: "Bad", Type: "Movie")
        let source = MediaSource(Id: "src-42")

        // Preview guard blocks remote servers in debug/simulator builds.
        XCTAssertNil(ExternalPlayerApp.directStreamURL(item: movie, source: source, api: remoteAPI))
        // Non-playable and unsafe IDs are rejected.
        XCTAssertNil(ExternalPlayerApp.directStreamURL(item: series, source: source, api: loopbackAPI))
        XCTAssertNil(ExternalPlayerApp.directStreamURL(item: channel, source: source, api: loopbackAPI))
        XCTAssertNil(ExternalPlayerApp.directStreamURL(item: unsafeItem, source: source, api: loopbackAPI))

        let streamURL = try XCTUnwrap(ExternalPlayerApp.directStreamURL(item: movie, source: source, api: loopbackAPI))
        XCTAssertEqual(streamURL.host, "127.0.0.1")
        XCTAssertTrue(streamURL.path.hasSuffix("/Videos/movie-42/stream"))

        let infuse = try XCTUnwrap(ExternalPlayerApp.infuse.handoffURL(for: streamURL))
        XCTAssertEqual(infuse.scheme, "infuse")
        XCTAssertTrue(infuse.absoluteString.hasPrefix("infuse://x-callback-url/play?url=http%3A%2F%2F127.0.0.1%3A18766"))
        XCTAssertFalse(infuse.absoluteString.contains("&ApiKey="), "Nested query separators must stay percent-encoded inside url parameter.")

        let vlc = try XCTUnwrap(ExternalPlayerApp.vlc.handoffURL(for: streamURL))
        XCTAssertEqual(vlc.scheme, "vlc-x-callback")
        XCTAssertTrue(vlc.absoluteString.hasPrefix("vlc-x-callback://x-callback-url/stream?url=http%3A%2F%2F127.0.0.1%3A18766"))

        let outplayer = try XCTUnwrap(ExternalPlayerApp.outplayer.handoffURL(for: streamURL))
        XCTAssertEqual(outplayer.scheme, "outplayer")
        XCTAssertTrue(outplayer.absoluteString.hasPrefix("outplayer://x-callback-url/play?url=http%3A%2F%2F127.0.0.1%3A18766"))

        // Non-HTTP(S) and credential-bearing URLs are rejected.
        XCTAssertNil(ExternalPlayerApp.infuse.handoffURL(for: URL(fileURLWithPath: "/tmp/video.mp4")))
        XCTAssertNil(ExternalPlayerApp.vlc.handoffURL(for: try XCTUnwrap(URL(string: "https://user:pass@example.com/v.mp4"))))
    }

    // MARK: - PersonDetailView Helpers

    func testPersonFilmographyDeduplicationAndInitials() {
        let items = [
            MediaItem(Id: "m1", Name: "Arrival", Type: "Movie"),
            MediaItem(Id: "m1", Name: "Arrival", Type: "Movie"),
            MediaItem(Id: "s1", Name: "Dark", Type: "Series"),
            MediaItem(Id: "e1", Name: "Secrets", Type: "Episode", SeriesId: "s1", SeriesName: "Dark"),
            MediaItem(Id: "e2", Name: "Guest Spot", Type: "Episode", SeriesId: "s2", SeriesName: "Anthology")
        ]
        let result = PersonDetailView.deduplicatedFilmography(items)
        XCTAssertEqual(result.map(\.id), ["m1", "s1", "e2"])

        XCTAssertEqual(PersonDetailView.initials("Quinn Varga"), "QV")
        XCTAssertEqual(PersonDetailView.initials("Zendaya"), "Z")
        XCTAssertEqual(PersonDetailView.initials("Helena Bonham Carter"), "HC")
    }

    // MARK: - Posture-Aware Library Header & Grid Resolution

    func testLibraryHeaderLayoutAndGridResolveFlatBookCompactAndAccessibility() throws {
        let bookLandscape = try XCTUnwrap(FoldSpread(crease: CGRect(x: 471, y: 0, width: 9, height: 669),
                                                     in: CGRect(x: 0, y: 0, width: 951, height: 669)))
        let bookPortrait = try XCTUnwrap(FoldSpread(crease: CGRect(x: 330, y: 0, width: 9, height: 951),
                                                    in: CGRect(x: 0, y: 0, width: 669, height: 951)))

        // Wide flat Duo and iPad share the single-row wideFlat header; book mode splits across the hinge.
        XCTAssertEqual(LibraryView.headerLayout(width: 951, spread: nil, splitActive: false, accessibility: false), .wideFlat)
        XCTAssertEqual(LibraryView.headerLayout(width: 669, spread: nil, splitActive: false, accessibility: false), .wideFlat)
        XCTAssertEqual(LibraryView.headerLayout(width: 951, spread: bookLandscape, splitActive: false, accessibility: false), .bookSpread)
        XCTAssertEqual(LibraryView.headerLayout(width: 669, spread: bookPortrait, splitActive: false, accessibility: false), .bookSpread)

        // Outer folded Duo, standard iPhone, and Split View left panes use the compact header.
        XCTAssertEqual(LibraryView.headerLayout(width: 466, spread: nil, splitActive: false, accessibility: false), .compact)
        XCTAssertEqual(LibraryView.headerLayout(width: 402, spread: nil, splitActive: false, accessibility: false), .compact)
        XCTAssertEqual(LibraryView.headerLayout(width: 455, spread: nil, splitActive: true, accessibility: false), .compact)
        XCTAssertEqual(LibraryView.headerLayout(width: 951, spread: bookLandscape, splitActive: true, accessibility: false), .compact)

        // Accessibility text sizes always take the stacked accessibility layout.
        XCTAssertEqual(LibraryView.headerLayout(width: 951, spread: nil, splitActive: false, accessibility: true), .accessibility)
        XCTAssertEqual(LibraryView.headerLayout(width: 951, spread: bookLandscape, splitActive: false, accessibility: true), .accessibility)

        // Poster density: 5 across on flat landscape Duo, 4 across on flat portrait Duo, 2+2 in Book Mode.
        let duoFlatLandscape = LibraryView.resolveGrid(
            size: CGSize(width: 951, height: 669), regular: true, onFoldable: true,
            margin: 40, single: false, spread: nil, accessibility: false
        )
        XCTAssertEqual(duoFlatLandscape.count, 5)
        XCTAssertNil(duoFlatLandscape.pageColumns)

        let duoFlatPortrait = LibraryView.resolveGrid(
            size: CGSize(width: 669, height: 951), regular: true, onFoldable: true,
            margin: 28, single: false, spread: nil, accessibility: false
        )
        XCTAssertEqual(duoFlatPortrait.count, 4)

        let duoBookLandscape = LibraryView.resolveGrid(
            size: CGSize(width: 951, height: 669), regular: true, onFoldable: true,
            margin: 40, single: false, spread: bookLandscape, accessibility: false
        )
        XCTAssertEqual(duoBookLandscape.count, 4)
        XCTAssertEqual(duoBookLandscape.pageColumns, 2)
        XCTAssertEqual(duoBookLandscape.pageGap ?? 0, 9 + 2 * FoldSpread.gutter, accuracy: 0.01)

        let duoBookPortrait = LibraryView.resolveGrid(
            size: CGSize(width: 669, height: 951), regular: true, onFoldable: true,
            margin: 28, single: false, spread: bookPortrait, accessibility: false
        )
        XCTAssertEqual(duoBookPortrait.count, 4)
        XCTAssertEqual(duoBookPortrait.pageColumns, 2)

        // Flat list mode renders 2 columns on wide flat Duo and falls back to 1 column at accessibility sizes.
        let duoFlatList = LibraryView.resolveGrid(
            size: CGSize(width: 951, height: 669), regular: true, onFoldable: true,
            margin: 40, single: true, spread: nil, accessibility: false
        )
        XCTAssertEqual(duoFlatList.count, 2)

        let duoAccessibilityList = LibraryView.resolveGrid(
            size: CGSize(width: 951, height: 669), regular: true, onFoldable: true,
            margin: 40, single: true, spread: nil, accessibility: true
        )
        XCTAssertEqual(duoAccessibilityList.count, 1)
    }
}
