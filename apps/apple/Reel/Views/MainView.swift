import SwiftUI

struct MainView: View {
    @Environment(Session.self) private var session
    @Environment(Downloads.self) private var downloads
    @Environment(ServerPreferences.self) private var preferences
    @Environment(MediaHub.self) private var mediaHub
    @Environment(RemoteSessions.self) private var remoteSessions
    @Environment(SyncPlayClient.self) private var syncPlay
    @State private var playback = PlaybackController()
    @State private var seerr = SeerrStore()
    @State private var seerrRestoredAccountID: String?
    @State private var selectedTab: RootTab
    init(initialTab: RootTab = .home) {
        _selectedTab = State(initialValue: initialTab)
    }
    @State private var activePinnedShelfID: String?
    @State private var finishedOfflineTarget: (accountID: String, itemID: String)?
    @State private var sidebarVisible = false
    @State private var foldable = false
    /// Every fold band the screen reports, in global coordinates.
    @State private var divisions: [CGRect] = []
    @State private var screenInsets = EdgeInsets()
    @State private var hingePartlyOpen = false
    @State private var windowWidth: CGFloat = 0
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    #if DEBUG
    @Environment(\.simulatedFoldDivisions) private var simulatedFoldDivisions
    #endif

    private var isFoldable: Bool {
        #if DEBUG
        if simulatedFoldDivisions != nil { return true }
        #endif
        return foldable
    }

    /// The fold that every screen lays its two pages around while the phone is held part way open,
    /// like a book. Opened flat the screen is one surface and gets the ordinary wide layout, so no
    /// crease is published then, although the device still reports one. FoldSpread also ignores any
    /// band that does not leave two pages on screen.
    private var crease: CGRect? {
        #if DEBUG
        if let simulatedFoldDivisions { return simulatedFoldDivisions.first }
        #endif
        return hingePartlyOpen ? divisions.first : nil
    }

    /// Reel's own sidebar, on a regular-width window wide enough for it. An open foldable keeps the
    /// bar beside the screen instead, so the library spans both pages.
    private func sidebarWidth(in windowWidth: CGFloat) -> CGFloat? {
        guard horizontalSizeClass == .regular, !isFoldable, crease == nil else { return nil }
        return ReelSidebar.width(for: windowWidth)
    }

