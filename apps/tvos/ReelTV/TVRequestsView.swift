import Foundation
import Observation
import SwiftUI

// MARK: - Studio Mode & Filter Models

enum TVSeerrMode: String, CaseIterable, Hashable, Identifiable, Sendable {
    case discover
    case movies
    case series
    case upcoming
    case genres
    case hubs
    case myRequests
    case manage
    case issues

    var id: String { rawValue }

    var label: String {
        switch self {
        case .discover: "Discover"
        case .movies: "Movies"
        case .series: "Series"
        case .upcoming: "Upcoming"
        case .genres: "Genres"
        case .hubs: "Studios & Networks"
        case .myRequests: "My requests"
        case .manage: "Manage"
        case .issues: "Issues"
        }
    }

    var symbol: String {
        switch self {
        case .discover: "sparkles"
        case .movies: "film"
        case .series: "tv"
        case .upcoming: "calendar"
        case .genres: "square.grid.2x2"
        case .hubs: "building.2"
        case .myRequests: "clock"
        case .manage: "tray.full"
        case .issues: "exclamationmark.bubble"
        }
    }

    static func visibleModes(for user: SeerrUser) -> [TVSeerrMode] {
        var modes: [TVSeerrMode] = [.discover, .movies, .series, .upcoming, .genres, .hubs, .myRequests]
        if user.canManageRequests { modes.append(.manage) }
        if user.canViewIssues { modes.append(.issues) }
        return modes
    }
}

enum TVSeerrAuthMethod: String, CaseIterable, Identifiable, Sendable {
    case jellyfin
    case local
    case apiKey

    var id: String { rawValue }

    var label: String {
        switch self {
        case .jellyfin: "Jellyfin account"
        case .local: "Email & password"
        case .apiKey: "API key"
        }
    }
}

enum TVSeerrAdminFilter: String, CaseIterable, Identifiable, Sendable {
    case pending
    case approved
    case processing
    case failed
    case available
    case all

    var id: String { rawValue }

    var label: String {
        switch self {
        case .pending: "Pending"
        case .approved: "Approved"
        case .processing: "Processing"
        case .failed: "Failed"
        case .available: "Available"
        case .all: "All"
        }
    }
}

enum TVSeerrIssueFilter: String, CaseIterable, Identifiable, Sendable {
    case open
    case resolved
    case all

    var id: String { rawValue }

    var label: String {
        switch self {
        case .open: "Open"
        case .resolved: "Resolved"
        case .all: "All"
        }
    }
}

// MARK: - Studio Browse Store

@MainActor @Observable final class TVSeerrBrowseStore {
    // Discover rails
    private(set) var trending: [SeerrTitle] = []
    private(set) var popularMovies: [SeerrTitle] = []
    private(set) var popularSeries: [SeerrTitle] = []
    private(set) var upcomingMovies: [SeerrTitle] = []
    private(set) var upcomingTV: [SeerrTitle] = []
    private(set) var watchlist: [SeerrTitle] = []

    // Search & mode catalog
    private(set) var titles: [SeerrTitle] = []
    private(set) var catalogPage = 1
    private(set) var catalogTotalPages = 1
    private(set) var loadingMore = false

    // Genres
    private(set) var movieGenres: [SeerrGenreSliderItem] = []
    private(set) var tvGenres: [SeerrGenreSliderItem] = []

    // Requests, Admin Queue & Issues
    private(set) var myRequests: [SeerrRequest] = []
    private(set) var managedRequests: [SeerrRequest] = []
    private(set) var issues: [SeerrIssue] = []
    private(set) var requestTitles: [String: SeerrTitle] = [:]
    private(set) var quota: SeerrQuota?

    // Lifecycle & action feedback
    private(set) var loading = false
    private(set) var error: String?
    private(set) var cancellingID: Int?
    private(set) var adminActionID: Int?
    private(set) var issueActionID: Int?
    var feedback: String?

    @ObservationIgnored private var generation = UUID()

    func loadDiscover(api: SeerrAPI, user: SeerrUser) async {
        let current = UUID()
        generation = current
        loading = true
        error = nil
        defer { if generation == current { loading = false } }

        async let trendingTask: SeerrResults = api.browse(query: "", page: 1)
        async let moviesTask: SeerrResults? = try? api.discoverMovies(page: 1)
        async let seriesTask: SeerrResults? = try? api.discoverTV(page: 1)
        async let upcomingMoviesTask: SeerrResults? = try? api.discoverUpcomingMovies(page: 1)
        async let upcomingTVTask: SeerrResults? = try? api.discoverUpcomingTV(page: 1)
        async let watchlistTask: SeerrResults? = try? api.discoverWatchlist(page: 1)
        async let requestsTask: SeerrRequestResults? = try? api.myRequests(userID: user.id)
        async let quotaTask: SeerrQuota? = try? api.quota(userID: user.id)

        do {
            let fetchedTrending = try await trendingTask
            let fetchedMovies = await moviesTask
            let fetchedSeries = await seriesTask
            let fetchedUpcomingMovies = await upcomingMoviesTask
            let fetchedUpcomingTV = await upcomingTVTask
            let fetchedWatchlist = await watchlistTask
            let fetchedRequests = await requestsTask
            let fetchedQuota = await quotaTask
            try Task.checkCancellation()
            guard generation == current else { return }

            trending = fetchedTrending.results.filter { $0.kind != nil }
            popularMovies = fetchedMovies?.results ?? []
            popularSeries = fetchedSeries?.results ?? []
            upcomingMovies = fetchedUpcomingMovies?.results ?? []
            upcomingTV = fetchedUpcomingTV?.results ?? []
            watchlist = (fetchedWatchlist?.results ?? []).filter { $0.kind != nil }
            myRequests = fetchedRequests?.results ?? []
            quota = fetchedQuota

            await resolveTitles(for: myRequests, api: api, generation: current)
        } catch is CancellationError {
        } catch {
            if generation == current {
                self.error = error.localizedDescription
            }
        }
    }

    func loadSearch(api: SeerrAPI, query: String, page: Int = 1, append: Bool = false) async {
        let current = append ? generation : UUID()
        if !append {
            generation = current
            loading = true
            error = nil
        } else {
            guard !loadingMore else { return }
            loadingMore = true
        }
        defer {
            if generation == current {
                loading = false
                loadingMore = false
            }
        }

        do {
            let results = try await api.browse(query: query, page: page)
            try Task.checkCancellation()
            guard generation == current else { return }
            let filtered = results.results.filter { $0.kind != nil }
            catalogPage = results.page
            catalogTotalPages = max(1, results.totalPages)
            if append {
                titles.append(contentsOf: filtered)
            } else {
                titles = filtered
            }
        } catch is CancellationError {
        } catch {
            if generation == current {
                self.error = error.localizedDescription
            }
        }
    }

    func loadCatalog(
        api: SeerrAPI,
        mode: TVSeerrMode,
        filter: SeerrDiscoverFilter,
        page: Int = 1,
        append: Bool = false
    ) async {
        let current = append ? generation : UUID()
        if !append {
            generation = current
            loading = true
            error = nil
        } else {
            guard !loadingMore else { return }
            loadingMore = true
        }
        defer {
            if generation == current {
                loading = false
                loadingMore = false
            }
        }

        do {
            switch mode {
            case .movies:
                let results = try await api.discoverMovies(page: page, filter: filter)
                try Task.checkCancellation()
                guard generation == current else { return }
                catalogPage = results.page
                catalogTotalPages = max(1, results.totalPages)
                if append { titles.append(contentsOf: results.results) } else { titles = results.results }
            case .series:
                let results = try await api.discoverTV(page: page, filter: filter)
                try Task.checkCancellation()
                guard generation == current else { return }
                catalogPage = results.page
                catalogTotalPages = max(1, results.totalPages)
                if append { titles.append(contentsOf: results.results) } else { titles = results.results }
            case .upcoming:
                async let moviesTask = api.discoverUpcomingMovies(page: page)
                async let tvTask = api.discoverUpcomingTV(page: page)
                let movies = try await moviesTask
                let tv = try await tvTask
                try Task.checkCancellation()
                guard generation == current else { return }
                catalogPage = page
                catalogTotalPages = max(1, max(movies.totalPages, tv.totalPages))
                if append {
                    upcomingMovies.append(contentsOf: movies.results)
                    upcomingTV.append(contentsOf: tv.results)
                } else {
                    upcomingMovies = movies.results
                    upcomingTV = tv.results
                }
            default:
                break
            }
        } catch is CancellationError {
        } catch {
            if generation == current {
                self.error = error.localizedDescription
            }
        }
    }

