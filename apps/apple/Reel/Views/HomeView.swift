import SwiftUI

struct HomeData: Sendable {
    var resume: [MediaItem] = []
    var next: [MediaItem] = []
    var movies: [MediaItem] = []
    var shows: [MediaItem] = []
    var episodes: [MediaItem] = []
    var isEmpty: Bool { resume.isEmpty && next.isEmpty && movies.isEmpty && shows.isEmpty && episodes.isEmpty }
}

struct HomeView: View {
    @Environment(Session.self) private var session
    @Environment(PlaybackController.self) private var playback
    @Environment(SeerrStore.self) private var seerr: SeerrStore?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.foldCrease) private var foldCrease
    @Environment(\.screenInsets) private var screenInsets
    @ScaledMetric(relativeTo: .subheadline) private var categoryHeight = 44
    @State private var data = HomeData()
    @State private var loading = true
    @State private var error: String?
    @State private var category = "For you"
    @State private var featuredID: String?
    @State private var requestID = UUID()
    @State private var refreshTask: Task<Void, Never>?
    @State private var isVisible = false
    /// The featured band has scrolled up under the navigation bar.
    @State private var condensed = false
    /// Pull-down stretch distance at the top of Home.
    @State private var pull: CGFloat = 0
    @State private var showingLayoutEditor = false
    @State private var pinnedItems: [String: [MediaItem]] = [:]
    @State private var pinnedRequestID = UUID()
    @State private var seerrTrending: [SeerrTitle] = []
    @State private var seerrRequests: [SeerrRequest] = []
    @State private var seerrRequestTitles: [Int: SeerrTitle] = [:]
    private let homePreferences = HomePreferencesStore.shared
    private var homeConfig: HomeLayoutConfig { homePreferences.config(for: session.account?.id) }
    private var featured: [MediaItem] {
        let items = category == "Movies" ? data.movies : category == "Series" ? data.shows : Array(data.movies.prefix(4)) + Array(data.shows.prefix(2))
        return Array(items.prefix(8))
    }
    private var featuredItem: MediaItem? {
        featured.first(where: { $0.id == featuredID }) ?? featured.first ?? data.resume.first ?? data.episodes.first
    }
    private var activeFeaturedID: String? { featuredItem?.id }

    var body: some View {
        GeometryReader { geometry in
            let spread = FoldSpread(crease: foldCrease, in: geometry.frame(in: .global))
            let wide = spread != nil || AdaptiveLayout.homeBand(horizontalSizeClass, accessibility: dynamicTypeSize.isAccessibilitySize, width: geometry.size.width)
            // On a spread the margins follow the page, not the whole screen.
            let margin = AdaptiveLayout.margin(regular: wide, width: spread?.leadingWidth ?? geometry.size.width)
            let band = geometry.safeAreaInsets.top + Self.bandHeight(for: geometry.size, wide: wide, spread: spread)
            let compactFlatHero = wide && spread == nil && geometry.size.height < 700
            // The page spans the screen's side insets, such as the strip beside a foldable's screen,
            // so art and rows run to the edge; words and controls are inset by the larger of the
            // page's own insets and the screen's.
            let lead = max(geometry.safeAreaInsets.leading, screenInsets.leading)
            let trail = max(geometry.safeAreaInsets.trailing, screenInsets.trailing)
            let full = geometry.size.width + geometry.safeAreaInsets.leading + geometry.safeAreaInsets.trailing
            // A portrait screen with a side inset is a foldable's outer screen, whose strip holds the
            // clock and the tab bar. Rows stop at the strip there, as on every other screen, so the
            // clock never sits on artwork; landscape phones keep rows running to the edge.
            let strip = geometry.size.height > geometry.size.width ? trail : 0
            let noticeLimit = spread.map { max(0, geometry.safeAreaInsets.leading + $0.leadingWidth - FoldSpread.gutter) }
            Group {
                if loading && data.isEmpty { HomeSkeleton(wide: wide, margin: margin, top: geometry.safeAreaInsets.top, height: band, page: spread.map { $0.leadingWidth - FoldSpread.gutter }) }
                else if let error, data.isEmpty {
                    ScrollView {
                        FailureView(message: error) { refresh() }
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(minHeight: max(240, geometry.size.height * 0.6))
                    }.accessibilityIdentifier("homeErrorScroll")
                }
                else if data.isEmpty {
                    ScrollView {
                        ContentUnavailableView("A little quiet in here", systemImage: "film.stack", description: Text("Movies and series will appear when they’re added to your Jellyfin libraries."))
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(minHeight: max(240, geometry.size.height * 0.6))
                    }.accessibilityIdentifier("homeEmptyScroll")
                }
                else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: compactFlatHero ? 24 : wide ? 32 : 24) {
                            featuredBand(geometry, spread: spread, wide: wide, margin: margin, height: band, lead: lead, trail: trail, full: full)
                            if session.api?.isSimulatorPreview == true {
                                Label("History and library changes are off for this server in this build.", systemImage: "eye.slash")
                                    .font(.caption).foregroundStyle(Color.reelMuted)
                                    .padding(.leading, margin + lead).padding(.trailing, spread != nil ? 0 : margin + trail)
                                    .frame(maxWidth: noticeLimit ?? .infinity, alignment: .leading)
                            }
                            if let error {
                                HStack(spacing: 12) {
                                    Label(error, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Color.reelMuted)
                                    Spacer()
                                    Button("Retry") { refresh() }.font(.subheadline.weight(.semibold)).frame(minHeight: 44).disabled(loading).accessibilityIdentifier("homeRetry")
                                }
                                .padding(.leading, margin + lead).padding(.trailing, spread != nil ? 0 : margin + trail)
                                .frame(maxWidth: noticeLimit ?? .infinity, alignment: .leading)
                            }
                            // Held like a book, each page keeps its own shelves clear of the crease.
                            // Opened flat, rows span the whole inner screen and scroll under a side strip.
                            if let spread {
                                spreadRows(spread, inset: geometry.safeAreaInsets.leading, width: full - strip, margin: margin, lead: lead, trail: trail - strip)
                            } else {
                                rows(width: geometry.size.width, margin: margin, wide: wide, lead: lead, trail: trail - strip)
                                    .frame(width: full - strip, alignment: .leading).clipped()
                            }
                        }
                        .padding(.bottom, 36)
                    }
                    // The band runs under the navigation bar, which fills in once it scrolls away,
                    // and under the side strips.
                    .ignoresSafeArea(edges: [.top, .horizontal])
                    // Once the bar fills in, it is one solid band from the top edge to its bottom, under
                    // the side strip too, so no artwork shows above or beside it.
                    .overlay(alignment: .top) {
                        if condensed { Color.reelBackground.frame(height: geometry.safeAreaInsets.top).ignoresSafeArea(edges: [.top, .horizontal]).allowsHitTesting(false) }
                    }
                    .scrollEdgeEffectHidden(!condensed, for: .top)
                    .onScrollGeometryChange(for: CGFloat.self) { max(0, -($0.contentOffset.y + $0.contentInsets.top)) } action: { _, value in pull = value }
                    .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > band - 96 } action: { _, value in condensed = value }
                    .refreshable { await reload() }
                    .accessibilityIdentifier("homeScroll")
                }
            }
        }
        .reelCanvas()
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    ReelHaptics.light()
                    showingLayoutEditor = true
                } label: {
                    Image(systemName: "slider.horizontal.below.rectangle")
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(session.account == nil)
                .accessibilityIdentifier("homeCustomize")
                .accessibilityLabel("Customize Home")
                .accessibilityHint("Reorder or hide Home shelves and manage pinned filters.")
            }
            // A foldable's outer screen can turn this bar vertical, too narrow for the name.
            ToolbarItem(placement: .principal) {
                if horizontalSizeClass != .regular { ViewThatFits(in: .horizontal) { ReelMark(); ReelMark(markOnly: true) } }
            }
            // Pull to refresh does the same; this keeps a visible way to reload and shows progress,
            // grouped with the server switcher so the band carries only the filters.
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { refresh() } label: {
                    Group {
                        if loading { ProgressView().controlSize(.small) }
                        else { Image(systemName: "arrow.clockwise") }
                    }.frame(width: 44, height: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(loading || session.account == nil)
                    .accessibilityIdentifier("homeRefresh").accessibilityLabel("Refresh Home")
                    .accessibilityValue(loading ? "Loading" : "Ready")
                    .accessibilityHint("Reload your recommendations and recently added titles.")
                ServerSwitcher(compact: true).buttonStyle(.plain)
            }
        }
        .toolbarBackground(Color.reelBackground, for: .navigationBar)
        .toolbarBackgroundVisibility(condensed || (data.isEmpty && !loading) ? .visible : .hidden, for: .navigationBar)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: condensed)
        .navigationBarTitleDisplayMode(.inline)
        // A plain push: a zoom transition's swipe-down dismissal would take over
        // the pull-to-refresh and stretching artwork on Details.
        .navigationDestination(for: MediaItem.self) { DetailView(item: $0) }
        .sheet(isPresented: $showingLayoutEditor) { HomeLayoutEditorView().clearOfCrease() }
        .onAppear { isVisible = true; refresh() }
        .onDisappear { isVisible = false; cancelRefresh() }
        .task(id: "\(session.revision)|\(seerr?.revision ?? 0)|\(isVisible)") {
            await refreshSeerrShelves()
        }
        .onChange(of: session.libraryRevision) { _, _ in if isVisible { refresh() } }
        .onChange(of: homePreferences.revision) { _, _ in
            if isVisible {
                Task {
                    await refreshPinnedShelves()
                    await refreshSeerrShelves()
                }
            }
        }
        .onChange(of: session.revision) { _, _ in
            cancelRefresh()
            data = HomeData()
            pinnedItems = [:]
            seerrTrending = []
            seerrRequests = []
            seerrRequestTitles = [:]
            error = nil
            featuredID = nil
            category = "For you"
            pull = 0
            condensed = false
            if isVisible { refresh() }
        }
        .onChange(of: playback.activeItem == nil) { _, stopped in if stopped && isVisible { refresh() } }
    }

    /// Height of the featured band below the top safe area.
    static func bandHeight(for size: CGSize, wide: Bool, spread: FoldSpread?) -> CGFloat {
        if wide {
            // On short landscape flat screens (such as open flat iPhone Duo), keep the hero tight
            // enough that the first shelf sits clearly in view right below it without scrolling.
            if spread == nil && size.height < 700 {
                return min(340, max(280, size.height * 0.48))
            }
            return min(560, max(340, size.width * 0.42), size.height * 0.64)
        }
        // A phone shows the band and the first row's heading; a short outer screen keeps a row in view.
        return min(max(400, size.width * 1.1), size.height * 0.64)
    }

    // MARK: Featured band

    /// The featured title as a full-bleed band that runs under the navigation bar, with the category
    /// pills at its top and the selector under its buttons. On an open foldable in book posture the
    /// artwork spans both pages while every word and control stays 16 points clear of the crease.
    private func featuredBand(_ geometry: GeometryProxy, spread: FoldSpread?, wide: Bool, margin: CGFloat, height: CGFloat, lead: CGFloat, trail: CGFloat, full: CGFloat) -> some View {
        let top = geometry.safeAreaInsets.top
        let inset = geometry.safeAreaInsets.leading
        let leftPageLimit = spread.map { max(0, inset + $0.leadingWidth - FoldSpread.gutter) }
        let heroTextWidth = leftPageLimit.map { max(0, $0 - margin - lead) } ?? max(0, geometry.size.width - margin * 2)
        let selectorMaxWidth = leftPageLimit.map { max(44, $0 - (margin - 6 + lead)) } ?? max(44, geometry.size.width - margin * 2)
        let compactBand = wide && spread == nil && geometry.size.height < 700
        let item = featuredItem
        let stretch = reduceMotion ? 0 : min(240, max(0, pull))
        return VStack(alignment: .leading, spacing: 0) {
            if let item {
                // Keep the hero swipe gesture scoped to the hero body so scrolling
                // the horizontal category pills or feature selector never flips the hero.
                VStack(alignment: .leading, spacing: 0) {
                    HeroDetails(item: item, wide: wide, roomy: spread == nil && geometry.size.width >= AdaptiveLayout.roomyWidth)
                        .frame(maxWidth: wide ? min(560, heroTextWidth) : .infinity, alignment: .leading)
                        .padding(.leading, margin + lead)
                        .padding(.trailing, spread != nil ? 0 : margin + trail)
                }
                .padding(.top, top + 8 + categoryHeight + (compactBand ? 18 : wide ? 40 : 24))
                .frame(width: full, alignment: .leading)
                .frame(minHeight: max(0, height - (featured.count > 1 ? (compactBand ? 48 : wide ? 58 : 52) : 0)), alignment: .bottom)
                .contentShape(Rectangle())
                .simultaneousGesture(
                    DragGesture(minimumDistance: 28)
                        .onEnded { value in
                            guard featured.count > 1,
                                  abs(value.translation.width) >= 36,
                                  abs(value.translation.width) > abs(value.translation.height) * 1.5 else { return }
                            let currentIndex = featured.firstIndex(where: { $0.id == activeFeaturedID }) ?? 0
                            let delta = value.translation.width < 0 ? 1 : -1
                            let nextIndex = (currentIndex + delta + featured.count) % featured.count
                            ReelHaptics.selection()
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.24)) {
                                featuredID = featured[nextIndex].id
                            }
                        }
                )
                if featured.count > 1 {
                    // Each segment's 44 point target is wider than its mark; this lines the first
                    // mark up with the text above it.
                    featureSelector(maxWidth: selectorMaxWidth)
                        .padding(.leading, margin - 6 + lead)
                        .padding(.top, compactBand ? 6 : wide ? 14 : 8)
                }
            }
        }
        // The selector's 44 point targets already leave room under its marks.
        .padding(.bottom, featured.count > 1 ? 0 : 12)
        .frame(width: full, alignment: .leading)
        .frame(minHeight: item == nil ? 0 : height, alignment: .bottom)
        .overlay(alignment: .topLeading) {
            categories(leading: margin + lead, trailing: spread != nil ? 0 : margin + trail)
                .frame(width: leftPageLimit ?? full, alignment: .leading)
                .clipped()
                .padding(.top, top + 8)
        }
        .background {
            if let item {
                GeometryReader { background in
                    FeaturedArtwork(item: item, wide: wide, tallText: dynamicTypeSize.isAccessibilitySize)
                        .frame(width: background.size.width, height: background.size.height + stretch)
                        .clipped()
                        .offset(y: -stretch)
                        .id(item.id)
                        .transition(.opacity)
                }
                .allowsHitTesting(false)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.24), value: item?.id)
    }

    private func categories(leading: CGFloat, trailing: CGFloat) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(["For you", "Movies", "Series"], id: \.self) { name in
                    let selected = category == name
                    Button { ReelHaptics.selection(); category = name; featuredID = nil } label: {
                        Text(name).font(.subheadline.weight(.semibold))
                            .lineLimit(1).fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 16)
                            .frame(minWidth: 44, minHeight: categoryHeight)
                            // Selected is a lighter neutral fill, as on the other clients; the
                            // white button stays reserved for the band's main action.
                            .foregroundStyle(Color.reelText)
                            .background {
                                Capsule().fill(.ultraThinMaterial)
                                    .overlay { if selected { Capsule().fill(Color.reelText.opacity(0.24)) } }
                                    .overlay { Capsule().strokeBorder(selected ? Color.reelHairlineStrong : Color.reelHairline, lineWidth: 1) }
                            }
                            .contentShape(Capsule())
                    }.buttonStyle(ReelCardButtonStyle(scale: 0.96)).accessibilityIdentifier("home-\(name)")
                        .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
        .contentMargins(.leading, leading, for: .scrollContent)
        .contentMargins(.trailing, trailing, for: .scrollContent)
        .scrollIndicators(.hidden)
    }

    /// A segmented track, one segment per featured title, that picks what the band shows.
    private func featureSelector(maxWidth: CGFloat) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 0) {
                ForEach(featured) { item in
                    let selected = activeFeaturedID == item.id
                    Button { ReelHaptics.selection(); withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { featuredID = item.id } } label: {
                        Capsule().fill(selected ? Color.reelText : Color.reelText.opacity(0.32))
                            .frame(width: 32, height: 3)
                            .shadow(color: selected ? Color.reelText.opacity(0.35) : .clear, radius: 4)
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel("Feature \(item.Name)")
                        .accessibilityIdentifier("feature-\(item.id)").accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
        .scrollIndicators(.hidden)
        .frame(width: min(CGFloat(featured.count) * 44, max(44, maxWidth)), height: 44)
        .accessibilityIdentifier("homeFeatureSelector")
    }

    // MARK: Rows

    /// Card widths for a shelf that scrolls inside one page of a spread: three posters or two
    /// wide cards fill the page exactly, so at rest no card is cut off beside the crease.
    struct CardFit: Equatable {
        static let spacing: CGFloat = 14
        let poster: CGFloat
        let landscape: CGFloat
        /// `page` is the width cards have, from the shelf's leading margin to the page's edge.
        init(page: CGFloat) {
            poster = max(96, (page - 2 * Self.spacing) / 3)
            landscape = max(160, (page - Self.spacing) / 2)
        }
    }

    private enum HomeRowEntry: Identifiable {
        case builtIn(HomeShelfID)
        case pinned(PinnedSmartShelf)
        case emptyHiddenNotice

        var id: String {
            switch self {
            case .builtIn(let shelf): "builtin-\(shelf.rawValue)"
            case .pinned(let pin): "pinned-\(pin.id)"
            case .emptyHiddenNotice: "empty-hidden"
            }
        }
    }

    private var filteredSeerrTrending: [SeerrTitle] {
        seerrTrending.filter { title in
            switch category {
            case "Movies": return title.kind == .movie
            case "Series": return title.kind == .tv
            default: return true
            }
        }
    }

    private var activeHomeRows: [HomeRowEntry] {
        let config = homeConfig
        let seerrConnected = seerr?.isConnected == true
        let visibleShelves = config.visibleShelfIDs(seerrConnected: seerrConnected)
        let visiblePinned = config.homePinnedShelves.filter { pinMatchesCategory($0) }
        var entries: [HomeRowEntry] = []
        for shelfID in visibleShelves {
            switch shelfID {
            case .continueWatching:
                if !data.resume.isEmpty { entries.append(.builtIn(shelfID)) }
            case .upNext:
                if category != "Movies", !data.next.isEmpty { entries.append(.builtIn(shelfID)) }
            case .recentMovies:
                if category != "Series", !data.movies.isEmpty { entries.append(.builtIn(shelfID)) }
            case .recentSeries:
                if category != "Movies", !data.shows.isEmpty { entries.append(.builtIn(shelfID)) }
            case .newEpisodes:
                if category != "Movies", (loading && data.episodes.isEmpty) || !data.episodes.isEmpty {
                    entries.append(.builtIn(shelfID))
                }
            case .seerrTrending:
                if seerr?.api != nil, seerr?.connection?.user != nil, !filteredSeerrTrending.isEmpty {
                    entries.append(.builtIn(shelfID))
                }
            case .seerrRequests:
                if seerr?.api != nil, seerr?.connection?.user != nil, !seerrRequests.isEmpty {
                    entries.append(.builtIn(shelfID))
                }
            }
        }
        for pin in visiblePinned where !(pinnedItems[pin.id] ?? []).isEmpty {
            entries.append(.pinned(pin))
        }
        if visibleShelves.isEmpty && visiblePinned.isEmpty {
            entries.append(.emptyHiddenNotice)
        }
        return entries
    }

    /// `lead` and `trail` are the side insets from the screen's edges; the rows themselves span them.
    private func rows(width: CGFloat, margin: CGFloat, wide: Bool, lead: CGFloat, trail: CGFloat, fit: CardFit? = nil) -> some View {
        let entries = activeHomeRows
        return VStack(alignment: .leading, spacing: wide ? 32 : 24) {
            ForEach(entries) { entry in
                rowEntry(entry, width: width, margin: margin, wide: wide, lead: lead, trail: trail, fit: fit)
            }
        }
    }

    /// Held like a book, each page keeps its own shelves, side by side, and each shelf scrolls
    /// inside its page: a card is clipped 16 points short of the crease, never carried across it.
    /// `width` is the row area's width from the screen's leading edge; `inset` is where the page's
    /// own coordinates start within it.
    private func spreadRows(_ spread: FoldSpread, inset: CGFloat, width: CGFloat, margin: CGFloat, lead: CGFloat, trail: CGFloat) -> some View {
        let leftWidth = max(0, inset + spread.leadingWidth - FoldSpread.gutter)
        let rightStart = inset + spread.trailingStart + FoldSpread.gutter
        let rightWidth = max(0, width - rightStart)
        let fit = CardFit(page: leftWidth - margin - lead)
        let entries = activeHomeRows
        return VStack(alignment: .leading, spacing: 32) {
            ForEach(Array(stride(from: 0, to: entries.count, by: 2)), id: \.self) { index in
                HStack(alignment: .top, spacing: 0) {
                    rowEntry(entries[index], width: leftWidth, margin: margin, wide: true, lead: lead, trail: 0, fit: fit)
                        .frame(width: leftWidth, alignment: .leading)
                        .clipped()
                    Color.clear.frame(width: max(0, rightStart - leftWidth), height: 1)
                    if index + 1 < entries.count {
                        rowEntry(entries[index + 1], width: rightWidth, margin: FoldSpread.gutter, wide: true, lead: 0, trail: trail, fit: fit)
                            .frame(width: rightWidth, alignment: .leading)
                            .clipped()
                    }
                }
            }
        }
        .frame(width: width, alignment: .leading)
    }

    @ViewBuilder private func rowEntry(_ entry: HomeRowEntry, width: CGFloat, margin: CGFloat, wide: Bool, lead: CGFloat, trail: CGFloat, fit: CardFit?) -> some View {
        switch entry {
        case .builtIn(let shelfID):
            builtInShelf(shelfID, width: width, margin: margin, wide: wide, lead: lead, trail: trail, fit: fit)
        case .pinned(let pin):
            pinnedShelfRow(pin, items: pinnedItems[pin.id] ?? [], width: width, margin: margin, wide: wide, lead: lead, trail: trail, fit: fit)
        case .emptyHiddenNotice:
            VStack(alignment: .leading, spacing: 12) {
                Text("All Home shelves are hidden.")
                    .font(.headline)
                    .foregroundStyle(Color.reelText)
                Button("Customize Home") {
                    ReelHaptics.light()
                    showingLayoutEditor = true
                }
                .buttonStyle(QuietButton())
                .accessibilityIdentifier("homeEmptyCustomize")
            }
            .padding(.leading, margin + lead)
            .padding(.trailing, margin + trail)
        }
    }

    private func pinMatchesCategory(_ pin: PinnedSmartShelf) -> Bool {
        switch category {
        case "Movies": pin.category == "Movies" || pin.category == "All" || pin.parentID != nil
        case "Series": pin.category == "Series" || pin.category == "Episodes" || pin.category == "All" || pin.parentID != nil
        default: true
        }
    }

    @ViewBuilder private func builtInShelf(_ kind: HomeShelfID, width: CGFloat, margin: CGFloat, wide: Bool, lead: CGFloat, trail: CGFloat, fit: CardFit? = nil) -> some View {
        switch kind {
        case .continueWatching:
            if !data.resume.isEmpty {
                shelf(title: kind.title, margin: margin, lead: lead, trail: trail) {
                    ForEach(data.resume) { item in
                        Button { ReelHaptics.light(); playback.present(item) } label: { ResumeCard(item: item, width: fit?.landscape ?? landscapeWidth(width, margin: margin, wide: wide)) }
                            .buttonStyle(ReelCardButtonStyle())
                            .mediaCardQuickActions(for: item)
                            .accessibilityIdentifier("resume-\(item.id)")
                    }
                }
            }
        case .upNext:
            if category != "Movies" {
                row(kind.title, items: data.next, key: "next", width: width, margin: margin, wide: wide, lead: lead, trail: trail, fit: fit)
            }
        case .recentMovies:
            if category != "Series" {
                row(kind.title, items: data.movies, key: "movies", filter: "Movies", width: width, margin: margin, wide: wide, lead: lead, trail: trail, fit: fit)
            }
        case .recentSeries:
            if category != "Movies" {
                row(kind.title, items: data.shows, key: "shows", filter: "Series", width: width, margin: margin, wide: wide, lead: lead, trail: trail, fit: fit)
            }
        case .newEpisodes:
            if category != "Movies", loading && data.episodes.isEmpty {
                VStack(alignment: .leading, spacing: 14) {
                    Text(kind.title).font(.title3.weight(.bold)).tracking(-0.3)
                        .padding(.leading, margin + lead).padding(.trailing, margin + trail)
                    SkeletonRow(count: 3, width: fit?.landscape ?? landscapeWidth(width, margin: margin, wide: wide), aspect: 9 / 16)
                        .padding(.leading, margin + lead).padding(.trailing, margin + trail)
                }.accessibilityElement().accessibilityLabel("Loading new episodes")
            } else if category != "Movies" {
                row(kind.title, items: data.episodes, key: "episodes", filter: "Episodes", width: width, margin: margin, wide: wide, lead: lead, trail: trail, fit: fit)
            }
        case .seerrTrending:
            seerrTrendingShelf(width: width, margin: margin, wide: wide, lead: lead, trail: trail, fit: fit)
        case .seerrRequests:
            seerrActiveRequestsShelf(width: width, margin: margin, wide: wide, lead: lead, trail: trail, fit: fit)
        }
    }

    @ViewBuilder private func seerrTrendingShelf(width: CGFloat, margin: CGFloat, wide: Bool, lead: CGFloat, trail: CGFloat, fit: CardFit? = nil) -> some View {
        if let api = seerr?.api, let user = seerr?.connection?.user {
            let filtered = filteredSeerrTrending
            if !filtered.isEmpty {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkle.magnifyingglass")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.reelBlue)
                            .accessibilityHidden(true)
                        Text(HomeShelfID.seerrTrending.title)
                            .font(.title3.weight(.bold))
                            .tracking(-0.3)
                        Spacer()
                    }
                    .padding(.leading, margin + lead)
                    .padding(.trailing, margin + trail)

                    ScrollView(.horizontal) {
                        LazyHStack(alignment: .top, spacing: 14) {
                            ForEach(filtered, id: \.listingID) { title in
                                NavigationLink {
                                    SeerrDetailView(
                                        initial: title,
                                        api: api,
                                        user: user,
                                        accountID: session.account?.id ?? ""
                                    )
                                } label: {
                                    SeerrPosterCard(
                                        title: title,
                                        accountID: session.account?.id ?? "",
                                        width: fit?.poster ?? posterWidth(width, margin: margin, wide: wide)
                                    )
                                }
                                .buttonStyle(ReelCardButtonStyle())
                                .accessibilityIdentifier("homeSeerrTrending-\(title.listingID)")
                            }
                        }
                        .scrollTargetLayout()
                    }
                    .contentMargins(.leading, margin + lead, for: .scrollContent)
                    .contentMargins(.trailing, margin + trail, for: .scrollContent)
                    .scrollTargetBehavior(.viewAligned)
                    .scrollIndicators(.hidden)
                }
                .accessibilityIdentifier("homeSeerrTrendingShelf")
            }
        }
    }

    @ViewBuilder private func seerrActiveRequestsShelf(width: CGFloat, margin: CGFloat, wide: Bool, lead: CGFloat, trail: CGFloat, fit: CardFit? = nil) -> some View {
        if let api = seerr?.api, let user = seerr?.connection?.user, !seerrRequests.isEmpty {
            let cardWidth = fit?.landscape ?? landscapeWidth(width, margin: margin, wide: wide)
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.down.circle")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.reelBlue)
                        .accessibilityHidden(true)
                    Text(HomeShelfID.seerrRequests.title)
                        .font(.title3.weight(.bold))
                        .tracking(-0.3)
                    Spacer()
                }
                .padding(.leading, margin + lead)
                .padding(.trailing, margin + trail)

                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(seerrRequests) { request in
                            if let tmdbID = request.media?.tmdbId, let kind = request.kind {
                                let resolvedTitle = seerrRequestTitles[request.id] ?? SeerrTitle(id: tmdbID, mediaType: kind.rawValue)
                                NavigationLink {
                                    SeerrDetailView(
                                        initial: resolvedTitle,
                                        api: api,
                                        user: user,
                                        accountID: session.account?.id ?? ""
                                    )
                                } label: {
                                    seerrRequestHomeCard(request: request, title: seerrRequestTitles[request.id], width: cardWidth)
                                }
                                .buttonStyle(ReelCardButtonStyle())
                                .accessibilityIdentifier("homeSeerrRequest-\(request.id)")
                            }
                        }
                    }
                    .scrollTargetLayout()
                }
                .contentMargins(.leading, margin + lead, for: .scrollContent)
                .contentMargins(.trailing, margin + trail, for: .scrollContent)
                .scrollTargetBehavior(.viewAligned)
                .scrollIndicators(.hidden)
            }
            .accessibilityIdentifier("homeSeerrRequestsShelf")
        }
    }

    private func seerrRequestHomeCard(request: SeerrRequest, title: SeerrTitle?, width: CGFloat) -> some View {
        let badge = SeerrStatusPalette.requestBadge(for: request)
        let downloads = request.media?.activeDownloads ?? []
        let compact = width < 220
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: compact ? 10 : 12) {
                SeerrArtwork(path: title?.posterPath, accountID: session.account?.id ?? "")
                    .frame(width: compact ? 44 : 52, height: compact ? 66 : 78)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 6) {
                    Text(title?.displayTitle ?? "\(request.kind?.label ?? "Media") request #\(request.id)")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.reelText)
                        .lineLimit(2)
                    HStack(spacing: 5) {
                        SeerrGlassPill(text: request.statusLabel, symbol: badge.symbol, tint: badge.color)
                        if request.is4k == true {
                            SeerrGlassPill(text: "4K", tint: Color.reelBlue)
                        }
                    }
                    if let seasons = request.seasons, !seasons.isEmpty {
                        Text("Seasons " + seasons.map { String($0.seasonNumber) }.joined(separator: ", "))
                            .font(.caption2)
                            .foregroundStyle(Color.reelMuted)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            if !downloads.isEmpty {
                SeerrDownloadProgressCard(downloads: downloads, compact: true)
            }
        }
        .padding(12)
        .frame(width: width, alignment: .leading)
        .background(Color.reelSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.reelHairline, lineWidth: 1))
    }

    @ViewBuilder private func pinnedShelfRow(_ pin: PinnedSmartShelf, items: [MediaItem], width: CGFloat, margin: CGFloat, wide: Bool, lead: CGFloat, trail: CGFloat, fit: CardFit? = nil) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: pin.symbol)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.reelBlue)
                            .accessibilityHidden(true)
                        Text(pin.title).font(.title3.weight(.bold)).tracking(-0.3).lineLimit(1)
                    }
                    Spacer()
                    NavigationLink { LibraryView(mode: .library, pinnedShelf: pin) } label: {
                        HStack(spacing: 4) { Text("See all"); Image(systemName: "chevron.right").font(.caption.weight(.bold)) }
                            .font(.subheadline.weight(.semibold)).foregroundStyle(Color.reelMuted).frame(minHeight: 44)
                    }
                    .accessibilityIdentifier("pinned-\(pin.id)-seeAll")
                    .accessibilityLabel("See all \(pin.title)")
                }
                .padding(.leading, margin + lead)
                .padding(.trailing, margin + trail)
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(items, id: \.listingID) { item in
                            NavigationLink {
                                if item.isContainer { LibraryView(mode: .library, parent: item) }
                                else { DetailView(item: item) }
                            } label: {
                                if item.Type == "Episode" { EpisodeCard(item: item, width: fit?.landscape ?? landscapeWidth(width, margin: margin, wide: wide)) }
                                else { PosterCard(item: item, width: fit?.poster ?? posterWidth(width, margin: margin, wide: wide)) }
                            }
                            .buttonStyle(ReelCardButtonStyle())
                            .mediaCardQuickActions(for: item)
                            .accessibilityIdentifier("pinnedItem-\(pin.id)-\(item.id)")
                        }
                    }.scrollTargetLayout()
                }
                .contentMargins(.leading, margin + lead, for: .scrollContent)
                .contentMargins(.trailing, margin + trail, for: .scrollContent)
                .scrollTargetBehavior(.viewAligned).scrollIndicators(.hidden)
            }
        }
    }

    private func posterWidth(_ width: CGFloat, margin: CGFloat, wide: Bool) -> CGFloat {
        // At least 3.3 posters across a narrow regular window, 168 points once there is room.
        if wide { return min(168, max(140, (width - margin - 14 * 3) / 3.3)) }
        // About 2.3 posters across, so the row reads as scrollable.
        return max(104, ((width - margin) - 14 * 2) / 2.3)
    }

    private func landscapeWidth(_ width: CGFloat, margin: CGFloat, wide: Bool) -> CGFloat {
        if wide { return min(300, max(250, (width - margin - 14) / 2.15)) }
        return max(200, ((width - margin) - 14) / 1.45)
    }

    private func cancelRefresh() {
        refreshTask?.cancel()
        refreshTask = nil
        requestID = UUID()
        loading = false
    }

    private func refresh() {
        cancelRefresh()
        guard isVisible, let api = session.api else { return }
        let generation = UUID(); requestID = generation
        let account = session.revision
        loading = true; error = nil
        refreshTask = Task { @MainActor in
            defer {
                if requestID == generation { loading = false; refreshTask = nil }
            }
            await load(api: api, generation: generation, account: account)
        }
    }

    /// Pull to refresh: holds the spinner until the reload settles.
    private func reload() async {
        refresh()
        await refreshTask?.value
    }

    private func load(api: JellyfinAPI, generation: UUID, account: UUID) async {
        guard !Task.isCancelled, isVisible, requestID == generation, session.revision == account else { return }
        await playback.flushReports()
        guard !Task.isCancelled, isVisible, requestID == generation, session.revision == account else { return }
        async let resume: Result<[MediaItem], Error> = {
            do { return .success(try await api.page("UserItems/Resume", query: ["limit": "12", "mediaTypes": "Video"]).Items) }
            catch { return .failure(error) }
        }()
        async let next: Result<[MediaItem], Error> = {
            do { return .success(try await api.page("Shows/NextUp", query: ["limit": "12"]).Items) }
            catch { return .failure(error) }
        }()
        async let movies: Result<[MediaItem], Error> = {
            do { return .success(try await api.latest(type: "Movie")) }
            catch { return .failure(error) }
        }()
        async let shows: Result<[MediaItem], Error> = {
            do { return .success(try await api.latest(type: "Series")) }
            catch { return .failure(error) }
        }()
        async let episodes = recentEpisodes(api)
        let mainResults = await (resume, next, movies, shows)
        guard !Task.isCancelled, isVisible, requestID == generation, session.revision == account else { return }
        var result = data
        var mainFailure: Error?
        switch mainResults.0 { case .success(let items): result.resume = items; case .failure(let failure): mainFailure = failure }
        switch mainResults.1 { case .success(let items): result.next = items; case .failure(let failure): mainFailure = mainFailure ?? failure }
        switch mainResults.2 { case .success(let items): result.movies = items; case .failure(let failure): mainFailure = mainFailure ?? failure }
        switch mainResults.3 { case .success(let items): result.shows = items; case .failure(let failure): mainFailure = mainFailure ?? failure }
        data = result
        let mainError = mainFailure.map { "Some Home rows couldn’t refresh. " + $0.localizedDescription }
        error = mainError
        let episodeResult = await episodes
        guard !Task.isCancelled, isVisible, requestID == generation, session.revision == account else { return }
        switch episodeResult {
        case .success(let items): data.episodes = items
        case .failure(let failure): error = [mainError, "New episodes couldn’t load. " + failure.localizedDescription].compactMap { $0 }.joined(separator: "\n")
        }
        await refreshPinnedShelves()
        await refreshSeerrShelves()
    }

    private func refreshSeerrShelves() async {
        guard isVisible, let seerr, seerr.isConnected, let api = seerr.api, let user = seerr.connection?.user else {
            seerrTrending = []
            seerrRequests = []
            seerrRequestTitles = [:]
            return
        }
        let accountRevision = session.revision
        let seerrRevision = seerr.revision
        let config = homeConfig
        let wantsTrending = !config.isHidden(.seerrTrending)
        let wantsRequests = !config.isHidden(.seerrRequests)

        async let trendingTask: [SeerrTitle] = {
            guard wantsTrending else { return [] }
            let result = try? await api.browse(query: "", page: 1)
            return Array((result?.results ?? []).filter { $0.kind != nil }.prefix(14))
        }()

        async let requestsTask: [SeerrRequest] = {
            guard wantsRequests else { return [] }
            let result = try? await api.myRequests(userID: user.id, skip: 0)
            let active = (result?.results ?? []).filter { request in
                let hasDownloads = !(request.media?.activeDownloads.isEmpty ?? true)
                let mediaStatus = request.media?.status(is4k: request.is4k == true) ?? 1
                let isPendingOrProcessing = request.status == 1 || request.status == 4 || (request.status == 2 && mediaStatus != 5)
                return hasDownloads || isPendingOrProcessing
            }
            return Array(active.prefix(8))
        }()

        let (fetchedTrending, fetchedRequests) = await (trendingTask, requestsTask)
        guard !Task.isCancelled, isVisible, session.revision == accountRevision, seerr.revision == seerrRevision else { return }
        seerrTrending = fetchedTrending
        seerrRequests = fetchedRequests

        guard !fetchedRequests.isEmpty else {
            seerrRequestTitles = [:]
            return
        }

        var loadedTitles: [Int: SeerrTitle] = [:]
        await withTaskGroup(of: (Int, SeerrTitle?).self) { group in
            for request in fetchedRequests {
                guard let tmdbID = request.media?.tmdbId, let kind = request.kind else { continue }
                group.addTask {
                    let title = try? await api.detail(id: tmdbID, kind: kind)
                    return (request.id, title)
                }
            }
            for await (reqID, title) in group {
                if let title { loadedTitles[reqID] = title }
            }
        }
        guard !Task.isCancelled, isVisible, session.revision == accountRevision, seerr.revision == seerrRevision else { return }
        seerrRequestTitles = loadedTitles
    }

    private func refreshPinnedShelves() async {
        guard isVisible, let api = session.api else { return }
        let pins = homeConfig.homePinnedShelves
        let accountRevision = session.revision
        let generation = UUID()
        pinnedRequestID = generation
        guard !pins.isEmpty else {
            pinnedItems = [:]
            return
        }
        var loaded: [String: [MediaItem]] = [:]
        await withTaskGroup(of: (String, [MediaItem]?).self) { group in
            for pin in pins {
                let query = pin.query
                let path = query.path
                let params = query.parameters(start: 0, limit: 18)
                group.addTask {
                    let items = try? await api.page(path, query: params).Items
                    return (pin.id, items)
                }
            }
            for await (id, items) in group {
                if let items { loaded[id] = items }
            }
        }
        guard !Task.isCancelled, isVisible, pinnedRequestID == generation, session.revision == accountRevision else { return }
        pinnedItems = loaded
    }

    private func recentEpisodes(_ api: JellyfinAPI) async -> Result<[MediaItem], Error> {
        do { return .success(try await api.page("Items", query: LibraryQuery(category: "Episodes", sort: .recentlyAdded).parameters(start: 0, limit: 18)).Items) }
        catch { return .failure(error) }
    }

    private func shelf<Content: View>(title: String, margin: CGFloat, lead: CGFloat, trail: CGFloat, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.title3.weight(.bold)).tracking(-0.3)
                .padding(.leading, margin + lead).padding(.trailing, margin + trail)
            ScrollView(.horizontal) { LazyHStack(alignment: .top, spacing: 14, content: content).scrollTargetLayout() }
                .contentMargins(.leading, margin + lead, for: .scrollContent)
                .contentMargins(.trailing, margin + trail, for: .scrollContent)
                .scrollTargetBehavior(.viewAligned).scrollIndicators(.hidden)
        }
    }

    @ViewBuilder private func row(_ title: String, items: [MediaItem], key: String, filter: String? = nil, width: CGFloat, margin: CGFloat, wide: Bool, lead: CGFloat, trail: CGFloat, fit: CardFit? = nil) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(title).font(.title3.weight(.bold)).tracking(-0.3)
                    Spacer()
                    if let filter {
                        NavigationLink { LibraryView(mode: .library, initialFilter: filter, initialSort: .recentlyAdded, initialQueryIntent: true) } label: {
                            HStack(spacing: 4) { Text("See all"); Image(systemName: "chevron.right").font(.caption.weight(.bold)) }
                                .font(.subheadline.weight(.semibold)).foregroundStyle(Color.reelMuted).frame(minHeight: 44)
                        }.accessibilityIdentifier("recent-\(filter)-seeAll").accessibilityLabel("See all \(title.lowercased())")
                    }
                }.padding(.leading, margin + lead).padding(.trailing, margin + trail)
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(items) { item in
                            NavigationLink(value: item) {
                                if item.Type == "Episode" { EpisodeCard(item: item, width: fit?.landscape ?? landscapeWidth(width, margin: margin, wide: wide)) }
                                else { PosterCard(item: item, width: fit?.poster ?? posterWidth(width, margin: margin, wide: wide)) }
                            }
                            .buttonStyle(ReelCardButtonStyle())
                            .mediaCardQuickActions(for: item)
                            .accessibilityIdentifier("item-\(item.id)")
                        }
                    }.scrollTargetLayout()
                }
                .contentMargins(.leading, margin + lead, for: .scrollContent)
                .contentMargins(.trailing, margin + trail, for: .scrollContent)
                .scrollTargetBehavior(.viewAligned).scrollIndicators(.hidden)
            }
        }
    }
}

