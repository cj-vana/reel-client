import SwiftUI

struct DetailView: View {
    let item: MediaItem
    var embeddedInSplitView = false
    @Environment(Session.self) private var session
    @Environment(PlaybackController.self) private var playback
    @Environment(Downloads.self) private var downloads
    @Environment(SeerrStore.self) private var seerr: SeerrStore?
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.foldCrease) private var foldCrease
    @Environment(\.screenInsets) private var screenInsets
    /// The screen is laid out as two pages around a foldable's crease.
    @State private var onSpread = false
    @ScaledMetric(relativeTo: .largeTitle) private var titleSize = 32
    @ScaledMetric(relativeTo: .largeTitle) private var wideTitleSize = 42
    @ScaledMetric(relativeTo: .subheadline) private var castCellWidth: CGFloat = 100
    @State private var showingRemote = false
    @State private var detail: MediaItem?
    @State private var seasons: [MediaItem] = []
    @State private var episodes: [MediaItem] = []
    @State private var season = ""
    @State private var error: String?
    @State private var episodeError: String?
    @State private var loading = true
    @State private var loadingEpisodes = false
    @State private var loadedSeason = ""
    @State private var savingFavorite = false
    @State private var pickingRandomEpisode = false
    @State private var actionNotice: String?
    @State private var noticeTask: Task<Void, Never>?
    @State private var anchorRestoreTask: Task<Void, Never>?
    @State private var audio: Int?
    @State private var subtitle: Int?
    @State private var related: [MediaItem] = []
    @State private var seerrDetail: SeerrTitle?
    @State private var seerrRatings: SeerrCombinedRatings?
    @State private var seerrCollection: SeerrCollectionDetail?
    @State private var localTrailers: [MediaItem] = []
    @State private var activeTrailerURL: URL?
    @State private var reportingSeerrIssue = false
    @State private var sourceID: String?
    @State private var pull: CGFloat = 0
    @State private var condensed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var overviewExpanded = false
    @State private var overviewFullHeight: CGFloat = 0
    @State private var overviewShownHeight: CGFloat = 0
    private var selectedSource: MediaSource? { current.MediaSources?.first { $0.Id == sourceID } ?? current.MediaSources?.first }
    @State private var readGeneration = UUID()
    @State private var episodeReadGeneration = UUID()
    /// The reader's place, kept across a layout change: opening or closing a foldable swaps the
    /// header and turns the episode list into a grid, so the old scroll offset points somewhere
    /// else. Visibility is recorded per layout, and when scrolling stops the first visible
    /// section or episode becomes the place to return to.
    @State private var visibleAnchors: Set<ReadingAnchor> = []
    @State private var readingAnchor: String?
    private struct ReadingAnchor: Hashable { let regular: Bool; let id: String }
    private var current: MediaItem { detail ?? item }
    private var featuredEpisode: MediaItem? {
        guard !loadingEpisodes, episodeError == nil, loadedSeason == season else { return nil }
        return episodes.first { $0.resumeTicks > 0 && $0.UserData?.Played != true }
            ?? episodes.first { $0.UserData?.Played != true }
            ?? episodes.first
    }

    var body: some View {
        Group {
            if embeddedInSplitView {
                GeometryReader { geometry in
                    singleLayout(geometry)
                }
                .reelCanvas()
            } else {
                GeometryReader { geometry in
                    let spread = FoldSpread(crease: foldCrease, in: geometry.frame(in: .global))
                    Group {
                        if let spread { spreadLayout(geometry, spread: spread) } else { singleLayout(geometry) }
                    }
                    .onChange(of: spread != nil, initial: true) { _, value in onSpread = value }
                }
                .reelCanvas()
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    // The bar spans both pages of a spread, so its centered title would sit on the crease.
                    ToolbarItem(placement: .principal) {
                        Text(current.Name).font(.headline).lineLimit(1).opacity(condensed && !onSpread ? 1 : 0)
                            .accessibilityHidden(!condensed || onSpread)
                    }
                }
                .toolbarBackground(Color.reelBackground, for: .navigationBar)
                .toolbarBackgroundVisibility(condensed ? .visible : .hidden, for: .navigationBar)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: condensed)
            }
        }
        .sheet(isPresented: $showingRemote) { NavigationStack { RemoteSessionsView(selectedItem: current) }.clearOfCrease() }
        .sheet(isPresented: Binding(get: { activeTrailerURL != nil }, set: { if !$0 { activeTrailerURL = nil } })) {
            if let url = activeTrailerURL {
                SeerrTrailerSheet(url: url).ignoresSafeArea().clearOfCrease()
            }
        }
        .sheet(isPresented: $reportingSeerrIssue) {
            if let seerrAPI = seerr?.api, let kind = current.seerrKind, let mediaID = seerrDetail?.mediaInfo?.id {
                SeerrReportIssueSheet(
                    titleName: current.Type == "Episode" ? (current.SeriesName ?? current.Name) : current.Name,
                    kind: kind,
                    api: seerrAPI,
                    mediaID: mediaID,
                    tmdbID: current.tmdbID,
                    problemSeason: current.Type == "Episode" ? (current.ParentIndexNumber ?? 0) : 0,
                    problemEpisode: current.Type == "Episode" ? (current.IndexNumber ?? 0) : 0
                ) {
                    showActionNotice("Issue sent to Seerr.")
                }
                .clearOfCrease()
            }
        }
        .onChange(of: sourceID) { _, _ in audio = nil; subtitle = nil }
        .onChange(of: season) { _, _ in
            // Discard episode reading anchors belonging to the previous season.
            let staticAnchors: Set<String> = ["header", "episodes", "cast", "related"]
            visibleAnchors = visibleAnchors.filter { staticAnchors.contains($0.id) }
            if let anchor = readingAnchor, !staticAnchors.contains(anchor) {
                readingAnchor = "episodes"
            }
        }
        .onDisappear {
            anchorRestoreTask?.cancel()
            noticeTask?.cancel()
        }
        .task(id: session.libraryRevision) { await load() }
        .task(id: EpisodeLoadIdentity(season: season, revision: session.libraryRevision)) { if !season.isEmpty { await loadEpisodes() } }
        .task(id: seerrEnrichmentIdentity) { await loadSeerrEnrichment() }
        .onChange(of: playback.activeItem == nil) { _, closed in
            if closed {
                Task {
                    await playback.flushReports()
                    await load()
                    if current.isSeries, !season.isEmpty { await loadEpisodes() }
                }
            }
        }
    }

    // MARK: Layouts

    /// iPhone, iPad, and a foldable without a usable crease: one scrolling column.
    private func singleLayout(_ geometry: GeometryProxy) -> some View {
        let regular = !embeddedInSplitView && AdaptiveLayout.detailsSideBySide(horizontalSizeClass, accessibility: dynamicTypeSize.isAccessibilitySize, width: geometry.size.width)
        let margin = embeddedInSplitView ? 20 : AdaptiveLayout.margin(regular: regular, width: geometry.size.width)
        // The page spans the screen's side insets, such as the strip beside a foldable's screen, so
        // the backdrop and rows reach the edge; words keep clear of the strip.
        let lead = embeddedInSplitView ? 0 : max(geometry.safeAreaInsets.leading, screenInsets.leading)
        let trail = embeddedInSplitView ? 0 : max(geometry.safeAreaInsets.trailing, screenInsets.trailing)
        let full = embeddedInSplitView ? geometry.size.width : (geometry.size.width + geometry.safeAreaInsets.leading + geometry.safeAreaInsets.trailing)
        return ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: regular ? 40 : 32) {
                    Group {
                        if regular { regularHeader(geometry, margin: margin, lead: lead, trail: trail, full: full) }
                        else { compactHeader(geometry, margin: margin, lead: lead, trail: trail, full: full) }
                    }.readingAnchor("header") { noteAnchor("header", visible: $0, regular: regular) }
                    if current.isSeries {
                        missingSeasonsBanner.padding(.leading, margin + lead).padding(.trailing, margin + trail)
                        episodeSection(regular: regular).padding(.leading, margin + lead).padding(.trailing, margin + trail)
                    }
                    castSection(margin: margin, regular: regular, lead: lead, trail: trail)
                    collectionSection(margin: margin, regular: regular, lead: lead, trail: trail)
                    relatedSection(margin: margin, regular: regular, lead: lead, trail: trail)
                    errorSection(margin: margin, lead: lead, trail: trail)
                }.frame(width: full, alignment: .leading).padding(.bottom, 40)
            }
            .ignoresSafeArea(edges: embeddedInSplitView ? [] : [.top, .horizontal])
            // The backdrop runs under the bar; the bar's own edge appears once the title condenses.
            .scrollEdgeEffectHidden(!condensed && !embeddedInSplitView, for: .top)
            .onScrollGeometryChange(for: CGFloat.self) { max(0, -($0.contentOffset.y + $0.contentInsets.top)) } action: { _, value in pull = value }
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > (regular ? geometry.size.height * 0.22 : geometry.size.width * 0.62) } action: { _, value in condensed = value }
            .onScrollPhaseChange { _, phase in
                if phase == .idle { readingAnchor = anchorOrder.first { visibleAnchors.contains(ReadingAnchor(regular: regular, id: $0)) } }
            }
            .onChange(of: regular) { _, _ in returnToReadingAnchor(reader) }
            .accessibilityIdentifier(embeddedInSplitView ? "detailSplitScroll" : "detailScroll").refreshable { await load() }
        }
    }

    /// An open foldable held like a book: two pages split at the crease, each kept 16 points clear
    /// of it. The left page holds the title, actions, metadata, overview, ratings, and any Missing
    /// Seasons or Collection cards; the right page holds Seasons and Episodes, Cast and Crew,
    /// More like this, and Info. Only the backdrop crosses.
    private func spreadLayout(_ geometry: GeometryProxy, spread: FoldSpread) -> some View {
        let top = geometry.safeAreaInsets.top
        let margin = AdaptiveLayout.margin(regular: true, width: spread.leadingWidth)
        let leadExtra = max(0, screenInsets.leading - geometry.safeAreaInsets.leading)
        let trail = max(geometry.safeAreaInsets.trailing, screenInsets.trailing)
        let leftWidth = max(0, spread.leadingWidth - FoldSpread.gutter)
        let innerPadding = max(12, margin - FoldSpread.gutter)
        let backdropWidth = geometry.size.width + geometry.safeAreaInsets.trailing
        let backdropHeight = top + geometry.size.height * 0.62
        let stretch = reduceMotion ? 0 : min(240, max(0, pull))
        return ZStack(alignment: .topLeading) {
            spreadBackdrop(page: spread.trailingStart / max(1, backdropWidth))
                .frame(width: backdropWidth, height: backdropHeight + stretch)
                .clipped()
                .offset(y: -stretch)
                .ignoresSafeArea(edges: [.top, .trailing])
                .allowsHitTesting(false)
            HStack(alignment: .top, spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        information(regular: false, titleSize: titleSize, notes: true)
                            .padding(.leading, margin + leadExtra)
                            .padding(.trailing, innerPadding)
                        if current.isSeries {
                            missingSeasonsBanner
                                .padding(.leading, margin + leadExtra)
                                .padding(.trailing, innerPadding)
                        } else {
                            collectionSection(margin: margin, regular: false, lead: leadExtra, trailingMargin: innerPadding)
                        }
                    }
                    .padding(.top, top + max(100, geometry.size.height * 0.24))
                    .padding(.bottom, 32)
                    .frame(width: leftWidth, alignment: .leading)
                    // A short page settles at the foot of the artwork instead of leaving an empty
                    // band under the actions.
                    .frame(minHeight: top + geometry.size.height, alignment: .bottomLeading)
                }
                .frame(width: leftWidth)
                .clipped()
                .scrollEdgeEffectHidden(!condensed, for: .top)
                .onScrollGeometryChange(for: CGFloat.self) { max(0, -($0.contentOffset.y + $0.contentInsets.top)) } action: { _, value in pull = value }
                .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > geometry.size.height * 0.24 } action: { _, value in condensed = value }
                .accessibilityIdentifier("detailScroll").refreshable { await load() }
                Color.clear.frame(width: spread.crease.width + 2 * FoldSpread.gutter)
                // The right page starts 16 points past the crease and runs under the outer strip;
                // its words stop short of the strip and its rows clip clear of the crease.
                ScrollView {
                    VStack(alignment: .leading, spacing: 32) {
                        if current.isSeries {
                            episodeSection(regular: false)
                                .padding(.leading, innerPadding)
                                .padding(.trailing, margin + trail)
                        }
                        castSection(margin: innerPadding, regular: false, trailingMargin: margin + trail)
                        relatedSection(margin: innerPadding, regular: false, trailingMargin: margin + trail)
                        spreadInfoSection
                            .padding(.leading, innerPadding)
                            .padding(.trailing, margin + trail)
                        errorSection(margin: innerPadding, trailingMargin: margin + trail)
                    }
                    .padding(.top, top + 20).padding(.bottom, 40)
                }
                .frame(maxWidth: .infinity)
                .clipped()
                .scrollEdgeEffectHidden(true, for: .top)
                .accessibilityIdentifier("detailPage")
            }
            .ignoresSafeArea(edges: [.top, .trailing])
        }
    }

    @ViewBuilder private var spreadInfoSection: some View {
        let rows = spreadInfoRows
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                Text("Information").font(.title3.weight(.bold)).tracking(-0.3)
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                        if index > 0 {
                            Divider().overlay(Color.reelHairline)
                        }
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(row.label)
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(Color.reelMuted)
                                .frame(minWidth: 84, alignment: .leading)
                            Text(row.value)
                                .font(.subheadline)
                                .foregroundStyle(Color.reelText)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                    }
                }
                .padding(14)
                .background(Color.reelSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.reelHairline, lineWidth: 1))
            }
            .accessibilityIdentifier("detailSpreadInfo")
        }
    }

    private var spreadInfoRows: [(label: String, value: String)] {
        var rows: [(label: String, value: String)] = []
        let genres = (current.Genres ?? []).filter { !$0.isEmpty }
        if !genres.isEmpty {
            rows.append(("Genres", genres.joined(separator: ", ")))
        }
        if let year = current.ProductionYear {
            rows.append(("Released", String(year)))
        }
        if let rating = current.OfficialRating, !rating.isEmpty {
            rows.append(("Rated", rating))
        }
        if !current.isSeries, let duration = current.duration {
            rows.append(("Runtime", duration))
        }
        if !current.isSeries, let source = selectedSource {
            let streams = source.MediaStreams ?? []
            let video = streams.first { $0.Type == "Video" }
            let audioStreams = streams.filter { $0.Type == "Audio" }
            let subtitleStreams = streams.filter { $0.Type == "Subtitle" }
            var videoParts: [String] = []
            if let width = video?.Width, let height = video?.Height, width > 0, height > 0 {
                videoParts.append("\(width) × \(height)")
            }
            if let codec = video?.Codec, !codec.isEmpty {
                videoParts.append(codec.uppercased())
            }
            if let container = source.Container, !container.isEmpty {
                videoParts.append(container.uppercased())
            }
            if !videoParts.isEmpty {
                rows.append(("Video", videoParts.joined(separator: " · ")))
            }
            if !audioStreams.isEmpty {
                let names = audioStreams.prefix(3).compactMap { $0.DisplayTitle ?? $0.Language }
                let summary = names.isEmpty ? "\(audioStreams.count) tracks" : names.joined(separator: ", ")
                rows.append(("Audio", summary))
            }
            if !subtitleStreams.isEmpty {
                rows.append(("Subtitles", subtitleStreams.count == 1 ? "1 track" : "\(subtitleStreams.count) tracks"))
            }
        }
        return rows
    }

    /// The backdrop of a spread: clear on the left page, dimmed behind the right page's list, and
    /// faded into the canvas at its foot. `page` is where the right page starts, as a fraction.
    private func spreadBackdrop(page: CGFloat) -> some View {
        Artwork(item: current, backdrop: true, width: 2000)
            .overlay {
                LinearGradient(stops: [.init(color: Color.reelBackground.opacity(0.5), location: 0), .init(color: .clear, location: 0.24)],
                               startPoint: .top, endPoint: .bottom)
            }
            .overlay {
                LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .clear, location: max(0, page - 0.12)),
                                       .init(color: Color.reelBackground.opacity(0.86), location: min(1, page + 0.06)),
                                       .init(color: Color.reelBackground.opacity(0.9), location: 1)],
                               startPoint: .leading, endPoint: .trailing)
            }
            .overlay {
                LinearGradient(stops: [.init(color: .clear, location: 0.3), .init(color: Color.reelBackground.opacity(0.72), location: 0.62),
                                       .init(color: Color.reelBackground, location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
            .clipped()
    }

    @ViewBuilder private func errorSection(margin: CGFloat, lead: CGFloat = 0, trail: CGFloat = 0, trailingMargin: CGFloat? = nil) -> some View {
        if let error {
            VStack(alignment: .leading, spacing: 12) {
                Label(error, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Color.reelMuted)
                Button("Retry details") { Task { await load() } }.buttonStyle(QuietButton())
            }.padding(.leading, margin + lead).padding(.trailing, trailingMargin ?? (margin + trail))
        }
    }

    // MARK: Reading place

    /// Sections and episodes in reading order; the first one on screen is the reader's place.
    private var anchorOrder: [String] {
        ["header"] + (current.isSeries ? ["episodes"] + episodes.map(\.id) : []) + ["cast", "related"]
    }

    private func noteAnchor(_ id: String, visible: Bool, regular: Bool) {
        let anchor = ReadingAnchor(regular: regular, id: id)
        if visible { visibleAnchors.insert(anchor) } else { visibleAnchors.remove(anchor) }
    }

    /// Scrolls the new layout to where the reader was in the old one, once it has laid out.
    private func returnToReadingAnchor(_ reader: ScrollViewProxy) {
        anchorRestoreTask?.cancel()
        guard let anchor = readingAnchor, anchor != "header", anchorOrder.contains(anchor) else { return }
        anchorRestoreTask = Task { @MainActor in
            do { try await Task.sleep(for: .milliseconds(80)) } catch { return }
            guard !Task.isCancelled, readingAnchor == anchor, anchorOrder.contains(anchor) else { return }
            // A little below the top, clear of the navigation bar.
            reader.scrollTo(anchor, anchor: UnitPoint(x: 0.5, y: 0.12))
        }
    }

    // MARK: Headers

    /// iPhone: a backdrop that stretches when pulled down, with the title over its lower edge.
    private func compactHeader(_ geometry: GeometryProxy, margin: CGFloat, lead: CGFloat, trail: CGFloat, full: CGFloat) -> some View {
        let top = embeddedInSplitView ? 0 : geometry.safeAreaInsets.top
        let visual = embeddedInSplitView
            ? min(220, max(160, geometry.size.width * 0.52))
            : min(geometry.size.width * 0.66, max(200, geometry.size.height * 0.5))
        let headerHeight = top + visual
        let stretch = reduceMotion ? 0 : min(240, max(0, pull))
        return VStack(alignment: .leading, spacing: 0) {
            Color.clear
                .frame(width: full, height: headerHeight)
                .overlay(alignment: .top) {
                    Artwork(item: current, backdrop: true, width: 1400)
                        .frame(width: full, height: headerHeight + stretch)
                        .overlay {
                            LinearGradient(stops: [.init(color: .black.opacity(0.45), location: 0), .init(color: .clear, location: 0.3),
                                                   .init(color: Color.reelBackground.opacity(0.55), location: 0.65), .init(color: Color.reelBackground, location: 1)],
                                           startPoint: .top, endPoint: .bottom)
                        }
                        .clipped()
                        .offset(y: -stretch)
                        .allowsHitTesting(false)
                }
                .overlay(alignment: .topTrailing) {
                    if embeddedInSplitView {
                        NavigationLink { DetailView(item: current) } label: {
                            Label("Full page", systemImage: "arrow.up.left.and.arrow.down.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color.reelText)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(.ultraThinMaterial, in: Capsule())
                                .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 1))
                        }
                        .buttonStyle(ReelCardButtonStyle(scale: 0.96))
                        .padding(14)
                        .accessibilityIdentifier("splitOpenFullDetails")
                    }
                }
            information(regular: false, titleSize: embeddedInSplitView ? 28 : titleSize)
                .padding(.leading, margin + lead).padding(.trailing, margin + trail).padding(.top, embeddedInSplitView ? -48 : -72)
        }
    }

    /// iPad and an open foldable: poster and information side by side over a full-bleed backdrop.
    /// Between about 570 and 760 points the poster, gap and title shrink so the
    /// information column keeps room for Play and its action tiles.
    private func regularHeader(_ geometry: GeometryProxy, margin: CGFloat, lead: CGFloat, trail: CGFloat, full: CGFloat) -> some View {
        let roomy = geometry.size.width >= AdaptiveLayout.roomyWidth
        let posterWidth = min(260, max(AdaptiveLayout.Details.posterMinimum, geometry.size.width * 0.24))
        let stretch = reduceMotion ? 0 : min(240, max(0, pull))
        return HStack(alignment: .top, spacing: roomy ? 36 : AdaptiveLayout.Details.spacing) {
            Artwork(item: current, width: 600)
                .frame(width: posterWidth, height: posterWidth * 1.5)
                .clipShape(RoundedRectangle(cornerRadius: ReelRadius.artwork))
                .overlay(RoundedRectangle(cornerRadius: ReelRadius.artwork).strokeBorder(Color.reelHairlineStrong, lineWidth: 1))
                .shadow(color: .black.opacity(0.45), radius: 24, y: 12)
                .accessibilityHidden(true)
            information(regular: true, titleSize: roomy ? wideTitleSize : titleSize).frame(maxWidth: 680, alignment: .leading)
        }
        .padding(.leading, margin + lead).padding(.trailing, margin + trail)
        .padding(.top, geometry.safeAreaInsets.top + (geometry.size.height < 700 ? max(36, geometry.size.height * 0.11) : max(48, geometry.size.height * 0.16)))
        .padding(.bottom, 8)
        .frame(width: full, alignment: .leading)
        .background {
            // Text sits over most of this image, so it is dimmed throughout,
            // darker on the reading side and fading into the canvas below.
            GeometryReader { background in
                Artwork(item: current, backdrop: true, width: 2000)
                    .frame(width: background.size.width, height: background.size.height + stretch)
                    .overlay {
                        LinearGradient(stops: [.init(color: Color.reelBackground.opacity(0.88), location: 0), .init(color: Color.reelBackground.opacity(0.68), location: 0.6),
                                               .init(color: Color.reelBackground.opacity(0.42), location: 1)],
                                       startPoint: .leading, endPoint: .trailing)
                    }
                    .overlay {
                        LinearGradient(stops: [.init(color: .black.opacity(0.3), location: 0), .init(color: .clear, location: 0.22),
                                               .init(color: .clear, location: 0.55), .init(color: Color.reelBackground, location: 1)],
                                       startPoint: .top, endPoint: .bottom)
                    }
                    .clipped()
                    .offset(y: -stretch)
            }
            .allowsHitTesting(false)
        }
    }

    /// `notes` adds the overview and the playback options; a movie's spread shows them on its right page.
    private func information(regular: Bool, titleSize: CGFloat, notes: Bool = true) -> some View {
        VStack(alignment: .leading, spacing: regular ? 20 : 18) {
            VStack(alignment: .leading, spacing: 10) {
                if current.Type == "Episode" {
                    Text([current.SeriesName, current.episodeNumberText.isEmpty ? nil : current.episodeNumberText].compactMap { $0 }.joined(separator: "  "))
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Color.reelMuted)
                } else if let genre = current.Genres?.first(where: { !$0.isEmpty }) {
                    Eyebrow(text: genre).accessibilityIdentifier("detailGenre")
                }
                Text(current.Name).font(.system(size: titleSize, weight: .bold)).tracking(-0.9)
                    .foregroundStyle(Color.reelText)
                    .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("detailTitle")
                MetadataLine(item: current, source: current.isSeries ? nil : selectedSource)
                if let seerrRatings, seerrRatings.hasAnyRating {
                    SeerrRatingsStrip(tmdbRating: nil, ratings: seerrRatings)
                }
                UnwatchedCountBadge(item: current)
                if !current.isSeries, current.progress > 0, current.UserData?.Played != true {
                    HStack(spacing: 10) {
                        WatchProgressBar(value: current.progress).frame(maxWidth: 160)
                        if let remaining = current.remainingText { Text(remaining).font(.footnote.weight(.medium)).foregroundStyle(Color.reelMuted) }
                    }.padding(.top, 2)
                }
            }
            actions(regular: regular)
            if notes {
                overview
                optionChips
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Actions

    private func actions(regular: Bool) -> some View {
        WatchedStatusButton(item: current, style: .tile) { watched in
            if regular {
                // One row beside the poster; a narrower column (portrait, an open
                // foldable, split view) puts the tiles on a second row that shares
                // the column's width.
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 10) {
                        primaryAction.frame(minWidth: 200, maxWidth: 260)
                        secondaryActions(watched, tileWidth: 82)
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        primaryAction.frame(maxWidth: 360)
                        HStack(alignment: .top, spacing: 8) { secondaryActions(watched, tileWidth: nil) }
                            .frame(maxWidth: 460, alignment: .leading)
                    }
                }
            } else if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 10) {
                    primaryAction
                    secondaryActions(watched, tileWidth: nil)
                }
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    primaryAction
                    HStack(alignment: .top, spacing: 8) { secondaryActions(watched, tileWidth: nil) }
                }
            }
            if !current.isSeries, let account = session.account, let message = downloads.errors[Downloads.key(account: account, item: current)] {
                Label(message, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Color.reelMuted)
            }
            if let actionNotice {
                Label(actionNotice, systemImage: "info.circle")
                    .font(.footnote)
                    .foregroundStyle(Color.reelBlue)
                    .accessibilityIdentifier("detailActionNotice")
            }
        }
    }

    @ViewBuilder private var primaryAction: some View {
        if current.isSeries {
            Button {
                if let episode = featuredEpisode { ReelHaptics.light(); playback.present(episode) }
            } label: {
                PlayLabel(title: seriesPlayLabel, timeLeft: featuredEpisode?.remainingText).frame(maxWidth: .infinity)
            }.buttonStyle(PrimaryButton()).disabled(featuredEpisode == nil)
                .accessibilityIdentifier("seriesPlay")
                .accessibilityHint(featuredEpisode?.Name ?? "Choose a season with available episodes.")
        } else {
            Button { ReelHaptics.light(); playback.present(current, audio: audio, subtitle: subtitle, mediaSourceID: sourceID) } label: {
                PlayLabel(title: current.resumeTicks > 0 ? "Resume" : "Play", timeLeft: current.remainingText).frame(maxWidth: .infinity)
            }.buttonStyle(PrimaryButton()).accessibilityIdentifier("detailPlay")
                .accessibilityHint(current.remainingText ?? "")
        }
    }

    @ViewBuilder private func secondaryActions(_ watched: WatchedStatusMenu, tileWidth: CGFloat?) -> some View {
        if !current.isSeries, current.resumeTicks > 0 {
            Button {
                ReelHaptics.light()
                var beginning = current; beginning.UserData?.PlaybackPositionTicks = 0
                playback.present(beginning, audio: audio, subtitle: subtitle, fromBeginning: true, mediaSourceID: sourceID)
            } label: { ActionTile(title: "Restart", systemImage: "arrow.counterclockwise") }
                .buttonStyle(ReelCardButtonStyle(scale: 0.95)).frame(width: tileWidth).accessibilityIdentifier("detailStartOver")
                .accessibilityLabel("Restart from the beginning")
        }
        Button { Task { await toggleFavorite() } } label: {
            ActionTile(title: "Favorite", systemImage: current.isFavorite ? "heart.fill" : "heart", highlighted: current.isFavorite)
        }.buttonStyle(ReelCardButtonStyle(scale: 0.95)).frame(width: tileWidth).disabled(savingFavorite || session.api?.isSimulatorPreview == true)
            .accessibilityLabel(current.isFavorite ? "Remove favorite" : "Add favorite").accessibilityIdentifier("favorite")
        watched.frame(width: tileWidth)
        downloadAction(tileWidth: tileWidth)
        if current.isSeries {
            seriesRandomAction(tileWidth: tileWidth)
            seriesDownloadNextAction(tileWidth: tileWidth)
            if canReportSeerrIssue {
                Menu {
                    Button {
                        reportingSeerrIssue = true
                    } label: {
                        Label("Report an issue to Seerr", systemImage: "exclamationmark.bubble")
                    }
                    .accessibilityIdentifier("detailReportSeerrIssue")
                } label: { ActionTile(title: "More", systemImage: "ellipsis") }
                    .frame(width: tileWidth).accessibilityIdentifier("detailMore").accessibilityLabel("More options")
            }
        } else {
            Menu {
                Button { showingRemote = true } label: {
                    Label("Play on another device", systemImage: "airplay.video")
                    Text("Or start a watch together session")
                }.accessibilityIdentifier("remotePlayback")
                if canReportSeerrIssue {
                    Button {
                        reportingSeerrIssue = true
                    } label: {
                        Label("Report an issue to Seerr", systemImage: "exclamationmark.bubble")
                    }
                    .accessibilityIdentifier("detailReportSeerrIssue")
                }
                if let api = session.api,
                   let streamURL = ExternalPlayerApp.directStreamURL(item: current, source: selectedSource, api: api) {
                    Section("Open in external player") {
                        ForEach(ExternalPlayerApp.allCases) { player in
                            Button {
                                openInExternalPlayer(player, streamURL: streamURL)
                            } label: {
                                Label("Open in \(player.name)", systemImage: player.symbol)
                            }
                            .accessibilityIdentifier("openExternal-\(player.rawValue)")
                        }
                    }
                }
            } label: { ActionTile(title: "More", systemImage: "ellipsis") }
                .frame(width: tileWidth).accessibilityIdentifier("detailMore").accessibilityLabel("More options")
        }
    }

    @ViewBuilder private func seriesRandomAction(tileWidth: CGFloat?) -> some View {
        let ready = !loadingEpisodes && !episodes.isEmpty && !pickingRandomEpisode
        if seasons.count > 1 {
            Menu {
                Button {
                    playRandomFromCurrentSeason()
                } label: {
                    Label("Random from \(seasons.first { $0.id == season }?.Name ?? "this season")", systemImage: "shuffle")
                }
                .accessibilityIdentifier("randomSeasonEpisode")
                Button {
                    Task { await playRandomFromSeries() }
                } label: {
                    Label("Random from entire series", systemImage: "die.face.5")
                }
                .accessibilityIdentifier("randomSeriesEpisode")
            } label: {
                ActionTile(title: "Random", systemImage: "shuffle")
            }
            .disabled(!ready)
            .frame(width: tileWidth)
            .accessibilityIdentifier("seriesRandomEpisode")
            .accessibilityLabel("Random episode")
        } else {
            Button {
                playRandomFromCurrentSeason()
            } label: {
                ActionTile(title: "Random", systemImage: "shuffle")
            }
            .buttonStyle(ReelCardButtonStyle(scale: 0.95))
            .disabled(!ready)
            .frame(width: tileWidth)
            .accessibilityIdentifier("seriesRandomEpisode")
            .accessibilityLabel("Random episode")
        }
    }

    @ViewBuilder private func seriesDownloadNextAction(tileWidth: CGFloat?) -> some View {
        if let account = session.account, let api = session.api, !api.isSimulatorPreview, !loadingEpisodes {
            let optimizable = downloads.nextUnwatchedEpisodes(from: episodes, limit: 3, account: account)
                .filter { Downloads.canOptimize($0) }
            let original = downloads.nextUnwatchedEpisodes(from: episodes, limit: 3, account: account, compatibleOnly: true)
            if !optimizable.isEmpty || !original.isEmpty {
                Menu {
                    if !original.isEmpty {
                        Button {
                            queueNextUnwatched(account: account, api: api, optimized: false, size: .standard)
                        } label: {
                            Label {
                                Text("Download next \(original.count) unwatched (Original)")
                                Text("Full size. External subtitles aren’t included.")
                            } icon: { Image(systemName: "arrow.down.circle") }
                        }
                        .accessibilityIdentifier("downloadNextUnwatchedOriginal")
                    }
                    if !optimizable.isEmpty {
                        Section("Converted by your server") {
                            ForEach(DownloadSize.allCases) { size in
                                Button {
                                    queueNextUnwatched(account: account, api: api, optimized: true, size: size)
                                } label: {
                                    Label {
                                        Text("Next \(optimizable.count) unwatched · \(size.title)")
                                        Text(size.perHour)
                                    } icon: { Image(systemName: "arrow.down.circle.dotted") }
                                }
                                .accessibilityIdentifier("downloadNextUnwatched-\(size.rawValue)")
                            }
                        }
                    }
                } label: {
                    ActionTile(title: "Download", systemImage: "arrow.down.circle")
                }
                .frame(width: tileWidth)
                .accessibilityIdentifier("seriesDownloadMenu")
                .accessibilityLabel("Download next unwatched episodes")
            }
        }
    }

    private func playRandomFromCurrentSeason() {
        let pool = episodes
        let alternate = pool.count > 1 ? pool.filter { $0.id != featuredEpisode?.id }.randomElement() : nil
        guard let chosen = alternate ?? pool.randomElement() else { return }
        ReelHaptics.light()
        playback.present(chosen)
    }

    private func playRandomFromSeries() async {
        guard let api = session.api else { return }
        pickingRandomEpisode = true
        defer { pickingRandomEpisode = false }
        do {
            let page = try await api.page("Shows/\(item.id)/Episodes", query: ["isMissing": "false", "limit": "500"])
            let pool = page.Items.isEmpty ? episodes : page.Items
            guard let chosen = pool.randomElement() else {
                showActionNotice("No episodes are available to play.")
                return
            }
            ReelHaptics.light()
            playback.present(chosen)
        } catch {
            playRandomFromCurrentSeason()
        }
    }

    private func queueNextUnwatched(account: Account, api: JellyfinAPI, optimized: Bool, size: DownloadSize) {
        let count = downloads.downloadNextUnwatched(episodes, count: 3, account: account, api: api, optimized: optimized, size: size)
        if count > 0 {
            ReelHaptics.success()
            showActionNotice(count == 1 ? "Queued 1 episode for offline viewing." : "Queued \(count) episodes for offline viewing.")
        } else {
            showActionNotice("No new unwatched episodes could be queued.")
        }
    }

    private func openInExternalPlayer(_ player: ExternalPlayerApp, streamURL: URL) {
        let resumeTicks = current.UserData?.PlaybackPositionTicks ?? 0
        let resume = resumeTicks > 0 ? Int(Double(resumeTicks) / ticksPerSecond) : nil
        guard let url = player.handoffURL(for: streamURL, title: current.Name, startSeconds: resume) else {
            showActionNotice("Couldn’t build a link for \(player.name).")
            return
        }
        ReelHaptics.light()
        openURL(url) { accepted in
            if !accepted {
                showActionNotice("\(player.name) isn’t installed on this device.")
            }
        }
    }

    private func showActionNotice(_ message: String) {
        noticeTask?.cancel()
        actionNotice = message
        noticeTask = Task { @MainActor in
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            actionNotice = nil
        }
    }

    @ViewBuilder private func downloadAction(tileWidth: CGFloat?) -> some View {
        if !current.isSeries, current.Type != "TvChannel", let account = session.account, let api = session.api {
            let key = Downloads.key(account: account, item: current)
            if let saved = downloads.saved(account: account, item: current) {
                Button { playback.presentDownload(saved.item, url: downloads.url(saved)) } label: {
                    ActionTile(title: "Play offline", systemImage: "arrow.down.circle.fill", highlighted: true)
                }.buttonStyle(.plain).frame(width: tileWidth).accessibilityIdentifier("playDownload")
                    .accessibilityLabel("Play downloaded copy")
            } else if downloads.active.contains(key) {
                Button { downloads.cancel(key) } label: {
                    ActionTile(title: "Cancel", systemImage: "stop.circle", progress: downloads.progress[key] ?? 0)
                }.buttonStyle(.plain).frame(width: tileWidth).accessibilityIdentifier("detailCancelDownload")
                    .accessibilityLabel("Cancel download").accessibilityValue("Downloading")
            } else {
                let original = Downloads.compatible(current)
                let smaller = Downloads.canOptimize(current)
                if smaller {
                    Menu {
                        if original { originalDownload(account: account, api: api, tile: false) }
                        Section("Converted by your server") {
                            ForEach(DownloadSize.allCases) { size in
                                Button { downloads.download(current, account: account, api: api, optimized: true, size: size) } label: {
                                    Label {
                                        Text(size.title)
                                        Text(size.perHour)
                                    } icon: { Image(systemName: "arrow.down.circle.dotted") }
                                }.accessibilityIdentifier(size == .standard ? "downloadOptimized" : "downloadOptimized-" + size.rawValue)
                            }
                        }
                    } label: { ActionTile(title: "Download", systemImage: "arrow.down.circle") }
                        .frame(width: tileWidth).accessibilityIdentifier("downloadMenu").accessibilityLabel("Download")
                } else if original {
                    originalDownload(account: account, api: api, tile: true)
                        .buttonStyle(.plain).frame(width: tileWidth)
                }
            }
        }
    }

    /// The original file: a menu item with its trade-off, or a tile when it is the only choice.
    private func originalDownload(account: Account, api: JellyfinAPI, tile: Bool) -> some View {
        Button { downloads.download(current, account: account, api: api) } label: {
            if tile {
                ActionTile(title: "Download", systemImage: "arrow.down.circle")
            } else {
                Label {
                    Text("Original quality")
                    Text("Full size. External subtitles aren’t included.")
                } icon: { Image(systemName: "arrow.down.circle") }
            }
        }.accessibilityIdentifier("download")
    }

    // MARK: Overview and options

    @ViewBuilder private var overview: some View {
        if let overview = current.Overview, !overview.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(overview).font(.body).lineSpacing(3).foregroundStyle(Color.reelText.opacity(0.82))
                    .lineLimit(overviewExpanded ? nil : 3)
                    .textSelection(.enabled).accessibilityIdentifier("detailOverview")
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { overviewShownHeight = $0 }
                    .background(alignment: .topLeading) {
                        Text(overview).font(.body).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                            .hidden().accessibilityHidden(true)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { overviewFullHeight = $0 }
                    }
                if overviewExpanded || overviewFullHeight > overviewShownHeight + 1 {
                    Button(overviewExpanded ? "Less" : "More") {
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { overviewExpanded.toggle() }
                    }
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Color.reelText)
                        .frame(minHeight: 44).accessibilityIdentifier("detailOverviewMore")
                        .accessibilityLabel(overviewExpanded ? "Show less of the description" : "Show the full description")
                }
            }
        } else if loading && detail == nil {
            VStack(alignment: .leading, spacing: 8) {
                ForEach([1.0, 0.92, 0.6], id: \.self) { fraction in
                    RoundedRectangle(cornerRadius: 4).fill(Color.reelSurface).frame(height: 12).containerRelativeFrame(.horizontal) { width, _ in width * fraction * 0.8 }
                }
            }.modifier(ReelShimmer()).accessibilityLabel("Loading details")
        }
    }

    @ViewBuilder private var optionChips: some View {
        let sources = current.MediaSources ?? []
        let streams = selectedSource?.MediaStreams
        let chapters = current.Chapters ?? []
        let showMediaOptions = !current.isSeries && (sources.count > 1 || streams != nil || !chapters.isEmpty)
        if showMediaOptions || hasTrailer {
            WrapLayout(spacing: 8, lineSpacing: 8) {
                if hasTrailer {
                    Button {
                        playTrailer()
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: "play.rectangle.fill")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(Color.reelBlue)
                            Text("Watch trailer")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Color.reelText)
                        }
                        .padding(.horizontal, 14)
                        .frame(minHeight: 44)
                        .background(Color.reelFill, in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.reelBlue.opacity(0.35), lineWidth: 1))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(ReelCardButtonStyle(scale: 0.96))
                    .accessibilityIdentifier("detailWatchTrailer")
                }
                if !current.isSeries {
                    if sources.count > 1 {
                        Menu {
                            Picker("Version", selection: Binding(get: { selectedSource?.Id }, set: { sourceID = $0 })) {
                                ForEach(sources, id: \.Id) { source in Text(source.Name ?? source.Container?.uppercased() ?? "Version").tag(Optional(source.Id)) }
                            }
                        } label: { OptionChip(title: "Version", systemImage: "square.stack", value: sourceName) }
                            .accessibilityIdentifier("versionPicker").accessibilityLabel("Version").accessibilityValue(sourceName)
                    }
                    if let streams {
                        // Two submenus that show their current choice, like the system player's own menu.
                        Menu {
                            Picker("Audio", selection: $audio) {
                                Text("Server default").tag(nil as Int?)
                                ForEach(streams.filter { $0.Type == "Audio" }, id: \.Index) { stream in Text(stream.DisplayTitle ?? stream.Language ?? "Track \(stream.Index)").tag(Optional(stream.Index)) }
                            }.pickerStyle(.menu)
                            Picker("Subtitles", selection: $subtitle) {
                                Text("Server default").tag(nil as Int?)
                                Text("Off").tag(Optional(-1))
                                ForEach(streams.filter { $0.Type == "Subtitle" }, id: \.Index) { stream in Text(stream.DisplayTitle ?? stream.Language ?? "Track \(stream.Index)").tag(Optional(stream.Index)) }
                            }.pickerStyle(.menu)
                        } label: { OptionChip(title: "Audio and subtitles", systemImage: "captions.bubble", value: tracksSummary(streams)) }
                            .accessibilityIdentifier("detailTracks").accessibilityLabel("Audio and subtitles")
                            .accessibilityValue(tracksSummary(streams) ?? "Default")
                    }
                    if !chapters.isEmpty {
                        Menu {
                            ForEach(Array(chapters.enumerated()), id: \.offset) { index, chapter in
                                Button(chapter.Name ?? "Chapter \(index + 1)") {
                                    var selection = current
                                    if selection.UserData == nil { selection.UserData = UserData() }
                                    selection.UserData?.PlaybackPositionTicks = chapter.StartPositionTicks
                                    playback.present(selection, audio: audio, subtitle: subtitle, fromBeginning: true, mediaSourceID: sourceID)
                                }
                            }
                        } label: { OptionChip(title: "Chapters", systemImage: "list.bullet.rectangle", value: nil) }
                            .accessibilityIdentifier("detailChapters").accessibilityLabel("Chapters")
                    }
                }
            }
        }
    }

    private var sourceName: String { selectedSource?.Name ?? selectedSource?.Container?.uppercased() ?? "Version" }

    private func trackName(_ index: Int?, in streams: [MediaStream]) -> String {
        guard let index, let stream = streams.first(where: { $0.Index == index }) else { return "Default" }
        return stream.DisplayTitle ?? stream.Language ?? "Track \(index)"
    }

    /// Nothing while both follow the server; otherwise the chosen audio and subtitles.
    private func tracksSummary(_ streams: [MediaStream]) -> String? {
        if audio == nil && subtitle == nil { return nil }
        return trackName(audio, in: streams) + ", " + (subtitle == -1 ? "Subtitles off" : trackName(subtitle, in: streams))
    }

    private var seriesPlayLabel: String {
        guard let episode = featuredEpisode else {
            if episodeError != nil || (error != nil && episodes.isEmpty) { return "Episodes unavailable" }
            return loadingEpisodes || loading || loadedSeason != season ? "Loading episodes…" : "No episodes available"
        }
        let action = episode.resumeTicks > 0 ? "Resume" : "Play"
        return episode.episodeNumberText.isEmpty ? "\(action) episode" : "\(action) \(episode.episodeNumberText)"
    }

    // MARK: Episodes, cast and related titles

    private func episodeSection(regular: Bool) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Episodes").font(.title3.weight(.bold)).tracking(-0.3)
                .readingAnchor("episodes") { noteAnchor("episodes", visible: $0, regular: regular) }
            if let selected = seasons.first(where: { $0.id == season }) {
                WatchedStatusButton(item: selected, identifier: "seasonWatchStatus", style: .chip) { watched in
                    WrapLayout(spacing: 8, lineSpacing: 8) {
                        seasonMenu
                        watched
                        UnwatchedCountBadge(item: selected)
                    }
                }
            } else if !seasons.isEmpty { seasonMenu }
            if loadingEpisodes {
                (regular ? AnyLayout(HStackLayout(alignment: .top, spacing: 20)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 20))) {
                    ForEach(0..<2, id: \.self) { _ in
                        HStack(alignment: .top, spacing: 14) {
                            RoundedRectangle(cornerRadius: ReelRadius.artwork).fill(Color.reelSurface).frame(width: 150, height: 84)
                            VStack(alignment: .leading, spacing: 8) {
                                RoundedRectangle(cornerRadius: 4).fill(Color.reelSurface).frame(width: 70, height: 10)
                                RoundedRectangle(cornerRadius: 4).fill(Color.reelSurface).frame(width: 150, height: 14)
                            }
                        }
                    }
                }.modifier(ReelShimmer()).accessibilityElement().accessibilityLabel("Loading episodes")
            }
            else if let episodeError { FailureView(message: episodeError) { Task { await loadEpisodes() } }.frame(minHeight: 180) }
            else if episodes.isEmpty {
                ContentUnavailableView("No episodes", systemImage: "tv", description: Text("This season has no episodes yet."))
            }
            else if regular {
                // Two columns from about 570 points (an open foldable), three or four on a wide iPad.
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 260, maximum: 480), spacing: 24, alignment: .top)], alignment: .leading, spacing: 28) {
                    ForEach(episodes) { episode in
                        EpisodeTile(episode: episode, card: true)
                            .readingAnchor(episode.id) { noteAnchor(episode.id, visible: $0, regular: regular) }
                    }
                }
            } else {
                LazyVStack(alignment: .leading, spacing: 22) {
                    ForEach(episodes) { episode in
                        EpisodeTile(episode: episode, card: false)
                            .readingAnchor(episode.id) { noteAnchor(episode.id, visible: $0, regular: regular) }
                    }
                }
            }
        }
    }

    private var seasonMenu: some View {
        Menu {
            Picker("Season", selection: $season) { ForEach(seasons) { Text($0.Name).tag($0.id) } }
        } label: {
            OptionChip(title: seasons.first { $0.id == season }?.Name ?? "Season", systemImage: "rectangle.stack", value: nil)
        }
        .accessibilityIdentifier("seasonPicker").accessibilityLabel("Season")
        .accessibilityValue(seasons.first { $0.id == season }?.Name ?? "")
    }

    @ViewBuilder private func castSection(margin: CGFloat, regular: Bool, lead: CGFloat = 0, trail: CGFloat = 0, trailingMargin: CGFloat? = nil) -> some View {
        if let people = current.People, !people.isEmpty {
            // At accessibility sizes a name needs more than 100 points or it breaks mid-word,
            // so cells widen with the text and sit on the heading's edge.
            let large = dynamicTypeSize.isAccessibilitySize
            let effectiveTrailing = trailingMargin ?? (margin + trail)
            VStack(alignment: .leading, spacing: 14) {
                Text("Cast & crew").font(.title3.weight(.bold)).tracking(-0.3)
                    .padding(.leading, margin + lead).padding(.trailing, effectiveTrailing)
                    .readingAnchor("cast") { noteAnchor("cast", visible: $0, regular: regular) }
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 16) {
                        ForEach(people.prefix(24)) { person in
                            NavigationLink { PersonDetailView(person: person) } label: {
                                VStack(alignment: large ? .leading : .center, spacing: 8) {
                                    Group {
                                        if person.PrimaryImageTag != nil {
                                            Artwork(item: MediaItem(Id: person.Id, Name: person.Name, Type: "Person", ImageTags: person.PrimaryImageTag.map { ["Primary": $0] }), width: 250, placeholderSymbol: "person.fill")
                                        } else {
                                            // No photo on the server: the person's initials, not a film placeholder.
                                            Circle().fill(Color.reelSurface)
                                                .overlay { Text(Self.initials(person.Name)).font(.title2.weight(.semibold)).foregroundStyle(Color.reelMuted) }
                                        }
                                    }
                                    .frame(width: 84, height: 84).clipShape(Circle())
                                    .overlay(Circle().strokeBorder(Color.reelHairline, lineWidth: 1))
                                    Text(person.Name).font(.subheadline.weight(.semibold)).foregroundStyle(Color.reelText).lineLimit(large ? 3 : 2).multilineTextAlignment(large ? .leading : .center)
                                    Text(person.Role ?? "").font(.caption).foregroundStyle(Color.reelMuted).lineLimit(2).multilineTextAlignment(large ? .leading : .center)
                                }
                                .frame(width: large ? castCellWidth : 100, alignment: large ? .leading : .center)
                                .contentShape(Rectangle())
                                .accessibilityElement(children: .combine)
                            }
                            .buttonStyle(ReelCardButtonStyle(scale: 0.95))
                            .accessibilityIdentifier("person-\(person.id)")
                            .accessibilityHint("View filmography in your library")
                        }
                    }.scrollTargetLayout()
                }
                // Each 84 point portrait is centered in a 100 point cell; this puts the first
                // portrait on the same edge as the heading.
                .contentMargins(.leading, (large ? margin : max(0, margin - 8)) + lead, for: .scrollContent)
                .contentMargins(.trailing, max(0, effectiveTrailing - 8), for: .scrollContent)
                .scrollTargetBehavior(.viewAligned).scrollIndicators(.hidden)
            }
        }
    }

    /// "Quinn Varga" becomes "QV"; a single name gives one letter.
    private static func initials(_ name: String) -> String {
        let words = name.split(separator: " ")
        return [words.first, words.count > 1 ? words.last : nil].compactMap { $0?.first.map(String.init) }.joined().uppercased()
    }

    @ViewBuilder private func relatedSection(margin: CGFloat, regular: Bool, lead: CGFloat = 0, trail: CGFloat = 0, trailingMargin: CGFloat? = nil) -> some View {
        if !related.isEmpty {
            let effectiveTrailing = trailingMargin ?? (margin + trail)
            VStack(alignment: .leading, spacing: 14) {
                Text("More like this").font(.title3.weight(.bold)).tracking(-0.3)
                    .padding(.leading, margin + lead).padding(.trailing, effectiveTrailing)
                    .readingAnchor("related") { noteAnchor("related", visible: $0, regular: regular) }
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(related) { item in
                            NavigationLink { DetailView(item: item) } label: { PosterCard(item: item, width: regular ? 160 : 132) }
                                .buttonStyle(ReelCardButtonStyle())
                                .mediaCardQuickActions(for: item)
                                .accessibilityIdentifier("related-\(item.id)")
                        }
                    }.scrollTargetLayout()
                }
                .contentMargins(.leading, margin + lead, for: .scrollContent)
                .contentMargins(.trailing, effectiveTrailing, for: .scrollContent)
                .scrollTargetBehavior(.viewAligned).scrollIndicators(.hidden)
            }
        }
    }

    private struct EpisodeLoadIdentity: Hashable { let season: String; let revision: Int }

    private var hasTrailer: Bool {
        !localTrailers.isEmpty || (seerrDetail?.officialTrailers.first?.embedURL ?? seerrDetail?.officialTrailers.first?.watchURL) != nil
    }

    private var canReportSeerrIssue: Bool {
        guard let seerr,
              let api = seerr.api,
              let user = seerr.connection?.user,
              !api.isSimulatorPreview,
              user.canCreateIssues,
              seerrDetail?.mediaInfo?.id != nil else { return false }
        return true
    }

    private var missingSeerrSeasonsCount: Int {
        guard current.isSeries, !loading, let seerrDetail else { return 0 }
        let jellyfinSeasonNumbers = Set(seasons.compactMap(\.IndexNumber).filter { $0 > 0 })
        let unavailable = seerrDetail.unavailableSeasons(is4k: false)
        return (seerrDetail.seasons ?? []).filter { season in
            season.seasonNumber > 0
                && (season.episodeCount ?? 1) > 0
                && !jellyfinSeasonNumbers.contains(season.seasonNumber)
                && !unavailable.contains(season.seasonNumber)
        }.count
    }

    private var seerrEnrichmentIdentity: String {
        "\(current.id)|\(current.tmdbID ?? 0)|\(current.seerrKind?.rawValue ?? "")|\(seerr?.revision ?? 0)|\(session.revision)"
    }

    private func playTrailer() {
        ReelHaptics.light()
        if let local = localTrailers.first {
            playback.present(local)
        } else if let video = seerrDetail?.officialTrailers.first,
                  let url = video.embedURL ?? video.watchURL {
            activeTrailerURL = url
        }
    }

    @ViewBuilder private var missingSeasonsBanner: some View {
        let missingCount = missingSeerrSeasonsCount
        if missingCount > 0,
           let seerrDetail,
           let seerrAPI = seerr?.api,
           let seerrUser = seerr?.connection?.user,
           seerrUser.canRequest(.tv) {
            NavigationLink {
                SeerrDetailView(
                    initial: seerrDetail,
                    api: seerrAPI,
                    user: seerrUser,
                    accountID: session.account?.id ?? ""
                )
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "sparkle.magnifyingglass")
                        .font(.headline)
                        .foregroundStyle(Color.reelBlue)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(missingCount == 1
                            ? "1 newer season available to request on Seerr"
                            : "\(missingCount) newer seasons available to request on Seerr")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.reelText)
                        Text("Open in Seerr to choose and request missing seasons.")
                            .font(.caption)
                            .foregroundStyle(Color.reelMuted)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Color.reelBlue)
                }
                .padding(14)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.reelBlue.opacity(0.35), lineWidth: 1))
            }
            .buttonStyle(ReelCardButtonStyle(scale: 0.985))
            .accessibilityIdentifier("detailMissingSeasonsBanner")
        }
    }

    @ViewBuilder private func collectionSection(margin: CGFloat, regular: Bool, lead: CGFloat = 0, trail: CGFloat = 0, trailingMargin: CGFloat? = nil) -> some View {
        if !current.isSeries,
           let collection = seerrCollection,
           let parts = collection.parts,
           parts.count >= 2,
           let seerrAPI = seerr?.api,
           let seerrUser = seerr?.connection?.user {
            let ordered = parts.sorted { ($0.releaseDate ?? "9999-99-99") < ($1.releaseDate ?? "9999-99-99") }
            let effectiveTrailing = trailingMargin ?? (margin + trail)
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Part of \(collection.name)")
                        .font(.title3.weight(.bold))
                        .tracking(-0.3)
                        .lineLimit(1)
                    Spacer()
                    NavigationLink {
                        SeerrCollectionView(
                            collectionID: collection.id,
                            initialName: collection.name,
                            initialDetail: collection,
                            api: seerrAPI,
                            user: seerrUser,
                            accountID: session.account?.id ?? ""
                        )
                    } label: {
                        HStack(spacing: 4) {
                            Text("See collection")
                            Image(systemName: "chevron.right").font(.caption.weight(.bold))
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.reelMuted)
                        .frame(minHeight: 44)
                    }
                }
                .padding(.leading, margin + lead)
                .padding(.trailing, effectiveTrailing)

                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(ordered, id: \.listingID) { part in
                            NavigationLink {
                                SeerrDetailView(
                                    initial: part,
                                    api: seerrAPI,
                                    user: seerrUser,
                                    accountID: session.account?.id ?? ""
                                )
                            } label: {
                                SeerrPosterCard(
                                    title: part,
                                    accountID: session.account?.id ?? "",
                                    width: regular ? 148 : 124
                                )
                            }
                            .buttonStyle(ReelCardButtonStyle())
                        }
                    }
                    .scrollTargetLayout()
                }
                .contentMargins(.leading, margin + lead, for: .scrollContent)
                .contentMargins(.trailing, effectiveTrailing, for: .scrollContent)
                .scrollTargetBehavior(.viewAligned)
                .scrollIndicators(.hidden)
            }
            .accessibilityIdentifier("detailSeerrCollection")
        }
    }

    private func loadSeerrEnrichment() async {
        let jellyfinAPI = session.api
        let currentItem = current
        let seerrAPI = seerr?.api
        let isConnected = seerr?.isConnected == true

        async let localTrailersTask: [MediaItem] = {
            guard let jellyfinAPI, currentItem.Type == "Movie" || currentItem.Type == "Series" else { return [] }
            return (try? await jellyfinAPI.localTrailers(currentItem.id)) ?? []
        }()

        guard isConnected, let seerrAPI, let tmdbID = currentItem.tmdbID, let kind = currentItem.seerrKind else {
            let trailers = await localTrailersTask
            guard !Task.isCancelled else { return }
            localTrailers = trailers
            seerrDetail = nil
            seerrRatings = nil
            seerrCollection = nil
            return
        }

        async let detailTask = try? seerrAPI.detail(id: tmdbID, kind: kind)
        async let ratingsTask = try? seerrAPI.ratings(id: tmdbID, kind: kind)
        let (trailers, fetchedDetail, fetchedRatings) = await (localTrailersTask, detailTask, ratingsTask)
        guard !Task.isCancelled else { return }

        localTrailers = trailers
        seerrDetail = fetchedDetail
        seerrRatings = (fetchedRatings?.hasAnyRating == true) ? fetchedRatings : nil

        if kind == .movie, let collectionID = fetchedDetail?.collection?.id {
            let fetchedCollection = try? await seerrAPI.collection(id: collectionID)
            guard !Task.isCancelled else { return }
            seerrCollection = fetchedCollection
        } else {
            seerrCollection = nil
        }
    }

    private func load() async {
        guard let api = session.api else { return }
        let accountRevision = session.revision
        let generation = UUID(); readGeneration = generation
        loading = true; error = nil
        defer { if readGeneration == generation { loading = false } }
        func currentRead() -> Bool { !Task.isCancelled && readGeneration == generation && session.revision == accountRevision }
        do {
            let updated = try await api.item(item.id)
            try Task.checkCancellation()
            guard currentRead() else { return }
            guard updated.id == item.id else { throw ReelError.invalidResponse }
            detail = updated
            if !((updated.MediaSources ?? []).contains { $0.Id == sourceID }) {
                sourceID = updated.MediaSources?.first?.Id
            }
            if updated.isSeries {
                let result = try await api.page("Shows/\(item.id)/Seasons")
                try Task.checkCancellation()
                guard currentRead() else { return }
                seasons = result.Items
                if !seasons.contains(where: { $0.id == season }) { season = seasons.first?.id ?? "" }
            }
            // Related content is optional; core details and seasons publish first.
            let similar: [MediaItem]
            do { similar = try await api.page("Items/\(item.id)/Similar", query: ["limit": "12"]).Items }
            catch is CancellationError { return }
            catch { similar = [] }
            guard currentRead() else { return }
            related = similar
        } catch is CancellationError { }
        catch { if currentRead() { self.error = error.localizedDescription } }
    }
    private func loadEpisodes() async {
        guard let api = session.api else { return }
        let target = season, accountRevision = session.revision
        let generation = UUID(); episodeReadGeneration = generation
        loadingEpisodes = true; episodeError = nil
        defer { if episodeReadGeneration == generation { loadingEpisodes = false } }
        func currentRead() -> Bool { !Task.isCancelled && episodeReadGeneration == generation && season == target && session.revision == accountRevision }
        do {
            let result = try await api.page("Shows/\(item.id)/Episodes", query: ["seasonId": target, "isMissing": "false"])
            try Task.checkCancellation()
            guard currentRead() else { return }
            episodes = result.Items
            loadedSeason = target
        } catch is CancellationError { }
        catch { if currentRead() { episodeError = error.localizedDescription } }
    }
    private func toggleFavorite() async {
        guard let api = session.api, let account = session.account else { return }
        let accountRevision = session.revision
        savingFavorite = true; readGeneration = UUID()
        defer { savingFavorite = false }
        do {
            let value = !current.isFavorite
            try await api.favorite(item.id, value: value)
            guard session.account?.id == account.id, session.revision == accountRevision else { return }
            var updated = current
            if updated.UserData == nil { updated.UserData = UserData() }
            updated.UserData?.IsFavorite = value; detail = updated
            ReelHaptics.success()
            // The accepted effect invalidates dependent lists before optional reads.
            _ = session.invalidateCatalogue(accountID: account.id, revision: accountRevision)
        } catch {
            guard session.account?.id == account.id, session.revision == accountRevision else { return }
            self.error = error.localizedDescription
            _ = session.invalidateCatalogue(accountID: account.id, revision: accountRevision)
        }
    }
}

