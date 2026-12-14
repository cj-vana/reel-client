import SwiftUI

struct TVHomeFocus: Hashable {
    let row: TVHomeRow
    let id: String
}

struct TVHomeView: View {
    @Environment(TVCoordinator.self) private var coordinator
    @Environment(SeerrStore.self) private var seerr
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var store = TVHomeStore()
    @State private var seerrTrending: [SeerrTitle] = []
    @State private var selectedSeerrTitle: SeerrTitle?
    @State private var refresh = 0
    /// The focused card's item once focus has settled on it.
    @State private var spotlight: MediaItem?
    @State private var remembered: [TVHomeRow: String] = [:]
    /// While a card has focus the featured actions step aside, so Up from the first row reaches the tab bar.
    /// Kept apart from the focus binding and cleared when Home leaves the screen, so the featured actions
    /// are focusable again when tvOS restores focus after Back.
    @State private var browsing = false
    /// The featured actions' height, which the rows rise over while a card has focus.
    @State private var actionsHeight: CGFloat = 0
    @State private var editingLayout = false
    @State private var scrollTask: Task<Void, Never>?
    @FocusState private var focus: TVHomeFocus?
    /// Home first draws while its rows load, so tvOS starts focus on the tab bar. When the featured title
    /// arrives, focus moves once to its primary action, so Select resumes or plays straight away.
    @FocusState private var featuredAction: TVFeaturedAction?
    @State private var offeredLaunchFocus = false

    private enum TVFeaturedAction: Hashable { case play, details }

    var body: some View {
        Group {
            VStack(alignment: .leading, spacing: 0) {
                if let featured = store.featured {
                    // While a card has focus the featured actions fade and stop taking focus, the synopsis keeps
                    // two lines, and the rows rise over the space the actions leave, so a focused row keeps its
                    // heading and captions clear of the bottom edge. The actions stay in the view tree.
                    spotlightPanel(spotlight ?? featured)
                        .frame(height: browsing ? 277 : 308, alignment: .bottomLeading)
                        .padding(.horizontal, TVLayout.margin)
                        .padding(.bottom, browsing ? 24 : 0)
                    featuredActions(featured)
                        .padding(.horizontal, TVLayout.margin)
                        .disabled(browsing)
                        .opacity(browsing ? 0 : 1)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { actionsHeight = $0 }
                }
                ScrollViewReader { rows in
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 34) {
                        if store.featured != nil {
                            if store.partial { partialNotice }
                            ForEach(coordinator.homeLayout.visibleRows) { section in
                                shelf(for: section)
                            }
                            customizeFooter
                        } else if store.loading {
                            loadingRows
                            if !coordinator.homeLayout.isHidden(.episodes) { episodeRow }
                        } else if let error = store.error {
                            TVFailure(title: "Home couldn’t load.", message: error) { refresh += 1 }
                                .padding(.horizontal, TVLayout.margin).padding(.top, 160)
                            if !coordinator.homeLayout.isHidden(.episodes) { episodeRow }
                        } else {
                            emptyLibrary
                            if !coordinator.homeLayout.isHidden(.episodes) { episodeRow }
                        }
                    }
                    .padding(.top, 30).padding(.bottom, 80)
                }
                .onChange(of: focus?.row) { _, row in
                    // After the focus engine's own scroll, pin the focused row to the top of the row area
                    // so earlier rows leave the screen instead of showing captions under the spotlight.
                    scrollTask?.cancel()
                    guard let row else { return }
                    scrollTask = Task {
                        do { try await Task.sleep(for: .milliseconds(60)) } catch { return }
                        if reduceMotion { rows.scrollTo(row, anchor: .top) } else { withAnimation(.tvState) { rows.scrollTo(row, anchor: .top) } }
                    }
                }
                }
                .padding(.top, store.featured != nil && browsing ? -actionsHeight : 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .ignoresSafeArea(edges: .horizontal)
        .background { TVBackdrop(item: spotlight ?? store.featured) }
        .onChange(of: focus) { _, value in
            if let value { remembered[value.row] = value.id }
            let card = value != nil
            if card != browsing { if reduceMotion { browsing = card } else { withAnimation(.tvState) { browsing = card } } }
        }
        .onDisappear {
            browsing = false
            scrollTask?.cancel()
            scrollTask = nil
            store.cancel()
        }
        .task(id: focus) {
            guard let focus else { show(nil); return }
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            show(item(for: focus))
        }
        .task(id: store.featured?.id) {
            guard let featured = store.featured, !offeredLaunchFocus else { return }
            offeredLaunchFocus = true
            // Only while Home is the visible screen and nothing in it has focus yet.
            guard coordinator.tab == .home, coordinator.path.isEmpty, focus == nil, featuredAction == nil else { return }
            do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
            guard coordinator.tab == .home, coordinator.path.isEmpty, focus == nil else { return }
            featuredAction = featured.isSeries ? .details : .play
        }
        .task(id: "\(coordinator.session.revision)|\(coordinator.session.libraryRevision)|\(coordinator.localServers.endpointRevision)|\(refresh)") {
            if let api = coordinator.activeAPI {
                await store.load(api: api)
                reconcileFocusState()
            }
        }
        .task(id: "\(seerr.revision)|\(coordinator.homeLayout.isHidden(.seerrTrending))|\(refresh)") {
            guard !coordinator.homeLayout.isHidden(.seerrTrending), let api = seerr.api else {
                seerrTrending = []
                return
            }
            if let results = try? await api.browse(query: "", page: 1), !Task.isCancelled {
                seerrTrending = TVSeerrHelpers.filterTitles(results.results, hideAvailable: false)
            }
        }
        .fullScreenCover(isPresented: $editingLayout) {
            TVHomeLayoutEditorView()
        }
        .fullScreenCover(item: $selectedSeerrTitle) { title in
            if let connection = seerr.connection, let api = seerr.api {
                TVSeerrDetailModal(initialTitle: title, api: api, user: connection.user)
            }
        }
    }

    // MARK: Spotlight

    private func spotlightPanel(_ item: MediaItem) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            TVGenreEyebrow(item: item)
            Text(item.title).font(.system(size: 56, weight: .bold)).tracking(-0.8).lineLimit(2)
                .foregroundStyle(Color.reelText).accessibilityIdentifier("heroTitle")
            if item.Type == "Episode" {
                Text(TVMetadata.caption(item)).font(.system(size: 28, weight: .semibold)).foregroundStyle(Color.reelText).lineLimit(1)
            }
            TVMetadataLine(item: item)
            if let overview = item.Overview, !overview.isEmpty {
                Text(overview).font(.system(size: 25)).foregroundStyle(Color.tvMuted).lineLimit(browsing ? 2 : 3)
                    .frame(maxWidth: 920, alignment: .leading)
            }
        }
        .id(item.id)
        .transition(.opacity)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func featuredActions(_ featured: MediaItem) -> some View {
        HStack(spacing: 24) {
            if !featured.isSeries {
                Button { Task { await coordinator.play(featured) } } label: {
                    Label(featured.resumeTicks > 0 ? "Resume" : "Play", systemImage: "play.fill")
                }.focused($featuredAction, equals: .play).accessibilityIdentifier("heroPlay")
            }
            Button { coordinator.detail(featured) } label: { Label("Details", systemImage: "info.circle") }
                .focused($featuredAction, equals: .details).accessibilityIdentifier("heroDetails")
        }
        .font(.system(size: 26, weight: .semibold))
        .padding(.top, 26)
        .frame(maxWidth: .infinity, alignment: .leading)
        .focusSection()
    }

