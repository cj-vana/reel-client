import AVFoundation
import CoreMedia
import XCTest
@testable import Reel

final class PlayerEnhancementsTests: XCTestCase {

    // MARK: - Gesture routing & scrubber geometry

    func testTapZoneClassificationSplitsLeftCenterRight() {
        XCTAssertEqual(PlayerGestureRouter.classifyTap(x: 50, width: 400), .left)
        XCTAssertEqual(PlayerGestureRouter.classifyTap(x: 200, width: 400), .center)
        XCTAssertEqual(PlayerGestureRouter.classifyTap(x: 350, width: 400), .right)
        XCTAssertEqual(PlayerGestureRouter.classifyTap(x: 10, width: 0), .center)
    }

    func testDragClassificationIsolatesEdgeSwipesDismissAndConflicts() {
        // Inside dead zone returns nil so jitter does not lock an axis.
        XCTAssertNil(PlayerGestureRouter.classifyDrag(
            startX: 20, width: 400, translation: CGSize(width: 2, height: 8),
            isTabletop: false, isLocked: false, isScrubbing: false, isHoldingSpeed: false, isSheetShown: false
        ))

        // Left edge vertical swipe -> brightness; right edge -> volume; center down -> dismiss.
        XCTAssertEqual(PlayerGestureRouter.classifyDrag(
            startX: 40, width: 400, translation: CGSize(width: 4, height: -40),
            isTabletop: false, isLocked: false, isScrubbing: false, isHoldingSpeed: false, isSheetShown: false
        ), .brightness)
        XCTAssertEqual(PlayerGestureRouter.classifyDrag(
            startX: 360, width: 400, translation: CGSize(width: -5, height: 42),
            isTabletop: false, isLocked: false, isScrubbing: false, isHoldingSpeed: false, isSheetShown: false
        ), .volume)
        XCTAssertEqual(PlayerGestureRouter.classifyDrag(
            startX: 200, width: 400, translation: CGSize(width: 6, height: 48),
            isTabletop: false, isLocked: false, isScrubbing: false, isHoldingSpeed: false, isSheetShown: false
        ), .dismiss)

        // Center upward swipe or horizontal swipe is ignored.
        XCTAssertEqual(PlayerGestureRouter.classifyDrag(
            startX: 200, width: 400, translation: CGSize(width: 0, height: -48),
            isTabletop: false, isLocked: false, isScrubbing: false, isHoldingSpeed: false, isSheetShown: false
        ), .ignored)
        XCTAssertEqual(PlayerGestureRouter.classifyDrag(
            startX: 40, width: 400, translation: CGSize(width: 40, height: 10),
            isTabletop: false, isLocked: false, isScrubbing: false, isHoldingSpeed: false, isSheetShown: false
        ), .ignored)

        // Tabletop posture, screen lock, active scrubbing, 2x hold, and open sheets all block drag gestures.
        XCTAssertEqual(PlayerGestureRouter.classifyDrag(
            startX: 200, width: 400, translation: CGSize(width: 0, height: 60),
            isTabletop: true, isLocked: false, isScrubbing: false, isHoldingSpeed: false, isSheetShown: false
        ), .ignored)
        XCTAssertEqual(PlayerGestureRouter.classifyDrag(
            startX: 30, width: 400, translation: CGSize(width: 0, height: 60),
            isTabletop: false, isLocked: true, isScrubbing: false, isHoldingSpeed: false, isSheetShown: false
        ), .ignored)
        XCTAssertEqual(PlayerGestureRouter.classifyDrag(
            startX: 200, width: 400, translation: CGSize(width: 0, height: 60),
            isTabletop: false, isLocked: false, isScrubbing: true, isHoldingSpeed: false, isSheetShown: false
        ), .ignored)
        XCTAssertEqual(PlayerGestureRouter.classifyDrag(
            startX: 200, width: 400, translation: CGSize(width: 0, height: 60),
            isTabletop: false, isLocked: false, isScrubbing: false, isHoldingSpeed: true, isSheetShown: false
        ), .ignored)
        XCTAssertEqual(PlayerGestureRouter.classifyDrag(
            startX: 200, width: 400, translation: CGSize(width: 0, height: 60),
            isTabletop: false, isLocked: false, isScrubbing: false, isHoldingSpeed: false, isSheetShown: true
        ), .ignored)
    }

