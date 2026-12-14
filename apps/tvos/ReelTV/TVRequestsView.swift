import Foundation
import Observation
import SwiftUI

@MainActor @Observable final class TVSeerrBrowseStore {
    private(set) var titles: [SeerrTitle] = []
    private(set) var myRequests: [SeerrRequest] = []
    private(set) var requestTitles: [String: SeerrTitle] = [:]
    private(set) var quota: SeerrQuota?
    private(set) var loading = false
    private(set) var error: String?
    private(set) var cancellingID: Int?
    private(set) var feedback: String?
    @ObservationIgnored private var generation = UUID()

    func load(api: SeerrAPI, user: SeerrUser, query: String) async {
        let current = UUID()
        generation = current
        loading = true
        error = nil
        defer { if generation == current { loading = false } }

        async let browseTask: SeerrResults = api.browse(query: query, page: 1)
        async let requestsTask: SeerrRequestResults? = try? api.myRequests(userID: user.id)
        async let quotaTask: SeerrQuota? = try? api.quota(userID: user.id)

        do {
            let results = try await browseTask
            let requests = await requestsTask
            let fetchedQuota = await quotaTask
            try Task.checkCancellation()
            guard generation == current else { return }

            titles = results.results.filter { $0.kind != nil }
            myRequests = requests?.results ?? []
            quota = fetchedQuota

            // Resolve display titles for the user's recent requests in parallel.
            let unresolved = myRequests.prefix(12).compactMap { request -> (String, Int, SeerrMediaKind)? in
                guard let tmdbID = request.media?.tmdbId, let kind = request.kind else { return nil }
                let key = "\(kind.rawValue)-\(tmdbID)"
                guard requestTitles[key] == nil else { return nil }
                return (key, tmdbID, kind)
            }
            if !unresolved.isEmpty {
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

    func cancelRequest(_ request: SeerrRequest, api: SeerrAPI, user: SeerrUser) async {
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
            feedback = "Request cancelled."
        } catch {
            feedback = error.localizedDescription
        }
    }

    func cancel() {
        generation = UUID()
        loading = false
    }
}

struct TVRequestsView: View {
    @Environment(TVCoordinator.self) private var coordinator
    @State private var browse = TVSeerrBrowseStore()
    @State private var searchText = ""
    @State private var refresh = 0
    @State private var selectedTitle: SeerrTitle?
    @State private var confirmDisconnect = false

    private var trimmedQuery: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        Group {
            if let connection = coordinator.seerr.connection, let api = coordinator.seerr.api {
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
        ScrollView {
            VStack(alignment: .leading, spacing: 36) {
                header(connection: connection, api: api)

                TextField("Search movies and series to request", text: $searchText)
                    .frame(maxWidth: 1120)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("seerrSearch")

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

                if trimmedQuery.isEmpty, !browse.myRequests.isEmpty {
                    requestsShelf(api: api, user: connection.user)
                }

                resultsSection(api: api)
            }
            .padding(.horizontal, TVLayout.margin)
            .padding(.top, 40)
            .padding(.bottom, 90)
        }
        .scrollClipDisabled()
        .ignoresSafeArea(edges: .horizontal)
        .onDisappear { browse.cancel() }
        .task(id: "\(connection.server.absoluteString)|\(connection.user.id)|\(searchText)|\(refresh)") {
            if !trimmedQuery.isEmpty {
                do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            }
            await browse.load(api: api, user: connection.user, query: trimmedQuery)
        }
        .fullScreenCover(item: $selectedTitle, onDismiss: { refresh += 1 }) { title in
            TVSeerrRequestSheet(initialTitle: title, api: api, user: connection.user)
        }
        .tint(Color.reelText)
        .confirmationDialog("Disconnect Seerr?", isPresented: $confirmDisconnect, titleVisibility: .visible) {
            Button("Disconnect", role: .destructive) {
                try? coordinator.seerr.disconnect()
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("This removes your saved Seerr connection from this Apple TV.")
        }
        .tint(nil)
    }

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
            HStack(spacing: 20) {
                Button(browse.loading ? "Loading…" : "Refresh") { refresh += 1 }
                    .disabled(browse.loading)
                    .accessibilityIdentifier("seerrRefresh")
                Button("Disconnect") { confirmDisconnect = true }
                    .accessibilityIdentifier("seerrDisconnect")
            }
            .font(.system(size: 23, weight: .semibold))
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

    private func requestsShelf(api: SeerrAPI, user: SeerrUser) -> some View {
        TVShelf(title: "Your requests", identifier: "seerrMyRequests") {
            ForEach(browse.myRequests) { request in
                let detail = browse.title(for: request)
                let label = detail?.displayTitle ?? (request.kind?.label ?? "Title")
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
                            Text(request.statusLabel)
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(Color.reelText)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(Color.reelBackground.opacity(0.84), in: Capsule())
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

                    if user.canCancel(request) {
                        Button(browse.cancellingID == request.id ? "Cancelling…" : "Cancel request") {
                            Task { await browse.cancelRequest(request, api: api, user: user) }
                        }
                        .font(.system(size: 20, weight: .semibold))
                        .disabled(browse.cancellingID != nil || api.isSimulatorPreview)
                        .accessibilityIdentifier("cancelSeerrRequest-\(request.id)")
                    }
                }
                .frame(width: 360)
            }
        }
        .padding(.horizontal, -TVLayout.margin)
    }

    @ViewBuilder private func resultsSection(api: SeerrAPI) -> some View {
        VStack(alignment: .leading, spacing: 24) {
            Text(trimmedQuery.isEmpty ? "Trending on Seerr" : "Results for “\(trimmedQuery)”")
                .font(.system(size: 32, weight: .bold))
                .tracking(-0.3)

            if browse.loading && browse.titles.isEmpty {
                TVSkeletonGrid(wide: false)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Loading Seerr titles.")
                    .accessibilityIdentifier("seerrLoading")
            } else if let error = browse.error, browse.titles.isEmpty {
                TVFailure(title: "Requests couldn’t load.", message: error) { refresh += 1 }
            } else if browse.titles.isEmpty {
                TVEmpty(
                    title: "No matching titles.",
                    message: trimmedQuery.isEmpty ? "Trending titles will appear here when Seerr returns them." : "Try a different title or shorter search.",
                    symbol: "magnifyingglass"
                )
            } else {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 230, maximum: 310), spacing: 35, alignment: .top)],
                    alignment: .leading,
                    spacing: 40
                ) {
                    ForEach(browse.titles, id: \.listingID) { title in
                        seerrCard(title)
                    }
                }
                .focusSection()
                .accessibilityIdentifier("seerrGrid")
            }
        }
    }

    private func seerrCard(_ title: SeerrTitle) -> some View {
        let statusCode = title.mediaInfo?.status(is4k: false) ?? 1
        let statusBadge: String? = statusCode > 1 ? SeerrMediaInfo.label(statusCode) : nil
        return VStack(alignment: .leading, spacing: 18) {
            Button { selectedTitle = title } label: {
                TVRemoteArtwork(
                    url: SeerrTitle.posterURL(title.posterPath),
                    pixels: 480,
                    fallbackSymbol: title.kind == .tv ? "tv" : "film"
                )
                .aspectRatio(2.0 / 3, contentMode: .fit)
                .overlay(RoundedRectangle(cornerRadius: TVLayout.artworkRadius, style: .continuous).strokeBorder(Color.tvHairline, lineWidth: 1))
                .overlay(alignment: .topTrailing) {
                    if let statusBadge {
                        Text(statusBadge)
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(statusCode == 5 ? Color.reelBackground : Color.reelText)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(statusCode == 5 ? Color.reelBlue : Color.reelBackground.opacity(0.84), in: Capsule())
                            .padding(10)
                    }
                }
            }
            .buttonStyle(TVLiftStyle())
            .accessibilityLabel(title.displayTitle)
            .accessibilityIdentifier("seerrTitle-" + title.listingID)

            VStack(alignment: .leading, spacing: 4) {
                Text(title.displayTitle)
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(Color.reelText)
                    .lineLimit(1)
                let meta = [title.kind?.label, title.year.isEmpty ? nil : title.year, title.voteAverage.flatMap { $0 > 0 ? String(format: "%.1f", $0) : nil }]
                    .compactMap { $0 }
                    .joined(separator: " · ")
                if !meta.isEmpty {
                    Text(meta)
                        .font(.system(size: 20))
                        .foregroundStyle(Color.tvMuted)
                        .lineLimit(1)
                }
            }
            .accessibilityHidden(true)
        }
    }
}