/// The featured title's words and actions, set over the band's artwork.
private struct HeroDetails: View {
    let item: MediaItem
    let wide: Bool
    /// A wide iPad band, which takes the largest title.
    let roomy: Bool
    @Environment(PlaybackController.self) private var playback
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .largeTitle) private var roomyTitleSize = 42
    @ScaledMetric(relativeTo: .largeTitle) private var wideTitleSize = 34
    @ScaledMetric(relativeTo: .largeTitle) private var titleSize = 30

    /// The first genre, as on the web client; episodes carry their series' genres, so they show none.
    private var genre: String? {
        guard item.Type != "Episode" else { return nil }
        return item.Genres?.first { !$0.isEmpty }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let genre {
                Text(genre).font(.subheadline.weight(.semibold)).foregroundStyle(Color.reelText.opacity(0.78))
                    .accessibilityIdentifier("homeHeroGenre")
            }
            Text(item.Name).font(.system(size: roomy ? roomyTitleSize : wide ? wideTitleSize : titleSize, weight: .bold))
                .tracking(-0.8).lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("homeHeroTitle")
            MetadataLine(item: item, foreground: Color.reelText.opacity(0.78))
            if wide, let overview = item.Overview, !overview.isEmpty {
                Text(overview).font(.subheadline).lineSpacing(3).lineLimit(2).foregroundStyle(Color.reelText.opacity(0.78))
            }
            (dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))) {
                if !item.isSeries {
                    Button { ReelHaptics.light(); playback.present(item) } label: {
                        Label(item.resumeTicks > 0 ? "Resume" : "Play", systemImage: "play.fill").frame(maxWidth: wide ? nil : .infinity)
                    }.buttonStyle(PrimaryButton()).accessibilityIdentifier("heroPlay")
                }
                // A series has no Play here, so Details becomes the primary action.
                if item.isSeries {
                    NavigationLink(value: item) {
                        Label("Details", systemImage: "info.circle").frame(maxWidth: wide ? nil : .infinity)
                    }.buttonStyle(PrimaryButton()).accessibilityIdentifier("heroDetails")
                } else {
                    NavigationLink(value: item) {
                        Label("Details", systemImage: "info.circle").frame(maxWidth: wide ? nil : .infinity)
                    }.buttonStyle(GlassDetailsButton()).accessibilityIdentifier("heroDetails")
                }
            }.padding(.top, 8)
        }
        .foregroundStyle(Color.reelText)
    }
}