    func loadGenres(api: SeerrAPI) async {
        let current = UUID()
        generation = current
        loading = true
        error = nil
        defer { if generation == current { loading = false } }

        async let movieTask = api.genreSliders(kind: .movie)
        async let tvTask = api.genreSliders(kind: .tv)
        do {
            let movies = try await movieTask
            let tv = try await tvTask
            try Task.checkCancellation()
            guard generation == current else { return }
            movieGenres = movies
            tvGenres = tv
        } catch is CancellationError {
        } catch {
            if generation == current {
                self.error = error.localizedDescription
            }
        }
    }

    func loadMyRequests(api: SeerrAPI, user: SeerrUser) async {
        let current = UUID()
        generation = current
        loading = true
        error = nil
        defer { if generation == current { loading = false } }

        async let requestsTask = api.myRequests(userID: user.id)
        async let quotaTask: SeerrQuota? = try? api.quota(userID: user.id)
        do {
            let results = try await requestsTask
            let fetchedQuota = await quotaTask
            try Task.checkCancellation()
            guard generation == current else { return }
            myRequests = results.results
            quota = fetchedQuota
            await resolveTitles(for: myRequests, api: api, generation: current)
        } catch is CancellationError {
        } catch {
            if generation == current {
                self.error = error.localizedDescription
            }
        }
    }

    func loadManagedRequests(api: SeerrAPI, filter: TVSeerrAdminFilter) async {
        let current = UUID()
        generation = current
        loading = true
        error = nil
        defer { if generation == current { loading = false } }

        do {
            let results = try await api.allRequests(filter: filter.rawValue, skip: 0, take: 30)
            try Task.checkCancellation()
            guard generation == current else { return }
            managedRequests = results.results
            await resolveTitles(for: managedRequests, api: api, generation: current)
        } catch is CancellationError {
        } catch {
            if generation == current {
                self.error = error.localizedDescription
            }
        }
    }

    func loadIssues(api: SeerrAPI, filter: TVSeerrIssueFilter) async {
        let current = UUID()
        generation = current
        loading = true
        error = nil
        defer { if generation == current { loading = false } }

        do {
            let results = try await api.issues(filter: filter.rawValue, skip: 0, take: 30)
            try Task.checkCancellation()
            guard generation == current else { return }
            issues = results.results
            await resolveIssueTitles(for: issues, api: api, generation: current)
        } catch is CancellationError {
        } catch {
            if generation == current {
                self.error = error.localizedDescription
            }
        }
    }

    func title(for request: SeerrRequest) -> SeerrTitle? {
        guard let tmdbID = request.media?.tmdbId, let kind = request.kind else { return nil }
        return requestTitles["\(kind.rawValue)-\(tmdbID)"]
    }

    func title(for issue: SeerrIssue) -> SeerrTitle? {
        guard let tmdbID = issue.media?.tmdbId, let kind = issue.media?.mediaType else { return nil }
        return requestTitles["\(kind.rawValue)-\(tmdbID)"]
    }

    func cancelRequest(_ request: SeerrRequest, api: SeerrAPI, user: SeerrUser, seerr: SeerrStore) async {
        guard cancellingID == nil, user.canCancel(request) else { return }
        guard !api.isSimulatorPreview else {
            feedback = SeerrError.previewProtected.localizedDescription
            return
        }
        cancellingID = request.id
        feedback = nil
        defer { cancellingID = nil }
        do {
            try await api.cancel(request, user: user)
            myRequests.removeAll { $0.id == request.id }
            managedRequests.removeAll { $0.id == request.id }
            feedback = "Request cancelled."
            await seerr.refreshPendingCount()
        } catch {
            feedback = error.localizedDescription
        }
    }

    func approveRequest(_ request: SeerrRequest, api: SeerrAPI, user: SeerrUser, seerr: SeerrStore) async {
        guard adminActionID == nil, user.canApproveOrDecline(request) else { return }
        guard !api.isSimulatorPreview else {
            feedback = SeerrError.previewProtected.localizedDescription
            return
        }
        adminActionID = request.id
        feedback = nil
        defer { adminActionID = nil }
        do {
            let updated = try await api.approve(request, user: user)
            replaceRequest(updated)
            feedback = "Request approved."
            await seerr.refreshPendingCount()
        } catch {
            feedback = error.localizedDescription
        }
    }

    func declineRequest(_ request: SeerrRequest, api: SeerrAPI, user: SeerrUser, seerr: SeerrStore) async {
        guard adminActionID == nil, user.canApproveOrDecline(request) else { return }
        guard !api.isSimulatorPreview else {
            feedback = SeerrError.previewProtected.localizedDescription
            return
        }
        adminActionID = request.id
        feedback = nil
        defer { adminActionID = nil }
        do {
            let updated = try await api.decline(request, user: user)
            replaceRequest(updated)
            feedback = "Request declined."
            await seerr.refreshPendingCount()
        } catch {
            feedback = error.localizedDescription
        }
    }

    func retryRequest(_ request: SeerrRequest, api: SeerrAPI, user: SeerrUser) async {
        guard adminActionID == nil, user.canRetry(request) else { return }
        guard !api.isSimulatorPreview else {
            feedback = SeerrError.previewProtected.localizedDescription
            return
        }
        adminActionID = request.id
        feedback = nil
        defer { adminActionID = nil }
        do {
            let updated = try await api.retry(request, user: user)
            replaceRequest(updated)
            feedback = "Request sent to retry."
        } catch {
            feedback = error.localizedDescription
        }
    }

    func toggleIssueResolved(_ issue: SeerrIssue, api: SeerrAPI, user: SeerrUser) async {
        guard issueActionID == nil, user.canManageIssues else { return }
        guard !api.isSimulatorPreview else {
            feedback = SeerrError.previewProtected.localizedDescription
            return
        }
        issueActionID = issue.id
        feedback = nil
        defer { issueActionID = nil }
        do {
            let resolve = issue.isOpen
            let updated = try await api.setIssueResolved(issueID: issue.id, resolved: resolve, user: user)
            replaceIssue(updated)
            feedback = resolve ? "Issue marked resolved." : "Issue reopened."
        } catch {
            feedback = error.localizedDescription
        }
    }

    func commentOnIssue(_ issue: SeerrIssue, message: String, api: SeerrAPI) async -> Bool {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard issueActionID == nil, !trimmed.isEmpty else { return false }
        guard !api.isSimulatorPreview else {
            feedback = SeerrError.previewProtected.localizedDescription
            return false
        }
        issueActionID = issue.id
        feedback = nil
        defer { issueActionID = nil }
        do {
            let updated = try await api.commentIssue(issueID: issue.id, message: trimmed)
            replaceIssue(updated)
            feedback = "Comment added."
            return true
        } catch {
            feedback = error.localizedDescription
            return false
        }
    }

    func cancel() {
        generation = UUID()
        loading = false
        loadingMore = false
    }

    private func replaceRequest(_ updated: SeerrRequest) {
        if let index = managedRequests.firstIndex(where: { $0.id == updated.id }) {
            managedRequests[index] = updated
        }
        if let index = myRequests.firstIndex(where: { $0.id == updated.id }) {
            myRequests[index] = updated
        }
    }

    private func replaceIssue(_ updated: SeerrIssue) {
        if let index = issues.firstIndex(where: { $0.id == updated.id }) {
            issues[index] = updated
        }
    }

    private func resolveTitles(for requests: [SeerrRequest], api: SeerrAPI, generation current: UUID) async {
        var seen: Set<String> = []
        let unresolved = requests.prefix(20).compactMap { request -> (String, Int, SeerrMediaKind)? in
            guard let tmdbID = request.media?.tmdbId, let kind = request.kind else { return nil }
            let key = "\(kind.rawValue)-\(tmdbID)"
            guard requestTitles[key] == nil, seen.insert(key).inserted else { return nil }
            return (key, tmdbID, kind)
        }
        await fetchTitleMap(unresolved, api: api, generation: current)
    }