    var body: some View {
        let sidebarWidth = sidebarWidth(in: windowWidth)
        HStack(spacing: 0) {
            if let sidebarWidth {
                ReelSidebar(selection: $selectedTab, activePinnedID: $activePinnedShelfID)
                    .frame(width: sidebarWidth)
                    .transition(.move(edge: .leading).combined(with: .opacity))
            }
            tabs(hidesTabBar: sidebarWidth != nil)
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: sidebarWidth == nil)
        // The sidebar lists More's destinations itself, and the tab bar reaches them through More.
        .onChange(of: sidebarWidth == nil) { _, tabBar in
            if tabBar, [.media, .liveTV, .requests, .devices, .settings].contains(selectedTab) { selectedTab = .more }
            if tabBar, selectedTab == .pinned { activePinnedShelfID = nil; selectedTab = .library }
            if !tabBar, selectedTab == .more { selectedTab = .home }
        }
        // Only the width decides the layout. The keyboard changes the height, and drawing the tabs again
        // while a field takes focus puts the field back, which raises the keyboard again: on a Duo's outer
        // screen that never settled and froze the app.
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
            // The first measurement places the sidebar without sliding it in.
            var transaction = Transaction()
            transaction.disablesAnimations = windowWidth == 0
            withTransaction(transaction) { windowWidth = width }
        }
        .background { Color.reelBackground.ignoresSafeArea() }
        .modifier(FollowHinge(partlyOpen: $hingePartlyOpen))
        .environment(\.screenInsets, screenInsets)
        .environment(playback)
        .environment(seerr)
        .fullScreenCover(isPresented: Binding(get: { playback.activeItem != nil }, set: { if !$0 { playback.stop(); playback.activeItem = nil } })) {
            if let item = playback.activeItem { PlayerView(item: item).tint(Color.reelBlue).environment(playback).environment(session).environment(downloads).environment(mediaHub).environment(remoteSessions).environment(syncPlay).environment(preferences).environment(seerr) }
        }
        // After the player's cover, so the player and its sheets read the fold too.
        .environment(\.foldCrease, crease)
        .environment(\.onFoldable, isFoldable)
        .onChange(of: session.account?.id, initial: true) { _, accountID in
            if let accountID {
                if seerrRestoredAccountID != accountID {
                    seerrRestoredAccountID = accountID
                    SeerrArtworkCache.shared.clear()
                    seerr.restore(accountID: accountID)
                }
            } else {
                seerrRestoredAccountID = nil
                SeerrArtworkCache.shared.clear()
                seerr.clear()
            }
        }
        .task(id: "\(session.account?.id ?? "")|\(seerr.revision)") {
            await seerr.refreshPendingCount()
        }
        .task {
            session.beforeRemove = { account in
                if !(await downloads.flushCleanup(accountID: account.id, api: JellyfinAPI(server: account.server, token: account.token, userID: account.userID, deviceID: session.deviceID, historyEnabled: !session.privateViewing))) { session.notice = "The server couldn’t confirm download cleanup. Its abandoned encoder will need to expire." }
                if syncPlay.ownsAccount(account.id) { await syncPlay.leave() }
                if account.id == session.account?.id {
                    mediaHub.stop()
                    playback.stop(); playback.activeItem = nil
                    await mediaHub.flushReports()
                    await playback.flushReports()
                }
            }
            playback.onWillPresent = { mediaHub.stop(); CastCoordinator.shared.endCasting() }
            mediaHub.onWillPlay = { playback.stop(); playback.activeItem = nil; CastCoordinator.shared.endCasting() }
            remoteSessions.reset(api: session.api)
            syncPlay.configure(api: session.api, playback: playback)
            if let account = session.account, let api = session.api {
                mediaHub.bind(account: account, api: api)
                PlaybackReporter.updatePrivacy(api: api)
                await preferences.activate(accountID: account.id, api: api)
                await playback.retryReports(api: api)
                session.libraryRevision += 1
            }
        }
        .onChange(of: session.privateViewing) { _, _ in
            if let account = session.account, let api = session.api {
                PlaybackReporter.updatePrivacy(api: api)
                mediaHub.bind(account: account, api: api)
            }
        }
        .onChange(of: selectedTab) { _, _ in ReelHaptics.selection() }
        .onChange(of: playback.ended) { _, ended in
            if ended {
                if playback.method == "Offline", let accountID = session.account?.id, let itemID = playback.activeItem?.id {
                    finishedOfflineTarget = (accountID, itemID)
                }
            } else {
                // The viewer replayed or scrubbed back into the video; keep the download.
                finishedOfflineTarget = nil
            }
        }
        .onChange(of: playback.activeItem?.id) { _, activeID in
            if let finished = finishedOfflineTarget, activeID != finished.itemID {
                finishedOfflineTarget = nil
                downloads.removeIfAutoDeleteEnabled(accountID: finished.accountID, itemID: finished.itemID)
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, let api = session.api {
                Task {
                    await playback.retryReports(api: api)
                    await seerr.refreshPendingCount()
                    session.libraryRevision += 1
                }
            }
        }
    }