/// Artwork behind the featured band. It darkens under the bar and behind the text, and fades into
/// the canvas at its foot, so the band has no edge.
private struct FeaturedArtwork: View {
    let item: MediaItem
    let wide: Bool
    /// At accessibility text sizes the title block climbs well up the band, so the scrim starts
    /// higher to keep it legible over bright artwork.
    var tallText = false

    var body: some View {
        Artwork(item: item, backdrop: true, width: wide ? 2000 : 1200)
            .overlay {
                LinearGradient(stops: [.init(color: Color.reelBackground.opacity(0.55), location: 0), .init(color: .clear, location: 0.3)],
                               startPoint: .top, endPoint: .bottom)
            }
            .overlay {
                if wide {
                    LinearGradient(stops: [.init(color: Color.reelBackground.opacity(0.78), location: 0), .init(color: Color.reelBackground.opacity(0.3), location: 0.45),
                                           .init(color: .clear, location: 0.75)],
                                   startPoint: .leading, endPoint: .trailing)
                }
            }
            .overlay {
                LinearGradient(stops: [.init(color: .clear, location: tallText ? 0.12 : wide ? 0.42 : 0.3),
                                       .init(color: Color.reelBackground.opacity(0.74), location: tallText ? 0.42 : wide ? 0.74 : 0.64),
                                       .init(color: Color.reelBackground, location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
    }
}

/// Secondary action over artwork: translucent fill with a hairline edge.
private struct GlassDetailsButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.headline)
            .padding(.horizontal, 20).padding(.vertical, 13).frame(minHeight: 50)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: ReelRadius.control))
            .overlay(RoundedRectangle(cornerRadius: ReelRadius.control).strokeBorder(Color.white.opacity(0.18), lineWidth: 1))
            .foregroundStyle(Color.reelText)
            .opacity(configuration.isPressed ? 0.75 : 1)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
    }
}