    private func resolveIssueTitles(for issues: [SeerrIssue], api: SeerrAPI, generation current: UUID) async {
        var seen: Set<String> = []
        let unresolved = issues.prefix(20).compactMap { issue -> (String, Int, SeerrMediaKind)? in
            guard let tmdbID = issue.media?.tmdbId, let kind = issue.media?.mediaType else { return nil }
            let key = "\(kind.rawValue)-\(tmdbID)"
            guard requestTitles[key] == nil, seen.insert(key).inserted else { return nil }
            return (key, tmdbID, kind)
        }
        await fetchTitleMap(unresolved, api: api, generation: current)
    }

    private func fetchTitleMap(_ unresolved: [(String, Int, SeerrMediaKind)], api: SeerrAPI, generation current: UUID) async {
        guard !unresolved.isEmpty else { return }
        let resolved = await withTaskGroup(of: (String, SeerrTitle?).self) { group in
            for (key, tmdbID, kind) in unresolved {
                group.addTask {
                    let detail = try? await api.detail(id: tmdbID, kind: kind)
                    return (key, detail)
                }
            }
            var map: [String: SeerrTitle] = [:]
            for await (key, detail) in group {
                if let detail { map[key] = detail }
            }
            return map
        }
        guard !Task.isCancelled, generation == current else { return }
        for (key, detail) in resolved { requestTitles[key] = detail }
    }
}

// MARK: - 10-Foot Seerr Studio Root View

struct TVRequestsView: View {
    @Environment(TVCoordinator.self) private var coordinator
    @Environment(SeerrStore.self) private var seerr
    @State private var browse = TVSeerrBrowseStore()
    @State private var mode: TVSeerrMode = .discover
    @State private var searchText = ""
    @State private var hideAvailable = false
    @State private var discoverFilter = SeerrDiscoverFilter()
    @State private var adminFilter: TVSeerrAdminFilter = .pending
    @State private var issueFilter: TVSeerrIssueFilter = .open
    @State private var heroIndex = 0
    @State private var refresh = 0
    @State private var selectedTitle: SeerrTitle?
    @State private var selectedCatalog: TVSeerrCatalogSource?
    @State private var commentingIssue: SeerrIssue?
    @State private var confirmDisconnect = false

    private var trimmedQuery: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var heroPool: [SeerrTitle] {
        let candidates = TVSeerrHelpers.filterTitles(browse.trending, hideAvailable: hideAvailable)
            .filter { $0.backdropPath != nil }
        if !candidates.isEmpty { return Array(candidates.prefix(6)) }
        if let fallback = TVSeerrHelpers.heroCandidate(
            trending: browse.trending,
            movies: browse.popularMovies,
            series: browse.popularSeries,
            hideAvailable: hideAvailable
        ) {
            return [fallback]
        }
        return []
    }

    private var activeHero: SeerrTitle? {
        guard !heroPool.isEmpty else { return nil }
        return heroPool[heroIndex % heroPool.count]
    }

    var body: some View {
        Group {
            if let connection = seerr.connection, let api = seerr.api {
                connectedView(connection: connection, api: api)
            } else {
                TVSeerrConnectView(initialQuery: trimmedQuery)
            }
        }
        .background(Color.reelBackground.ignoresSafeArea())
        .onAppear { consumePendingQuery() }
        .onChange(of: coordinator.pendingSeerrQuery) { _, _ in consumePendingQuery() }
    }

    private func consumePendingQuery() {
        if let pending = coordinator.pendingSeerrQuery?.trimmingCharacters(in: .whitespacesAndNewlines), !pending.isEmpty {
            searchText = pending
            coordinator.pendingSeerrQuery = nil
        }
    }

