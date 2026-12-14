import SwiftUI

struct RequestsView: View {
    var initialSection: String = "Discover"
    @Environment(Session.self) private var session
    @Environment(SeerrStore.self) private var environmentSeerr: SeerrStore?
    @State private var fallbackSeerr = SeerrStore()
    @State private var configuring = false
    @State private var disconnecting = false

    private var store: SeerrStore { environmentSeerr ?? fallbackSeerr }

    var body: some View {
        Group {
            if let connection = store.connection, let api = store.api {
                SeerrLibraryView(api: api, user: connection.user, accountID: session.account?.id ?? "", store: store, initialSection: initialSection)
                    .id((session.account?.id ?? "") + connection.server.absoluteString + String(connection.user.id))
            } else if let account = session.account {
                SeerrConnectView(
                    store: store,
                    accountID: account.id,
                    accountName: account.name,
                    jellyfinServer: account.server,
                    cancellable: false
                )
            }
        }
        .reelCanvas()
        .navigationTitle("Requests")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let connection = store.connection {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Text(connection.user.name + " · " + (connection.server.host ?? "Seerr"))
                        Button("Connection settings", systemImage: "server.rack") { configuring = true }
                        Button("Disconnect Seerr", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) { disconnecting = true }
                    } label: {
                        Image(systemName: "person.crop.circle")
                            .font(.system(size: 16, weight: .semibold))
                            .frame(width: 30, height: 30)
                            .contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("seerrConnectionOptions")
                }
            }
        }
        .task(id: session.account?.id) {
            if environmentSeerr == nil {
                if let account = session.account {
                    fallbackSeerr.restore(accountID: account.id)
                    await fallbackSeerr.refreshPendingCount()
                } else {
                    fallbackSeerr.clear()
                }
            }
        }
        .sheet(isPresented: $configuring) {
            if let account = session.account {
                NavigationStack {
                    SeerrConnectView(
                        store: store,
                        accountID: account.id,
                        accountName: account.name,
                        jellyfinServer: account.server,
                        cancellable: true
                    )
                }
                .clearOfCrease()
            }
        }
        .confirmationDialog("Disconnect Seerr on this device?", isPresented: $disconnecting, titleVisibility: .visible) {
            Button("Disconnect", role: .destructive) {
                do {
                    try store.disconnect()
                    SeerrArtworkCache.shared.clear()
                } catch {
                    store.error = error.localizedDescription
                }
            }
        } message: { Text("Your requests stay on Seerr. Only this saved connection is removed.") }
        .alert("Seerr", isPresented: Binding(get: { store.error != nil && store.connection != nil }, set: { if !$0 { store.error = nil } })) {
            Button("OK") { store.error = nil }
        } message: { Text(store.error ?? "") }
    }
}

// MARK: - Connect View

private enum SeerrAuthMethod: String, CaseIterable, Identifiable {
    case apiKey = "API key"
    case jellyfin = "Jellyfin"
    case local = "Local"

    var id: String { rawValue }
}

private struct SeerrConnectView: View {
    let store: SeerrStore
    let accountID: String
    let accountName: String
    let jellyfinServer: URL
    let cancellable: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.foldCrease) private var foldCrease
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var server = ""
    @State private var username = ""
    @State private var email = ""
    @State private var password = ""
    @State private var apiKey = ""
    @State private var authMethod: SeerrAuthMethod = .apiKey
    @State private var error: String?
    @State private var connectionTask: Task<Void, Never>?

    private var suggestedAddress: String {
        SeerrStore.suggestedServerURL(from: jellyfinServer)
    }

    private var showSuggestedAddress: Bool {
        server.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !suggestedAddress.isEmpty
    }

    private var canConnect: Bool {
        guard !store.connecting, !server.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        switch authMethod {
        case .apiKey: return !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .jellyfin: return !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .local: return !email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !password.isEmpty
        }
    }

    private var authFootnote: String {
        switch authMethod {
        case .apiKey:
            "A Seerr API key acts as its administrator. It is sent only to this Seerr address and saved in device-only Keychain."
        case .jellyfin:
            "Use the Jellyfin account linked to this Seerr server. Your password is used to sign in and is never saved. Complete Seerr’s initial setup in Seerr first."
        case .local:
            "Sign in with a local Seerr account’s email and password. Your password is used once to open a session and is never saved."
        }
    }

    var body: some View {
        Group {
            if cancellable || dynamicTypeSize.isAccessibilitySize {
                standardConnectForm
            } else {
                GeometryReader { geometry in
                    let spread = FoldSpread(crease: foldCrease, in: geometry.frame(in: .global))
                    let margin = AdaptiveLayout.margin(regular: horizontalSizeClass == .regular, width: geometry.size.width)
                    if let spread {
                        bookSpreadConnect(size: geometry.size, margin: margin, spread: spread)
                    } else {
                        standardConnectForm
                    }
                }
            }
        }
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .reelCanvas()
        .toolbar {
            if cancellable {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { connectionTask?.cancel(); dismiss() }
                }
            }
        }
        .onAppear {
            server = store.connection?.server.absoluteString ?? server
            username = accountName
            #if DEBUG
            if let fixture = ProcessInfo.processInfo.environment["REEL_QA_SEERR_SERVER"] { server = fixture }
            #endif
        }
        .onDisappear { connectionTask?.cancel(); password = ""; apiKey = "" }
        .onChange(of: authMethod) { _, _ in password = ""; apiKey = ""; email = ""; error = nil }
    }

    private var suggestedAddressButton: some View {
        Button {
            ReelHaptics.selection()
            server = suggestedAddress
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.reelBlue)
                Text("Use \(suggestedAddress)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.reelText)
                    .lineLimit(1)
                Spacer(minLength: 6)
                Text("Tap to fill")
                    .font(.caption2)
                    .foregroundStyle(Color.reelMuted)
                    .fixedSize()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(Color.reelBlue.opacity(0.14), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.reelBlue.opacity(0.35), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("seerrSuggestedAddress")
    }

    private var authMethodPicker: some View {
        Picker("Sign-in method", selection: $authMethod) {
            ForEach(SeerrAuthMethod.allCases) { method in
                Text(method.rawValue).tag(method)
            }
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("seerrAuthMethod")
    }

    private func bookSpreadConnect(size: CGSize, margin: CGFloat, spread: FoldSpread) -> some View {
        let leftWidth = max(0, spread.leadingWidth - FoldSpread.gutter)
        let rightWidth = max(0, size.width - spread.trailingStart - FoldSpread.gutter)
        let creaseGap = spread.crease.width + 2 * FoldSpread.gutter
        let compactPage = leftWidth < 360

        return HStack(alignment: .top, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: compactPage ? 16 : 20) {
                    HStack(spacing: 12) {
                        Image(systemName: "sparkle.magnifyingglass")
                            .font(.system(size: compactPage ? 20 : 24, weight: .semibold))
                            .foregroundStyle(Color.reelBlue)
                            .frame(width: compactPage ? 42 : 48, height: compactPage ? 42 : 48)
                            .background(Color.reelBlue.opacity(0.14), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 13, style: .continuous)
                                    .strokeBorder(Color.reelBlue.opacity(0.32), lineWidth: 1)
                            )
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Seerr")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color.reelBlue)
                            Text("Find your next watch")
                                .font(compactPage ? .title3.bold() : .title2.bold())
                                .tracking(-0.4)
                                .foregroundStyle(Color.reelText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    Text("Discover movies and series, request missing titles, and follow their status through your Seerr server.")
                        .font(.subheadline)
                        .foregroundStyle(Color.reelMuted)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)

                    VStack(spacing: 0) {
                        connectHighlightRow(
                            symbol: "flame.fill",
                            tint: Color.reelBlue,
                            title: "Discover what’s next",
                            subtitle: "Browse trending titles, upcoming releases, genres, and studio catalogs.",
                            compact: compactPage
                        )
                        Divider().overlay(Color.reelHairline).padding(.leading, compactPage ? 46 : 52)
                        connectHighlightRow(
                            symbol: "plus.circle.fill",
                            tint: SeerrStatusPalette.available,
                            title: "One-tap requests",
                            subtitle: "Request movies, specific series seasons, or 4K versions straight from Reel.",
                            compact: compactPage
                        )
                        Divider().overlay(Color.reelHairline).padding(.leading, compactPage ? 46 : 52)
                        connectHighlightRow(
                            symbol: "arrow.down.circle.fill",
                            tint: SeerrStatusPalette.processing,
                            title: "Live download status",
                            subtitle: "Track approvals, active downloads, and jump straight to Watch in Reel.",
                            compact: compactPage
                        )
                    }
                    .background(Color.reelSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(Color.reelHairline, lineWidth: 1)
                    )

                    if showSuggestedAddress {
                        suggestedAddressButton
                    }
                }
                .padding(.leading, margin)
                .padding(.trailing, 0)
                .padding(.vertical, 18)
            }
            .scrollIndicators(.hidden)
            .frame(width: leftWidth)
            .frame(maxHeight: .infinity, alignment: .topLeading)
            .clipped()

            Color.clear.frame(width: creaseGap)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Eyebrow(text: "Seerr connection")

                    authMethodPicker
                        .controlSize(compactPage ? .small : .regular)
                        .disabled(store.connecting)

                    VStack(spacing: 0) {
                        connectFieldRow(label: "Server address") {
                            TextField("https://your-seerr-server", text: $server)
                                .keyboardType(.URL)
                                .textContentType(.URL)
                                .accessibilityIdentifier("seerrServer")
                        }
                        Divider().overlay(Color.reelHairline)
                        switch authMethod {
                        case .apiKey:
                            connectFieldRow(label: "API key") {
                                SecureField("Seerr API key", text: $apiKey)
                                    .accessibilityIdentifier("seerrAPIKey")
                            }
                        case .jellyfin:
                            connectFieldRow(label: "Jellyfin username") {
                                TextField("Jellyfin username", text: $username)
                                    .textContentType(.username)
                                    .accessibilityIdentifier("seerrUsername")
                            }
                            Divider().overlay(Color.reelHairline)
                            connectFieldRow(label: "Jellyfin password") {
                                SecureField("Jellyfin password", text: $password)
                                    .textContentType(.password)
                                    .accessibilityIdentifier("seerrPassword")
                            }
                        case .local:
                            connectFieldRow(label: "Seerr email") {
                                TextField("Seerr email", text: $email)
                                    .keyboardType(.emailAddress)
                                    .textContentType(.emailAddress)
                                    .accessibilityIdentifier("seerrEmail")
                            }
                            Divider().overlay(Color.reelHairline)
                            connectFieldRow(label: "Seerr password") {
                                SecureField("Seerr password", text: $password)
                                    .textContentType(.password)
                                    .accessibilityIdentifier("seerrPassword")
                            }
                        }
                    }
                    .background(Color.reelSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(Color.reelHairline, lineWidth: 1)
                    )
                    .disabled(store.connecting)

                    Text(authFootnote)
                        .font(.footnote)
                        .foregroundStyle(Color.reelMuted)
                        .fixedSize(horizontal: false, vertical: true)

                    if server.lowercased().hasPrefix("http:") {
                        Label("HTTP sends this sign-in unencrypted. Use trusted Wi-Fi or Tailscale, or connect with HTTPS.", systemImage: "lock.open")
                            .font(.footnote)
                            .foregroundStyle(Color.reelMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    #if targetEnvironment(simulator)
                    Text("Real servers are read-only in Simulator. API keys can browse; Jellyfin sign-in and request changes are blocked. Loopback test servers support the complete workflow.")
                        .font(.footnote)
                        .foregroundStyle(Color.reelBlue)
                        .fixedSize(horizontal: false, vertical: true)
                    #endif

                    if let error = error ?? store.error {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Image(systemName: "exclamationmark.circle.fill")
                                .accessibilityHidden(true)
                            Text(error)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("seerrConnectError")
                        }
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.orange)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(Color.orange.opacity(0.32), lineWidth: 1)
                        )
                    }

                    Button { connect() } label: {
                        HStack(spacing: 10) {
                            if store.connecting { ProgressView().tint(Color.reelBackground) }
                            Text(store.connecting ? "Connecting…" : "Connect Seerr")
                            Spacer(minLength: 0)
                            Image(systemName: "arrow.right")
                                .font(.subheadline.weight(.semibold))
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(PrimaryButton())
                    .disabled(!canConnect)
                    .accessibilityIdentifier("seerrConnect")

                    Text("This connection belongs to your current Reel server and account. Each saved Jellyfin connection can use its own Seerr server.")
                        .font(.caption)
                        .foregroundStyle(Color.reelTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.leading, 0)
                .padding(.trailing, margin)
                .padding(.vertical, 18)
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollIndicators(.hidden)
            .frame(width: rightWidth)
            .frame(maxHeight: .infinity, alignment: .topLeading)
            .clipped()
        }
    }

    private func connectHighlightRow(symbol: String, tint: Color, title: String, subtitle: String, compact: Bool) -> some View {
        HStack(alignment: .top, spacing: compact ? 10 : 12) {
            Image(systemName: symbol)
                .font(.system(size: compact ? 14 : 16, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: compact ? 28 : 32, height: compact ? 28 : 32)
                .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.reelText)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(Color.reelMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, compact ? 12 : 14)
        .padding(.vertical, compact ? 11 : 13)
    }

    private func connectFieldRow<Content: View>(label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.reelMuted)
            content()
                .font(.body)
                .foregroundStyle(Color.reelText)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var standardConnectForm: some View {
        Form {
            Section {
                Label("Find your next watch", systemImage: "sparkle.magnifyingglass").font(.title2.bold())
                Text("Discover movies and series, request missing titles, and follow their status through your Seerr server.").foregroundStyle(Color.reelMuted)
            }
            .listRowBackground(Color.reelSurface)
            Section("Seerr connection") {
                TextField("Server address", text: $server)
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .accessibilityIdentifier("seerrServer")
                if showSuggestedAddress {
                    suggestedAddressButton
                }
                authMethodPicker

                switch authMethod {
                case .apiKey:
                    SecureField("Seerr API key", text: $apiKey).accessibilityIdentifier("seerrAPIKey")
                case .jellyfin:
                    TextField("Jellyfin username", text: $username).textContentType(.username).accessibilityIdentifier("seerrUsername")
                    SecureField("Jellyfin password", text: $password).textContentType(.password).accessibilityIdentifier("seerrPassword")
                case .local:
                    TextField("Seerr email", text: $email)
                        .keyboardType(.emailAddress)
                        .textContentType(.emailAddress)
                        .accessibilityIdentifier("seerrEmail")
                    SecureField("Seerr password", text: $password)
                        .textContentType(.password)
                        .accessibilityIdentifier("seerrPassword")
                }

                Text(authFootnote).font(.footnote).foregroundStyle(Color.reelMuted)

                if server.lowercased().hasPrefix("http:") {
                    Text("HTTP sends this sign-in unencrypted. Use trusted Wi-Fi or Tailscale, or connect with HTTPS.").font(.footnote).foregroundStyle(Color.reelMuted)
                }
                #if targetEnvironment(simulator)
                Text("Real servers are read-only in Simulator. API keys can browse; Jellyfin sign-in and request changes are blocked. Loopback test servers support the complete workflow.").font(.footnote).foregroundStyle(Color.reelBlue)
                #endif
            }
            .disabled(store.connecting)
            .listRowBackground(Color.reelSurface)

            if let error = error ?? store.error {
                Section { Text(error).foregroundStyle(.orange).accessibilityIdentifier("seerrConnectError") }
                    .listRowBackground(Color.reelSurface)
            }
            Section {
                Button { connect() } label: {
                    HStack {
                        if store.connecting { ProgressView() }
                        Text(store.connecting ? "Connecting…" : "Connect Seerr")
                        Spacer()
                        Image(systemName: "arrow.right")
                    }
                }
                .disabled(!canConnect)
                .accessibilityIdentifier("seerrConnect")
            } footer: {
                Text("This connection belongs to your current Reel server and account. Each saved Jellyfin connection can use its own Seerr server.")
            }
            .listRowBackground(Color.reelSurface)
        }
        .modifier(ReadableColumn())
        .scrollContentBackground(.hidden)
    }

    private func connect() {
        error = nil
        connectionTask = Task {
            do {
                switch authMethod {
                case .apiKey:
                    try await store.connect(server: server, key: apiKey, username: "", password: "", usingKey: true, accountID: accountID)
                case .jellyfin:
                    try await store.connect(server: server, key: "", username: username, password: password, usingKey: false, accountID: accountID)
                case .local:
                    try await store.connectLocal(server: server, email: email, password: password, accountID: accountID)
                }
                password = ""; apiKey = ""
                Task { await store.refreshPendingCount() }
                if cancellable { dismiss() }
            } catch is CancellationError { }
            catch { self.error = error.localizedDescription }
        }
    }
}

// MARK: - Studio Library Hub

private enum SeerrDiscoverFeed: String, CaseIterable, Identifiable {
    case trending = "Trending"
    case movies = "Movies"
    case series = "Series"
    case upcoming = "Upcoming"
    case watchlist = "Watchlist"
    case genres = "Genres"
    case hubs = "Studios & Networks"

    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .trending: "flame"
        case .movies: "film"
        case .series: "tv"
        case .upcoming: "calendar"
        case .watchlist: "bookmark"
        case .genres: "square.grid.2x2"
        case .hubs: "sparkles.tv"
        }
    }
}