    func testNormalizedLevelAdjustmentAndDismissThresholds() {
        let raised = PlayerGestureRouter.adjustNormalizedValue(initial: 0.5, verticalDelta: -100, travelHeight: 400)
        XCTAssertGreaterThan(raised, 0.5)
        XCTAssertLessThanOrEqual(raised, 1.0)

        let maxed = PlayerGestureRouter.adjustNormalizedValue(initial: 0.9, verticalDelta: -600, travelHeight: 400)
        XCTAssertEqual(maxed, 1.0)

        let zeroed = PlayerGestureRouter.adjustNormalizedValue(initial: 0.1, verticalDelta: 600, travelHeight: 400)
        XCTAssertEqual(zeroed, 0.0)

        XCTAssertEqual(PlayerGestureRouter.dismissOffset(for: -40), 0)
        XCTAssertEqual(PlayerGestureRouter.dismissOffset(for: 100), 65, accuracy: 0.01)
        XCTAssertFalse(PlayerGestureRouter.shouldDismiss(translationY: 80, predictedEndY: 120))
        XCTAssertTrue(PlayerGestureRouter.shouldDismiss(translationY: 130, predictedEndY: 130))
        XCTAssertTrue(PlayerGestureRouter.shouldDismiss(translationY: 50, predictedEndY: 250))
    }

    func testPreviewGeometryNeverOverflowsNarrowOrWideTracks() {
        for width in [CGFloat(160), 210, 260, 390, 669, 951, 1180] {
            for fraction in [0.0, 0.1, 0.5, 0.9, 1.0] {
                let geom = PlayerGestureRouter.previewGeometry(trackWidth: width, fraction: fraction)
                XCTAssertGreaterThan(geom.thumbnailWidth, 100)
                XCTAssertGreaterThan(geom.thumbnailHeight, 50)
                if width >= geom.previewWidth {
                    XCTAssertGreaterThanOrEqual(geom.offsetX, -0.01, "width=\(width) fraction=\(fraction)")
                    XCTAssertLessThanOrEqual(geom.offsetX + geom.previewWidth, width + 0.01, "width=\(width) fraction=\(fraction)")
                } else {
                    XCTAssertEqual(geom.offsetX, (width - geom.previewWidth) / 2, accuracy: 0.01)
                }
            }
        }
    }

    // MARK: - Subtitle style & timing offset

    func testSubtitleStyleDefaultsReturnNilAndCustomProducesTextStyleRules() {
        XCTAssertTrue(SubtitleStylePreferences.systemDefault.isSystemDefault)
        XCTAssertNil(SubtitleStylePreferences.systemDefault.textStyleRules())

        var custom = SubtitleStylePreferences(sizePercent: 150, fontWeight: .bold, backgroundOpacity: 0.85, verticalStep: 1, customEnabled: true)
        XCTAssertFalse(custom.isSystemDefault)
        let rules = custom.textStyleRules()
        XCTAssertEqual(rules?.count, 1)
        let attrs = rules?.first?.textMarkupAttributes
        XCTAssertEqual(attrs?[kCMTextMarkupAttribute_RelativeFontSize as String] as? Double, 150)
        XCTAssertEqual(attrs?[kCMTextMarkupAttribute_BoldStyle as String] as? Bool, true)

        // Clamping out-of-range settings
        custom.sizePercent = 999
        custom.backgroundOpacity = -5
        custom.verticalStep = 10
        let valid = custom.validated()
        XCTAssertEqual(valid.sizePercent, 200)
        XCTAssertEqual(valid.backgroundOpacity, 0)
        XCTAssertEqual(valid.verticalStep, 2)

        // Round-trip persistence in isolated suite
        let suite = "Reel.PlayerEnhancementsTests.Style.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        valid.save(to: defaults)
        XCTAssertEqual(SubtitleStylePreferences.load(from: defaults), valid)
    }