    private func connectedView(connection: SeerrConnection, api: SeerrAPI) -> some View {
        let visibleModes = TVSeerrMode.visibleModes(for: connection.user)
        let loadKey = "\(connection.server.absoluteString)|\(connection.user.id)|\(mode.rawValue)|\(trimmedQuery)|\(discoverFilter.hashValue)|\(adminFilter.rawValue)|\(issueFilter.rawValue)|\(refresh)"

        return ScrollView {
            VStack(alignment: .leading, spacing: 34) {
                header(connection: connection, api: api)
                modeBar(visibleModes: visibleModes)
                searchRow

                if api.isSimulatorPreview {
                    Label(SeerrError.previewProtected.localizedDescription, systemImage: "lock")
                        .font(.system(size: 22))
                        .foregroundStyle(Color.tvMuted)
                        .accessibilityIdentifier("seerrPreviewNotice")
                }

                if let feedback = browse.feedback {
                    Text(feedback)
                        .font(.system(size: 23, weight: .medium))
                        .foregroundStyle(Color.reelBlue)
                        .accessibilityIdentifier("seerrFeedback")
                }

                if !trimmedQuery.isEmpty {
                    searchResultsSection(api: api)
                } else {
                    switch mode {
                    case .discover:
                        discoverSection(api: api, user: connection.user)
                    case .movies:
                        filteredCatalogSection(kind: .movie, api: api)
                    case .series:
                        filteredCatalogSection(kind: .tv, api: api)
                    case .upcoming:
                        upcomingSection(api: api)
                    case .genres:
                        genresSection
                    case .hubs:
                        hubsSection
                    case .myRequests:
                        myRequestsSection(api: api, user: connection.user)
                    case .manage:
                        manageQueueSection(api: api, user: connection.user)
                    case .issues:
                        issuesHubSection(api: api, user: connection.user)
                    }
                }
            }
            .padding(.horizontal, TVLayout.margin)
            .padding(.top, 40)
            .padding(.bottom, 90)
        }
        .scrollClipDisabled()
        .ignoresSafeArea(edges: .horizontal)
        .onDisappear { browse.cancel() }
        .onChange(of: connection.user.permissions) { _, _ in
            if !visibleModes.contains(mode) { mode = .discover }
        }
        .task(id: loadKey) {
            if !trimmedQuery.isEmpty {
                do { try await Task.sleep(for: .milliseconds(320)) } catch { return }
                await browse.loadSearch(api: api, query: trimmedQuery, page: 1, append: false)
                return
            }
            switch mode {
            case .discover:
                await browse.loadDiscover(api: api, user: connection.user)
                await seerr.refreshPendingCount()
            case .movies, .series, .upcoming:
                await browse.loadCatalog(api: api, mode: mode, filter: discoverFilter, page: 1, append: false)
            case .genres:
                await browse.loadGenres(api: api)
            case .hubs:
                break
            case .myRequests:
                await browse.loadMyRequests(api: api, user: connection.user)
            case .manage:
                await browse.loadManagedRequests(api: api, filter: adminFilter)
                await seerr.refreshPendingCount()
            case .issues:
                await browse.loadIssues(api: api, filter: issueFilter)
            }
        }
        .fullScreenCover(item: $selectedTitle, onDismiss: {
            refresh += 1
            Task { await seerr.refreshPendingCount() }
        }) { title in
            TVSeerrDetailModal(initialTitle: title, api: api, user: connection.user)
        }
        .fullScreenCover(item: $selectedCatalog, onDismiss: {
            refresh += 1
        }) { source in
            TVSeerrCatalogModal(source: source, api: api, user: connection.user)
        }
        .fullScreenCover(item: $commentingIssue) { issue in
            TVSeerrIssueCommentSheet(
                issue: issue,
                titleName: browse.title(for: issue)?.displayTitle ?? "Issue #\(issue.id)",
                api: api
            ) { text in
                await browse.commentOnIssue(issue, message: text, api: api)
            }
        }
        .tint(Color.reelText)
        .confirmationDialog("Disconnect Seerr?", isPresented: $confirmDisconnect, titleVisibility: .visible) {
            Button("Disconnect", role: .destructive) {
                try? seerr.disconnect()
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("This removes your saved Seerr connection from this Apple TV.")
        }
        .tint(nil)
    }

    // MARK: Header, Mode Bar & Search

    private func header(connection: SeerrConnection, api: SeerrAPI) -> some View {
        HStack(alignment: .center, spacing: 28) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Requests")
                    .font(.system(size: 52, weight: .bold))
                    .tracking(-0.6)
                    .accessibilityIdentifier("requestsTitle")
                Text(headerSubtitle(connection: connection))
                    .font(.system(size: 24))
                    .foregroundStyle(Color.tvMuted)
            }
            Spacer()
            HStack(spacing: 18) {
                Button {
                    hideAvailable.toggle()
                } label: {
                    Label("Hide available", systemImage: hideAvailable ? "checkmark.circle.fill" : "eye.slash")
                }
                .buttonStyle(TVChipStyle(selected: hideAvailable))
                .accessibilityIdentifier("seerrHideAvailable")

                Button(browse.loading ? "Loading…" : "Refresh") { refresh += 1 }
                    .disabled(browse.loading)
                    .accessibilityIdentifier("seerrRefresh")

                Button("Disconnect") { confirmDisconnect = true }
                    .accessibilityIdentifier("seerrDisconnect")
            }
            .font(.system(size: 22, weight: .semibold))
        }
        .focusSection()
    }

    private func headerSubtitle(connection: SeerrConnection) -> String {
        var parts = [connection.user.name, connection.server.host ?? connection.server.absoluteString]
        if let quota = browse.quota {
            if let remaining = quota.movie.remaining, let limit = quota.movie.limit {
                parts.append("Movies: \(remaining)/\(limit) left")
            }
            if let remaining = quota.tv.remaining, let limit = quota.tv.limit {
                parts.append("Series: \(remaining)/\(limit) left")
            }
        }
        return parts.joined(separator: " · ")
    }

    private func modeBar(visibleModes: [TVSeerrMode]) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 18) {
                ForEach(visibleModes) { item in
                    let isSelected = trimmedQuery.isEmpty && mode == item
                    Button {
                        if !searchText.isEmpty { searchText = "" }
                        if mode != item {
                            mode = item
                            discoverFilter = SeerrDiscoverFilter()
                        }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: item.symbol)
                            Text(item.label)
                            if item == .manage && seerr.pendingCount > 0 {
                                Text("\(seerr.pendingCount)")
                                    .font(.system(size: 18, weight: .bold))
                                    .foregroundStyle(Color.reelBackground)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 3)
                                    .background(Color.reelBlue, in: Capsule())
                            }
                        }
                    }
                    .buttonStyle(TVChipStyle(selected: isSelected))
                    .accessibilityIdentifier("seerrMode-\(item.rawValue)")
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .padding(.vertical, 12)
        }
        .scrollClipDisabled()
        .font(.system(size: 23, weight: .semibold))
        .focusSection()
    }

    private var searchRow: some View {
        HStack(spacing: 20) {
            TextField("Search movies and series to request", text: $searchText)
                .frame(maxWidth: 1120)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityIdentifier("seerrSearch")
            if !trimmedQuery.isEmpty {
                Button("Clear search") { searchText = "" }
                    .font(.system(size: 22, weight: .semibold))
                    .accessibilityIdentifier("seerrClearSearch")
            }
        }
        .focusSection()
    }

    // MARK: Discover Mode (Hero + Curated Horizontal Rails)

    @ViewBuilder private func discoverSection(api: SeerrAPI, user: SeerrUser) -> some View {
        let trending = TVSeerrHelpers.filterTitles(browse.trending, hideAvailable: hideAvailable)
        let movies = TVSeerrHelpers.filterTitles(browse.popularMovies, hideAvailable: hideAvailable)
        let series = TVSeerrHelpers.filterTitles(browse.popularSeries, hideAvailable: hideAvailable)
        let comingSoon = TVSeerrHelpers.mergedUpcoming(movies: browse.upcomingMovies, series: browse.upcomingTV, hideAvailable: hideAvailable)
        let watchlist = TVSeerrHelpers.filterTitles(browse.watchlist, hideAvailable: hideAvailable)

        if browse.loading && trending.isEmpty && movies.isEmpty && series.isEmpty {
            TVSkeletonGrid(wide: false)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Loading Seerr titles.")
                .accessibilityIdentifier("seerrLoading")
        } else if let error = browse.error, trending.isEmpty && movies.isEmpty && series.isEmpty {
            TVFailure(title: "Requests couldn’t load.", message: error) { refresh += 1 }
        } else {
            if let hero = activeHero {
                heroBanner(hero)
            }

            if !trending.isEmpty {
                titleShelf(title: "Trending Now", identifier: "seerrTrendingRail", items: trending)
            }
            if !movies.isEmpty {
                titleShelf(title: "Popular Movies", identifier: "seerrPopularMoviesRail", items: movies)
            }
            if !series.isEmpty {
                titleShelf(title: "Popular Series", identifier: "seerrPopularSeriesRail", items: series)
            }
            if !comingSoon.isEmpty {
                titleShelf(title: "Coming Soon", identifier: "seerrComingSoonRail", items: comingSoon, showCountdown: true)
            }
            if !watchlist.isEmpty {
                titleShelf(title: "Your Watchlist", identifier: "seerrWatchlistRail", items: watchlist)
            }
            if !browse.myRequests.isEmpty {
                requestsShelf(api: api, user: user)
            }
            if trending.isEmpty && movies.isEmpty && series.isEmpty && comingSoon.isEmpty && watchlist.isEmpty {
                TVEmpty(
                    title: hideAvailable ? "Everything here is already in your library." : "No matching titles.",
                    message: hideAvailable ? "Turn off Hide available to browse available titles again." : "Trending titles will appear here when Seerr returns them.",
                    symbol: "sparkles.tv"
                )
            }
        }
    }

    private func heroBanner(_ hero: SeerrTitle) -> some View {
        let badge = TVSeerrHelpers.primaryStatusBadge(for: hero)
        let has4k = TVSeerrHelpers.has4kBadge(for: hero)
        let countdown = hero.releaseCountdown()

        return ZStack(alignment: .bottomLeading) {
            TVRemoteArtwork(
                url: SeerrTitle.posterURL(hero.backdropPath ?? hero.posterPath, backdrop: hero.backdropPath != nil),
                pixels: 1920,
                fallbackSymbol: hero.kind == .tv ? "tv" : "film"
            )
            .frame(maxWidth: .infinity)
            .frame(height: 470)
            .clipped()

            LinearGradient(
                stops: [
                    .init(color: Color.reelBackground.opacity(0.95), location: 0),
                    .init(color: Color.reelBackground.opacity(0.72), location: 0.45),
                    .init(color: Color.reelBackground.opacity(0.15), location: 1)
                ],
                startPoint: .leading,
                endPoint: .trailing
            )
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0.3),
                    .init(color: Color.reelBackground.opacity(0.88), location: 0.96)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    Text("Featured on Seerr")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(Color.reelBlue)
                    if let badge {
                        TVSeerrStatusPill(label: badge.label, statusCode: badge.statusCode)
                    }
                    if has4k {
                        TVSeerr4KPill()
                    }
                    if let countdown {
                        TVSeerrCountdownPill(text: countdown)
                    }
                }

                Text(hero.displayTitle)
                    .font(.system(size: 52, weight: .bold))
                    .tracking(-0.8)
                    .lineLimit(2)
                    .foregroundStyle(Color.reelText)
                    .accessibilityIdentifier("seerrHeroTitle")

                HStack(spacing: 18) {
                    if let label = hero.kind?.label { Text(label) }
                    if !hero.year.isEmpty { Text(hero.year) }
                    if let score = hero.voteAverage, score > 0 {
                        HStack(spacing: 6) {
                            Image(systemName: "star.fill")
                                .font(.system(size: 18))
                                .foregroundStyle(Color.tvStar)
                            Text(String(format: "%.1f", score))
                                .foregroundStyle(Color.reelText)
                        }
                    }
                }
                .font(.system(size: 23, weight: .medium))
                .foregroundStyle(Color.tvMuted)

                if let overview = hero.overview?.trimmingCharacters(in: .whitespacesAndNewlines), !overview.isEmpty {
                    Text(overview)
                        .font(.system(size: 24))
                        .foregroundStyle(Color.reelText.opacity(0.84))
                        .lineLimit(2)
                        .frame(maxWidth: 940, alignment: .leading)
                }

                HStack(spacing: 20) {
                    Button {
                        selectedTitle = hero
                    } label: {
                        Label(
                            TVSeerrHelpers.isAvailableInLibrary(hero.mediaInfo) ? "View details" : "Details & request",
                            systemImage: "sparkles"
                        )
                    }
                    .accessibilityIdentifier("seerrHeroDetails")

                    if heroPool.count > 1 {
                        Button {
                            heroIndex = (heroIndex + 1) % heroPool.count
                        } label: {
                            Label("Next spotlight", systemImage: "arrow.right")
                        }
                        .accessibilityIdentifier("seerrHeroNext")
                    }
                }
                .font(.system(size: 24, weight: .semibold))
                .padding(.top, 8)
                .focusSection()
            }
            .padding(44)
        }
        .frame(height: 470)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color.tvHairline, lineWidth: 1))
        .accessibilityIdentifier("seerrHeroBanner")
    }

    private func titleShelf(title: String, identifier: String, items: [SeerrTitle], showCountdown: Bool = false) -> some View {
        TVShelf(title: title, identifier: identifier) {
            ForEach(items.prefix(20), id: \.listingID) { item in
                TVSeerrPosterCard(
                    title: item,
                    width: TVLayout.posterWidth,
                    showCountdown: showCountdown
                ) {
                    selectedTitle = item
                }
            }
        }
        .padding(.horizontal, -TVLayout.margin)
    }

    private func requestsShelf(api: SeerrAPI, user: SeerrUser) -> some View {
        TVShelf(title: "Your requests", identifier: "seerrMyRequests") {
            ForEach(browse.myRequests) { request in
                let detail = browse.title(for: request)
                let label = detail?.displayTitle ?? (request.kind?.label ?? "Title")
                let downloads = request.media?.activeDownloads ?? []
                VStack(alignment: .leading, spacing: 14) {
                    Button {
                        if let detail { selectedTitle = detail }
                    } label: {
                        TVRemoteArtwork(
                            url: SeerrTitle.posterURL(detail?.backdropPath ?? detail?.posterPath, backdrop: detail?.backdropPath != nil),
                            pixels: 640,
                            fallbackSymbol: request.kind == .tv ? "tv" : "film"
                        )
                        .aspectRatio(16.0 / 9, contentMode: .fit)
                        .overlay(alignment: .topTrailing) {
                            HStack(spacing: 8) {
                                if request.is4k == true { TVSeerr4KPill() }
                                TVSeerrStatusPill(label: request.statusLabel, statusCode: request.media?.status(is4k: request.is4k == true) ?? 2)
                            }
                            .padding(12)
                        }
                    }
                    .buttonStyle(TVLiftStyle())
                    .accessibilityIdentifier("seerrRequest-\(request.id)")

                    VStack(alignment: .leading, spacing: 4) {
                        Text(label)
                            .font(.system(size: 24, weight: .semibold))
                            .foregroundStyle(Color.reelText)
                            .lineLimit(1)
                        Text([request.kind?.label, request.is4k == true ? "4K" : nil, request.statusLabel].compactMap { $0 }.joined(separator: " · "))
                            .font(.system(size: 20))
                            .foregroundStyle(Color.tvMuted)
                            .lineLimit(1)
                    }

                    if !downloads.isEmpty {
                        TVSeerrDownloadProgressList(downloads: downloads, compact: true)
                    }

                    if user.canCancel(request) {
                        Button(browse.cancellingID == request.id ? "Cancelling…" : "Cancel request") {
                            Task { await browse.cancelRequest(request, api: api, user: user, seerr: seerr) }
                        }
                        .font(.system(size: 20, weight: .semibold))
                        .disabled(browse.cancellingID != nil || api.isSimulatorPreview)
                        .accessibilityIdentifier("cancelSeerrRequest-\(request.id)")
                    }
                }
                .frame(width: 380)
            }
        }
        .padding(.horizontal, -TVLayout.margin)
    }

    // MARK: Movies & Series Filtered Catalog

    @ViewBuilder private func filteredCatalogSection(kind: SeerrMediaKind, api: SeerrAPI) -> some View {
        let displayed = TVSeerrHelpers.filterTitles(browse.titles, hideAvailable: hideAvailable)
        VStack(alignment: .leading, spacing: 26) {
            HStack(spacing: 20) {
                Menu("Sort: " + discoverFilter.sortBy.label) {
                    ForEach(SeerrDiscoverSort.choices(for: kind)) { choice in
                        Button(choice.label) { discoverFilter.sortBy = choice }
                    }
                }
                .accessibilityIdentifier("seerrDiscoverSort")

                Menu("Rating: " + (discoverFilter.minRating.map { String(format: "%.0f+", $0) } ?? "Any")) {
                    Button("Any rating") { discoverFilter.minRating = nil }
                    Button("7+ rating") { discoverFilter.minRating = 7.0 }
                    Button("8+ rating") { discoverFilter.minRating = 8.0 }
                }
                .accessibilityIdentifier("seerrDiscoverRating")

                Menu("Year: " + (discoverFilter.yearFrom.map { "\($0)+" } ?? "Any")) {
                    Button("Any year") { discoverFilter.yearFrom = nil }
                    Button("2025 or newer") { discoverFilter.yearFrom = 2025 }
                    Button("2020 or newer") { discoverFilter.yearFrom = 2020 }
                    Button("2010 or newer") { discoverFilter.yearFrom = 2010 }
                }
                .accessibilityIdentifier("seerrDiscoverYear")

                if discoverFilter.isActive {
                    Button("Reset filters") { discoverFilter = SeerrDiscoverFilter() }
                        .accessibilityIdentifier("seerrResetFilters")
                }
            }
            .font(.system(size: 22, weight: .semibold))
            .focusSection()

            catalogGrid(
                heading: kind == .movie ? "Discover Movies" : "Discover Series",
                items: displayed,
                showCountdown: false,
                canLoadMore: browse.catalogPage < browse.catalogTotalPages
            ) {
                Task { await browse.loadCatalog(api: api, mode: mode, filter: discoverFilter, page: browse.catalogPage + 1, append: true) }
            }
        }
    }

    // MARK: Upcoming Mode

    @ViewBuilder private func upcomingSection(api: SeerrAPI) -> some View {
        let items = TVSeerrHelpers.mergedUpcoming(movies: browse.upcomingMovies, series: browse.upcomingTV, hideAvailable: hideAvailable)
        catalogGrid(
            heading: "Upcoming releases",
            items: items,
            showCountdown: true,
            canLoadMore: browse.catalogPage < browse.catalogTotalPages
        ) {
            Task { await browse.loadCatalog(api: api, mode: .upcoming, filter: discoverFilter, page: browse.catalogPage + 1, append: true) }
        }
    }

    // MARK: Genres Mode

    @ViewBuilder private var genresSection: some View {
        if browse.loading && browse.movieGenres.isEmpty && browse.tvGenres.isEmpty {
            TVSkeletonGrid(wide: true)
                .accessibilityIdentifier("seerrLoading")
        } else if let error = browse.error, browse.movieGenres.isEmpty && browse.tvGenres.isEmpty {
            TVFailure(title: "Genres couldn’t load.", message: error) { refresh += 1 }
        } else {
            VStack(alignment: .leading, spacing: 44) {
                if !browse.movieGenres.isEmpty {
                    genreGrid(title: "Movie genres", kind: .movie, genres: browse.movieGenres)
                }
                if !browse.tvGenres.isEmpty {
                    genreGrid(title: "Series genres", kind: .tv, genres: browse.tvGenres)
                }
            }
        }
    }

    private func genreGrid(title: String, kind: SeerrMediaKind, genres: [SeerrGenreSliderItem]) -> some View {
        VStack(alignment: .leading, spacing: 22) {
            Text(title)
                .font(.system(size: 32, weight: .bold))
                .tracking(-0.3)

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 340, maximum: 420), spacing: 32, alignment: .top)],
                alignment: .leading,
                spacing: 32
            ) {
                ForEach(genres) { genre in
                    Button {
                        selectedCatalog = .genre(kind: kind, genre: genre)
                    } label: {
                        ZStack(alignment: .bottomLeading) {
                            TVRemoteArtwork(
                                url: SeerrTitle.posterURL(genre.backdropPath, backdrop: true),
                                pixels: 640,
                                fallbackSymbol: kind == .movie ? "film" : "tv"
                            )
                            .aspectRatio(16.0 / 9, contentMode: .fit)

                            LinearGradient(
                                stops: [
                                    .init(color: .clear, location: 0.15),
                                    .init(color: Color.reelBackground.opacity(0.92), location: 1)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )

                            Text(genre.name)
                                .font(.system(size: 30, weight: .bold))
                                .foregroundStyle(Color.reelText)
                                .padding(24)
                        }
                        .overlay(RoundedRectangle(cornerRadius: TVLayout.artworkRadius, style: .continuous).strokeBorder(Color.tvHairline, lineWidth: 1))
                    }
                    .buttonStyle(TVLiftStyle(scale: 1.05))
                    .accessibilityIdentifier("seerrGenre-\(kind.rawValue)-\(genre.id)")
                }
            }
            .focusSection()
        }
    }

    // MARK: Studios & Networks Mode

    private var hubsSection: some View {
        VStack(alignment: .leading, spacing: 44) {
            hubGrid(title: "TV Networks", hubs: SeerrCuratedHub.networks)
            hubGrid(title: "Film Studios", hubs: SeerrCuratedHub.studios)
        }
    }

    private func hubGrid(title: String, hubs: [SeerrCuratedHub]) -> some View {
        VStack(alignment: .leading, spacing: 22) {
            Text(title)
                .font(.system(size: 32, weight: .bold))
                .tracking(-0.3)

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 340, maximum: 420), spacing: 32, alignment: .top)],
                alignment: .leading,
                spacing: 32
            ) {
                ForEach(hubs, id: \.uniqueID) { hub in
                    Button {
                        selectedCatalog = .hub(hub)
                    } label: {
                        HStack(spacing: 22) {
                            ZStack {
                                Circle()
                                    .fill(Color.reelBlue.opacity(0.18))
                                Image(systemName: hub.symbol)
                                    .font(.system(size: 32, weight: .semibold))
                                    .foregroundStyle(Color.reelBlue)
                            }
                            .frame(width: 72, height: 72)

                            VStack(alignment: .leading, spacing: 6) {
                                Text(hub.name)
                                    .font(.system(size: 28, weight: .bold))
                                    .foregroundStyle(Color.reelText)
                                    .lineLimit(1)
                                Text(hub.kind == .movie ? "Explore movies" : "Explore series")
                                    .font(.system(size: 21))
                                    .foregroundStyle(Color.tvMuted)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 22, weight: .semibold))
                                .foregroundStyle(Color.tvTertiary)
                        }
                        .padding(.horizontal, 28)
                        .padding(.vertical, 26)
                        .background(Color.reelSurfaceRaised)
                        .overlay(RoundedRectangle(cornerRadius: TVLayout.artworkRadius, style: .continuous).strokeBorder(Color.tvHairline, lineWidth: 1))
                    }
                    .buttonStyle(TVLiftStyle(scale: 1.04))
                    .accessibilityIdentifier("seerrHub-\(hub.uniqueID)")
                }
            }
            .focusSection()
        }
    }

    // MARK: My Requests Mode

    @ViewBuilder private func myRequestsSection(api: SeerrAPI, user: SeerrUser) -> some View {
        VStack(alignment: .leading, spacing: 24) {
            Text("My requests")
                .font(.system(size: 32, weight: .bold))
                .tracking(-0.3)

            if browse.loading && browse.myRequests.isEmpty {
                TVSkeletonGrid(wide: true)
                    .accessibilityIdentifier("seerrLoading")
            } else if let error = browse.error, browse.myRequests.isEmpty {
                TVFailure(title: "Your requests couldn’t load.", message: error) { refresh += 1 }
            } else if browse.myRequests.isEmpty {
                TVEmpty(
                    title: "No requests yet.",
                    message: "Titles you request on Seerr will appear here with live download progress.",
                    symbol: "clock"
                )
            } else {
                LazyVStack(alignment: .leading, spacing: 22) {
                    ForEach(browse.myRequests) { request in
                        requestRowCard(request: request, api: api, user: user, adminControls: false)
                    }
                }
                .focusSection()
                .accessibilityIdentifier("seerrMyRequestsList")
            }
        }
    }

    // MARK: Admin Manage Queue

    @ViewBuilder private func manageQueueSection(api: SeerrAPI, user: SeerrUser) -> some View {
        VStack(alignment: .leading, spacing: 26) {
            ScrollView(.horizontal) {
                HStack(spacing: 16) {
                    ForEach(TVSeerrAdminFilter.allCases) { filter in
                        Button(filter.label) { adminFilter = filter }
                            .buttonStyle(TVChipStyle(selected: adminFilter == filter))
                            .accessibilityIdentifier("seerrAdminFilter-\(filter.rawValue)")
                    }
                }
                .padding(.vertical, 10)
            }
            .scrollClipDisabled()
            .font(.system(size: 22, weight: .semibold))
            .focusSection()

            if browse.loading && browse.managedRequests.isEmpty {
                TVSkeletonGrid(wide: true)
                    .accessibilityIdentifier("seerrLoading")
            } else if let error = browse.error, browse.managedRequests.isEmpty {
                TVFailure(title: "Requests couldn’t load.", message: error) { refresh += 1 }
            } else if browse.managedRequests.isEmpty {
                TVEmpty(
                    title: "No \(adminFilter.label.lowercased()) requests.",
                    message: "Choose another filter or refresh to check for new requests.",
                    symbol: "tray"
                )
            } else {
                LazyVStack(alignment: .leading, spacing: 22) {
                    ForEach(browse.managedRequests) { request in
                        requestRowCard(request: request, api: api, user: user, adminControls: true)
                    }
                }
                .focusSection()
                .accessibilityIdentifier("seerrManageQueueList")
            }
        }
    }

    private func requestRowCard(request: SeerrRequest, api: SeerrAPI, user: SeerrUser, adminControls: Bool) -> some View {
        let detail = browse.title(for: request)
        let titleName = detail?.displayTitle ?? (request.kind?.label ?? "Title")
        let downloads = request.media?.activeDownloads ?? []
        let seasonText = request.seasons.flatMap { seasons -> String? in
            let nums = seasons.map(\.seasonNumber).filter { $0 > 0 }.sorted()
            guard !nums.isEmpty else { return nil }
            return nums.count == 1 ? "Season \(nums[0])" : "Seasons " + nums.map(String.init).joined(separator: ", ")
        }
        let metaLine = [
            request.kind?.label,
            request.is4k == true ? "4K" : nil,
            seasonText,
            request.requestedBy.map { "Requested by \($0.name)" }
        ].compactMap { $0 }.joined(separator: " · ")

        return HStack(alignment: .center, spacing: 28) {
            TVRemoteArtwork(
                url: SeerrTitle.posterURL(detail?.posterPath ?? detail?.backdropPath),
                pixels: 320,
                fallbackSymbol: request.kind == .tv ? "tv" : "film"
            )
            .frame(width: 112, height: 168)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.tvHairline, lineWidth: 1))

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 14) {
                    Text(titleName)
                        .font(.system(size: 30, weight: .bold))
                        .foregroundStyle(Color.reelText)
                        .lineLimit(1)
                    TVSeerrStatusPill(
                        label: request.statusLabel,
                        statusCode: request.media?.status(is4k: request.is4k == true) ?? (request.status == 2 ? 3 : 2)
                    )
                    if request.is4k == true {
                        TVSeerr4KPill()
                    }
                }

                if !metaLine.isEmpty {
                    Text(metaLine)
                        .font(.system(size: 22))
                        .foregroundStyle(Color.tvMuted)
                        .lineLimit(1)
                }

                if !downloads.isEmpty {
                    TVSeerrDownloadProgressList(downloads: downloads, compact: true)
                        .frame(maxWidth: 760)
                }

                HStack(spacing: 18) {
                    if let detail {
                        Button("Details") { selectedTitle = detail }
                            .accessibilityIdentifier("seerrOpenRequestDetail-\(request.id)")
                    }
                    if adminControls && user.canApproveOrDecline(request) {
                        Button(browse.adminActionID == request.id ? "Working…" : "Approve") {
                            Task { await browse.approveRequest(request, api: api, user: user, seerr: seerr) }
                        }
                        .disabled(browse.adminActionID != nil || api.isSimulatorPreview)
                        .accessibilityIdentifier("seerrApprove-\(request.id)")

                        Button("Decline") {
                            Task { await browse.declineRequest(request, api: api, user: user, seerr: seerr) }
                        }
                        .disabled(browse.adminActionID != nil || api.isSimulatorPreview)
                        .accessibilityIdentifier("seerrDecline-\(request.id)")
                    }
                    if adminControls && user.canRetry(request) {
                        Button(browse.adminActionID == request.id ? "Retrying…" : "Retry") {
                            Task { await browse.retryRequest(request, api: api, user: user) }
                        }
                        .disabled(browse.adminActionID != nil || api.isSimulatorPreview)
                        .accessibilityIdentifier("seerrRetry-\(request.id)")
                    }
                    if !adminControls && user.canCancel(request) {
                        Button(browse.cancellingID == request.id ? "Cancelling…" : "Cancel request") {
                            Task { await browse.cancelRequest(request, api: api, user: user, seerr: seerr) }
                        }
                        .disabled(browse.cancellingID != nil || api.isSimulatorPreview)
                        .accessibilityIdentifier("cancelSeerrRequest-\(request.id)")
                    }
                }
                .font(.system(size: 21, weight: .semibold))
                .padding(.top, 4)
            }

            Spacer(minLength: 0)
        }
        .padding(24)
        .background(Color.reelSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.tvHairline, lineWidth: 1))
        .focusSection()
    }

    // MARK: Issues Hub

    @ViewBuilder private func issuesHubSection(api: SeerrAPI, user: SeerrUser) -> some View {
        VStack(alignment: .leading, spacing: 26) {
            ScrollView(.horizontal) {
                HStack(spacing: 16) {
                    ForEach(TVSeerrIssueFilter.allCases) { filter in
                        Button(filter.label) { issueFilter = filter }
                            .buttonStyle(TVChipStyle(selected: issueFilter == filter))
                            .accessibilityIdentifier("seerrIssueFilter-\(filter.rawValue)")
                    }
                }
                .padding(.vertical, 10)
            }
            .scrollClipDisabled()
            .font(.system(size: 22, weight: .semibold))
            .focusSection()

            if browse.loading && browse.issues.isEmpty {
                TVSkeletonGrid(wide: true)
                    .accessibilityIdentifier("seerrLoading")
            } else if let error = browse.error, browse.issues.isEmpty {
                TVFailure(title: "Issues couldn’t load.", message: error) { refresh += 1 }
            } else if browse.issues.isEmpty {
                TVEmpty(
                    title: "No \(issueFilter.label.lowercased()) issues.",
                    message: "Reported video, audio and subtitle issues will appear here.",
                    symbol: "checkmark.shield"
                )
            } else {
                LazyVStack(alignment: .leading, spacing: 22) {
                    ForEach(browse.issues) { issue in
                        issueCard(issue: issue, api: api, user: user)
                    }
                }
                .focusSection()
                .accessibilityIdentifier("seerrIssuesList")
            }
        }
    }

    private func issueCard(issue: SeerrIssue, api: SeerrAPI, user: SeerrUser) -> some View {
        let detail = browse.title(for: issue)
        let titleName = detail?.displayTitle ?? "Issue #\(issue.id)"
        let comments = issue.comments ?? []
        let meta = [
            issue.type.label,
            issue.scopeLabel,
            issue.createdBy.map { "Reported by \($0.name)" }
        ].compactMap { $0 }.joined(separator: " · ")

        return HStack(alignment: .top, spacing: 28) {
            TVRemoteArtwork(
                url: SeerrTitle.posterURL(detail?.posterPath),
                pixels: 280,
                fallbackSymbol: issue.type.symbol
            )
            .frame(width: 108, height: 162)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.tvHairline, lineWidth: 1))

            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 14) {
                    Text(titleName)
                        .font(.system(size: 29, weight: .bold))
                        .foregroundStyle(Color.reelText)
                        .lineLimit(1)
                    TVSeerrStatusPill(label: issue.statusLabel, statusCode: issue.isOpen ? 3 : 5)
                }

                HStack(spacing: 10) {
                    Image(systemName: issue.type.symbol)
                        .foregroundStyle(Color.reelBlue)
                    Text(meta)
                        .foregroundStyle(Color.tvMuted)
                }
                .font(.system(size: 22, weight: .medium))

                if !comments.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(comments.suffix(3)) { comment in
                            HStack(alignment: .top, spacing: 10) {
                                Text((comment.user?.name ?? "User") + ":")
                                    .font(.system(size: 21, weight: .semibold))
                                    .foregroundStyle(Color.reelText)
                                Text(comment.message)
                                    .font(.system(size: 21))
                                    .foregroundStyle(Color.tvMuted)
                                    .lineLimit(2)
                            }
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: 1040, alignment: .leading)
                    .background(Color.reelSurfaceRaised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                HStack(spacing: 18) {
                    if let detail {
                        Button("Open title") { selectedTitle = detail }
                            .accessibilityIdentifier("seerrIssueOpenTitle-\(issue.id)")
                    }
                    Button("Add comment") { commentingIssue = issue }
                        .disabled(api.isSimulatorPreview)
                        .accessibilityIdentifier("seerrIssueComment-\(issue.id)")
                    if user.canManageIssues {
                        Button(browse.issueActionID == issue.id ? "Updating…" : (issue.isOpen ? "Resolve" : "Reopen")) {
                            Task { await browse.toggleIssueResolved(issue, api: api, user: user) }
                        }
                        .disabled(browse.issueActionID != nil || api.isSimulatorPreview)
                        .accessibilityIdentifier("seerrIssueResolve-\(issue.id)")
                    }
                }
                .font(.system(size: 21, weight: .semibold))
                .padding(.top, 4)
            }

            Spacer(minLength: 0)
        }
        .padding(24)
        .background(Color.reelSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.tvHairline, lineWidth: 1))
        .focusSection()
    }

    // MARK: Search & Shared Catalog Grid

    @ViewBuilder private func searchResultsSection(api: SeerrAPI) -> some View {
        let items = TVSeerrHelpers.filterTitles(browse.titles, hideAvailable: hideAvailable)
        catalogGrid(
            heading: "Results for “\(trimmedQuery)”",
            items: items,
            showCountdown: false,
            canLoadMore: browse.catalogPage < browse.catalogTotalPages
        ) {
            Task { await browse.loadSearch(api: api, query: trimmedQuery, page: browse.catalogPage + 1, append: true) }
        }
    }

    @ViewBuilder private func catalogGrid(
        heading: String,
        items: [SeerrTitle],
        showCountdown: Bool,
        canLoadMore: Bool,
        loadMore: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 24) {
            Text(heading)
                .font(.system(size: 32, weight: .bold))
                .tracking(-0.3)

            if browse.loading && items.isEmpty {
                TVSkeletonGrid(wide: false)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Loading Seerr titles.")
                    .accessibilityIdentifier("seerrLoading")
            } else if let error = browse.error, items.isEmpty {
                TVFailure(title: "Requests couldn’t load.", message: error) { refresh += 1 }
            } else if items.isEmpty {
                TVEmpty(
                    title: hideAvailable ? "All matching titles are already available." : "No matching titles.",
                    message: hideAvailable ? "Turn off Hide available to show titles already in your library." : "Try a different title or shorter search.",
                    symbol: "magnifyingglass"
                )
            } else {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 230, maximum: 310), spacing: 35, alignment: .top)],
                    alignment: .leading,
                    spacing: 40
                ) {
                    ForEach(items, id: \.listingID) { title in
                        TVSeerrPosterCard(title: title, showCountdown: showCountdown) {
                            selectedTitle = title
                        }
                    }
                }
                .focusSection()
                .accessibilityIdentifier("seerrGrid")

                if canLoadMore {
                    Button(browse.loadingMore ? "Loading…" : "Load more titles", action: loadMore)
                        .font(.system(size: 24, weight: .semibold))
                        .disabled(browse.loadingMore)
                        .accessibilityIdentifier("seerrLoadMore")
                }
            }
        }
    }
}

