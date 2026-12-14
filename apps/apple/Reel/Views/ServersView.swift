import AVKit
import SwiftUI

struct ServersView: View {
    @Environment(Session.self) private var session
    @Environment(Downloads.self) private var downloads
    @Environment(ServerPreferences.self) private var preferences
    @Environment(MediaHub.self) private var mediaHub
    @Environment(\.dismiss) private var dismiss
    private struct ConnectionDraft: Identifiable { let id = UUID(); let account: Account? }
    @State private var connections = MediaConnectionsStore.shared
    @State private var connection: ConnectionDraft?
    @State private var editingLocalAccount: Account?
    @State private var removing: Account?
    @State private var showingPlayURL = false
    @State private var showingAddPlex = false
    @State private var showingAddWebDAV = false
    @State private var activePlex: PlexConnection?
    @State private var activeWebDAV: WebDAVConnection?
    @State private var directSource: DirectPlaybackSource?
    @State private var error: String?
    @State private var busy = false

    var body: some View {
        List {
            Section {
                ForEach(session.accounts) { account in
                    let isActive = account.id == session.account?.id
                    let localURL = session.localServer(for: account)
                    let backend = session.backend(for: account)
                    HStack(spacing: 14) {
                        Button {
                            guard !busy else { return }
                            Task {
                                error = nil
                                busy = true
                                defer { busy = false }
                                do { try await session.select(account); dismiss() }
                                catch { self.error = error.localizedDescription }
                            }
                        } label: {
                            HStack(spacing: 14) {
                                Image(systemName: "server.rack").font(.title2).foregroundStyle(Color.reelText)
                                    .frame(width: 48, height: 48).background(Color.reelFill, in: RoundedRectangle(cornerRadius: ReelRadius.control))
                                VStack(alignment: .leading, spacing: 5) {
                                    HStack(spacing: 6) {
                                        Text(account.serverName).font(.headline).foregroundStyle(Color.reelText).lineLimit(1)
                                        if backend == .emby {
                                            Text("Emby").font(.caption2.weight(.semibold))
                                                .padding(.horizontal, 6).padding(.vertical, 2)
                                                .background(Color.reelFill, in: Capsule())
                                                .foregroundStyle(Color.reelBlue)
                                        }
                                    }
                                    Text(account.name + " · " + (account.server.host ?? ""))
                                        .font(.subheadline).foregroundStyle(Color.reelMuted).lineLimit(2)
                                    if let localURL {
                                        HStack(spacing: 6) {
                                            if isActive {
                                                Text(session.activeRoute.label)
                                                    .font(.caption2.weight(.semibold))
                                                    .padding(.horizontal, 7).padding(.vertical, 2)
                                                    .background(session.activeRoute.isLocal ? Color.reelBlue.opacity(0.22) : Color.reelFill, in: Capsule())
                                                    .foregroundStyle(session.activeRoute.isLocal ? Color.reelBlue : Color.reelMuted)
                                            }
                                            Text("LAN: " + (localURL.host ?? localURL.absoluteString))
                                                .font(.caption).foregroundStyle(Color.reelTertiary).lineLimit(1)
                                        }
                                    }
                                }
                                Spacer()
                                if isActive {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(Color.reelBlue)
                                        .accessibilityLabel("Current server")
                                }
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityIdentifier("server-\(account.userID)")
                        Menu {
                            Button("Sign in again", systemImage: "person.badge.key") { connection = ConnectionDraft(account: account) }
                            Button(localURL == nil ? "Add local LAN address" : "Edit local LAN address", systemImage: "wifi") {
                                editingLocalAccount = account
                            }
                            if isActive, localURL != nil {
                                Button("Check local connection", systemImage: "arrow.triangle.2.circlepath") {
                                    Task { await session.probeActiveServer() }
                                }
                            }
                            Button("Remove from device", systemImage: "trash", role: .destructive) { removing = account }
                        } label: { Image(systemName: "ellipsis").frame(width: 44, height: 44) }
                            .accessibilityLabel("Options for \(account.serverName), \(account.name)")
                            .accessibilityIdentifier("serverOptions-\(account.userID)")
                    }.padding(.vertical, 5).listRowBackground(Color.reelSurface)
                }
                Button { connection = ConnectionDraft(account: nil) } label: {
                    Label("Add server", systemImage: "plus.circle.fill").font(.headline).padding(.vertical, 8)
                }
                .accessibilityIdentifier("addServer").listRowBackground(Color.reelSurface)
            } header: {
                Text("Saved connections")
            } footer: {
                Text("Each Jellyfin or Emby server keeps its own account and library. Add an optional local LAN address to switch automatically when you’re at home.")
                    .foregroundStyle(Color.reelMuted)
            }

            Section {
                ForEach(connections.plexConnections) { plex in
                    HStack(spacing: 12) {
                        Button { activePlex = plex } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "play.square.stack").font(.title3).foregroundStyle(Color.reelBlue)
                                    .frame(width: 36, height: 36).background(Color.reelFill, in: RoundedRectangle(cornerRadius: 8))
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(plex.name).font(.headline).foregroundStyle(Color.reelText)
                                    Text("Plex · " + (plex.server.host ?? plex.server.absoluteString))
                                        .font(.caption).foregroundStyle(Color.reelMuted).lineLimit(1)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(Color.reelTertiary)
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                    .swipeActions(edge: .trailing) {
                        Button("Remove", role: .destructive) {
                            do { try connections.removePlex(id: plex.id) }
                            catch { self.error = error.localizedDescription }
                        }
                    }
                    .listRowBackground(Color.reelSurface)
                }

                ForEach(connections.webDAVConnections) { dav in
                    HStack(spacing: 12) {
                        Button { activeWebDAV = dav } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "folder.badge.gearshape").font(.title3).foregroundStyle(Color.reelBlue)
                                    .frame(width: 36, height: 36).background(Color.reelFill, in: RoundedRectangle(cornerRadius: 8))
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(dav.name).font(.headline).foregroundStyle(Color.reelText)
                                    Text("WebDAV · " + (dav.server.host ?? dav.server.absoluteString))
                                        .font(.caption).foregroundStyle(Color.reelMuted).lineLimit(1)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(Color.reelTertiary)
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                    .swipeActions(edge: .trailing) {
                        Button("Remove", role: .destructive) {
                            do { try connections.removeWebDAV(id: dav.id) }
                            catch { self.error = error.localizedDescription }
                        }
                    }
                    .listRowBackground(Color.reelSurface)
                }

                Button { showingAddPlex = true } label: {
                    Label("Connect Plex server", systemImage: "plus.rectangle.on.rectangle")
                }.accessibilityIdentifier("addPlexServer").listRowBackground(Color.reelSurface)

                Button { showingAddWebDAV = true } label: {
                    Label("Connect WebDAV share", systemImage: "externaldrive.connected.to.line.below")
                }.accessibilityIdentifier("addWebDAVShare").listRowBackground(Color.reelSurface)

                Button { showingPlayURL = true } label: {
                    Label("Play stream URL", systemImage: "link.circle")
                }.accessibilityIdentifier("playStreamURL").listRowBackground(Color.reelSurface)
            } header: {
                Text("Other media sources")
            } footer: {
                Text("Connect Plex servers, browse WebDAV shares, or play any direct HLS or MP4 stream URL. Credentials stay in this device’s Keychain.")
                    .foregroundStyle(Color.reelMuted)
            }

            if let error { Section { Text(error).font(.footnote).foregroundStyle(.orange) } }
            if session.api?.isSimulatorPreview == true {
                Section { Label("Library changes are off for this server in this build.", systemImage: "eye.slash").font(.subheadline) }
            }
        }
        .disabled(busy)
        .scrollContentBackground(.hidden).background(Color.reelBackground)
        .navigationTitle("Servers").navigationBarTitleDisplayMode(.large)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        .toolbarMinimizationBehavior(.never, for: .navigationBar)
        .sheet(item: $connection) { draft in
            NavigationStack { ConnectView(addingServer: true, account: draft.account).id(draft.id) }.clearOfCrease()
        }
        .sheet(item: $editingLocalAccount) { account in
            NavigationStack { LocalServerEditorSheet(account: account) }.clearOfCrease()
        }
        .sheet(isPresented: $showingPlayURL) {
            NavigationStack { PlayURLSheet { source in directSource = source } }.clearOfCrease()
        }
        .sheet(isPresented: $showingAddPlex) {
            NavigationStack { AddPlexServerSheet(deviceID: session.deviceID) }.clearOfCrease()
        }
        .sheet(isPresented: $showingAddWebDAV) {
            NavigationStack { AddWebDAVShareSheet() }.clearOfCrease()
        }
        .sheet(item: $activePlex) { plex in
            NavigationStack { PlexBrowserView(connection: plex, deviceID: session.deviceID) { source in activePlex = nil; directSource = source } }.clearOfCrease()
        }
        .sheet(item: $activeWebDAV) { dav in
            NavigationStack { WebDAVBrowserView(connection: dav) { source in activeWebDAV = nil; directSource = source } }.clearOfCrease()
        }
        .fullScreenCover(item: $directSource) { source in
            DirectStreamPlayerSheet(source: source)
        }
        .confirmationDialog("Remove this saved connection?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible, presenting: removing) { account in
            Button("Remove from device", role: .destructive) {
                removing = nil
                Task {
                    error = nil
                    busy = true
                    defer { busy = false }
                    do {
                        try await session.remove(account) {
                            preferences.clear(accountID: account.id)
                            downloads.removeAccount(account.id)
                            do { try mediaHub.removeAccount(account.id) }
                            catch { session.appendNotice(error.localizedDescription) }
                        }
                    } catch { self.error = error.localizedDescription }
                }
            }.accessibilityIdentifier("confirmRemoveServer")
        } message: { _ in Text("This signs out on this device. Your server account, library and watch history stay on the server.") }
    }
}

struct ServerSwitcher: View {
    var compact = false
    @Environment(Session.self) private var session
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var showing = false
    var body: some View {
        Button { showing = true } label: {
            HStack(spacing: 7) {
                Image(systemName: "server.rack").foregroundStyle(Color.reelBlue)
                if !compact, horizontalSizeClass != .regular {
                    Text(session.account?.serverName ?? "Servers").lineLimit(1)
                    Image(systemName: "chevron.down").font(.caption2.weight(.semibold))
                }
            }.font(.subheadline.weight(.semibold))
                .frame(minWidth: compact || horizontalSizeClass == .regular ? 44 : nil, minHeight: 44)
                .contentShape(Rectangle())
        }.accessibilityIdentifier("servers")
        .accessibilityLabel("Servers")
        .accessibilityValue(session.account?.serverName ?? "No server selected")
        .sheet(isPresented: $showing) { NavigationStack { ServersView() }.clearOfCrease() }
    }
}

// MARK: - Local LAN Address Editor

struct LocalServerEditorSheet: View {
    let account: Account
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var localAddress = ""
    @State private var testing = false
    @State private var saving = false
    @State private var probeStatus: String?
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                LabeledContent("Primary server", value: account.server.absoluteString)
                TextField("http://192.168.1.10:8096", text: $localAddress)
                    .keyboardType(.URL).textContentType(.URL)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .accessibilityIdentifier("localServerAddress")
            } header: {
                Text("Local LAN address")
            } footer: {
                Text("When your device is on your home network, Reel checks this address first and falls back to your primary server automatically when you’re away.")
            }.listRowBackground(Color.reelSurface)

            Section {
                Button {
                    Task { await testAddress() }
                } label: {
                    HStack {
                        Label(testing ? "Checking local address…" : "Test local address", systemImage: "wifi")
                        Spacer()
                        if testing { ProgressView() }
                    }
                }
                .disabled(testing || saving || localAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier("testLocalServer")

                if let probeStatus {
                    Label(probeStatus, systemImage: "checkmark.circle.fill")
                        .font(.footnote).foregroundStyle(Color.reelBlue)
                }
                if let error {
                    Text(error).font(.footnote).foregroundStyle(.orange)
                }
            }.listRowBackground(Color.reelSurface)

            if session.localServer(for: account) != nil {
                Section {
                    Button("Remove local address", role: .destructive) {
                        Task { await save(clearing: true) }
                    }.disabled(saving)
                }.listRowBackground(Color.reelSurface)
            }
        }
        .scrollContentBackground(.hidden).background(Color.reelBackground)
        .navigationTitle("Local LAN auto-switch").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { Task { await save(clearing: false) } }
                    .disabled(saving)
                    .accessibilityIdentifier("saveLocalServer")
            }
        }
        .toolbarMinimizationBehavior(.never, for: .navigationBar)
        .onAppear {
            localAddress = session.localServer(for: account)?.absoluteString ?? ""
        }
    }

    private func testAddress() async {
        error = nil
        probeStatus = nil
        testing = true
        defer { testing = false }
        do {
            let normalized = try ServerRouteProber.normalizeLocal(localAddress, remote: account.server)
            let reachable = await ServerRouteProber.probe(localServer: normalized, deviceID: session.deviceID,
                                                          backend: session.backend(for: account), timeout: 2.5)
            if reachable {
                probeStatus = "Reachable on your local network."
            } else {
                error = "This local address didn’t answer right now. You can still save it for when you’re on your home network."
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func save(clearing: Bool) async {
        error = nil
        saving = true
        defer { saving = false }
        do {
            try await session.setLocalServer(clearing ? nil : localAddress, for: account)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: - Direct Stream URL Sheet & Player

struct PlayURLSheet: View {
    let onPlay: (DirectPlaybackSource) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var store = MediaConnectionsStore.shared
    @State private var rawURL = ""
    @State private var title = ""
    @State private var error: String?
    @State private var handoffMessage: String?

    var body: some View {
        Form {
            Section {
                TextField("https://example.com/stream.m3u8", text: $rawURL)
                    .keyboardType(.URL).textContentType(.URL)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .accessibilityIdentifier("directStreamURLField")
                TextField("Title (optional)", text: $title)
                    .accessibilityIdentifier("directStreamTitleField")
            } header: {
                Text("Stream address")
            } footer: {
                Text("Play any direct HLS (M3U8), MP4 or live stream URL. Remote addresses require HTTPS; local networks and Tailscale also support HTTP.")
            }.listRowBackground(Color.reelSurface)

            Section {
                Button {
                    playCurrent()
                } label: {
                    Label("Play in Reel", systemImage: "play.fill").font(.headline)
                }
                .disabled(rawURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier("playDirectStreamButton")

                Menu {
                    ForEach(ExternalPlayerApp.allCases) { app in
                        Button("Open in \(app.displayName)") { openInExternal(app) }
                    }
                } label: {
                    Label("Open in external player", systemImage: "arrow.up.forward.app")
                }
                .disabled(rawURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                if let error { Text(error).font(.footnote).foregroundStyle(.orange) }
                if let handoffMessage { Text(handoffMessage).font(.footnote).foregroundStyle(Color.reelMuted) }
            }.listRowBackground(Color.reelSurface)

            if !store.recentDirectStreams.isEmpty {
                Section {
                    ForEach(store.recentDirectStreams) { entry in
                        Button {
                            rawURL = entry.url.absoluteString
                            title = entry.title
                            playCurrent()
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(entry.title).font(.subheadline.weight(.medium)).foregroundStyle(Color.reelText)
                                Text(entry.displayURL).font(.caption).foregroundStyle(Color.reelMuted).lineLimit(1)
                            }
                        }
                    }
                    Button("Clear recent streams", role: .destructive) { store.clearRecentDirectStreams() }
                } header: {
                    Text("Recent streams")
                }.listRowBackground(Color.reelSurface)
            }
        }
        .scrollContentBackground(.hidden).background(Color.reelBackground)
        .navigationTitle("Play stream URL").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        .toolbarMinimizationBehavior(.never, for: .navigationBar)
    }

    private func playCurrent() {
        error = nil
        handoffMessage = nil
        do {
            let validURL = try DirectStreamValidator.validateStreamURL(rawURL)
            let cleanedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
            let finalTitle = cleanedTitle.isEmpty ? (validURL.lastPathComponent.isEmpty ? (validURL.host ?? "Direct stream") : validURL.lastPathComponent) : cleanedTitle
            store.rememberDirectStream(url: validURL, title: finalTitle)
            let isLive = validURL.pathExtension.lowercased() == "m3u8"
            let source = DirectPlaybackSource(title: finalTitle, subtitle: validURL.host, url: validURL, isLive: isLive, sourceKind: .directURL)
            dismiss()
            onPlay(source)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func openInExternal(_ app: ExternalPlayerApp) {
        error = nil
        handoffMessage = nil
        Task {
            do {
                let validURL = try DirectStreamValidator.validateStreamURL(rawURL)
                let cleanedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
                let opened = try await ExternalPlayerHandoff.open(app, streamURL: validURL, title: cleanedTitle.isEmpty ? nil : cleanedTitle)
                if !opened {
                    handoffMessage = "\(app.displayName) isn’t installed on this device."
                }
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

struct DirectStreamPlayerSheet: View {
    let source: DirectPlaybackSource
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?
    @State private var loading = true
    @State private var error: String?
    @State private var statusObservation: NSKeyValueObservation?
    @State private var handoffNotice: String?

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                if let player {
                    DirectAVPlayerView(player: player)
                        .ignoresSafeArea()
                }
                if loading {
                    ProgressView("Opening stream…")
                        .padding(18)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
                }
                if let error {
                    VStack(spacing: 14) {
                        Image(systemName: "exclamationmark.triangle.fill").font(.largeTitle).foregroundStyle(.orange)
                        Text("Couldn’t play this stream").font(.headline)
                        Text(error).font(.footnote).foregroundStyle(Color.reelMuted).multilineTextAlignment(.center)
                        Button("Try again") { startPlayback() }.buttonStyle(PrimaryButton())
                    }
                    .padding(24)
                    .background(Color.reelSurface, in: RoundedRectangle(cornerRadius: 16))
                    .padding()
                }
            }
            .navigationTitle(source.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { cleanup(); dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        ForEach(ExternalPlayerApp.allCases) { app in
                            Button("Open in \(app.displayName)", systemImage: "arrow.up.forward.app") {
                                Task {
                                    do {
                                        let opened = try await ExternalPlayerHandoff.open(app, streamURL: source.url, title: source.title)
                                        if !opened { handoffNotice = "\(app.displayName) isn’t installed on this device." }
                                    } catch {
                                        handoffNotice = error.localizedDescription
                                    }
                                }
                            }
                        }
                    } label: {
                        Image(systemName: "arrow.up.forward.app")
                    }
                    .accessibilityLabel("Open in external player")
                }
            }
            .alert("External player", isPresented: Binding(get: { handoffNotice != nil }, set: { if !$0 { handoffNotice = nil } })) {
                Button("OK") { handoffNotice = nil }
            } message: { Text(handoffNotice ?? "") }
            .onAppear { startPlayback() }
            .onDisappear { cleanup() }
        }
    }

    private func startPlayback() {
        cleanup()
        loading = true
        error = nil
        Task {
            try? await PlaybackAudio.activate()
            let options: [String: Any]? = source.headers.isEmpty ? nil : ["AVURLAssetHTTPHeaderFieldsKey": source.headers]
            let asset = AVURLAsset(url: source.url, options: options)
            let item = AVPlayerItem(asset: asset)
            let created = AVPlayer(playerItem: item)
            statusObservation = item.observe(\.status, options: [.initial, .new]) { observed, _ in
                let status = observed.status
                let message = observed.error?.localizedDescription
                Task { @MainActor in
                    switch status {
                    case .readyToPlay:
                        loading = false
                        error = nil
                    case .failed:
                        loading = false
                        error = message ?? "The stream couldn’t be decoded or wasn’t reachable."
                    default:
                        break
                    }
                }
            }
            player = created
            created.play()
        }
    }

    private func cleanup() {
        statusObservation?.invalidate()
        statusObservation = nil
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
    }
}

private struct DirectAVPlayerView: UIViewControllerRepresentable {
    let player: AVPlayer

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = player
        controller.allowsPictureInPicturePlayback = true
        return controller
    }

    func updateUIViewController(_ uiViewController: AVPlayerViewController, context: Context) {
        if uiViewController.player !== player {
            uiViewController.player = player
        }
    }
}

// MARK: - Plex Add & Browse Views

struct AddPlexServerSheet: View {
    let deviceID: String
    @Environment(\.dismiss) private var dismiss
    @State private var store = MediaConnectionsStore.shared
    @State private var server = ""
    @State private var token = ""
    @State private var name = ""
    @State private var saving = false
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                TextField("https://plex.example.com:32400", text: $server)
                    .keyboardType(.URL).textContentType(.URL)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                SecureField("X-Plex-Token", text: $token)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("Display name (optional)", text: $name)
            } header: {
                Text("Plex server")
            } footer: {
                Text("Reel verifies your Plex server and keeps your token in this device’s Keychain.")
            }.listRowBackground(Color.reelSurface)

            if let error { Section { Text(error).font(.footnote).foregroundStyle(.orange) }.listRowBackground(Color.reelSurface) }
        }
        .scrollContentBackground(.hidden).background(Color.reelBackground)
        .navigationTitle("Connect Plex").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button(saving ? "Connecting…" : "Connect") {
                    Task {
                        error = nil
                        saving = true
                        defer { saving = false }
                        do {
                            _ = try await store.savePlex(name: name, serverRaw: server, token: token, clientIdentifier: deviceID)
                            dismiss()
                        } catch {
                            self.error = error.localizedDescription
                        }
                    }
                }.disabled(saving || server.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .toolbarMinimizationBehavior(.never, for: .navigationBar)
    }
}

struct PlexBrowserView: View {
    let connection: PlexConnection
    let deviceID: String
    let onPlay: (DirectPlaybackSource) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var sections: [PlexLibrarySection] = []
    @State private var selectedSection: PlexLibrarySection?
    @State private var items: [PlexMediaItem] = []
    @State private var breadcrumbs: [PlexMediaItem] = []
    @State private var loading = true
    @State private var error: String?

    private var client: PlexClient { PlexClient(connection: connection, clientIdentifier: deviceID) }

    var body: some View {
        List {
            if !sections.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(sections) { section in
                            let selected = selectedSection?.id == section.id
                            Button {
                                breadcrumbs = []
                                selectedSection = section
                                Task { await loadSection(section) }
                            } label: {
                                Text(section.title).font(.subheadline.weight(.semibold))
                                    .padding(.horizontal, 14).padding(.vertical, 8)
                                    .foregroundStyle(selected ? Color.reelBackground : Color.reelText)
                                    .background(selected ? Color.reelText : Color.reelFill, in: Capsule())
                            }.buttonStyle(.plain)
                        }
                    }.padding(.vertical, 4)
                }
                .listRowBackground(Color.clear)
            }

            if !breadcrumbs.isEmpty {
                Button {
                    breadcrumbs.removeLast()
                    Task {
                        if let parent = breadcrumbs.last { await loadChildren(parent) }
                        else if let selectedSection { await loadSection(selectedSection) }
                    }
                } label: {
                    Label("Back", systemImage: "chevron.left")
                }.listRowBackground(Color.reelSurface)
            }

            if loading && items.isEmpty {
                ProgressView("Loading Plex library…").frame(maxWidth: .infinity).listRowBackground(Color.clear)
            } else if let error, items.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text(error).font(.footnote).foregroundStyle(.orange)
                    Button("Try again") { Task { await loadInitial() } }
                }.listRowBackground(Color.reelSurface)
            } else if items.isEmpty {
                ContentUnavailableView("No items found", systemImage: "film", description: Text("Choose another Plex library section above."))
                    .listRowBackground(Color.clear)
            } else {
                ForEach(items) { item in
                    Button {
                        if item.isContainer {
                            breadcrumbs.append(item)
                            Task { await loadChildren(item) }
                        } else {
                            do {
                                let source = try client.playbackSource(for: item)
                                onPlay(source)
                            } catch {
                                self.error = error.localizedDescription
                            }
                        }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: item.isContainer ? "folder" : "play.circle.fill")
                                .font(.title3).foregroundStyle(Color.reelBlue)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.title).font(.headline).foregroundStyle(Color.reelText)
                                if !item.subtitle.isEmpty {
                                    Text(item.subtitle).font(.caption).foregroundStyle(Color.reelMuted)
                                }
                            }
                            Spacer()
                            if item.isContainer {
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(Color.reelTertiary)
                            }
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).listRowBackground(Color.reelSurface)
                }
            }
        }
        .listStyle(.plain).scrollContentBackground(.hidden).background(Color.reelBackground)
        .navigationTitle(breadcrumbs.last?.title ?? connection.name).navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        .toolbarMinimizationBehavior(.never, for: .navigationBar)
        .task { await loadInitial() }
    }

    private func loadInitial() async {
        loading = true
        error = nil
        defer { loading = false }
        do {
            sections = try await client.libraries()
            if let first = sections.first {
                selectedSection = first
                items = try await client.items(sectionKey: first.key)
            }
        } catch is CancellationError { }
        catch { self.error = error.localizedDescription }
    }

    private func loadSection(_ section: PlexLibrarySection) async {
        loading = true
        error = nil
        defer { loading = false }
        do {
            items = try await client.items(sectionKey: section.key)
        } catch is CancellationError { }
        catch { self.error = error.localizedDescription }
    }

    private func loadChildren(_ item: PlexMediaItem) async {
        loading = true
        error = nil
        defer { loading = false }
        do {
            items = try await client.children(ratingKey: item.ratingKey)
        } catch is CancellationError { }
        catch { self.error = error.localizedDescription }
    }
}