    func testSubtitleTimingOffsetSteppingFormattingAndWebVTTShifting() {
        var offset = 0.0
        for _ in 0..<3 { offset = SubtitleTimingOffset.stepped(offset, by: 0.1) }
        XCTAssertEqual(offset, 0.3, accuracy: 0.0001)
        XCTAssertEqual(SubtitleTimingOffset.formatted(offset), "+0.3s")

        offset = SubtitleTimingOffset.stepped(offset, by: -0.3)
        XCTAssertEqual(offset, 0.0)
        XCTAssertEqual(SubtitleTimingOffset.formatted(offset), "0.0s")

        offset = SubtitleTimingOffset.stepped(-9.8, by: -0.5)
        XCTAssertEqual(offset, -10.0)
        XCTAssertEqual(SubtitleTimingOffset.formatted(-0.2), "−0.2s")

        let sampleVTT = """
        WEBVTT

        NOTE Ignore this note

        1
        00:00:10.000 --> 00:00:13.500 align:center
        <i>Hello</i> &amp; welcome!

        2
        00:15.000 --> 00:18,000
        Second line&#39;s cue
        """
        let cues = WebVTTParser.parse(sampleVTT)
        XCTAssertEqual(cues.count, 2)
        XCTAssertEqual(cues[0], SubtitleCue(start: 10.0, end: 13.5, text: "Hello & welcome!"))
        XCTAssertEqual(cues[1], SubtitleCue(start: 15.0, end: 18.0, text: "Second line’s cue"))

        // Zero offset
        XCTAssertEqual(WebVTTParser.activeText(in: cues, at: 10.2, offsetSeconds: 0), "Hello & welcome!")
        XCTAssertNil(WebVTTParser.activeText(in: cues, at: 9.8, offsetSeconds: 0))

        // Positive offset (+0.5s) delays subtitle: not visible at 10.2s, visible at 10.6s and 13.8s
        XCTAssertNil(WebVTTParser.activeText(in: cues, at: 10.2, offsetSeconds: 0.5))
        XCTAssertEqual(WebVTTParser.activeText(in: cues, at: 10.6, offsetSeconds: 0.5), "Hello & welcome!")
        XCTAssertEqual(WebVTTParser.activeText(in: cues, at: 13.8, offsetSeconds: 0.5), "Hello & welcome!")

        // Negative offset (-0.5s) advances subtitle: visible at 9.6s
        XCTAssertEqual(WebVTTParser.activeText(in: cues, at: 9.6, offsetSeconds: -0.5), "Hello & welcome!")

        XCTAssertTrue(WebVTTParser.isTextSubtitleCodec("subrip"))
        XCTAssertTrue(WebVTTParser.isTextSubtitleCodec("vtt"))
        XCTAssertFalse(WebVTTParser.isTextSubtitleCodec("pgssub"))
        XCTAssertFalse(WebVTTParser.isTextSubtitleCodec("dvdsub"))
    }

    // MARK: - Remote subtitle search hygiene & preview guard

    func testSubtitleSearchSanitizationSortingAndPreviewWriteGuard() async {
        XCTAssertEqual(SubtitleSearchService.sanitizeLanguageCode("ENG"), "eng")
        XCTAssertEqual(SubtitleSearchService.sanitizeLanguageCode(" spa "), "spa")
        XCTAssertEqual(SubtitleSearchService.sanitizeLanguageCode("../etc"), "eng")
        XCTAssertEqual(SubtitleSearchService.sanitizeLanguageCode(""), "eng")

        XCTAssertEqual(SubtitleSearchService.sanitizePathComponent("sub-123_abc"), "sub-123_abc")
        XCTAssertNil(SubtitleSearchService.sanitizePathComponent("../secret"))
        XCTAssertNil(SubtitleSearchService.sanitizePathComponent("a/b"))
        XCTAssertNil(SubtitleSearchService.sanitizePathComponent("id?token=1"))
        XCTAssertNil(SubtitleSearchService.sanitizePathComponent(""))

        let options = [
            RemoteSubtitleOption(Id: "1", Name: "Low", ProviderName: "OpenSubtitles", Format: "srt", ThreeLetterISOLanguageName: "eng", DownloadCount: 5, CommunityRating: 3.0, IsHashMatch: false, IsHearingImpaired: false),
            RemoteSubtitleOption(Id: "2", Name: "Popular", ProviderName: "OpenSubtitles", Format: "srt", ThreeLetterISOLanguageName: "eng", DownloadCount: 250, CommunityRating: 4.5, IsHashMatch: false, IsHearingImpaired: false),
            RemoteSubtitleOption(Id: "3", Name: "Exact", ProviderName: "OpenSubtitles", Format: "srt", ThreeLetterISOLanguageName: "eng", DownloadCount: 10, CommunityRating: 4.0, IsHashMatch: true, IsHearingImpaired: true),
        ]
        let sorted = SubtitleSearchService.sortResults(options)
        XCTAssertEqual(sorted.map(\.Id), ["3", "2", "1"])

        // Must reject remote subtitle download in simulator preview against non-loopback server before network I/O.
        let nonLoopbackAPI = JellyfinAPI(server: URL(string: "http://192.0.2.10:8096")!, token: "fixture-token", userID: "user", deviceID: "test-device")
        do {
            try await SubtitleSearchService.download(itemID: "item-1", subtitleID: "sub-1", api: nonLoopbackAPI)
            XCTFail("Remote subtitle download must be blocked in simulator preview.")
        } catch {
            XCTAssertEqual(error as? ReelError, .previewProtected)
        }
    }

