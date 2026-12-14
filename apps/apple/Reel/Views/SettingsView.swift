import SwiftUI

struct SettingsView: View {
    @State private var showingServers = false
    @State private var showingPlayURL = false
    @State private var directSource: DirectPlaybackSource?
    @State private var trakt = TraktStore.shared
    @Environment(Session.self) private var session
    @Environment(Downloads.self) private var downloads
    @Environment(ServerPreferences.self) private var preferences
    @Environment(MediaHub.self) private var mediaHub
    @AppStorage("streamQuality") private var quality = StreamQuality.original.rawValue
    @AppStorage("findMarkers") private var findMarkers = true
    @AppStorage(ExternalPlayerHandoff.preferenceKey) private var preferredExternalPlayer = ""
    @State private var confirmSignOut = false
    @State private var signingOut = false
    @State private var error: String?

    private var traktStatusText: String {
        if !trakt.isConnected { return "Off" }
        if session.privateViewing { return "Paused" }
        if trakt.scrobblingEnabled { return "On" }
        return "Connected"
    }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Text(String(session.account?.name.prefix(1) ?? "R").uppercased())
                        .font(.system(size: 21, weight: .semibold)).foregroundStyle(Color.reelText)
                        .frame(width: 48, height: 48).background(Color.reelSurfaceRaised, in: Circle())
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(session.account?.name ?? "Your account").font(.headline).foregroundStyle(Color.reelText)
                            if let account = session.account, session.backend(for: account) == .emby {
                                Text("Emby").font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                    .background(Color.reelFill, in: Capsule())
                                    .foregroundStyle(Color.reelBlue)
                            }
                        }
                        let activeHost = session.activeServerURL?.host ?? session.account?.server.host
                        Text([session.account?.serverName, activeHost].compactMap { $0 }.joined(separator: " · "))
                            .font(.subheadline).foregroundStyle(Color.reelMuted).lineLimit(2)
                        if let account = session.account, session.localServer(for: account) != nil {
                            Text("Connection: \(session.activeRoute.label)")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(session.activeRoute.isLocal ? Color.reelBlue : Color.reelMuted)
                        }
                    }
                }.padding(.vertical, 6).accessibilityElement(children: .combine)
                Button { showingServers = true } label: {
                    SettingsRow(title: "Manage servers", systemImage: "server.rack", chevron: true)
                }.accessibilityIdentifier("manageServers")
            } header: { Text("Account") }.listRowBackground(Color.reelSurface)
            Section {
                @Bindable var session = session
                Toggle(isOn: $session.privateViewing) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Private viewing")
                        Text("With private viewing on, watch progress stays on this device.")
                            .font(.footnote).foregroundStyle(Color.reelMuted)
                    }
                }.accessibilityIdentifier("privateViewing")
                Toggle(isOn: $findMarkers) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Find intros and credits")
                        Text("When your server has not marked them, Reel compares the opening and closing minutes of neighboring episodes. Your server streams a low-quality copy of that audio to do it.")
                            .font(.footnote).foregroundStyle(Color.reelMuted)
                    }
                }.accessibilityIdentifier("findMarkers")
                if session.api?.isSimulatorPreview == true { Text("This build doesn’t change the library or watch history on this server, even after relaunching.").font(.footnote).foregroundStyle(Color.reelMuted) }
                Picker("Streaming quality", selection: $quality) { ForEach(StreamQuality.allCases) { Text($0.label).tag($0.rawValue) } }
                    // The chosen value reads as muted text, like every other value in Settings, not in the accent.
                    .tint(Color.reelMuted).disabled(preferences.bitrateLocked).accessibilityIdentifier("qualityPicker")
            } header: { Text("Playback") } footer: { Text("Reel plays compatible files directly and asks Jellyfin to convert the rest. A lower quality uses less mobile data.").foregroundStyle(Color.reelMuted) }.listRowBackground(Color.reelSurface)
            ServerPreferencesSection()
            Section {
                NavigationLink {
                    TraktSettingsView()
                } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "checkmark.seal").font(.body).foregroundStyle(Color.reelMuted).frame(width: 24).accessibilityHidden(true)
                        Text("Trakt.tv").foregroundStyle(Color.reelText)
                        Spacer(minLength: 8)
                        Text(traktStatusText).font(.subheadline).foregroundStyle(Color.reelMuted)
                    }.frame(minHeight: 32)
                }.accessibilityIdentifier("traktSettings")

                Picker(selection: $preferredExternalPlayer) {
                    Text("Built-in player").tag("")
                    ForEach(ExternalPlayerApp.allCases) { app in
                        Text(app.displayName).tag(app.rawValue)
                    }
                } label: {
                    SettingsRow(title: "External player", systemImage: "arrow.up.forward.app")
                }
                .tint(Color.reelMuted)
                .accessibilityIdentifier("externalPlayerPicker")

                Button { showingPlayURL = true } label: {
                    SettingsRow(title: "Play stream URL", systemImage: "link.circle", chevron: true)
                }.accessibilityIdentifier("settingsPlayURL")
            } header: {
                Text("Integrations")
            } footer: {
                Text("Trakt scrobbling is opt-in and pauses automatically whenever Private viewing is on. External players open streams using safe x-callback-url handoff.")
                    .foregroundStyle(Color.reelMuted)
            }.listRowBackground(Color.reelSurface)
            Section {
                SettingsRow(title: "Sign-in kept in the Keychain", systemImage: "key.horizontal")
                SettingsRow(title: "No Reel analytics", systemImage: "hand.raised")
                SettingsRow(title: "Artwork cached in memory only", systemImage: "photo.stack")
            } header: { Text("Privacy") }.listRowBackground(Color.reelSurface)
            Section {
                Button(role: .destructive) { confirmSignOut = true } label: {
                    HStack { Text(signingOut ? "Signing out…" : "Sign out of this account"); Spacer(); Image(systemName: "rectangle.portrait.and.arrow.right") }
                }.disabled(signingOut).accessibilityIdentifier("signOut")
                if let error { Text(error).foregroundStyle(.orange).font(.footnote) }
            } footer: {
                HStack(spacing: 12) {
                    ReelMark(markOnly: true)
                    Text("Reel \(Self.version). An independent Jellyfin client.").font(.footnote).foregroundStyle(Color.reelTertiary)
                }.padding(.top, 24).frame(maxWidth: .infinity)
            }.listRowBackground(Color.reelSurface)
        }
        .modifier(ReadableColumn())
        .scrollContentBackground(.hidden).reelCanvas()
        .navigationTitle("Settings").navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showingServers) { NavigationStack { ServersView() }.clearOfCrease() }
        .sheet(isPresented: $showingPlayURL) {
            NavigationStack { PlayURLSheet { source in directSource = source } }.clearOfCrease()
        }
        .fullScreenCover(item: $directSource) { source in
            DirectStreamPlayerSheet(source: source)
        }
        .confirmationDialog("Sign out of Reel?", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button("Sign out", role: .destructive) {
                error = nil
                signingOut = true
                Task {
                    defer { signingOut = false }
                    do {
                        let id = session.account?.id
                        try await session.signOut {
                            if let id {
                                preferences.clear(accountID: id)
                                downloads.removeAccount(id)
                                do { try mediaHub.removeAccount(id) }
                                catch { session.appendNotice(error.localizedDescription) }
                            }
                        }
                    } catch { self.error = error.localizedDescription }
                }
            }
        } message: { Text("Your library stays on your server. You can sign in again at any time.") }
    }

    /// The marketing version from the app bundle, so the footer never states a stale number.
    private static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
}