// MARK: - WebDAV Add & Browse Views

struct AddWebDAVShareSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var store = MediaConnectionsStore.shared
    @State private var server = ""
    @State private var username = ""
    @State private var password = ""
    @State private var name = ""
    @State private var saving = false
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                TextField("https://nas.example.com/dav/media", text: $server)
                    .keyboardType(.URL).textContentType(.URL)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("Username (optional)", text: $username)
                    .textContentType(.username).textInputAutocapitalization(.never).autocorrectionDisabled()
                SecureField("Password (optional)", text: $password)
                    .textContentType(.password).textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("Display name (optional)", text: $name)
            } header: {
                Text("WebDAV share")
            } footer: {
                Text("Reel connects using WebDAV PROPFIND and keeps your credentials in this device’s Keychain.")
            }.listRowBackground(Color.reelSurface)

            if let error { Section { Text(error).font(.footnote).foregroundStyle(.orange) }.listRowBackground(Color.reelSurface) }
        }
        .scrollContentBackground(.hidden).background(Color.reelBackground)
        .navigationTitle("Connect WebDAV").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button(saving ? "Connecting…" : "Connect") {
                    Task {
                        error = nil
                        saving = true
                        defer { saving = false }
                        do {
                            _ = try await store.saveWebDAV(name: name, serverRaw: server, username: username, password: password)
                            dismiss()
                        } catch {
                            self.error = error.localizedDescription
                        }
                    }
                }.disabled(saving || server.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .toolbarMinimizationBehavior(.never, for: .navigationBar)
    }
}