    // MARK: - A-B loop

    func testABLoopStateTransitionsAndBoundaries() {
        var loop = ABLoopState()
        XCTAssertFalse(loop.isActive)
        XCTAssertNil(loop.loopTarget(at: 10))

        loop.setA(30)
        XCTAssertEqual(loop.pointA, 30)
        XCTAssertFalse(loop.isActive)

        loop.setB(45)
        XCTAssertTrue(loop.isActive)
        XCTAssertNil(loop.loopTarget(at: 40))
        XCTAssertEqual(loop.loopTarget(at: 44.95), 30)
        XCTAssertEqual(loop.loopTarget(at: 46.0), 30)

        let range = loop.normalizedRange(duration: 100)
        XCTAssertEqual(range?.lowerBound ?? -1, 0.3, accuracy: 0.001)
        XCTAssertEqual(range?.upperBound ?? -1, 0.45, accuracy: 0.001)

        // Setting B before A swaps cleanly so A < B.
        loop.setA(60)
        XCTAssertNil(loop.pointB)
        loop.setB(40)
        XCTAssertEqual(loop.pointA, 40)
        XCTAssertEqual(loop.pointB, 60)

        loop.clear()
        XCTAssertFalse(loop.isActive)
        XCTAssertNil(loop.pointA)
        XCTAssertNil(loop.pointB)
    }

    // MARK: - Per-show intro skip memory

    func testSeriesIntroSkipMemoryScopesByAccountAndPersists() {
        let suite = "Reel.PlayerEnhancementsTests.IntroSkip.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let memory = SeriesIntroSkipMemory(defaults: defaults)
        XCTAssertFalse(memory.shouldAlwaysSkipIntro(accountID: "acct-a", seriesID: "series-1"))

        memory.setAlwaysSkipIntro(true, accountID: "acct-a", seriesID: "series-1")
        memory.setAlwaysSkipIntro(true, accountID: "acct-b", seriesID: "series-1")
        XCTAssertTrue(memory.shouldAlwaysSkipIntro(accountID: "acct-a", seriesID: "series-1"))
        XCTAssertFalse(memory.shouldAlwaysSkipIntro(accountID: "acct-a", seriesID: "series-2"))

        // Reload from same UserDefaults confirms persistence.
        let reloaded = SeriesIntroSkipMemory(defaults: defaults)
        XCTAssertTrue(reloaded.shouldAlwaysSkipIntro(accountID: "acct-a", seriesID: "series-1"))

        // Forgetting account A keeps account B intact.
        reloaded.forget(accountID: "acct-a")
        XCTAssertFalse(reloaded.shouldAlwaysSkipIntro(accountID: "acct-a", seriesID: "series-1"))
        XCTAssertTrue(reloaded.shouldAlwaysSkipIntro(accountID: "acct-b", seriesID: "series-1"))
    }

    // MARK: - Timeline segment markers & Stats for Nerds

    func testTimelineSegmentMarkersConvertValidSegmentsOnly() {
        let segments = [
            MediaSegment(Id: "intro", Type: "Intro", StartTicks: 100_000_000, EndTicks: 400_000_000),
            MediaSegment(Id: "outro", Type: "Outro", StartTicks: 900_000_000, EndTicks: 1_000_000_000),
            MediaSegment(Id: "invalid", Type: "Intro", StartTicks: 500_000_000, EndTicks: 400_000_000),
        ]
        let markers = TimelineSegmentMarker.markers(from: segments, duration: 100)
        XCTAssertEqual(markers.count, 2)
        XCTAssertEqual(markers[0].kind, .intro)
        XCTAssertEqual(markers[0].startFraction, 0.1, accuracy: 0.001)
        XCTAssertEqual(markers[0].endFraction, 0.4, accuracy: 0.001)
        XCTAssertEqual(markers[1].kind, .outro)
        XCTAssertEqual(markers[1].startFraction, 0.9, accuracy: 0.001)
        XCTAssertEqual(markers[1].endFraction, 1.0, accuracy: 0.001)
        XCTAssertTrue(TimelineSegmentMarker.markers(from: segments, duration: 0).isEmpty)
    }