// MARK: - Issue Comment Sheet

private struct TVSeerrIssueCommentSheet: View {
    let issue: SeerrIssue
    let titleName: String
    let api: SeerrAPI
    let onSubmit: (String) async -> Bool

    @Environment(\.dismiss) private var dismiss
    @State private var message = ""
    @State private var submitting = false

    private var trimmed: String { message.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            Text("Add comment")
                .font(.system(size: 48, weight: .bold))
                .tracking(-0.6)
            Text("Reply on \(titleName) (\(issue.type.label)).")
                .font(.system(size: 25))
                .foregroundStyle(Color.tvMuted)

            TextField("", text: $message, prompt: Text("Write an update or note…").foregroundStyle(Color.tvFieldPlaceholder))
                .font(.system(size: 27, weight: .medium))
                .frame(maxWidth: 1040)
                .background(Capsule().fill(Color(red: 0.2, green: 0.2, blue: 0.224)))
                .accessibilityIdentifier("seerrCommentField")

            HStack(spacing: 22) {
                Button {
                    Task {
                        submitting = true
                        let ok = await onSubmit(trimmed)
                        submitting = false
                        if ok { dismiss() }
                    }
                } label: {
                    HStack(spacing: 12) {
                        if submitting { ProgressView() }
                        Text(submitting ? "Posting…" : "Post comment")
                    }
                }
                .disabled(submitting || trimmed.isEmpty || api.isSimulatorPreview)
                .accessibilityIdentifier("submitSeerrComment")

                Button("Cancel") { dismiss() }
                    .accessibilityIdentifier("cancelSeerrComment")
            }
            .font(.system(size: 24, weight: .semibold))
            .focusSection()
        }
        .padding(TVLayout.margin)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(Color.reelBackground.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .tint(Color.reelText)
        .onExitCommand { dismiss() }
    }
}

