import Foundation
import Observation
import SwiftUI

/// Optional per-account local LAN address with automatic LAN-first resolution and transparent remote fallback.
@MainActor @Observable final class TVLocalServerStore {
    enum RouteState: Equatable, Sendable {
        case primary
        case checking
        case localLAN
        case fallbackRemote

        var label: String {
            switch self {
            case .primary: "Using server address"
            case .checking: "Checking local network…"
            case .localLAN: "Connected via local LAN"
            case .fallbackRemote: "Local LAN unreachable, using remote address"
            }
        }
    }

    private(set) var mappings: [String: URL] = [:]
    private(set) var resolvedServers: [String: URL] = [:]
    private(set) var routes: [String: RouteState] = [:]
    private(set) var endpointRevision = 0

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var probeGeneration: [String: UUID] = [:]
    private static let storageKey = "tvLocalServerMappings.v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        load()
    }

    func localURL(for accountID: String) -> URL? {
        mappings[accountID]
    }

    func routeState(for accountID: String) -> RouteState {
        routes[accountID] ?? (mappings[accountID] == nil ? .primary : .fallbackRemote)
    }

    func effectiveServer(for account: Account) -> URL {
        resolvedServers[account.id] ?? account.server
    }

    @discardableResult
    func setLocalURL(_ raw: String, for accountID: String) throws -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            mappings.removeValue(forKey: accountID)
            let changed = resolvedServers.removeValue(forKey: accountID) != nil
            routes[accountID] = .primary
            probeGeneration[accountID] = UUID()
            persist()
            if changed { endpointRevision += 1 }
            return nil
        }
        let normalized = try JellyfinAPI.normalize(trimmed)
        mappings[accountID] = normalized
        persist()
        return normalized
    }

    func clear(accountID: String) {
        mappings.removeValue(forKey: accountID)
        let changed = resolvedServers.removeValue(forKey: accountID) != nil
        routes.removeValue(forKey: accountID)
        probeGeneration[accountID] = UUID()
        persist()
        if changed { endpointRevision += 1 }
    }

    /// Probes the saved local LAN address first (short timeout) and falls back cleanly to the account's primary URL.
    @discardableResult
    func resolve(account: Account, probe: (@Sendable (URL) async -> Bool)? = nil) async -> URL {
        guard let local = mappings[account.id] else {
            let changed = resolvedServers.removeValue(forKey: account.id) != nil
            routes[account.id] = .primary
            if changed { endpointRevision += 1 }
            return account.server
        }
        // If local matches primary, no separate probe is needed.
        if JellyfinAPI.sameOrigin(local, account.server), local.path == account.server.path {
            let changed = resolvedServers[account.id] != account.server
            resolvedServers[account.id] = account.server
            routes[account.id] = .localLAN
            if changed { endpointRevision += 1 }
            return account.server
        }

        let generation = UUID()
        probeGeneration[account.id] = generation
        routes[account.id] = .checking

        let check = probe ?? Self.defaultProbe
        let reachable = await check(local)
        guard !Task.isCancelled, probeGeneration[account.id] == generation else {
            return effectiveServer(for: account)
        }

        let chosen = reachable ? local : account.server
        let previous = resolvedServers[account.id] ?? account.server
        resolvedServers[account.id] = chosen
        routes[account.id] = reachable ? .localLAN : .fallbackRemote
        if chosen != previous {
            endpointRevision += 1
        }
        return chosen
    }

    private nonisolated static func defaultProbe(url: URL) async -> Bool {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return false }
        components.path += "/System/Info/Public"
        guard let probeURL = components.url else { return false }
        var request = URLRequest(url: probeURL)
        request.httpMethod = "GET"
        request.timeoutInterval = 1.5
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        do {
            let (data, response) = try await JellyfinAPI.transport.data(for: request, delegate: SameOriginRedirects(server: url))
            guard let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode),
                  let resolved = http.url, JellyfinAPI.sameOrigin(resolved, url),
                  (try? JSONDecoder().decode(ServerInfo.self, from: data)) != nil else { return false }
            return true
        } catch {
            return false
        }
    }

    private func load() {
        guard let raw = defaults.dictionary(forKey: Self.storageKey) as? [String: String] else { return }
        var loaded: [String: URL] = [:]
        for (accountID, value) in raw {
            if let url = try? JellyfinAPI.normalize(value) {
                loaded[accountID] = url
            }
        }
        mappings = loaded
    }

    private func persist() {
        let raw = mappings.mapValues(\.absoluteString)
        defaults.set(raw, forKey: Self.storageKey)
    }
}