    func testStatsBufferAheadAndBitrateFormatting() {
        let ranges = [(start: 0.0, duration: 15.0), (start: 20.0, duration: 25.0)]
        XCTAssertEqual(PlayerStatsSnapshot.bufferAhead(currentTime: 5.0, loadedRanges: ranges), 10.0, accuracy: 0.01)
        XCTAssertEqual(PlayerStatsSnapshot.bufferAhead(currentTime: 22.0, loadedRanges: ranges), 23.0, accuracy: 0.01)
        XCTAssertEqual(PlayerStatsSnapshot.bufferAhead(currentTime: 50.0, loadedRanges: ranges), 0.0)
        XCTAssertEqual(PlayerStatsSnapshot.bufferAhead(currentTime: .nan, loadedRanges: ranges), 0.0)

        XCTAssertEqual(PlayerStatsSnapshot.formatBitrate(14_500_000), "14.5 Mbps")
        XCTAssertEqual(PlayerStatsSnapshot.formatBitrate(640_000), "640 kbps")
        XCTAssertEqual(PlayerStatsSnapshot.formatBitrate(0), "Measuring…")
    }

    // MARK: - PlaybackController & LocalFramePreviewer safety

    @MainActor func testPlaybackControllerSpeedClampingAndFeatureState() {
        let controller = PlaybackController()
        defer { controller.stop() }

        controller.speed = .nan
        XCTAssertEqual(controller.speed, 1.0)
        controller.speed = 10.0
        XCTAssertEqual(controller.speed, 4.0)
        controller.speed = 0.05
        XCTAssertEqual(controller.speed, 0.25)

        controller.dialogueBoost = true
        XCTAssertTrue(controller.dialogueBoost)
        controller.backgroundAudioEnabled = true
        XCTAssertTrue(controller.backgroundAudioEnabled)

        controller.setABLoop(start: 10, end: 25)
        XCTAssertEqual(controller.abLoopStart, 10)
        XCTAssertEqual(controller.abLoopEnd, 25)

        controller.stop()
        XCTAssertNil(controller.abLoopStart)
        XCTAssertNil(controller.abLoopEnd)
    }

    @MainActor func testLocalFramePreviewerAdaptiveGranularity() {
        XCTAssertEqual(LocalFramePreviewer.bucketStep(for: 14), 0.5, accuracy: 0.001)
        XCTAssertEqual(LocalFramePreviewer.bucketStep(for: 120), 1.0, accuracy: 0.001)
        XCTAssertEqual(LocalFramePreviewer.bucketStep(for: 7200), 2.0, accuracy: 0.001)
        XCTAssertEqual(LocalFramePreviewer.bucketStep(for: 0), 2.0, accuracy: 0.001)
    }

    // MARK: - iPhone Duo flat vs book posture & Auto picture fill

    func testBookPosturePublishesLeadingPageWidthForNoticesAndEndCard() {
        for (size, fold) in [(CGSize(width: 951, height: 669), CGRect(x: 471, y: 0, width: 9, height: 669)),
                             (CGSize(width: 669, height: 951), CGRect(x: 330, y: 0, width: 9, height: 951)),
                             (CGSize(width: 626, height: 890), CGRect(x: 309, y: 0, width: 8, height: 890))] {
            let stage = PlayerStage.resolve(container: size, divisions: [fold])
            XCTAssertEqual(stage.posture, .book, "\(size)")
            XCTAssertEqual(stage.leadingPageWidth, fold.minX, "\(size)")
        }

        let flat = PlayerStage.resolve(container: CGSize(width: 951, height: 669), divisions: [])
        XCTAssertEqual(flat.posture, .flat)
        XCTAssertNil(flat.leadingPageWidth)

        let tabletop = PlayerStage.resolve(container: CGSize(width: 669, height: 951), divisions: [CGRect(x: 0, y: 456, width: 669, height: 40)])
        XCTAssertEqual(tabletop.posture, .tabletop)
        XCTAssertNil(tabletop.leadingPageWidth)
    }