    private func item(for focus: TVHomeFocus) -> MediaItem? {
        let items: [MediaItem]
        switch focus.row {
        case .resume: items = store.resume
        case .next: items = store.next
        case .movies: items = store.movies
        case .series: items = store.series
        case .episodes: items = store.episodes
        case .seerrTrending: return nil
        }
        return items.first { $0.id == focus.id }
    }

    private func show(_ item: MediaItem?) {
        guard item?.id != spotlight?.id else { return }
        if reduceMotion { spotlight = item } else { withAnimation(.tvState) { spotlight = item } }
    }

    // MARK: Rows

    @ViewBuilder private func shelf(for section: TVHomeRow) -> some View {
        switch section {
        case .resume: row(.resume, "Continue watching", store.resume, wide: true)
        case .next: row(.next, "Up next", store.next, wide: true)
        case .movies: row(.movies, "Recently added movies", store.movies)
        case .series: row(.series, "Recently added series", store.series)
        case .episodes: episodeRow
        case .seerrTrending: seerrTrendingRow
        }
    }

    private func validRememberedID(for row: TVHomeRow, in items: [MediaItem]) -> String? {
        if let saved = remembered[row], items.contains(where: { $0.id == saved }) { return saved }
        return items.first?.id
    }

    private func reconcileFocusState() {
        for row in TVHomeRow.allCases {
            if row == .seerrTrending {
                if let saved = remembered[row], !seerrTrending.contains(where: { $0.listingID == saved }) {
                    remembered.removeValue(forKey: row)
                }
                continue
            }
            let currentItems = items(for: row)
            if let saved = remembered[row], !currentItems.contains(where: { $0.id == saved }) {
                remembered.removeValue(forKey: row)
            }
        }
        if let currentFocus = focus {
            show(item(for: currentFocus))
        } else if let shown = spotlight {
            let refreshed = TVHomeRow.allCases.lazy.flatMap { items(for: $0) }.first { $0.id == shown.id }
            show(refreshed)
        }
    }

    private func items(for row: TVHomeRow) -> [MediaItem] {
        switch row {
        case .resume: store.resume
        case .next: store.next
        case .movies: store.movies
        case .series: store.series
        case .episodes: store.episodes
        case .seerrTrending: []
        }
    }

