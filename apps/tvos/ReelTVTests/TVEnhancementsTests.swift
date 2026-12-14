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
        XCTAssertEqual(store.orderedRows, [.resume, .movies, .next, .series, .episodes])
        store.moveDown(.resume)
        XCTAssertEqual(store.orderedRows, [.movies, .resume, .next, .series, .episodes])

        // Hide four rows, leaving one; hiding the last remaining visible row must be refused.
        for row in [TVHomeRow.resume, .next, .series, .episodes] {
            store.setHidden(row, hidden: true)
        }
        XCTAssertEqual(store.visibleRows, [.movies])
        XCTAssertFalse(store.canHide(.movies))
        store.setHidden(.movies, hidden: true)
        XCTAssertEqual(store.visibleRows, [.movies])

        // Reloading for same account restores custom order and hidden set.
        let reloaded = TVHomeLayoutStore(defaults: defaults)
        reloaded.activate(accountID: "acct-a")
        XCTAssertEqual(reloaded.orderedRows, [.movies, .resume, .next, .series, .episodes])
        XCTAssertEqual(reloaded.visibleRows, [.movies])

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
}
