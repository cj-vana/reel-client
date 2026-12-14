import SwiftUI
import AVKit
import MediaPlayer

/// Where the picture and Reel’s controls go, as plain geometry so the foldable postures can be
/// tested without the hardware. A book-style foldable reports its fold as a division region: a
/// horizontal band when it stands half open like a laptop (tabletop), a vertical band when it is
/// held half open like a book.
struct PlayerStage: Equatable {
    enum Posture: Equatable { case flat, tabletop, book }
    var posture: Posture
    /// The picture's frame. The layer letterboxes the video inside it.
    var video: CGRect
    /// Tabletop: the panel under the fold that holds the controls.
    var panel: CGRect?
    /// Book: the fold, which the transport and the pills keep clear of.
    var fold: CGRect?

    /// A split with a shorter picture or panel than this helps neither, so the fold is ignored.
    static let minimumVideoHeight: CGFloat = 180
    static let minimumPanelHeight: CGFloat = 200

    /// - Parameter divisions: the active division regions, in the container's coordinates.
    static func resolve(container: CGSize, divisions: [CGRect]) -> PlayerStage {
        let bounds = CGRect(origin: .zero, size: container)
        for division in divisions {
            let band = division.intersection(bounds)
            guard !band.isNull else { continue }
            if band.width >= container.width * 0.9, band.width > band.height {
                let panelHeight = container.height - band.maxY
                guard band.minY >= minimumVideoHeight, panelHeight >= minimumPanelHeight else { continue }
                return PlayerStage(posture: .tabletop,
                                   video: CGRect(x: 0, y: 0, width: container.width, height: band.minY),
                                   panel: CGRect(x: 0, y: band.maxY, width: container.width, height: panelHeight))
            }
            if band.height >= container.height * 0.9, band.height > band.width {
                return PlayerStage(posture: .book, video: bounds, fold: band)
            }
        }
        return PlayerStage(posture: .flat, video: bounds)
    }

    /// A page narrower than this cannot hold the three transport buttons with a margin.
    static let minimumControlsPageWidth: CGFloat = 264

    /// Book: the page that holds the transport and the timeline. The right-hand page, as in the
    /// web player, unless only the left one is wide enough for the transport.
    var controlsPage: CGRect? {
        guard posture == .book, let fold else { return nil }
        let left = CGRect(x: video.minX, y: video.minY, width: max(0, fold.minX - video.minX), height: video.height)
        let right = CGRect(x: fold.maxX, y: video.minY, width: max(0, video.maxX - fold.maxX), height: video.height)
        return right.width >= Self.minimumControlsPageWidth || right.width >= left.width ? right : left
    }

    /// The transport's center: the middle of the picture, or of the controls page when the
    /// phone is held like a book, so no button sits on the fold.
    var transportCenter: CGPoint {
        let frame = controlsPage ?? video
        return CGPoint(x: frame.midX, y: frame.midY)
    }

    /// Book: the left-hand page, which holds notices and the card shown when playback ends, so
    /// their words and buttons stay off the fold.
    var leadingPageWidth: CGFloat? {
        guard posture == .book, let fold else { return nil }
        return max(0, fold.minX - video.minX)
    }

    /// The most of the picture that the Auto setting may cut off to fill the screen.
    static let largestAutoCrop: CGFloat = 0.12

    /// Whether Auto fills the screen with a picture of this shape: only when that cuts off a small
    /// part of it. Anything more keeps the whole picture, with bars.
    static func autoFills(container: CGSize, pictureAspect: CGFloat?) -> Bool {
        guard let pictureAspect, pictureAspect > 0, container.width > 0, container.height > 0 else { return false }
        let screen = container.width / container.height
        return 1 - min(screen, pictureAspect) / max(screen, pictureAspect) <= largestAutoCrop
    }
}

/// Fills the picture's frame, with the content centered in it. Held like a book, the content is
/// centered in the left page instead, so a notice never sits on the fold.
private struct OnePage: ViewModifier {
    /// The left page's width, or nil when there is no fold to keep clear of.
    let width: CGFloat?
    func body(content: Content) -> some View {
        content
            .frame(maxWidth: width.map { max(0, $0 - FoldSpread.gutter) } ?? .infinity, maxHeight: .infinity)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

/// Follows the playing picture's aspect ratio (width over height) so Auto picture scaling only
/// fills when cropping removes a small portion of the frame.
@MainActor @Observable final class PictureAspectObserver {
    private(set) var aspect: CGFloat?
    @ObservationIgnored private var observation: NSKeyValueObservation?
    @ObservationIgnored private weak var observedPlayer: AVPlayer?

    func attach(_ player: AVPlayer) {
        if observedPlayer === player, observation != nil {
            refresh(from: player)
            return
        }
        stop()
        observedPlayer = player
        // KVO can report from any thread; each change hops to the main actor.
        observation = player.observe(\.currentItem?.presentationSize, options: [.initial, .new]) { @Sendable [weak self] observed, _ in
            let size = observed.currentItem?.presentationSize ?? .zero
            Task { @MainActor [weak self] in
                self?.update(size: size)
            }
        }
        refresh(from: player)
    }

    func refresh(from player: AVPlayer) {
        update(size: player.currentItem?.presentationSize ?? .zero)
    }

    func stop() {
        observation?.invalidate()
        observation = nil
        observedPlayer = nil
    }

    private func update(size: CGSize) {
        let next: CGFloat? = size.width > 0 && size.height > 0 ? size.width / size.height : nil
        if aspect != next { aspect = next }
    }
}

/// The picture, drawn by an AVPlayerLayer this view owns. AVPlayerViewController exposes neither
/// its layer nor a way to start picture in picture, and its own controls would sit on top of
/// Reel's, so the player draws the one set of controls itself.
final class PlayerLayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

struct PlayerSurface: UIViewRepresentable {
    let player: AVPlayer
    let pictureInPicture: PictureInPicture
    var allowsPictureInPicture: Bool
    /// Fills the view and crops the picture's edges, instead of showing it whole with bars.
    var fills = false
    /// Detaches the layer while backgrounded in Audio-Only / Background Listen mode so iOS keeps playing audio.
    var detachForBackgroundAudio = false

    func makeUIView(context: Context) -> PlayerLayerView {
        let view = PlayerLayerView()
        view.backgroundColor = .black
        view.playerLayer.videoGravity = fills ? .resizeAspectFill : .resizeAspect
        view.playerLayer.player = detachForBackgroundAudio ? nil : player
        view.isAccessibilityElement = true
        view.accessibilityLabel = "Video"
        view.accessibilityIdentifier = "nativePlayer"
        pictureInPicture.attach(view.playerLayer)
        pictureInPicture.allowed = allowsPictureInPicture
        return view
    }

    func updateUIView(_ view: PlayerLayerView, context: Context) {
        let desiredPlayer: AVPlayer? = detachForBackgroundAudio ? nil : player
        if view.playerLayer.player !== desiredPlayer { view.playerLayer.player = desiredPlayer }
        let gravity: AVLayerVideoGravity = fills ? .resizeAspectFill : .resizeAspect
        if view.playerLayer.videoGravity != gravity { view.playerLayer.videoGravity = gravity }
        pictureInPicture.allowed = allowsPictureInPicture
    }
}

/// Picture in picture for the player's own layer: from Reel's button, or on its own when the
/// app leaves the foreground during playback.
@MainActor @Observable final class PictureInPicture {
    private(set) var isPossible = false
    private(set) var isActive = false
    @ObservationIgnored var allowed = true {
        didSet {
            controller?.canStartPictureInPictureAutomaticallyFromInline = allowed
            if !allowed { stop() }
        }
    }
    @ObservationIgnored private var controller: AVPictureInPictureController?
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []

    func attach(_ layer: AVPlayerLayer) {
        guard controller == nil, AVPictureInPictureController.isPictureInPictureSupported(),
              let controller = AVPictureInPictureController(playerLayer: layer) else { return }
        controller.canStartPictureInPictureAutomaticallyFromInline = allowed
        // KVO can report from any thread; each change hops to the main actor.
        observations = [
            controller.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { @Sendable [weak self] observed, _ in
                let possible = observed.isPictureInPicturePossible
                Task { @MainActor in self?.isPossible = possible }
            },
            controller.observe(\.isPictureInPictureActive, options: [.initial, .new]) { @Sendable [weak self] observed, _ in
                let active = observed.isPictureInPictureActive
                Task { @MainActor in self?.isActive = active }
            },
        ]
        self.controller = controller
    }

    func toggle() {
        guard let controller else { return }
        if controller.isPictureInPictureActive { controller.stopPictureInPicture() }
        else if allowed, controller.isPictureInPicturePossible { controller.startPictureInPicture() }
    }

    func stop() {
        if controller?.isPictureInPictureActive == true { controller?.stopPictureInPicture() }
    }
}

/// The lock screen and Control Center for video. AVPlayerViewController published these by
/// itself; with Reel drawing the controls, the player publishes them here.
@MainActor final class VideoNowPlaying {
    private var session: MPNowPlayingSession?
    private var targets: [(MPRemoteCommand, Any)] = []

    func begin(_ playback: PlaybackController, back: Int, forward: Int) {
        guard session == nil else { return }
        let session = MPNowPlayingSession(players: [playback.player])
        session.automaticallyPublishesNowPlayingInfo = true
        let commands = session.remoteCommandCenter
        commands.skipBackwardCommand.preferredIntervals = [NSNumber(value: back)]
        commands.skipForwardCommand.preferredIntervals = [NSNumber(value: forward)]
        add(commands.togglePlayPauseCommand) { playback.togglePause() }
        add(commands.playCommand) { if !playback.isPlaying { playback.togglePause() } }
        add(commands.pauseCommand) { if playback.isPlaying { playback.togglePause() } }
        add(commands.skipBackwardCommand) { playback.skip(-Double(back)) }
        add(commands.skipForwardCommand) { playback.skip(Double(forward)) }
        let position = commands.changePlaybackPositionCommand
        targets.append((position, position.addTarget { @Sendable event in
            guard let seconds = (event as? MPChangePlaybackPositionCommandEvent)?.positionTime else { return .commandFailed }
            Task { @MainActor in playback.seek(to: Int64(seconds * ticksPerSecond)) }
            return .success
        }))
        session.becomeActiveIfPossible { _ in }
        self.session = session
    }

    /// The title and series of what is playing, added to what the session publishes on its own.
    func describe(_ item: MediaItem, on player: AVPlayer) {
        player.currentItem?.nowPlayingInfo = [MPMediaItemPropertyTitle: item.Name, MPMediaItemPropertyArtist: item.subtitle]
    }

    func end() {
        for (command, target) in targets { command.removeTarget(target) }
        targets = []
        session = nil
    }

    private func add(_ command: MPRemoteCommand, _ action: @escaping @MainActor @Sendable () -> Void) {
        targets.append((command, command.addTarget { @Sendable _ in
            Task { @MainActor in action() }
            return .success
        }))
    }
}

#if DEBUG
extension EnvironmentValues {
    /// Fold bands for checking the tabletop and book layouts on a simulator that cannot fold.
    @Entry var simulatedFoldDivisions: [CGRect]?
}
#endif

/// Follows a foldable's hinge: records whether it is part way open, and shows the controls when that
/// changes. An update that only moves the angle shows nothing, so holding the phone never brings the
/// controls back. Folding and opening fully change the posture, which shows them too.
private struct RevealOnHingeChange: ViewModifier {
    @Binding var partlyOpen: Bool
    let action: @MainActor () -> Void
    func body(content: Content) -> some View {
        if #available(iOS 27.1, *) {
            content.onHingeChange { _, context in
                let now = context.hinge?.status == .partiallyOpen
                guard now != partlyOpen else { return }
                partlyOpen = now
                action()
            }
        } else {
            content
        }
    }
}

private struct PlayerLifecycleTasks<AutoplayID: Hashable>: ViewModifier {
    let itemID: String?
    let trickplayKey: String
    let showingStatsHUD: Bool
    let autoplayIdentity: AutoplayID
    let onItemTask: @MainActor () async -> Void
    let onTrickplayTask: @MainActor () async -> Void
    let onStatsTask: @MainActor () async -> Void
    let onAutoplayTask: @MainActor () async -> Void
    let onAppear: @MainActor () -> Void
    let onDisappear: @MainActor () -> Void

    func body(content: Content) -> some View {
        content
            .task(id: itemID) { await onItemTask() }
            .task(id: trickplayKey) { await onTrickplayTask() }
            .task(id: showingStatsHUD) { await onStatsTask() }
            .task(id: autoplayIdentity) { await onAutoplayTask() }
            .onAppear(perform: onAppear)
            .onDisappear(perform: onDisappear)
    }
}

struct PlayerView: View {
    let item: MediaItem
    @Environment(Session.self) private var session
    @Environment(PlaybackController.self) private var playback
    @Environment(ServerPreferences.self) private var preferences
    @Environment(SyncPlayClient.self) private var syncPlay
    @Environment(SeerrStore.self) private var seerr: SeerrStore?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if DEBUG
    @Environment(\.simulatedFoldDivisions) private var simulatedFoldDivisions
    #endif
    @AppStorage("streamQuality") private var quality = StreamQuality.original.rawValue
    @AppStorage("autoplayNextEpisode") private var autoplayNextEpisode = true
    /// "fill", "fit", or "auto". Auto fills a foldable's open screen only when that cuts off a
    /// small part of the picture, and shows the whole picture everywhere else.
    @AppStorage("videoScale") private var videoScale = "auto"
    @AppStorage("playerDialogueBoost") private var dialogueBoostStored = false
    @AppStorage("playerBackgroundAudio") private var backgroundAudioStored = false
    /// The hinge is part way open, as when the phone stands like a laptop or is held like a book.
    /// Fully open, the screen is one flat surface and the controls are laid out for it.
    @State private var hingePartlyOpen = false
    @State private var showingStreamInformation = false
    @State private var showingSubtitleAppearance = false
    @State private var showingEpisodes = false
    @State private var showingChaptersDrawer = false
    @State private var showingStatsHUD = false
    @State private var statsHUDCollapsed = false
    @State private var liveStatsSnapshot: PlayerStatsSnapshot?
    @State private var audioOnlyCover = false
    @State private var screenLocked = false
    @State private var unlockPromptVisible = false
    @State private var unlockPromptTask: Task<Void, Never>?
    @State private var previousEpisode: MediaItem?
    @State private var episodeNavigationError: String?
    @State private var autoplayRemaining: Int?
    @State private var cancelledAutoplaySession: UUID?
    @State private var showingGroup = false
    @State private var showingOptions = false
    @State private var segments: [MediaSegment] = []
    /// The intro and credits found from the audio, for kinds the server did not mark.
    @State private var foundSegments: [MediaSegment] = []
    @AppStorage("findMarkers") private var findMarkers = true
    @State private var nextEpisode: MediaItem?
    @State private var chromeVisible = true
    @State private var chromeTask: Task<Void, Never>?
    @State private var scrubbing = false
    @State private var pictureInPicture = PictureInPicture()
    @State private var pictureAspectObserver = PictureAspectObserver()
    @State private var nowPlaying = VideoNowPlaying()
    @State private var volumeController = SystemVolumeController()
    @State private var trickplayStore = TrickplayStore()
    @State private var subtitleCueLoader = SubtitleCueLoader()
    @State private var subtitleStyle = SubtitleStylePreferences.load()
    @State private var subtitleOffsetSeconds: Double = 0
    @State private var abLoop = ABLoopState()
    @State private var alwaysSkipSeriesIntro = false
    @State private var autoSkippedSegmentID: String?
    @State private var autoSkipToast: (segmentStartTicks: Int64, label: String)?
    @State private var autoSkipToastTask: Task<Void, Never>?
    @State private var tabletopScrubPreview: ScrubPreviewState?
    @State private var seekPulse: SeekPulse?
    @State private var seekPulseTask: Task<Void, Never>?
    @State private var scaleBadge: String?
    @State private var scaleBadgeTask: Task<Void, Never>?
    @State private var holdingFastSpeed = false
    @State private var speedBeforeHold: Float = 1
    @GestureState private var pressHoldActive = false
    @GestureState private var surfaceDragging = false
    @State private var activeDragIntent: PlayerGestureRouter.DragIntent?
    @State private var dragInitialLevel: Float = 0.5
    @State private var dragBaselineY: CGFloat = 0
    @State private var edgeHUD: EdgeHUD?
    @State private var edgeHUDTask: Task<Void, Never>?
    @State private var dismissDragY: CGFloat = 0

