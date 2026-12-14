import SwiftUI

struct TVDetailView: View {
    let id: String
    @Environment(TVCoordinator.self) private var coordinator
    @Environment(SeerrStore.self) private var seerr
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var store = TVDetailStore()
    @State private var refresh = 0
    @State private var loadedKey: String?
    @State private var pickingRandomEpisode = false
    @State private var lastRandomEpisodeID: String?
    @State private var scrollTask: Task<Void, Never>?
    @State private var seerrDetail: SeerrTitle?
    @State private var seerrRatings: SeerrCombinedRatings?
    @State private var seerrCollection: SeerrCollectionDetail?
    @State private var selectedSeerrTitle: SeerrTitle?
    @State private var reportingSeerrIssue = false
    @State private var requestingCollection = false
    @State private var collectionFeedback: String?
    @FocusState private var seasonsFocused: Bool

    var body: some View {
        @Bindable var store = store
        Group {
            ScrollViewReader { scroll in
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 0) {
                        // A series waits for its first episodes and Next Up, so its first action does not
                        // change under the remote's focus a moment after the page appears.
                        if store.loading && (store.item == nil || store.item?.isSeries == true) {
                            loading
                        } else if let error = store.error {
                            TVFailure(title: "This title couldn’t load.", message: error) { refresh += 1 }
                                .padding(.horizontal, TVLayout.margin).padding(.top, 300)
                        } else if let item = store.item {
                            header(item, scroll: scroll)
                                .containerRelativeFrame(.vertical, alignment: .bottomLeading) { length, _ in length * (item.isSeries ? 0.8 : 0.92) }
                            if item.isSeries { seasons(store: store).id("seasons") }
                            if let people = item.People, !people.isEmpty {
                                castShelf(people).id("cast").padding(.top, 36)
                            }
                            if item.Type == "Movie", let collection = seerrCollection, let parts = collection.parts, parts.count > 1 {
                                seerrCollectionShelf(collection: collection, parts: parts)
                                    .id("seerrCollection")
                                    .padding(.top, 36)
                            }
                        }
                    }
                    // Kept short: with an episode focused the page sits at its end, and every point here
                    // pushes the genre and title up toward the TV's top overscan edge.
                    .padding(.bottom, 24)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .ignoresSafeArea(edges: .horizontal)
        .background { TVBackdrop(item: store.item) }
        .onDisappear { scrollTask?.cancel(); scrollTask = nil }
        .task(id: "\(id)|\(coordinator.session.revision)|\(coordinator.localServers.endpointRevision)|\(refresh)") {
            guard let api = coordinator.activeAPI else { return }
            let key = "\(id)|\(coordinator.session.revision)|\(coordinator.localServers.endpointRevision)|\(refresh)"
            // Returning from an episode or the player keeps the chosen season; only user data refreshes.
            if loadedKey == key, store.item != nil, store.error == nil { await store.refreshUserData(api: api); return }
            loadedKey = key
            await store.load(id: id, api: api)
        }
        .task(id: coordinator.session.libraryRevision) { if let api = coordinator.activeAPI { await store.refreshUserData(api: api) } }
        .onChange(of: store.seasonID) { _, newValue in
            guard !newValue.isEmpty, newValue != store.loadedSeasonID else { return }
            Task { if let api = coordinator.activeAPI { await store.loadEpisodes(api: api) } }
        }
        .task(id: "\(store.item?.id ?? "")|\(store.item?.tmdbID ?? 0)|\(seerr.revision)|\(refresh)") {
            await loadSeerrBridge()
        }
        .fullScreenCover(item: $selectedSeerrTitle, onDismiss: {
            Task { await loadSeerrBridge() }
        }) { title in
            if let connection = seerr.connection, let api = seerr.api {
                TVSeerrDetailModal(initialTitle: title, api: api, user: connection.user)
            }
        }
        .fullScreenCover(isPresented: $reportingSeerrIssue) {
            if let item = store.item, let api = seerr.api, let mediaID = seerrDetail?.mediaInfo?.id {
                let kind: SeerrMediaKind = item.seerrKind ?? .movie
                let availableSeasonNumbers = (seerrDetail?.seasons ?? [])
                    .map(\.seasonNumber)
                    .filter { $0 > 0 }
                let initialSeason = item.Type == "Episode" ? max(0, item.ParentIndexNumber ?? 0) : 0
                let initialEpisode = item.Type == "Episode" ? max(0, item.IndexNumber ?? 0) : 0
                TVSeerrReportIssueView(
                    title: item.Type == "Episode" ? (item.SeriesName ?? item.Name) : item.Name,
                    mediaID: mediaID,
                    kind: kind,
                    availableSeasons: availableSeasonNumbers,
                    initialSeason: initialSeason,
                    initialEpisode: initialEpisode,
                    api: api
                )
            }
        }
    }

    private var loading: some View {
        VStack(alignment: .leading, spacing: 22) {
            ProgressView()
            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.reelSurfaceRaised).frame(width: 640, height: 60)
            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.reelSurfaceRaised).frame(width: 380, height: 26)
            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.reelSurfaceRaised).frame(width: 900, height: 90)
        }
        .padding(.horizontal, TVLayout.margin).padding(.top, 520)
    }

    // MARK: Header

    private func header(_ item: MediaItem, scroll: ScrollViewProxy) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            if item.Type == "Episode", !episodeContext(item).isEmpty {
                Text(episodeContext(item)).font(.system(size: 28, weight: .semibold)).foregroundStyle(Color.reelText)
                    .accessibilityIdentifier("detailEpisodeContext")
            }
            TVGenreEyebrow(item: item)
            Text(item.Name).font(.system(size: 64, weight: .bold)).tracking(-1).lineLimit(2)
                .foregroundStyle(Color.reelText).accessibilityIdentifier("detailTitle")
            TVMetadataLine(item: item)
            if let seerrRatings, seerrRatings.hasAnyRating {
                TVSeerrRatingsStrip(ratings: seerrRatings, compact: true)
            }
            TVUnwatchedCount(item: item, stale: store.userDataError != nil || store.userDataRefreshing)
            if let overview = item.Overview, !overview.isEmpty {
                Text(overview).font(.system(size: 26)).foregroundStyle(Color.reelText.opacity(0.82)).lineLimit(3)
                    .frame(maxWidth: 1040, alignment: .leading)
            }
            actions(item, scroll: scroll).padding(.top, 14)
            if !item.isSeries { options(item) }
            seerrBridgeActions(item)
            if let error = store.favoriteError {
                Text(error).font(.system(size: 23)).foregroundStyle(Color.tvMuted).accessibilityIdentifier("favoriteError")
            }
            if let error = store.userDataError {
                Text(error).font(.system(size: 23)).foregroundStyle(Color.tvMuted).accessibilityIdentifier("watchedDataError")
                HStack {
                    Button("Retry watched status") { if let api = coordinator.activeAPI { Task { await store.refreshUserData(api: api) } } }
                        .accessibilityIdentifier("retryWatchedData")
                    Spacer()
                }.focusSection()
            }
        }
        .padding(.horizontal, TVLayout.margin)
        .padding(.bottom, 24)
    }

    /// The episode a series page offers first: one already started in the chosen season, then the server's
    /// Next Up, then the season's first unwatched episode. None means Episodes leads instead.
    private var featuredEpisode: MediaItem? {
        guard !store.episodeLoading, store.episodeError == nil else { return store.nextUp }
        return store.episodes.first { $0.resumeTicks > 0 && $0.itemWatched != true }
            ?? store.nextUp
            ?? store.episodes.first { $0.itemWatched != true }
    }

    /// One row: Play or Resume, Restart, Episodes, Favorite, then the watched menu.
    private func actions(_ item: MediaItem, scroll: ScrollViewProxy) -> some View {
        TVWatchedControls(item: item, scopeKey: "detail:" + item.id, identifier: "detailWatchStatus") {
            if !item.isSeries {
                Button { play(item) } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "play.fill")
                        Text(item.resumeTicks > 0 ? "Resume" : "Play")
                        if item.resumeTicks > 0, let left = TVMetadata.remaining(item) {
                            Text(left).font(.system(size: 22, weight: .medium)).foregroundStyle(.secondary)
                        }
                    }
                }
                .disabled(coordinator.transitioning).accessibilityIdentifier("detailPlay")
                if item.resumeTicks > 0 {
                    Button { play(item, beginning: true) } label: { Label("Restart", systemImage: "arrow.counterclockwise") }
                        .disabled(coordinator.transitioning).accessibilityIdentifier("startOver")
                }
            } else if !store.seasons.isEmpty {
                if let episode = featuredEpisode {
                    let action = episode.resumeTicks > 0 ? "Resume" : "Play", number = TVMetadata.episodeLabel(episode)
                    Button { Task { await coordinator.play(episode) } } label: {
                        HStack(spacing: 14) {
                            Image(systemName: "play.fill")
                            Text(number.isEmpty ? action + " episode" : action + " " + number)
                            if episode.resumeTicks > 0, let left = TVMetadata.remaining(episode) {
                                Text(left).font(.system(size: 22, weight: .medium)).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .disabled(coordinator.transitioning)
                    .accessibilityHint(episode.Name)
                    .accessibilityIdentifier("seriesPlay")
                }
                Button {
                    seasonsFocused = true
                    scrollTask?.cancel()
                    // Scroll after the focus engine's own scroll to the picker, or the episodes stay
                    // cut off by the bottom edge.
                    scrollTask = Task {
                        do { try await Task.sleep(for: .milliseconds(60)) } catch { return }
                        if reduceMotion { scroll.scrollTo("seasons", anchor: .top) } else { withAnimation(.tvState) { scroll.scrollTo("seasons", anchor: .top) } }
                    }
                } label: { Label("Episodes", systemImage: "rectangle.stack") }
                    .accessibilityIdentifier("detailEpisodes")
                Button {
                    Task { await playRandomEpisode(seriesID: item.id) }
                } label: {
                    Label(pickingRandomEpisode ? "Picking…" : "Random episode", systemImage: "shuffle")
                }
                .disabled(coordinator.transitioning || pickingRandomEpisode)
                .accessibilityIdentifier("randomEpisode")
            }
            Button { Task { await store.toggleFavorite(session: coordinator.session) } } label: {
                Label("Favorite", systemImage: item.isFavorite ? "heart.fill" : "heart")
            }
            .disabled(store.favoriteSaving)
            .accessibilityIdentifier("detailFavorite")
            .accessibilityValue(item.isFavorite ? "In favorites" : "Not in favorites")
        }
        .id(item.id)
        .font(.system(size: 26, weight: .semibold))
    }

    private func episodeContext(_ item: MediaItem) -> String {
        [item.SeriesName?.trimmingCharacters(in: .whitespacesAndNewlines), TVMetadata.episodeLabel(item)]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func options(_ item: MediaItem) -> some View {
        HStack(spacing: 22) {
            if let sources = item.MediaSources, sources.count > 1 {
                Menu("Version: " + (store.selectedSource?.Name ?? "Original")) {
                    ForEach(sources, id: \.Id) { source in Button(source.Name ?? source.Id) { store.chooseSource(source.Id) } }
                }.accessibilityLabel("Version: " + (store.selectedSource?.Name ?? "Original")).accessibilityIdentifier("sourceOptions")
            }
            if let streams = store.selectedSource?.MediaStreams {
                let audio = streams.filter { $0.Type == "Audio" }
                let subtitles = streams.filter { $0.Type == "Subtitle" }
                if !audio.isEmpty {
                    Menu("Audio: " + (audio.first(where: { $0.Index == store.audio })?.DisplayTitle ?? "Default")) {
                        Button("Server default") { store.audio = nil }
                        ForEach(audio, id: \.Index) { stream in Button(stream.DisplayTitle ?? stream.Language ?? "Track \(stream.Index)") { store.audio = stream.Index } }
                    }.accessibilityLabel("Audio: " + (audio.first(where: { $0.Index == store.audio })?.DisplayTitle ?? "Default")).accessibilityIdentifier("audioOptions")
                }
                if !subtitles.isEmpty {
                    Menu("Subtitles: " + (store.subtitle == -1 ? "Off" : subtitles.first(where: { $0.Index == store.subtitle })?.DisplayTitle ?? "Default")) {
                        Button("Server default") { store.subtitle = nil }
                        Button("Off") { store.subtitle = -1 }
                        ForEach(subtitles, id: \.Index) { stream in Button(stream.DisplayTitle ?? stream.Language ?? "Track \(stream.Index)") { store.subtitle = stream.Index } }
                    }.accessibilityLabel("Subtitles: " + (store.subtitle == -1 ? "Off" : subtitles.first(where: { $0.Index == store.subtitle })?.DisplayTitle ?? "Default")).accessibilityIdentifier("subtitleOptions")
                }
            }
        }
        .font(.system(size: 22, weight: .medium))
        .focusSection()
    }

    // MARK: Seasons and episodes

    private func seasons(store: TVDetailStore) -> some View {
        @Bindable var store = store
        return VStack(alignment: .leading, spacing: 18) {
            // The season's status sits above the season tabs: tvOS selects a tab as focus crosses it,
            // so a control beside the tabs would switch seasons on the way there. The tabs name the season,
            // so this row does not repeat its name. The series' own Watched control sits one row up, so this one
            // names its scope.
            if let season = store.seasons.first(where: { $0.id == store.seasonID }) {
                HStack(alignment: .center, spacing: 28) {
                    TVWatchedControls(item: season, scopeKey: "season:" + season.id, identifier: "seasonWatchStatus", title: "Season watched").id(season.id)
                        .font(.system(size: 22, weight: .semibold))
                    TVUnwatchedCount(item: season, stale: store.userDataError != nil || store.userDataRefreshing)
                }
                .padding(.horizontal, TVLayout.margin)
                .focusSection()
            }
            if !store.seasons.isEmpty {
                Picker("Season", selection: $store.seasonID) {
                    ForEach(store.seasons) { season in Text(season.Name).tag(season.id) }
                }
                .focused($seasonsFocused)
                .frame(maxWidth: min(1100, CGFloat(store.seasons.count) * 240), alignment: .leading)
                .accessibilityIdentifier("season")
                .accessibilityValue(store.seasons.first(where: { $0.id == store.seasonID })?.Name ?? "No season selected")
                .padding(.horizontal, TVLayout.margin)
                .focusSection()
            }
            if store.episodeLoading {
                TVSkeletonRow(wide: true, count: 5).padding(.horizontal, TVLayout.margin).padding(.vertical, 24)
                ProgressView().padding(.horizontal, TVLayout.margin)
            } else if let error = store.episodeError {
                TVFailure(title: "Episodes couldn’t load.", message: error) { Task { if let api = coordinator.activeAPI { await store.loadEpisodes(api: api) } } }
                    .padding(.horizontal, TVLayout.margin)
            } else if store.episodes.isEmpty {
                TVEmpty(title: "No episodes here yet.", message: "Choose another season, or add episodes to this library.")
                    .padding(.horizontal, TVLayout.margin)
            } else {
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: TVLayout.rowSpacing) {
                        ForEach(store.episodes) { episode in episodeCard(episode) }
                    }
                    .padding(.top, 24).padding(.bottom, 12)
                }
                .contentMargins(.horizontal, TVLayout.margin, for: .scrollContent)
                .scrollClipDisabled()
                .focusSection()
                .accessibilityIdentifier("episodeRow")
            }
        }
    }

    /// A still with the episode's state on it (progress, or a check once watched), then its number and name,
    /// how long it runs or has left, and two lines of its synopsis.
    private func episodeCard(_ episode: MediaItem) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            Button { coordinator.detail(episode) } label: {
                TVArtwork(item: episode.thumbnailItem, backdrop: true, width: 800)
                    .aspectRatio(16.0 / 9, contentMode: .fit)
                    .overlay(alignment: .bottom) {
                        if episode.progress > 0 { TVProgressBar(progress: episode.progress).padding(14) }
                    }
                    .overlay(alignment: .topTrailing) {
                        if watched(episode) {
                            Image(systemName: "checkmark.circle.fill").font(.system(size: 28, weight: .semibold))
                                .foregroundStyle(Color.reelBlue)
                                .background(Circle().fill(Color.tvShadow.opacity(0.55)))
                                .padding(12)
                        }
                    }
            }
            .buttonStyle(TVLiftStyle())
            .accessibilityLabel(episodeHeading(episode))
            .accessibilityValue([TVMetadata.runtime(episode.RunTimeTicks), episode.progress > 0 ? TVMetadata.remaining(episode) : nil,
                                 watched(episode) ? "Watched" : nil].compactMap { $0 }.joined(separator: ", "))
            .accessibilityIdentifier("episode-" + episode.id)
            .accessibilityHint(episode.Overview ?? "")
            VStack(alignment: .leading, spacing: 6) {
                Text(episodeHeading(episode)).font(.system(size: 24, weight: .semibold)).foregroundStyle(Color.reelText).lineLimit(1)
                // One muted line, the same on every Reel client: how long it runs or has left, then Watched.
                let length = episode.progress > 0 ? TVMetadata.remaining(episode) : TVMetadata.runtime(episode.RunTimeTicks)
                let status = [length, watched(episode) ? "Watched" : nil].compactMap { $0 }.joined(separator: "  ")
                if !status.isEmpty { Text(status).font(.system(size: 20)).foregroundStyle(Color.tvMuted).lineLimit(1) }
                if let overview = episode.Overview, !overview.isEmpty {
                    Text(overview).font(.system(size: 20)).foregroundStyle(Color.tvMuted).lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityHidden(true)
        }
        .frame(width: TVLayout.landscapeWidth)
    }

    private func watched(_ episode: MediaItem) -> Bool { episode.itemWatched == true && episode.progress == 0 }

    private func episodeHeading(_ episode: MediaItem) -> String {
        guard let number = episode.IndexNumber, number >= 0 else { return episode.Name }
        return "\(number). \(episode.Name)"
    }

    private func play(_ item: MediaItem, beginning: Bool = false) {
        Task { await coordinator.play(item, sourceID: store.sourceID.isEmpty ? nil : store.sourceID, audio: store.audio, subtitle: store.subtitle, fromBeginning: beginning) }
    }

    private func playRandomEpisode(seriesID: String) async {
        guard !pickingRandomEpisode, let api = coordinator.activeAPI else { return }
        pickingRandomEpisode = true
        defer { pickingRandomEpisode = false }
        if let episode = await TVRandomPicker.pickRandomEpisode(api: api, seriesID: seriesID, loadedEpisodes: store.episodes, excluding: lastRandomEpisodeID) {
            lastRandomEpisodeID = episode.id
            await coordinator.play(episode, fromBeginning: true)
        }
    }

    private func castShelf(_ people: [Person]) -> some View {
        var seen: Set<String> = []
        let unique = people.filter { seen.insert($0.Id).inserted }.prefix(24)
        return TVShelf(title: "Cast & Crew", identifier: "castShelf") {
            ForEach(Array(unique)) { person in
                VStack(alignment: .leading, spacing: 16) {
                    Button { coordinator.openPerson(person) } label: {
                        TVPersonArtwork(person: person, pixels: 360)
                            .aspectRatio(2.0 / 3, contentMode: .fit)
                            .overlay(RoundedRectangle(cornerRadius: TVLayout.artworkRadius, style: .continuous).strokeBorder(Color.tvHairline, lineWidth: 1))
                    }
                    .buttonStyle(TVLiftStyle())
                    .accessibilityLabel(person.Name)
                    .accessibilityValue(person.Role ?? "")
                    .accessibilityIdentifier("person-" + person.Id)

                    VStack(alignment: .leading, spacing: 4) {
                        Text(person.Name)
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(Color.reelText)
                            .lineLimit(1)
                        if let role = person.Role?.trimmingCharacters(in: .whitespacesAndNewlines), !role.isEmpty {
                            Text(role)
                                .font(.system(size: 19))
                                .foregroundStyle(Color.tvMuted)
                                .lineLimit(1)
                        }
                    }
                    .accessibilityHidden(true)
                }
                .frame(width: 200)
            }
        }
    }

    // MARK: Seerr Bridge

    @ViewBuilder private func seerrBridgeActions(_ item: MediaItem) -> some View {
        if seerr.isConnected, let connection = seerr.connection, let seerrDetail {
            let missingSeasons = item.isSeries
                ? TVSeerrHelpers.missingSeasons(jellyfinSeasons: store.seasons, seerrTitle: seerrDetail)
                : []
            let canRequestMissing = !missingSeasons.isEmpty && connection.user.canRequest(.tv)
            let canReportIssue = connection.user.canCreateIssues && (seerrDetail.mediaInfo?.id ?? 0) > 0

            if canRequestMissing || canReportIssue {
                HStack(spacing: 20) {
                    if canRequestMissing {
                        Button {
                            selectedSeerrTitle = seerrDetail
                        } label: {
                            Label(
                                missingSeasons.count == 1
                                    ? "Request 1 missing season on Seerr"
                                    : "Request \(missingSeasons.count) missing seasons on Seerr",
                                systemImage: "sparkles.tv"
                            )
                        }
                        .accessibilityIdentifier("detailRequestMissingSeasons")
                    }
                    if canReportIssue {
                        Button {
                            reportingSeerrIssue = true
                        } label: {
                            Label("Report issue", systemImage: "exclamationmark.bubble")
                        }
                        .accessibilityIdentifier("detailReportIssue")
                    }
                }
                .font(.system(size: 22, weight: .semibold))
                .focusSection()
            }
        }
    }

    private func seerrCollectionShelf(collection: SeerrCollectionDetail, parts: [SeerrTitle]) -> some View {
        let missing = TVSeerrHelpers.missingCollectionParts(in: collection)
        let canRequest = !missing.isEmpty
            && seerr.connection?.user.canRequest(.movie) == true
            && seerr.api?.isSimulatorPreview == false

        return VStack(alignment: .leading, spacing: 14) {
            if let collectionFeedback {
                Text(collectionFeedback)
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(Color.reelBlue)
                    .padding(.horizontal, TVLayout.margin)
            }
            TVShelf(title: "Part of \(collection.name)", identifier: "detailSeerrCollectionShelf") {
                if !missing.isEmpty && seerr.connection?.user.canRequest(.movie) == true {
                    Button(requestingCollection ? "Requesting…" : "Request all missing (\(missing.count))") {
                        Task { await requestMissingCollectionParts(missing, collectionID: collection.id) }
                    }
                    .font(.system(size: 22, weight: .semibold))
                    .disabled(requestingCollection || !canRequest)
                    .accessibilityIdentifier("detailRequestCollection")
                }
            } content: {
                ForEach(parts, id: \.listingID) { part in
                    TVSeerrPosterCard(
                        title: part,
                        width: TVLayout.posterWidth,
                        identifierPrefix: "detailCollection-"
                    ) {
                        selectedSeerrTitle = part
                    }
                }
            }
        }
    }

    private func loadSeerrBridge() async {
        seerrDetail = nil
        seerrRatings = nil
        seerrCollection = nil
        collectionFeedback = nil

        guard seerr.isConnected, let api = seerr.api, let item = store.item, let kind = item.seerrKind else { return }

        let targetTmdbID: Int?
        if item.Type == "Episode" {
            if let seriesID = item.SeriesId, let jellyfinAPI = coordinator.activeAPI,
               let series = try? await jellyfinAPI.item(seriesID) {
                targetTmdbID = series.tmdbID
            } else {
                targetTmdbID = nil
            }
        } else {
            targetTmdbID = item.tmdbID
        }

        guard let tmdbID = targetTmdbID, !Task.isCancelled else { return }

        async let detailTask: SeerrTitle? = try? api.detail(id: tmdbID, kind: kind)
        async let ratingsTask: SeerrCombinedRatings? = item.Type == "Episode" ? nil : (try? api.ratings(id: tmdbID, kind: kind))

        let fetchedDetail = await detailTask
        let fetchedRatings = await ratingsTask
        guard !Task.isCancelled, store.item?.id == item.id else { return }

        seerrDetail = fetchedDetail
        if let fetchedRatings, fetchedRatings.hasAnyRating {
            seerrRatings = fetchedRatings
        }

        if item.Type == "Movie", let colID = fetchedDetail?.collection?.id {
            if let fetchedCollection = try? await api.collection(id: colID),
               !Task.isCancelled, store.item?.id == item.id {
                seerrCollection = fetchedCollection
            }
        }
    }

    private func requestMissingCollectionParts(_ missing: [SeerrTitle], collectionID: Int) async {
        guard !requestingCollection, let api = seerr.api, let user = seerr.connection?.user else { return }
        guard !api.isSimulatorPreview else {
            collectionFeedback = SeerrError.previewProtected.localizedDescription
            return
        }
        requestingCollection = true
        collectionFeedback = nil
        defer { requestingCollection = false }

        var sent = 0
        for movie in missing {
            if (try? await api.create(title: movie, kind: .movie, seasons: [], is4k: false, user: user)) != nil {
                sent += 1
            }
        }
        if sent > 0 {
            collectionFeedback = sent == 1 ? "Requested 1 missing movie on Seerr." : "Requested \(sent) missing movies on Seerr."
            await seerr.refreshPendingCount()
            if let updated = try? await api.collection(id: collectionID) {
                seerrCollection = updated
            }
        }
    }
}