/// One episode: the thumbnail plays it, the text opens its details. On iPad
/// it is a landscape card in a grid of two or three columns; on iPhone a row in a list.
private struct EpisodeTile: View {
    let episode: MediaItem
    let card: Bool
    @Environment(PlaybackController.self) private var playback
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let stacked = card || dynamicTypeSize.isAccessibilitySize
        (stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(alignment: .top, spacing: 14))) {
            Button { ReelHaptics.light(); playback.present(episode) } label: { thumbnail }
                .buttonStyle(ReelCardButtonStyle())
                .mediaCardQuickActions(for: episode)
                .frame(width: stacked ? nil : 150)
                .accessibilityIdentifier("episodePlay-\(episode.id)")
                .accessibilityLabel("\(episode.resumeTicks > 0 ? "Resume" : "Play") \(episode.Name)")
            NavigationLink { DetailView(item: episode) } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(numberedTitle).font(.headline).foregroundStyle(Color.reelText)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2).multilineTextAlignment(.leading)
                    HStack(spacing: 8) {
                        if let time = played ? episode.duration : episode.remainingText ?? episode.duration { Text(time) }
                        if played { Text("Watched") }
                    }.font(.caption.weight(.semibold)).foregroundStyle(Color.reelMuted)
                    if let overview = episode.Overview, !overview.isEmpty {
                        Text(overview).font(.subheadline).foregroundStyle(Color.reelMuted)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 4 : 2).multilineTextAlignment(.leading)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("episode-\(episode.id)")
        }
    }

    private var played: Bool { episode.UserData?.Played == true }

    private var numberedTitle: String {
        guard let number = episode.IndexNumber, number >= 0 else { return episode.Name }
        return "\(number). \(episode.Name)"
    }

    private var thumbnail: some View {
        Color.clear.aspectRatio(16 / 9, contentMode: .fit)
            .overlay { Artwork(item: episode.thumbnailItem, backdrop: true, width: card ? 900 : 500) }
            .overlay {
                Image(systemName: "play.fill").font(.system(size: card ? 18 : 14, weight: .bold)).foregroundStyle(.white)
                    .frame(width: card ? 48 : 38, height: card ? 48 : 38).background(.black.opacity(0.45), in: Circle())
            }
            .overlay(alignment: .bottom) {
                if episode.progress > 0, episode.UserData?.Played != true { WatchProgressBar(value: episode.progress).padding(8) }
            }
            .overlay(alignment: .topTrailing) {
                if episode.UserData?.Played == true {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 17)).foregroundStyle(Color.reelBlue)
                        .background(Circle().fill(.black.opacity(0.5))).padding(7)
                        .accessibilityLabel("Watched")
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: ReelRadius.artwork))
            .overlay(RoundedRectangle(cornerRadius: ReelRadius.artwork).strokeBorder(Color.reelHairline, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: ReelRadius.artwork))
    }
}

/// Play or Resume, then the time left in a lighter weight, as on the TV and web clients. The time
/// drops out when the button is too narrow for both.
private struct PlayLabel: View {
    let title: String
    let timeLeft: String?

    var body: some View {
        Label {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    Text(title)
                    if let timeLeft { Text(timeLeft).font(.subheadline.weight(.medium)).monospacedDigit().opacity(0.62) }
                }
                Text(title)
            }
        } icon: {
            Image(systemName: "play.fill")
        }
    }
}

private extension View {
    /// Names a place on Details that the scroll position can return to, and reports when it
    /// comes on screen or leaves it.
    func readingAnchor(_ id: String, visibilityChanged: @escaping (Bool) -> Void) -> some View {
        self.id(id).onScrollVisibilityChange(threshold: 0.3, visibilityChanged)
    }
}