private struct TVSeerrConnectView: View {
    let initialQuery: String
    @Environment(TVCoordinator.self) private var coordinator
    @State private var server = ""
    @State private var usingKey = false
    @State private var apiKey = ""
    @State private var username = ""
    @State private var password = ""
    @State private var error: String?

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
                Text("Request movies and series through Jellyseerr or Overseerr right from your Apple TV.")
                    .font(.system(size: 26))
                    .foregroundStyle(Color.tvMuted)
                    .fixedSize(horizontal: false, vertical: true)
                if !initialQuery.isEmpty {
                    Text("Connect to search Requests for “\(initialQuery)”.")
                        .font(.system(size: 24, weight: .medium))
                        .foregroundStyle(Color.reelBlue)
                }
            }
            .frame(maxWidth: 680, alignment: .leading)

            VStack(alignment: .leading, spacing: 22) {
                Picker("Sign-in method", selection: $usingKey) {
                    Text("Jellyfin account").tag(false)
                    Text("API key").tag(true)
                }
                .accessibilityIdentifier("seerrAuthMode")

                field("Seerr server address") {
                    TextField("", text: $server, prompt: Text("https://seerr.example").foregroundStyle(Color.tvFieldPlaceholder))
                        .textContentType(.URL)
                        .accessibilityIdentifier("seerrServer")
                }

                if usingKey {
                    field("API key") {
                        SecureField("", text: $apiKey, prompt: Text("Paste API key").foregroundStyle(Color.tvFieldPlaceholder))
                            .accessibilityIdentifier("seerrApiKey")
                    }
                } else {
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
                }

                if let message = error ?? coordinator.seerr.error {
                    Text(message)
                        .font(.system(size: 23))
                        .foregroundStyle(.orange)
                        .accessibilityIdentifier("seerrConnectError")
                }

                Button {
                    Task { await connect() }
                } label: {
                    HStack(spacing: 12) {
                        if coordinator.seerr.connecting { ProgressView() }
                        Text(coordinator.seerr.connecting ? "Connecting…" : "Connect Seerr")
                    }
                    .frame(maxWidth: .infinity)
                }
                .disabled(coordinator.seerr.connecting)
                .accessibilityIdentifier("connectSeerr")
                .padding(.top, 10)
            }
            .font(.system(size: 25, weight: .semibold))
            .frame(width: 740)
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
                .disabled(coordinator.seerr.connecting)
                .accessibilityLabel(label)
                .background(Capsule().fill(Color(red: 0.2, green: 0.2, blue: 0.224)))
        }
    }

    private func connect() async {
        guard let accountID = coordinator.session.account?.id else { return }
        error = nil
        do {
            try await coordinator.seerr.connect(
                server: server,
                key: apiKey,
                username: username,
                password: password,
                usingKey: usingKey,
                accountID: accountID
            )
            password = ""
            apiKey = ""
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }
}