struct WebDAVBrowserView: View {
    let connection: WebDAVConnection
    let onPlay: (DirectPlaybackSource) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var stack: [URL] = []
    @State private var entries: [WebDAVEntry] = []
    @State private var loading = true
    @State private var error: String?

    private var client: WebDAVClient { WebDAVClient(connection: connection) }
    private var currentDirectory: URL { stack.last ?? connection.server }

    var body: some View {
        List {
            if !stack.isEmpty {
                Button {
                    stack.removeLast()
                    Task { await load() }
                } label: {
                    Label("Up one folder", systemImage: "chevron.left")
                }.listRowBackground(Color.reelSurface)
            }

            if loading && entries.isEmpty {
                ProgressView("Loading folder…").frame(maxWidth: .infinity).listRowBackground(Color.clear)
            } else if let error, entries.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text(error).font(.footnote).foregroundStyle(.orange)
                    Button("Try again") { Task { await load() } }
                }.listRowBackground(Color.reelSurface)
            } else if entries.isEmpty {
                ContentUnavailableView("This folder is empty", systemImage: "folder")
                    .listRowBackground(Color.clear)
            } else {
                ForEach(entries) { entry in
                    Button {
                        if entry.isCollection {
                            stack.append(entry.url)
                            Task { await load() }
                        } else if entry.isPlayableMedia {
                            do {
                                let source = try client.playbackSource(for: entry)
                                onPlay(source)
                            } catch {
                                self.error = error.localizedDescription
                            }
                        }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: entry.isCollection ? "folder.fill" : (entry.isPlayableMedia ? "play.circle.fill" : "doc"))
                                .font(.title3)
                                .foregroundStyle(entry.isCollection || entry.isPlayableMedia ? Color.reelBlue : Color.reelMuted)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(entry.name).font(.headline).foregroundStyle(Color.reelText).lineLimit(2)
                                if let size = entry.formattedSize {
                                    Text(size).font(.caption).foregroundStyle(Color.reelMuted)
                                }
                            }
                            Spacer()
                            if entry.isCollection {
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(Color.reelTertiary)
                            }
                        }.contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!entry.isCollection && !entry.isPlayableMedia)
                    .listRowBackground(Color.reelSurface)
                }
            }
        }
        .listStyle(.plain).scrollContentBackground(.hidden).background(Color.reelBackground)
        .navigationTitle(stack.isEmpty ? connection.name : currentDirectory.lastPathComponent).navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        .toolbarMinimizationBehavior(.never, for: .navigationBar)
        .task { await load() }
    }

    private func load() async {
        loading = true
        error = nil
        defer { loading = false }
        do {
            entries = try await client.list(directory: currentDirectory)
        } catch is CancellationError { }
        catch { self.error = error.localizedDescription }
    }
}