struct TVLocalServerEditorView: View {
    let account: Account
    @Environment(TVCoordinator.self) private var coordinator
    @Environment(\.dismiss) private var dismiss
    @State private var localAddress = ""
    @State private var error: String?
    @State private var testing = false
    @State private var statusMessage: String?

    var body: some View {
        HStack(alignment: .center, spacing: 100) {
            VStack(alignment: .leading, spacing: 24) {
                Text("Local LAN address")
                    .font(.system(size: 52, weight: .bold))
                    .tracking(-0.6)
                    .accessibilityIdentifier("localServerTitle")
                Text("When your Apple TV is on your home network, Reel checks this local address first for direct, low-latency streaming and falls back to your remote address automatically.")
                    .font(.system(size: 26))
                    .foregroundStyle(Color.tvMuted)
                    .fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 8) {
                    Text("Remote address")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(Color.tvTertiary)
                    Text(account.server.absoluteString)
                        .font(.system(size: 24, weight: .medium))
                        .foregroundStyle(Color.reelText)
                }
                .padding(.top, 8)
                Text(coordinator.localServers.routeState(for: account.id).label)
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(coordinator.localServers.routeState(for: account.id) == .localLAN ? Color.reelBlue : Color.tvMuted)
                    .accessibilityIdentifier("localServerRouteStatus")
            }
            .frame(maxWidth: 700, alignment: .leading)

            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Local LAN address (optional)")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(Color.reelText.opacity(0.82))
                        .accessibilityHidden(true)
                    TextField("", text: $localAddress, prompt: Text("http://jellyfin.local:8096").foregroundStyle(Color.tvFieldPlaceholder))
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.system(size: 28, weight: .medium))
                        .disabled(testing)
                        .accessibilityLabel("Local LAN address")
                        .accessibilityIdentifier("localServerField")
                        .background(Capsule().fill(Color(red: 0.2, green: 0.2, blue: 0.224)))
                }
                if let error {
                    Text(error)
                        .font(.system(size: 23))
                        .foregroundStyle(.orange)
                        .accessibilityIdentifier("localServerError")
                }
                if let statusMessage {
                    Text(statusMessage)
                        .font(.system(size: 23))
                        .foregroundStyle(Color.reelBlue)
                        .accessibilityIdentifier("localServerTestStatus")
                }
                HStack(spacing: 20) {
                    Button {
                        Task { await saveAndTest() }
                    } label: {
                        HStack(spacing: 12) {
                            if testing { ProgressView() }
                            Text(testing ? "Checking…" : "Save & test")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .disabled(testing)
                    .accessibilityIdentifier("saveLocalServer")

                    if coordinator.localServers.localURL(for: account.id) != nil {
                        Button("Clear", role: .destructive) {
                            _ = try? coordinator.localServers.setLocalURL("", for: account.id)
                            localAddress = ""
                            error = nil
                            statusMessage = "Local LAN address cleared."
                        }
                        .disabled(testing)
                        .accessibilityIdentifier("clearLocalServer")
                    }
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("closeLocalServer")
                }
                .padding(.top, 12)
            }
            .font(.system(size: 25, weight: .semibold))
            .frame(width: 740)
            .padding(40)
            .background(Color.reelSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .focusSection()
        }
        .padding(.horizontal, TVLayout.margin)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.reelBackground.ignoresSafeArea())
        .onAppear {
            localAddress = coordinator.localServers.localURL(for: account.id)?.absoluteString ?? ""
        }
        .onExitCommand { dismiss() }
    }

    private func saveAndTest() async {
        error = nil
        statusMessage = nil
        do {
            let saved = try coordinator.localServers.setLocalURL(localAddress, for: account.id)
            if saved == nil {
                statusMessage = "Using primary server address."
                return
            }
            testing = true
            defer { testing = false }
            _ = await coordinator.localServers.resolve(account: account)
            let state = coordinator.localServers.routeState(for: account.id)
            statusMessage = state == .localLAN
                ? "Local LAN address reachable and active."
                : "Saved. Local LAN isn’t reachable right now, so Reel will use the remote address."
        } catch {
            self.error = error.localizedDescription
        }
    }
}
