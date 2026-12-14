import SwiftUI

struct ConnectView: View {
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.foldCrease) private var foldCrease
    @Environment(\.screenInsets) private var screenInsets
    @ScaledMetric(relativeTo: .largeTitle) private var headingSize = 32
    var addingServer = false
    let savedAccount: Account?
    init(addingServer: Bool = false, account: Account? = nil) {
        self.addingServer = addingServer
        savedAccount = account
        _server = State(initialValue: account?.server.absoluteString ?? "")
        _username = State(initialValue: account?.name ?? "")
    }
    @State private var showingAdvanced = false
    @State private var server = ""
    @State private var localServer = ""
    @State private var showLocalServerField = false
    @State private var backend: ServerBackend = .jellyfin
    @State private var username = ""
    @State private var password = ""
    @State private var error: String?
    @State private var connecting = false
    @State private var connectionTask: Task<Void, Never>?
    @State private var reachableName: String?
    @State private var detectedBackend: ServerBackend?
    @FocusState private var field: Field?
    enum Field { case server, username, password, localServer }

    private var trimmedServer: String { server.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedUsername: String { username.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        GeometryReader { geometry in
            connectScrollBody(geometry: geometry)
        }
        .background(Color.reelBackground.ignoresSafeArea())
        .toolbar { if addingServer { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { connectionTask?.cancel(); dismiss() } } } }
        .sheet(isPresented: $showingAdvanced) {
            NavigationStack {
                AdvancedConnectionView(server: $server, localServer: $localServer, deviceID: session.deviceID) { account in
                    let trimmedLocal = localServer.trimmingCharacters(in: .whitespacesAndNewlines)
                    let parsedLocal: URL? = trimmedLocal.isEmpty ? nil : try ServerRouteProber.normalizeLocal(trimmedLocal, remote: account.server)
                    try await session.accept(account, localServer: parsedLocal, backend: backend)
                    if addingServer { dismiss() }
                }
            }.clearOfCrease()
        }
        .onChange(of: server) { _, _ in error = nil }
        .onChange(of: localServer) { _, newValue in
            error = nil
            if !newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { showLocalServerField = true }
        }
        .onChange(of: username) { _, _ in error = nil }
        .onChange(of: password) { _, _ in error = nil }
        .onDisappear { connectionTask?.cancel(); password = "" }
        .task(id: server) {
            reachableName = nil
            detectedBackend = nil
            do {
                try await Task.sleep(for: .milliseconds(300))
                let normalized = try JellyfinAPI.normalize(server)
                let probe = try await JellyfinAPI.probePublicServer(at: normalized, deviceID: session.deviceID, preferredBackend: backend, timeout: 4)
                try Task.checkCancellation()
                reachableName = probe.info.ServerName
                detectedBackend = probe.backend
                if probe.backend == .emby { backend = .emby }
            } catch { }
        }
        .onAppear {
            if let savedAccount {
                if localServer.isEmpty, let existingLocal = session.localServer(for: savedAccount) {
                    localServer = existingLocal.absoluteString
                    showLocalServerField = true
                }
                backend = session.backend(for: savedAccount)
            }
            #if DEBUG
            if savedAccount == nil, server.isEmpty, let testServer = ProcessInfo.processInfo.environment["REEL_QA_SERVER"] {
                server = testServer
            }
            #endif
        }
    }

    @ViewBuilder
    private func connectScrollBody(geometry: GeometryProxy) -> some View {
        // The layout swap keeps the same fields, so focus and the keyboard
        // survive a width change such as opening a foldable.
        let spread: FoldSpread? = (addingServer || dynamicTypeSize.isAccessibilitySize)
            ? nil
            : FoldSpread(crease: foldCrease, in: geometry.frame(in: .global))
        let wide: Bool = spread != nil || AdaptiveLayout.connectSideBySide(
            horizontalSizeClass,
            accessibility: dynamicTypeSize.isAccessibilitySize,
            width: geometry.size.width
        )
        let column: CGFloat = wide || horizontalSizeClass != .regular ? 1100 : AdaptiveLayout.Connect.stackedColumn
        let horizontalPadding: CGFloat = spread != nil ? 0 : (wide ? 48 : 24)
        let maxContainerWidth: CGFloat = spread != nil ? geometry.size.width : column

        ScrollViewReader { scroll in
            ScrollView {
                connectLayoutContent(spread: spread, wide: wide, containerWidth: geometry.size.width)
                    .padding(.horizontal, horizontalPadding)
                    .padding(.vertical, 24)
                    .frame(maxWidth: maxContainerWidth, minHeight: geometry.size.height, alignment: .leading)
                    .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: field) { _, focused in
                if let focused { reveal(focused, in: scroll) }
            }
            .onChange(of: geometry.size) { previous, current in
                if current.width != previous.width || current.height < previous.height,
                   let field {
                    reveal(field, in: scroll)
                }
            }
        }
    }

    @ViewBuilder
    private func connectLayoutContent(spread: FoldSpread?, wide: Bool, containerWidth: CGFloat) -> some View {
        let introLeading: CGFloat = spread != nil ? max(24, screenInsets.leading + 20) : 0
        let introTrailing: CGFloat = spread != nil ? 20 : 0
        let formLeading: CGFloat = spread != nil ? 20 : 0
        let formTrailing: CGFloat = spread != nil ? max(24, screenInsets.trailing + 20) : 0
        let leftWidth: CGFloat? = spread.map(\.leadingWidth)
        let rightWidth: CGFloat? = spread.map { max(0, containerWidth - $0.trailingStart) }
        let pairSpacing: CGFloat = spread?.crease.width ?? 56
        let formMaxWidth: CGFloat? = spread != nil ? nil : (wide ? 380 : .infinity)
        let layout = wide
            ? AnyLayout(HStackLayout(alignment: .center, spacing: pairSpacing))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 0))

        VStack(alignment: .leading, spacing: 0) {
            if addingServer {
                form.frame(maxWidth: 500)
            } else {
                // Side by side, the mark heads the page and the pair sits in the middle.
                // On an open iPhone Duo, the two columns sit on either side of the crease.
                // Stacked, the form rests on the bottom within thumb reach, and the mark
                // and introduction sit centered in the room above it, so a tall phone
                // shows no empty band. When the keyboard or large text takes the room, it scrolls.
                if wide, spread == nil {
                    ReelMark().padding(.top, 8)
                    Spacer(minLength: 40)
                }
                layout {
                    if !wide { Spacer(minLength: 0) }
                    introduction(withMark: !wide || spread != nil)
                        .padding(.leading, introLeading)
                        .padding(.trailing, introTrailing)
                        .frame(width: leftWidth, alignment: .leading)
                    if !wide { Spacer(minLength: 28) }
                    form
                        .padding(.leading, formLeading)
                        .padding(.trailing, formTrailing)
                        .frame(width: rightWidth)
                        .frame(maxWidth: formMaxWidth)
                }
                if wide, spread == nil {
                    Spacer(minLength: 40)
                }
            }
        }
    }

    private func introduction(withMark: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if withMark { ReelMark().padding(.bottom, 14) }
            Text("Connect to \(backend.displayName)")
                .font(.system(size: headingSize, weight: .bold)).tracking(-0.8)
                .fixedSize(horizontal: false, vertical: true)
            Text("Sign in to your Jellyfin or Emby server to start watching.")
                .font(.body).foregroundStyle(Color.reelMuted)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 380, alignment: .leading)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 16) {
            if addingServer { Text("Add a server").font(.title2.weight(.bold)).padding(.bottom, 4) }
            VStack(spacing: 0) {
                fieldRow(.server) {
                    HStack(spacing: 8) {
                        fieldLabel("Server address").layoutPriority(1)
                        Spacer(minLength: 8)
                        if let reachableName {
                            let label = detectedBackend == .emby ? "\(reachableName) (Emby)" : reachableName
                            Label(label, systemImage: "checkmark.circle.fill").font(.caption.weight(.semibold))
                                .foregroundStyle(Color.reelBlue).lineLimit(1).truncationMode(.tail)
                                .accessibilityIdentifier("serverReachable")
                        }
                    }
                    TextField("https://your-server", text: $server).textContentType(.URL).keyboardType(.URL)
                        .focused($field, equals: .server).submitLabel(.next).onSubmit { field = .username }
                        .accessibilityIdentifier("server")
                }
                ConnectDivider()
                fieldRow(.username) {
                    fieldLabel("Username")
                    TextField("Your \(backend.displayName) username", text: $username).textContentType(.username)
                        .focused($field, equals: .username).submitLabel(.next).onSubmit { field = .password }
                        .accessibilityIdentifier("username")
                }
                ConnectDivider()
                fieldRow(.password) {
                    fieldLabel("Password")
                    SecureField("Your \(backend.displayName) password", text: $password).textContentType(.password)
                        .focused($field, equals: .password).submitLabel(.go).onSubmit { connect() }.accessibilityIdentifier("password")
                }
            }
            .background(Color.reelSurface, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.reelHairline))
            if trimmedServer.lowercased().hasPrefix("http:") {
                note("HTTP sends your sign-in unencrypted. Use it only on a trusted network or through Tailscale.", systemImage: "lock.open")
            }
            if let error {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "exclamationmark.circle.fill").accessibilityHidden(true)
                    Text(error).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("connectionError")
                }.font(.footnote.weight(.medium)).foregroundStyle(.orange)
            }
            VStack(spacing: 4) {
                Button(action: connect) {
                    HStack(spacing: 10) {
                        if connecting { ProgressView().tint(Color.reelBackground) }
                        Text(connecting ? "Connecting…" : addingServer ? "Save and connect" : "Sign in")
                    }.frame(maxWidth: .infinity)
                }.buttonStyle(PrimaryButton()).disabled(connecting || trimmedUsername.isEmpty || trimmedServer.isEmpty)
                    .accessibilityIdentifier("connect")
                Button { showingAdvanced = true } label: {
                    Text("More ways to connect").font(.subheadline.weight(.semibold)).foregroundStyle(Color.reelMuted)
                        .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityHint("Find servers nearby, use Quick Connect, add gateway headers or play a stream URL.")
                    .accessibilityIdentifier("advancedConnection")
            }
            // Room below the buttons so they never sit flush against the keyboard.
            .padding(.bottom, 8).id(Self.connectAnchor)

            if showLocalServerField {
                VStack(spacing: 0) {
                    fieldRow(.localServer) {
                        HStack {
                            fieldLabel("Local LAN address (optional)")
                            Spacer()
                            Button("Hide") { showLocalServerField = false }
                                .font(.caption.weight(.semibold)).foregroundStyle(Color.reelMuted)
                        }
                        TextField("http://192.168.1.10:8096", text: $localServer).textContentType(.URL).keyboardType(.URL)
                            .focused($field, equals: .localServer).submitLabel(.go).onSubmit { connect() }
                            .accessibilityIdentifier("connectLocalServer")
                    }
                    ConnectDivider()
                    HStack {
                        fieldLabel("Server type")
                        Spacer()
                        Picker("Server type", selection: $backend) {
                            ForEach(ServerBackend.allCases, id: \.self) { kind in
                                Text(kind.displayName).tag(kind)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(maxWidth: 190)
                        .accessibilityIdentifier("serverBackendPicker")
                    }
                    .padding(.horizontal, 16).padding(.vertical, 10)
                }
                .background(Color.reelSurface, in: RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.reelHairline))
            } else {
                Button {
                    showLocalServerField = true
                } label: {
                    Label("Local LAN address or Emby server", systemImage: "wifi")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(Color.reelTertiary)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("toggleLocalAndBackendOptions")
            }
        }
        .textInputAutocapitalization(.never).autocorrectionDisabled()
        .disabled(connecting)
    }

    /// One labelled field in the grouped panel. A tap anywhere on the row focuses its field.
    private func fieldRow(_ which: Field, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 4) { content() }
            .font(.body).foregroundStyle(Color.reelText)
            .padding(.horizontal, 16).padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
            .contentShape(Rectangle()).onTapGesture { field = which }
            .id(which)
    }

    private func note(_ text: String, systemImage: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: systemImage).accessibilityHidden(true)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }.font(.footnote).foregroundStyle(Color.reelMuted).padding(.horizontal, 4)
    }
    /// Keeps the focused field on screen. From the password field the next step is the
    /// connect button, so the button is scrolled up to the keyboard's edge instead; the
    /// password field sits just above it.
    private func reveal(_ focused: Field, in scroll: ScrollViewProxy) {
        if focused == .password { scroll.scrollTo(Self.connectAnchor, anchor: .bottom) }
        else { scroll.scrollTo(focused, anchor: .center) }
    }
    private static let connectAnchor = "connectButton"

    private func fieldLabel(_ value: String) -> some View {
        Text(value).font(.caption.weight(.semibold)).foregroundStyle(Color.reelMuted)
    }
    private func connect() {
        guard !connecting, !trimmedUsername.isEmpty, !trimmedServer.isEmpty else { return }
        field = nil; error = nil; connecting = true
        let localInput: String? = showLocalServerField || !localServer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? localServer : nil
        let chosenBackend = backend
        connectionTask = Task {
            defer { connecting = false }
            do {
                var targetServer = trimmedServer
                var effectiveBackend = chosenBackend
                if chosenBackend == .emby, let normalized = try? JellyfinAPI.normalize(trimmedServer),
                   let probed = try? await JellyfinAPI.probePublicServer(at: normalized, deviceID: session.deviceID, preferredBackend: .emby, timeout: 4) {
                    targetServer = probed.server.absoluteString
                    effectiveBackend = probed.backend
                }
                try await session.signIn(server: targetServer, username: trimmedUsername, password: password,
                                         localServer: localInput, backend: effectiveBackend)
                password = ""
                if addingServer { dismiss() }
            }
            catch is CancellationError { }
            catch { self.error = error.localizedDescription }
        }
    }
}

/// Hairline between rows of the sign-in panel, inset to the text.
private struct ConnectDivider: View {
    var body: some View { Rectangle().fill(Color.reelHairline).frame(height: 1).padding(.leading, 16) }
}