    private func tabs(hidesTabBar: Bool) -> some View {
        let style = TabContentStyle(sidebarVisible: $sidebarVisible, hidesTabBar: hidesTabBar)
        return TabView(selection: $selectedTab) {
            Tab(value: RootTab.home) { NavigationStack { HomeView() }.modifier(style) } label: { tabLabel("Home", systemImage: "house", tab: .home) }
            Tab(value: RootTab.library) { NavigationStack { LibraryView(mode: .library) }.modifier(style) } label: { tabLabel("Library", systemImage: "square.grid.2x2", tab: .library) }
            Tab(value: RootTab.search, role: .search) { NavigationStack { LibraryView(mode: .search) }.modifier(style) } label: { tabLabel("Search", systemImage: "magnifyingglass", tab: .search) }
            Tab(value: RootTab.downloads) { NavigationStack { DownloadsView(openLibrary: { selectedTab = .library }) }.modifier(style) } label: { tabLabel("Downloads", systemImage: "arrow.down.circle", tab: .downloads) }
            // Reel's iPad sidebar lists More's screens as rows of their own. The tab bar keeps More,
            // and only five tabs, so iOS adds no overflow tab of its own.
            if hidesTabBar {
                Tab(value: RootTab.media) { NavigationStack { MediaHubView() }.modifier(style) } label: { tabLabel("Media", systemImage: "rectangle.stack", tab: .media) }
                Tab(value: RootTab.liveTV) { NavigationStack { LiveTVView() }.modifier(style) } label: { tabLabel("Live TV", systemImage: "tv", tab: .liveTV) }
                Tab(value: RootTab.requests) { NavigationStack { RequestsView() }.modifier(style) } label: { tabLabel("Requests", systemImage: "sparkle.magnifyingglass", tab: .requests) }
                Tab(value: RootTab.devices) { NavigationStack { RemoteSessionsView() }.modifier(style) } label: { tabLabel("Devices", systemImage: "airplay.video", tab: .devices) }
                Tab(value: RootTab.settings) { NavigationStack { SettingsView() }.modifier(style) } label: { tabLabel("Settings", systemImage: "slider.horizontal.3", tab: .settings) }
                Tab(value: RootTab.pinned) {
                    NavigationStack {
                        PinnedShelfHostView(shelfID: activePinnedShelfID) {
                            activePinnedShelfID = nil
                            selectedTab = .library
                        }
                    }.modifier(style)
                } label: { tabLabel("Pinned", systemImage: "pin", tab: .pinned) }
            } else {
                Tab(value: RootTab.more) { NavigationStack { MoreView() }.modifier(style) } label: { tabLabel("More", systemImage: "ellipsis.circle", tab: .more) }
            }
        }
        // The system sidebar's selected row takes the tint as its fill, so it stays neutral there.
        .tint(sidebarVisible ? Color(red: 0.22, green: 0.22, blue: 0.235) : .reelBlue)
        // Phones, foldables, and narrow windows use the compact tab bar without the system's
        // floating top sidebar switcher; wide iPads hide the tab bar and show ReelSidebar instead.
        .tabViewStyle(.tabBarOnly)
        .onGeometryChange(for: Bool.self) { proxy in
            guard #available(iOS 27.1, *) else { return false }
            return !proxy.reservedRegions(kind: .division, options: .includeInactive).isEmpty
        } action: { foldable = $0 }
        .onGeometryChange(for: [CGRect].self) { proxy in
            guard #available(iOS 27.1, *) else { return [] }
            let origin = proxy.frame(in: .global).origin
            return proxy.reservedRegions(kind: .division, options: .includeInactive).map { $0.frame.offsetBy(dx: origin.x, dy: origin.y) }
        } action: { divisions = $0 }
        // Only the sides, where a foldable's strip sits. Nothing reads the top or bottom, and the bottom
        // moves with the keyboard, which would redraw every tab each time it rises.
        .onGeometryChange(for: EdgeInsets.self) { proxy in
            EdgeInsets(top: 0, leading: proxy.safeAreaInsets.leading, bottom: 0, trailing: proxy.safeAreaInsets.trailing)
        } action: { screenInsets = $0 }
        .tabViewSidebarHeader { ReelMark().padding(.vertical, 16) }
    }

    /// In the sidebar only the selected row's icon is mint; the others are muted. The tab bar
    /// keeps template symbols, which follow the tint.
    @ViewBuilder private func tabLabel(_ title: String, systemImage: String, tab: RootTab) -> some View {
        if sidebarVisible, let symbol = UIImage(systemName: systemImage) {
            let color = UIColor(tab == selectedTab ? Color.reelBlue : Color.reelMuted)
            Label { Text(title) } icon: { Image(uiImage: symbol.withTintColor(color, renderingMode: .alwaysOriginal)) }
        } else {
            Label(title, systemImage: systemImage)
        }
    }
}

private struct TabContentStyle: ViewModifier {
    @Environment(\.tabBarPlacement) private var placement
    @Binding var sidebarVisible: Bool
    /// True while Reel's own sidebar is on screen, which stands in for the tab bar.
    var hidesTabBar = false

    func body(content: Content) -> some View {
        content
            .toolbarVisibility(hidesTabBar ? .hidden : .automatic, for: .tabBar)
            .tint(Color.reelBlue)
            .onChange(of: placement, initial: true) { _, placement in
                sidebarVisible = placement == .sidebar
            }
    }
}

private struct PinnedShelfHostView: View {
    let shelfID: String?
    let fallbackToLibrary: () -> Void
    @Environment(Session.self) private var session
    private let homePreferences = HomePreferencesStore.shared

    var body: some View {
        let shelves = homePreferences.config(for: session.account?.id).sidebarPinnedShelves
        if let shelfID, let shelf = shelves.first(where: { $0.id == shelfID }) {
            LibraryView(mode: .library, pinnedShelf: shelf)
                .id(shelf.id)
        } else {
            ContentUnavailableView {
                Label("Pinned view removed", systemImage: "pin.slash")
            } description: {
                Text("This pinned filter or collection is no longer in your sidebar.")
            } actions: {
                Button("Open Library", action: fallbackToLibrary)
                    .buttonStyle(PrimaryButton())
            }
            .reelCanvas()
        }
    }
}