private enum SeerrManageFilter: String, CaseIterable, Identifiable {
    case pending, approved, processing, failed, all

    var id: String { rawValue }
    var label: String {
        switch self {
        case .pending: "Pending"
        case .approved: "Approved"
        case .processing: "Processing"
        case .failed: "Failed"
        case .all: "All"
        }
    }
}

private enum SeerrIssueFilter: String, CaseIterable, Identifiable {
    case open, resolved

    var id: String { rawValue }
    var label: String { self == .open ? "Open" : "Resolved" }
}

private struct SeerrLibraryView: View {
    let api: SeerrAPI
    let user: SeerrUser
    let accountID: String
    let store: SeerrStore
    init(api: SeerrAPI, user: SeerrUser, accountID: String, store: SeerrStore, initialSection: String = "Discover") {
        self.api = api
        self.user = user
        self.accountID = accountID
        self.store = store
        _section = State(initialValue: initialSection)
    }

    @Environment(\.foldCrease) private var foldCrease
    @Environment(\.onFoldable) private var onFoldable
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var section: String
    @State private var discoverFeed: SeerrDiscoverFeed = .trending
    @State private var discoverFilter = SeerrDiscoverFilter()
    @State private var showingFilters = false
    @State private var genreKind: SeerrMediaKind = .movie
    @State private var genreSliders: [SeerrGenreSliderItem] = []

    @State private var query = ""
    @State private var titles: [SeerrTitle] = []
    @State private var requests: [SeerrRequest] = []
    @State private var manageFilter: SeerrManageFilter = .pending
    @State private var managedRequests: [SeerrRequest] = []
    @State private var managedTotal = 0
    @State private var issueFilter: SeerrIssueFilter = .open
    @State private var issues: [SeerrIssue] = []
    @State private var issueTotal = 0

    @State private var page = 0
    @State private var totalPages = 1
    @State private var requestTotal = 0
    @State private var loading = false
    @State private var error: String?
    @State private var generation = UUID()
    @State private var cancelling: SeerrRequest?
    @State private var changingRequestID: Int?
    @State private var actionBanner: String?
    @State private var bannerTask: Task<Void, Never>?
    @State private var selectedRequestID: Int?
    @State private var selectedManagedRequestID: Int?
    @State private var selectedIssueID: Int?
    @State private var loadedRequestTitles: [Int: SeerrTitle] = [:]

    private var sections: [String] {
        var result = ["Discover", "My requests"]
        if user.canManageRequests { result.append("Manage") }
        if user.canViewIssues { result.append("Issues") }
        return result
    }

    private var activeFilterKind: SeerrMediaKind {
        discoverFeed == .series ? .tv : .movie
    }

    private var activeRequest: SeerrRequest? {
        requests.first(where: { $0.id == selectedRequestID }) ?? requests.first
    }

    private var activeManagedRequest: SeerrRequest? {
        managedRequests.first(where: { $0.id == selectedManagedRequestID }) ?? managedRequests.first
    }

    private var activeIssue: SeerrIssue? {
        issues.first(where: { $0.id == selectedIssueID }) ?? issues.first
    }

    private var displayedRequestCount: Int {
        max(requestTotal, requests.count)
    }