private struct TVSeerrRequestSheet: View {
    let initialTitle: SeerrTitle
    let api: SeerrAPI
    let user: SeerrUser
    @Environment(\.dismiss) private var dismiss
    @State private var detail: SeerrTitle?
    @State private var loading = false
    @State private var submitting = false
    @State private var is4k = false
    @State private var selectedSeasons: Set<Int> = []
    @State private var error: String?
    @State private var confirmation: String?

    private var active: SeerrTitle { detail ?? initialTitle }
    private var kind: SeerrMediaKind { active.kind ?? .movie }
    private var unavailableSeasons: Set<Int> { active.unavailableSeasons(is4k: is4k) }
    private var allSeasons: [SeerrSeason] { (active.seasons ?? []).filter { $0.seasonNumber > 0 } }
    private var availableSeasons: [SeerrSeason] { allSeasons.filter { !unavailableSeasons.contains($0.seasonNumber) } }

    var body: some View {
        ZStack {
            TVRemoteArtwork(
                url: SeerrTitle.posterURL(active.backdropPath ?? active.posterPath, backdrop: active.backdropPath != nil),
                pixels: 1920,
                fallbackSymbol: kind == .tv ? "tv" : "film"
            )
            .ignoresSafeArea()
            .overlay(Color.reelBackground.opacity(0.82).ignoresSafeArea())

            ScrollView {
                VStack(alignment: .leading, spacing: 30) {
                    HStack(alignment: .top, spacing: 44) {
                        TVRemoteArtwork(url: SeerrTitle.posterURL(active.posterPath), pixels: 500, fallbackSymbol: kind == .tv ? "tv" : "film")
                            .frame(width: 260, height: 390)
                            .clipShape(RoundedRectangle(cornerRadius: TVLayout.artworkRadius, style: .continuous))

                        VStack(alignment: .leading, spacing: 16) {
                            Text(active.displayTitle)
                                .font(.system(size: 54, weight: .bold))
                                .tracking(-0.8)
                                .accessibilityIdentifier("seerrDetailTitle")

                            let facts = [
                                kind.label,
                                active.year.isEmpty ? nil : active.year,
                                active.runtime.flatMap { $0 > 0 ? "\($0)m" : nil },
                                active.voteAverage.flatMap { $0 > 0 ? String(format: "★ %.1f", $0) : nil },
                                SeerrMediaInfo.label(active.mediaInfo?.status(is4k: is4k) ?? 1)
                            ].compactMap { $0 }.joined(separator: " · ")
                            Text(facts)
                                .font(.system(size: 25, weight: .medium))
                                .foregroundStyle(Color.tvMuted)

                            if let overview = active.overview, !overview.isEmpty {
                                Text(overview)
                                    .font(.system(size: 25))
                                    .foregroundStyle(Color.reelText.opacity(0.86))
                                    .lineLimit(5)
                                    .frame(maxWidth: 1020, alignment: .leading)
                            }

                            if user.canRequest(kind, is4k: true) {
                                Toggle("Request 4K quality", isOn: $is4k)
                                    .frame(maxWidth: 520)
                                    .accessibilityIdentifier("seerr4kToggle")
                            }

                            if api.isSimulatorPreview {
                                Label(SeerrError.previewProtected.localizedDescription, systemImage: "lock")
                                    .font(.system(size: 22))
                                    .foregroundStyle(Color.tvMuted)
                            }

                            if let error {
                                Text(error)
                                    .font(.system(size: 23))
                                    .foregroundStyle(.orange)
                                    .accessibilityIdentifier("seerrSubmitError")
                            }

                            if let confirmation {
                                Text(confirmation)
                                    .font(.system(size: 24, weight: .semibold))
                                    .foregroundStyle(Color.reelBlue)
                                    .accessibilityIdentifier("seerrSubmitConfirmation")
                            }

                            HStack(spacing: 24) {
                                Button {
                                    Task { await submit() }
                                } label: {
                                    HStack(spacing: 12) {
                                        if submitting { ProgressView() }
                                        Text(submitting ? "Sending request…" : "Request \(kind.label.lowercased())")
                                    }
                                }
                                .disabled(!canSubmit)
                                .accessibilityIdentifier("submitSeerrRequest")

                                Button("Close") { dismiss() }
                                    .accessibilityIdentifier("closeSeerrDetail")
                            }
                            .font(.system(size: 25, weight: .semibold))
                            .padding(.top, 10)
                            .focusSection()
                        }
                    }

                    if kind == .tv {
                        seasonPicker
                    }
                }
                .padding(.horizontal, TVLayout.margin)
                .padding(.vertical, 60)
            }
            .scrollClipDisabled()
        }
        .onExitCommand { dismiss() }
        .onChange(of: is4k) { _, _ in
            selectedSeasons = selectedSeasons.subtracting(unavailableSeasons)
        }
        .task(id: initialTitle.id) {
            await loadDetail()
        }
    }