private struct MoreView: View {
    @Environment(Session.self) private var session
    @Environment(SeerrStore.self) private var seerr: SeerrStore?
    @Environment(\.foldCrease) private var foldCrease
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var pendingCount: Int { seerr?.pendingCount ?? 0 }

    var body: some View {
        GeometryReader { geometry in
            let spread = dynamicTypeSize.isAccessibilitySize
                ? nil
                : FoldSpread(crease: foldCrease, in: geometry.frame(in: .global))
            if let spread {
                spreadHub(width: geometry.size.width, spread: spread)
            } else {
                listHub
            }
        }
        .reelCanvas().navigationTitle("More").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { ServerSwitcher() } }
    }

    private var listHub: some View {
        List {
            Section("Explore") {
                NavigationLink { MediaHubView() } label: {
                    destination("Media", subtitle: "Music, photos and books", icon: "rectangle.stack")
                }.accessibilityLabel("Media").accessibilityIdentifier("Media")
                NavigationLink { LiveTVView() } label: {
                    destination("Live TV", subtitle: "Channels, guide and recordings", icon: "tv")
                }.accessibilityLabel("Live TV").accessibilityIdentifier("Live TV")
                NavigationLink { RequestsView() } label: {
                    destination("Requests", subtitle: "Find something new to watch", icon: "sparkle.magnifyingglass", badgeCount: pendingCount)
                }.accessibilityLabel("Requests").accessibilityIdentifier("Requests")
                    .accessibilityValue(pendingCount > 0 ? "\(pendingCount) pending" : "")
            }.listRowBackground(Color.clear)
            Section("Your Reel") {
                NavigationLink { RemoteSessionsView() } label: {
                    destination("Devices", subtitle: "Remote playback and watch together", icon: "airplay.video")
                }.accessibilityLabel("Devices").accessibilityIdentifier("Devices")
                NavigationLink { SettingsView() } label: {
                    destination("Settings", subtitle: "Accounts, privacy and playback", icon: "slider.horizontal.3")
                }.accessibilityLabel("Settings").accessibilityIdentifier("Settings")
            }.listRowBackground(Color.clear)
        }
        .listStyle(.plain).modifier(ReadableColumn()).scrollContentBackground(.hidden)
    }

    private func spreadHub(width: CGFloat, spread: FoldSpread) -> some View {
        let leftWidth = max(0, spread.leadingWidth - FoldSpread.gutter)
        let hingeWidth = spread.crease.width + 2 * FoldSpread.gutter
        let rightWidth = max(0, width - spread.trailingStart - FoldSpread.gutter)
        let outerPadding: CGFloat = min(leftWidth, rightWidth) < 360 ? 16 : 24

        return HStack(alignment: .top, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Eyebrow(text: "Explore").padding(.horizontal, 4)
                    VStack(spacing: 12) {
                        NavigationLink { MediaHubView() } label: {
                            hubCard("Media", subtitle: "Music, photos and books", icon: "rectangle.stack")
                        }
                        .buttonStyle(ReelCardButtonStyle(scale: 0.985))
                        .accessibilityLabel("Media").accessibilityIdentifier("Media")

                        NavigationLink { LiveTVView() } label: {
                            hubCard("Live TV", subtitle: "Channels, guide and recordings", icon: "tv")
                        }
                        .buttonStyle(ReelCardButtonStyle(scale: 0.985))
                        .accessibilityLabel("Live TV").accessibilityIdentifier("Live TV")

                        NavigationLink { RequestsView() } label: {
                            hubCard("Requests", subtitle: "Find something new to watch", icon: "sparkle.magnifyingglass", accent: Color.reelBlue, badgeCount: pendingCount)
                        }
                        .buttonStyle(ReelCardButtonStyle(scale: 0.985))
                        .accessibilityLabel("Requests").accessibilityIdentifier("Requests")
                        .accessibilityValue(pendingCount > 0 ? "\(pendingCount) pending" : "")
                    }
                }
                .padding(.leading, outerPadding)
                .padding(.trailing, 0)
                .padding(.vertical, 16)
            }
            .frame(width: leftWidth)

            Color.clear.frame(width: hingeWidth)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Eyebrow(text: "Your Reel").padding(.horizontal, 4)
                    VStack(spacing: 12) {
                        NavigationLink { RemoteSessionsView() } label: {
                            hubCard("Devices", subtitle: "Remote playback and watch together", icon: "airplay.video")
                        }
                        .buttonStyle(ReelCardButtonStyle(scale: 0.985))
                        .accessibilityLabel("Devices").accessibilityIdentifier("Devices")

                        NavigationLink { SettingsView() } label: {
                            hubCard("Settings", subtitle: "Accounts, privacy and playback", icon: "slider.horizontal.3")
                        }
                        .buttonStyle(ReelCardButtonStyle(scale: 0.985))
                        .accessibilityLabel("Settings").accessibilityIdentifier("Settings")
                    }
                    statusCard
                        .padding(.top, 4)
                }
                .padding(.leading, 0)
                .padding(.trailing, outerPadding)
                .padding(.vertical, 16)
            }
            .frame(width: rightWidth)
        }
    }

    private func hubCard(_ title: String, subtitle: String, icon: String, accent: Color = Color.reelText, badgeCount: Int = 0) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(accent)
                .frame(width: 42, height: 42)
                .background(Color.reelFill, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.reelHairline, lineWidth: 1))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline).foregroundStyle(Color.reelText)
                Text(subtitle).font(.subheadline).foregroundStyle(Color.reelMuted)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if badgeCount > 0 {
                pendingBadge(badgeCount)
            }
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color.reelTertiary)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, minHeight: 74, alignment: .leading)
        .background(Color.reelSurface, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.reelHairline, lineWidth: 1))
        .contentShape(RoundedRectangle(cornerRadius: 16))
    }

    private var statusCard: some View {
        let activeHost = session.activeServerURL?.host ?? session.account?.server.host
        let serverDetail = [session.account?.serverName, activeHost].compactMap { $0 }.joined(separator: " · ")
        let seerrConnection = seerr?.connection
        let seerrDetail = seerrConnection.map {
            [$0.user.name, $0.server.host].compactMap { $0 }.joined(separator: " · ")
        } ?? "Open Requests to connect"

        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Text(String(session.account?.name.prefix(1) ?? "R").uppercased())
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.reelText)
                    .frame(width: 36, height: 36)
                    .background(Color.reelSurfaceRaised, in: Circle())
                    .overlay(Circle().strokeBorder(Color.reelHairline, lineWidth: 1))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(session.account?.name ?? "Your account")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.reelText)
                        .lineLimit(1)
                    if !serverDetail.isEmpty {
                        Text(serverDetail)
                            .font(.caption)
                            .foregroundStyle(Color.reelMuted)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 5) {
                    Circle()
                        .fill(session.privateViewing ? Color.reelMuted : Color.reelBlue)
                        .frame(width: 6, height: 6)
                        .accessibilityHidden(true)
                    Text(session.privateViewing ? "Private" : "Connected")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(session.privateViewing ? Color.reelMuted : Color.reelBlue)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Color.reelFill, in: Capsule())
            }
            .accessibilityElement(children: .combine)

            Rectangle().fill(Color.reelHairline).frame(height: 1)

            HStack(spacing: 12) {
                Image(systemName: "sparkle.magnifyingglass")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(seerrConnection != nil ? Color.reelBlue : Color.reelMuted)
                    .frame(width: 36, height: 36)
                    .background(Color.reelFill, in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Seerr")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.reelText)
                    Text(seerrDetail)
                        .font(.caption)
                        .foregroundStyle(Color.reelMuted)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(seerrConnection != nil ? "Connected" : "Not connected")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(seerrConnection != nil ? Color.reelBlue : Color.reelMuted)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Color.reelFill, in: Capsule())
            }
            .accessibilityElement(children: .combine)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.reelSurface, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.reelHairline, lineWidth: 1))
    }

    private func pendingBadge(_ count: Int) -> some View {
        Text(count > 99 ? "99+" : "\(count)")
            .font(.caption2.weight(.bold))
            .monospacedDigit()
            .foregroundStyle(Color.reelBackground)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Color.reelBlue, in: Capsule())
            .accessibilityIdentifier("seerrPendingBadge")
    }

    private func destination(_ title: String, subtitle: String, icon: String, badgeCount: Int = 0) -> some View {
        HStack(spacing: 18) {
            Image(systemName: icon).font(.system(size: 22, weight: .regular)).foregroundStyle(Color.reelMuted)
                .frame(width: 30)
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.body.weight(.medium)).foregroundStyle(Color.reelText)
                Text(subtitle).font(.subheadline).foregroundStyle(Color.reelMuted).fixedSize(horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity, alignment: .leading)
            if badgeCount > 0 {
                pendingBadge(badgeCount)
            }
        }.padding(.vertical, 14).frame(maxWidth: .infinity, minHeight: 76, alignment: .leading).contentShape(Rectangle())
    }
}