    @ViewBuilder private func row(_ row: TVHomeRow, _ title: String, _ items: [MediaItem], wide: Bool = false) -> some View {
        if !items.isEmpty {
            TVShelf(title: title) {
                cards(row, items, wide: wide, stale: store.partial || store.loading)
            }
            // Entering a row returns focus to the card it last had, if that card still exists.
            .defaultFocus($focus, TVHomeFocus(row: row, id: validRememberedID(for: row, in: items) ?? items[0].id), priority: .userInitiated)
            .id(row)
        }
    }

    private var customizeFooter: some View {
        HStack {
            Button { editingLayout = true } label: {
                Label("Customize Home", systemImage: "slider.horizontal.3")
            }
            .font(.system(size: 24, weight: .semibold))
            .accessibilityIdentifier("customizeHome")
            Spacer()
        }
        .padding(.horizontal, TVLayout.margin)
        .padding(.top, 12)
        .focusSection()
    }

    private func cards(_ row: TVHomeRow, _ items: [MediaItem], wide: Bool, stale: Bool = false) -> some View {
        ForEach(items) { item in
            // Continue watching says how much is left of a movie; an episode keeps its number and name.
            TVCard(item: item, wide: wide, caption: row == .resume && item.Type != "Episode" ? TVMetadata.remaining(item) : nil, countStale: stale,
                   width: wide ? TVLayout.landscapeWidth : TVLayout.posterWidth, action: { coordinator.detail(item) },
                   focus: TVFocusTag(binding: $focus, value: TVHomeFocus(row: row, id: item.id)))
        }
    }

    private var partialNotice: some View {
        HStack(spacing: 28) {
            Text("Some rows couldn’t load.").font(.system(size: 24)).foregroundStyle(Color.tvMuted)
            Button("Retry") { refresh += 1 }.accessibilityIdentifier("partialRetry")
        }
        .padding(.horizontal, TVLayout.margin)
        .focusSection()
    }

    private var episodeRow: some View {
        TVShelf(title: "New episodes", identifier: "recentEpisodesShelf") {
            Button("See all") { coordinator.openLibrary(category: "Episodes", sort: .recentlyAdded) }
                .accessibilityIdentifier("seeAllEpisodes")
            Button(store.episodeError == nil ? "Refresh" : "Retry") {
                Task { if let api = coordinator.activeAPI { await store.retryEpisodes(api: api) } }
            }.disabled(store.episodesLoading).accessibilityIdentifier("refreshEpisodes")
        } content: {
            if store.episodesLoading {
                TVSkeletonRow(wide: true, count: 5)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Opening recent episodes…")
                    .accessibilityIdentifier("episodesLoading")
            } else if let error = store.episodeError {
                Text("Recent episodes couldn’t load. " + error).font(.system(size: 24)).foregroundStyle(Color.tvMuted)
                    .accessibilityIdentifier("episodesError")
            } else if store.episodes.isEmpty {
                Text("No recently added episodes.").font(.system(size: 24)).foregroundStyle(Color.tvMuted)
                    .accessibilityIdentifier("episodesEmpty")
            } else {
                cards(.episodes, store.episodes, wide: true)
            }
        }
        .defaultFocus($focus, TVHomeFocus(row: .episodes, id: validRememberedID(for: .episodes, in: store.episodes) ?? ""), priority: .userInitiated)
        .id(TVHomeRow.episodes)
    }

    @ViewBuilder private var seerrTrendingRow: some View {
        if seerr.isConnected && !seerrTrending.isEmpty {
            let visible = Array(seerrTrending.prefix(16))
            let rememberedID = remembered[.seerrTrending].flatMap { saved in
                visible.contains(where: { $0.listingID == saved }) ? saved : nil
            } ?? visible[0].listingID
            TVShelf(title: "Trending on Seerr", identifier: "seerrTrendingShelf") {
                Button("See all") { coordinator.tab = .requests }
                    .accessibilityIdentifier("seeAllSeerrTrending")
            } content: {
                ForEach(visible, id: \.listingID) { title in
                    TVSeerrPosterCard(
                        title: title,
                        width: TVLayout.posterWidth,
                        identifierPrefix: "homeSeerr-",
                        action: { selectedSeerrTitle = title },
                        focus: TVFocusTag(binding: $focus, value: TVHomeFocus(row: .seerrTrending, id: title.listingID))
                    )
                }
            }
            .defaultFocus($focus, TVHomeFocus(row: .seerrTrending, id: rememberedID), priority: .userInitiated)
            .id(TVHomeRow.seerrTrending)
        }
    }

    // MARK: States

    private var loadingRows: some View {
        VStack(alignment: .leading, spacing: 56) {
            TVSkeletonRow(wide: true, count: 5)
            TVSkeletonRow(wide: false, count: 8)
        }
        .padding(.horizontal, TVLayout.margin).padding(.top, 420)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Opening your library.")
        .accessibilityIdentifier("homeLoading")
    }

    private var emptyLibrary: some View {
        TVEmpty(title: "Your library is empty.", message: "Movies, series and episodes appear here when they’re added to this Jellyfin library.") {
            Button("Refresh library") { refresh += 1 }
            Button("Manage servers") { coordinator.tab = .settings }
        }
        .padding(.horizontal, TVLayout.margin).padding(.top, 160)
    }
}