// MARK: - 10-Foot Seerr Connect View (Jellyfin, Local Email/Password & API Key)

private struct TVSeerrConnectView: View {
    let initialQuery: String
    @Environment(TVCoordinator.self) private var coordinator
    @Environment(SeerrStore.self) private var seerr
    @State private var server = ""
    @State private var authMethod: TVSeerrAuthMethod = .jellyfin
    @State private var apiKey = ""
    @State private var username = ""
    @State private var email = ""
    @State private var password = ""
    @State private var error: String?

    private var suggestedServer: String {
        SeerrStore.suggestedServerURL(from: coordinator.session.account?.server)
    }

    var body: some View {
        HStack(alignment: .center, spacing: 100) {
            VStack(alignment: .leading, spacing: 26) {
                Image(systemName: "sparkles.tv")
                    .font(.system(size: 56, weight: .light))
                    .foregroundStyle(Color.reelBlue)
                    .accessibilityHidden(true)
                Text("Connect to Seerr")
                    .font(.system(size: 54, weight: .bold))
                    .tracking(-0.8)
                    .accessibilityIdentifier("seerrConnectTitle")
                Text("Discover trending releases, check Rotten Tomatoes and IMDb scores, track live downloads and request movies or series right from your Apple TV.")
                    .font(.system(size: 26))
                    .foregroundStyle(Color.tvMuted)
                    .fixedSize(horizontal: false, vertical: true)
                if !initialQuery.isEmpty {
                    Text("Connect to search Requests for “\(initialQuery)”.")
                        .font(.system(size: 24, weight: .medium))
                        .foregroundStyle(Color.reelBlue)
                }
            }
            .frame(maxWidth: 660, alignment: .leading)

            VStack(alignment: .leading, spacing: 22) {
                Picker("Sign-in method", selection: $authMethod) {
                    ForEach(TVSeerrAuthMethod.allCases) { method in
                        Text(method.label).tag(method)
                    }
                }
                .accessibilityIdentifier("seerrAuthMode")

                field("Seerr server address") {
                    TextField("", text: $server, prompt: Text("https://seerr.example").foregroundStyle(Color.tvFieldPlaceholder))
                        .textContentType(.URL)
                        .accessibilityIdentifier("seerrServer")
                }

                if !suggestedServer.isEmpty && server.trimmingCharacters(in: .whitespacesAndNewlines) != suggestedServer {
                    Button {
                        server = suggestedServer
                    } label: {
                        Label("Use \(suggestedServer)", systemImage: "wand.and.stars")
                            .font(.system(size: 21, weight: .semibold))
                    }
                    .buttonStyle(TVChipStyle(selected: false))
                    .accessibilityIdentifier("seerrSuggestedServer")
                }

                switch authMethod {
                case .apiKey:
                    field("API key") {
                        SecureField("", text: $apiKey, prompt: Text("Paste API key").foregroundStyle(Color.tvFieldPlaceholder))
                            .accessibilityIdentifier("seerrApiKey")
                    }
                case .jellyfin:
                    field("Jellyfin username") {
                        TextField("", text: $username, prompt: Text("Username").foregroundStyle(Color.tvFieldPlaceholder))
                            .textContentType(.username)
                            .accessibilityIdentifier("seerrUsername")
                    }
                    field("Password") {
                        SecureField("", text: $password, prompt: Text("Password").foregroundStyle(Color.tvFieldPlaceholder))
                            .textContentType(.password)
                            .accessibilityIdentifier("seerrPassword")
                    }
                case .local:
                    field("Seerr email") {
                        TextField("", text: $email, prompt: Text("name@example.com").foregroundStyle(Color.tvFieldPlaceholder))
                            .textContentType(.emailAddress)
                            .accessibilityIdentifier("seerrEmail")
                    }
                    field("Password") {
                        SecureField("", text: $password, prompt: Text("Password").foregroundStyle(Color.tvFieldPlaceholder))
                            .textContentType(.password)
                            .accessibilityIdentifier("seerrPassword")
                    }
                }

                if let message = error ?? seerr.error {
                    Text(message)
                        .font(.system(size: 23))
                        .foregroundStyle(.orange)
                        .accessibilityIdentifier("seerrConnectError")
                }

                Button {
                    Task { await connect() }
                } label: {
                    HStack(spacing: 12) {
                        if seerr.connecting { ProgressView() }
                        Text(seerr.connecting ? "Connecting…" : "Connect Seerr")
                    }
                    .frame(maxWidth: .infinity)
                }
                .disabled(seerr.connecting)
                .accessibilityIdentifier("connectSeerr")
                .padding(.top, 10)
            }
            .font(.system(size: 25, weight: .semibold))
            .frame(width: 780)
            .padding(40)
            .background(Color.reelSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .focusSection()
        }
        .padding(.horizontal, TVLayout.margin)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            if username.isEmpty, let name = coordinator.session.account?.name {
                username = name
            }
        }
        .onDisappear { password = ""; apiKey = "" }
    }

    private func field<Input: View>(_ label: String, @ViewBuilder input: () -> Input) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(label)
                .font(.system(size: 23, weight: .semibold))
                .foregroundStyle(Color.reelText.opacity(0.82))
                .accessibilityHidden(true)
            input()
                .font(.system(size: 27, weight: .medium))
                .disabled(seerr.connecting)
                .accessibilityLabel(label)
                .background(Capsule().fill(Color(red: 0.2, green: 0.2, blue: 0.224)))
        }
    }

    private func connect() async {
        guard let accountID = coordinator.session.account?.id else { return }
        error = nil
        do {
            switch authMethod {
            case .local:
                try await seerr.connectLocal(
                    server: server,
                    email: email,
                    password: password,
                    accountID: accountID
                )
            case .apiKey:
                try await seerr.connect(
                    server: server,
                    key: apiKey,
                    username: "",
                    password: "",
                    usingKey: true,
                    accountID: accountID
                )
            case .jellyfin:
                try await seerr.connect(
                    server: server,
                    key: "",
                    username: username,
                    password: password,
                    usingKey: false,
                    accountID: accountID
                )
            }
            password = ""
            apiKey = ""
            await seerr.refreshPendingCount()
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }
}