    private struct SeekPulse: Equatable {
        let forward: Bool
        let seconds: Int
        let nonce: Int
    }

    private struct EdgeHUD: Equatable {
        enum Kind { case brightness, volume }
        let kind: Kind
        let level: Float
    }

    private var effectiveBitrate: Int { playback.currentBitrate ?? preferences.bitrate(local: quality) }
    private var allSegments: [MediaSegment] { segments + foundSegments }
    private var resolvedDuration: Double {
        let controllerDuration = playback.resolvedDuration
        if controllerDuration > 0 { return controllerDuration }
        return Double(item.RunTimeTicks ?? 0) / ticksPerSecond
    }
    private var activeSubtitleStream: MediaStream? {
        guard let index = playback.currentSubtitleIndex, index >= 0 else { return nil }
        return playback.currentMediaSource?.MediaStreams?.first { $0.Type == "Subtitle" && $0.Index == index }
            ?? item.MediaSources?.first(where: { $0.Id == playback.currentSourceID })?.MediaStreams?.first { $0.Type == "Subtitle" && $0.Index == index }
    }
    private var shiftedSubtitlesActive: Bool {
        abs(subtitleOffsetSeconds) >= 0.05 && !subtitleCueLoader.cues.isEmpty
    }
    private var currentAccountID: String? {
        session.account?.id ?? session.api.map { $0.server.absoluteString + "|" + ($0.userID ?? "") }
    }
    private var currentSeriesID: String? {
        guard item.Type == "Episode", let id = item.SeriesId, !id.isEmpty else { return nil }
        return id
    }
    private var activeABLoopRange: ClosedRange<Double>? {
        guard let a = abLoop.pointA, let b = abLoop.pointB, b > a else { return nil }
        return a...b
    }

    private var keepsControlsVisible: Bool {
        voiceOverEnabled || dynamicTypeSize.isAccessibilitySize || !playback.isPlaying
            || playback.preparing || playback.ended || playback.error != nil || sheetShown
            || scrubbing || pictureInPicture.isActive || showingChaptersDrawer
    }
    private var sheetShown: Bool { showingOptions || showingGroup || showingEpisodes }
    private var controlsShown: Bool {
        if screenLocked {
            return playback.error != nil || showsEndCard || sheetShown
        }
        return chromeVisible || keepsControlsVisible
    }
    private var showsEndCard: Bool { playback.ended && !playback.restartingEnded }
    private var offersEpisodes: Bool { item.Type == "Episode" && item.SeriesId != nil && playback.method != "Offline" && !playback.syncPlayManaged }
    private var hasChapters: Bool { !(item.Chapters ?? []).isEmpty }

    var body: some View {
        observedStage
            .sheet(isPresented: $showingEpisodes) { episodesSheet }
            .sheet(isPresented: $showingGroup) { NavigationStack { RemoteSessionsView() }.clearOfCrease() }
            .sheet(isPresented: $showingOptions) { optionsSheet }
            .persistentSystemOverlays(.hidden)
            .statusBarHidden()
    }

    private var observedStage: some View {
        lifecycleStage
            .onChange(of: dialogueBoostStored) { _, enabled in playback.dialogueBoost = enabled }
            .onChange(of: backgroundAudioStored) { _, enabled in
                playback.backgroundAudioEnabled = enabled
                if !enabled { audioOnlyCover = false }
            }
            .onChange(of: subtitleStyle) { _, updated in
                updated.save()
                playback.applyTextStyleRules(updated.textStyleRules())
            }
            .onChange(of: subtitleOffsetSeconds) { _, offset in syncSubtitleOffsetOverlay(offset: offset) }
            .onChange(of: subtitleCueLoader.cues.count) { _, _ in syncSubtitleOffsetOverlay(offset: subtitleOffsetSeconds) }
            .onChange(of: playback.currentSubtitleIndex) { _, _ in handleSubtitleIndexChange() }
            .onChange(of: playback.preparing) { _, preparing in handlePreparingChange(preparing) }
            .onChange(of: pressHoldActive) { _, holding in handlePressHoldChange(holding) }
            .onChange(of: surfaceDragging) { _, dragging in
                if !dragging, activeDragIntent != nil || dismissDragY > 0 { cancelSurfaceDrag() }
            }
            .onChange(of: scenePhase) { _, phase in
                playback.reportPauseState()
                if phase != .active { resetActiveGestures() }
            }
            .onChange(of: keepsControlsVisible) { _, _ in if !screenLocked { revealControls() } }
            .onChange(of: playback.sleepDeadline) { previous, current in
                if let previous, previous <= Date(), current == nil {
                    cancelledAutoplaySession = playback.endedSessionID
                }
            }
    }

    private var lifecycleStage: some View {
        playerStageCanvas
            .background(.black)
            .foregroundStyle(.white)
            .modifier(RevealOnHingeChange(partlyOpen: $hingePartlyOpen, action: revealControls))
            .modifier(PlayerLifecycleTasks(
                itemID: playback.activeItem?.id,
                trickplayKey: "\(session.api?.server.absoluteString ?? "offline")|\(session.api?.userID ?? "")|\(item.id)|\(playback.currentSourceID ?? "")",
                showingStatsHUD: showingStatsHUD,
                autoplayIdentity: autoplayIdentity,
                onItemTask: handleItemTask,
                onTrickplayTask: handleTrickplayTask,
                onStatsTask: handleStatsTask,
                onAutoplayTask: countDownToNextEpisode,
                onAppear: handleOnAppear,
                onDisappear: handleOnDisappear
            ))
    }

    private var playerStageCanvas: some View {
        // The outer reader keeps the safe area and reports its insets; the inner one spans the
        // whole screen, where the fold's division region is measured. A reader that ignores
        // the safe area reports no insets, so the controls take them from the outer one.
        GeometryReader { safeArea in
            let insets = safeArea.safeAreaInsets
            GeometryReader { proxy in
                let stage = PlayerStage.resolve(container: proxy.size, divisions: divisions(in: proxy))
                let fill = videoScale == "fill" || (
                    videoScale == "auto" && stage.panel == nil && hasFold(in: proxy)
                        && PlayerStage.autoFills(container: stage.video.size, pictureAspect: pictureAspectObserver.aspect)
                )
                // The picture is always the first child, so a fold or a rotation moves it but never
                // replaces it: the same layer keeps playing through every posture.
                ZStack(alignment: .topLeading) {
                    picture(split: stage.panel != nil, insets: insets, endCardPage: stage.leadingPageWidth, fill: fill, size: stage.video.size)
                        .frame(width: stage.video.width, height: stage.video.height)
                        .offset(x: stage.video.minX, y: stage.video.minY)
                    if let panel = stage.panel {
                        tabletopPanel(insets: insets, panelHeight: panel.height)
                            .frame(width: panel.width, height: panel.height)
                            .offset(x: panel.minX, y: panel.minY)
                        if showsEndCard { endCard(page: nil).frame(width: proxy.size.width, height: proxy.size.height) }
                    } else {
                        flatAndBookOverlay(stage: stage, insets: insets, size: proxy.size)
                    }
                }
                .background(SystemVolumeBridge(controller: volumeController).frame(width: 1, height: 1))
                .animation(reduceMotion ? nil : .easeOut(duration: 0.24), value: stage.posture)
                .offset(y: stage.panel == nil ? max(0, dismissDragY) : 0)
                .scaleEffect(stage.panel == nil ? max(0.92, 1 - max(0, dismissDragY) / 1400) : 1)
                .onChange(of: stage.posture) { _, _ in
                    resetActiveGestures()
                    if !screenLocked { revealControls() }
                }
            }
            .ignoresSafeArea()
        }
    }

    @ViewBuilder private func flatAndBookOverlay(stage: PlayerStage, insets: EdgeInsets, size: CGSize) -> some View {
        overlay(stage: stage, insets: insets)
            .frame(width: size.width, height: size.height)
        if !screenLocked {
            segmentSkip
                .padding(.trailing, max(24, insets.trailing + 16))
                // Clears the timeline and optional chapters drawer while controls show.
                .padding(.bottom, max(insets.bottom, 12) + (controlsShown ? (showingChaptersDrawer ? 214 : 104) : 28))
                .frame(width: size.width, height: size.height, alignment: .bottomTrailing)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: controlsShown)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: showingChaptersDrawer)
        }
        if showingStatsHUD && !showsEndCard {
            let leadingInset = max(20, insets.leading + 8)
            let statsLimit = stage.leadingPageWidth.map { min(310, max(200, $0 - leadingInset - FoldSpread.gutter)) } ?? 310
            statsOverlayCard(compact: false, maxWidth: statsLimit)
                .padding(.leading, leadingInset)
                .padding(.top, insets.top + (controlsShown ? 74 : 16))
                .frame(width: size.width, height: size.height, alignment: .topLeading)
                .transition(.opacity)
        }
        if let toast = autoSkipToast {
            VStack {
                Spacer(minLength: 0)
                autoSkipBanner(toast)
                    .padding(.bottom, max(insets.bottom, 16) + (controlsShown ? 104 : 30))
            }
            .modifier(OnePage(width: stage.leadingPageWidth))
            .frame(width: size.width, height: size.height)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
        if screenLocked && unlockPromptVisible && !showsEndCard && playback.error == nil {
            VStack {
                Spacer(minLength: 0)
                unlockPill
                    .padding(.bottom, max(insets.bottom, 20) + 18)
            }
            .modifier(OnePage(width: stage.leadingPageWidth))
            .frame(width: size.width, height: size.height)
            .transition(.scale(scale: 0.94).combined(with: .opacity))
        }
    }

    private var episodesSheet: some View {
        NavigationStack {
            PlayerEpisodePicker(current: item) { selected in
                showingEpisodes = false
                playback.present(selected)
            }
        }
        .clearOfCrease()
        .preferredColorScheme(.dark)
        .presentationBackground(Color.reelBackground)
        .environment(seerr)
    }