    func testAutoFillsOnlyWhenLittleOfThePictureIsCutOff() {
        let open = CGSize(width: 951, height: 669)
        // Widescreen on the open screen would lose a fifth of its width: keep the whole picture.
        XCTAssertFalse(PlayerStage.autoFills(container: open, pictureAspect: 16.0 / 9))
        XCTAssertFalse(PlayerStage.autoFills(container: open, pictureAspect: 2.39))
        // A picture close to the screen's own shape fills it.
        XCTAssertTrue(PlayerStage.autoFills(container: open, pictureAspect: 4.0 / 3))
        XCTAssertTrue(PlayerStage.autoFills(container: open, pictureAspect: 3.0 / 2))
        XCTAssertTrue(PlayerStage.autoFills(container: open, pictureAspect: 951.0 / 669))
        // Turned upright, filling would keep only a sliver of a widescreen picture.
        XCTAssertFalse(PlayerStage.autoFills(container: CGSize(width: 669, height: 951), pictureAspect: 16.0 / 9))
        // Until the picture's shape is known, nothing is cropped.
        XCTAssertFalse(PlayerStage.autoFills(container: open, pictureAspect: nil))
        XCTAssertFalse(PlayerStage.autoFills(container: .zero, pictureAspect: 16.0 / 9))
    }

    func testHomeCardFitSizesWholeCardsForSpreadPage() {
        let page: CGFloat = 455 - 28
        let fit = HomeView.CardFit(page: page)
        XCTAssertEqual(fit.poster * 3 + HomeView.CardFit.spacing * 2, page, accuracy: 0.01)
        XCTAssertEqual(fit.landscape * 2 + HomeView.CardFit.spacing, page, accuracy: 0.01)

        // Narrow pages clamp cleanly to minimum card widths.
        let narrow = HomeView.CardFit(page: 220)
        XCTAssertEqual(narrow.poster, 96)
        XCTAssertEqual(narrow.landscape, 160)
    }

    @MainActor func testHomeBandHeightTightensOnShortLandscapeFlatDuo() throws {
        let flatDuo = CGSize(width: 951, height: 669)
        let compactFlatDuo = CGSize(width: 890, height: 626)
        let flatBand = HomeView.bandHeight(for: flatDuo, wide: true, spread: nil)
        let compactBand = HomeView.bandHeight(for: compactFlatDuo, wide: true, spread: nil)
        XCTAssertLessThanOrEqual(flatBand, 340)
        XCTAssertLessThan(flatBand, flatDuo.height * 0.52)
        XCTAssertLessThanOrEqual(compactBand, 340)
        XCTAssertLessThan(compactBand, compactFlatDuo.height * 0.52)

        // Book mode and taller iPad screens keep the standard hero band height.
        let spread = try XCTUnwrap(FoldSpread(crease: CGRect(x: 471, y: 0, width: 9, height: 669), in: CGRect(origin: .zero, size: flatDuo)))
        let bookBand = HomeView.bandHeight(for: flatDuo, wide: true, spread: spread)
        XCTAssertGreaterThan(bookBand, flatBand)

        let ipadBand = HomeView.bandHeight(for: CGSize(width: 1180, height: 820), wide: true, spread: nil)
        XCTAssertGreaterThan(ipadBand, 450)
    }

    @MainActor func testClearOfCreaseKeepsPlayerSheetsOffFold() {
        let crease = CGRect(x: 456, y: 0, width: 40, height: 669)
        let fullSheet = CGRect(x: 76, y: 60, width: 800, height: 609)
        XCTAssertEqual(ClearOfCrease.trailingInset(frame: fullSheet, crease: crease), 876 - 456 + FoldSpread.gutter)
        XCTAssertEqual(ClearOfCrease.trailingInset(frame: CGRect(x: 9, y: 276, width: 458, height: 393), crease: crease), 467 - 456 + FoldSpread.gutter)
        XCTAssertEqual(ClearOfCrease.trailingInset(frame: CGRect(x: 9, y: 276, width: 400, height: 393), crease: crease), 0)
        XCTAssertEqual(ClearOfCrease.trailingInset(frame: fullSheet, crease: nil), 0)
        XCTAssertEqual(ClearOfCrease.trailingInset(frame: fullSheet, crease: CGRect(x: 0, y: 300, width: 951, height: 40)), 0)
        XCTAssertEqual(ClearOfCrease.trailingInset(frame: CGRect(x: 300, y: 0, width: 400, height: 600), crease: crease), 0)
    }
}