/// A settings row: a muted icon in a fixed column, so every title starts on the same edge.
private struct SettingsRow: View {
    let title: String
    let systemImage: String
    var chevron = false
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: systemImage).font(.body).foregroundStyle(Color.reelMuted).frame(width: 24).accessibilityHidden(true)
            Text(title).foregroundStyle(Color.reelText)
            if chevron {
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Color.reelTertiary).accessibilityHidden(true)
            }
        }.frame(minHeight: 32).contentShape(Rectangle())
    }
}

// MARK: - Trakt.tv Settings & Watchlist

struct TraktSettingsView: View {
    @Environment(Session.self) private var session
    @State private var trakt = TraktStore.shared
    @State private var clientID = ""
    @State private var clientSecret = ""
    @State private var accessToken = ""
    @State private var useDirectToken = false
    @State private var connecting = false
    @State private var localError: String?
    @State private var confirmDisconnect = false

    private var previewProtected: Bool {
        session.api?.isSimulatorPreview ?? true
    }

    var body: some View {
        Form {
            if session.privateViewing {
                Section {
                    Label("Private viewing is on. Trakt scrobbling and watchlist changes are paused until you turn Private viewing off.", systemImage: "hand.raised")
                        .font(.footnote).foregroundStyle(Color.reelMuted)
                }.listRowBackground(Color.reelSurface)
            }
            if previewProtected {
                Section {
                    Label("Simulator preview protects external accounts. Trakt writes are disabled in this build.", systemImage: "eye.slash")
                        .font(.footnote).foregroundStyle(Color.reelMuted)
                }.listRowBackground(Color.reelSurface)
            }

            if let account = trakt.account {
                Section {
                    LabeledContent("Account", value: account.username ?? "Connected")
                    @Bindable var trakt = trakt
                    Toggle(isOn: $trakt.scrobblingEnabled) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Scrobble playback")
                            Text("Send start, pause and completion updates to Trakt when Private viewing is off.")
                                .font(.footnote).foregroundStyle(Color.reelMuted)
                        }
                    }
                    .disabled(session.privateViewing || previewProtected)
                    .accessibilityIdentifier("traktScrobbleToggle")
                } header: {
                    Text("Trakt.tv")
                } footer: {
                    Text("Your Trakt token is stored only in this device’s Keychain.")
                }.listRowBackground(Color.reelSurface)

                Section {
                    if trakt.loadingWatchlist && trakt.watchlist.isEmpty {
                        ProgressView("Loading watchlist…")
                    } else if trakt.watchlist.isEmpty {
                        Text("Your Trakt watchlist is empty.")
                            .font(.subheadline).foregroundStyle(Color.reelMuted)
                    } else {
                        ForEach(trakt.watchlist) { item in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.title).font(.headline).foregroundStyle(Color.reelText)
                                if !item.subtitle.isEmpty {
                                    Text(item.subtitle).font(.caption).foregroundStyle(Color.reelMuted)
                                }
                            }
                            .swipeActions(edge: .trailing) {
                                if !session.privateViewing && !previewProtected {
                                    Button("Remove", role: .destructive) {
                                        Task {
                                            localError = nil
                                            do {
                                                try await trakt.removeFromWatchlist(item, privateViewing: session.privateViewing, previewProtected: previewProtected)
                                            } catch {
                                                localError = error.localizedDescription
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                    Button {
                        Task { await trakt.refreshWatchlist() }
                    } label: {
                        Label("Refresh watchlist", systemImage: "arrow.clockwise")
                    }.disabled(trakt.loadingWatchlist)
                } header: {
                    Text("Watchlist")
                }.listRowBackground(Color.reelSurface)

                Section {
                    Button("Disconnect Trakt", role: .destructive) {
                        confirmDisconnect = true
                    }.accessibilityIdentifier("disconnectTrakt")
                }.listRowBackground(Color.reelSurface)
            } else {
                Section {
                    Picker("Sign-in method", selection: $useDirectToken) {
                        Text("Device code").tag(false)
                        Text("Access token").tag(true)
                    }
                    .pickerStyle(.segmented)

                    TextField("Trakt Client ID", text: $clientID)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .accessibilityIdentifier("traktClientID")

                    if useDirectToken {
                        SecureField("Access token", text: $accessToken)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .accessibilityIdentifier("traktAccessToken")
                        Button {
                            Task { await connectToken() }
                        } label: {
                            HStack {
                                Text(connecting ? "Connecting…" : "Connect Trakt")
                                Spacer()
                                if connecting { ProgressView() }
                            }
                        }
                        .disabled(connecting || clientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || accessToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    } else {
                        SecureField("Trakt Client Secret", text: $clientSecret)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        if let code = trakt.deviceCode {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(code.user_code)
                                    .font(.system(size: 32, weight: .bold, design: .monospaced)).tracking(5)
                                    .frame(maxWidth: .infinity).textSelection(.enabled)
                                Text("Open \(code.verification_url) and enter this code to approve Reel.")
                                    .font(.footnote).foregroundStyle(Color.reelMuted)
                                HStack {
                                    ProgressView()
                                    Text("Waiting for Trakt approval…").font(.footnote).foregroundStyle(Color.reelMuted)
                                    Spacer()
                                    Button("Cancel") { trakt.cancelDeviceAuthorization() }
                                }
                            }.padding(.vertical, 6)
                        } else {
                            Button {
                                localError = nil
                                trakt.beginDeviceAuthorization(clientID: clientID, clientSecret: clientSecret)
                            } label: {
                                Label(trakt.authorizing ? "Requesting code…" : "Request device code", systemImage: "number.square")
                            }
                            .disabled(trakt.authorizing || clientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || clientSecret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                } header: {
                    Text("Connect Trakt.tv")
                } footer: {
                    Text("Create an API application in your Trakt settings to get a Client ID. Reel stores your Trakt token strictly in this device’s Keychain.")
                }.listRowBackground(Color.reelSurface)
            }

            if let message = localError ?? trakt.error {
                Section {
                    Text(message).font(.footnote).foregroundStyle(.orange)
                }.listRowBackground(Color.reelSurface)
            }
        }
        .modifier(ReadableColumn())
        .scrollContentBackground(.hidden).reelCanvas()
        .navigationTitle("Trakt.tv").navigationBarTitleDisplayMode(.inline)
        .onDisappear { trakt.cancelDeviceAuthorization() }
        .task { if trakt.isConnected && trakt.watchlist.isEmpty { await trakt.refreshWatchlist() } }
        .confirmationDialog("Disconnect Trakt.tv?", isPresented: $confirmDisconnect, titleVisibility: .visible) {
            Button("Disconnect", role: .destructive) {
                do { try trakt.disconnect() }
                catch { localError = error.localizedDescription }
            }
        } message: {
            Text("This removes your saved Trakt token from this device. Your Trakt history and watchlist stay on Trakt.")
        }
    }

    private func connectToken() async {
        localError = nil
        connecting = true
        defer { connecting = false }
        do {
            try await trakt.connectWithToken(clientID: clientID, accessToken: accessToken)
            accessToken = ""
        } catch {
            localError = error.localizedDescription
        }
    }
}
