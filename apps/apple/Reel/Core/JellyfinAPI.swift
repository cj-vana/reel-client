import Foundation
import Network

enum ServerBackend: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    case jellyfin
    case emby

    var displayName: String {
        switch self {
        case .jellyfin: "Jellyfin"
        case .emby: "Emby"
        }
    }
}

struct PublicServerProbe: Decodable, Sendable {
    let ServerName: String
    let Version: String?
    let ProductName: String?
    let Id: String?

    var detectedBackend: ServerBackend {
        if ProductName?.lowercased().contains("emby") == true { return .emby }
        return .jellyfin
    }
}

final class SameOriginRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    let server: URL?
    init(server: URL? = nil) { self.server = server }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        guard let from = task.originalRequest?.url, let to = request.url,
              JellyfinAPI.sameOrigin(from, to) else { completionHandler(nil); return }
        if let server {
            let base = server.standardized.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let target = to.standardized.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard !to.path.split(separator: "/").contains(".."),
                  base.isEmpty || target == base || target.hasPrefix(base + "/") else { completionHandler(nil); return }
        }
        completionHandler(request)
    }
}

struct JellyfinAPI: Sendable {
    let server: URL
    let token: String?
    let userID: String?
    let deviceID: String
    let historyEnabled: Bool
    let backend: ServerBackend
    let gatewayHeaders: [GatewayHeader]
    var isSimulatorPreview: Bool { Self.previewProtected(server: server) }
    static func previewProtected(server: URL) -> Bool {
        #if DEBUG || targetEnvironment(simulator)
        return !GatewayHeaderStore.isLoopback(server.host)
        #else
        return false
        #endif
    }
    var redirects: SameOriginRedirects { SameOriginRedirects(server: server) }
    var recordsHistory: Bool { historyEnabled && !isSimulatorPreview }
    static let transport: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration, delegate: SameOriginRedirects(), delegateQueue: nil)
    }()
    static let fields = "Overview,Genres"

    init(server: URL, token: String? = nil, userID: String? = nil, deviceID: String, historyEnabled: Bool = true, backend: ServerBackend = .jellyfin) {
        self.server = server; self.token = token; self.userID = userID; self.deviceID = deviceID; self.historyEnabled = historyEnabled; self.backend = backend
        gatewayHeaders = (try? GatewayHeaderStore.read(for: server)) ?? []
    }

    static func normalize(_ raw: String) throws -> URL {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
              var parts = URLComponents(string: trimmed),
              ["https", "http"].contains(parts.scheme?.lowercased() ?? ""),
              let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil,
              !parts.path.split(separator: "/").contains("..") else { throw ReelError.invalidServer }
        parts.scheme = parts.scheme?.lowercased()
        parts.host = host.lowercased()
        if (parts.scheme == "https" && parts.port == 443) || (parts.scheme == "http" && parts.port == 80) { parts.port = nil }
        if parts.scheme == "http", !isPrivateHost(host) { throw ReelError.insecureRemote }
        parts.path = parts.path.replacingOccurrences(of: "/+$", with: "", options: .regularExpression)
        guard let url = parts.url else { throw ReelError.invalidServer }
        return url
    }

    static func isPrivateHost(_ host: String) -> Bool {
        let h = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if h == "localhost" || h == "::1" || h.hasSuffix(".local") || h.hasSuffix(".ts.net") { return true }
        if let ipv6 = IPv6Address(h) {
            let bytes = Array(ipv6.rawValue)
            if ipv6.isLoopback || ipv6.isLinkLocal { return true }
            // Unique local IPv6 addresses (fc00::/7).
            if bytes.count == 16 && (bytes[0] & 0xfe) == 0xfc { return true }
            return false
        }
        let components = h.split(separator: ".", omittingEmptySubsequences: false)
        guard components.count == 4,
              components.allSatisfy({ !$0.isEmpty && $0.allSatisfy({ $0.isASCII && $0.isNumber }) }) else { return false }
        let n = components.compactMap { Int($0) }
        guard n.count == 4, n.allSatisfy({ (0...255).contains($0) }) else { return false }
        return n[0] == 10 || n[0] == 127 || (n[0] == 192 && n[1] == 168)
            || (n[0] == 172 && (16...31).contains(n[1])) || (n[0] == 100 && (64...127).contains(n[1]))
    }

    static func sameOrigin(_ a: URL, _ b: URL) -> Bool {
        func port(_ u: URL) -> Int { u.port ?? (u.scheme == "https" ? 443 : 80) }
        return a.scheme?.lowercased() == b.scheme?.lowercased() && a.host?.lowercased() == b.host?.lowercased() && port(a) == port(b)
    }

    var authorization: String {
        func clean(_ s: String) -> String { s.filter { $0 != "\"" && $0 != "\\" && !$0.isNewline && !$0.isASCIIControl } }
        #if os(tvOS)
        let device = "Apple TV"
        #else
        let device = "iPhone"
        #endif
        var value = "MediaBrowser Client=\"Reel\", Device=\"\(device)\", DeviceId=\"\(clean(deviceID))\", Version=\"1.0.0\""
        if let token { value += ", Token=\"\(clean(token))\"" }
        return value
    }

    func url(_ path: String, query: [String: String] = [:]) -> URL {
        guard var parts = URLComponents(url: server, resolvingAgainstBaseURL: false) else { return server }
        let trimmed = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if !trimmed.isEmpty { parts.path += "/" + trimmed }
        if !query.isEmpty { parts.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) } }
        return parts.url ?? server
    }

    func request(_ path: String, query: [String: String] = [:], method: String = "GET", body: Data? = nil) -> URLRequest {
        var request = URLRequest(url: url(path, query: query))
        request.httpMethod = method
        request.timeoutInterval = 18
        request.setValue(authorization, forHTTPHeaderField: "Authorization")
        if backend == .emby {
            request.setValue(authorization, forHTTPHeaderField: "X-Emby-Authorization")
            if let token, !token.isEmpty { request.setValue(token, forHTTPHeaderField: "X-Emby-Token") }
        }
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body { request.httpBody = body; request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        try? GatewayHeaderStore.apply(gatewayHeaders, to: &request, server: server)
        return request
    }

    static func probePublicServer(at server: URL, deviceID: String, preferredBackend: ServerBackend = .jellyfin, timeout: TimeInterval = 5) async throws -> (server: URL, info: PublicServerProbe, backend: ServerBackend) {
        let clampedTimeout = min(15, max(0.5, timeout))
        let primary = JellyfinAPI(server: server, deviceID: deviceID, backend: preferredBackend)
        var primaryRequest = primary.request("System/Info/Public")
        primaryRequest.timeoutInterval = clampedTimeout
        do {
            let info: PublicServerProbe = try await primary.decode(primaryRequest)
            let resolvedBackend: ServerBackend = (preferredBackend == .emby || info.detectedBackend == .emby) ? .emby : .jellyfin
            return (server, info, resolvedBackend)
        } catch let firstError {
            // Many Emby servers mount their API under /emby.
            let lowerPath = server.path.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard !lowerPath.hasSuffix("emby"), var components = URLComponents(url: server, resolvingAgainstBaseURL: false) else {
                throw firstError
            }
            components.path = (components.path.hasSuffix("/") ? components.path : components.path + "/") + "emby"
            guard let embyURL = components.url, let normalized = try? Self.normalize(embyURL.absoluteString) else {
                throw firstError
            }
            let embyAPI = JellyfinAPI(server: normalized, deviceID: deviceID, backend: .emby)
            var embyRequest = embyAPI.request("System/Info/Public")
            embyRequest.timeoutInterval = clampedTimeout
            let info: PublicServerProbe = try await embyAPI.decode(embyRequest)
            return (normalized, info, .emby)
        }
    }

    func send(_ request: URLRequest) async throws -> Data {
        let path = request.url?.path.lowercased() ?? ""
        let mutates = !["GET", "HEAD"].contains(request.httpMethod ?? "GET")
        let history = path.contains("/sessions/playing") || path.contains("/userplayeditems")
        let previewAllowed = path.hasSuffix("/users/authenticatebyname") || path.hasSuffix("/quickconnect/initiate") || path.hasSuffix("/users/authenticatewithquickconnect") || path.hasSuffix("/playbackinfo")
            || path.hasSuffix("/sessions/logout") || path.hasSuffix("/videos/activeencodings") || path.hasSuffix("/livestreams/close")
        if mutates && ((history && !recordsHistory) || (isSimulatorPreview && !previewAllowed)) { throw ReelError.previewProtected }
        do {
            let (data, response) = try await Self.transport.data(for: request, delegate: redirects)
            guard let response = response as? HTTPURLResponse else { throw ReelError.invalidResponse }
            guard (200..<300).contains(response.statusCode) else {
                if response.statusCode == 401 || response.statusCode == 403 { throw ReelError.unauthorized }
                throw ReelError.server(response.statusCode)
            }
            return data
        } catch is CancellationError { throw CancellationError() }
        catch let error as URLError where error.code == .cancelled { throw CancellationError() }
        catch let error as ReelError { throw error }
        catch { throw ReelError.unavailable }
    }

    func get<T: Decodable & Sendable>(_ path: String, query: [String: String] = [:]) async throws -> T {
        try await decode(request(path, query: query))
    }
    func decode<T: Decodable & Sendable>(_ request: URLRequest) async throws -> T {
        let data = try await send(request)
        do { return try JSONDecoder().decode(T.self, from: data) } catch { throw ReelError.invalidResponse }
    }
    func post(_ path: String, body: [String: any Sendable] = [:], query: [String: String] = [:], method: String = "POST") async throws {
        let data = try JSONSerialization.data(withJSONObject: body)
        _ = try await send(request(path, query: query, method: method, body: data))
    }

    func authenticate(username: String, password: String) async throws -> Account {
        let info: ServerInfo = try await get("System/Info/Public")
        let body = try JSONSerialization.data(withJSONObject: ["Username": username, "Pw": password])
        let auth: Authentication = try await decode(request("Users/AuthenticateByName", method: "POST", body: body))
        guard !auth.AccessToken.isEmpty, !auth.User.Id.isEmpty else { throw ReelError.invalidResponse }
        return Account(server: server, token: auth.AccessToken, userID: auth.User.Id, name: auth.User.Name, serverName: info.ServerName)
    }

    var userQuery: [String: String] { ["userId": userID ?? "", "fields": Self.fields, "enableUserData": "true"] }
    func page(_ path: String, query: [String: String] = [:]) async throws -> ItemPage {
        try await get(path, query: userQuery.merging(query) { _, new in new })
    }
    func item(_ id: String) async throws -> MediaItem { try await get("Items/\(id)", query: userQuery.merging(["fields": "Overview,Genres,MediaSources,People,Chapters,ProviderIds"]) { _, new in new }) }
    func findByTMDB(id: Int, kind: SeerrMediaKind) async throws -> MediaItem? {
        guard id > 0 else { return nil }
        let type = kind == .movie ? "Movie" : "Series"
        let results = try await page("Items", query: [
            "anyProviderIdEquals": "tmdb.\(id)",
            "includeItemTypes": type,
            "recursive": "true",
            "limit": "1",
            "fields": "Overview,Genres,MediaSources,People,Chapters,ProviderIds"
        ])
        return results.Items.first
    }
    func resolveSeerrMedia(mediaInfo: SeerrMediaInfo?, tmdbID: Int, kind: SeerrMediaKind) async -> MediaItem? {
        if let mediaID = mediaInfo?.preferredJellyfinID,
           let direct = try? await item(mediaID) {
            return direct
        }
        return try? await findByTMDB(id: tmdbID, kind: kind)
    }
    func localTrailers(_ itemID: String) async throws -> [MediaItem] {
        try await get("Items/\(itemID)/LocalTrailers", query: userQuery)
    }
    func latest(type: String) async throws -> [MediaItem] {
        try await get("Items/Latest", query: userQuery.merging(["includeItemTypes": type, "limit": "18"]) { _, new in new })
    }
    func favorite(_ id: String, value: Bool) async throws {
        _ = try await send(request("UserFavoriteItems/\(id)", query: ["userId": userID ?? ""], method: value ? "POST" : "DELETE"))
    }
    func imageRequest(_ item: MediaItem, backdrop: Bool, width: Int) -> URLRequest {
        let ref = item.imageReference(backdrop: backdrop)
        var q = ["maxWidth": String(width), "quality": "85"]
        q["tag"] = ref.tag
        return request("Items/\(ref.id)/Images/\(ref.type)", query: q)
    }

    func playback(_ item: MediaItem, quality: StreamQuality, audio: Int? = nil, subtitle: Int? = nil, mediaSourceID: String? = nil, forceHLS: Bool = false, compatibilityMode: Bool = false, bitrate: Int? = nil, liveStreamID: String? = nil) async throws -> PlaybackInfo {
        let bitrate = min(120_000_000, max(250_000, bitrate ?? quality.rawValue))
        let policy = PlaybackNegotiation(forceHLS: forceHLS, compatibilityMode: compatibilityMode, dataSaver: quality == .dataSaver)
        let capabilities = PlaybackCapabilities.current()
        let profile = capabilities.profile(bitrate: bitrate, compatibility: policy.compatibility, dataSaver: quality == .dataSaver)
        var body: [String: any Sendable] = ["UserId": userID ?? "", "MaxStreamingBitrate": bitrate,
            "StartTimeTicks": item.resumeTicks, "EnableDirectPlay": policy.allowsDirectPlay(audio: audio, subtitle: subtitle),
            "EnableDirectStream": false, "EnableTranscoding": true, "AllowVideoStreamCopy": policy.allowsStreamCopy,
            "AllowAudioStreamCopy": policy.allowsStreamCopy, "AutoOpenLiveStream": true, "DeviceProfile": profile]
        body["AudioStreamIndex"] = audio
        body["SubtitleStreamIndex"] = subtitle
        body["MediaSourceId"] = mediaSourceID
        body["LiveStreamId"] = liveStreamID
        let data = try JSONSerialization.data(withJSONObject: body)
        return try await decode(request("Items/\(item.id)/PlaybackInfo", method: "POST", body: data))
    }

    func streamURL(item: MediaItem, source: MediaSource, sessionID: String) throws -> (url: URL, method: String, offset: Double) {
        let endpoint: URL
        let method: String
        let offset: Double
        if source.SupportsDirectPlay == true {
            endpoint = url("Videos/\(item.id)/stream", query: ["static": "true", "mediaSourceId": source.Id, "playSessionId": sessionID, "deviceId": deviceID])
            method = "DirectPlay"; offset = 0
        } else if let path = source.TranscodingUrl, let parsed = URLComponents(string: path) {
            guard !parsed.path.split(separator: "/").contains("..") else { throw ReelError.unsafeStream }
            if parsed.scheme != nil || parsed.host != nil {
                guard let absolute = parsed.url else { throw ReelError.noStream }
                endpoint = absolute
            } else {
                guard var target = URLComponents(url: server, resolvingAgainstBaseURL: false) else { throw ReelError.noStream }
                let base = server.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                let relative = parsed.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                target.path = "/" + ((!base.isEmpty && relative != base && !relative.hasPrefix(base + "/")) ? base + "/" + relative : relative)
                target.percentEncodedQuery = parsed.percentEncodedQuery
                guard let built = target.url else { throw ReelError.noStream }
                endpoint = built
            }
            method = "Transcode"; offset = 0
        } else { throw ReelError.noStream }
        let basePath = server.standardized.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let targetPath = endpoint.standardized.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard Self.sameOrigin(server, endpoint),
              !endpoint.path.split(separator: "/").contains(".."),
              basePath.isEmpty || targetPath == basePath || targetPath.hasPrefix(basePath + "/"),
              var parts = URLComponents(url: endpoint, resolvingAgainstBaseURL: false),
              parts.user == nil, parts.password == nil else { throw ReelError.unsafeStream }
        // AVPlayer loads HLS subresources itself; native stream authentication uses ApiKey (Jellyfin) or api_key (Emby).
        parts.queryItems = (parts.queryItems ?? []).filter { !["apikey", "api_key"].contains($0.name.lowercased()) }
        if let token, !token.isEmpty {
            parts.queryItems?.append(URLQueryItem(name: backend == .emby ? "api_key" : "ApiKey", value: token))
        }
        guard let authenticated = parts.url else { throw ReelError.noStream }
        return (authenticated, method, offset)
    }
}

private extension Character {
    var isASCIIControl: Bool { unicodeScalars.contains { $0.value < 32 || $0.value == 127 } }
}
