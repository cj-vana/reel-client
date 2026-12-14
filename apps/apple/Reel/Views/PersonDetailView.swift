import SwiftUI

/// Filmography and biography screen for a cast or crew member in the user's Jellyfin library.
struct PersonDetailView: View {
    let person: Person
    @Environment(Session.self) private var session
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.foldCrease) private var foldCrease
    @Environment(\.onFoldable) private var onFoldable

    @State private var detail: MediaItem?
    @State private var filmography: [MediaItem] = []
    @State private var loading = true
    @State private var error: String?
    @State private var selectedFilter = "All"
    @State private var bioExpanded = false
    @State private var bioFullHeight: CGFloat = 0
    @State private var bioShownHeight: CGFloat = 0
    @State private var loadGeneration = UUID()

    private var displayName: String { detail?.Name ?? person.Name }
    private var primaryImageTag: String? { detail?.ImageTags?["Primary"] ?? person.PrimaryImageTag }
    private var portraitItem: MediaItem {
        MediaItem(Id: person.Id, Name: displayName, Type: "Person", ImageTags: primaryImageTag.map { ["Primary": $0] })
    }
    private var biography: String? {
        let text = detail?.Overview?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return text.isEmpty ? nil : text
    }

    private var availableFilters: [String] {
        var result = ["All"]
        if filmography.contains(where: { $0.Type == "Movie" }) { result.append("Movies") }
        if filmography.contains(where: { $0.Type == "Series" }) { result.append("Series") }
        if filmography.contains(where: { $0.Type == "Episode" }) { result.append("Episodes") }
        return result
    }

    private var filteredItems: [MediaItem] {
        switch selectedFilter {
        case "Movies": filmography.filter { $0.Type == "Movie" }
        case "Series": filmography.filter { $0.Type == "Series" }
        case "Episodes": filmography.filter { $0.Type == "Episode" }
        default: filmography
        }
    }

    private var countText: String {
        let count = filmography.count
        return count == 1 ? "1 title in your library" : "\(count) titles in your library"
    }

    var body: some View {
        GeometryReader { geometry in
            let spread = FoldSpread(crease: foldCrease, in: geometry.frame(in: .global))
            let pageWidth = spread.map { $0.leadingWidth - FoldSpread.gutter }
            let regular = horizontalSizeClass == .regular
            let margin = AdaptiveLayout.margin(regular: regular, width: geometry.size.width)
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    header(margin: margin, regular: regular, pageWidth: pageWidth)
                    if availableFilters.count > 2 {
                        filterRail(margin: margin, pageWidth: pageWidth)
                    }
                    if loading && filmography.isEmpty {
                        loadingGrid(availableWidth: geometry.size.width, margin: margin, spread: spread)
                    } else if let error, filmography.isEmpty {
                        FailureView(message: error) { Task { await load() } }
                            .frame(width: pageWidth)
                            .frame(maxWidth: .infinity, alignment: pageWidth == nil ? .center : .leading)
                            .padding(.top, 24)
                    } else if filteredItems.isEmpty {
                        ContentUnavailableView(
                            "No titles found",
                            systemImage: "film.stack",
                            description: Text("No matching titles featuring \(displayName) are in your library.")
                        )
                        .frame(width: pageWidth)
                        .frame(maxWidth: .infinity, alignment: pageWidth == nil ? .center : .leading)
                        .padding(.top, 24)
                    } else {
                        filmographyGrid(availableWidth: geometry.size.width, margin: margin, spread: spread)
                    }
                }
                .padding(.top, 16)
                .padding(.bottom, 36)
            }
            .refreshable { await load() }
            .accessibilityIdentifier("personDetailScroll")
        }
        .reelCanvas()
        .navigationTitle(displayName)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: "\(session.revision)|\(person.Id)|\(session.libraryRevision)") { await load() }
    }

    private func header(margin: CGFloat, regular: Bool, pageWidth: CGFloat?) -> some View {
        let portraitSize: CGFloat = dynamicTypeSize.isAccessibilitySize ? 72 : (regular ? 112 : 88)
        let stacked = dynamicTypeSize.isAccessibilitySize
        return VStack(alignment: .leading, spacing: 16) {
            (stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 14)) : AnyLayout(HStackLayout(alignment: .center, spacing: 18))) {
                Group {
                    if primaryImageTag != nil {
                        Artwork(item: portraitItem, width: 400, placeholderSymbol: "person.fill")
                    } else {
                        Circle()
                            .fill(Color.reelSurfaceRaised)
                            .overlay {
                                Text(Self.initials(displayName))
                                    .font(.system(size: portraitSize * 0.34, weight: .semibold))
                                    .foregroundStyle(Color.reelMuted)
                            }
                    }
                }
                .frame(width: portraitSize, height: portraitSize)
                .clipShape(Circle())
                .overlay(Circle().strokeBorder(Color.reelHairlineStrong, lineWidth: 1))
                .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 6) {
                    Text(displayName)
                        .font(.title.weight(.bold))
                        .tracking(-0.6)
                        .foregroundStyle(Color.reelText)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("personDetailName")
                    if let role = person.Role, !role.isEmpty {
                        Text(role)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Color.reelMuted)
                    }
                    if !loading || !filmography.isEmpty {
                        Text(countText)
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(Color.reelBlue)
                            .accessibilityIdentifier("personFilmographyCount")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if let biography {
                VStack(alignment: .leading, spacing: 4) {
                    Text(biography)
                        .font(.body)
                        .lineSpacing(3)
                        .foregroundStyle(Color.reelText.opacity(0.82))
                        .lineLimit(bioExpanded ? nil : 4)
                        .textSelection(.enabled)
                        .accessibilityIdentifier("personBiography")
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { bioShownHeight = $0 }
                        .background(alignment: .topLeading) {
                            Text(biography)
                                .font(.body)
                                .lineSpacing(3)
                                .fixedSize(horizontal: false, vertical: true)
                                .hidden()
                                .accessibilityHidden(true)
                                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { bioFullHeight = $0 }
                        }
                    if bioExpanded || bioFullHeight > bioShownHeight + 1 {
                        Button(bioExpanded ? "Less" : "More") {
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { bioExpanded.toggle() }
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.reelText)
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("personBioMore")
                    }
                }
                .frame(maxWidth: 680, alignment: .leading)
            }
        }
        .padding(.leading, margin)
        .padding(.trailing, pageWidth == nil ? margin : 0)
        .frame(width: pageWidth, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func filterRail(margin: CGFloat, pageWidth: CGFloat?) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(availableFilters, id: \.self) { name in
                    let selected = selectedFilter == name
                    Button {
                        ReelHaptics.selection()
                        selectedFilter = name
                    } label: {
                        Text(name)
                            .font(.subheadline.weight(.semibold))
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 16)
                            .frame(minWidth: 44, minHeight: 40)
                            .foregroundStyle(selected ? Color.reelText : Color.reelMuted)
                            .background(selected ? Color.reelText.opacity(0.22) : Color.reelFill, in: Capsule())
                            .overlay(Capsule().strokeBorder(selected ? Color.reelHairlineStrong : Color.reelHairline, lineWidth: 1))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(ReelCardButtonStyle(scale: 0.96))
                    .accessibilityIdentifier("personFilter-\(name)")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
        .contentMargins(.leading, margin, for: .scrollContent)
        .contentMargins(.trailing, pageWidth == nil ? margin : 12, for: .scrollContent)
        .scrollIndicators(.hidden)
        .clipped()
        .frame(width: pageWidth, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func filmographyGrid(availableWidth: CGFloat, margin: CGFloat, spread: FoldSpread?) -> some View {
        let single = dynamicTypeSize.isAccessibilitySize
        let minimum: CGFloat = horizontalSizeClass == .regular
            ? (spread == nil && onFoldable ? 136 : 156)
            : 144
        let grid = PosterGrid.resolve(
            availableWidth: availableWidth,
            margin: margin,
            minimum: minimum,
            spacing: 16,
            single: single,
            spread: spread
        )
        return LazyVGrid(columns: grid.columns(spacing: 16), alignment: .leading, spacing: 22) {
            ForEach(filteredItems) { item in
                NavigationLink { DetailView(item: item) } label: {
                    if single {
                        VStack(alignment: .leading, spacing: 8) {
                            Artwork(item: item, width: 300)
                                .frame(width: 88, height: 132)
                                .clipShape(RoundedRectangle(cornerRadius: ReelRadius.artwork))
                            Text(item.title)
                                .font(.body.weight(.semibold))
                                .foregroundStyle(Color.reelText)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(item.subtitle)
                                .font(.subheadline)
                                .foregroundStyle(Color.reelMuted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(width: grid.width, alignment: .leading)
                    } else {
                        PosterCard(item: item, width: grid.width)
                    }
                }
                .buttonStyle(ReelCardButtonStyle())
                .mediaCardQuickActions(for: item)
                .accessibilityIdentifier("personItem-\(item.id)")
            }
        }
        .padding(.leading, grid.leadingInset)
        .padding(.horizontal, margin)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func loadingGrid(availableWidth: CGFloat, margin: CGFloat, spread: FoldSpread?) -> some View {
        let minimum: CGFloat = horizontalSizeClass == .regular
            ? (spread == nil && onFoldable ? 136 : 156)
            : 144
        let grid = PosterGrid.resolve(
            availableWidth: availableWidth,
            margin: margin,
            minimum: minimum,
            spacing: 16,
            single: dynamicTypeSize.isAccessibilitySize,
            spread: spread
        )
        return LazyVGrid(columns: grid.columns(spacing: 16), alignment: .leading, spacing: 22) {
            ForEach(0..<(grid.count * 2), id: \.self) { _ in
                VStack(alignment: .leading, spacing: 8) {
                    RoundedRectangle(cornerRadius: ReelRadius.artwork)
                        .fill(Color.reelSurface)
                        .frame(width: grid.width, height: grid.width * 1.5)
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color.reelSurface)
                        .frame(width: grid.width * 0.7, height: 12)
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color.reelSurface)
                        .frame(width: grid.width * 0.4, height: 10)
                }
            }
        }
        .padding(.leading, grid.leadingInset)
        .padding(.horizontal, margin)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(ReelShimmer())
        .accessibilityElement()
        .accessibilityLabel("Loading filmography")
    }

    private func load() async {
        guard let api = session.api else { return }
        let revision = session.revision
        let generation = UUID()
        loadGeneration = generation
        loading = true
        error = nil
        defer { if loadGeneration == generation { loading = false } }

        async let fetchedDetail: MediaItem? = try? await api.get(
            "Items/\(person.Id)",
            query: ["userId": api.userID ?? "", "fields": "Overview"]
        )
        async let fetchedCredits: Result<[MediaItem], Error> = {
            do {
                let page = try await api.page("Items", query: [
                    "personIds": person.Id,
                    "recursive": "true",
                    "includeItemTypes": "Movie,Series,Episode",
                    "sortBy": "ProductionYear,SortName",
                    "sortOrder": "Descending,Ascending",
                    "limit": "120",
                    "fields": "Overview,Genres"
                ])
                return .success(Self.deduplicatedFilmography(page.Items))
            } catch {
                return .failure(error)
            }
        }()

        let (personItem, creditsResult) = await (fetchedDetail, fetchedCredits)
        guard !Task.isCancelled, loadGeneration == generation, session.revision == revision else { return }
        if let personItem, personItem.id == person.Id {
            detail = personItem
        }
        switch creditsResult {
        case .success(let items):
            filmography = items
            if !availableFilters.contains(selectedFilter) {
                selectedFilter = "All"
            }
        case .failure(let failure):
            error = failure.localizedDescription
        }
    }

    /// Removes duplicate items and skips episodes whose parent Series is already represented in the filmography.
    nonisolated static func deduplicatedFilmography(_ items: [MediaItem]) -> [MediaItem] {
        let seriesIDs = Set(items.filter { $0.Type == "Series" }.map(\.id))
        var seen = Set<String>()
        return items.filter { item in
            guard seen.insert(item.id).inserted else { return false }
            if item.Type == "Episode", let sid = item.SeriesId, seriesIDs.contains(sid) {
                return false
            }
            return true
        }
    }

    nonisolated static func initials(_ name: String) -> String {
        let words = name.split(separator: " ")
        return [words.first, words.count > 1 ? words.last : nil]
            .compactMap { $0?.first.map(String.init) }
            .joined()
            .uppercased()
    }
}