    private var canSubmit: Bool {
        guard !submitting, !loading, !api.isSimulatorPreview, user.canRequest(kind, is4k: is4k) else { return false }
        if kind == .movie {
            let status = active.mediaInfo?.status(is4k: is4k) ?? 1
            return ![2, 3, 5].contains(status)
        }
        return !selectedSeasons.subtracting(unavailableSeasons).isEmpty
    }

    @ViewBuilder private var seasonPicker: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 24) {
                Text("Seasons")
                    .font(.system(size: 32, weight: .bold))
                if !availableSeasons.isEmpty {
                    Button(selectedSeasons.count == availableSeasons.count ? "Clear selection" : "Select all available") {
                        if selectedSeasons.count == availableSeasons.count {
                            selectedSeasons = []
                        } else {
                            selectedSeasons = Set(availableSeasons.map(\.seasonNumber))
                        }
                    }
                    .font(.system(size: 22, weight: .semibold))
                    .accessibilityIdentifier("seerrSelectAllSeasons")
                }
            }
            .focusSection()

            if loading && allSeasons.isEmpty {
                ProgressView("Loading seasons…")
            } else if allSeasons.isEmpty {
                Text("Season details aren’t available yet.")
                    .font(.system(size: 24))
                    .foregroundStyle(Color.tvMuted)
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: 20) {
                        ForEach(allSeasons) { season in
                            let taken = unavailableSeasons.contains(season.seasonNumber)
                            let picked = selectedSeasons.contains(season.seasonNumber)
                            Button {
                                guard !taken else { return }
                                if picked { selectedSeasons.remove(season.seasonNumber) }
                                else { selectedSeasons.insert(season.seasonNumber) }
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: taken ? "checkmark.seal.fill" : (picked ? "checkmark.circle.fill" : "circle"))
                                    Text(taken ? "\(season.label) (unavailable)" : season.label)
                                }
                            }
                            .buttonStyle(TVChipStyle(selected: picked || taken))
                            .disabled(taken)
                            .accessibilityIdentifier("seerrSeason-\(season.seasonNumber)")
                        }
                    }
                    .padding(.vertical, 12)
                }
                .scrollClipDisabled()
                .focusSection()
            }
        }
    }

    private func loadDetail() async {
        loading = true
        defer { loading = false }
        if let fetched = try? await api.detail(id: initialTitle.id, kind: kind) {
            detail = fetched
            let unavailable = fetched.unavailableSeasons(is4k: is4k)
            let defaults = (fetched.seasons ?? []).filter { $0.seasonNumber > 0 && !unavailable.contains($0.seasonNumber) }
            selectedSeasons = Set(defaults.map(\.seasonNumber))
        }
    }

    private func submit() async {
        guard canSubmit else { return }
        submitting = true
        error = nil
        confirmation = nil
        defer { submitting = false }
        do {
            let seasons = kind == .tv ? selectedSeasons.subtracting(unavailableSeasons) : []
            _ = try await api.create(title: active, kind: kind, seasons: seasons, is4k: is4k, user: user)
            confirmation = "Request sent to Seerr."
            await loadDetail()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