    private var visibleTitles: [SeerrTitle] {
        if discoverFilter.hideAvailable && query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return titles.filter { ($0.mediaInfo?.status(is4k: false) ?? 1) != 5 }
        }
        return titles
    }

    private var key: String {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        switch section {
        case "Discover":
            return "Discover|\(trimmed)|\(discoverFeed.rawValue)|\(genreKind.rawValue)|\(discoverFilter.genreID ?? -1)|\(discoverFilter.minRating ?? -1)|\(discoverFilter.yearFrom ?? -1)|\(discoverFilter.sortBy.rawValue)"
        case "Manage":
            return "Manage|\(manageFilter.rawValue)"
        case "Issues":
            return "Issues|\(issueFilter.rawValue)"
        default:
            return "My requests"
        }
    }

    var body: some View {
        GeometryReader { geometry in
            let spread = FoldSpread(crease: foldCrease, in: geometry.frame(in: .global))
            let margin = AdaptiveLayout.margin(regular: horizontalSizeClass == .regular, width: geometry.size.width)
            contentBody(size: geometry.size, margin: margin, spread: spread)
        }
        .background(Color.reelBackground)
        .searchable(text: $query, prompt: "Discover a movie or series")
        .task(id: key) {
            if !query.isEmpty {
                do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            }
            await load(reset: true)
        }
        .onChange(of: query) { _, value in
            if !value.isEmpty { section = "Discover" }
        }
        .onDisappear { bannerTask?.cancel() }
        .onChange(of: discoverFilter) { oldValue, newValue in
            let changedServerFilter = oldValue.genreID != newValue.genreID
                || oldValue.minRating != newValue.minRating
                || oldValue.yearFrom != newValue.yearFrom
                || oldValue.sortBy != newValue.sortBy
            if changedServerFilter && discoverFeed != .movies && discoverFeed != .series {
                discoverFeed = .movies
            }
        }
        .sheet(isPresented: $showingFilters) {
            SeerrDiscoverFiltersSheet(
                kind: activeFilterKind,
                genres: genreSliders,
                filter: $discoverFilter
            )
            .clearOfCrease()
        }
        .confirmationDialog(
            "Cancel this pending request?",
            isPresented: Binding(get: { cancelling != nil }, set: { if !$0 { cancelling = nil } }),
            titleVisibility: .visible,
            presenting: cancelling
        ) { request in
            Button("Cancel request", role: .destructive) {
                cancelling = nil
                Task {
                    changingRequestID = request.id
                    defer { changingRequestID = nil }
                    do {
                        try await api.cancel(request, user: user)
                        await store.refreshPendingCount()
                        await load(reset: true)
                    } catch {
                        self.error = error.localizedDescription
                    }
                }
            }
        } message: { _ in Text("This removes the pending request from Seerr.") }
    }

    @ViewBuilder private func contentBody(size: CGSize, margin: CGFloat, spread: FoldSpread?) -> some View {
        let pageWidth = spread.map { $0.leadingWidth - FoldSpread.gutter }
        let emptyCurrent: Bool = {
            switch section {
            case "Discover":
                if discoverFeed == .genres && query.isEmpty { return genreSliders.isEmpty }
                if discoverFeed == .hubs && query.isEmpty { return false }
                return titles.isEmpty
            case "Manage": return managedRequests.isEmpty
            case "Issues": return issues.isEmpty
            default: return requests.isEmpty
            }
        }()

        if loading && emptyCurrent {
            VStack(alignment: .leading, spacing: 12) {
                seerrHeader(size: size, margin: margin, spread: spread)
                ProgressView("Opening Seerr…")
                    .frame(width: pageWidth)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: pageWidth == nil ? .center : .leading)
            }
        } else if let error, emptyCurrent {
            VStack(alignment: .leading, spacing: 12) {
                seerrHeader(size: size, margin: margin, spread: spread)
                FailureView(message: error) { Task { await load(reset: true) } }
                    .frame(width: pageWidth)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: pageWidth == nil ? .center : .leading)
            }
        } else {
            switch section {
            case "Discover":
                if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && discoverFeed == .genres {
                    genresDirectory(size: size, margin: margin, spread: spread)
                } else if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && discoverFeed == .hubs {
                    curatedHubsDirectory(size: size, margin: margin, spread: spread)
                } else {
                    discovery(size: size, margin: margin, spread: spread)
                }
            case "Manage":
                if let spread, !dynamicTypeSize.isAccessibilitySize {
                    bookManageSplit(size: size, margin: margin, spread: spread)
                } else if spread == nil && size.width >= 680 && !dynamicTypeSize.isAccessibilitySize {
                    wideFlatManageGrid(size: size, margin: margin)
                } else {
                    manageList
                }
            case "Issues":
                if let spread, !dynamicTypeSize.isAccessibilitySize {
                    bookIssuesSplit(size: size, margin: margin, spread: spread)
                } else if spread == nil && size.width >= 680 && !dynamicTypeSize.isAccessibilitySize {
                    wideFlatIssuesGrid(size: size, margin: margin)
                } else {
                    issuesList
                }
            default:
                if let spread, !dynamicTypeSize.isAccessibilitySize {
                    bookRequestsSplit(size: size, margin: margin, spread: spread)
                } else if spread == nil && size.width >= 680 && !dynamicTypeSize.isAccessibilitySize {
                    wideFlatRequestsGrid(size: size, margin: margin)
                } else {
                    requestList
                }
            }
        }
    }

    private var showsDiscoverFeedStrip: Bool {
        section == "Discover" && query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var sectionPicker: some View {
        Picker("Requests view", selection: $section) {
            ForEach(sections, id: \.self) { label in
                Text(label).tag(label)
            }
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("seerrSection")
    }

    @ViewBuilder private func seerrHeader(size: CGSize, margin: CGFloat, spread: FoldSpread?) -> some View {
        let pageWidth = spread.map { $0.leadingWidth - FoldSpread.gutter }
        VStack(alignment: .leading, spacing: 6) {
            if let spread, !dynamicTypeSize.isAccessibilitySize {
                let leftWidth = max(0, spread.leadingWidth - FoldSpread.gutter)
                let rightWidth = max(0, size.width - spread.trailingStart - FoldSpread.gutter)
                let creaseGap = spread.crease.width + 2 * FoldSpread.gutter
                let compactPage = leftWidth < 360
                HStack(alignment: .center, spacing: 0) {
                    sectionPicker
                        .controlSize(compactPage ? .small : .regular)
                        .environment(\.dynamicTypeSize, (compactPage && sections.count > 2) ? .xSmall : dynamicTypeSize)
                        .padding(.leading, compactPage ? 8 : margin)
                        .frame(width: leftWidth, alignment: .leading)
                        .clipped()

                    Color.clear.frame(width: creaseGap)

                    Group {
                        if showsDiscoverFeedStrip {
                            discoverFeedStrip(leadingMargin: 0, trailingMargin: margin, fadeLeading: false)
                        } else if section == "Discover" {
                            searchHeaderSummary(trailingMargin: margin)
                        } else if section == "Manage" {
                            manageFilterStrip(leadingMargin: 0, trailingMargin: margin)
                        } else if section == "Issues" {
                            issueFilterStrip(leadingMargin: 0, trailingMargin: margin)
                        } else {
                            myRequestsHeaderSummary(rightWidth: rightWidth, trailingMargin: margin)
                        }
                    }
                    .frame(width: rightWidth, alignment: .leading)
                    .clipped()
                }
            } else if spread == nil && size.width >= 760 && !dynamicTypeSize.isAccessibilitySize {
                HStack(alignment: .center, spacing: 12) {
                    sectionPicker
                        .frame(maxWidth: sections.count > 2 ? 380 : 230)
                        .padding(.leading, margin)
                    if showsDiscoverFeedStrip {
                        discoverFeedStrip(leadingMargin: 0, trailingMargin: margin, fadeLeading: true)
                    } else if section == "Discover" {
                        searchHeaderSummary(trailingMargin: margin)
                    } else if section == "Manage" {
                        manageFilterStrip(leadingMargin: 0, trailingMargin: margin)
                    } else if section == "Issues" {
                        issueFilterStrip(leadingMargin: 0, trailingMargin: margin)
                    } else {
                        myRequestsHeaderSummary(rightWidth: size.width * 0.5, trailingMargin: margin)
                    }
                }
            } else {
                sectionPicker
                    .padding(.horizontal, margin)
                if showsDiscoverFeedStrip {
                    discoverFeedStrip(leadingMargin: margin, trailingMargin: margin, fadeLeading: false)
                } else if section == "Manage" {
                    manageFilterStrip(leadingMargin: margin, trailingMargin: margin)
                } else if section == "Issues" {
                    issueFilterStrip(leadingMargin: margin, trailingMargin: margin)
                } else if section == "My requests" {
                    myRequestsHeaderSummary(rightWidth: size.width - margin * 2, trailingMargin: margin)
                        .padding(.leading, margin)
                }
            }

            if api.isSimulatorPreview || actionBanner != nil {
                let bannerLeading = (spread != nil && !dynamicTypeSize.isAccessibilitySize && (pageWidth ?? 999) < 360) ? 12 : margin
                HStack(spacing: 10) {
                    if api.isSimulatorPreview {
                        Label("Preview · request changes off", systemImage: "eye")
                            .font(.caption)
                            .foregroundStyle(Color.reelBlue)
                    }
                    if let actionBanner {
                        Label(actionBanner, systemImage: "checkmark.circle.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.reelBlue)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .background(Color.reelSurfaceRaised, in: Capsule())
                    }
                    Spacer(minLength: 0)
                }
                .padding(.leading, bannerLeading)
                .padding(.trailing, spread == nil ? margin : 0)
                .frame(width: pageWidth, alignment: .leading)
            }
        }
        .padding(.top, 2)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func myRequestsHeaderSummary(rightWidth: CGFloat, trailingMargin: CGFloat) -> some View {
        let total = displayedRequestCount
        let pendingCount = requests.filter { $0.status == 1 }.count
        let compact = rightWidth < 360
        return ScrollView(.horizontal) {
            HStack(spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: "tray.full")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.reelBlue)
                    Text(total == 1 ? "1 request" : "\(total) requests")
                        .font(.footnote.weight(.semibold))
                        .monospacedDigit()
                        .fixedSize(horizontal: true, vertical: false)
                }
                .padding(.horizontal, 11)
                .frame(height: 34)
                .foregroundStyle(Color.reelText)
                .background(Color.reelSurfaceRaised, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.reelHairline, lineWidth: 1))

                if pendingCount > 0 {
                    HStack(spacing: 4) {
                        Image(systemName: "clock.fill")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(SeerrStatusPalette.pending)
                        Text("\(pendingCount) pending")
                            .font(.footnote.weight(.semibold))
                            .monospacedDigit()
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 34)
                    .foregroundStyle(Color.reelText)
                    .background(SeerrStatusPalette.pending.opacity(0.14), in: Capsule())
                    .overlay(Capsule().strokeBorder(SeerrStatusPalette.pending.opacity(0.35), lineWidth: 1))
                }

                Button {
                    ReelHaptics.selection()
                    section = "Discover"
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "sparkle.magnifyingglass")
                            .font(.caption.weight(.semibold))
                        Text(compact ? "Discover" : "Browse Discover")
                            .font(.footnote.weight(.semibold))
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .padding(.horizontal, 11)
                    .frame(height: 34)
                    .foregroundStyle(Color.reelBlue)
                    .background(Color.reelBlue.opacity(0.14), in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.reelBlue.opacity(0.35), lineWidth: 1))
                    .padding(.vertical, 3)
                    .frame(minHeight: 40)
                    .contentShape(Rectangle())
                }
                .buttonStyle(ReelCardButtonStyle(scale: 0.96))
            }
        }
        .contentMargins(.leading, 0, for: .scrollContent)
        .contentMargins(.trailing, trailingMargin, for: .scrollContent)
        .scrollIndicators(.hidden)
        .fixedSize(horizontal: false, vertical: true)
        .clipped()
    }

    private func searchHeaderSummary(trailingMargin: CGFloat) -> some View {
        let count = visibleTitles.count
        return HStack(spacing: 8) {
            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.reelBlue)
                Text(count == 1 ? "1 result" : "\(count) results")
                    .font(.footnote.weight(.semibold))
                    .monospacedDigit()
                    .fixedSize(horizontal: true, vertical: false)
            }
            .padding(.horizontal, 11)
            .frame(height: 34)
            .foregroundStyle(Color.reelText)
            .background(Color.reelSurfaceRaised, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.reelHairline, lineWidth: 1))

            Button {
                ReelHaptics.selection()
                query = ""
            } label: {
                Text("Clear")
                    .font(.footnote.weight(.semibold))
                    .padding(.horizontal, 11)
                    .frame(height: 34)
                    .foregroundStyle(Color.reelBlue)
                    .background(Color.reelBlue.opacity(0.14), in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.reelBlue.opacity(0.35), lineWidth: 1))
                    .padding(.vertical, 3)
                    .frame(minHeight: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(ReelCardButtonStyle(scale: 0.96))

            Spacer(minLength: 0)
        }
        .padding(.trailing, trailingMargin)
    }

    private var seerrListHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionPicker
            if section == "Manage" {
                manageFilterStrip(leadingMargin: 0, trailingMargin: 0)
            } else if section == "Issues" {
                issueFilterStrip(leadingMargin: 0, trailingMargin: 0)
            }
            if api.isSimulatorPreview {
                Label("Preview · request changes off", systemImage: "eye")
                    .font(.caption)
                    .foregroundStyle(Color.reelBlue)
            }
            if let actionBanner {
                Label(actionBanner, systemImage: "checkmark.circle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.reelBlue)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(Color.reelSurfaceRaised, in: Capsule())
            }
        }
        .padding(.vertical, 4)
        .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 8, trailing: 0))
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }

    private func discoverFeedStrip(leadingMargin: CGFloat, trailingMargin: CGFloat, fadeLeading: Bool) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                ForEach(SeerrDiscoverFeed.allCases) { feed in
                    let selected = discoverFeed == feed
                    Button {
                        ReelHaptics.selection()
                        discoverFeed = feed
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: feed.symbol)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(selected ? Color.reelBackground : Color.reelBlue)
                            Text(feed.rawValue)
                                .font(.footnote.weight(.semibold))
                                .fixedSize(horizontal: true, vertical: false)
                        }
                        .padding(.horizontal, 11)
                        .frame(height: 34)
                        .foregroundStyle(selected ? Color.reelBackground : Color.reelText)
                        .background(selected ? Color.reelBlue : Color.reelSurfaceRaised, in: Capsule())
                        .overlay(Capsule().strokeBorder(selected ? Color.clear : Color.reelHairline, lineWidth: 1))
                        .padding(.vertical, 3)
                        .frame(minHeight: 40)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(ReelCardButtonStyle(scale: 0.96))
                    .accessibilityIdentifier("seerrFeed-\(feed.rawValue)")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }

                Button {
                    ReelHaptics.selection()
                    showingFilters = true
                    Task {
                        if genreSliders.isEmpty {
                            genreSliders = (try? await api.genreSliders(kind: activeFilterKind)) ?? []
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "line.3.horizontal.decrease.circle")
                            .font(.caption.weight(.semibold))
                        Text(discoverFilter.isActive ? "Filters · On" : "Filters")
                            .font(.footnote.weight(.semibold))
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .padding(.horizontal, 11)
                    .frame(height: 34)
                    .foregroundStyle(discoverFilter.isActive ? Color.reelBlue : Color.reelText)
                    .background(discoverFilter.isActive ? Color.reelBlue.opacity(0.18) : Color.reelSurface, in: Capsule())
                    .overlay(Capsule().strokeBorder(discoverFilter.isActive ? Color.reelBlue.opacity(0.5) : Color.reelHairline, lineWidth: 1))
                    .padding(.vertical, 3)
                    .frame(minHeight: 40)
                    .contentShape(Rectangle())
                }
                .buttonStyle(ReelCardButtonStyle(scale: 0.96))
                .accessibilityIdentifier("seerrDiscoverFilters")
            }
        }
        .contentMargins(.leading, leadingMargin, for: .scrollContent)
        .contentMargins(.trailing, trailingMargin, for: .scrollContent)
        .scrollIndicators(.hidden)
        .fixedSize(horizontal: false, vertical: true)
        .clipped()
        .mask {
            if fadeLeading {
                HStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                        .frame(width: 10)
                    Color.black
                }
            } else {
                Color.black
            }
        }
    }

    private func manageFilterStrip(leadingMargin: CGFloat, trailingMargin: CGFloat) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                ForEach(SeerrManageFilter.allCases) { option in
                    let selected = manageFilter == option
                    Button {
                        ReelHaptics.selection()
                        manageFilter = option
                    } label: {
                        Text(option.label)
                            .font(.footnote.weight(.semibold))
                            .padding(.horizontal, 13)
                            .frame(height: 34)
                            .foregroundStyle(selected ? Color.reelBackground : Color.reelText)
                            .background(selected ? Color.reelBlue : Color.reelSurfaceRaised, in: Capsule())
                            .overlay(Capsule().strokeBorder(selected ? Color.clear : Color.reelHairline, lineWidth: 1))
                            .padding(.vertical, 3)
                            .frame(minHeight: 40)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("seerrManageFilter-\(option.rawValue)")
                }
            }
        }
        .contentMargins(.leading, leadingMargin, for: .scrollContent)
        .contentMargins(.trailing, trailingMargin, for: .scrollContent)
        .scrollIndicators(.hidden)
        .fixedSize(horizontal: false, vertical: true)
        .clipped()
    }

    private func issueFilterStrip(leadingMargin: CGFloat, trailingMargin: CGFloat) -> some View {
        HStack(spacing: 6) {
            ForEach(SeerrIssueFilter.allCases) { option in
                let selected = issueFilter == option
                Button {
                    ReelHaptics.selection()
                    issueFilter = option
                } label: {
                    Text(option.label)
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, 14)
                        .frame(height: 34)
                        .foregroundStyle(selected ? Color.reelBackground : Color.reelText)
                        .background(selected ? Color.reelBlue : Color.reelSurfaceRaised, in: Capsule())
                        .overlay(Capsule().strokeBorder(selected ? Color.clear : Color.reelHairline, lineWidth: 1))
                        .padding(.vertical, 3)
                        .frame(minHeight: 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("seerrIssueFilter-\(option.rawValue)")
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, leadingMargin)
        .padding(.trailing, trailingMargin)
    }

    // MARK: - Discovery Grid & Spotlight

    private func discovery(size: CGSize, margin: CGFloat, spread: FoldSpread?) -> some View {
        let pageWidth = spread.map { $0.leadingWidth - FoldSpread.gutter }
        let minimum: CGFloat = horizontalSizeClass == .regular
            ? (spread == nil && onFoldable ? 136 : 156)
            : 148
        let grid = PosterGrid.resolve(
            availableWidth: size.width,
            margin: margin,
            minimum: minimum,
            spacing: 16,
            single: false,
            spread: spread
        )
        let spotlightWidth = size.width - margin * 2
        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                seerrHeader(size: size, margin: margin, spread: spread)

                if visibleTitles.isEmpty {
                    if let spread, !dynamicTypeSize.isAccessibilitySize {
                        let leftWidth = max(0, spread.leadingWidth - FoldSpread.gutter)
                        let rightWidth = max(0, size.width - spread.trailingStart - FoldSpread.gutter)
                        let creaseGap = spread.crease.width + 2 * FoldSpread.gutter
                        HStack(alignment: .top, spacing: 0) {
                            ContentUnavailableView(
                                "No titles found",
                                systemImage: "magnifyingglass",
                                description: Text(discoverFilter.hideAvailable && !titles.isEmpty
                                    ? "Every loaded title is already in your library. Turn off Hide already available or load more."
                                    : "Try another title or clear the search to discover trending movies and series.")
                            )
                            .frame(width: leftWidth)
                            .frame(minHeight: 260)

                            Color.clear.frame(width: creaseGap)

                            spotlightExploreCompanionCard(
                                width: max(200, rightWidth - margin),
                                height: 196,
                                compact: rightWidth < 360
                            )
                            .padding(.trailing, margin)
                            .padding(.top, 20)
                            .frame(width: rightWidth, alignment: .topLeading)
                        }
                    } else {
                        ContentUnavailableView(
                            "No titles found",
                            systemImage: "magnifyingglass",
                            description: Text(discoverFilter.hideAvailable && !titles.isEmpty
                                ? "Every loaded title is already in your library. Turn off Hide already available or load more."
                                : "Try another title or clear the search to discover trending movies and series.")
                        )
                        .frame(width: pageWidth)
                        .frame(maxWidth: .infinity, minHeight: 280, alignment: pageWidth == nil ? .center : .leading)
                    }
                } else {
                    if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                       discoverFeed == .trending,
                       let featured = visibleTitles.first {
                        if let spread, !dynamicTypeSize.isAccessibilitySize {
                            let leftWidth = max(0, spread.leadingWidth - FoldSpread.gutter)
                            let rightWidth = max(0, size.width - spread.trailingStart - FoldSpread.gutter)
                            let creaseGap = spread.crease.width + 2 * FoldSpread.gutter
                            let compactPage = leftWidth < 360
                            let spotlightHeight: CGFloat = compactPage ? 178 : 196
                            let leftCardWidth = max(200, leftWidth - margin - grid.leadingInset)
                            let rightCardWidth = max(200, rightWidth - margin)
                            HStack(alignment: .top, spacing: 0) {
                                spotlightCard(
                                    featured,
                                    rank: 1,
                                    width: leftCardWidth,
                                    height: spotlightHeight,
                                    accessibilityID: "seerrSpotlightCard"
                                )
                                .padding(.leading, margin + grid.leadingInset)
                                .frame(width: leftWidth, alignment: .leading)
                                .clipped()

                                Color.clear.frame(width: creaseGap)

                                Group {
                                    if visibleTitles.count >= 2 {
                                        spotlightCard(
                                            visibleTitles[1],
                                            rank: 2,
                                            width: rightCardWidth,
                                            height: spotlightHeight,
                                            accessibilityID: "seerrSpotlightCardSecondary"
                                        )
                                    } else {
                                        spotlightExploreCompanionCard(
                                            width: rightCardWidth,
                                            height: spotlightHeight,
                                            compact: compactPage
                                        )
                                    }
                                }
                                .padding(.trailing, margin)
                                .frame(width: rightWidth, alignment: .leading)
                                .clipped()
                            }
                        } else {
                            spotlightCard(
                                featured,
                                rank: 1,
                                width: spotlightWidth,
                                height: 196,
                                accessibilityID: "seerrSpotlightCard"
                            )
                            .padding(.horizontal, margin)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }

                    LazyVGrid(columns: grid.columns(spacing: 16), alignment: .leading, spacing: 24) {
                        ForEach(visibleTitles, id: \.listingID) { title in
                            NavigationLink {
                                SeerrDetailView(initial: title, api: api, user: user, accountID: accountID)
                            } label: {
                                SeerrPosterCard(
                                    title: title,
                                    accountID: accountID,
                                    width: grid.width,
                                    showMediaStatusLine: true
                                )
                            }
                            .buttonStyle(ReelCardButtonStyle())
                            .accessibilityIdentifier("seerrTitle-\(title.listingID)")
                        }
                    }
                    .padding(.leading, grid.leadingInset)
                    .padding(.horizontal, margin)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                VStack(spacing: 0) {
                    if page < totalPages {
                        HStack {
                            Spacer()
                            Button("Load more titles") { Task { await load(reset: false) } }
                                .buttonStyle(QuietButton())
                                .disabled(loading)
                                .accessibilityIdentifier("seerrLoadMore")
                            Spacer()
                        }
                        .padding(.vertical, 8)
                    }
                    feedback
                }
                .frame(width: pageWidth)
                .frame(maxWidth: .infinity, alignment: pageWidth == nil ? .center : .leading)
            }
            .padding(.bottom, 28)
        }
        .accessibilityIdentifier("seerrDiscoverScroll")
        .refreshable { await load(reset: true) }
    }

    private func spotlightCard(
        _ title: SeerrTitle,
        rank: Int,
        width: CGFloat,
        height: CGFloat,
        accessibilityID: String
    ) -> some View {
        let status = title.mediaInfo?.status(is4k: false) ?? 1
        let compact = width < 310
        return NavigationLink {
            SeerrDetailView(initial: title, api: api, user: user, accountID: accountID)
        } label: {
            ZStack(alignment: .bottomLeading) {
                SeerrArtwork(
                    path: title.backdropPath ?? title.posterPath,
                    backdrop: title.backdropPath != nil,
                    accountID: accountID
                )
                .frame(width: width, height: height)
                .overlay {
                    LinearGradient(
                        stops: [
                            .init(color: .black.opacity(0.15), location: 0),
                            .init(color: Color.reelBackground.opacity(0.55), location: 0.5),
                            .init(color: Color.reelBackground.opacity(0.95), location: 1)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }

                VStack(alignment: .leading, spacing: compact ? 5 : 6) {
                    WrapLayout(spacing: compact ? 4 : 6, lineSpacing: 4) {
                        SeerrGlassPill(text: "Trending #\(rank)", symbol: "flame.fill", tint: Color.reelBlue)
                        if let badge = SeerrStatusPalette.badge(for: status) {
                            SeerrGlassPill(text: badge.label, symbol: badge.symbol, tint: badge.color)
                        }
                        if let rating = title.voteAverage, rating > 0 {
                            SeerrGlassPill(text: String(format: "%.1f", rating), symbol: "star.fill", tint: Color.reelStar)
                        }
                    }
                    Text(title.displayTitle)
                        .font(compact ? .headline.bold() : .title3.bold())
                        .foregroundStyle(Color.reelText)
                        .lineLimit(1)
                    HStack(spacing: 8) {
                        Text([title.kind?.label ?? "", title.year].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Color.reelMuted)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        if compact {
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color.reelBlue)
                        } else {
                            Label("Details", systemImage: "chevron.right")
                                .labelStyle(.titleAndIcon)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color.reelBlue)
                        }
                    }
                }
                .padding(compact ? 12 : 16)
            }
            .frame(width: width, height: height, alignment: .bottomLeading)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.reelHairlineStrong, lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
        }
        .buttonStyle(ReelCardButtonStyle(scale: 0.985))
        .accessibilityIdentifier(accessibilityID)
    }

    private func spotlightExploreCompanionCard(width: CGFloat, height: CGFloat, compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: compact ? 8 : 10) {
            Text("Explore catalog")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.reelBlue)
            Text("Genres, studios & networks")
                .font(compact ? .headline.bold() : .title3.bold())
                .foregroundStyle(Color.reelText)
                .lineLimit(2)
            Text("Jump straight to curated hubs or refine by rating and year.")
                .font(.caption)
                .foregroundStyle(Color.reelMuted)
                .lineLimit(2)
            Spacer(minLength: 4)
            HStack(spacing: 8) {
                Button {
                    ReelHaptics.selection()
                    query = ""
                    discoverFeed = .genres
                } label: {
                    Label("Genres", systemImage: "square.grid.2x2")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 11)
                        .frame(height: 32)
                        .foregroundStyle(Color.reelBackground)
                        .background(Color.reelBlue, in: Capsule())
                }
                .buttonStyle(ReelCardButtonStyle(scale: 0.96))

                Button {
                    ReelHaptics.selection()
                    query = ""
                    discoverFeed = .hubs
                } label: {
                    Label(compact ? "Studios" : "Studios & Networks", systemImage: "sparkles.tv")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 11)
                        .frame(height: 32)
                        .foregroundStyle(Color.reelText)
                        .background(Color.reelSurfaceRaised, in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.reelHairlineStrong, lineWidth: 1))
                }
                .buttonStyle(ReelCardButtonStyle(scale: 0.96))
            }
        }
        .padding(compact ? 14 : 18)
        .frame(width: width, height: height, alignment: .topLeading)
        .background(
            LinearGradient(
                colors: [Color.reelSurfaceRaised, Color.reelSurface],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.reelHairlineStrong, lineWidth: 1)
        )
    }

    // MARK: - Genres & Curated Studios / Networks

    private func genresDirectory(size: CGSize, margin: CGFloat, spread: FoldSpread?) -> some View {
        let grid = PosterGrid.resolve(
            availableWidth: size.width,
            margin: margin,
            minimum: 172,
            spacing: 12,
            single: false,
            spread: spread
        )
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                seerrHeader(size: size, margin: margin, spread: spread)

                if let spread, !dynamicTypeSize.isAccessibilitySize {
                    let leftWidth = max(0, spread.leadingWidth - FoldSpread.gutter)
                    let rightWidth = max(0, size.width - spread.trailingStart - FoldSpread.gutter)
                    let creaseGap = spread.crease.width + 2 * FoldSpread.gutter
                    let compactPage = leftWidth < 360
                    HStack(alignment: .center, spacing: 0) {
                        Picker("Genre catalog", selection: $genreKind) {
                            Text("Movies").tag(SeerrMediaKind.movie)
                            Text("Series").tag(SeerrMediaKind.tv)
                        }
                        .pickerStyle(.segmented)
                        .controlSize(compactPage ? .small : .regular)
                        .padding(.leading, margin + grid.leadingInset)
                        .frame(width: leftWidth, alignment: .leading)
                        .accessibilityIdentifier("seerrGenreKindPicker")

                        Color.clear.frame(width: creaseGap)

                        HStack(spacing: 8) {
                            HStack(spacing: 5) {
                                Image(systemName: genreKind == .movie ? "film" : "tv")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Color.reelBlue)
                                Text("\(genreSliders.count) \(genreKind == .movie ? "movie" : "series") genres")
                                    .font(.footnote.weight(.medium))
                                    .monospacedDigit()
                                    .foregroundStyle(Color.reelMuted)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            if rightWidth >= 360 {
                                Text("Tap a genre to browse")
                                    .font(.caption)
                                    .foregroundStyle(Color.reelTertiary)
                                    .lineLimit(1)
                            }
                        }
                        .padding(.trailing, margin)
                        .frame(width: rightWidth, alignment: .leading)
                    }
                } else {
                    Picker("Genre catalog", selection: $genreKind) {
                        Text("Movies").tag(SeerrMediaKind.movie)
                        Text("Series").tag(SeerrMediaKind.tv)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, margin)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("seerrGenreKindPicker")
                }

                LazyVGrid(
                    columns: grid.columns(spacing: 12),
                    alignment: .leading,
                    spacing: 12
                ) {
                    ForEach(genreSliders) { genre in
                        NavigationLink {
                            SeerrGenreBrowseView(
                                genre: genre,
                                kind: genreKind,
                                api: api,
                                user: user,
                                accountID: accountID
                            )
                        } label: {
                            ZStack(alignment: .bottomLeading) {
                                SeerrArtwork(path: genre.backdropPath, backdrop: true, accountID: accountID)
                                    .frame(height: 112)
                                LinearGradient(
                                    colors: [.black.opacity(0.18), Color.reelBackground.opacity(0.88)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                                Text(genre.name)
                                    .font(.headline)
                                    .foregroundStyle(Color.reelText)
                                    .lineLimit(2)
                                    .padding(14)
                            }
                            .frame(width: grid.width, height: 112)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(Color.reelHairline, lineWidth: 1)
                            )
                        }
                        .buttonStyle(ReelCardButtonStyle())
                        .accessibilityIdentifier("seerrGenre-\(genre.id)")
                    }
                }
                .padding(.leading, grid.leadingInset)
                .padding(.horizontal, margin)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.bottom, 24)
        }
        .refreshable { await load(reset: true) }
    }

    private func curatedHubsDirectory(size: CGSize, margin: CGFloat, spread: FoldSpread?) -> some View {
        let grid = PosterGrid.resolve(
            availableWidth: size.width,
            margin: margin,
            minimum: 168,
            spacing: 12,
            single: false,
            spread: spread
        )
        return ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                seerrHeader(size: size, margin: margin, spread: spread)
                hubSection(
                    title: "TV Networks",
                    unitLabel: "networks",
                    hubs: SeerrCuratedHub.networks,
                    grid: grid,
                    availableWidth: size.width,
                    margin: margin,
                    spread: spread
                )
                hubSection(
                    title: "Film Studios",
                    unitLabel: "studios",
                    hubs: SeerrCuratedHub.studios,
                    grid: grid,
                    availableWidth: size.width,
                    margin: margin,
                    spread: spread
                )
            }
            .padding(.bottom, 24)
        }
    }

    private func hubSection(
        title: String,
        unitLabel: String,
        hubs: [SeerrCuratedHub],
        grid: PosterGrid,
        availableWidth: CGFloat,
        margin: CGFloat,
        spread: FoldSpread?
    ) -> some View {
        let compactCard = grid.width < 160
        return VStack(alignment: .leading, spacing: 12) {
            if let spread, !dynamicTypeSize.isAccessibilitySize {
                let leftWidth = max(0, spread.leadingWidth - FoldSpread.gutter)
                let rightWidth = max(0, availableWidth - spread.trailingStart - FoldSpread.gutter)
                let creaseGap = spread.crease.width + 2 * FoldSpread.gutter
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text(title)
                        .font(.title3.weight(.bold))
                        .tracking(-0.3)
                        .foregroundStyle(Color.reelText)
                        .padding(.leading, margin + grid.leadingInset)
                        .frame(width: leftWidth, alignment: .leading)

                    Color.clear.frame(width: creaseGap)

                    Text("\(hubs.count) \(unitLabel)")
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(Color.reelMuted)
                        .padding(.trailing, margin)
                        .frame(width: rightWidth, alignment: .trailing)
                }
            } else {
                Text(title)
                    .font(.title3.weight(.bold))
                    .tracking(-0.3)
                    .foregroundStyle(Color.reelText)
                    .padding(.horizontal, margin)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            LazyVGrid(
                columns: grid.columns(spacing: 12),
                alignment: .leading,
                spacing: 12
            ) {
                ForEach(hubs, id: \.uniqueID) { hub in
                    NavigationLink {
                        SeerrCuratedHubBrowseView(hub: hub, api: api, user: user, accountID: accountID)
                    } label: {
                        HStack(spacing: compactCard ? 9 : 12) {
                            Image(systemName: hub.symbol)
                                .font(compactCard ? .callout.weight(.semibold) : .title3.weight(.semibold))
                                .foregroundStyle(Color.reelBlue)
                                .frame(width: compactCard ? 32 : 38, height: compactCard ? 32 : 38)
                                .background(Color.reelBlue.opacity(0.14), in: RoundedRectangle(cornerRadius: compactCard ? 8 : 10, style: .continuous))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(hub.name)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(Color.reelText)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.85)
                                Text(hub.kind == .movie ? "Studio" : "Network")
                                    .font(.caption2)
                                    .foregroundStyle(Color.reelMuted)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(compactCard ? 10 : 12)
                        .frame(width: grid.width)
                        .frame(minHeight: compactCard ? 58 : 64)
                        .background(
                            LinearGradient(
                                colors: [Color.reelSurfaceRaised, Color.reelSurface],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(Color.reelHairline, lineWidth: 1)
                        )
                    }
                    .buttonStyle(ReelCardButtonStyle())
                    .accessibilityIdentifier("seerrHub-\(hub.uniqueID)")
                }
            }
            .padding(.leading, grid.leadingInset)
            .padding(.horizontal, margin)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Book Mode Master-Detail & Wide Flat Grids (My Requests, Manage, Issues)

    private func bookRequestsSplit(size: CGSize, margin: CGFloat, spread: FoldSpread) -> some View {
        let leftWidth = max(0, spread.leadingWidth - FoldSpread.gutter)
        let rightWidth = max(0, size.width - spread.trailingStart - FoldSpread.gutter)
        let creaseGap = spread.crease.width + 2 * FoldSpread.gutter
        let compactPage = leftWidth < 360
        let leadingPad: CGFloat = compactPage ? 12 : margin
        let selected = activeRequest

        return VStack(alignment: .leading, spacing: 8) {
            seerrHeader(size: size, margin: margin, spread: spread)

            HStack(alignment: .top, spacing: 0) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        if requests.isEmpty {
                            ContentUnavailableView(
                                "Your next request starts here",
                                systemImage: "tray",
                                description: Text("Find a title in Discover and request it. Its approval and availability will appear here.")
                            )
                            .frame(maxWidth: .infinity, minHeight: 280)
                        } else {
                            ForEach(requests) { request in
                                let isSelected = selected?.id == request.id
                                HStack(alignment: .center, spacing: 8) {
                                    SeerrRequestLink(
                                        request: request,
                                        api: api,
                                        user: user,
                                        accountID: accountID,
                                        showRequester: user.isAdmin && request.requestedBy?.id != user.id,
                                        compact: compactPage,
                                        isSelected: isSelected,
                                        onSelect: { loaded in
                                            if let loaded { loadedRequestTitles[request.id] = loaded }
                                            selectedRequestID = request.id
                                        },
                                        onTitleLoaded: { loaded in
                                            loadedRequestTitles[request.id] = loaded
                                        }
                                    )
                                    if user.canCancel(request) {
                                        Button { cancelling = request } label: {
                                            Image(systemName: "xmark.circle")
                                                .font(.system(size: 18, weight: .medium))
                                                .foregroundStyle(Color.reelMuted)
                                                .frame(width: 36, height: 36)
                                                .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        .disabled(api.isSimulatorPreview || loading || changingRequestID != nil)
                                        .accessibilityLabel("Cancel pending request")
                                        .accessibilityIdentifier("seerrCancel-\(request.id)")
                                    }
                                }
                                .padding(compactPage ? 10 : 12)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    isSelected ? Color.reelBlue.opacity(0.11) : Color.reelSurface,
                                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .strokeBorder(
                                            isSelected ? Color.reelBlue.opacity(0.75) : Color.reelHairline,
                                            lineWidth: isSelected ? 1.5 : 1
                                        )
                                )
                            }
                            if requests.count < requestTotal {
                                Button("Load more requests") { Task { await load(reset: false) } }
                                    .buttonStyle(QuietButton())
                                    .frame(maxWidth: .infinity)
                                    .disabled(loading)
                                    .accessibilityIdentifier("seerrMoreRequests")
                            }
                            feedback
                        }
                    }
                    .padding(.leading, leadingPad)
                    .padding(.trailing, 0)
                    .padding(.top, 4)
                    .padding(.bottom, 24)
                }
                .refreshable { await load(reset: true) }
                .accessibilityIdentifier("seerrRequestsList")
                .frame(width: leftWidth)
                .frame(maxHeight: .infinity, alignment: .topLeading)
                .clipped()

                Color.clear.frame(width: creaseGap)

                bookRequestInspectorPane(
                    selected: selected,
                    rightWidth: rightWidth,
                    margin: margin,
                    isManage: false
                )
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func bookManageSplit(size: CGSize, margin: CGFloat, spread: FoldSpread) -> some View {
        let leftWidth = max(0, spread.leadingWidth - FoldSpread.gutter)
        let rightWidth = max(0, size.width - spread.trailingStart - FoldSpread.gutter)
        let creaseGap = spread.crease.width + 2 * FoldSpread.gutter
        let compactPage = leftWidth < 360
        let leadingPad: CGFloat = compactPage ? 12 : margin
        let selected = activeManagedRequest

        return VStack(alignment: .leading, spacing: 8) {
            seerrHeader(size: size, margin: margin, spread: spread)

            HStack(alignment: .top, spacing: 0) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        if managedRequests.isEmpty {
                            ContentUnavailableView(
                                "Queue is clear",
                                systemImage: "checkmark.seal",
                                description: Text("There are no \(manageFilter.label.lowercased()) requests right now.")
                            )
                            .frame(maxWidth: .infinity, minHeight: 280)
                        } else {
                            ForEach(managedRequests) { request in
                                let isSelected = selected?.id == request.id
                                VStack(alignment: .leading, spacing: 10) {
                                    SeerrRequestLink(
                                        request: request,
                                        api: api,
                                        user: user,
                                        accountID: accountID,
                                        showRequester: true,
                                        compact: compactPage,
                                        isSelected: isSelected,
                                        onSelect: { loaded in
                                            if let loaded { loadedRequestTitles[request.id] = loaded }
                                            selectedManagedRequestID = request.id
                                        },
                                        onTitleLoaded: { loaded in
                                            loadedRequestTitles[request.id] = loaded
                                        }
                                    )
                                    manageActionButtons(for: request)
                                }
                                .padding(compactPage ? 10 : 12)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    isSelected ? Color.reelBlue.opacity(0.11) : Color.reelSurface,
                                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .strokeBorder(
                                            isSelected ? Color.reelBlue.opacity(0.75) : Color.reelHairline,
                                            lineWidth: isSelected ? 1.5 : 1
                                        )
                                )
                            }
                            if managedRequests.count < managedTotal {
                                Button("Load more requests") { Task { await load(reset: false) } }
                                    .buttonStyle(QuietButton())
                                    .frame(maxWidth: .infinity)
                                    .disabled(loading)
                            }
                            feedback
                        }
                    }
                    .padding(.leading, leadingPad)
                    .padding(.trailing, 0)
                    .padding(.top, 4)
                    .padding(.bottom, 24)
                }
                .refreshable { await load(reset: true) }
                .accessibilityIdentifier("seerrManageList")
                .frame(width: leftWidth)
                .frame(maxHeight: .infinity, alignment: .topLeading)
                .clipped()

                Color.clear.frame(width: creaseGap)

                bookRequestInspectorPane(
                    selected: selected,
                    rightWidth: rightWidth,
                    margin: margin,
                    isManage: true
                )
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func bookIssuesSplit(size: CGSize, margin: CGFloat, spread: FoldSpread) -> some View {
        let leftWidth = max(0, spread.leadingWidth - FoldSpread.gutter)
        let rightWidth = max(0, size.width - spread.trailingStart - FoldSpread.gutter)
        let creaseGap = spread.crease.width + 2 * FoldSpread.gutter
        let compactPage = leftWidth < 360
        let leadingPad: CGFloat = compactPage ? 12 : margin
        let selected = activeIssue

        return VStack(alignment: .leading, spacing: 8) {
            seerrHeader(size: size, margin: margin, spread: spread)

            HStack(alignment: .top, spacing: 0) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        if issues.isEmpty {
                            ContentUnavailableView(
                                issueFilter == .open ? "No open issues" : "No resolved issues",
                                systemImage: "checkmark.bubble",
                                description: Text(issueFilter == .open ? "Playback and metadata issues reported by users will appear here." : "Resolved issues will appear here.")
                            )
                            .frame(maxWidth: .infinity, minHeight: 280)
                        } else {
                            ForEach(issues) { issue in
                                let isSelected = selected?.id == issue.id
                                Button {
                                    ReelHaptics.selection()
                                    selectedIssueID = issue.id
                                } label: {
                                    SeerrIssueRow(issue: issue, api: api, accountID: accountID, compact: compactPage)
                                        .padding(compactPage ? 10 : 12)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .background(
                                            isSelected ? Color.reelBlue.opacity(0.11) : Color.reelSurface,
                                            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                                .strokeBorder(
                                                    isSelected ? Color.reelBlue.opacity(0.75) : Color.reelHairline,
                                                    lineWidth: isSelected ? 1.5 : 1
                                                )
                                        )
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("seerrIssueRow-\(issue.id)")
                                .accessibilityAddTraits(isSelected ? .isSelected : [])
                            }
                            if issues.count < issueTotal {
                                Button("Load more issues") { Task { await load(reset: false) } }
                                    .buttonStyle(QuietButton())
                                    .frame(maxWidth: .infinity)
                                    .disabled(loading)
                            }
                            feedback
                        }
                    }
                    .padding(.leading, leadingPad)
                    .padding(.trailing, 0)
                    .padding(.top, 4)
                    .padding(.bottom, 24)
                }
                .refreshable { await load(reset: true) }
                .accessibilityIdentifier("seerrIssuesList")
                .frame(width: leftWidth)
                .frame(maxHeight: .infinity, alignment: .topLeading)
                .clipped()

                Color.clear.frame(width: creaseGap)

                Group {
                    if let selected {
                        SeerrIssueDetailView(
                            issue: selected,
                            api: api,
                            user: user,
                            accountID: accountID,
                            embeddedInSplitView: true
                        ) {
                            Task { await load(reset: true) }
                        }
                        .id("split-issue-\(selected.id)")
                        .padding(.trailing, compactPage ? 0 : max(0, margin - 16))
                    } else {
                        bookEmptyIssuesCompanion(margin: margin, compact: compactPage)
                    }
                }
                .frame(width: rightWidth)
                .frame(maxHeight: .infinity, alignment: .topLeading)
                .clipped()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private func bookRequestInspectorPane(
        selected: SeerrRequest?,
        rightWidth: CGFloat,
        margin: CGFloat,
        isManage: Bool
    ) -> some View {
        let compactPage = rightWidth < 360
        let trailingOuter: CGFloat = compactPage ? 12 : margin
        Group {
            if let selected {
                if let tmdbId = selected.media?.tmdbId, let kind = selected.kind {
                    SeerrDetailView(
                        initial: loadedRequestTitles[selected.id] ?? SeerrTitle(id: tmdbId, mediaType: kind.rawValue),
                        api: api,
                        user: user,
                        accountID: accountID,
                        embeddedInSplitView: true,
                        embeddedEdgeInsets: EdgeInsets(top: 4, leading: 0, bottom: 24, trailing: trailingOuter),
                        onMutated: { Task { await load(reset: true) } }
                    )
                    .id("split-request-\(selected.id)")
                } else {
                    bookRequestFallbackInspector(selected, margin: trailingOuter)
                }
            } else {
                bookEmptyRequestsCompanion(margin: trailingOuter, isManage: isManage, compact: compactPage)
            }
        }
        .frame(width: rightWidth)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .clipped()
    }

    private func bookRequestFallbackInspector(_ request: SeerrRequest, margin: CGFloat) -> some View {
        let badge = SeerrStatusPalette.requestBadge(for: request)
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("\(request.kind?.label ?? "Media") request #\(request.id)")
                    .font(.title3.bold())
                    .foregroundStyle(Color.reelText)
                HStack(spacing: 6) {
                    SeerrGlassPill(text: request.statusLabel, symbol: badge.symbol, tint: badge.color)
                    if request.is4k == true {
                        SeerrGlassPill(text: "4K", tint: Color.reelBlue)
                    }
                }
                if let seasons = request.seasons, !seasons.isEmpty {
                    Text("Seasons " + seasons.map { String($0.seasonNumber) }.joined(separator: ", "))
                        .font(.subheadline)
                        .foregroundStyle(Color.reelMuted)
                }
                if let requester = request.requestedBy?.name {
                    Text("Requested by \(requester)")
                        .font(.subheadline)
                        .foregroundStyle(Color.reelMuted)
                }
                if let downloads = request.media?.activeDownloads, !downloads.isEmpty {
                    SeerrDownloadProgressCard(downloads: downloads)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.reelSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.reelHairline, lineWidth: 1))
            .padding(.trailing, margin)
            .padding(.top, 4)
        }
    }

    private func bookEmptyRequestsCompanion(margin: CGFloat, isManage: Bool, compact: Bool) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Image(systemName: isManage ? "checkmark.seal.fill" : "sparkle.magnifyingglass")
                    .font(.system(size: compact ? 22 : 26, weight: .semibold))
                    .foregroundStyle(isManage ? SeerrStatusPalette.available : Color.reelBlue)
                    .frame(width: compact ? 42 : 48, height: compact ? 42 : 48)
                    .background(
                        (isManage ? SeerrStatusPalette.available : Color.reelBlue).opacity(0.14),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                    )

                Text(isManage ? "All caught up" : "Ready to discover")
                    .font(compact ? .headline.bold() : .title3.bold())
                    .foregroundStyle(Color.reelText)

                Text(isManage
                    ? "Switch filters above to review approved, processing, or failed requests."
                    : "Browse trending releases, explore genres, or search for any movie or series to request it.")
                    .font(.subheadline)
                    .foregroundStyle(Color.reelMuted)
                    .fixedSize(horizontal: false, vertical: true)

                if isManage {
                    HStack(spacing: 8) {
                        Button {
                            ReelHaptics.selection()
                            manageFilter = manageFilter == .all ? .pending : .all
                        } label: {
                            Text(manageFilter == .all ? "Review pending" : "Show all requests")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(QuietButton())
                    }
                } else {
                    Button {
                        ReelHaptics.selection()
                        discoverFeed = .trending
                        section = "Discover"
                    } label: {
                        Label("Browse Trending", systemImage: "flame.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(PrimaryButton())

                    HStack(spacing: 8) {
                        Button {
                            ReelHaptics.selection()
                            discoverFeed = .genres
                            section = "Discover"
                        } label: {
                            Label("Genres", systemImage: "square.grid.2x2")
                                .font(.caption.weight(.semibold))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(QuietButton())

                        Button {
                            ReelHaptics.selection()
                            discoverFeed = .hubs
                            section = "Discover"
                        } label: {
                            Label(compact ? "Studios" : "Studios & Networks", systemImage: "sparkles.tv")
                                .font(.caption.weight(.semibold))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(QuietButton())
                    }
                }
            }
            .padding(compact ? 16 : 20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                LinearGradient(
                    colors: [Color.reelSurfaceRaised, Color.reelSurface],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.reelHairline, lineWidth: 1)
            )
            .padding(.trailing, margin)
            .padding(.top, 4)
        }
    }

    private func bookEmptyIssuesCompanion(margin: CGFloat, compact: Bool) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Image(systemName: "checkmark.bubble.fill")
                    .font(.system(size: compact ? 22 : 26, weight: .semibold))
                    .foregroundStyle(SeerrStatusPalette.available)
                    .frame(width: compact ? 42 : 48, height: compact ? 42 : 48)
                    .background(SeerrStatusPalette.available.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                Text(issueFilter == .open ? "Everything looks good" : "No resolved history")
                    .font(compact ? .headline.bold() : .title3.bold())
                    .foregroundStyle(Color.reelText)

                Text("Users can report video, audio, or subtitle problems directly from any available title.")
                    .font(.subheadline)
                    .foregroundStyle(Color.reelMuted)
                    .fixedSize(horizontal: false, vertical: true)

                Button {
                    ReelHaptics.selection()
                    issueFilter = issueFilter == .open ? .resolved : .open
                } label: {
                    Text(issueFilter == .open ? "Show resolved" : "Show open")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(QuietButton())
            }
            .padding(compact ? 16 : 20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                LinearGradient(
                    colors: [Color.reelSurfaceRaised, Color.reelSurface],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.reelHairline, lineWidth: 1)
            )
            .padding(.trailing, margin)
            .padding(.top, 4)
        }
    }

    private func wideFlatRequestsGrid(size: CGSize, margin: CGFloat) -> some View {
        let grid = PosterGrid.resolve(
            availableWidth: size.width,
            margin: margin,
            minimum: 340,
            spacing: 14,
            single: true,
            spread: nil,
            rowMinimum: 340
        )
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                seerrHeader(size: size, margin: margin, spread: nil)

                if requests.isEmpty {
                    ContentUnavailableView(
                        "Your next request starts here",
                        systemImage: "tray",
                        description: Text("Find a title in Discover and request it. Its approval and availability will appear here.")
                    )
                    .frame(maxWidth: .infinity, minHeight: 280)
                } else {
                    LazyVGrid(columns: grid.columns(spacing: 14), alignment: .leading, spacing: 14) {
                        ForEach(requests) { request in
                            HStack(alignment: .center, spacing: 10) {
                                SeerrRequestLink(
                                    request: request,
                                    api: api,
                                    user: user,
                                    accountID: accountID,
                                    showRequester: user.isAdmin && request.requestedBy?.id != user.id
                                )
                                if user.canCancel(request) {
                                    Button { cancelling = request } label: {
                                        Image(systemName: "xmark.circle")
                                            .font(.system(size: 18, weight: .medium))
                                            .foregroundStyle(Color.reelMuted)
                                            .frame(width: 40, height: 40)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(api.isSimulatorPreview || loading || changingRequestID != nil)
                                    .accessibilityLabel("Cancel pending request")
                                    .accessibilityIdentifier("seerrCancel-\(request.id)")
                                }
                            }
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.reelSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(Color.reelHairline, lineWidth: 1)
                            )
                        }
                    }
                    .padding(.horizontal, margin)

                    if requests.count < requestTotal {
                        HStack {
                            Spacer()
                            Button("Load more requests") { Task { await load(reset: false) } }
                                .buttonStyle(QuietButton())
                                .disabled(loading)
                                .accessibilityIdentifier("seerrMoreRequests")
                            Spacer()
                        }
                        .padding(.vertical, 6)
                    }
                    feedback
                }
            }
            .padding(.bottom, 28)
        }
        .refreshable { await load(reset: true) }
        .accessibilityIdentifier("seerrRequestsList")
    }

    private func wideFlatManageGrid(size: CGSize, margin: CGFloat) -> some View {
        let grid = PosterGrid.resolve(
            availableWidth: size.width,
            margin: margin,
            minimum: 340,
            spacing: 14,
            single: true,
            spread: nil,
            rowMinimum: 340
        )
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                seerrHeader(size: size, margin: margin, spread: nil)

                if managedRequests.isEmpty {
                    ContentUnavailableView(
                        "Queue is clear",
                        systemImage: "checkmark.seal",
                        description: Text("There are no \(manageFilter.label.lowercased()) requests right now.")
                    )
                    .frame(maxWidth: .infinity, minHeight: 280)
                } else {
                    LazyVGrid(columns: grid.columns(spacing: 14), alignment: .leading, spacing: 14) {
                        ForEach(managedRequests) { request in
                            VStack(alignment: .leading, spacing: 10) {
                                SeerrRequestLink(
                                    request: request,
                                    api: api,
                                    user: user,
                                    accountID: accountID,
                                    showRequester: true
                                )
                                manageActionButtons(for: request)
                            }
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.reelSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(Color.reelHairline, lineWidth: 1)
                            )
                        }
                    }
                    .padding(.horizontal, margin)

                    if managedRequests.count < managedTotal {
                        HStack {
                            Spacer()
                            Button("Load more requests") { Task { await load(reset: false) } }
                                .buttonStyle(QuietButton())
                                .disabled(loading)
                            Spacer()
                        }
                        .padding(.vertical, 6)
                    }
                    feedback
                }
            }
            .padding(.bottom, 28)
        }
        .refreshable { await load(reset: true) }
        .accessibilityIdentifier("seerrManageList")
    }

    private func wideFlatIssuesGrid(size: CGSize, margin: CGFloat) -> some View {
        let grid = PosterGrid.resolve(
            availableWidth: size.width,
            margin: margin,
            minimum: 340,
            spacing: 14,
            single: true,
            spread: nil,
            rowMinimum: 340
        )
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                seerrHeader(size: size, margin: margin, spread: nil)

                if issues.isEmpty {
                    ContentUnavailableView(
                        issueFilter == .open ? "No open issues" : "No resolved issues",
                        systemImage: "checkmark.bubble",
                        description: Text(issueFilter == .open ? "Playback and metadata issues reported by users will appear here." : "Resolved issues will appear here.")
                    )
                    .frame(maxWidth: .infinity, minHeight: 280)
                } else {
                    LazyVGrid(columns: grid.columns(spacing: 14), alignment: .leading, spacing: 14) {
                        ForEach(issues) { issue in
                            NavigationLink {
                                SeerrIssueDetailView(issue: issue, api: api, user: user, accountID: accountID) {
                                    Task { await load(reset: true) }
                                }
                            } label: {
                                SeerrIssueRow(issue: issue, api: api, accountID: accountID)
                                    .padding(14)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Color.reelSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .strokeBorder(Color.reelHairline, lineWidth: 1)
                                    )
                            }
                            .buttonStyle(ReelCardButtonStyle(scale: 0.985))
                            .accessibilityIdentifier("seerrIssueRow-\(issue.id)")
                        }
                    }
                    .padding(.horizontal, margin)

                    if issues.count < issueTotal {
                        HStack {
                            Spacer()
                            Button("Load more issues") { Task { await load(reset: false) } }
                                .buttonStyle(QuietButton())
                                .disabled(loading)
                            Spacer()
                        }
                        .padding(.vertical, 6)
                    }
                    feedback
                }
            }
            .padding(.bottom, 28)
        }
        .refreshable { await load(reset: true) }
        .accessibilityIdentifier("seerrIssuesList")
    }

    @ViewBuilder
    private func manageActionButtons(for request: SeerrRequest) -> some View {
        if user.canApproveOrDecline(request) || user.canRetry(request) {
            HStack(spacing: 10) {
                if user.canApproveOrDecline(request) {
                    Button {
                        Task { await performManageAction(request, action: .approve) }
                    } label: {
                        Label("Approve", systemImage: "checkmark")
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 36)
                            .foregroundStyle(Color.reelBackground)
                            .background(SeerrStatusPalette.available, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(api.isSimulatorPreview || changingRequestID != nil)
                    .accessibilityIdentifier("seerrApprove-\(request.id)")

                    Button {
                        Task { await performManageAction(request, action: .decline) }
                    } label: {
                        Label("Decline", systemImage: "xmark")
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 36)
                            .foregroundStyle(Color.reelText)
                            .background(SeerrStatusPalette.declined.opacity(0.28), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(SeerrStatusPalette.declined.opacity(0.5), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .disabled(api.isSimulatorPreview || changingRequestID != nil)
                    .accessibilityIdentifier("seerrDecline-\(request.id)")
                }
                if user.canRetry(request) {
                    Button {
                        Task { await performManageAction(request, action: .retry) }
                    } label: {
                        Label("Retry failed", systemImage: "arrow.clockwise")
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 36)
                            .foregroundStyle(Color.reelBackground)
                            .background(Color.reelBlue, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(api.isSimulatorPreview || changingRequestID != nil)
                    .accessibilityIdentifier("seerrRetry-\(request.id)")
                }
            }
        }
    }

    // MARK: - My Requests (Compact List)

    private var requestList: some View {
        List {
            Section {
                seerrListHeader
            }
            if requests.isEmpty {
                ContentUnavailableView(
                    "Your next request starts here",
                    systemImage: "tray",
                    description: Text("Find a title in Discover and request it. Its approval and availability will appear here.")
                )
                .listRowBackground(Color.clear)
            }
            ForEach(requests) { request in
                HStack(alignment: .center, spacing: 10) {
                    SeerrRequestLink(
                        request: request,
                        api: api,
                        user: user,
                        accountID: accountID,
                        showRequester: user.isAdmin && request.requestedBy?.id != user.id
                    )
                    if user.canCancel(request) {
                        Button { cancelling = request } label: {
                            Image(systemName: "xmark.circle").frame(width: 44, height: 44)
                        }
                        .buttonStyle(.borderless)
                        .disabled(api.isSimulatorPreview || loading || changingRequestID != nil)
                        .accessibilityLabel("Cancel pending request")
                        .accessibilityIdentifier("seerrCancel-\(request.id)")
                    }
                }
                .listRowBackground(Color.reelSurface)
            }
            if requests.count < requestTotal {
                Button("Load more requests") { Task { await load(reset: false) } }
                    .disabled(loading)
                    .accessibilityIdentifier("seerrMoreRequests")
                    .listRowBackground(Color.reelSurface)
            }
            feedback
        }
        .modifier(ReadableColumn())
        .scrollContentBackground(.hidden)
        .refreshable { await load(reset: true) }
        .accessibilityIdentifier("seerrRequestsList")
    }

    // MARK: - Admin Manage Queue (Compact List)

    private var manageList: some View {
        List {
            Section {
                seerrListHeader
            }
            if managedRequests.isEmpty {
                ContentUnavailableView(
                    "Queue is clear",
                    systemImage: "checkmark.seal",
                    description: Text("There are no \(manageFilter.label.lowercased()) requests right now.")
                )
                .listRowBackground(Color.clear)
            }
            ForEach(managedRequests) { request in
                VStack(alignment: .leading, spacing: 10) {
                    SeerrRequestLink(
                        request: request,
                        api: api,
                        user: user,
                        accountID: accountID,
                        showRequester: true
                    )
                    manageActionButtons(for: request)
                }
                .padding(.vertical, 4)
                .listRowBackground(Color.reelSurface)
            }
            if managedRequests.count < managedTotal {
                Button("Load more requests") { Task { await load(reset: false) } }
                    .disabled(loading)
                    .listRowBackground(Color.reelSurface)
            }
            feedback
        }
        .modifier(ReadableColumn())
        .scrollContentBackground(.hidden)
        .refreshable { await load(reset: true) }
        .accessibilityIdentifier("seerrManageList")
    }

    // MARK: - Issues Hub

    private var issuesList: some View {
        List {
            Section {
                seerrListHeader
            }
            if issues.isEmpty {
                ContentUnavailableView(
                    issueFilter == .open ? "No open issues" : "No resolved issues",
                    systemImage: "checkmark.bubble",
                    description: Text(issueFilter == .open ? "Playback and metadata issues reported by users will appear here." : "Resolved issues will appear here.")
                )
                .listRowBackground(Color.clear)
            }
            ForEach(issues) { issue in
                NavigationLink {
                    SeerrIssueDetailView(issue: issue, api: api, user: user, accountID: accountID) {
                        Task { await load(reset: true) }
                    }
                } label: {
                    SeerrIssueRow(issue: issue, api: api, accountID: accountID)
                }
                .listRowBackground(Color.reelSurface)
                .accessibilityIdentifier("seerrIssueRow-\(issue.id)")
            }
            if issues.count < issueTotal {
                Button("Load more issues") { Task { await load(reset: false) } }
                    .disabled(loading)
                    .listRowBackground(Color.reelSurface)
            }
            feedback
        }
        .modifier(ReadableColumn())
        .scrollContentBackground(.hidden)
        .refreshable { await load(reset: true) }
        .accessibilityIdentifier("seerrIssuesList")
    }

    @ViewBuilder private var feedback: some View {
        if loading && (!titles.isEmpty || !requests.isEmpty || !managedRequests.isEmpty || !issues.isEmpty) {
            ProgressView().padding()
        }
        if let error {
            VStack(spacing: 10) {
                Text(error).font(.footnote).foregroundStyle(.orange)
                Button("Try again") { Task { await load(reset: false) } }
            }
            .padding()
        }
    }

    private enum ManageAction { case approve, decline, retry }

    private func performManageAction(_ request: SeerrRequest, action: ManageAction) async {
        guard !api.isSimulatorPreview else { return }
        changingRequestID = request.id
        error = nil
        defer { changingRequestID = nil }
        do {
            switch action {
            case .approve:
                _ = try await api.approve(request, user: user)
                showActionBanner("Request approved")
            case .decline:
                _ = try await api.decline(request, user: user)
                showActionBanner("Request declined")
            case .retry:
                _ = try await api.retry(request, user: user)
                showActionBanner("Retry started")
            }
            ReelHaptics.success()
            await store.refreshPendingCount()
            await load(reset: true)
        } catch is CancellationError { }
        catch { self.error = error.localizedDescription }
    }

    private func showActionBanner(_ text: String) {
        bannerTask?.cancel()
        actionBanner = text
        bannerTask = Task { @MainActor in
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            if actionBanner == text { actionBanner = nil }
        }
    }

    private func load(reset: Bool) async {
        let current = UUID(); generation = current
        loading = true; error = nil
        let target = key
        if reset {
            titles = []
            requests = []
            managedRequests = []
            issues = []
            page = 0
            totalPages = 1
            requestTotal = 0
            managedTotal = 0
            issueTotal = 0
        }
        defer { if generation == current { loading = false } }
        do {
            switch section {
            case "Discover":
                let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    let result = try await api.browse(query: trimmed, page: page + 1)
                    try Task.checkCancellation()
                    guard generation == current, key == target else { return }
                    appendTitles(result)
                } else {
                    switch discoverFeed {
                    case .trending:
                        let result = try await api.browse(query: "", page: page + 1)
                        try Task.checkCancellation()
                        guard generation == current, key == target else { return }
                        appendTitles(result)
                    case .movies:
                        let result = try await api.discoverMovies(page: page + 1, filter: discoverFilter)
                        try Task.checkCancellation()
                        guard generation == current, key == target else { return }
                        appendTitles(result)
                    case .series:
                        let result = try await api.discoverTV(page: page + 1, filter: discoverFilter)
                        try Task.checkCancellation()
                        guard generation == current, key == target else { return }
                        appendTitles(result)
                    case .upcoming:
                        let nextPage = page + 1
                        async let moviesTask = try? api.discoverUpcomingMovies(page: nextPage)
                        async let tvTask = try? api.discoverUpcomingTV(page: nextPage)
                        let (moviesRes, tvRes) = await (moviesTask, tvTask)
                        try Task.checkCancellation()
                        guard generation == current, key == target else { return }
                        let combined = (moviesRes?.results ?? []) + (tvRes?.results ?? [])
                        if combined.isEmpty && moviesRes == nil && tvRes == nil {
                            throw SeerrError.unavailable
                        }
                        let existing = Set(titles.map(\.listingID))
                        let fresh = combined
                            .filter { $0.kind != nil && !existing.contains($0.listingID) }
                            .sorted { ($0.releaseDate ?? $0.firstAirDate ?? "9999") < ($1.releaseDate ?? $1.firstAirDate ?? "9999") }
                        titles.append(contentsOf: fresh)
                        page = nextPage
                        totalPages = min(500, max(moviesRes?.totalPages ?? 1, tvRes?.totalPages ?? 1))
                    case .watchlist:
                        let result = try await api.discoverWatchlist(page: page + 1)
                        try Task.checkCancellation()
                        guard generation == current, key == target else { return }
                        appendTitles(result)
                    case .genres:
                        let sliders = try await api.genreSliders(kind: genreKind)
                        try Task.checkCancellation()
                        guard generation == current, key == target else { return }
                        genreSliders = sliders
                    case .hubs:
                        return
                    }
                }
            case "Manage":
                let result = try await api.allRequests(filter: manageFilter.rawValue, skip: managedRequests.count)
                try Task.checkCancellation()
                guard generation == current, key == target else { return }
                let existing = Set(managedRequests.map(\.id))
                managedRequests.append(contentsOf: result.results.filter { !existing.contains($0.id) })
                managedTotal = result.pageInfo.results
                if selectedManagedRequestID == nil || !managedRequests.contains(where: { $0.id == selectedManagedRequestID }) {
                    selectedManagedRequestID = managedRequests.first?.id
                }
            case "Issues":
                let result = try await api.issues(filter: issueFilter.rawValue, skip: issues.count)
                try Task.checkCancellation()
                guard generation == current, key == target else { return }
                let existing = Set(issues.map(\.id))
                issues.append(contentsOf: result.results.filter { !existing.contains($0.id) })
                issueTotal = result.pageInfo.results
                if selectedIssueID == nil || !issues.contains(where: { $0.id == selectedIssueID }) {
                    selectedIssueID = issues.first?.id
                }
            default:
                let result = try await api.myRequests(userID: user.id, skip: requests.count)
                try Task.checkCancellation()
                guard generation == current, key == target else { return }
                let existing = Set(requests.map(\.id))
                requests.append(contentsOf: result.results.filter { !existing.contains($0.id) })
                requestTotal = result.pageInfo.results
                if selectedRequestID == nil || !requests.contains(where: { $0.id == selectedRequestID }) {
                    selectedRequestID = requests.first?.id
                }
            }
        } catch is CancellationError { }
        catch {
            if generation == current { self.error = error.localizedDescription }
        }
    }

    private func appendTitles(_ result: SeerrResults) {
        let existing = Set(titles.map(\.listingID))
        titles.append(contentsOf: result.results.filter { $0.kind != nil && !existing.contains($0.listingID) })
        page = result.page
        totalPages = min(500, result.totalPages)
    }
}

// MARK: - Request & Issue Rows

private struct SeerrRequestLink: View {
    let request: SeerrRequest
    let api: SeerrAPI
    let user: SeerrUser
    let accountID: String
    var showRequester = false
    var compact = false
    var isSelected = false
    var onSelect: ((SeerrTitle?) -> Void)? = nil
    var onTitleLoaded: ((SeerrTitle) -> Void)? = nil

    @Environment(Session.self) private var session
    @State private var title: SeerrTitle?
    @State private var jellyfinItem: MediaItem?

    private var activeDownloads: [SeerrDownloadStatus] {
        request.media?.activeDownloads ?? []
    }

    private var isAvailable: Bool {
        (request.media?.status(is4k: request.is4k == true) ?? 1) == 5
            || (request.media?.status(is4k: false) ?? 1) == 5
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let onSelect {
                Button {
                    ReelHaptics.selection()
                    onSelect(title)
                } label: {
                    label
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("seerrRequest-\(request.id)")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            } else if let id = request.media?.tmdbId, let kind = request.kind {
                NavigationLink {
                    SeerrDetailView(initial: title ?? SeerrTitle(id: id, mediaType: kind.rawValue), api: api, user: user, accountID: accountID)
                } label: {
                    label
                }
                .accessibilityIdentifier("seerrRequest-\(request.id)")
            } else {
                label
            }

            if !activeDownloads.isEmpty {
                SeerrDownloadProgressCard(downloads: activeDownloads, compact: true)
            }

            if let jellyfinItem {
                NavigationLink {
                    DetailView(item: jellyfinItem)
                } label: {
                    Label("Watch in Reel", systemImage: "play.circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.reelBackground)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(SeerrStatusPalette.available, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("seerrRequestWatch-\(request.id)")
            }
        }
        .task(id: request.id) {
            guard let id = request.media?.tmdbId, let kind = request.kind else { return }
            async let detailTask = try? api.detail(id: id, kind: kind)
            async let resolvedTask: MediaItem? = isAvailable
                ? await session.api?.resolveSeerrMedia(mediaInfo: request.media, tmdbID: id, kind: kind)
                : nil
            let (loadedTitle, resolved) = await (detailTask, resolvedTask)
            guard !Task.isCancelled else { return }
            title = loadedTitle
            if let loadedTitle { onTitleLoaded?(loadedTitle) }
            jellyfinItem = resolved
        }
    }

    private var label: some View {
        let badge = SeerrStatusPalette.requestBadge(for: request)
        return HStack(spacing: compact ? 10 : 14) {
            SeerrArtwork(path: title?.posterPath, accountID: accountID)
                .frame(width: compact ? 50 : 60, height: compact ? 75 : 90)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: compact ? 4 : 6) {
                Text(title?.displayTitle ?? "\(request.kind?.label ?? "Media") request #\(request.id)")
                    .font(compact ? .subheadline.weight(.semibold) : .headline)
                    .foregroundStyle(Color.reelText)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                WrapLayout(spacing: 5, lineSpacing: 4) {
                    SeerrGlassPill(text: request.statusLabel, symbol: badge.symbol, tint: badge.color)
                    if request.is4k == true {
                        SeerrGlassPill(text: "4K", tint: Color.reelBlue)
                    }
                }
                if let seasons = request.seasons, !seasons.isEmpty {
                    Text("Seasons " + seasons.map { String($0.seasonNumber) }.joined(separator: ", "))
                        .font(.caption)
                        .foregroundStyle(Color.reelMuted)
                        .lineLimit(1)
                }
                if showRequester, let requester = request.requestedBy?.name {
                    Text("Requested by \(requester)")
                        .font(.caption2)
                        .foregroundStyle(Color.reelTertiary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, compact ? 2 : 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

private struct SeerrIssueRow: View {
    let issue: SeerrIssue
    let api: SeerrAPI
    let accountID: String
    var compact = false
    @State private var title: SeerrTitle?

    var body: some View {
        HStack(spacing: compact ? 10 : 14) {
            SeerrArtwork(path: title?.posterPath, accountID: accountID)
                .frame(width: compact ? 44 : 52, height: compact ? 66 : 78)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: compact ? 4 : 6) {
                Text(title?.displayTitle ?? "Issue #\(issue.id)")
                    .font(compact ? .subheadline.weight(.semibold) : .headline)
                    .foregroundStyle(Color.reelText)
                    .lineLimit(1)
                WrapLayout(spacing: 5, lineSpacing: 4) {
                    SeerrGlassPill(
                        text: issue.type.label,
                        symbol: issue.type.symbol,
                        tint: issue.isOpen ? .orange : SeerrStatusPalette.available
                    )
                    if let scope = issue.scopeLabel {
                        SeerrGlassPill(text: scope, tint: Color.reelBlue)
                    }
                }
                if let firstComment = issue.comments?.first?.message, !firstComment.isEmpty {
                    Text(firstComment)
                        .font(.caption)
                        .foregroundStyle(Color.reelMuted)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                HStack(spacing: 8) {
                    if let reporter = issue.createdBy?.name {
                        Text(reporter)
                    }
                    let count = issue.comments?.count ?? 0
                    if count > 0 {
                        Text("\(count) \(count == 1 ? "comment" : "comments")")
                    }
                }
                .font(.caption2)
                .foregroundStyle(Color.reelTertiary)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, compact ? 2 : 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .task(id: issue.id) {
            if let tmdbID = issue.media?.tmdbId, let kind = issue.media?.mediaType {
                title = try? await api.detail(id: tmdbID, kind: kind)
            }
        }
    }
}

// MARK: - Rich Cinematic Seerr Detail View

struct SeerrDetailView: View {
    let initial: SeerrTitle
    let api: SeerrAPI
    let user: SeerrUser
    let accountID: String
    var embeddedInSplitView: Bool = false
    var embeddedEdgeInsets: EdgeInsets? = nil
    var onMutated: (() -> Void)? = nil

    @Environment(Session.self) private var session
    @Environment(PlaybackController.self) private var playback
    @Environment(SeerrStore.self) private var environmentSeerr: SeerrStore?
    @Environment(\.foldCrease) private var foldCrease
    @Environment(\.onFoldable) private var onFoldable
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var detail: SeerrTitle?
    @State private var ratings: SeerrCombinedRatings?
    @State private var jellyfinMatch: MediaItem?
    @State private var collectionDetail: SeerrCollectionDetail?
    @State private var recommendations: [SeerrTitle] = []
    @State private var similarTitles: [SeerrTitle] = []

    @State private var selectedSeasons: Set<Int> = []
    @State private var is4k = false
    @State private var quota: SeerrQuota?
    @State private var loading = true
    @State private var busy = false
    @State private var error: String?
    @State private var message: String?
    @State private var confirming = false
    @State private var cancelling: SeerrRequest?
    @State private var readGeneration = UUID()
    @State private var enrichmentTask: Task<Void, Never>?

    // Advanced request options (Radarr / Sonarr)
    @State private var advancedExpanded = false
    @State private var serviceServers: [SeerrServiceServer] = []
    @State private var selectedServerID: Int?
    @State private var serviceDetail: SeerrServiceDetail?
    @State private var selectedProfileID: Int?
    @State private var selectedRootFolder: String?
    @State private var loadingServices = false

    // Sheets
    @State private var activeTrailerURL: URL?
    @State private var reportingIssue = false

    private var current: SeerrTitle { detail ?? initial }
    private var kind: SeerrMediaKind { initial.kind ?? .movie }
    private var unavailable: Set<Int> { current.unavailableSeasons(is4k: is4k) }
    private var availableSeasons: [SeerrSeason] {
        (current.seasons ?? []).filter { !unavailable.contains($0.seasonNumber) && ($0.episodeCount ?? 1) > 0 }
    }
    private var activeDownloads: [SeerrDownloadStatus] {
        current.mediaInfo?.activeDownloads ?? []
    }
    private var mediaStatus: Int { current.mediaInfo?.status(is4k: is4k) ?? 1 }
    private var isAvailableInLibrary: Bool {
        let regular = current.mediaInfo?.status(is4k: false) ?? 1
        let uhd = current.mediaInfo?.status(is4k: true) ?? 1
        return regular == 4 || regular == 5 || uhd == 4 || uhd == 5
    }
    private var canSubmit: Bool {
        guard detail != nil, !loading, !busy, !api.isSimulatorPreview,
              user.canRequest(kind, is4k: is4k), quota?.remaining(for: kind).restricted != true else { return false }
        if kind == .tv {
            if let quota = quota?.tv, (quota.limit ?? 0) > 0, let remaining = quota.remaining, selectedSeasons.count > remaining { return false }
            return !selectedSeasons.isEmpty && selectedSeasons.isDisjoint(with: unavailable)
        }
        return ![2, 3, 4, 5].contains(mediaStatus)
    }

    private var requestOptions: SeerrRequestOptions? {
        guard user.canRequestAdvanced, advancedExpanded else { return nil }
        let opts = SeerrRequestOptions(
            serverId: selectedServerID,
            profileId: selectedProfileID,
            rootFolder: selectedRootFolder
        )
        return opts.isEmpty ? nil : opts
    }

    var body: some View {
        Group {
            if embeddedInSplitView {
                GeometryReader { geometry in
                    singleDetailLayout(embedded: true, availableWidth: geometry.size.width)
                }
                .background(Color.reelBackground)
            } else {
                GeometryReader { geometry in
                    let spread = FoldSpread(crease: foldCrease, in: geometry.frame(in: .global))
                    let margin = AdaptiveLayout.margin(regular: horizontalSizeClass == .regular, width: geometry.size.width)
                    if let spread {
                        spreadDetailLayout(spread: spread, margin: margin)
                    } else {
                        singleDetailLayout(embedded: false, availableWidth: geometry.size.width)
                    }
                }
                .reelCanvas()
                .navigationBarTitleDisplayMode(.inline)
            }
        }
        .task {
            if user.canRequest(kind, is4k: true) && !user.canRequest(kind) { is4k = true }
            await load()
        }
        .onDisappear { enrichmentTask?.cancel() }
        .onChange(of: is4k) { _, _ in selectedSeasons = []; message = nil }
        .onChange(of: advancedExpanded) { _, expanded in
            if expanded && serviceServers.isEmpty {
                Task { await loadServices() }
            }
        }
        .onChange(of: selectedServerID) { _, serverID in
            if let serverID {
                Task { await loadServiceDetail(serverID: serverID) }
            }
        }
        .sheet(isPresented: Binding(get: { activeTrailerURL != nil }, set: { if !$0 { activeTrailerURL = nil } })) {
            if let url = activeTrailerURL {
                SeerrTrailerSheet(url: url)
                    .ignoresSafeArea()
                    .clearOfCrease()
            }
        }
        .sheet(isPresented: $reportingIssue) {
            if let mediaID = current.mediaInfo?.id {
                SeerrReportIssueSheet(
                    titleName: current.displayTitle,
                    kind: kind,
                    api: api,
                    mediaID: mediaID,
                    tmdbID: current.id
                ) {
                    message = "Issue reported"
                }
                .clearOfCrease()
            }
        }
        .confirmationDialog(
            kind == .movie ? "Request \(current.displayTitle)?" : "Request \(selectedSeasons.count) seasons of \(current.displayTitle)?",
            isPresented: $confirming,
            titleVisibility: .visible
        ) {
            Button("Send request") { Task { await submit() } }
        } message: {
            Text("Seerr will check your permissions, quota and server configuration. \(is4k ? "This requests the 4K version." : "")")
        }
        .confirmationDialog(
            "Cancel this pending request?",
            isPresented: Binding(get: { cancelling != nil }, set: { if !$0 { cancelling = nil } }),
            titleVisibility: .visible,
            presenting: cancelling
        ) { request in
            Button("Cancel request", role: .destructive) {
                cancelling = nil
                Task {
                    busy = true
                    defer { busy = false }
                    do {
                        try await api.cancel(request, user: user)
                        message = "Request cancelled"
                        await environmentSeerr?.refreshPendingCount()
                        onMutated?()
                        await load()
                    } catch {
                        self.error = error.localizedDescription
                    }
                }
            }
        }
    }

    private func singleDetailLayout(embedded: Bool, availableWidth: CGFloat) -> some View {
        let compactPage = embedded && availableWidth < 360
        let insets = embedded
            ? (embeddedEdgeInsets ?? EdgeInsets(top: 16, leading: 16, bottom: 16, trailing: 16))
            : EdgeInsets(top: 24, leading: 24, bottom: 24, trailing: 24)
        return ScrollView {
            VStack(alignment: .leading, spacing: embedded ? 18 : 22) {
                heroHeader(compactPage: compactPage)
                watchInReelCTA
                if !activeDownloads.isEmpty {
                    SeerrDownloadProgressCard(downloads: activeDownloads)
                }
                overviewBlock
                requestControlsSection
                existingRequestsSection
                reportIssueCTA
                trailersSection
                collectionCardSection
                castSection
                railSection(title: "Recommendations", items: recommendations)
                railSection(title: "Similar titles", items: similarTitles)
            }
            .padding(insets)
            .frame(maxWidth: embedded ? .infinity : 1000, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .refreshable { await load() }
    }

    private func spreadDetailLayout(spread: FoldSpread, margin: CGFloat) -> some View {
        let leftWidth = max(0, spread.leadingWidth - FoldSpread.gutter)
        let creaseGap = spread.crease.width + 2 * FoldSpread.gutter
        let compactPage = leftWidth < 360
        return HStack(alignment: .top, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: compactPage ? 16 : 20) {
                    heroHeader(compactPage: compactPage)
                    watchInReelCTA
                    if !activeDownloads.isEmpty {
                        SeerrDownloadProgressCard(downloads: activeDownloads)
                    }
                    overviewBlock
                    reportIssueCTA
                }
                .padding(.leading, margin)
                .padding(.trailing, 0)
                .padding(.vertical, 18)
            }
            .frame(width: leftWidth)
            .clipped()
            .refreshable { await load() }

            Color.clear.frame(width: creaseGap)

            ScrollView {
                VStack(alignment: .leading, spacing: compactPage ? 18 : 22) {
                    requestControlsSection
                    existingRequestsSection
                    trailersSection
                    collectionCardSection
                    castSection
                    railSection(title: "Recommendations", items: recommendations)
                    railSection(title: "Similar titles", items: similarTitles)
                }
                .padding(.leading, 0)
                .padding(.trailing, margin)
                .padding(.vertical, 18)
            }
            .frame(maxWidth: .infinity)
            .clipped()
        }
    }

    // MARK: - Detail Sections

    private func heroHeader(compactPage: Bool) -> some View {
        let backdropHeight: CGFloat = compactPage ? 190 : 230
        let posterWidth: CGFloat = compactPage ? 74 : 92
        let posterHeight: CGFloat = compactPage ? 111 : 138
        let posterRadius: CGFloat = compactPage ? 10 : 12

        return VStack(alignment: .leading, spacing: compactPage ? 12 : 16) {
            ZStack(alignment: .bottomLeading) {
                SeerrArtwork(
                    path: current.backdropPath ?? current.posterPath,
                    backdrop: current.backdropPath != nil,
                    accountID: accountID
                )
                .frame(height: backdropHeight)
                .overlay {
                    LinearGradient(
                        stops: [
                            .init(color: .black.opacity(0.18), location: 0),
                            .init(color: Color.reelBackground.opacity(0.45), location: 0.55),
                            .init(color: Color.reelBackground, location: 1)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))

                HStack(alignment: .bottom, spacing: compactPage ? 12 : 16) {
                    SeerrArtwork(path: current.posterPath, accountID: accountID, placeholderSymbol: kind == .tv ? "tv" : "film")
                        .frame(width: posterWidth, height: posterHeight)
                        .clipShape(RoundedRectangle(cornerRadius: posterRadius, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: posterRadius, style: .continuous).strokeBorder(Color.reelHairlineStrong, lineWidth: 1))
                        .shadow(color: .black.opacity(0.55), radius: 14, y: 6)

                    VStack(alignment: .leading, spacing: compactPage ? 5 : 6) {
                        if let badge = SeerrStatusPalette.badge(for: mediaStatus) {
                            SeerrGlassPill(text: badge.label, symbol: badge.symbol, tint: badge.color)
                        } else if let countdown = current.releaseCountdown() {
                            SeerrGlassPill(text: countdown, symbol: "calendar", tint: Color.reelBlue)
                        }
                        Text(current.displayTitle)
                            .font(compactPage ? .title3.bold() : .title.bold())
                            .foregroundStyle(Color.reelText)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("seerrDetailTitle")
                        if let tagline = current.tagline, !tagline.isEmpty {
                            Text(tagline)
                                .font(.footnote.italic())
                                .foregroundStyle(Color.reelMuted)
                                .lineLimit(2)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, compactPage ? 12 : 14)
                .padding(.bottom, 10)
            }

            WrapLayout(spacing: 8, lineSpacing: 8) {
                Text([kind.label, current.year, current.runtimeText].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Color.reelMuted)
                if let cert = current.certification, !cert.isEmpty {
                    MediaBadge(text: cert)
                        .foregroundStyle(Color.reelText)
                }
                if let genres = current.genres, !genres.isEmpty {
                    ForEach(genres.prefix(4)) { genre in
                        Text(genre.name)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.reelMuted)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 3)
                            .background(Color.reelFill, in: Capsule())
                    }
                }
            }

            SeerrRatingsStrip(tmdbRating: current.voteAverage, ratings: ratings)

            Text(SeerrMediaInfo.label(mediaStatus))
                .font(.headline)
                .foregroundStyle(SeerrStatusPalette.badge(for: mediaStatus)?.color ?? Color.reelBlue)
        }
    }

    @ViewBuilder private var watchInReelCTA: some View {
        if let match = jellyfinMatch {
            HStack(spacing: 10) {
                NavigationLink {
                    DetailView(item: match)
                } label: {
                    Label("Watch in Reel", systemImage: "play.tv.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(PrimaryButton())
                .accessibilityIdentifier("seerrWatchInReel")

                if !match.isSeries {
                    Button {
                        ReelHaptics.light()
                        playback.present(match)
                    } label: {
                        Label("Play", systemImage: "play.fill")
                    }
                    .buttonStyle(QuietButton())
                    .accessibilityIdentifier("seerrDirectPlay")
                }
            }
        }
    }

    @ViewBuilder private var overviewBlock: some View {
        if let overview = current.overview, !overview.isEmpty {
            Text(overview)
                .foregroundStyle(Color.reelMuted)
                .lineSpacing(5)
        }
    }

    @ViewBuilder private var requestControlsSection: some View {
        VStack(alignment: .leading, spacing: 18) {
            if loading { ProgressView("Checking availability…") }
            if user.canRequest(kind, is4k: true) {
                Toggle("Request 4K version", isOn: $is4k)
                    .disabled(busy)
                    .tint(Color.reelBlue)
                    .accessibilityIdentifier("seerr4K")
            }
            if kind == .tv { seasonSelection }
            if user.canRequestAdvanced && user.canRequest(kind, is4k: is4k) {
                advancedOptionsSection
            }
            if let limit = quota?.remaining(for: kind), let maximum = limit.limit, maximum > 0 {
                Text("\(limit.remaining ?? 0) of \(maximum) \(kind == .movie ? "movie requests" : "season requests") remaining in your quota.")
                    .font(.footnote)
                    .foregroundStyle(Color.reelMuted)
            }
            if !user.canRequest(kind, is4k: is4k) {
                Label("Your Seerr account cannot request this media type.", systemImage: "lock")
                    .foregroundStyle(Color.reelMuted)
            }
            if api.isSimulatorPreview {
                Label("Simulator preview · requests are read-only", systemImage: "eye")
                    .font(.subheadline)
                    .foregroundStyle(Color.reelBlue)
            }
            Button { confirming = true } label: {
                HStack {
                    if busy { ProgressView() }
                    Label(kind == .movie ? "Request movie" : "Request selected seasons", systemImage: "plus.circle")
                }
            }
            .buttonStyle(PrimaryButton())
            .disabled(!canSubmit)
            .accessibilityIdentifier("seerrSubmitRequest")

            if let message {
                Label(message, systemImage: "checkmark.circle.fill")
                    .font(.subheadline)
                    .foregroundStyle(Color.reelBlue)
                    .accessibilityIdentifier("seerrRequestSuccess")
            }
            if let error {
                VStack(alignment: .leading, spacing: 10) {
                    Text(error).font(.footnote).foregroundStyle(.orange)
                    Button("Refresh status") { Task { await load() } }
                }
                .accessibilityIdentifier("seerrRequestError")
            }
        }
    }

    private var advancedOptionsSection: some View {
        DisclosureGroup("Advanced request options", isExpanded: $advancedExpanded) {
            VStack(alignment: .leading, spacing: 12) {
                if loadingServices {
                    ProgressView("Loading \(kind == .movie ? "Radarr" : "Sonarr") servers…")
                        .font(.caption)
                } else if serviceServers.isEmpty {
                    Text("Using your Seerr server’s default \(kind == .movie ? "Radarr" : "Sonarr") profile and folder.")
                        .font(.caption)
                        .foregroundStyle(Color.reelMuted)
                } else {
                    HStack {
                        Text("Server").font(.subheadline).foregroundStyle(Color.reelMuted)
                        Spacer()
                        Picker("Server", selection: $selectedServerID) {
                            Text("Default").tag(nil as Int?)
                            ForEach(serviceServers) { server in
                                Text(server.name + (server.is4k == true ? " (4K)" : "")).tag(Optional(server.id))
                            }
                        }
                        .pickerStyle(.menu)
                    }
                    if let profiles = serviceDetail?.profiles, !profiles.isEmpty {
                        HStack {
                            Text("Quality profile").font(.subheadline).foregroundStyle(Color.reelMuted)
                            Spacer()
                            Picker("Quality profile", selection: $selectedProfileID) {
                                Text("Default").tag(nil as Int?)
                                ForEach(profiles) { profile in
                                    Text(profile.name).tag(Optional(profile.id))
                                }
                            }
                            .pickerStyle(.menu)
                        }
                    }
                    if let folders = serviceDetail?.rootFolders, !folders.isEmpty {
                        HStack {
                            Text("Root folder").font(.subheadline).foregroundStyle(Color.reelMuted)
                            Spacer()
                            Picker("Root folder", selection: $selectedRootFolder) {
                                Text("Default").tag(nil as String?)
                                ForEach(folders, id: \.stableID) { folder in
                                    Text(folder.path).tag(Optional(folder.path))
                                }
                            }
                            .pickerStyle(.menu)
                        }
                    }
                }
            }
            .padding(.top, 10)
        }
        .padding(14)
        .background(Color.reelSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.reelHairline, lineWidth: 1))
        .accessibilityIdentifier("seerrAdvancedOptions")
    }

    @ViewBuilder private var existingRequestsSection: some View {
        if let requests = current.mediaInfo?.requests, !requests.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("Requests for this title").font(.title2.bold())
                ForEach(requests) { request in
                    HStack {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(request.statusLabel + (request.is4k == true ? " · 4K" : "")).font(.headline)
                            if let seasons = request.seasons, !seasons.isEmpty {
                                Text("Seasons " + seasons.map { String($0.seasonNumber) }.joined(separator: ", "))
                                    .font(.caption)
                                    .foregroundStyle(Color.reelMuted)
                            }
                            if let requester = request.requestedBy?.name {
                                Text("Requested by \(requester)")
                                    .font(.caption2)
                                    .foregroundStyle(Color.reelTertiary)
                            }
                        }
                        Spacer()
                        if user.canCancel(request) {
                            Button("Cancel request") { cancelling = request }
                                .font(.subheadline.weight(.semibold))
                                .fixedSize()
                                .disabled(api.isSimulatorPreview || busy)
                                .accessibilityIdentifier("seerrDetailCancel-\(request.id)")
                        }
                    }
                    .padding(16)
                    .background(Color.reelSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
        }
    }

    @ViewBuilder private var reportIssueCTA: some View {
        if current.mediaInfo?.id != nil && user.canCreateIssues && isAvailableInLibrary {
            Button {
                ReelHaptics.light()
                reportingIssue = true
            } label: {
                Label("Report an issue", systemImage: "exclamationmark.bubble")
            }
            .buttonStyle(QuietButton())
            .disabled(api.isSimulatorPreview)
            .accessibilityIdentifier("seerrReportIssue")
        }
    }

    @ViewBuilder private var trailersSection: some View {
        let trailers = current.officialTrailers
        if !trailers.isEmpty {
            SeerrTrailersRail(trailers: trailers, accountID: accountID) { video in
                if let url = video.embedURL ?? video.watchURL {
                    activeTrailerURL = url
                }
            }
        }
    }

    @ViewBuilder private var collectionCardSection: some View {
        if let ref = current.collection {
            NavigationLink {
                SeerrCollectionView(
                    collectionID: ref.id,
                    initialName: ref.name,
                    initialDetail: collectionDetail,
                    api: api,
                    user: user,
                    accountID: accountID
                )
            } label: {
                ZStack(alignment: .bottomLeading) {
                    SeerrArtwork(
                        path: collectionDetail?.backdropPath ?? ref.backdropPath ?? ref.posterPath,
                        backdrop: true,
                        accountID: accountID
                    )
                    .frame(height: 138)
                    LinearGradient(
                        colors: [.black.opacity(0.22), Color.reelBackground.opacity(0.92)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Part of collection")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color.reelBlue)
                            Text(collectionDetail?.name ?? ref.name)
                                .font(.headline)
                                .foregroundStyle(Color.reelText)
                            if let count = collectionDetail?.parts?.count, count > 0 {
                                Text("\(count) movies in saga")
                                    .font(.caption)
                                    .foregroundStyle(Color.reelMuted)
                            }
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.reelBlue)
                    }
                    .padding(16)
                }
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.reelHairlineStrong, lineWidth: 1))
            }
            .buttonStyle(ReelCardButtonStyle(scale: 0.985))
            .accessibilityIdentifier("seerrCollectionCard")
        }
    }

    @ViewBuilder private var castSection: some View {
        if let cast = current.credits?.cast, !cast.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("Cast & crew")
                    .font(.title3.weight(.bold))
                    .tracking(-0.3)
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(cast.prefix(18)) { member in
                            NavigationLink {
                                SeerrPersonView(
                                    personID: member.id,
                                    initialName: member.name,
                                    initialProfilePath: member.profilePath,
                                    api: api,
                                    user: user,
                                    accountID: accountID
                                )
                            } label: {
                                VStack(spacing: 7) {
                                    SeerrArtwork(path: member.profilePath, accountID: accountID, placeholderSymbol: "person.fill")
                                        .frame(width: 78, height: 78)
                                        .clipShape(Circle())
                                        .overlay(Circle().strokeBorder(Color.reelHairline, lineWidth: 1))
                                    Text(member.name)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(Color.reelText)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.center)
                                    if let role = member.character, !role.isEmpty {
                                        Text(role)
                                            .font(.caption2)
                                            .foregroundStyle(Color.reelMuted)
                                            .lineLimit(2)
                                            .multilineTextAlignment(.center)
                                    }
                                }
                                .frame(width: 92)
                            }
                            .buttonStyle(ReelCardButtonStyle(scale: 0.95))
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.viewAligned)
                .scrollIndicators(.hidden)
            }
        }
    }

    @ViewBuilder private func railSection(title: String, items: [SeerrTitle]) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text(title)
                    .font(.title3.weight(.bold))
                    .tracking(-0.3)
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(items.prefix(16), id: \.listingID) { entry in
                            NavigationLink {
                                SeerrDetailView(initial: entry, api: api, user: user, accountID: accountID)
                            } label: {
                                SeerrPosterCard(title: entry, accountID: accountID, width: 132)
                            }
                            .buttonStyle(ReelCardButtonStyle())
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.viewAligned)
                .scrollIndicators(.hidden)
            }
        }
    }

    private var seasonSelection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Choose seasons").font(.title2.bold())
                Spacer()
                Button("Select available") {
                    selectedSeasons = Set(availableSeasons.filter { $0.seasonNumber > 0 }.map(\.seasonNumber))
                }
                .disabled(loading || busy || availableSeasons.isEmpty)
                .accessibilityIdentifier("seerrAllSeasons")
            }
            if (current.seasons ?? []).isEmpty && !loading {
                Text("No seasons are available to request.").foregroundStyle(Color.reelMuted)
            }
            ForEach(current.seasons ?? []) { season in
                Button {
                    if selectedSeasons.contains(season.seasonNumber) { selectedSeasons.remove(season.seasonNumber) }
                    else { selectedSeasons.insert(season.seasonNumber) }
                } label: {
                    HStack(spacing: 14) {
                        Image(systemName: selectedSeasons.contains(season.seasonNumber) ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(Color.reelBlue)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(season.label).foregroundStyle(Color.reelText)
                            Text(unavailable.contains(season.seasonNumber) ? "Available or already requested" : "\(season.episodeCount ?? 0) episodes")
                                .font(.caption)
                                .foregroundStyle(Color.reelMuted)
                        }
                        Spacer()
                    }
                    .padding(14)
                    .background(Color.reelSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(loading || busy || unavailable.contains(season.seasonNumber) || (season.episodeCount ?? 1) == 0)
                .accessibilityIdentifier("seerrSeason-\(season.seasonNumber)")
            }
        }
    }

    // MARK: - Loading & Submission

    private func load() async {
        enrichmentTask?.cancel()
        let generation = UUID(); readGeneration = generation
        loading = true; error = nil
        defer { if readGeneration == generation { loading = false } }
        do {
            async let quotaResult = try? api.quota(userID: user.id)
            let result = try await api.detail(id: initial.id, kind: kind)
            let updatedQuota = await quotaResult
            try Task.checkCancellation()
            guard readGeneration == generation else { return }
            detail = result
            quota = updatedQuota
            selectedSeasons.subtract(unavailable)

            // Optional enrichments degrade silently on 404 or network failure.
            enrichmentTask = Task { @MainActor in
                await loadEnrichments(for: result, generation: generation)
            }
        } catch is CancellationError { }
        catch { if readGeneration == generation { self.error = error.localizedDescription } }
    }

    private func loadEnrichments(for loaded: SeerrTitle, generation: UUID) async {
        let jellyfinAPI = session.api
        let regularStatus = loaded.mediaInfo?.status(is4k: false) ?? 1
        let uhdStatus = loaded.mediaInfo?.status(is4k: true) ?? 1
        let shouldResolve = regularStatus == 4 || regularStatus == 5 || uhdStatus == 4 || uhdStatus == 5

        async let ratingsTask = try? api.ratings(id: loaded.id, kind: kind)
        async let recsTask = try? api.recommendations(id: loaded.id, kind: kind)
        async let similarTask = try? api.similar(id: loaded.id, kind: kind)
        async let collectionTask: SeerrCollectionDetail? = {
            guard let cid = loaded.collection?.id else { return nil }
            return try? await api.collection(id: cid)
        }()
        async let jellyfinTask: MediaItem? = {
            guard shouldResolve, let jellyfinAPI else { return nil }
            return await jellyfinAPI.resolveSeerrMedia(mediaInfo: loaded.mediaInfo, tmdbID: loaded.id, kind: kind)
        }()

        let (fetchedRatings, fetchedRecs, fetchedSimilar, fetchedCollection, resolvedItem) = await (
            ratingsTask, recsTask, similarTask, collectionTask, jellyfinTask
        )
        guard !Task.isCancelled, readGeneration == generation else { return }
        if let fetchedRatings, fetchedRatings.hasAnyRating { ratings = fetchedRatings }
        if let fetchedRecs { recommendations = fetchedRecs.results.filter { $0.kind != nil } }
        if let fetchedSimilar { similarTitles = fetchedSimilar.results.filter { $0.kind != nil } }
        if let fetchedCollection { collectionDetail = fetchedCollection }
        if let resolvedItem { jellyfinMatch = resolvedItem }
    }

    private func loadServices() async {
        loadingServices = true
        defer { loadingServices = false }
        guard let servers = try? await api.serviceServers(kind: kind) else { return }
        serviceServers = servers
        let matching = servers.first(where: { ($0.is4k ?? false) == is4k && $0.isDefault == true })
            ?? servers.first(where: { ($0.is4k ?? false) == is4k })
            ?? servers.first
        if let matching {
            selectedServerID = matching.id
            await loadServiceDetail(serverID: matching.id)
        }
    }

    private func loadServiceDetail(serverID: Int) async {
        guard let detail = try? await api.serviceDetail(kind: kind, serverID: serverID) else { return }
        serviceDetail = detail
        if selectedProfileID == nil { selectedProfileID = detail.server?.activeProfileId }
        if selectedRootFolder == nil { selectedRootFolder = detail.server?.activeDirectory }
    }

    private func submit() async {
        guard canSubmit else { return }
        busy = true; error = nil; message = nil
        defer { busy = false }
        do {
            let request = try await api.create(
                title: current,
                kind: kind,
                seasons: selectedSeasons,
                is4k: is4k,
                user: user,
                options: requestOptions
            )
            selectedSeasons = []
            ReelHaptics.success()
            await environmentSeerr?.refreshPendingCount()
            onMutated?()
            await load()
            message = "Request sent · " + request.statusLabel
        } catch is CancellationError { }
        catch {
            let failure = error.localizedDescription
            await load()
            self.error = failure
        }
    }
}
