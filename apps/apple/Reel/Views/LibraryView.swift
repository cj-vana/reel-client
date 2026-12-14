import SwiftUI

struct LibraryView: View {
    enum Mode { case library, search }
    let mode: Mode
    init(mode: Mode, initialFilter: String = "All", initialSort: LibrarySort = .title, parent: MediaItem? = nil, initialQueryIntent: Bool = false, pinnedShelf: PinnedSmartShelf? = nil) {
        self.mode = mode
        self.pinnedShelf = pinnedShelf
        self.parent = parent ?? pinnedShelf?.parentStub
        let hasIntent = initialQueryIntent || pinnedShelf != nil
        self.initialQueryIntent = hasIntent
        let resolvedFilter = pinnedShelf?.category ?? initialFilter
        let resolvedSort = pinnedShelf?.sort ?? initialSort
        self.openingSort = resolvedSort
        _usesInitialQueryIntent = State(initialValue: hasIntent)
        _direction = State(initialValue: pinnedShelf?.direction ?? resolvedSort.defaultDirection)
        _filter = State(initialValue: resolvedFilter)
        _sort = State(initialValue: resolvedSort == .latestEpisodeAdded && resolvedFilter != "Series" ? .recentlyAdded : resolvedSort)
        _selectedLibrary = State(initialValue: pinnedShelf?.libraryID ?? "")
        _genre = State(initialValue: pinnedShelf?.genreID ?? "")
        _watchFilter = State(initialValue: pinnedShelf?.watchStatus ?? "Any")
        _favoritesOnly = State(initialValue: pinnedShelf?.favoritesOnly ?? false)
    }
    let parent: MediaItem?
    let initialQueryIntent: Bool
    let pinnedShelf: PinnedSmartShelf?
    private let openingSort: LibrarySort
    @Environment(Session.self) private var session
    @Environment(PlaybackController.self) private var playback
    @Environment(SeerrStore.self) private var seerr: SeerrStore?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.foldCrease) private var foldCrease
    @Environment(\.onFoldable) private var onFoldable
    @AppStorage("librarySplitPreview") private var splitPreviewEnabled = false
    @State private var page = LibraryPagination()
    @State private var libraries: [MediaItem] = []
    @State private var selectedLibrary = ""
    @State private var query = ""
    @State private var filter = "All"
    @State private var sort = LibrarySort.title
    @State private var direction = LibrarySortDirection.ascending
    @State private var favoritesOnly = false
    @State private var viewStyle = BrowseViewStyle.grid
    @State private var usesInitialQueryIntent = false
    @State private var preparedContext: ScopeIdentity?
    @State private var completedLoad: LoadIdentity?
    @State private var rootRestoredRevision: UUID?
    @State private var restoreRootAfterRetry = false
    @State private var optionsAttempt = 0
    @State private var lastOptionsAttempt = -1
    @State private var librariesReady = false
    @State private var genresReady = false
    @State private var preferencesError: String?
    @State private var resetIntent: ResetIntent?
    @State private var parentDetail: MediaItem?
    @State private var parentError: String?
    @State private var parentReadGeneration = UUID()
    @State private var genres: [MediaItem] = []
    @State private var genre = ""
    @State private var watchFilter = "Any"
    @State private var loading = false
    @State private var refreshFailed = false
    @State private var refreshTask: Task<Void, Never>?
    @State private var refreshTaskID: UUID?
    @State private var error: String?
    @State private var requestID = UUID()
    @State private var optionsError: String?
    @State private var optionsRequestID = UUID()
    @State private var optionsLoading = false
    @State private var scrolledDown = false
    @State private var headerHeight: CGFloat = 0
    @State private var headerScrollOffset: CGFloat = 0
    @State private var activeIndexLetter: String?
    @State private var indexHideTask: Task<Void, Never>?
    @State private var surpriseItem: MediaItem?
    @State private var pickingSurprise = false
    @State private var lastSurpriseID: String?
    @State private var inspectedItem: MediaItem?
    @State private var splitAvailable = false
    @State private var seerrResults: [SeerrTitle] = []
    @State private var seerrSearching = false
    private let homePreferences = HomePreferencesStore.shared
    private var items: [MediaItem] { page.items }
    private var request: LibraryQuery {
        LibraryQuery(search: query, category: filter, sort: sort, direction: direction, libraryID: selectedLibrary, genreID: genre,
                     watchStatus: watchFilter, favoritesOnly: favoritesOnly, parentID: parent?.id, parentType: parent?.Type, isSearch: mode == .search)
    }
    private var activeFilters: Int { [!selectedLibrary.isEmpty, !genre.isEmpty, watchFilter != "Any", favoritesOnly].filter { $0 }.count }
    private var filterDescription: String {
        [libraries.first { $0.id == selectedLibrary }?.Name,
         genres.first { $0.id == genre }?.Name, watchFilter == "Any" ? nil : watchFilter, favoritesOnly || filter == "Favorites" ? "Favorites" : nil].compactMap { $0 }.joined(separator: " · ")
    }
    /// Library: the title count. Search: the result count once a search has returned.
    private var countLabel: String? {
        guard mode == .search else { return page.total.map { "\($0) titles" } ?? "\(items.count) loaded" }
        guard request.canLoad, completedLoad == loadIdentity, let total = page.total else { return nil }
        return total == 1 ? "1 result" : "\(total) results"
    }
    private var refreshLabel: String { mode == .search ? "Refresh results" : "Refresh library" }
    private var refreshStateLabel: String { preparedContext != scopeIdentity ? "Checking filters" : loading ? "Loading" : "Ready" }
    private let filters = ["All", "Movies", "Series", "Episodes", "Favorites", "Collections", "Playlists"]
    private var availableSorts: [LibrarySort] { LibrarySort.allCases.filter { $0 != .latestEpisodeAdded || filter == "Series" } }
    private func sortLabel(_ value: LibrarySort) -> String { filter == "Series" && value == .recentlyAdded ? "Series added" : value.label }

    private var canPinCurrentView: Bool {
        mode == .library && session.account != nil && (parent != nil || activeFilters > 0 || filter != "All")
    }

    private var currentPinCandidate: PinnedSmartShelf {
        let libraryName = libraries.first { $0.id == selectedLibrary }?.Name ?? pinnedShelf?.libraryName
        let genreName = genres.first { $0.id == genre }?.Name ?? pinnedShelf?.genreName
        let title = PinnedSmartShelf.suggestedTitle(
            category: filter,
            libraryName: libraryName,
            genreName: genreName,
            watchStatus: watchFilter,
            favoritesOnly: favoritesOnly,
            parentName: (parentDetail ?? parent)?.Name
        )
        return PinnedSmartShelf(
            title: title,
            category: filter,
            libraryID: selectedLibrary,
            libraryName: libraryName,
            genreID: genre,
            genreName: genreName,
            watchStatus: watchFilter,
            favoritesOnly: favoritesOnly,
            sort: sort,
            direction: direction,
            parentID: parent?.id,
            parentType: parent?.Type
        )
    }

    private var isCurrentViewPinned: Bool {
        homePreferences.isPinned(signature: currentPinCandidate.signature, for: session.account?.id)
    }

    private var currentLibraryTitle: String {
        libraries.first { $0.id == selectedLibrary }?.Name ?? "All libraries"
    }
    private var showsCategories: Bool {
        mode == .library && parent == nil && pinnedShelf == nil
    }
    private var showsLibraryMenu: Bool {
        showsCategories && librariesReady && libraries.count > 1
    }
    private var showsBrowseControls: Bool {
        !(mode == .search && !request.canLoad)
    }

    enum HeaderLayout: Equatable {
        case wideFlat
        case bookSpread
        case compact
        case accessibility
    }

    nonisolated static func headerLayout(width: CGFloat, spread: FoldSpread?, splitActive: Bool, accessibility: Bool) -> HeaderLayout {
        if accessibility { return .accessibility }
        if spread != nil && !splitActive { return .bookSpread }
        if !splitActive && width >= 600 { return .wideFlat }
        return .compact
    }

    nonisolated static func resolveGrid(size: CGSize, regular: Bool, onFoldable: Bool, margin: CGFloat,
                                        single: Bool, spread: FoldSpread?, accessibility: Bool) -> PosterGrid {
        let minimum: CGFloat = regular ? (spread == nil && onFoldable ? 136 : 156) : 148
        return PosterGrid.resolve(
            availableWidth: size.width,
            margin: margin,
            minimum: minimum,
            spacing: gridSpacing,
            single: single,
            spread: spread,
            rowMinimum: accessibility ? nil : 340
        )
    }

    private func canUseSplitPreview(width: CGFloat, spread: FoldSpread?) -> Bool {
        mode == .library && !dynamicTypeSize.isAccessibilitySize && parent?.Type != "Playlist"
            && (spread != nil || (horizontalSizeClass == .regular && width >= 760))
    }

    private var alphabetAnchors: [String: String] {
        guard request.effectiveSort == .title, !dynamicTypeSize.isAccessibilitySize, items.count >= 8 else { return [:] }
        return AlphabetIndex.anchors(for: items)
    }

    private var showsAlphabetIndex: Bool {
        request.effectiveSort == .title && !dynamicTypeSize.isAccessibilitySize && alphabetAnchors.count >= 3
    }

    var body: some View {
        GeometryReader { geometry in
            // The two pages of an open foldable; the grid fills each and leaves the crease as its gutter.
            let spread = FoldSpread(crease: foldCrease, in: geometry.frame(in: .global))
            let canSplit = canUseSplitPreview(width: geometry.size.width, spread: spread)
            let splitActive = canSplit && splitPreviewEnabled
            Group {
                if splitActive {
                    splitContent(geometry: geometry, spread: spread)
                } else {
                    let margin = AdaptiveLayout.margin(regular: horizontalSizeClass == .regular, width: geometry.size.width)
                    browsePane(width: geometry.size.width, height: geometry.size.height, margin: margin, spread: spread, splitActive: false)
                }
            }
            .onChange(of: canSplit, initial: true) { _, value in splitAvailable = value }
        }
        .reelCanvas()
        .navigationTitle(pinnedShelf?.title ?? parent?.Name ?? (mode == .library ? "Library" : "Search"))
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $surpriseItem) { DetailView(item: $0) }
        // At accessibility sizes the collapsible field draws neither its icon nor its prompt, so it stays open.
        .modifier(LibrarySearch(query: $query, enabled: parent?.Type != "Playlist", alwaysVisible: mode == .search || dynamicTypeSize.isAccessibilitySize))
        .toolbar {
            // A blank search has nothing to refresh, so the button waits for a term.
            if !dynamicTypeSize.isAccessibilitySize && request.canLoad {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if mode == .library {
                        if canPinCurrentView {
                            Button { togglePinCurrentView() } label: {
                                Image(systemName: isCurrentViewPinned ? "pin.fill" : "pin")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(isCurrentViewPinned ? Color.reelBlue : Color.reelText)
                                    .frame(width: 30, height: 30)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("libraryPinFilter")
                            .accessibilityLabel(isCurrentViewPinned ? "Unpin from Home and Sidebar" : "Pin to Home and Sidebar")
                        }
                        if splitAvailable {
                            Button {
                                ReelHaptics.selection()
                                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) {
                                    splitPreviewEnabled.toggle()
                                }
                                if splitPreviewEnabled, inspectedItem == nil {
                                    inspectedItem = items.first { !$0.isContainer }
                                }
                            } label: {
                                Image(systemName: splitPreviewEnabled ? "rectangle.split.2x1.fill" : "rectangle.split.2x1")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(splitPreviewEnabled ? Color.reelBlue : Color.reelText)
                                    .frame(width: 30, height: 30)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("librarySplitToggle")
                            .accessibilityLabel(splitPreviewEnabled ? "Hide detail preview" : "Show detail preview")
                        }
                        Button { Task { await pickSurprise() } } label: {
                            Group {
                                if pickingSurprise { ProgressView().controlSize(.small) }
                                else { Image(systemName: "die.face.5").font(.system(size: 15, weight: .semibold)) }
                            }
                            .frame(width: 30, height: 30)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(loading || pickingSurprise || items.isEmpty || preparedContext != scopeIdentity)
                        .accessibilityIdentifier("librarySurpriseMe")
                        .accessibilityLabel("Surprise me")
                        .accessibilityHint("Open a random title from the current view.")
                    }
                    Button { Task { await refresh() } } label: {
                        ZStack {
                            if loading { ProgressView().controlSize(.small).accessibilityHidden(true) }
                            else { Image(systemName: "arrow.clockwise").font(.system(size: 15, weight: .semibold)).accessibilityHidden(true) }
                        }.frame(width: 30, height: 30)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).disabled(loading || !request.canLoad || preparedContext != scopeIdentity)
                        .accessibilityIdentifier("libraryRefresh").accessibilityLabel(refreshLabel)
                        .accessibilityValue(refreshStateLabel)
                        .accessibilityHint("Reload the current results with your selected sort and filters.")
                }
            }
        }
        .task(id: PreparationIdentity(scope: scopeIdentity, attempt: optionsAttempt)) { await prepareContext() }
        .task(id: loadIdentity) {
            guard preparedContext == scopeIdentity else { return }
            if completedLoad == loadIdentity, error == nil { return }
            cancelRefresh()
            if mode == .search {
                do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            }
            await load(reset: true)
        }
        .task(id: session.libraryRevision) { await loadParent() }
        .task(id: seerrSearchIdentity) { await loadSeerrSearch() }
        .onDisappear { cancelRefresh(); indexHideTask?.cancel(); optionsRequestID = UUID() }
        .confirmationDialog("Reset saved browse choices?", isPresented: Binding(get: { resetIntent != nil }, set: { if !$0 { resetIntent = nil } }), titleVisibility: .visible) {
            if let intent = resetIntent {
                Button("Reset this account’s browse choices", role: .destructive) { resetIntent = nil; resetPreferences(intent) }
                    .accessibilityIdentifier("confirmBrowseReset")
                Button("Cancel", role: .cancel) { resetIntent = nil }.accessibilityIdentifier("cancelBrowseReset")
            }
        } message: { Text("This resets only browse choices for this Jellyfin account on this device. Your saved sign-in and server library stay in place.") }
    }

    private func splitContent(geometry: GeometryProxy, spread: FoldSpread?) -> some View {
        let leftWidth = spread.map { $0.leadingWidth - FoldSpread.gutter }
            ?? max(360, (geometry.size.width * 0.54).rounded())
        let leftMargin = AdaptiveLayout.margin(regular: horizontalSizeClass == .regular, width: leftWidth)
        return HStack(spacing: 0) {
            browsePane(width: leftWidth, height: geometry.size.height, margin: leftMargin, spread: nil, splitActive: true)
                .frame(width: leftWidth)
                .clipped()
            if let spread {
                Color.clear.frame(width: spread.crease.width + 2 * FoldSpread.gutter)
            } else {
                Rectangle().fill(Color.reelHairline).frame(width: 1)
            }
            Group {
                if let inspected = inspectedItem {
                    DetailView(item: inspected, embeddedInSplitView: true)
                        .id(inspected.id)
                } else {
                    ContentUnavailableView(
                        "Inspect a title",
                        systemImage: "rectangle.split.2x1",
                        description: Text("Select a movie or series on the left to preview its details here without losing your place.")
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .reelCanvas()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            .accessibilityIdentifier("librarySplitInspector")
        }
    }

    private func browsePane(width: CGFloat, height: CGFloat, margin: CGFloat, spread: FoldSpread?, splitActive: Bool) -> some View {
        let paneSize = CGSize(width: width, height: height)
        let pageWidth = spread.map { $0.leadingWidth - FoldSpread.gutter }
        return ScrollViewReader { scroll in
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 16) {
                    accessibilityCategoryRail(margin: margin)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            accessibilityLibraryControls(margin: margin).id(ScrollAnchor.top)
                            refreshFailureView(margin: margin, pageWidth: pageWidth)
                            if items.isEmpty {
                                VStack(alignment: .leading, spacing: 20) {
                                    emptyState(size: paneSize, margin: margin, page: pageWidth, spread: spread)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .frame(minHeight: max(240, height * 0.4))
                                    seerrSearchCarousel(margin: margin, pageWidth: pageWidth)
                                }
                            } else {
                                listingContent(size: paneSize, margin: margin, spread: spread, scroll: scroll, splitActive: splitActive)
                            }
                        }.padding(.bottom, 24)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .refreshable { await refresh() }
                    .accessibilityIdentifier("libraryScroll")
                }
            } else {
                let anchors = alphabetAnchors
                let showIndex = showsAlphabetIndex && width >= 340 && (!splitActive || width >= 380)
                let layout = Self.headerLayout(width: width, spread: spread, splitActive: splitActive, accessibility: false)
                let hasHeader = showsCategories || showsBrowseControls || countLabel != nil || !filterDescription.isEmpty
                ZStack(alignment: .top) {
                    ZStack(alignment: .bottomTrailing) {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 0) {
                                Color.clear
                                    .frame(height: hasHeader ? max(1, headerHeight) : 1)
                                    .id(ScrollAnchor.top)
                                statusBanners(margin: margin, pageWidth: pageWidth)
                                refreshFailureView(margin: margin, pageWidth: pageWidth)
                                if items.isEmpty {
                                    VStack(alignment: .leading, spacing: 20) {
                                        emptyState(size: paneSize, margin: margin, page: pageWidth, spread: spread)
                                            .fixedSize(horizontal: false, vertical: true)
                                            .frame(minHeight: max(240, height * 0.4))
                                        seerrSearchCarousel(margin: margin, pageWidth: pageWidth)
                                    }
                                    .padding(.top, 8)
                                } else {
                                    listingContent(size: paneSize, margin: margin, spread: spread, scroll: scroll, splitActive: splitActive)
                                        .padding(.top, 4)
                                }
                            }
                        }
                        .scrollDismissesKeyboard(.interactively)
                        .refreshable { await refresh() }
                        .onScrollGeometryChange(for: CGFloat.self) { geometry in
                            let raw = geometry.contentOffset.y + geometry.contentInsets.top
                            return min(raw, 240)
                        } action: { _, offset in
                            if abs(headerScrollOffset - offset) > 0.5 {
                                headerScrollOffset = offset
                            }
                        }
                        .onScrollGeometryChange(for: Bool.self) {
                            $0.contentOffset.y > 700 && $0.contentSize.height > $0.containerSize.height + 200
                        } action: { _, value in
                            if value != scrolledDown {
                                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { scrolledDown = value }
                            }
                        }
                        .accessibilityIdentifier("libraryScroll")

                        if showIndex {
                            AlphabetIndexRail(
                                direction: direction,
                                anchors: anchors,
                                activeLetter: $activeIndexLetter,
                                onSelect: { letter, listingID in
                                    indexHideTask?.cancel()
                                    if reduceMotion { scroll.scrollTo(listingID, anchor: .top) }
                                    else { withAnimation(.easeOut(duration: 0.14)) { scroll.scrollTo(listingID, anchor: .top) } }
                                },
                                onRelease: {
                                    indexHideTask?.cancel()
                                    indexHideTask = Task { @MainActor in
                                        do { try await Task.sleep(for: .milliseconds(240)) } catch { return }
                                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                                            activeIndexLetter = nil
                                        }
                                    }
                                }
                            )
                            .frame(maxHeight: .infinity, alignment: .center)
                            .padding(.trailing, 2)
                        }

                        if scrolledDown && !items.isEmpty {
                            Button {
                                ReelHaptics.light()
                                if reduceMotion { scroll.scrollTo(ScrollAnchor.top, anchor: .top) }
                                else { withAnimation(.snappy) { scroll.scrollTo(ScrollAnchor.top, anchor: .top) } }
                            } label: {
                                Image(systemName: "arrow.up")
                                    .font(.system(size: 16, weight: .bold))
                                    .foregroundStyle(Color.reelText)
                                    .frame(width: 44, height: 44)
                                    .background(.ultraThinMaterial, in: Circle())
                                    .overlay(Circle().strokeBorder(Color.reelHairlineStrong, lineWidth: 1))
                                    .shadow(color: .black.opacity(0.45), radius: 12, y: 6)
                            }
                            .buttonStyle(ReelCardButtonStyle(scale: 0.92))
                            .padding(.trailing, showIndex ? max(margin, 28) : margin)
                            .padding(.bottom, 16)
                            .accessibilityLabel("Scroll to top")
                            .transition(.scale(scale: 0.85).combined(with: .opacity))
                        }
                    }

                    // Kept as a sibling of libraryScroll so horizontal category scroll queries always
                    // resolve the category rail, while translating 1:1 with libraryScroll so posters
                    // claim the entire display the moment you scroll.
                    if hasHeader {
                        slimHeader(layout: layout, width: width, margin: margin, spread: spread)
                            .frame(width: width, alignment: .topLeading)
                            .fixedSize(horizontal: false, vertical: true)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { value in
                                if abs(headerHeight - value) > 0.5 { headerHeight = value }
                            }
                            .offset(y: -headerScrollOffset)
                            .frame(width: width, height: max(0, headerHeight - headerScrollOffset), alignment: .topLeading)
                            .clipped()
                            .allowsHitTesting(headerScrollOffset < headerHeight - 1)
                    }
                }
            }
        }
    }

    // MARK: - Slim Posture-Aware Header (Flat, Book, Compact)

    @ViewBuilder private func slimHeader(layout: HeaderLayout, width: CGFloat, margin: CGFloat, spread: FoldSpread?) -> some View {
        switch layout {
        case .wideFlat:
            wideFlatHeader(width: width, margin: margin)
        case .bookSpread:
            if let spread {
                bookSpreadHeader(width: width, margin: margin, spread: spread)
            } else {
                compactHeader(margin: margin)
            }
        case .compact, .accessibility:
            compactHeader(margin: margin)
        }
    }

    private func wideFlatHeader(width: CGFloat, margin: CGFloat) -> some View {
        let compactLibrary = width < 820
        return VStack(alignment: .leading, spacing: 3) {
            if showsCategories || showsBrowseControls {
                HStack(alignment: .center, spacing: 10) {
                    if showsCategories {
                        compactCategoryRail(leadingMargin: 0, trailingMargin: 14, fadeTrailing: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if showsBrowseControls {
                        if !showsCategories {
                            compactTrailingControls(compactLibrary: compactLibrary)
                            Spacer(minLength: 0)
                        } else {
                            compactTrailingControls(compactLibrary: compactLibrary)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                    }
                }
                .padding(.horizontal, margin)
            }
            if countLabel != nil || !filterDescription.isEmpty {
                metadataHairline
                    .padding(.horizontal, margin)
            }
        }
        .padding(.top, 2)
        .padding(.bottom, 6)
    }

    private func bookSpreadHeader(width: CGFloat, margin: CGFloat, spread: FoldSpread) -> some View {
        let leftWidth = max(0, spread.leadingWidth - FoldSpread.gutter)
        let rightWidth = max(0, width - spread.trailingStart - FoldSpread.gutter)
        let creaseGap = spread.crease.width + 2 * FoldSpread.gutter
        return HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                if showsCategories {
                    compactCategoryRail(leadingMargin: margin, trailingMargin: 14, fadeTrailing: true)
                }
                if countLabel != nil || !filterDescription.isEmpty {
                    metadataHairline
                        .padding(.leading, margin)
                        .padding(.trailing, 4)
                }
            }
            .frame(width: leftWidth, alignment: .topLeading)
            .clipped()

            Color.clear.frame(width: creaseGap)

            Group {
                if showsBrowseControls {
                    ViewThatFits(in: .horizontal) {
                        compactTrailingControls(compactLibrary: false)
                        compactTrailingControls(compactLibrary: true)
                        VStack(alignment: .trailing, spacing: 2) {
                            if parent?.Type != "Playlist" {
                                HStack(spacing: 4) {
                                    compactSortControl(compact: true)
                                    compactDirectionControl(compact: true)
                                    compactFilterControl(compact: true)
                                }
                            }
                            HStack(spacing: 4) {
                                if showsLibraryMenu {
                                    librarySwitcherMenu(compact: false)
                                }
                                compactViewStyleControl(compact: true)
                            }
                        }
                    }
                    .padding(.trailing, margin)
                }
            }
            .frame(width: rightWidth, alignment: .topTrailing)
            .clipped()
        }
        .padding(.top, 2)
        .padding(.bottom, 6)
    }

    private func compactHeader(margin: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if showsCategories {
                compactCategoryRail(leadingMargin: margin, trailingMargin: margin, fadeTrailing: false)
            }
            if showsBrowseControls {
                Group {
                    if parent?.Type != "Playlist" {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 6) {
                                if showsLibraryMenu {
                                    librarySwitcherMenu(compact: false)
                                }
                                compactSortControl(compact: false)
                                compactDirectionControl(compact: false)
                                compactFilterControl(compact: false)
                                Spacer(minLength: 0)
                                compactViewStyleControl(compact: false)
                            }
                            HStack(spacing: 5) {
                                if showsLibraryMenu {
                                    librarySwitcherMenu(compact: true)
                                }
                                compactSortControl(compact: true)
                                compactDirectionControl(compact: true)
                                compactFilterControl(compact: true)
                                Spacer(minLength: 0)
                                compactViewStyleControl(compact: true)
                            }
                            WrapLayout(spacing: 6, lineSpacing: 4) {
                                if showsLibraryMenu {
                                    librarySwitcherMenu(compact: true)
                                }
                                compactSortControl(compact: false)
                                compactDirectionControl(compact: false)
                                compactFilterControl(compact: false)
                                compactViewStyleControl(compact: false)
                            }
                        }
                    } else {
                        HStack {
                            Spacer(minLength: 0)
                            compactViewStyleControl(compact: false)
                        }
                    }
                }
                .padding(.horizontal, margin)
            }
            if countLabel != nil || !filterDescription.isEmpty {
                metadataHairline
                    .padding(.horizontal, margin)
                    .padding(.top, 2)
            }
        }
        .padding(.top, 2)
        .padding(.bottom, 6)
    }

    private func compactCategoryRail(leadingMargin: CGFloat, trailingMargin: CGFloat, fadeTrailing: Bool) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                ForEach(filters, id: \.self) { name in
                    let selected = filter == name
                    Button { ReelHaptics.selection(); chooseCategory(name) } label: {
                        Text(name)
                            .font(.footnote.weight(.semibold))
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 13)
                            .frame(height: 34)
                            .foregroundStyle(selected ? Color.reelText : Color.reelMuted)
                            .background(selected ? Color.reelText.opacity(0.22) : Color.reelFill, in: Capsule())
                            .overlay(Capsule().strokeBorder(selected ? Color.reelHairlineStrong : Color.reelHairline, lineWidth: 1))
                            .padding(.vertical, 3)
                            .frame(minHeight: 40)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(ReelCardButtonStyle(scale: 0.96))
                    .accessibilityIdentifier("filter-\(name)")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
        .contentMargins(.leading, leadingMargin, for: .scrollContent)
        .contentMargins(.trailing, trailingMargin, for: .scrollContent)
        .scrollIndicators(.hidden)
        .clipped()
        .mask {
            if fadeTrailing {
                HStack(spacing: 0) {
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: 14)
                }
            } else {
                Color.black
            }
        }
    }

    @ViewBuilder private func compactTrailingControls(compactLibrary: Bool) -> some View {
        if parent?.Type != "Playlist" {
            HStack(spacing: compactLibrary ? 4 : 6) {
                if showsLibraryMenu {
                    librarySwitcherMenu(compact: compactLibrary)
                }
                compactSortControl(compact: compactLibrary)
                compactDirectionControl(compact: compactLibrary)
                compactFilterControl(compact: compactLibrary)
                compactViewStyleControl(compact: compactLibrary)
            }
        } else {
            compactViewStyleControl(compact: compactLibrary)
        }
    }

    private func librarySwitcherMenu(compact: Bool) -> some View {
        let active = !selectedLibrary.isEmpty
        return Menu {
            Picker("Library", selection: Binding(get: { selectedLibrary }, set: chooseLibrary)) {
                Text("All libraries").tag("")
                ForEach(libraries) { Text($0.Name).tag($0.id) }
            }
        } label: {
            Group {
                if compact && !active {
                    Image(systemName: "square.stack")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.reelText)
                        .frame(width: 32, height: 32)
                        .background(Color.reelFill, in: Circle())
                        .overlay(Circle().strokeBorder(Color.reelHairline, lineWidth: 1))
                        .padding(.vertical, 4)
                        .frame(minWidth: 32, minHeight: 40)
                        .contentShape(Rectangle())
                } else {
                    HStack(spacing: compact ? 4 : 5) {
                        Image(systemName: active ? "folder.fill" : "square.stack")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(active ? Color.reelBlue : Color.reelMuted)
                            .accessibilityHidden(true)
                        Text(currentLibraryTitle)
                            .font(.footnote.weight(.semibold))
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .frame(maxWidth: compact ? 70 : 112, alignment: .leading)
                            .fixedSize(horizontal: !compact, vertical: false)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(Color.reelTertiary)
                            .accessibilityHidden(true)
                    }
                    .foregroundStyle(Color.reelText)
                    .padding(.horizontal, compact ? 8 : 10)
                    .frame(height: compact ? 32 : 34)
                    .background(active ? Color.reelBlue.opacity(0.16) : Color.reelFill, in: Capsule())
                    .overlay(Capsule().strokeBorder(active ? Color.reelBlue.opacity(0.45) : Color.reelHairline, lineWidth: 1))
                    .padding(.vertical, compact ? 4 : 3)
                    .frame(minHeight: 40)
                    .contentShape(Rectangle())
                }
            }
        }
        .accessibilityIdentifier("librarySwitcherMenu")
        .accessibilityLabel("Library")
        .accessibilityValue(currentLibraryTitle)
    }

    private func compactSortControl(compact: Bool) -> some View {
        Menu {
            Picker("Sort", selection: Binding(get: { sort }, set: chooseSort)) {
                ForEach(availableSorts) { Text(sortLabel($0)).tag($0) }
            }
        } label: {
            HStack(spacing: compact ? 4 : 5) {
                Image(systemName: "arrow.up.arrow.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.reelMuted)
                    .accessibilityHidden(true)
                Text(sortLabel(sort))
                    .font(.footnote.weight(.semibold))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Color.reelTertiary)
                    .accessibilityHidden(true)
            }
            .foregroundStyle(Color.reelText)
            .padding(.horizontal, compact ? 8 : 10)
            .frame(height: compact ? 32 : 34)
            .background(Color.reelFill, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.reelHairline, lineWidth: 1))
            .padding(.vertical, compact ? 4 : 3)
            .frame(minHeight: 40)
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier("librarySort")
        .accessibilityValue(sortLabel(sort))
    }

    private func compactDirectionControl(compact: Bool) -> some View {
        Button { ReelHaptics.selection(); chooseDirection() } label: {
            Label(direction == .ascending ? "Ascending" : "Descending",
                  systemImage: direction == .ascending ? "arrow.up" : "arrow.down")
                .labelStyle(.iconOnly)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.reelText)
                .frame(width: compact ? 32 : 34, height: compact ? 32 : 34)
                .background(Color.reelFill, in: Circle())
                .overlay(Circle().strokeBorder(Color.reelHairline, lineWidth: 1))
                .padding(.vertical, compact ? 4 : 3)
                .frame(minWidth: compact ? 32 : 36, minHeight: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(ReelCardButtonStyle(scale: 0.94))
        .accessibilityIdentifier("libraryDirection")
        .accessibilityValue(direction.rawValue)
    }

    private func compactFilterControl(compact: Bool) -> some View {
        Menu {
            filterMenuItems
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "line.3.horizontal.decrease")
                    .font(.caption.weight(.semibold))
                if activeFilters > 0 {
                    Text("\(activeFilters)")
                        .font(.caption2.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(Color.reelBlue)
                }
            }
            .foregroundStyle(Color.reelText)
            .padding(.horizontal, activeFilters > 0 ? (compact ? 8 : 10) : 0)
            .frame(minWidth: compact ? 32 : 34)
            .frame(height: compact ? 32 : 34)
            .background(activeFilters > 0 ? Color.reelBlue.opacity(0.16) : Color.reelFill, in: Capsule())
            .overlay(Capsule().strokeBorder(activeFilters > 0 ? Color.reelBlue.opacity(0.45) : Color.reelHairline, lineWidth: 1))
            .padding(.vertical, compact ? 4 : 3)
            .frame(minWidth: compact ? 32 : 36, minHeight: 40)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(activeFilters == 0 ? "Filters" : "Filters, \(activeFilters) active")
        .accessibilityIdentifier("libraryFilters")
    }

    private func compactViewStyleControl(compact: Bool) -> some View {
        Picker("View style", selection: Binding(get: { viewStyle }, set: chooseView)) {
            Label("Grid", systemImage: "square.grid.2x2").tag(BrowseViewStyle.grid)
            Label("List", systemImage: "list.bullet").tag(BrowseViewStyle.list)
        }
        .labelStyle(.iconOnly)
        .pickerStyle(.segmented)
        .frame(width: compact ? 66 : 74)
        .frame(minHeight: 40)
        .accessibilityIdentifier("libraryViewStyle")
    }

    private var metadataHairline: some View {
        HStack(spacing: 6) {
            if let countLabel {
                Text(countLabel)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Color.reelMuted)
                    .accessibilityIdentifier("libraryCount")
            }
            if !filterDescription.isEmpty {
                if countLabel != nil {
                    Text("·")
                        .font(.caption)
                        .foregroundStyle(Color.reelTertiary)
                        .accessibilityHidden(true)
                }
                Text(filterDescription)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Color.reelMuted)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .accessibilityIdentifier("libraryFilterSummary")
                if activeFilters > 0 {
                    Button {
                        ReelHaptics.light()
                        clearFilters()
                    } label: {
                        Label("Clear", systemImage: "xmark")
                            .labelStyle(.titleAndIcon)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Color.reelText)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.reelFill, in: Capsule())
                            .overlay(Capsule().strokeBorder(Color.reelHairline, lineWidth: 1))
                    }
                    .buttonStyle(ReelCardButtonStyle(scale: 0.95))
                    .accessibilityLabel("Clear active filters")
                }
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: 18)
    }

    @ViewBuilder private func statusBanners(margin: CGFloat, pageWidth: CGFloat?) -> some View {
        let hasBanners = preferencesError != nil || (parentDetail ?? parent) != nil || optionsLoading || optionsError != nil
        if hasBanners {
            VStack(alignment: .leading, spacing: 10) {
                if let preferencesError {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(preferencesError).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("browsePreferencesError")
                        HStack {
                            Button("Retry saved choices") { retryPreferences() }.accessibilityIdentifier("retryBrowsePreferences")
                            Button("Reset saved choices") { confirmReset() }.accessibilityIdentifier("resetBrowsePreferences")
                        }.font(.caption)
                    }
                }
                if let container = parentDetail ?? parent {
                    VStack(alignment: .leading, spacing: 8) {
                        UnwatchedCountBadge(item: container)
                        WatchedStatusButton(item: container, identifier: "containerWatchStatus")
                        if let parentError {
                            Text("Container status could not refresh. Previous metadata is shown. " + parentError)
                                .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                            Button("Retry container status") { Task { await loadParent() } }.accessibilityIdentifier("retryContainerStatus")
                        }
                    }
                }
                if optionsLoading {
                    ProgressView(preparedContext == scopeIdentity ? "Loading filter choices…" : "Checking saved filters…")
                        .font(.caption).accessibilityIdentifier("libraryOptionsLoading")
                }
                if let optionsError {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(optionsError).font(.caption).foregroundStyle(Color.reelMuted).fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("libraryOptionsError")
                        Button("Retry library filters") { optionsAttempt += 1 }.disabled(optionsLoading).accessibilityIdentifier("libraryOptionsRetry")
                        if preparedContext != scopeIdentity {
                            Button("Use unfiltered view") { clearFilters() }.accessibilityIdentifier("libraryUseUnfiltered")
                        }
                    }
                }
            }
            .padding(.horizontal, margin)
            .padding(.bottom, 10)
            .frame(width: pageWidth, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Accessibility Text-Size Controls

    @ViewBuilder private func accessibilityCategoryRail(margin: CGFloat) -> some View {
        if showsCategories {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(filters, id: \.self) { name in
                        let selected = filter == name
                        Button { ReelHaptics.selection(); chooseCategory(name) } label: {
                            Text(name).font(.subheadline.weight(.semibold))
                                .fixedSize(horizontal: true, vertical: false).padding(.horizontal, 16).frame(minWidth: 44, minHeight: 44)
                                .foregroundStyle(selected ? Color.reelText : Color.reelMuted)
                                .background(selected ? Color.reelText.opacity(0.22) : Color.reelFill, in: Capsule())
                                .overlay(Capsule().strokeBorder(selected ? Color.reelHairlineStrong : Color.reelHairline, lineWidth: 1))
                                .contentShape(Capsule())
                        }.buttonStyle(ReelCardButtonStyle(scale: 0.96)).accessibilityIdentifier("filter-\(name)")
                            .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
            }.contentMargins(.horizontal, margin, for: .scrollContent).scrollIndicators(.hidden)
                // Chips stop at the safe area, so on iPhone Duo's outer screen they never pass under the status strip.
                .clipped()
                .padding(.top, 8)
        }
    }

    private func accessibilityLibraryControls(margin: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if let preferencesError {
                VStack(alignment: .leading, spacing: 10) {
                    Text(preferencesError).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("browsePreferencesError")
                    HStack {
                        Button("Retry saved choices") { retryPreferences() }.accessibilityIdentifier("retryBrowsePreferences")
                        Button("Reset saved choices") { confirmReset() }.accessibilityIdentifier("resetBrowsePreferences")
                    }.font(.caption)
                }.padding(.horizontal, margin)
            }
            if let container = parentDetail ?? parent {
                VStack(alignment: .leading, spacing: 10) {
                    UnwatchedCountBadge(item: container)
                    WatchedStatusButton(item: container, identifier: "containerWatchStatus")
                    if let parentError {
                        Text("Container status could not refresh. Previous metadata is shown. " + parentError)
                            .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                        Button("Retry container status") { Task { await loadParent() } }.accessibilityIdentifier("retryContainerStatus")
                    }
                }.padding(.horizontal, margin)
            }
            VStack(alignment: .leading, spacing: 8) {
                if let countLabel {
                    Text(countLabel).font(.footnote.weight(.medium)).foregroundStyle(Color.reelMuted).accessibilityIdentifier("libraryCount")
                }
                // An empty search has nothing to sort or filter yet.
                if mode == .search && !request.canLoad { EmptyView() }
                else if parent?.Type != "Playlist" {
                    WrapLayout(spacing: 8, lineSpacing: 8) {
                        accessibilitySortControl
                        accessibilityDirectionControl
                        accessibilityFilterControl
                        accessibilityViewStyleControl
                    }
                } else { accessibilityViewStyleControl }
                if request.canLoad {
                    // Styled like the sort chip above it, not as a full-width slab.
                    Button { Task { await refresh() } } label: {
                        HStack(spacing: 6) {
                            if loading { ProgressView().controlSize(.small).accessibilityHidden(true) }
                            else { Image(systemName: "arrow.clockwise").font(.footnote.weight(.semibold)).foregroundStyle(Color.reelMuted).accessibilityHidden(true) }
                            Text(loading ? "Loading…" : refreshLabel)
                                .fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
                        }.font(.subheadline.weight(.semibold)).foregroundStyle(Color.reelText).padding(.horizontal, 14)
                            .frame(minHeight: 44, alignment: .leading).background(Color.reelFill, in: Capsule()).contentShape(Capsule())
                    }.buttonStyle(.plain).disabled(loading || !request.canLoad || preparedContext != scopeIdentity)
                        .accessibilityIdentifier("libraryRefresh").accessibilityLabel(refreshLabel)
                        .accessibilityValue(refreshStateLabel)
                        .accessibilityHint("Reload the current results with your selected sort and filters.")
                }
            }.padding(.horizontal, margin)
            if !filterDescription.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(filterDescription).font(.footnote).foregroundStyle(Color.reelMuted)
                        .lineLimit(nil).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("libraryFilterSummary")
                }
                .padding(.horizontal, margin)
            }
            if optionsLoading {
                ProgressView(preparedContext == scopeIdentity ? "Loading filter choices…" : "Checking saved filters…")
                    .font(.caption).padding(.horizontal, margin).accessibilityIdentifier("libraryOptionsLoading")
            }
            if let optionsError {
                VStack(alignment: .leading, spacing: 8) {
                    Text(optionsError).font(.caption).foregroundStyle(Color.reelMuted).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("libraryOptionsError")
                    Button("Retry library filters") { optionsAttempt += 1 }.disabled(optionsLoading).accessibilityIdentifier("libraryOptionsRetry")
                    if preparedContext != scopeIdentity {
                        Button("Use unfiltered view") { clearFilters() }.accessibilityIdentifier("libraryUseUnfiltered")
                    }
                }.padding(.horizontal, margin)
            }
        }
    }

    private var accessibilitySortControl: some View {
        Menu {
            Picker("Sort", selection: Binding(get: { sort }, set: chooseSort)) {
                ForEach(availableSorts) { Text(sortLabel($0)).tag($0) }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "arrow.up.arrow.down").font(.footnote.weight(.semibold)).foregroundStyle(Color.reelMuted)
                Text(sortLabel(sort)).lineLimit(nil).fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
                Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.bold)).foregroundStyle(Color.reelTertiary)
            }.font(.subheadline.weight(.semibold)).foregroundStyle(Color.reelText).padding(.horizontal, 14)
                .frame(minHeight: 44, alignment: .leading).background(Color.reelFill, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.reelHairline, lineWidth: 1))
                .contentShape(Capsule())
        }.accessibilityIdentifier("librarySort").accessibilityValue(sortLabel(sort))
    }

    private var accessibilityDirectionControl: some View {
        Button { ReelHaptics.selection(); chooseDirection() } label: {
            Label(direction == .ascending ? "Ascending" : "Descending", systemImage: direction == .ascending ? "arrow.up" : "arrow.down")
                // The circle grows with the arrow at accessibility sizes instead of clipping it.
                .labelStyle(.iconOnly).font(.subheadline.weight(.semibold))
                .padding(10).frame(minWidth: 44, minHeight: 44)
                .background(Color.reelFill, in: Circle())
                .overlay(Circle().strokeBorder(Color.reelHairline, lineWidth: 1))
                .contentShape(Circle())
        }.buttonStyle(ReelCardButtonStyle(scale: 0.94)).accessibilityIdentifier("libraryDirection").accessibilityValue(direction.rawValue)
    }

    private var accessibilityFilterControl: some View {
        Menu {
            filterMenuItems
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "line.3.horizontal.decrease")
                Text(activeFilters > 0 ? "Filters · \(activeFilters)" : "Filters")
            }.font(.subheadline.weight(.semibold)).padding(.horizontal, 14)
                .frame(minWidth: 44, minHeight: 44).background(Color.reelFill, in: Capsule())
                .overlay(Capsule().strokeBorder(activeFilters > 0 ? Color.reelBlue.opacity(0.4) : Color.reelHairline, lineWidth: 1))
                .contentShape(Capsule())
                .foregroundStyle(Color.reelText)
        }.accessibilityLabel(activeFilters == 0 ? "Filters" : "Filters, \(activeFilters) active").accessibilityIdentifier("libraryFilters")
    }

    private var accessibilityViewStyleControl: some View {
        Picker("View style", selection: Binding(get: { viewStyle }, set: chooseView)) {
            Label("Grid", systemImage: "square.grid.2x2").tag(BrowseViewStyle.grid)
            Label("List", systemImage: "list.bullet").tag(BrowseViewStyle.list)
        }.labelStyle(.iconOnly).pickerStyle(.segmented).frame(width: 92).accessibilityIdentifier("libraryViewStyle")
    }

    @ViewBuilder private var filterMenuItems: some View {
        if parent == nil {
            Picker("Library", selection: Binding(get: { selectedLibrary }, set: chooseLibrary)) {
                Text("All libraries").tag("")
                if !selectedLibrary.isEmpty, !libraries.contains(where: { $0.id == selectedLibrary }) { Text("Checking saved library…").tag(selectedLibrary) }
                ForEach(libraries) { Text($0.Name).tag($0.id) }
            }.disabled(!librariesReady)
        }
        Picker("Genre", selection: Binding(get: { genre }, set: chooseGenre)) {
            Text("All genres").tag("")
            if !genre.isEmpty, !genres.contains(where: { $0.id == genre }) { Text("Checking saved genre…").tag(genre) }
            ForEach(genres) { Text($0.Name).tag($0.id) }
        }.disabled(!genresReady)
        Picker("Watch status", selection: Binding(get: { watchFilter }, set: chooseWatch)) { Text("Any").tag("Any"); Text("Unwatched").tag("Unwatched"); Text("Watched").tag("Watched") }
        Toggle("Favorites only", isOn: Binding(get: { favoritesOnly || filter == "Favorites" }, set: chooseFavorites))
            .disabled(filter == "Favorites").accessibilityIdentifier("libraryFavorites")
        if canPinCurrentView {
            Button(isCurrentViewPinned ? "Unpin from Home and Sidebar" : "Pin to Home and Sidebar",
                   systemImage: isCurrentViewPinned ? "pin.slash" : "pin") {
                togglePinCurrentView()
            }
            .accessibilityIdentifier("libraryPinMenuAction")
        }
        if mode == .library && dynamicTypeSize.isAccessibilitySize && !items.isEmpty {
            Button("Surprise me", systemImage: "die.face.5") {
                Task { await pickSurprise() }
            }
            .disabled(loading || pickingSurprise)
        }
        if activeFilters > 0 { Button("Clear filters", systemImage: "xmark.circle") { clearFilters() } }
        if optionsError != nil { Button("Retry library filters", systemImage: "arrow.clockwise") { optionsAttempt += 1 }.disabled(optionsLoading) }
    }

    @ViewBuilder private func refreshFailureView(margin: CGFloat, pageWidth: CGFloat? = nil) -> some View {
        if refreshFailed, let error {
            VStack(alignment: .leading, spacing: 8) {
                Text("Your loaded titles are still here.").font(.caption).foregroundStyle(Color.reelText)
                Text(error).font(.caption).foregroundStyle(Color.reelMuted)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Retry refresh") { Task { await refresh() } }
                    .buttonStyle(QuietButton()).disabled(loading).accessibilityIdentifier("libraryRefreshRetry")
            }
            .padding(.horizontal, margin)
            .padding(.bottom, 10)
            .frame(width: pageWidth, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// `page` is the left page's width on an open foldable: a message keeps to it, clear of the crease.
    @ViewBuilder private func emptyState(size: CGSize, margin: CGFloat, page: CGFloat? = nil, spread: FoldSpread? = nil) -> some View {
        if preparedContext != scopeIdentity, request.canLoad {
            if optionsLoading { loadingPlaceholder("Checking saved filters…", size: size, margin: margin, spread: spread) }
            else {
                ContentUnavailableView("Check your saved filters", systemImage: "line.3.horizontal.decrease", description: Text("Retry the filter choices or use an unfiltered view before loading this collection."))
                    .frame(width: page).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        else if loading { loadingPlaceholder("Finding your titles…", size: size, margin: margin, spread: spread) }
        else {
            Group {
                if let error { FailureView(message: error) { Task { await load(reset: true) } } }
                else if mode == .search && query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    ContentUnavailableView("A title in mind?", systemImage: "magnifyingglass", description: Text("Search movies, series and episodes.").foregroundStyle(Color.reelMuted))
                } else {
                    ContentUnavailableView(filter == "Favorites" ? "Keep the good ones close" : "No titles found", systemImage: filter == "Favorites" ? "heart" : "film", description: Text(filter == "Favorites" ? "Tap the heart on a film or series to save it here." : "Try another search or library."))
                }
            }
            .frame(width: page).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Rows instead of posters: the list view, and every view at accessibility text sizes.
    private var showsRows: Bool { dynamicTypeSize.isAccessibilitySize || viewStyle == .list }

    /// Grid columns from the width: as many posters as fit at the minimum width, never fewer than two.
    /// On an open foldable held like a book each page gets its own columns, so nothing sits on the crease.
    private func gridMetrics(size: CGSize, margin: CGFloat, spread: FoldSpread?) -> PosterGrid {
        Self.resolveGrid(
            size: size,
            regular: horizontalSizeClass == .regular,
            onFoldable: onFoldable,
            margin: margin,
            single: showsRows,
            spread: spread,
            accessibility: dynamicTypeSize.isAccessibilitySize
        )
    }
    nonisolated private static let gridSpacing: CGFloat = 16

    /// Shaped like the grid or list it stands in for, so nothing jumps when titles arrive.
    private func loadingPlaceholder(_ label: String, size: CGSize, margin: CGFloat, spread: FoldSpread?) -> some View {
        let grid = gridMetrics(size: size, margin: margin, spread: spread)
        let list = showsRows
        return LazyVGrid(columns: grid.columns(spacing: Self.gridSpacing), alignment: .leading, spacing: list ? 16 : 24) {
            ForEach(0..<(list ? 5 * grid.count : grid.count * 2), id: \.self) { _ in
                if list {
                    (dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(alignment: .top, spacing: 16))) {
                        RoundedRectangle(cornerRadius: ReelRadius.artwork).fill(Color.reelSurface).frame(width: 88, height: 132)
                        VStack(alignment: .leading, spacing: 8) {
                            RoundedRectangle(cornerRadius: 4).fill(Color.reelSurface).frame(width: 160, height: 14)
                            RoundedRectangle(cornerRadius: 4).fill(Color.reelSurface).frame(width: 96, height: 12)
                        }.padding(.top, 4)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        RoundedRectangle(cornerRadius: ReelRadius.artwork).fill(Color.reelSurface).frame(width: grid.width, height: grid.width * 1.5)
                        RoundedRectangle(cornerRadius: 4).fill(Color.reelSurface).frame(width: grid.width * 0.7, height: 12)
                        RoundedRectangle(cornerRadius: 4).fill(Color.reelSurface).frame(width: grid.width * 0.4, height: 10)
                    }
                }
            }
        }
        .padding(.leading, grid.leadingInset)
        .padding(.horizontal, margin)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(ReelShimmer())
        .accessibilityElement().accessibilityLabel(label)
    }

    private func listingContent(size: CGSize, margin: CGFloat, spread: FoldSpread?, scroll: ScrollViewProxy, splitActive: Bool = false) -> some View {
        let grid = gridMetrics(size: size, margin: margin, spread: spread)
        let pageWidth = spread.map { $0.leadingWidth - FoldSpread.gutter }
        return VStack(alignment: .leading, spacing: 0) {
            LazyVGrid(columns: grid.columns(spacing: Self.gridSpacing), alignment: .leading, spacing: showsRows ? 16 : 24) {
                ForEach(items, id: \.listingID) { item in
                    Group {
                        if splitActive && !item.isContainer {
                            Button {
                                ReelHaptics.selection()
                                inspectedItem = item
                            } label: {
                                libraryCard(item, width: grid.width, selected: inspectedItem?.id == item.id)
                            }
                        } else {
                            NavigationLink {
                                if item.isContainer { LibraryView(mode: .library, parent: item) }
                                // A plain push: a zoom transition's swipe-down dismissal would
                                // take over pull-to-refresh on Details.
                                else { DetailView(item: item) }
                            } label: { libraryCard(item, width: grid.width) }
                        }
                    }
                    .id(item.listingID)
                    .buttonStyle(ReelCardButtonStyle())
                    .mediaCardQuickActions(for: item)
                    .accessibilityIdentifier("item-\(item.id)")
                }
            }
            .padding(.leading, grid.leadingInset)
            .padding(.horizontal, margin)
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(spacing: 0) {
                if let error, !refreshFailed {
                    Text(error).font(.footnote).padding()
                    Button("Retry") { Task { await load(reset: false) } }
                        .disabled(loading).accessibilityIdentifier("libraryRetry")
                }
                if page.hasMore && error == nil {
                    Button { ReelHaptics.light(); Task { await load(reset: false) } } label: {
                        if loading { ProgressView() }
                        else if let total = page.total, total > items.count {
                            Text("Load more · \(total - items.count) left")
                        } else { Text("Load more titles") }
                    }.buttonStyle(QuietButton()).disabled(loading || preparedContext != scopeIdentity).padding(24)
                        .accessibilityLabel("Load more titles").accessibilityIdentifier("loadMore")
                }
                if page.nextIndex > 60 {
                    Button {
                        if reduceMotion { scroll.scrollTo(ScrollAnchor.top, anchor: .top) }
                        else { withAnimation(.snappy) { scroll.scrollTo(ScrollAnchor.top, anchor: .top) } }
                    } label: { Label("Back to top", systemImage: "arrow.up.to.line") }
                        .buttonStyle(QuietButton()).padding(.bottom, 12).accessibilityIdentifier("libraryBackToTop")
                }
            }
            .frame(width: pageWidth)
            .frame(maxWidth: .infinity, alignment: pageWidth == nil ? .center : .leading)

            seerrSearchCarousel(margin: margin, pageWidth: pageWidth).padding(.top, 16)
            Color.clear.frame(height: 24)
        }
    }

    private var seerrSearchIdentity: String {
        "\(mode == .search ? "s" : "l")|\(query.trimmingCharacters(in: .whitespacesAndNewlines))|\(seerr?.revision ?? 0)|\(session.revision)"
    }

    private func loadSeerrSearch() async {
        guard mode == .search,
              let seerr,
              seerr.isConnected,
              let api = seerr.api else {
            seerrResults = []
            seerrSearching = false
            return
        }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            seerrResults = []
            seerrSearching = false
            return
        }
        do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
        seerrSearching = true
        defer { seerrSearching = false }
        if let result = try? await api.browse(query: trimmed, page: 1) {
            guard !Task.isCancelled else { return }
            seerrResults = Array(result.results.filter { $0.kind != nil }.prefix(14))
        } else if !Task.isCancelled {
            seerrResults = []
        }
    }

    @ViewBuilder private func seerrSearchCarousel(margin: CGFloat, pageWidth: CGFloat? = nil) -> some View {
        if mode == .search,
           let seerr,
           let api = seerr.api,
           let user = seerr.connection?.user,
           !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           (!seerrResults.isEmpty || seerrSearching) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    Image(systemName: "sparkle.magnifyingglass")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.reelBlue)
                    Text("Discover & Request on Seerr")
                        .font(.title3.weight(.bold))
                        .tracking(-0.3)
                        .foregroundStyle(Color.reelText)
                    Spacer()
                    if seerrSearching {
                        ProgressView().controlSize(.small)
                    }
                }
                .padding(.horizontal, margin)

                if !seerrResults.isEmpty {
                    ScrollView(.horizontal) {
                        LazyHStack(alignment: .top, spacing: 14) {
                            ForEach(seerrResults, id: \.listingID) { title in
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
                                        width: 132
                                    )
                                }
                                .buttonStyle(ReelCardButtonStyle())
                                .accessibilityIdentifier("searchSeerr-\(title.listingID)")
                            }
                        }
                        .scrollTargetLayout()
                    }
                    .contentMargins(.horizontal, margin, for: .scrollContent)
                    .scrollTargetBehavior(.viewAligned)
                    .scrollIndicators(.hidden)
                    .clipped()
                }
            }
            .frame(width: pageWidth, alignment: .leading)
            .clipped()
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("librarySeerrCarousel")
        }
    }

    @ViewBuilder private func libraryCard(_ item: MediaItem, width: CGFloat, selected: Bool = false) -> some View {
        if dynamicTypeSize.isAccessibilitySize || viewStyle == .list {
            // At accessibility sizes the poster sits above the text, so a title has the full width
            // and does not break mid-word.
            (dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(alignment: .top, spacing: 16))) {
                Artwork(item: item, width: 300).frame(width: 88, height: 132)
                    .overlay(alignment: .topLeading) {
                        if item.UserData?.Played == true {
                            Image(systemName: "checkmark.circle.fill").font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(Color.reelBlue, Color.reelBackground.opacity(0.82)).padding(5)
                        }
                    }
                    .overlay(alignment: .topTrailing) {
                        if item.isFavorite {
                            Image(systemName: "heart.fill").font(.system(size: 11)).padding(6)
                                .background(.black.opacity(0.65), in: Circle()).padding(5).foregroundStyle(Color.reelBlue)
                        }
                    }
                    .overlay(alignment: .bottom) {
                        if item.progress > 0, item.UserData?.Played != true { WatchProgressBar(value: item.progress).padding(6) }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: ReelRadius.artwork))
                    .overlay(RoundedRectangle(cornerRadius: ReelRadius.artwork).strokeBorder(selected ? Color.reelBlue : Color.reelHairline, lineWidth: selected ? 2 : 1))
                    .shadow(color: .black.opacity(0.28), radius: 8, y: 4)
                VStack(alignment: .leading, spacing: 6) {
                    Text(item.title).font(.body.weight(.semibold)).foregroundStyle(Color.reelText)
                        .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("libraryRowTitle-\(item.id)")
                    Text(item.subtitle).font(.subheadline).foregroundStyle(Color.reelMuted)
                        .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("libraryRowSubtitle-\(item.id)")
                    if let score = item.CommunityRating, score > 0 {
                        HStack(spacing: 4) {
                            Image(systemName: "star.fill").font(.caption2).foregroundStyle(Color.reelStar).accessibilityHidden(true)
                            Text(String(format: "%.1f", score)).font(.caption.weight(.medium)).foregroundStyle(Color.reelText)
                        }
                    }
                    UnwatchedCountBadge(item: item)
                    if let date = catalogueLabel(item) { Text(date).font(.caption).foregroundStyle(Color.reelMuted).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("libraryAddedDate-\(item.id)") }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(width: width, alignment: .leading).contentShape(Rectangle()).accessibilityElement(children: .combine)
        } else {
            VStack(alignment: .leading, spacing: 7) {
                PosterCard(item: item, width: width, selected: selected)
                UnwatchedCountBadge(item: item)
                if let date = catalogueLabel(item) { Text(date).font(.caption2).foregroundStyle(Color.reelMuted).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("libraryAddedDate-\(item.id)") }
            }.frame(width: width, alignment: .leading)
        }
    }
    private func catalogueLabel(_ item: MediaItem) -> String? {
        if request.effectiveSort == .latestEpisodeAdded, item.isSeries { return item.lastMediaAddedDateText }
        if request.effectiveSort == .recentlyAdded { return item.addedDateText }
        return nil
    }

    private struct ScopeIdentity: Hashable {
        let account: UUID; let library: String; let category: String; let parent: String?; let parentType: String?
    }
    private struct PreparationIdentity: Hashable { let scope: ScopeIdentity; let attempt: Int }
    private struct LoadIdentity: Hashable { let query: LibraryQuery; let account: UUID; let refresh: Int; let prepared: ScopeIdentity? }
    private struct ResetIntent { let account: BrowseAccountScope; let accountID: String; let revision: UUID }
    private enum OptionResult: Sendable { case libraries([MediaItem]), genres([MediaItem]), libraryError(String), genreError(String) }
    private enum ScrollAnchor: Hashable { case top }
    private var scopeIdentity: ScopeIdentity { ScopeIdentity(account: session.revision, library: selectedLibrary, category: filter, parent: parent?.id, parentType: parent?.Type) }
    private var loadIdentity: LoadIdentity { LoadIdentity(query: request, account: session.revision, refresh: session.libraryRevision, prepared: preparedContext) }
    private var preferenceScope: BrowseScope { BrowseScope(libraryID: selectedLibrary, category: filter, parentID: parent?.id, parentType: parent?.Type) }
    private var preferenceAccount: BrowseAccountScope? { session.account.flatMap { try? BrowseAccountScope(server: $0.server, userID: $0.userID) } }
    private var choices: BrowseChoices { BrowseChoices(sort: sort, direction: direction, genreID: genre, watchStatus: watchFilter, favoritesOnly: favoritesOnly, viewStyle: viewStyle) }

    private func apply(_ value: BrowseChoices) {
        sort = value.sort; direction = value.direction; genre = value.genreID
        watchFilter = value.watchStatus; favoritesOnly = value.favoritesOnly; viewStyle = value.viewStyle
    }
    private func updatePreferencesError(_ account: BrowseAccountScope) { preferencesError = BrowsePreferencesStore.shared.error(for: account) }
    private func persistChoices() {
        guard let account = preferenceAccount else { return }
        _ = BrowsePreferencesStore.shared.save(choices, for: preferenceScope, account: account)
        updatePreferencesError(account)
    }
    private func persistRoot() {
        guard mode == .library, parent == nil, !initialQueryIntent, let account = preferenceAccount else { return }
        _ = BrowsePreferencesStore.shared.saveRoot(BrowseRootLocation(libraryID: selectedLibrary, category: filter), account: account)
        updatePreferencesError(account)
    }
    private func chooseSort(_ value: LibrarySort) { usesInitialQueryIntent = false; sort = value; direction = value.defaultDirection; persistChoices() }
    private func chooseDirection() { usesInitialQueryIntent = false; direction = direction.opposite; persistChoices() }
    private func chooseGenre(_ value: String) { usesInitialQueryIntent = false; genre = value; persistChoices() }
    private func chooseWatch(_ value: String) { usesInitialQueryIntent = false; watchFilter = value; persistChoices() }
    private func chooseFavorites(_ value: Bool) { usesInitialQueryIntent = false; favoritesOnly = value; persistChoices() }
    private func chooseView(_ value: BrowseViewStyle) {
        viewStyle = value
        guard let account = preferenceAccount else { return }
        _ = BrowsePreferencesStore.shared.saveViewStyle(value, for: preferenceScope, account: account)
        updatePreferencesError(account)
    }
    private func chooseCategory(_ value: String) { preparedContext = nil; usesInitialQueryIntent = false; filter = value; persistRoot() }
    private func chooseLibrary(_ value: String) { preparedContext = nil; usesInitialQueryIntent = false; selectedLibrary = value; persistRoot() }
    private func clearFilters() {
        usesInitialQueryIntent = false; preparedContext = nil
        selectedLibrary = ""; genre = ""; watchFilter = "Any"; favoritesOnly = false
        // Persist the explicit clear in its FINAL scope, before that scope can query.
        persistChoices(); persistRoot(); optionsAttempt += 1
    }
    private func retryPreferences() {
        guard let account = preferenceAccount else { return }
        if BrowsePreferencesStore.shared.retry(account) { preparedContext = nil; restoreRootAfterRetry = true; optionsAttempt += 1 }
        updatePreferencesError(account)
    }
    private func confirmReset() {
        guard let account = session.account, let scope = preferenceAccount else { return }
        resetIntent = ResetIntent(account: scope, accountID: account.id, revision: session.revision)
    }
    private func resetPreferences(_ intent: ResetIntent) {
        guard session.account?.id == intent.accountID, session.revision == intent.revision else { return }
        if BrowsePreferencesStore.shared.reset(intent.account) {
            preparedContext = nil; completedLoad = nil; rootRestoredRevision = nil; optionsAttempt += 1
        }
        updatePreferencesError(intent.account)
    }

    private func prepareContext() async {
        guard let api = session.api, let account = preferenceAccount else { return }
        let revision = session.revision
        let document = BrowsePreferencesStore.shared.activate(account)
        updatePreferencesError(account)
        if preparedContext == scopeIdentity, rootRestoredRevision == revision, lastOptionsAttempt == optionsAttempt,
           !restoreRootAfterRetry, (request.isPlaylist || librariesReady && genresReady) {
            let latest = document.choices(for: preferenceScope)
            if usesInitialQueryIntent {
                viewStyle = latest.viewStyle
                return
            }
            if choices == latest { return }
            var sameQuery = latest
            sameQuery.viewStyle = viewStyle
            if sameQuery == choices {
                // A See all view-only edit updates the ordinary scope's view
                // without resetting its loaded page or saved query predicates.
                viewStyle = latest.viewStyle
                return
            }
            // An explicit edit from another route must validate restored IDs
            // before its changed query can start, just like initial restoration.
        }
        let retainingPage = preparedContext == scopeIdentity && completedLoad?.account == revision && !restoreRootAfterRetry
        cancelRefresh(); preparedContext = nil
        if !retainingPage { completedLoad = nil; page = LibraryPagination(); error = nil }
        lastOptionsAttempt = optionsAttempt
        if rootRestoredRevision != revision || restoreRootAfterRetry {
            if rootRestoredRevision != revision {
                // Prevent previous account library pills and split inspection from leaking across accounts.
                libraries = []
                inspectedItem = nil
                scrolledDown = false
                headerScrollOffset = 0
            }
            rootRestoredRevision = revision; restoreRootAfterRetry = false
            if mode == .library, parent == nil, !initialQueryIntent {
                let changed = selectedLibrary != document.root.libraryID || filter != document.root.category
                selectedLibrary = document.root.libraryID; filter = document.root.category
                if changed { return } // The new context owns its own restoration task.
            }
        }
        let target = scopeIdentity, scope = preferenceScope
        var saved = document.choices(for: scope)
        if usesInitialQueryIntent {
            if let pinnedShelf {
                saved = BrowseChoices(
                    sort: pinnedShelf.sort,
                    direction: pinnedShelf.direction,
                    genreID: pinnedShelf.genreID,
                    watchStatus: pinnedShelf.watchStatus,
                    favoritesOnly: pinnedShelf.favoritesOnly,
                    viewStyle: saved.viewStyle
                )
            } else {
                saved = BrowseChoices(sort: openingSort, direction: openingSort.defaultDirection, viewStyle: saved.viewStyle)
            }
        } else {
            // Category/sort validation needs no network; a nonempty genre is kept
            // until its COMPLETE option set has positively established membership.
            saved = saved.validated(for: scope, genreIDs: saved.genreID.isEmpty ? [] : [saved.genreID])
        }
        apply(saved)
        librariesReady = false; genresReady = false; genres = []
        if request.isPlaylist {
            preparedContext = target; optionsLoading = false; optionsError = nil; return
        }
        if selectedLibrary.isEmpty && genre.isEmpty { preparedContext = target }
        let generation = UUID(); optionsRequestID = generation; optionsLoading = true; optionsError = nil
        defer { if optionsRequestID == generation, scopeIdentity == target { optionsLoading = false } }
        let parameters = request.parameters(start: 0)
        var genreQuery = ["includeItemTypes": parameters["includeItemTypes"] ?? "Movie,Series,Episode"]
        if let parent = parameters["parentId"] { genreQuery["parentId"] = parent }
        let query = genreQuery
        await withTaskGroup(of: OptionResult.self) { group in
            group.addTask {
                do { return .libraries(try await BrowseOptionsReader.libraries { try await api.page($0, query: $1) }) }
                catch { return .libraryError(error.localizedDescription) }
            }
            group.addTask {
                do { return .genres(try await BrowseOptionsReader.genres(query: query) { try await api.page($0, query: $1) }) }
                catch { return .genreError(error.localizedDescription) }
            }
            var failures: [String] = []
            for await result in group {
                guard !Task.isCancelled, session.revision == revision, scopeIdentity == target, optionsRequestID == generation else { group.cancelAll(); return }
                switch result {
                case .libraries(let values):
                    libraries = values; librariesReady = true
                    if !selectedLibrary.isEmpty, !values.contains(where: { $0.id == selectedLibrary }) {
                        selectedLibrary = ""; preparedContext = nil; persistRoot(); group.cancelAll(); return
                    }
                case .genres(let values):
                    genres = values; genresReady = true
                    if !genre.isEmpty, !values.contains(where: { $0.id == genre }) { genre = ""; persistChoices() }
                // Both reads usually fail for the same reason; say it once.
                case .libraryError(let value), .genreError(let value): if !failures.contains(value) { failures.append(value) }
                }
                optionsError = failures.isEmpty ? nil : failures.joined(separator: " ")
                if (selectedLibrary.isEmpty || librariesReady) && (genre.isEmpty || genresReady) { preparedContext = target }
            }
        }
    }

    private func loadParent() async {
        guard let parent, let api = session.api else { return }
        let revision = session.revision, generation = UUID(); parentReadGeneration = generation; parentError = nil
        do {
            let value = try await api.item(parent.id)
            try Task.checkCancellation()
            guard session.revision == revision, parentReadGeneration == generation else { return }
            guard value.id == parent.id else { throw ReelError.invalidResponse }
            parentDetail = value
        } catch is CancellationError { }
        catch { if session.revision == revision, parentReadGeneration == generation { parentError = error.localizedDescription } }
    }

    private func cancelRefresh() {
        refreshTask?.cancel()
        refreshTask = nil
        refreshTaskID = nil
    }

    private func refresh() async {
        refreshTask?.cancel()
        let identity = UUID()
        let task = Task { @MainActor in
            guard !Task.isCancelled else { return }
            await load(reset: true, preservingPage: true)
            await loadParent()
        }
        refreshTaskID = identity
        refreshTask = task
        await task.value
        guard refreshTaskID == identity else { return }
        refreshTask = nil
        refreshTaskID = nil
    }

    private func load(reset: Bool, preservingPage: Bool = false) async {
        guard let api = session.api, preparedContext == scopeIdentity else { return }
        guard reset || !loading else { return }
        let requested = request, identity = loadIdentity
        let account = session.revision
        let generation = UUID(); requestID = generation
        if reset && !preservingPage { page = LibraryPagination(); scrolledDown = false; headerScrollOffset = 0 }
        guard requested.canLoad else { loading = false; error = nil; refreshFailed = false; completedLoad = nil; return }
        loading = true; error = nil; refreshFailed = false
        defer { if requestID == generation { loading = false } }
        do {
            let result = try await api.page(requested.path, query: requested.parameters(start: reset ? 0 : page.nextIndex))
            try Task.checkCancellation()
            guard requestID == generation, request == requested, session.revision == account else { return }
            if reset {
                var replacement = LibraryPagination()
                replacement.append(result, playlist: requested.isPlaylist)
                page = replacement
                if splitPreviewEnabled && splitAvailable {
                    if let current = inspectedItem, !replacement.items.contains(where: { $0.id == current.id }) {
                        inspectedItem = replacement.items.first { !$0.isContainer }
                    } else if inspectedItem == nil {
                        inspectedItem = replacement.items.first { !$0.isContainer }
                    }
                }
            } else {
                page.append(result, playlist: requested.isPlaylist)
            }
            completedLoad = identity
        } catch is CancellationError { }
        catch {
            if !Task.isCancelled, requestID == generation, request == requested, session.revision == account {
                self.error = error.localizedDescription
                refreshFailed = preservingPage && !items.isEmpty
            }
        }
    }

    private func togglePinCurrentView() {
        guard let accountID = session.account?.id else { return }
        let candidate = currentPinCandidate
        if homePreferences.isPinned(signature: candidate.signature, for: accountID) {
            ReelHaptics.light()
            homePreferences.unpin(signature: candidate.signature, for: accountID)
        } else {
            ReelHaptics.success()
            homePreferences.pin(candidate, for: accountID)
        }
    }

    private func pickSurprise() async {
        guard !pickingSurprise else { return }
        let playableLocal = items.filter { !$0.isContainer }
        func open(_ chosen: MediaItem) {
            lastSurpriseID = chosen.id
            ReelHaptics.success()
            if splitAvailable && splitPreviewEnabled {
                inspectedItem = chosen
            } else {
                surpriseItem = chosen
            }
        }
        if !page.hasMore || request.isPlaylist {
            let candidates = playableLocal.count > 1 ? playableLocal.filter { $0.id != lastSurpriseID } : playableLocal
            if let chosen = candidates.randomElement() ?? playableLocal.randomElement() {
                open(chosen)
            }
            return
        }
        guard let api = session.api else { return }
        pickingSurprise = true
        defer { pickingSurprise = false }
        var params = request.parameters(start: 0, limit: 5)
        params["sortBy"] = "Random"
        params.removeValue(forKey: "sortOrder")
        do {
            let result = try await api.page(request.path, query: params)
            let remotePlayable = result.Items.filter { !$0.isContainer }
            let pool = remotePlayable.isEmpty ? playableLocal : remotePlayable
            let fresh = pool.count > 1 ? pool.filter { $0.id != lastSurpriseID } : pool
            if let chosen = fresh.randomElement() ?? pool.randomElement() {
                open(chosen)
            }
        } catch {
            let fresh = playableLocal.count > 1 ? playableLocal.filter { $0.id != lastSurpriseID } : playableLocal
            if let chosen = fresh.randomElement() ?? playableLocal.randomElement() {
                open(chosen)
            }
        }
    }
}