    private var optionsSheet: some View {
        NavigationStack {
            companion
                .navigationTitle("Playback options").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showingOptions = false } } }
                // A small screen, such as iPhone Duo's outer screen, otherwise tucks the bar and Done away on scroll.
                .toolbarMinimizationBehavior(.never, for: .navigationBar)
        }
        .clearOfCrease()
        .presentationDetents(dynamicTypeSize.isAccessibilitySize ? [.large] : [.medium, .large])
        .preferredColorScheme(.dark)
        // Opaque at every height, so the picture never shows through below the content.
        .presentationBackground(Color.reelBackground)
        .environment(seerr)
    }

    private func handleItemTask() async {
        abLoop.clear()
        playback.setABLoop(start: nil, end: nil)
        subtitleOffsetSeconds = 0
        subtitleCueLoader.reset()
        playback.setNativeSubtitlesSuppressed(false)
        autoSkippedSegmentID = nil
        autoSkipToast = nil
        showingChaptersDrawer = false
        tabletopScrubPreview = nil
        refreshAlwaysSkipPreference()
        start()
        await loadNext()
        await loadSegments()
        await findIntroAndCredits()
    }

    private func handleTrickplayTask() async {
        guard playback.method != "Offline", let api = session.api else {
            trickplayStore.cancelAll()
            return
        }
        await trickplayStore.load(itemID: item.id, mediaSourceID: playback.currentSourceID, api: api)
    }

    private func handleStatsTask() async {
        guard showingStatsHUD else {
            liveStatsSnapshot = nil
            return
        }
        while !Task.isCancelled {
            liveStatsSnapshot = await PlayerStatsSnapshot.captureLive(
                player: playback.player,
                source: playback.currentMediaSource,
                method: playback.method,
                audioIndex: playback.currentAudioIndex,
                dialogueBoost: playback.dialogueBoost,
                backgroundAudio: playback.backgroundAudioEnabled
            )
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
        }
    }

    private func handleOnAppear() {
        playback.dialogueBoost = dialogueBoostStored
        playback.backgroundAudioEnabled = backgroundAudioStored
        playback.applyTextStyleRules(subtitleStyle.textStyleRules())
        refreshAlwaysSkipPreference()
        pictureAspectObserver.attach(playback.player)
        nowPlaying.begin(playback, back: preferences.rewindSkip(), forward: preferences.forwardSkip())
    }

    private func handleOnDisappear() {
        resetActiveGestures()
        seekPulseTask?.cancel(); scaleBadgeTask?.cancel()
        edgeHUDTask?.cancel(); unlockPromptTask?.cancel(); autoSkipToastTask?.cancel()
        chromeTask?.cancel(); nowPlaying.end()
        pictureAspectObserver.stop()
        trickplayStore.cancelAll()
        subtitleCueLoader.reset()
        playback.setNativeSubtitlesSuppressed(false)
        let keepSession = showingOptions || showingGroup || showingEpisodes
        if !keepSession && playback.activeItem?.id == item.id { playback.stop() }
    }

    private func handleSubtitleIndexChange() {
        if abs(subtitleOffsetSeconds) >= 0.05 {
            loadSubtitleCuesForOffset()
        } else {
            subtitleCueLoader.reset()
            playback.setNativeSubtitlesSuppressed(false)
        }
    }

    private func handlePreparingChange(_ preparing: Bool) {
        if !preparing {
            pictureAspectObserver.refresh(from: playback.player)
            nowPlaying.describe(playback.activeItem ?? item, on: playback.player)
            playback.applyTextStyleRules(subtitleStyle.textStyleRules())
            if abs(subtitleOffsetSeconds) >= 0.05 {
                loadSubtitleCuesForOffset()
            }
        } else {
            endHoldSpeed()
        }
    }

    private func handlePressHoldChange(_ holding: Bool) {
        if holding {
            if !screenLocked && !scrubbing && activeDragIntent == nil && dismissDragY == 0 {
                beginHoldSpeed()
            }
        } else {
            endHoldSpeed()
        }
    }

    private func divisions(in proxy: GeometryProxy) -> [CGRect] {
        #if DEBUG
        if let simulatedFoldDivisions { return simulatedFoldDivisions }
        #endif
        // A fully open screen still reports its crease as active, so the hinge decides.
        guard hingePartlyOpen, #available(iOS 27.1, *) else { return [] }
        return proxy.reservedRegions(kind: .division).filter(\.isActive).map(\.frame)
    }

    /// A foldable's open screen, folded or flat: it reports its crease even when inactive.
    private func hasFold(in proxy: GeometryProxy) -> Bool {
        #if DEBUG
        if simulatedFoldDivisions != nil { return true }
        #endif
        guard #available(iOS 27.1, *) else { return false }
        return !proxy.reservedRegions(kind: .division, options: .includeInactive).isEmpty
    }

    // MARK: Picture

    /// The video and what belongs to it: the loading and error states, notices, and in the
    /// flat and book layouts the end-of-playback card under the controls.
    private func picture(split: Bool, insets: EdgeInsets, endCardPage: CGFloat?, fill: Bool, size: CGSize) -> some View {
        let detachForBackground = playback.backgroundAudioEnabled && scenePhase == .background && !pictureInPicture.isActive
        let allowPiP = !playback.syncPlayManaged && !playback.backgroundAudioEnabled
        return ZStack {
            PlayerSurface(
                player: playback.player,
                pictureInPicture: pictureInPicture,
                allowsPictureInPicture: allowPiP,
                fills: fill,
                detachForBackgroundAudio: detachForBackground
            )
            .accessibilityAction(named: fill ? "Show the whole picture" : "Fill the screen") { toggleVideoScale(currentlyFill: fill) }

            if shiftedSubtitlesActive {
                shiftedSubtitleOverlay(height: size.height)
                    .allowsHitTesting(false)
            }

            if audioOnlyCover && !showsEndCard && playback.error == nil {
                audioOnlyCanvas(split: split, page: endCardPage)
            }

            // Conflict-free gesture surface behind all overlay controls:
            // - Single tap: toggle controls (or show unlock pill when locked, or accumulate active seek pulse).
            // - Double tap: left/right third seeks (accumulating), center toggles fit/fill.
            // - Press & hold: 2x speed via @GestureState so cancellation always restores prior speed.
            // - Vertical edge swipe: left adjusts brightness, right adjusts volume.
            // - Center downward swipe (non-tabletop): interactive dismiss.
            // - Pinch: fit/fill toggle.
            Color.clear.contentShape(Rectangle())
                .gesture(
                    SpatialTapGesture(count: 2)
                        .onEnded { value in
                            handleDoubleTap(at: value.location, width: size.width, fill: fill)
                        }
                        .exclusively(before: SpatialTapGesture(count: 1).onEnded { value in
                            handleSingleTap(at: value.location, width: size.width, split: split)
                        })
                )
                .simultaneousGesture(
                    LongPressGesture(minimumDuration: 0.42, maximumDistance: 14)
                        .sequenced(before: DragGesture(minimumDistance: 0))
                        .updating($pressHoldActive) { value, state, _ in
                            if case .second(true, _) = value {
                                state = true
                            }
                        }
                )
                .simultaneousGesture(
                    DragGesture(minimumDistance: 10)
                        .updating($surfaceDragging) { _, state, _ in
                            state = true
                        }
                        .onChanged { value in
                            handleSurfaceDragChanged(value, width: size.width, height: size.height, split: split)
                        }
                        .onEnded { value in
                            handleSurfaceDragEnded(value)
                        }
                )
                .gesture(MagnifyGesture().onEnded { value in
                    guard !screenLocked, !holdingFastSpeed, activeDragIntent == nil else { return }
                    if value.magnification > 1.1, !fill { toggleVideoScale(currentlyFill: false) }
                    else if value.magnification < 0.9, fill { toggleVideoScale(currentlyFill: true) }
                })

            if let edgeHUD, !split {
                edgeHUDView(edgeHUD, insets: insets)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }

            if let pulse = seekPulse {
                HStack {
                    if pulse.forward { Spacer() }
                    HStack(spacing: 8) {
                        Image(systemName: pulse.forward ? "goforward" : "gobackward")
                            .font(.system(size: 18, weight: .bold))
                        Text("\(pulse.forward ? "+" : "−")\(pulse.seconds)s")
                            .font(.headline.monospacedDigit())
                    }
                    .foregroundStyle(Color.reelText)
                    .padding(.horizontal, 18).padding(.vertical, 12)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.reelHairlineStrong, lineWidth: 1))
                    .shadow(color: .black.opacity(0.45), radius: 14, y: 6)
                    .padding(.horizontal, 36)
                    if !pulse.forward { Spacer() }
                }
                .allowsHitTesting(false)
                .transition(.scale(scale: 0.88).combined(with: .opacity))
            }
            if holdingFastSpeed {
                VStack {
                    HStack(spacing: 6) {
                        Image(systemName: "forward.fill").font(.caption.weight(.bold)).foregroundStyle(Color.reelBlue)
                        Text("2× Speed").font(.subheadline.weight(.semibold).monospacedDigit())
                    }
                    .foregroundStyle(Color.reelText)
                    .padding(.horizontal, 16).padding(.vertical, 9)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.reelHairlineStrong, lineWidth: 1))
                    .shadow(color: .black.opacity(0.45), radius: 12, y: 4)
                    .padding(.top, split ? 16 : max(20, insets.top + 14))
                    Spacer()
                }
                .modifier(OnePage(width: endCardPage))
                .allowsHitTesting(false)
                .transition(.move(edge: .top).combined(with: .opacity))
            } else if let scaleBadge {
                VStack {
                    Text(scaleBadge)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.reelText)
                        .padding(.horizontal, 16).padding(.vertical, 9)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.reelHairlineStrong, lineWidth: 1))
                        .shadow(color: .black.opacity(0.45), radius: 12, y: 4)
                        .padding(.top, split ? 16 : max(20, insets.top + 14))
                    Spacer()
                }
                .modifier(OnePage(width: endCardPage))
                .allowsHitTesting(false)
                .transition(.opacity)
            }
            if pictureInPicture.isActive {
                notice("Playing in picture in picture", systemImage: "pip").modifier(OnePage(width: endCardPage))
            } else {
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    if playback.player.isExternalPlaybackActive {
                        notice("Playing on AirPlay", systemImage: "airplayvideo").modifier(OnePage(width: endCardPage))
                    }
                }
            }
            if playback.isBuffering && !playback.preparing && !playback.restartingEnded && playback.error == nil && !showsEndCard {
                ProgressView()
                    .controlSize(.large)
                    .tint(Color.reelText)
                    .padding(18)
                    .background(.ultraThinMaterial, in: Circle())
                    .overlay(Circle().strokeBorder(Color.reelHairlineStrong, lineWidth: 1))
                    .modifier(OnePage(width: endCardPage))
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
            if playback.preparing || playback.restartingEnded {
                VStack(spacing: 14) { ProgressView(); Text("Setting the scene…").font(.system(size: 13)).foregroundStyle(Color.reelMuted) }
                    .modifier(OnePage(width: endCardPage)).background(.black.opacity(0.8))
            }
            if let error = playback.error {
                VStack(spacing: 14) {
                    FailureView(message: error, retry: { retry() })
                    if effectiveBitrate != StreamQuality.original.rawValue && !preferences.bitrateLocked {
                        Button("Play at Original quality") { quality = StreamQuality.original.rawValue; retry(original: true) }.buttonStyle(QuietButton()).accessibilityIdentifier("originalQualityRecovery").padding(.bottom, 24)
                    }
                }
                .padding(.top, split ? 0 : insets.top + 56)
                .modifier(OnePage(width: endCardPage)).background(.black)
            }
            VStack(spacing: 8) {
                Spacer()
                if let audioError = playback.audioSelectionError { Text(audioError).accessibilityIdentifier("audioSelectionError") }
                if let syncError = playback.syncError { Text(syncError).accessibilityIdentifier("syncError") }
            }
            .font(.callout).foregroundStyle(.orange).multilineTextAlignment(.center)
            .padding(.horizontal, 24).padding(.bottom, split ? 16 : 140)
            .modifier(OnePage(width: endCardPage)).allowsHitTesting(false)
            if !split && showsEndCard { endCard(page: endCardPage) }
        }
        .clipped()
    }

    private func audioOnlyCanvas(split: Bool, page: CGFloat?) -> some View {
        VStack(spacing: split ? 10 : 18) {
            Artwork(item: item.thumbnailItem, backdrop: true, width: 600)
                .frame(width: split ? 140 : 220, height: split ? 79 : 124)
                .clipShape(RoundedRectangle(cornerRadius: ReelRadius.artwork, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: ReelRadius.artwork, style: .continuous).strokeBorder(Color.reelHairlineStrong, lineWidth: 1))
                .shadow(color: .black.opacity(0.55), radius: 18, y: 8)
            VStack(spacing: 4) {
                Label("Audio only", systemImage: "headphones")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.reelBlue)
                Text(item.title)
                    .font(split ? .subheadline.weight(.semibold) : .headline)
                    .foregroundStyle(Color.reelText)
                    .lineLimit(1)
                if item.Type == "Episode" {
                    Text(item.subtitle)
                        .font(.caption)
                        .foregroundStyle(Color.reelMuted)
                        .lineLimit(1)
                }
            }
            if !split {
                Button {
                    audioOnlyCover = false
                    ReelHaptics.light()
                } label: {
                    Label("Return to video", systemImage: "play.rectangle")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                }
                .buttonStyle(.glass)
                .accessibilityIdentifier("exitAudioOnlyMode")
            }
        }
        .padding(20)
        .modifier(OnePage(width: page))
        .background(Color.reelBackground.opacity(0.96))
    }

    private func shiftedSubtitleOverlay(height: CGFloat) -> some View {
        TimelineView(.periodic(from: .now, by: 0.1)) { _ in
            let current = playback.player.currentTime().seconds
            if let text = WebVTTParser.activeText(in: subtitleCueLoader.cues, at: current, offsetSeconds: subtitleOffsetSeconds) {
                let baseSize: CGFloat = 18
                let scaledSize = baseSize * CGFloat(subtitleStyle.sizePercent) / 100.0
                let weight: Font.Weight = {
                    switch subtitleStyle.fontWeight {
                    case .regular: return .regular
                    case .semibold: return .semibold
                    case .bold: return .bold
                    }
                }()
                let bottomFraction = max(0.04, (100 - subtitleStyle.linePositionFromTopPercent) / 100.0)
                VStack {
                    Spacer(minLength: 0)
                    Text(text)
                        .font(.system(size: scaledSize, weight: weight))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .shadow(color: .black.opacity(subtitleStyle.backgroundOpacity <= 0.01 ? 0.9 : 0.4), radius: 3, y: 1)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(
                            Color.black.opacity(subtitleStyle.backgroundOpacity),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )
                        .padding(.horizontal, 24)
                        .padding(.bottom, max(16, height * bottomFraction))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func edgeHUDView(_ hud: EdgeHUD, insets: EdgeInsets) -> some View {
        let isBrightness = hud.kind == .brightness
        let icon: String
        if isBrightness {
            icon = hud.level < 0.35 ? "sun.min.fill" : "sun.max.fill"
        } else if hud.level <= 0.01 {
            icon = "speaker.slash.fill"
        } else if hud.level < 0.35 {
            icon = "speaker.wave.1.fill"
        } else if hud.level < 0.7 {
            icon = "speaker.wave.2.fill"
        } else {
            icon = "speaker.wave.3.fill"
        }
        let percent = Int((hud.level * 100).rounded())
        return HStack {
            if !isBrightness { Spacer() }
            VStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.reelText)
                GeometryReader { bar in
                    ZStack(alignment: .bottom) {
                        Capsule()
                            .fill(Color.white.opacity(0.22))
                        Capsule()
                            .fill(Color.reelBlue)
                            .frame(height: max(4, bar.size.height * CGFloat(hud.level)))
                    }
                }
                .frame(width: 6, height: 92)
                Text("\(percent)%")
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(Color.reelMuted)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 14)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.reelHairlineStrong, lineWidth: 1))
            .shadow(color: .black.opacity(0.45), radius: 14, y: 6)
            .padding(.horizontal, max(20, (isBrightness ? insets.leading : insets.trailing) + 14))
            if isBrightness { Spacer() }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isBrightness ? "Brightness \(percent) percent" : "Volume \(percent) percent")
    }

    private func notice(_ text: String, systemImage: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: systemImage).font(.system(size: 34, weight: .regular))
            Text(text).font(.subheadline.weight(.medium))
        }
        .foregroundStyle(Color.reelMuted).accessibilityElement(children: .combine)
        .allowsHitTesting(false)
    }

    // MARK: Gesture handlers

    private func handleSingleTap(at location: CGPoint, width: CGFloat, split: Bool) {
        if screenLocked {
            showUnlockPrompt()
            return
        }
        if holdingFastSpeed {
            endHoldSpeed()
            return
        }
        if let pulse = seekPulse, !playback.preparing, playback.error == nil, !showsEndCard, !playback.syncPlayManaged {
            let zone = PlayerGestureRouter.classifyTap(x: location.x, width: width)
            if (zone == .left && !pulse.forward) || (zone == .right && pulse.forward) {
                triggerDoubleTapSkip(forward: pulse.forward)
                return
            }
        }
        if split || !chromeVisible || keepsControlsVisible {
            revealControls()
            return
        }
        chromeTask?.cancel()
        chromeVisible = false
    }

    private func handleDoubleTap(at location: CGPoint, width: CGFloat, fill: Bool) {
        guard !screenLocked else {
            showUnlockPrompt()
            return
        }
        let zone = PlayerGestureRouter.classifyTap(x: location.x, width: width)
        let canSkip = !playback.preparing && playback.error == nil && !showsEndCard && !playback.syncPlayManaged
        switch zone {
        case .left where canSkip:
            triggerDoubleTapSkip(forward: false)
        case .right where canSkip:
            triggerDoubleTapSkip(forward: true)
        default:
            toggleVideoScale(currentlyFill: fill)
        }
    }

    private func handleSurfaceDragChanged(_ value: DragGesture.Value, width: CGFloat, height: CGFloat, split: Bool) {
        if activeDragIntent == nil {
            guard let intent = PlayerGestureRouter.classifyDrag(
                startX: value.startLocation.x,
                width: width,
                translation: value.translation,
                isTabletop: split,
                isLocked: screenLocked,
                isScrubbing: scrubbing,
                isHoldingSpeed: holdingFastSpeed,
                isSheetShown: sheetShown
            ) else { return }
            activeDragIntent = intent
            dragBaselineY = value.translation.height
            switch intent {
            case .brightness:
                dragInitialLevel = ScreenBrightnessController.currentBrightness()
                ReelHaptics.selection()
            case .volume:
                dragInitialLevel = volumeController.currentVolume()
                ReelHaptics.selection()
            case .dismiss, .ignored:
                break
            }
        }
        guard let intent = activeDragIntent else { return }
        switch intent {
        case .brightness:
            let next = PlayerGestureRouter.adjustNormalizedValue(
                initial: dragInitialLevel,
                verticalDelta: value.translation.height - dragBaselineY,
                travelHeight: height
            )
            ScreenBrightnessController.setBrightness(next)
            showEdgeHUD(kind: .brightness, level: next, autoHide: false)
        case .volume:
            let next = PlayerGestureRouter.adjustNormalizedValue(
                initial: dragInitialLevel,
                verticalDelta: value.translation.height - dragBaselineY,
                travelHeight: height
            )
            volumeController.setVolume(next)
            showEdgeHUD(kind: .volume, level: next, autoHide: false)
        case .dismiss:
            dismissDragY = PlayerGestureRouter.dismissOffset(for: value.translation.height)
        case .ignored:
            break
        }
    }

    private func handleSurfaceDragEnded(_ value: DragGesture.Value) {
        let intent = activeDragIntent
        activeDragIntent = nil
        switch intent {
        case .brightness, .volume:
            scheduleEdgeHUDHide()
        case .dismiss:
            if PlayerGestureRouter.shouldDismiss(translationY: value.translation.height, predictedEndY: value.predictedEndTranslation.height) {
                ReelHaptics.light()
                dismissDragY = 0
                close()
            } else {
                withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.8)) {
                    dismissDragY = 0
                }
            }
        case .ignored, nil:
            if dismissDragY > 0 {
                withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.8)) {
                    dismissDragY = 0
                }
            }
        }
    }

    private func cancelSurfaceDrag() {
        let previous = activeDragIntent
        activeDragIntent = nil
        if previous == .brightness || previous == .volume {
            scheduleEdgeHUDHide()
        }
        if dismissDragY > 0 {
            withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.8)) {
                dismissDragY = 0
            }
        }
    }

    private func resetActiveGestures() {
        endHoldSpeed()
        activeDragIntent = nil
        dismissDragY = 0
        edgeHUDTask?.cancel()
        edgeHUD = nil
    }

    private func showEdgeHUD(kind: EdgeHUD.Kind, level: Float, autoHide: Bool) {
        edgeHUDTask?.cancel()
        edgeHUD = EdgeHUD(kind: kind, level: level)
        if autoHide { scheduleEdgeHUDHide() }
    }

    private func scheduleEdgeHUDHide() {
        edgeHUDTask?.cancel()
        edgeHUDTask = Task { @MainActor in
            do { try await Task.sleep(for: .milliseconds(900)) } catch { return }
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { edgeHUD = nil }
        }
    }

    private func showUnlockPrompt() {
        unlockPromptTask?.cancel()
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { unlockPromptVisible = true }
        unlockPromptTask = Task { @MainActor in
            do { try await Task.sleep(for: .seconds(3.5)) } catch { return }
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { unlockPromptVisible = false }
        }
    }

    private func setScreenLocked(_ locked: Bool) {
        screenLocked = locked
        ReelHaptics.medium()
        if locked {
            resetActiveGestures()
            showingChaptersDrawer = false
            chromeTask?.cancel()
            chromeVisible = false
            showUnlockPrompt()
        } else {
            unlockPromptTask?.cancel()
            unlockPromptVisible = false
            revealControls()
        }
    }

    private func triggerDoubleTapSkip(forward: Bool) {
        let delta = forward ? preferences.forwardSkip() : preferences.rewindSkip()
        playback.skip(forward ? Double(delta) : -Double(delta))
        ReelHaptics.light()
        let nextTotal = (seekPulse?.forward == forward ? (seekPulse?.seconds ?? 0) : 0) + delta
        let nextNonce = (seekPulse?.nonce ?? 0) + 1
        withAnimation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.78)) {
            seekPulse = SeekPulse(forward: forward, seconds: nextTotal, nonce: nextNonce)
        }
        seekPulseTask?.cancel()
        seekPulseTask = Task { @MainActor in
            do { try await Task.sleep(for: .milliseconds(850)) } catch { return }
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { seekPulse = nil }
        }
    }

    private func toggleVideoScale(currentlyFill: Bool) {
        videoScale = currentlyFill ? "fit" : "fill"
        ReelHaptics.soft()
        let label = currentlyFill ? "Fit to screen" : "Fill screen"
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { scaleBadge = label }
        scaleBadgeTask?.cancel()
        scaleBadgeTask = Task { @MainActor in
            do { try await Task.sleep(for: .milliseconds(900)) } catch { return }
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { scaleBadge = nil }
        }
    }

    private func beginHoldSpeed() {
        guard !holdingFastSpeed, !preferences.rateLocked, !playback.syncPlayManaged,
              playback.isPlaying, !playback.preparing, playback.error == nil, !showsEndCard,
              playback.speed < 1.99 else { return }
        speedBeforeHold = playback.speed
        holdingFastSpeed = true
        playback.speed = 2.0
        ReelHaptics.medium()
    }

    private func endHoldSpeed() {
        guard holdingFastSpeed else { return }
        holdingFastSpeed = false
        playback.speed = speedBeforeHold
        ReelHaptics.soft()
    }

    // MARK: Controls over the picture

    /// Closed, open flat and book postures: the controls float over the picture and fade
    /// after a few seconds of playback.
    private func overlay(stage: PlayerStage, insets: EdgeInsets) -> some View {
        // Each edge keeps its own inset: a foldable's outer screen reserves a strip on one side only.
        let leading = max(20, insets.leading + 8), trailing = max(20, insets.trailing + 8)
        return ZStack(alignment: .top) {
            // Faded controls leave the hierarchy entirely: glass buttons kept at zero
            // opacity stayed reachable to VoiceOver and to taps.
            if controlsShown {
                ZStack(alignment: .top) {
                    // Shades keep the controls legible over a bright picture; they take no touches.
                    VStack(spacing: 0) {
                        LinearGradient(colors: [.black.opacity(0.6), .clear], startPoint: .top, endPoint: .bottom).frame(height: insets.top + 140)
                        Spacer(minLength: 0)
                        if !showsEndCard {
                            LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom)
                                .frame(height: insets.bottom + (showingChaptersDrawer ? 290 : 180))
                        }
                    }.allowsHitTesting(false)
                    VStack(spacing: 0) {
                        header(fold: stage.fold, width: stage.video.width, leading: leading, trailing: trailing)
                            .padding(.top, insets.top + 10)
                        Spacer(minLength: 0)
                        // At the end the card under these controls offers what comes next; only the header stays.
                        if !showsEndCard {
                            // Held like a book, the timeline keeps to the transport's page: a thumb
                            // cannot scrub across the fold.
                            let page = stage.controlsPage
                            let padLeading = page.map { max(leading, $0.minX + FoldSpread.gutter) } ?? leading
                            let padTrailing = page.map { max(trailing, stage.video.maxX - $0.maxX + FoldSpread.gutter) } ?? trailing
                            VStack(alignment: .leading, spacing: 10) {
                                if showingChaptersDrawer && hasChapters {
                                    VisualChaptersStrip(
                                        itemID: item.id,
                                        chapters: item.Chapters ?? [],
                                        duration: resolvedDuration,
                                        currentSeconds: playback.player.currentTime().seconds,
                                        api: playback.method == "Offline" ? nil : session.api,
                                        store: trickplayStore,
                                        assetProvider: { playback.player.currentItem?.asset }
                                    ) { chapter in
                                        playback.seek(to: chapter.StartPositionTicks)
                                        revealControls()
                                    }
                                    .transition(.move(edge: .bottom).combined(with: .opacity))
                                }
                                HStack(spacing: 8) {
                                    if hasChapters && !playback.syncPlayManaged {
                                        Button {
                                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                                                showingChaptersDrawer.toggle()
                                            }
                                            ReelHaptics.selection()
                                            revealControls()
                                        } label: {
                                            Label("Chapters", systemImage: showingChaptersDrawer ? "chevron.down" : "list.bullet.rectangle")
                                                .font(.caption.weight(.semibold))
                                                .padding(.horizontal, 12)
                                                .frame(minHeight: 34)
                                        }
                                        .buttonStyle(.glass)
                                        .accessibilityIdentifier("playerChaptersDrawerToggle")
                                    }
                                    if let a = abLoop.pointA {
                                        abLoopOverlayPill(start: a, end: abLoop.pointB)
                                    }
                                    Spacer(minLength: 0)
                                    if !playback.isPlaying && !playback.preparing && !playback.ended && playback.error == nil && !playback.syncPlayManaged {
                                        frameStepPillGroup
                                    }
                                }
                                timeline
                            }
                            .padding(.leading, padLeading)
                            .padding(.trailing, padTrailing)
                            .padding(.bottom, max(insets.bottom, 12) + 4)
                        }
                    }
                    // A failed stream has nothing to play, and its message sits where the transport would.
                    if !showsEndCard && playback.error == nil { transport.position(stage.transportCenter) }
                }
                .transition(.opacity)
            }
        }
        .simultaneousGesture(TapGesture().onEnded { if !screenLocked { revealControls() } })
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: controlsShown)
    }

    private var frameStepPillGroup: some View {
        HStack(spacing: 6) {
            Button {
                ReelHaptics.selection()
                playback.stepFrame(forward: false)
                revealControls()
            } label: {
                Image(systemName: "backward.frame.fill")
                    .font(.caption.weight(.semibold))
                    .frame(width: 34, height: 34)
            }
            .buttonStyle(.glass).buttonBorderShape(.circle)
            .accessibilityLabel("Step back one frame")
            .accessibilityIdentifier("overlayFrameStepBack")
            Button {
                ReelHaptics.selection()
                playback.stepFrame(forward: true)
                revealControls()
            } label: {
                Image(systemName: "forward.frame.fill")
                    .font(.caption.weight(.semibold))
                    .frame(width: 34, height: 34)
            }
            .buttonStyle(.glass).buttonBorderShape(.circle)
            .accessibilityLabel("Step forward one frame")
            .accessibilityIdentifier("overlayFrameStepForward")
        }
    }

    private func abLoopOverlayPill(start: Double, end: Double?) -> some View {
        Button {
            abLoop.clear()
            playback.setABLoop(start: nil, end: nil)
            ReelHaptics.light()
            revealControls()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "repeat")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(Color.reelBlue)
                Text(end.map { "Loop \(TrickplayScrubber.timestamp(start)) to \(TrickplayScrubber.timestamp($0))" }
                     ?? "Loop A \(TrickplayScrubber.timestamp(start))")
                    .font(.caption.weight(.semibold).monospacedDigit())
                Image(systemName: "xmark")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(Color.reelMuted)
            }
            .padding(.horizontal, 11)
            .frame(minHeight: 34)
        }
        .buttonStyle(.glass)
        .accessibilityLabel("Clear A-B loop")
    }

    private var unlockPill: some View {
        Button {
            setScreenLocked(false)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "lock.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.reelBlue)
                Text("Screen locked · Tap to unlock")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.reelText)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.reelHairlineStrong, lineWidth: 1))
            .shadow(color: .black.opacity(0.5), radius: 14, y: 6)
        }
        .buttonStyle(ReelCardButtonStyle(scale: 0.96))
        .accessibilityLabel("Unlock screen")
        .accessibilityIdentifier("playerScreenUnlock")
    }

    private func autoSkipBanner(_ toast: (segmentStartTicks: Int64, label: String)) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "forward.end.fill")
                .font(.caption.weight(.bold))
                .foregroundStyle(Color.reelBlue)
            Text(toast.label)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.reelText)
            Button("Undo") {
                autoSkipToastTask?.cancel()
                autoSkipToast = nil
                autoSkippedSegmentID = nil
                if let accountID = currentAccountID, let seriesID = currentSeriesID {
                    SeriesIntroSkipMemory.shared.setAlwaysSkipIntro(false, accountID: accountID, seriesID: seriesID)
                    alwaysSkipSeriesIntro = false
                }
                playback.seek(to: toast.segmentStartTicks)
                ReelHaptics.light()
            }
            .font(.subheadline.weight(.bold))
            .foregroundStyle(Color.reelBlue)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.reelHairlineStrong, lineWidth: 1))
        .shadow(color: .black.opacity(0.45), radius: 12, y: 4)
    }

    private func statsOverlayCard(compact: Bool, maxWidth: CGFloat = 310) -> some View {
        let snapshot = liveStatsSnapshot ?? PlayerStatsSnapshot.capture(
            player: playback.player,
            source: playback.currentMediaSource,
            method: playback.method,
            audioIndex: playback.currentAudioIndex,
            dialogueBoost: playback.dialogueBoost,
            backgroundAudio: playback.backgroundAudioEnabled
        )
        let isDirect = snapshot.playMethod == "Direct Play"
        return VStack(alignment: .leading, spacing: compact ? 4 : 6) {
            HStack(spacing: 8) {
                Text(snapshot.playMethod)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(isDirect ? Color.reelBackground : Color.reelText)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(isDirect ? Color.reelBlue : Color.orange.opacity(0.85), in: Capsule())
                Text(snapshot.resolution)
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(Color.reelText)
                if snapshot.dynamicRange != "SDR" {
                    Text(snapshot.dynamicRange)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.reelBlue)
                }
                Spacer(minLength: 4)
                if !compact {
                    Button {
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                            statsHUDCollapsed.toggle()
                        }
                    } label: {
                        Image(systemName: statsHUDCollapsed ? "chevron.down" : "chevron.up")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(Color.reelMuted)
                            .frame(width: 24, height: 24)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(statsHUDCollapsed ? "Expand playback stats" : "Collapse playback stats")
                }
                Button {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                        showingStatsHUD = false
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(Color.reelMuted)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Hide playback stats")
            }
            if !statsHUDCollapsed || compact {
                HStack(spacing: 10) {
                    Label(snapshot.videoCodec, systemImage: "film")
                    Label(snapshot.audioSummary, systemImage: "waveform")
                }
                .font(.caption2.monospacedDigit())
                .foregroundStyle(Color.reelMuted)
                .lineLimit(1)
                HStack(spacing: 10) {
                    Text("Rate \(snapshot.bitrateSummary)")
                    Text("Buf \(String(format: "%.1fs", snapshot.bufferAheadSeconds))")
                    Text("Drop \(snapshot.droppedFrames)")
                    if snapshot.stalls > 0 {
                        Text("Stalls \(snapshot.stalls)").foregroundStyle(.orange)
                    }
                }
                .font(.caption2.monospacedDigit())
                .foregroundStyle(Color.reelMuted)
                .lineLimit(1)
                if !compact {
                    let health = min(1.0, max(0.04, snapshot.bufferAheadSeconds / 12.0))
                    GeometryReader { geo in
                        Capsule()
                            .fill(Color.white.opacity(0.15))
                            .overlay(alignment: .leading) {
                                Capsule()
                                    .fill(snapshot.bufferAheadSeconds < 2 ? Color.orange : Color.reelBlue)
                                    .frame(width: geo.size.width * health)
                            }
                    }
                    .frame(height: 3)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, compact ? 8 : 10)
        .frame(maxWidth: compact ? .infinity : maxWidth, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.reelHairlineStrong, lineWidth: 1))
        .shadow(color: .black.opacity(0.45), radius: 12, y: 4)
        .accessibilityIdentifier("playerStatsHUD")
    }

    /// Close and title on the leading side, route and sheet buttons on the trailing side. Held
    /// like a book, each group stays on its own page; otherwise the buttons carry their names
    /// when everything fits on one line.
    @ViewBuilder private func header(fold: CGRect?, width: CGFloat, leading: CGFloat, trailing: CGFloat) -> some View {
        if let fold {
            HStack(spacing: 0) {
                HStack(spacing: 12) { closeButton; titleBlock }
                    .frame(width: max(0, fold.minX - leading - FoldSpread.gutter), alignment: .leading)
                Spacer(minLength: fold.width + 2 * FoldSpread.gutter)
                HStack(spacing: 10) { lockButton; routeButtons; sheetButtons(labels: false) }
                    .frame(width: max(0, width - fold.maxX - trailing - FoldSpread.gutter), alignment: .trailing)
            }
            .padding(.leading, leading).padding(.trailing, trailing)
        } else {
            // Names on the buttons when everything fits, then icons, then (narrow portrait
            // screens such as a foldable's outer one) the title on its own line below.
            ViewThatFits(in: .horizontal) {
                headerRow(labels: true)
                headerRow(labels: false)
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        closeButton
                        Spacer(minLength: 12)
                        lockButton; routeButtons; sheetButtons(labels: false)
                    }
                    titleBlock.padding(.leading, 4)
                }
            }
            .padding(.leading, leading).padding(.trailing, trailing)
        }
    }

    private func headerRow(labels: Bool) -> some View {
        HStack(spacing: 12) {
            closeButton
            titleBlock
            Spacer(minLength: 12)
            HStack(spacing: 10) { lockButton; routeButtons; sheetButtons(labels: labels) }
        }
    }

    private var lockButton: some View {
        Button { setScreenLocked(!screenLocked) } label: {
            Image(systemName: screenLocked ? "lock.fill" : "lock.open")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(screenLocked ? Color.reelBlue : .white)
                .frame(width: 44, height: 44)
        }
        .buttonStyle(.glass).buttonBorderShape(.circle)
        .accessibilityLabel(screenLocked ? "Unlock screen" : "Lock screen")
        .accessibilityIdentifier("playerScreenLock")
    }

    // MARK: Tabletop Precision Console

    /// Folded with the hinge across the screen: the picture keeps the top half completely free
    /// of chrome and every control, scrub preview, chapter strip, and pro quick pill lives here.
    private func tabletopPanel(insets: EdgeInsets, panelHeight: CGFloat) -> some View {
        let leading = max(24, insets.leading + 12), trailing = max(24, insets.trailing + 12)
        let roomy = panelHeight >= 275
        return VStack(spacing: roomy ? 10 : 8) {
            HStack(spacing: 12) {
                closeButton
                titleBlock
                Spacer(minLength: 12)
                HStack(spacing: 8) {
                    routeButtons
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) { sheetButtons(labels: true) }
                        HStack(spacing: 8) { sheetButtons(labels: false) }
                    }
                }
            }

            if roomy {
                tabletopDeckStrip
            }

            TrickplayScrubber(
                itemID: item.id,
                mediaSourceID: playback.currentSourceID,
                duration: resolvedDuration,
                api: playback.method == "Offline" ? nil : session.api,
                currentTime: { playback.player.currentTime().seconds },
                seek: { playback.seek(to: Int64($0 * ticksPerSecond)); revealControls() },
                identifier: "playerTimeline",
                chapters: item.Chapters ?? [],
                segments: allSegments,
                abLoopRange: activeABLoopRange,
                sharedStore: trickplayStore,
                assetProvider: { playback.player.currentItem?.asset },
                playbackRate: Double(playback.speed),
                inlinePreviewMode: true,
                onPreviewUpdate: { tabletopScrubPreview = $0 },
                onScrubbingChanged: { scrubbing = $0; revealControls() }
            )
            .disabled(playback.preparing || playback.error != nil || screenLocked)
            .accessibilityHidden(sheetShown)

            HStack(spacing: 12) {
                HStack(spacing: 8) {
                    if !screenLocked {
                        segmentSkip
                        nextEpisodeButton
                        if !playback.isPlaying && !playback.preparing && !playback.ended && playback.error == nil && !playback.syncPlayManaged {
                            frameStepPillGroup
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                transport
                    .layoutPriority(1)
                    .disabled(screenLocked)
                    .opacity(screenLocked ? 0.35 : 1)

                tabletopQuickPills
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .padding(.leading, leading).padding(.trailing, trailing)
        .padding(.top, roomy ? 12 : 10).padding(.bottom, max(insets.bottom, 10))
        .opacity(controlsShown || screenLocked ? 1 : 0.4)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.24), value: controlsShown)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.reelBackground)
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture().onEnded { if !screenLocked { revealControls() } })
        .accessibilityIdentifier("playerTabletopPanel")
    }

    @ViewBuilder private var tabletopDeckStrip: some View {
        if let preview = tabletopScrubPreview {
            HStack(spacing: 12) {
                if let thumb = preview.thumbnail {
                    Image(uiImage: thumb)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 112, height: 63)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.reelHairlineStrong, lineWidth: 1))
                        .accessibilityLabel("Preview at \(TrickplayScrubber.timestamp(preview.position))")
                        .accessibilityIdentifier("trickplayThumbnail")
                } else if preview.loadingThumbnail {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.reelSurfaceRaised)
                        .frame(width: 112, height: 63)
                        .overlay { ProgressView().controlSize(.small) }
                }
                VStack(alignment: .leading, spacing: 3) {
                    if let chapter = preview.chapterName {
                        Text(chapter).font(.subheadline.weight(.semibold)).foregroundStyle(Color.reelText).lineLimit(1)
                    } else if let seg = preview.segmentLabel {
                        Text(seg).font(.subheadline.weight(.semibold)).foregroundStyle(Color.reelBlue).lineLimit(1)
                    }
                    HStack(spacing: 8) {
                        Text(TrickplayScrubber.timestamp(preview.position))
                            .font(.subheadline.weight(.bold).monospacedDigit())
                            .foregroundStyle(Color.reelBlue)
                        if abs(preview.delta) >= 2 {
                            Text((preview.delta > 0 ? "+" : "−") + TrickplayScrubber.timestamp(abs(preview.delta)))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(Color.reelMuted)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.reelSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.reelHairline, lineWidth: 1))
        } else if showingStatsHUD {
            statsOverlayCard(compact: true)
        } else if hasChapters && !screenLocked {
            VisualChaptersStrip(
                itemID: item.id,
                chapters: item.Chapters ?? [],
                duration: resolvedDuration,
                currentSeconds: playback.player.currentTime().seconds,
                api: playback.method == "Offline" ? nil : session.api,
                store: trickplayStore,
                assetProvider: { playback.player.currentItem?.asset },
                compact: true
            ) { chapter in
                playback.seek(to: chapter.StartPositionTicks)
                revealControls()
            }
        }
    }

    private var tabletopQuickPills: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                tabletopPill(
                    icon: screenLocked ? "lock.fill" : "lock.open",
                    label: screenLocked ? "Unlock" : "Lock",
                    active: screenLocked
                ) {
                    setScreenLocked(!screenLocked)
                }
                if !screenLocked {
                    tabletopPill(
                        icon: "ear.and.waveform",
                        label: "Night",
                        active: dialogueBoostStored
                    ) {
                        dialogueBoostStored.toggle()
                        ReelHaptics.selection()
                        revealControls()
                    }
                    tabletopPill(
                        icon: "chart.bar.xaxis",
                        label: "Stats",
                        active: showingStatsHUD
                    ) {
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                            showingStatsHUD.toggle()
                        }
                        ReelHaptics.selection()
                        revealControls()
                    }
                    if !playback.syncPlayManaged && !preferences.rateLocked {
                        Menu {
                            ForEach([Float(0.5), 0.75, 1, 1.25, 1.5, 2], id: \.self) { rate in
                                Button {
                                    playback.speed = rate
                                    ReelHaptics.selection()
                                    revealControls()
                                } label: {
                                    if abs(playback.speed - rate) < 0.01 {
                                        Label(String(format: "%g×", rate), systemImage: "checkmark")
                                    } else {
                                        Text(String(format: "%g×", rate))
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "gauge.with.needle").font(.caption.weight(.semibold))
                                Text(String(format: "%g×", playback.speed)).font(.caption.weight(.semibold).monospacedDigit())
                            }
                            .foregroundStyle(abs(playback.speed - 1) > 0.01 ? Color.reelBlue : Color.reelText)
                            .padding(.horizontal, 10)
                            .frame(minHeight: 36)
                            .background(Color.reelFill, in: Capsule())
                            .overlay(Capsule().strokeBorder(abs(playback.speed - 1) > 0.01 ? Color.reelBlue.opacity(0.45) : Color.reelHairline, lineWidth: 1))
                        }
                        .accessibilityLabel("Console playback speed \(String(format: "%g", playback.speed)) times")
                    }
                    if !playback.syncPlayManaged {
                        tabletopPill(
                            icon: "repeat",
                            label: abLoop.isActive ? "Loop" : (abLoop.pointA != nil ? "Set B" : "A-B"),
                            active: abLoop.pointA != nil
                        ) {
                            cycleABLoop()
                            revealControls()
                        }
                    }
                    tabletopPill(
                        icon: "captions.bubble",
                        label: subtitleOffsetSeconds == 0 ? "Subs" : SubtitleTimingOffset.formatted(subtitleOffsetSeconds),
                        active: abs(subtitleOffsetSeconds) >= 0.05 || !subtitleStyle.isSystemDefault
                    ) {
                        showingSubtitleAppearance = true
                        showingOptions = true
                    }
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private func tabletopPill(icon: String, label: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon).font(.caption.weight(.semibold))
                Text(label).font(.caption.weight(.semibold)).lineLimit(1)
            }
            .foregroundStyle(active ? Color.reelBackground : Color.reelText)
            .padding(.horizontal, 10)
            .frame(minHeight: 36)
            .background(active ? Color.reelBlue : Color.reelFill, in: Capsule())
            .overlay(Capsule().strokeBorder(active ? Color.reelBlue : Color.reelHairline, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    // MARK: Shared controls

    private var closeButton: some View {
        Button { close() } label: {
            Image(systemName: "xmark").font(.system(size: 17, weight: .semibold)).frame(width: 44, height: 44)
        }
        .buttonStyle(.glass).buttonBorderShape(.circle)
        .accessibilityLabel("Close player").accessibilityIdentifier("closePlayer")
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(item.title).font(.headline).lineLimit(1)
            if item.Type == "Episode" { Text(item.subtitle).font(.subheadline).foregroundStyle(.white.opacity(0.72)).lineLimit(1) }
        }
        .accessibilityElement(children: .combine).accessibilityIdentifier("playerTitle")
        .shadow(color: .black.opacity(0.4), radius: 6)
        // Takes its width before the spacer beside it, and truncates only when the row is full.
        .layoutPriority(1)
    }

    /// AirPlay and picture in picture, which AVKit's own controls used to offer.
    @ViewBuilder private var routeButtons: some View {
        if !playback.syncPlayManaged {
            AirPlayRouteButton(tint: .white, activeTint: UIColor(Color.reelBlue))
                .frame(width: 44, height: 44)
                .glassEffect(in: Circle())
                .accessibilityIdentifier("playerAirPlay")
            if !playback.backgroundAudioEnabled && (pictureInPicture.isPossible || pictureInPicture.isActive) {
                Button { pictureInPicture.toggle() } label: {
                    Image(systemName: pictureInPicture.isActive ? "pip.exit" : "pip.enter")
                        .font(.system(size: 17, weight: .semibold)).frame(width: 44, height: 44)
                }
                .buttonStyle(.glass).buttonBorderShape(.circle)
                .accessibilityLabel(pictureInPicture.isActive ? "Exit picture in picture" : "Picture in picture")
                .accessibilityIdentifier("playerPictureInPicture")
            }
        }
    }

    @ViewBuilder private func sheetButtons(labels: Bool) -> some View {
        if !playback.syncPlayManaged, !preferences.rateLocked, abs(playback.speed - 1) > 0.01, !holdingFastSpeed {
            Button {
                playback.speed = 1
                ReelHaptics.selection()
                revealControls()
            } label: {
                Text(String(format: "%g×", playback.speed))
                    .font(.subheadline.weight(.bold).monospacedDigit())
                    .foregroundStyle(Color.reelBlue)
                    .padding(.horizontal, 12).frame(minHeight: 44)
            }
            .buttonStyle(.glass)
            .accessibilityLabel("Playback speed \(String(format: "%g", playback.speed)) times, tap to reset")
        }
        if playback.syncPlayManaged {
            Button { showingGroup = true } label: { headerLabel("Group", systemImage: "person.2.wave.2", labels: labels) }
                .buttonStyle(.glass).accessibilityLabel("Group controls").accessibilityIdentifier("groupControls")
        }
        if offersEpisodes {
            Button { showingEpisodes = true } label: { headerLabel("Episodes", systemImage: "rectangle.stack", labels: labels) }
                .buttonStyle(.glass).accessibilityLabel("Episodes").accessibilityIdentifier("playerEpisodes")
        }
        Button { showingOptions = true } label: { headerLabel("Playback options", systemImage: "slider.horizontal.3", labels: labels) }
            .buttonStyle(.glass).accessibilityLabel("Playback options").accessibilityIdentifier("playbackOptions")
    }

    @ViewBuilder private func headerLabel(_ title: String, systemImage: String, labels: Bool) -> some View {
        if labels {
            // Never truncated: when the names don't fit, the row switches to icons.
            Label(title, systemImage: systemImage).font(.subheadline.weight(.semibold)).fixedSize().frame(minHeight: 44)
        } else {
            Image(systemName: systemImage).font(.system(size: 17, weight: .semibold)).frame(width: 44, height: 44)
        }
    }

    /// The transport's sizes; the book posture keeps its whole width clear of the fold.
    enum TransportMetrics {
        static let skip: CGFloat = 52
        static let play: CGFloat = 68
        static let spacing: CGFloat = 30
        static var width: CGFloat { skip * 2 + play + spacing * 2 }
    }

    /// Skip back, play or pause, skip forward. The same three buttons sit over the picture and
    /// in the tabletop panel; the options sheet keeps its own copy for the managed group player.
    private var transport: some View {
        let back = preferences.rewindSkip(), forward = preferences.forwardSkip()
        return HStack(spacing: TransportMetrics.spacing) {
            skipButton(seconds: -back)
            Button { ReelHaptics.light(); playback.togglePause(); revealControls() } label: {
                Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                    .contentTransition(.symbolEffect(.replace))
                    .font(.system(size: 28, weight: .semibold)).frame(width: TransportMetrics.play, height: TransportMetrics.play)
                    .background(Color.reelText, in: Circle()).foregroundStyle(Color.reelBackground)
                    .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
                    .contentShape(Circle())
            }
            .buttonStyle(ReelCardButtonStyle(scale: 0.92))
            .accessibilityLabel(playback.isPlaying ? "Pause" : "Play")
            // Group playback has always exposed its on-picture play button as the group transport.
            .accessibilityIdentifier(playback.syncPlayManaged ? "transportPlayPause" : "playerPlayPause")
            skipButton(seconds: forward)
        }
        .disabled(playback.preparing || playback.error != nil || playback.ended)
        // Behind an open sheet the sheet's own copy is the one to use.
        .accessibilityHidden(sheetShown)
    }

    private func skipButton(seconds: Int) -> some View {
        let forward = seconds > 0, magnitude = abs(seconds)
        return Button { ReelHaptics.soft(); playback.skip(Double(seconds)); revealControls() } label: {
            Image(systemName: Self.skipSymbol(forward: forward, seconds: magnitude))
                .font(.system(size: 22, weight: .medium)).frame(width: TransportMetrics.skip, height: TransportMetrics.skip)
        }
        .buttonStyle(.glass).buttonBorderShape(.circle)
        .accessibilityLabel("\(forward ? "Forward" : "Back") \(magnitude) seconds")
        .accessibilityIdentifier(forward ? "playerSkipForward" : "playerSkipBack")
    }

    /// SF Symbols draws the interval into the arrow for these values only.
    static func skipSymbol(forward: Bool, seconds: Int) -> String {
        let base = forward ? "goforward" : "gobackward"
        return [5, 10, 15, 30, 45, 60, 75, 90].contains(seconds) ? "\(base).\(seconds)" : base
    }

    /// Scrubber with elapsed and remaining time, colored intro/credits regions, and A-B loop range.
    private var timeline: some View {
        TrickplayScrubber(
            itemID: item.id,
            mediaSourceID: playback.currentSourceID,
            duration: resolvedDuration,
            api: playback.method == "Offline" ? nil : session.api,
            currentTime: { playback.player.currentTime().seconds },
            seek: { playback.seek(to: Int64($0 * ticksPerSecond)); revealControls() },
            identifier: "playerTimeline",
            chapters: item.Chapters ?? [],
            segments: allSegments,
            abLoopRange: activeABLoopRange,
            sharedStore: trickplayStore,
            assetProvider: { playback.player.currentItem?.asset },
            playbackRate: Double(playback.speed),
            onScrubbingChanged: { scrubbing = $0; revealControls() }
        )
        .disabled(playback.preparing || playback.error != nil)
        .accessibilityHidden(sheetShown)
    }

    /// Skip Intro (or the current segment) while the server marks one; segments set to skip
    /// on their own or remembered per series are skipped here too.
    @ViewBuilder private var segmentSkip: some View {
        let active = allSegments
        if !active.isEmpty {
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                let seconds = playback.player.currentTime().seconds
                let ticks = seconds.isFinite ? Int64(max(0, seconds) * ticksPerSecond) : 0
                if let segment = active.first(where: { $0.StartTicks <= ticks && ticks < $0.EndTicks && $0.EndTicks > $0.StartTicks }) {
                    let rememberAutoIntro = segment.Type == "Intro" && alwaysSkipSeriesIntro && autoSkippedSegmentID != segment.id
                    if segment.Type == "Outro", preferences.segmentMode("Outro") == .ask, offersEpisodes, let nextEpisode {
                        // Once the credits roll, the next episode is the likelier choice than the rest of this one.
                        Button { ReelHaptics.medium(); playEpisode(nextEpisode) } label: {
                            Label("Next episode", systemImage: "forward.end.fill")
                                .font(.headline).lineLimit(1).padding(.horizontal, 20).frame(minHeight: 48)
                                .background(Color.reelText, in: Capsule()).foregroundStyle(Color.reelBackground)
                                .shadow(color: .black.opacity(0.4), radius: 14, y: 6)
                        }
                        .buttonStyle(ReelCardButtonStyle(scale: 0.96))
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .accessibilityLabel("Play \(nextEpisode.Name)")
                        .accessibilityIdentifier("creditsNextEpisode")
                    } else if (preferences.segmentMode(segment.Type) == .auto || rememberAutoIntro)
                        && !playback.syncPlayManaged && !playback.preparing && playback.error == nil {
                        Color.clear.frame(width: 0, height: 0).allowsHitTesting(false).task(id: segment.id) {
                            autoSkippedSegmentID = segment.id
                            playback.seek(to: segment.EndTicks)
                            if rememberAutoIntro {
                                showAutoSkipToast(startTicks: segment.StartTicks, label: "Skipped intro")
                            }
                        }
                    } else if autoSkippedSegmentID == segment.id && alwaysSkipSeriesIntro {
                        EmptyView()
                    } else if preferences.segmentMode(segment.Type) == .ask {
                        HStack(spacing: 8) {
                            if segment.Type == "Intro", let accountID = currentAccountID, let seriesID = currentSeriesID, !playback.syncPlayManaged {
                                Button {
                                    SeriesIntroSkipMemory.shared.setAlwaysSkipIntro(true, accountID: accountID, seriesID: seriesID)
                                    alwaysSkipSeriesIntro = true
                                    autoSkippedSegmentID = segment.id
                                    ReelHaptics.medium()
                                    playback.seek(to: segment.EndTicks)
                                    showAutoSkipToast(startTicks: segment.StartTicks, label: "Always skipping intros for this series")
                                } label: {
                                    Text("Always")
                                        .font(.subheadline.weight(.semibold))
                                        .padding(.horizontal, 14)
                                        .frame(minHeight: 48)
                                }
                                .buttonStyle(.glass)
                                .accessibilityLabel("Always skip intro for this series")
                                .accessibilityIdentifier("alwaysSkipSeriesIntro")
                            }
                            Button { ReelHaptics.medium(); playback.seek(to: segment.EndTicks); revealControls() } label: {
                                Label("Skip \(segment.Type.lowercased())", systemImage: "forward.end.fill")
                                    .font(.headline).lineLimit(1).padding(.horizontal, 20).frame(minHeight: 48)
                                    .background(Color.reelText, in: Capsule()).foregroundStyle(Color.reelBackground)
                                    .shadow(color: .black.opacity(0.4), radius: 14, y: 6)
                            }
                            .buttonStyle(ReelCardButtonStyle(scale: 0.96))
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                            .accessibilityIdentifier("skipSegment")
                        }
                    }
                }
            }
        }
    }

    private func showAutoSkipToast(startTicks: Int64, label: String) {
        autoSkipToastTask?.cancel()
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
            autoSkipToast = (startTicks, label)
        }
        autoSkipToastTask = Task { @MainActor in
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                autoSkipToast = nil
            }
        }
    }

    @ViewBuilder private var nextEpisodeButton: some View {
        if offersEpisodes, let nextEpisode {
            Button { playEpisode(nextEpisode) } label: {
                Label("Next episode", systemImage: "forward.end.fill").font(.subheadline.weight(.semibold)).fixedSize().frame(minHeight: 44)
            }
            .buttonStyle(.glass).disabled(playback.preparing)
            .accessibilityLabel("Play \(nextEpisode.Name)").accessibilityIdentifier("playerNextEpisode")
        }
    }

    private func close() {
        if playback.syncPlayManaged { Task { await syncPlay.leave() } }
        playback.stop(); playback.activeItem = nil
    }

    private func replay(_ endedID: UUID) {
        guard let api = session.api else { return }
        cancelledAutoplaySession = endedID
        autoplayRemaining = nil
        Task { await playback.replay(endedID: endedID, api: api, quality: StreamQuality(rawValue: quality) ?? .original, bitrate: effectiveBitrate) }
    }

    private func revealControls() {
        guard !screenLocked else { return }
        chromeTask?.cancel()
        chromeVisible = true
        guard !keepsControlsVisible else { return }
        chromeTask = Task { @MainActor in
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            guard !Task.isCancelled, !keepsControlsVisible, !screenLocked else { return }
            chromeVisible = false
        }
    }

    private func refreshAlwaysSkipPreference() {
        guard let accountID = currentAccountID, let seriesID = currentSeriesID else {
            alwaysSkipSeriesIntro = false
            return
        }
        alwaysSkipSeriesIntro = SeriesIntroSkipMemory.shared.shouldAlwaysSkipIntro(accountID: accountID, seriesID: seriesID)
    }

    private func loadSubtitleCuesForOffset() {
        subtitleCueLoader.loadIfNeeded(
            itemID: item.id,
            mediaSourceID: playback.currentSourceID,
            subtitleIndex: playback.currentSubtitleIndex,
            codec: activeSubtitleStream?.Codec,
            api: playback.method == "Offline" ? nil : session.api
        )
    }

    private func syncSubtitleOffsetOverlay(offset: Double) {
        if abs(offset) >= 0.05 {
            if subtitleCueLoader.cues.isEmpty && !subtitleCueLoader.loading {
                loadSubtitleCuesForOffset()
            }
            playback.setNativeSubtitlesSuppressed(!subtitleCueLoader.cues.isEmpty)
        } else {
            playback.setNativeSubtitlesSuppressed(false)
        }
    }

    private func cycleABLoop() {
        let now = playback.player.currentTime().seconds
        guard now.isFinite else { return }
        if abLoop.isActive {
            abLoop.clear()
        } else if abLoop.pointA == nil {
            abLoop.setA(now)
        } else {
            abLoop.setB(now)
        }
        playback.setABLoop(start: abLoop.pointA, end: abLoop.pointB)
        ReelHaptics.selection()
    }

    // MARK: End of playback

    /// `page` is the left page's width when the phone is held like a book: the card keeps to it.
    private func endCard(page: CGFloat?) -> some View {
        let maxCardWidth = page.map { min(600, max(240, $0 - 64)) } ?? 600
        let stackNextEpisode = dynamicTypeSize.isAccessibilitySize || (page != nil && maxCardWidth < 360)
        let thumbWidth: CGFloat = page != nil ? (stackNextEpisode ? min(200, maxCardWidth) : 156) : 200
        return VStack(alignment: .leading, spacing: 18) {
            Text(playback.syncPlayManaged ? "Watching together" : nextEpisode == nil ? "Finished watching" : "Up next").font(.largeTitle.bold())
            if playback.syncPlayManaged {
                Text("The next item follows your group’s queue.").foregroundStyle(Color.reelMuted)
                Button("Group controls") { showingGroup = true }.buttonStyle(PrimaryButton()).accessibilityIdentifier("groupControlsAtEnd")
            } else if let nextEpisode {
                (stackNextEpisode ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(alignment: .center, spacing: 16))) {
                    Artwork(item: nextEpisode.thumbnailItem, backdrop: true, width: 600)
                        .frame(width: thumbWidth, height: thumbWidth * 9 / 16).clipShape(RoundedRectangle(cornerRadius: ReelRadius.artwork))
                        .overlay(RoundedRectangle(cornerRadius: ReelRadius.artwork).strokeBorder(Color.reelHairlineStrong, lineWidth: 1))
                        .shadow(color: .black.opacity(0.4), radius: 14, y: 6)
                    VStack(alignment: .leading, spacing: 4) {
                        if !nextEpisode.episodeNumberText.isEmpty {
                            Text(nextEpisode.episodeNumberText).font(.subheadline.weight(.semibold)).foregroundStyle(Color.reelMuted)
                        }
                        Text(nextEpisode.Name).font(.title3.bold()).lineLimit(2)
                        if let autoplayRemaining {
                            Text("Playing in \(autoplayRemaining) seconds").font(.subheadline).foregroundStyle(Color.reelMuted)
                                .monospacedDigit().accessibilityIdentifier("nextEpisodeCountdown")
                        }
                    }
                }
                WrapLayout(spacing: 10, lineSpacing: 10) {
                    Button { playEpisode(nextEpisode) } label: { Label("Play now", systemImage: "play.fill") }
                        .buttonStyle(PrimaryButton()).accessibilityLabel("Play \(nextEpisode.Name)").accessibilityIdentifier("playNext")
                    if autoplayRemaining != nil {
                        Button("Cancel") {
                            cancelledAutoplaySession = playback.endedSessionID; self.autoplayRemaining = nil
                        }.buttonStyle(QuietButton()).accessibilityLabel("Cancel automatic next episode").accessibilityIdentifier("cancelNextEpisode")
                    }
                }
            }
            WrapLayout(spacing: 10, lineSpacing: 10) {
                if !playback.syncPlayManaged, let endedID = playback.endedSessionID {
                    if nextEpisode == nil {
                        Button { replay(endedID) } label: { Label("Play again", systemImage: "arrow.counterclockwise") }
                            .buttonStyle(PrimaryButton()).accessibilityIdentifier("replayPlayer")
                    } else {
                        Button { replay(endedID) } label: { Label("Play again", systemImage: "arrow.counterclockwise") }
                            .buttonStyle(QuietButton()).accessibilityIdentifier("replayPlayer")
                    }
                }
                Button("Back to your library") { playback.stop(); playback.activeItem = nil }.buttonStyle(QuietButton())
            }
        }
        .frame(maxWidth: maxCardWidth, alignment: .leading).padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .background(LinearGradient(colors: [.black.opacity(0.55), .black.opacity(0.94)], startPoint: .top, endPoint: .bottom))
    }

    // MARK: Options sheet

    /// The playback options sheet. What people come here for leads: the title with play and pause (the sheet
    /// covers the picture's own controls), then subtitles and audio, then speed, sleep and chapters, then tools.
    private var companion: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                nowPlayingPanel
                PlayerStreamControls(item: item, quality: $quality)
                playbackChips
                if hasChapters && !playback.syncPlayManaged {
                    VStack(alignment: .leading, spacing: 10) {
                        Eyebrow(text: "Chapters")
                        VisualChaptersStrip(
                            itemID: item.id,
                            chapters: item.Chapters ?? [],
                            duration: resolvedDuration,
                            currentSeconds: playback.player.currentTime().seconds,
                            api: playback.method == "Offline" ? nil : session.api,
                            store: trickplayStore,
                            assetProvider: { playback.player.currentItem?.asset }
                        ) { chapter in
                            playback.seek(to: chapter.StartPositionTicks)
                        }
                    }
                    .accessibilityIdentifier("playerVisualChaptersStrip")
                }
                subtitleTimingAndStyleSection
                proPlaybackToolsSection
                if item.Type == "Episode", playback.method != "Offline", !playback.syncPlayManaged { episodeControls }
                if let api = session.api, playback.method != "Offline", !playback.syncPlayManaged {
                    ReceiverRoutesView(item: item, api: api, bitrate: preferences.bitrate(local: quality), mediaSourceID: playback.currentSourceID,
                                       position: { playback.ended ? 0 : playback.player.currentTime().seconds },
                                       captureAudio: { try await playback.captureCurrentPlaybackChoices(api: api) },
                                       isCaptureCurrent: { playback.isAudioCaptureCurrent($0) },
                                       castSelection: { try playback.castSelection(from: $0) },
                                       onCastStarted: { playback.commitHandoff(from: $0) },
                                       onReturnToLocal: { playback.resumeOnDevice(at: $0, api: api, quality: StreamQuality(rawValue: quality) ?? .original, bitrate: preferences.bitrate(local: quality)) })
                }
                streamInformation
            }
            .padding(.horizontal, 20).padding(.top, 6).padding(.bottom, 24)
        }
        .accessibilityIdentifier("playerOptionsScroll")
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color.reelBackground)
    }

    /// What is playing, play and pause with the skips, and the timeline.
    private var nowPlayingPanel: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
        return VStack(alignment: .leading, spacing: 12) {
            layout {
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.Name).font(.headline).foregroundStyle(Color.reelText).lineLimit(2)
                    if !nowPlayingContext.isEmpty {
                        Text(nowPlayingContext).font(.footnote).foregroundStyle(Color.reelMuted).lineLimit(1)
                    }
                    if playback.method == "Offline" || session.api?.recordsHistory == false {
                        Label("History off", systemImage: "eye.slash").font(.caption)
                            .foregroundStyle(Color.reelMuted).accessibilityIdentifier("historyOff")
                    }
                }
                if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 4) }
                optionsTransport
            }
            if resolvedDuration > 0 {
                TrickplayScrubber(
                    itemID: item.id,
                    mediaSourceID: playback.currentSourceID,
                    duration: resolvedDuration,
                    api: playback.method == "Offline" ? nil : session.api,
                    currentTime: { playback.player.currentTime().seconds },
                    seek: { playback.seek(to: Int64($0 * ticksPerSecond)) },
                    chapters: item.Chapters ?? [],
                    segments: allSegments,
                    abLoopRange: activeABLoopRange,
                    sharedStore: trickplayStore,
                    assetProvider: { playback.player.currentItem?.asset },
                    playbackRate: Double(playback.speed)
                )
            }
        }
        .padding(14)
        .background(Color.reelSurfaceRaised, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.reelHairline, lineWidth: 1))
    }

    /// An episode's series and number; anything else, its year, rating and length.
    private var nowPlayingContext: String {
        guard item.Type == "Episode" else { return item.metadata }
        return [item.SeriesName, item.episodeNumberText.isEmpty ? nil : item.episodeNumberText].compactMap { $0 }.joined(separator: "  ")
    }

    /// Speed, sleep timer and chapters, each a chip that shows its current setting.
    private var playbackChips: some View {
        WrapLayout(spacing: 8, lineSpacing: 8) {
            Menu {
                Picker("Playback speed", selection: Binding(get: { playback.speed }, set: { playback.speed = $0 })) {
                    ForEach([Float(0.5), 0.75, 1, 1.25, 1.5, 2], id: \.self) { value in Text(String(format: "%g×", value)).tag(value) }
                }
            } label: { OptionChip(title: "Speed", systemImage: "gauge.with.needle", value: String(format: "%g×", playback.speed)) }
                .disabled(preferences.rateLocked).accessibilityIdentifier("playbackSpeed")
            Menu {
                Button("Off") { playback.setSleepTimer(minutes: nil) }
                ForEach([15, 30, 45, 60], id: \.self) { minutes in Button("\(minutes) minutes") { playback.setSleepTimer(minutes: minutes) } }
            } label: { OptionChip(title: playback.sleepDeadline == nil ? "Sleep timer" : "Timer on", systemImage: "moon.zzz") }
                .accessibilityIdentifier("sleepTimer")
            Menu {
                Picker("Picture", selection: $videoScale) {
                    Text("Auto").tag("auto")
                    Text("Whole picture").tag("fit")
                    Text("Fill the screen").tag("fill")
                }
            } label: { OptionChip(title: "Picture", systemImage: "aspectratio", value: videoScale == "fill" ? "Fill" : videoScale == "fit" ? "Whole" : "Auto") }
                .accessibilityIdentifier("playerPicture")
            if let chapters = item.Chapters, !chapters.isEmpty {
                Menu {
                    ForEach(Array(chapters.enumerated()), id: \.offset) { index, chapter in
                        Button(chapter.Name ?? "Chapter \(index + 1)") { playback.seek(to: chapter.StartPositionTicks) }
                    }
                } label: { OptionChip(title: "Chapters", systemImage: "list.bullet.rectangle") }.accessibilityIdentifier("playerChapters")
            }
        }
        .disabled(playback.syncPlayManaged)
    }

    /// Real-time subtitle timing offset (±0.1s) and subtitle styling via AVTextStyleRule.
    private var subtitleTimingAndStyleSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                    showingSubtitleAppearance.toggle()
                }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "textformat.size").font(.body.weight(.medium)).foregroundStyle(Color.reelBlue).frame(width: 24)
                    Text("Subtitle timing and style").font(.subheadline.weight(.semibold)).foregroundStyle(Color.reelText)
                    Spacer(minLength: 8)
                    if abs(subtitleOffsetSeconds) >= 0.05 {
                        Text(SubtitleTimingOffset.formatted(subtitleOffsetSeconds))
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(Color.reelBlue)
                    } else if !subtitleStyle.isSystemDefault {
                        Text("\(subtitleStyle.sizePercent)%")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(Color.reelMuted)
                    }
                    Image(systemName: showingSubtitleAppearance ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.reelTertiary)
                }
                .padding(.horizontal, 14)
                .frame(minHeight: 52)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("playerSubtitleTimingAndStyle")

            if showingSubtitleAppearance {
                Divider().overlay(Color.reelHairline).padding(.horizontal, 14)
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Timing offset").font(.footnote.weight(.semibold)).foregroundStyle(Color.reelMuted)
                            Spacer()
                            Button {
                                subtitleOffsetSeconds = 0
                                ReelHaptics.selection()
                            } label: {
                                Text(SubtitleTimingOffset.formatted(subtitleOffsetSeconds))
                                    .font(.subheadline.weight(.bold).monospacedDigit())
                                    .foregroundStyle(abs(subtitleOffsetSeconds) >= 0.05 ? Color.reelBlue : Color.reelText)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Subtitle timing offset \(SubtitleTimingOffset.formatted(subtitleOffsetSeconds)), tap to reset")
                            .accessibilityIdentifier("subtitleOffsetValue")
                        }
                        HStack(spacing: 8) {
                            subtitleOffsetButton("−0.5s", delta: -0.5, id: "subtitleOffsetMinusHalf")
                            subtitleOffsetButton("−0.1s", delta: -0.1, id: "subtitleOffsetMinusTenth")
                            subtitleOffsetButton("+0.1s", delta: 0.1, id: "subtitleOffsetPlusTenth")
                            subtitleOffsetButton("+0.5s", delta: 0.5, id: "subtitleOffsetPlusHalf")
                        }
                        if subtitleCueLoader.loading {
                            Text("Loading timed cues…").font(.caption).foregroundStyle(Color.reelMuted)
                        } else if abs(subtitleOffsetSeconds) >= 0.05, let reason = subtitleCueLoader.unavailableReason {
                            Text(reason).font(.caption).foregroundStyle(.orange)
                        }
                    }

                    Divider().overlay(Color.reelHairline)

                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Text size").font(.footnote.weight(.semibold)).foregroundStyle(Color.reelMuted)
                            Spacer()
                            Text("\(subtitleStyle.sizePercent)%").font(.footnote.monospacedDigit()).foregroundStyle(Color.reelText)
                        }
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(SubtitleStylePreferences.sizeChoices, id: \.self) { size in
                                    styleChip("\(size)%", selected: subtitleStyle.sizePercent == size && !subtitleStyle.isSystemDefault) {
                                        subtitleStyle.sizePercent = size
                                        subtitleStyle.customEnabled = true
                                    }
                                }
                            }
                        }

                        HStack {
                            Text("Weight").font(.footnote.weight(.semibold)).foregroundStyle(Color.reelMuted)
                            Spacer()
                            HStack(spacing: 6) {
                                ForEach(SubtitleFontWeightOption.allCases) { option in
                                    styleChip(option.label, selected: subtitleStyle.fontWeight == option && !subtitleStyle.isSystemDefault) {
                                        subtitleStyle.fontWeight = option
                                        subtitleStyle.customEnabled = true
                                    }
                                }
                            }
                        }

                        HStack {
                            Text("Background").font(.footnote.weight(.semibold)).foregroundStyle(Color.reelMuted)
                            Spacer()
                            HStack(spacing: 6) {
                                ForEach(SubtitleStylePreferences.backgroundOpacityChoices, id: \.self) { opacity in
                                    let label = opacity < 0.05 ? "None" : opacity < 0.5 ? "Light" : opacity < 0.75 ? "Med" : "Dark"
                                    styleChip(label, selected: abs(subtitleStyle.backgroundOpacity - opacity) < 0.02 && !subtitleStyle.isSystemDefault) {
                                        subtitleStyle.backgroundOpacity = opacity
                                        subtitleStyle.customEnabled = true
                                    }
                                }
                            }
                        }

                        HStack {
                            Text("Position").font(.footnote.weight(.semibold)).foregroundStyle(Color.reelMuted)
                            Spacer()
                            HStack(spacing: 6) {
                                ForEach(SubtitleStylePreferences.verticalPositionChoices, id: \.self) { step in
                                    let label = step < 0 ? "Lower" : step == 0 ? "Default" : step == 1 ? "Higher" : "Top"
                                    styleChip(label, selected: subtitleStyle.verticalStep == step && !subtitleStyle.isSystemDefault) {
                                        subtitleStyle.verticalStep = step
                                        subtitleStyle.customEnabled = true
                                    }
                                }
                            }
                        }

                        // Live style preview
                        ZStack {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(LinearGradient(colors: [Color.reelSurface, Color.black], startPoint: .top, endPoint: .bottom))
                                .frame(height: 54)
                            let previewFontSize = min(22, max(11, 14 * CGFloat(subtitleStyle.sizePercent) / 100.0))
                            let previewWeight: Font.Weight = subtitleStyle.fontWeight == .bold ? .bold : subtitleStyle.fontWeight == .semibold ? .semibold : .regular
                            Text("Sample subtitle text")
                                .font(.system(size: previewFontSize, weight: previewWeight))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(
                                    Color.black.opacity(subtitleStyle.isSystemDefault ? 0.65 : subtitleStyle.backgroundOpacity),
                                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                                )
                        }

                        if !subtitleStyle.isSystemDefault {
                            Button("Reset subtitle style") {
                                subtitleStyle = .systemDefault
                                ReelHaptics.light()
                            }
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Color.reelBlue)
                        }
                    }
                }
                .padding(14)
            }
        }
        .background(Color.reelSurfaceRaised, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.reelHairline, lineWidth: 1))
    }

    private func subtitleOffsetButton(_ label: String, delta: Double, id: String) -> some View {
        Button {
            subtitleOffsetSeconds = SubtitleTimingOffset.stepped(subtitleOffsetSeconds, by: delta)
            ReelHaptics.selection()
        } label: {
            Text(label)
                .font(.footnote.weight(.semibold).monospacedDigit())
                .foregroundStyle(Color.reelText)
                .frame(maxWidth: .infinity, minHeight: 36)
                .background(Color.reelFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.reelHairline, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }

    private func styleChip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            action()
            ReelHaptics.selection()
        } label: {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(selected ? Color.reelBackground : Color.reelText)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(selected ? Color.reelBlue : Color.reelFill, in: Capsule())
                .overlay(Capsule().strokeBorder(selected ? Color.reelBlue : Color.reelHairline, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    /// Dialogue Boost, Audio-Only / Background Listen, Stats HUD, A-B Loop, Frame Step, and Per-Show Intro Skip.
    private var proPlaybackToolsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(spacing: 0) {
                Toggle(isOn: $dialogueBoostStored) {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Dialogue boost and night mode").font(.subheadline.weight(.medium)).foregroundStyle(Color.reelText)
                            Text("Clarifies speech and softens sudden volume spikes.").font(.caption).foregroundStyle(Color.reelMuted)
                        }
                    } icon: {
                        Image(systemName: "ear.and.waveform").foregroundStyle(Color.reelBlue)
                    }
                }
                .tint(Color.reelBlue)
                .padding(.horizontal, 14).padding(.vertical, 10)
                .accessibilityIdentifier("playerDialogueBoost")

                Divider().overlay(Color.reelHairline).padding(.leading, 52)

                Toggle(isOn: $backgroundAudioStored) {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Background audio").font(.subheadline.weight(.medium)).foregroundStyle(Color.reelText)
                            Text("Keep listening when the screen locks or you switch apps.").font(.caption).foregroundStyle(Color.reelMuted)
                        }
                    } icon: {
                        Image(systemName: "headphones").foregroundStyle(Color.reelBlue)
                    }
                }
                .tint(Color.reelBlue)
                .padding(.horizontal, 14).padding(.vertical, 10)
                .accessibilityIdentifier("playerBackgroundAudio")

                if backgroundAudioStored {
                    Divider().overlay(Color.reelHairline).padding(.leading, 52)
                    Button {
                        audioOnlyCover.toggle()
                        showingOptions = false
                        ReelHaptics.light()
                    } label: {
                        HStack(spacing: 14) {
                            Image(systemName: audioOnlyCover ? "play.rectangle" : "waveform.circle")
                                .foregroundStyle(Color.reelBlue).frame(width: 24)
                            Text(audioOnlyCover ? "Return to video view" : "Switch to audio-only view")
                                .font(.subheadline.weight(.medium)).foregroundStyle(Color.reelText)
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Color.reelTertiary)
                        }
                        .padding(.horizontal, 14).frame(minHeight: 48).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("playerAudioOnlyView")
                }

                Divider().overlay(Color.reelHairline).padding(.leading, 52)

                Toggle(isOn: $showingStatsHUD) {
                    Label("Stats for nerds", systemImage: "chart.bar.xaxis")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Color.reelText)
                }
                .tint(Color.reelBlue)
                .padding(.horizontal, 14).padding(.vertical, 10)
                .accessibilityIdentifier("playerStatsToggle")

                if let accountID = currentAccountID, let seriesID = currentSeriesID, !playback.syncPlayManaged {
                    Divider().overlay(Color.reelHairline).padding(.leading, 52)
                    Toggle(isOn: Binding(
                        get: { alwaysSkipSeriesIntro },
                        set: { enabled in
                            alwaysSkipSeriesIntro = enabled
                            SeriesIntroSkipMemory.shared.setAlwaysSkipIntro(enabled, accountID: accountID, seriesID: seriesID)
                        }
                    )) {
                        Label("Always skip intro for this series", systemImage: "forward.end")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Color.reelText)
                    }
                    .tint(Color.reelBlue)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .accessibilityIdentifier("playerAlwaysSkipIntro")
                }
            }
            .background(Color.reelSurfaceRaised, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.reelHairline, lineWidth: 1))

            if !playback.syncPlayManaged {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("A-B loop", systemImage: "repeat")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.reelText)
                        Spacer()
                        if let a = abLoop.pointA, let b = abLoop.pointB {
                            Text("\(TrickplayScrubber.timestamp(a)) to \(TrickplayScrubber.timestamp(b))")
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(Color.reelBlue)
                        } else if let a = abLoop.pointA {
                            Text("A at \(TrickplayScrubber.timestamp(a))")
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(Color.reelBlue)
                        } else {
                            Text("Off").font(.caption).foregroundStyle(Color.reelMuted)
                        }
                    }
                    HStack(spacing: 8) {
                        Button("Set A") {
                            abLoop.setA(playback.player.currentTime().seconds)
                            playback.setABLoop(start: abLoop.pointA, end: abLoop.pointB)
                            ReelHaptics.selection()
                        }
                        .buttonStyle(QuietButton())
                        .accessibilityIdentifier("abLoopSetA")
                        Button("Set B") {
                            abLoop.setB(playback.player.currentTime().seconds)
                            playback.setABLoop(start: abLoop.pointA, end: abLoop.pointB)
                            ReelHaptics.selection()
                        }
                        .buttonStyle(QuietButton())
                        .disabled(abLoop.pointA == nil)
                        .accessibilityIdentifier("abLoopSetB")
                        Button("Clear") {
                            abLoop.clear()
                            playback.setABLoop(start: nil, end: nil)
                            ReelHaptics.light()
                        }
                        .buttonStyle(QuietButton())
                        .disabled(abLoop.pointA == nil && abLoop.pointB == nil)
                        .accessibilityIdentifier("abLoopClear")
                    }
                    .disabled(playback.preparing || playback.error != nil || playback.ended)

                    Divider().overlay(Color.reelHairline)

                    HStack(spacing: 8) {
                        Button {
                            ReelHaptics.selection()
                            playback.stepFrame(forward: false)
                        } label: {
                            Label("−1 frame", systemImage: "backward.frame.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(QuietButton())
                        .disabled(playback.preparing || playback.error != nil || playback.ended)
                        .accessibilityIdentifier("playerFrameStepBack")

                        Button {
                            ReelHaptics.selection()
                            playback.stepFrame(forward: true)
                        } label: {
                            Label("+1 frame", systemImage: "forward.frame.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(QuietButton())
                        .disabled(playback.preparing || playback.error != nil || playback.ended)
                        .accessibilityIdentifier("playerFrameStepForward")

                        Button {
                            showingOptions = false
                            setScreenLocked(true)
                        } label: {
                            Label("Lock", systemImage: "lock.fill")
                        }
                        .buttonStyle(QuietButton())
                        .accessibilityIdentifier("playerLockFromOptions")
                    }
                }
                .padding(14)
                .background(Color.reelSurfaceRaised, in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.reelHairline, lineWidth: 1))
                .accessibilityIdentifier("playerABLoop")
            }
        }
    }

    /// The episodes either side of this one, and whether the next one starts by itself.
    private var episodeControls: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 10))
            : AnyLayout(HStackLayout(spacing: 10))
        return VStack(alignment: .leading, spacing: 10) {
            layout {
                episodeButton(previousEpisode, title: "Previous", systemImage: "backward.end.fill", identifier: "previousEpisode")
                episodeButton(nextEpisode, title: "Next", systemImage: "forward.end.fill", identifier: "nextEpisode")
            }
            Toggle("Play next episode automatically", isOn: $autoplayNextEpisode)
                .font(.subheadline).tint(Color.reelBlue).accessibilityIdentifier("autoplayNextEpisode")
                .padding(.horizontal, 14).frame(minHeight: 52)
                .background(Color.reelSurfaceRaised, in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.reelHairline, lineWidth: 1))
            if playback.sleepDeadline != nil {
                Text("A sleep timer pauses automatic next episodes.").font(.footnote).foregroundStyle(Color.reelMuted)
            }
            if let episodeNavigationError {
                Text(episodeNavigationError).font(.footnote).foregroundStyle(Color.reelMuted)
                Button("Reload episodes") { Task { await loadNext() } }.accessibilityIdentifier("reloadEpisodeNavigation")
            }
        }
    }

    private func episodeButton(_ episode: MediaItem?, title: String, systemImage: String, identifier: String) -> some View {
        Button { if let episode { playEpisode(episode) } } label: {
            HStack(spacing: 10) {
                Image(systemName: systemImage).font(.subheadline.weight(.semibold)).foregroundStyle(Color.reelBlue)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.reelText)
                    Text(episode.map { [$0.episodeNumberText, $0.Name].filter { !$0.isEmpty }.joined(separator: "  ") } ?? "None")
                        .font(.caption).foregroundStyle(Color.reelMuted).lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            .background(Color.reelSurfaceRaised, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.reelHairline, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .disabled(episode == nil || playback.preparing).opacity(episode == nil ? 0.5 : 1)
        .accessibilityLabel(title + (episode.map { ", " + $0.Name } ?? ""))
        .accessibilityIdentifier(identifier)
    }

    /// How the server delivers this stream, folded away until asked for.
    @ViewBuilder private var streamInformation: some View {
        let format = PlaybackFormat.describe(source: playback.currentMediaSource, method: playback.method, audio: playback.currentAudioDisclosure)
        VStack(alignment: .leading, spacing: 0) {
            Button { showingStreamInformation.toggle() } label: {
                HStack {
                    Text("Stream information")
                    Spacer()
                    Image(systemName: showingStreamInformation ? "chevron.up" : "chevron.down").font(.caption)
                }.frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.plain).font(.subheadline).foregroundStyle(Color.reelMuted)
                .accessibilityValue(showingStreamInformation ? "Expanded" : "Collapsed")
                .accessibilityIdentifier("streamInformation")
            if showingStreamInformation {
                VStack(alignment: .leading, spacing: 8) {
                    Text(format.source)
                    Text(format.delivery)
                    Text(format.output)
                    if !format.warning.isEmpty { Text(format.warning) }
                }.font(.caption).foregroundStyle(Color.reelMuted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.reelSurfaceRaised, in: RoundedRectangle(cornerRadius: 14))
                    .accessibilityElement(children: .combine).accessibilityIdentifier("playbackFormat")
            }
        }
    }

    /// The sheet's transport, which tests and the managed group player address by name.
    private var optionsTransport: some View {
        let back = preferences.rewindSkip(), forward = preferences.forwardSkip()
        return HStack(spacing: 4) {
            Button { playback.skip(-Double(back)) } label: {
                Image(systemName: Self.skipSymbol(forward: false, seconds: back)).font(.system(size: 20)).frame(width: 44, height: 44)
            }.accessibilityLabel("Back \(back) seconds")
            Button { playback.togglePause() } label: {
                Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 20, weight: .semibold)).frame(width: 50, height: 50)
                    .background(Color.reelText, in: Circle()).foregroundStyle(Color.reelBackground)
            }.accessibilityLabel(playback.isPlaying ? "Pause" : "Play").accessibilityIdentifier("transportPlayPause")
            Button { playback.skip(Double(forward)) } label: {
                Image(systemName: Self.skipSymbol(forward: true, seconds: forward)).font(.system(size: 20)).frame(width: 44, height: 44)
            }.accessibilityLabel("Forward \(forward) seconds")
        }
        .buttonStyle(.plain).foregroundStyle(Color.reelText)
        .disabled(playback.preparing || playback.error != nil || playback.ended)
    }

    private func retry(original: Bool = false) { if let api = session.api { playback.retry(api: api, quality: StreamQuality(rawValue: quality) ?? .original, bitrate: original ? StreamQuality.original.rawValue : effectiveBitrate) } }
    private func start() { if let api = session.api { playback.speed = preferences.playbackRate(local: playback.speed); playback.start(api: api, quality: StreamQuality(rawValue: quality) ?? .original, bitrate: preferences.bitrate(local: quality)) } }
    private func loadSegments() async {
        guard !Task.isCancelled else { return }
        segments = []
        guard playback.method != "Offline", let api = session.api else { return }
        let revision = session.revision
        do {
            let page: MediaSegmentPage = try await api.get("MediaSegments/\(item.id)")
            try Task.checkCancellation()
            guard session.revision == revision, playback.activeItem?.id == item.id else { return }
            segments = EpisodePlayback.segments(page.Items, duration: item.RunTimeTicks)
        } catch { }
    }
    /// Fills in the intro and credits the server did not mark by comparing this episode's audio with a neighbor's.
    private func findIntroAndCredits() async {
        foundSegments = []
        guard findMarkers, playback.method != "Offline", let current = playback.activeItem, current.Type == "Episode",
              let api = session.api else { return }
        let neighbors = [nextEpisode, previousEpisode].compactMap { $0 }
        guard !neighbors.isEmpty else { return }
        let revision = session.revision
        func apply(_ found: FoundMarkers) {
            guard !Task.isCancelled, session.revision == revision, playback.activeItem?.id == current.id else { return }
            foundSegments = found.segments(runtimeTicks: current.RunTimeTicks, server: segments)
        }
        apply(MarkerDetector.shared.known(accountID: MarkerDetector.accountID(api), item: current))
        let intro = !segments.contains { $0.Type == "Intro" }, credits = nextEpisode != nil && !segments.contains { $0.Type == "Outro" }
        guard intro || credits else { return }
        // The picture starts first; the scan then downloads a few megabytes of low-quality audio.
        do { try await Task.sleep(for: .seconds(5)) } catch { return }
        guard let found = try? await MarkerDetector.shared.detect(api: api, item: current, neighbors: neighbors, intro: intro, credits: credits) else { return }
        apply(found)
    }
    private func loadNext() async {
        guard !Task.isCancelled else { return }
        previousEpisode = nil; nextEpisode = nil; episodeNavigationError = nil
        guard playback.method != "Offline", let current = playback.activeItem, current.Type == "Episode",
              let seriesID = current.SeriesId, let api = session.api else { return }
        let revision = session.revision
        do {
            let page = try await api.page("Shows/\(seriesID)/Episodes", query: ["adjacentTo": current.id, "isMissing": "false"])
            try Task.checkCancellation()
            guard session.revision == revision, playback.activeItem?.id == current.id else { return }
            let neighbors = EpisodePlayback.neighbors(of: current, in: page.Items)
            previousEpisode = neighbors.previous; nextEpisode = neighbors.next
        } catch is CancellationError { }
        catch {
            if session.revision == revision, playback.activeItem?.id == current.id {
                episodeNavigationError = "Episode navigation couldn’t load. Your current playback can continue."
            }
        }
    }
    private func playEpisode(_ episode: MediaItem) {
        guard !playback.syncPlayManaged, playback.method != "Offline" else { return }
        cancelledAutoplaySession = playback.endedSessionID
        showingOptions = false
        playback.present(episode, fromBeginning: true, startPositionTicks: 0)
    }
    private struct AutoplayIdentity: Hashable {
        let session: UUID?
        let nextID: String?
        let enabled: Bool
        let cancelled: UUID?
        let canRun: Bool
        let accountRevision: UUID
    }
    private var autoplayIdentity: AutoplayIdentity {
        AutoplayIdentity(session: playback.endedSessionID, nextID: nextEpisode?.id,
                         enabled: autoplayNextEpisode, cancelled: cancelledAutoplaySession,
                         canRun: playback.ended && !playback.restartingEnded && !playback.preparing
                             && !playback.resolvingReplacement && playback.error == nil
                             && !playback.syncPlayManaged && playback.method != "Offline" && playback.sleepDeadline == nil
                             && scenePhase == .active && !showingOptions && !showingEpisodes && !showingGroup,
                         accountRevision: session.revision)
    }
    private func countDownToNextEpisode() async {
        autoplayRemaining = nil
        let identity = autoplayIdentity
        guard identity.enabled, identity.canRun, let endedSession = identity.session,
              identity.cancelled != endedSession, let nextEpisode else { return }
        for seconds in (1...10).reversed() {
            guard !Task.isCancelled, autoplayIdentity == identity else { return }
            autoplayRemaining = seconds
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
        }
        guard !Task.isCancelled, autoplayIdentity == identity else { return }
        autoplayRemaining = nil
        playEpisode(nextEpisode)
    }
}