struct ContinueRow: View {
    let item: MediaItem
    var body: some View {
        HStack(spacing: 12) {
            Artwork(item: item, backdrop: true, width: 300).frame(width: 88, height: 58).clipShape(RoundedRectangle(cornerRadius: ReelRadius.artwork))
                .overlay { Image(systemName: "play.circle.fill").foregroundStyle(.white).shadow(radius: 3) }
            VStack(alignment: .leading, spacing: 5) {
                Text(item.title).font(.subheadline.weight(.semibold)).lineLimit(1).foregroundStyle(Color.reelText)
                Text(item.subtitle).font(.caption).lineLimit(1).foregroundStyle(Color.reelMuted)
                if item.progress > 0 { WatchProgressBar(value: item.progress) }
            }
        }.contentShape(Rectangle()).accessibilityElement(children: .combine)
    }
}

/// The first frame of Home, shaped like the band and the first row it becomes.
struct HomeSkeleton: View {
    var wide = false
    var margin: CGFloat = 20
    var top: CGFloat = 0
    var height: CGFloat = 460
    /// The left page's usable width when the phone is held like a book.
    var page: CGFloat?
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 12) {
                    RoundedRectangle(cornerRadius: 4).fill(Color.reelSurfaceRaised).frame(width: wide ? min(320, max(160, (page ?? 360) - margin * 2)) : 220, height: 30)
                    RoundedRectangle(cornerRadius: 4).fill(Color.reelSurfaceRaised).frame(width: 160, height: 14)
                    HStack(spacing: 10) {
                        ForEach(0..<2, id: \.self) { _ in
                            RoundedRectangle(cornerRadius: ReelRadius.control).fill(Color.reelSurfaceRaised).frame(maxWidth: wide ? 140 : .infinity).frame(height: 50)
                        }
                    }.frame(maxWidth: wide ? min(300, max(180, (page ?? 360) - margin * 2)) : .infinity, alignment: .leading).padding(.top, 8)
                }
                .padding(.horizontal, margin).padding(.bottom, wide ? 28 : 12)
                .frame(maxWidth: page ?? .infinity, minHeight: height, alignment: .bottomLeading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .topLeading) {
                    HStack(spacing: 8) { ForEach([88, 76, 72], id: \.self) { Capsule().fill(Color.reelSurfaceRaised).frame(width: CGFloat($0), height: 44) } }
                        .padding(.horizontal, margin).padding(.top, top + 8)
                        .frame(maxWidth: page ?? .infinity, alignment: .topLeading)
                        .clipped()
                }
                .background(LinearGradient(colors: [Color.reelSurface, Color.reelBackground], startPoint: .top, endPoint: .bottom))
                .modifier(ReelShimmer())
                RoundedRectangle(cornerRadius: 4).fill(Color.reelSurface).frame(width: 160, height: 18).padding(.horizontal, margin).modifier(ReelShimmer())
                if let page {
                    // Held like a book: as many placeholders as the left page's first shelf will show.
                    SkeletonRow(count: 3, width: HomeView.CardFit(page: page - margin).poster)
                        .padding(.leading, margin)
                        .frame(width: page, alignment: .leading)
                        .clipped()
                } else {
                    SkeletonRow(count: 5, width: wide ? 168 : 140).padding(.horizontal, margin)
                }
            }
        }
        .ignoresSafeArea(edges: .top)
        .scrollDisabled(true).accessibilityLabel("Loading library")
    }
}