/// Tactile A to Z quick-jump index rail along the trailing edge of Library when sorted by Title.
private struct AlphabetIndexRail: View {
    let direction: LibrarySortDirection
    let anchors: [String: String]
    @Binding var activeLetter: String?
    let onSelect: (String, String) -> Void
    let onRelease: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var letters: [String] { AlphabetIndex.orderedLetters(direction: direction) }

    var body: some View {
        HStack(spacing: 12) {
            if let activeLetter {
                Text(activeLetter)
                    .font(.system(size: 26, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.reelBlue)
                    .frame(width: 54, height: 54)
                    .background(.ultraThinMaterial, in: Circle())
                    .overlay(Circle().strokeBorder(Color.reelBlue.opacity(0.45), lineWidth: 1))
                    .shadow(color: .black.opacity(0.45), radius: 14, y: 6)
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            GeometryReader { geometry in
                VStack(spacing: 0) {
                    ForEach(letters, id: \.self) { letter in
                        let available = anchors[letter] != nil
                        let active = activeLetter == letter
                        Text(letter)
                            .font(.system(size: 10, weight: active ? .heavy : (available ? .semibold : .regular), design: .rounded))
                            .foregroundStyle(active ? Color.reelBlue : (available ? Color.reelText.opacity(0.84) : Color.reelTertiary.opacity(0.42)))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .padding(.vertical, 5)
                .padding(.horizontal, 2)
                .background(.ultraThinMaterial.opacity(0.84), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.reelHairline, lineWidth: 1))
                .frame(width: 18)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let count = letters.count
                            guard count > 0, geometry.size.height > 0 else { return }
                            let fraction = min(1, max(0, value.location.y / geometry.size.height))
                            let index = min(count - 1, Int(fraction * CGFloat(count)))
                            let letter = letters[index]
                            guard let match = AlphabetIndex.nearestAnchor(for: letter, in: anchors, direction: direction) else { return }
                            if activeLetter != match.letter {
                                ReelHaptics.selection()
                                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.12)) {
                                    activeLetter = match.letter
                                }
                                onSelect(match.letter, match.listingID)
                            }
                        }
                        .onEnded { _ in
                            onRelease()
                        }
                )
            }
            .frame(width: 24, height: min(350, CGFloat(letters.count) * 12.5 + 10))
            .accessibilityIdentifier("libraryAlphabetIndex")
            .accessibilityLabel("Alphabetical index")
            .accessibilityHint("Drag up or down to jump to titles by letter.")
        }
    }
}

private struct LibrarySearch: ViewModifier {
    @Binding var query: String
    let enabled: Bool
    let alwaysVisible: Bool
    @ViewBuilder func body(content: Content) -> some View {
        if enabled {
            if alwaysVisible {
                content.searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Movies, series and episodes")
                    .searchPresentationToolbarBehavior(.avoidHidingContent)
            } else {
                content.searchable(text: $query, prompt: "Movies, series and episodes")
            }
        } else { content }
    }
}
