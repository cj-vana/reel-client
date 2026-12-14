import Foundation
import Observation
import Security
import Synchronization
#if os(iOS)
import UIKit
#endif

// MARK: - Errors & Validation

enum MediaConnectionError: LocalizedError, Equatable, Sendable {
    case invalidURL
    case insecureRemote
    case unsafeDestination
    case unauthorized
    case unavailable
    case invalidResponse
    case storage
    case privateViewingBlocked
    case previewProtected
    case invalidPlaylist
    case externalPlayerUnavailable
    case server(Int)

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            "Enter a complete HTTP or HTTPS address without embedded credentials."
        case .insecureRemote:
            "Use HTTPS for remote addresses. HTTP is allowed only on local networks and Tailscale."
        case .unsafeDestination:
            "This link points outside the connected server. Reel didn’t send your credentials."
        case .unauthorized:
            "Your token or credentials weren’t accepted. Check them and try again."
        case .unavailable:
            "The server couldn’t be reached. Check your connection and try again."
        case .invalidResponse:
            "The server returned a response Reel couldn’t read."
        case .storage:
            "Credentials couldn’t be saved or read securely. Unlock your device and try again."
        case .privateViewingBlocked:
            "Private viewing is on. Turn off Private viewing in Settings to send activity to Trakt."
        case .previewProtected:
            "Simulator preview protects your external accounts. Trakt writes are disabled in this build."
        case .invalidPlaylist:
            "The playlist didn’t contain any valid channels. Check the M3U address or format."
        case .externalPlayerUnavailable:
            "The selected external player isn’t installed or couldn’t open this stream."
        case .server(let code):
            "The server returned an error (\(code)). Try again in a moment."
        }
    }
}

enum DirectSourceKind: String, Codable, Equatable, Hashable, Sendable {
    case directURL
    case iptv
    case plex
    case webdav

    var label: String {
        switch self {
        case .directURL: "Direct stream"
        case .iptv: "IPTV"
        case .plex: "Plex"
        case .webdav: "WebDAV"
        }
    }
}

struct DirectPlaybackSource: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let subtitle: String?
    let url: URL
    let headers: [String: String]
    let isLive: Bool
    let sourceKind: DirectSourceKind

    init(id: String = UUID().uuidString, title: String, subtitle: String? = nil, url: URL,
         headers: [String: String] = [:], isLive: Bool = false, sourceKind: DirectSourceKind = .directURL) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.url = url
        self.headers = headers
        self.isLive = isLive
        self.sourceKind = sourceKind
    }
}

enum DirectStreamValidator {
    static func validateStreamURL(_ raw: String) throws -> URL {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.utf8.count <= 4_096,
              !trimmed.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
              var parts = URLComponents(string: trimmed),
              let scheme = parts.scheme?.lowercased(), ["https", "http"].contains(scheme),
              let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil,
              !parts.path.split(separator: "/").contains("..") else {
            throw MediaConnectionError.invalidURL
        }
        parts.scheme = scheme
        parts.host = host.lowercased()
        if (scheme == "https" && parts.port == 443) || (scheme == "http" && parts.port == 80) {
            parts.port = nil
        }
        if scheme == "http" && !JellyfinAPI.isPrivateHost(host) {
            throw MediaConnectionError.insecureRemote
        }
        guard let url = parts.url else { throw MediaConnectionError.invalidURL }
        return url
    }

    static func validateBaseURL(_ raw: String) throws -> URL {
        do {
            return try JellyfinAPI.normalize(raw)
        } catch ReelError.insecureRemote {
            throw MediaConnectionError.insecureRemote
        } catch {
            throw MediaConnectionError.invalidURL
        }
    }

    static func resolveChildURL(_ href: String, base: URL) throws -> URL {
        let trimmed = href.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
              let rawComponents = URLComponents(string: trimmed),
              !rawComponents.path.split(separator: "/").contains(".."),
              let resolved = URL(string: trimmed, relativeTo: base)?.absoluteURL,
              JellyfinAPI.sameOrigin(resolved, base),
              let parts = URLComponents(url: resolved, resolvingAgainstBaseURL: false),
              parts.user == nil, parts.password == nil,
              !resolved.path.split(separator: "/").contains("..") else {
            throw MediaConnectionError.unsafeDestination
        }
        let basePath = base.standardized.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let targetPath = resolved.standardized.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard basePath.isEmpty || targetPath == basePath || targetPath.hasPrefix(basePath + "/") else {
            throw MediaConnectionError.unsafeDestination
        }
        return resolved
    }

    static func sanitizedDisplayURL(_ url: URL) -> String {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return url.host ?? ""
        }
        parts.user = nil
        parts.password = nil
        parts.query = nil
        parts.fragment = nil
        return parts.string ?? url.absoluteString
    }
}

// MARK: - External Player Handoff

enum ExternalPlayerApp: String, CaseIterable, Codable, Identifiable, Sendable {
    case infuse
    case vlc
    case outplayer

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .infuse: "Infuse"
        case .vlc: "VLC"
        case .outplayer: "Outplayer"
        }
    }

    var name: String { displayName }

    var symbol: String {
        switch self {
        case .infuse: "play.rectangle.on.rectangle"
        case .vlc: "cone"
        case .outplayer: "arrow.up.forward.app"
        }
    }

    var scheme: String {
        switch self {
        case .infuse: "infuse"
        case .vlc: "vlc-x-callback"
        case .outplayer: "outplayer"
        }
    }

    var subtitle: String {
        switch self {
        case .infuse: "Hand off streams to Infuse via x-callback-url."
        case .vlc: "Hand off streams to VLC for Mobile."
        case .outplayer: "Hand off streams to Outplayer."
        }
    }

    /// Builds a direct stream URL for the given Jellyfin/Emby item, refusing preview-protected servers and cross-origin endpoints.
    static func directStreamURL(item: MediaItem, source: MediaSource?, api: JellyfinAPI) -> URL? {
        guard !api.isSimulatorPreview, item.Type != "TvChannel", !item.isSeries, !item.isContainer else { return nil }
        guard !item.id.isEmpty, item.id.utf8.count <= 256,
              item.id.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95 }) else { return nil }
        guard let token = api.token, !token.isEmpty else { return nil }
        let tokenKey = api.backend == .emby ? "api_key" : "ApiKey"
        var query: [String: String] = ["static": "true", tokenKey: token]
        if let sourceID = source?.Id, !sourceID.isEmpty {
            query["mediaSourceId"] = sourceID
        }
        let endpoint = api.url("Videos/\(item.id)/stream", query: query)
        guard JellyfinAPI.sameOrigin(endpoint, api.server),
              let parts = URLComponents(url: endpoint, resolvingAgainstBaseURL: false),
              parts.user == nil, parts.password == nil else { return nil }
        return endpoint
    }

    /// Encodes a validated stream URL into the external player's launch URL scheme.
    func handoffURL(for streamURL: URL, title: String? = nil, subtitleURL: URL? = nil, startSeconds: Int? = nil) -> URL? {
        try? ExternalPlayerHandoff.handoffURL(for: self, streamURL: streamURL, title: title, subtitleURL: subtitleURL, startSeconds: startSeconds)
    }
}

enum ExternalPlayerHandoff {
    static let preferenceKey = "preferredExternalPlayer"

    private static let rfc3986Unreserved = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
    )

    static func percentEncodeQueryValue(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: rfc3986Unreserved) ?? ""
    }

    static func validateStreamURL(_ url: URL) throws -> URL {
        try DirectStreamValidator.validateStreamURL(url.absoluteString)
    }

    static func probeURL(for player: ExternalPlayerApp) -> URL {
        URL(string: "\(player.scheme)://")!
    }

    static func isSchemeDeclared(_ player: ExternalPlayerApp, bundle: Bundle = .main) -> Bool {
        let schemes = bundle.object(forInfoDictionaryKey: "LSApplicationQueriesSchemes") as? [String] ?? []
        return schemes.contains { $0.caseInsensitiveCompare(player.scheme) == .orderedSame }
    }

    static func handoffURL(for player: ExternalPlayerApp, streamURL: URL, title: String? = nil,
                           subtitleURL: URL? = nil, startSeconds: Int? = nil) throws -> URL {
        let safeStream = try validateStreamURL(streamURL)
        let safeSubtitle = try subtitleURL.map { try validateStreamURL($0) }
        let cleanedTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        var pairs: [(String, String)] = [("url", safeStream.absoluteString)]

        switch player {
        case .infuse:
            if let cleanedTitle, !cleanedTitle.isEmpty { pairs.append(("filename", cleanedTitle)) }
            if let safeSubtitle { pairs.append(("sub", safeSubtitle.absoluteString)) }
            if let startSeconds, startSeconds > 0 { pairs.append(("position", String(startSeconds))) }
        case .vlc:
            if let cleanedTitle, !cleanedTitle.isEmpty { pairs.append(("filename", cleanedTitle)) }
            if let safeSubtitle { pairs.append(("sub", safeSubtitle.absoluteString)) }
        case .outplayer:
            if let cleanedTitle, !cleanedTitle.isEmpty { pairs.append(("title", cleanedTitle)) }
            if let safeSubtitle { pairs.append(("sub", safeSubtitle.absoluteString)) }
            if let startSeconds, startSeconds > 0 { pairs.append(("position", String(startSeconds))) }
        }

        let encodedQuery = pairs.map { key, value in
            "\(percentEncodeQueryValue(key))=\(percentEncodeQueryValue(value))"
        }.joined(separator: "&")

        let action = player == .vlc ? "stream" : "play"
        var components = URLComponents()
        components.scheme = player.scheme
        components.host = "x-callback-url"
        components.path = "/" + action
        components.percentEncodedQuery = encodedQuery
        guard let url = components.url else { throw MediaConnectionError.invalidURL }
        return url
    }

    @MainActor static func isAvailable(_ player: ExternalPlayerApp, bundle: Bundle = .main) -> Bool {
        #if os(iOS)
        // iOS 27 deprecates canOpenURL in favor of attempting open(_:) and handling false results.
        // External player handoff is available on iOS whenever a valid scheme target can be built.
        _ = bundle
        return probeURL(for: player).scheme == player.scheme
        #else
        _ = bundle
        return false
        #endif
    }

    @MainActor static func availablePlayers(bundle: Bundle = .main) -> [ExternalPlayerApp] {
        ExternalPlayerApp.allCases.filter { isAvailable($0, bundle: bundle) }
    }

    @MainActor static func open(_ player: ExternalPlayerApp, streamURL: URL, title: String? = nil,
                                subtitleURL: URL? = nil, startSeconds: Int? = nil) async throws -> Bool {
        let target = try handoffURL(for: player, streamURL: streamURL, title: title, subtitleURL: subtitleURL, startSeconds: startSeconds)
        #if os(iOS)
        return await UIApplication.shared.open(target)
        #else
        _ = target
        return false
        #endif
    }
}

// MARK: - Plex Adapter

struct PlexConnection: Codable, Equatable, Identifiable, Sendable {
    var id: String { server.absoluteString }
    var name: String
    let server: URL
    let token: String
    var machineIdentifier: String?
}

struct PlexServerIdentity: Equatable, Sendable {
    let friendlyName: String
    let machineIdentifier: String?
    let version: String?
}

struct PlexLibrarySection: Identifiable, Hashable, Sendable {
    let key: String
    let title: String
    let type: String
    var id: String { key }
}

struct PlexMediaItem: Identifiable, Hashable, Sendable {
    let ratingKey: String
    let title: String
    let type: String
    let summary: String?
    let year: Int?
    let durationMilliseconds: Int?
    let thumbPath: String?
    let partKey: String?
    let container: String?
    let parentTitle: String?
    let grandparentTitle: String?
    let index: Int?
    let parentIndex: Int?

    var id: String { ratingKey }
    var isContainer: Bool { ["show", "season", "artist", "album"].contains(type.lowercased()) }
    var displayTitle: String {
        if type == "episode", let show = grandparentTitle, !show.isEmpty {
            return "\(show) · \(title)"
        }
        return title
    }
    var subtitle: String {
        if type == "episode" {
            let code = [parentIndex.map { "S\($0)" }, index.map { "E\($0)" }].compactMap { $0 }.joined(separator: " ")
            return [code.isEmpty ? nil : code, durationText].compactMap { $0 }.joined(separator: " · ")
        }
        return [year.map(String.init), isContainer ? type.capitalized : durationText].compactMap { $0 }.joined(separator: " · ")
    }
    var durationText: String? {
        guard let ms = durationMilliseconds, ms > 0 else { return nil }
        let minutes = ms / 60_000
        if minutes < 60 { return "\(max(1, minutes))m" }
        return minutes % 60 == 0 ? "\(minutes / 60)h" : "\(minutes / 60)h \(minutes % 60)m"
    }
}

struct PlexClient: Sendable {
    let server: URL
    let token: String
    let clientIdentifier: String
    let session: URLSession

    init(server: URL, token: String, clientIdentifier: String, session: URLSession = JellyfinAPI.transport) {
        self.server = server
        self.token = token
        self.clientIdentifier = clientIdentifier
        self.session = session
    }

    init(connection: PlexConnection, clientIdentifier: String, session: URLSession = JellyfinAPI.transport) {
        self.init(server: connection.server, token: connection.token, clientIdentifier: clientIdentifier, session: session)
    }

    func request(path: String, query: [String: String] = [:]) throws -> URLRequest {
        let target = try DirectStreamValidator.resolveChildURL(path.hasPrefix("/") ? path : "/" + path, base: server)
        guard var parts = URLComponents(url: target, resolvingAgainstBaseURL: false) else {
            throw MediaConnectionError.invalidURL
        }
        if !query.isEmpty {
            parts.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        guard let url = parts.url else { throw MediaConnectionError.invalidURL }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = 18
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue(token, forHTTPHeaderField: "X-Plex-Token")
        req.setValue(clientIdentifier, forHTTPHeaderField: "X-Plex-Client-Identifier")
        req.setValue("Reel", forHTTPHeaderField: "X-Plex-Product")
        return req
    }

    private func send(_ request: URLRequest) async throws -> Data {
        do {
            let (data, response) = try await session.data(for: request, delegate: SameOriginRedirects(server: server))
            guard let http = response as? HTTPURLResponse else { throw MediaConnectionError.invalidResponse }
            guard (200..<300).contains(http.statusCode) else {
                if http.statusCode == 401 || http.statusCode == 403 { throw MediaConnectionError.unauthorized }
                throw MediaConnectionError.server(http.statusCode)
            }
            return data
        } catch is CancellationError { throw CancellationError() }
        catch let error as URLError where error.code == .cancelled { throw CancellationError() }
        catch let error as MediaConnectionError { throw error }
        catch { throw MediaConnectionError.unavailable }
    }

    func verify() async throws -> PlexServerIdentity {
        let data = try await send(try request(path: "/"))
        return try Self.parseIdentity(data)
    }

    func libraries() async throws -> [PlexLibrarySection] {
        let data = try await send(try request(path: "/library/sections"))
        return try Self.parseLibraries(data)
    }

    func items(sectionKey: String) async throws -> [PlexMediaItem] {
        guard sectionKey.allSatisfy({ $0.isASCII && ($0.isNumber || $0.isLetter || $0 == "-" || $0 == "_") }),
              !sectionKey.isEmpty else { throw MediaConnectionError.invalidURL }
        let data = try await send(try request(path: "/library/sections/\(sectionKey)/all"))
        return try Self.parseItems(data)
    }

    func children(ratingKey: String) async throws -> [PlexMediaItem] {
        guard ratingKey.allSatisfy({ $0.isASCII && ($0.isNumber || $0.isLetter || $0 == "-" || $0 == "_") }),
              !ratingKey.isEmpty else { throw MediaConnectionError.invalidURL }
        let data = try await send(try request(path: "/library/metadata/\(ratingKey)/children"))
        return try Self.parseItems(data)
    }

    func playbackSource(for item: PlexMediaItem) throws -> DirectPlaybackSource {
        guard let partKey = item.partKey, !partKey.isEmpty else {
            throw MediaConnectionError.invalidResponse
        }
        let resolved = try DirectStreamValidator.resolveChildURL(partKey, base: server)
        return DirectPlaybackSource(
            id: "plex-\(server.absoluteString)-\(item.ratingKey)",
            title: item.displayTitle,
            subtitle: item.subtitle.isEmpty ? nil : item.subtitle,
            url: resolved,
            headers: ["X-Plex-Token": token],
            isLive: false,
            sourceKind: .plex
        )
    }

    func artworkRequest(thumbPath: String) -> URLRequest? {
        try? request(path: thumbPath)
    }

    static func parseIdentity(_ data: Data) throws -> PlexServerIdentity {
        struct Envelope: Decodable {
            struct Container: Decodable {
                let friendlyName: String?
                let machineIdentifier: String?
                let version: String?
            }
            let MediaContainer: Container
        }
        guard let decoded = try? JSONDecoder().decode(Envelope.self, from: data) else {
            throw MediaConnectionError.invalidResponse
        }
        let name = decoded.MediaContainer.friendlyName?.trimmingCharacters(in: .whitespacesAndNewlines)
        return PlexServerIdentity(
            friendlyName: (name?.isEmpty == false) ? name! : "Plex Media Server",
            machineIdentifier: decoded.MediaContainer.machineIdentifier,
            version: decoded.MediaContainer.version
        )
    }

    static func parseLibraries(_ data: Data) throws -> [PlexLibrarySection] {
        struct Envelope: Decodable {
            struct Container: Decodable {
                struct Directory: Decodable {
                    let key: String
                    let title: String
                    let type: String
                }
                let Directory: [Directory]?
            }
            let MediaContainer: Container
        }
        guard let decoded = try? JSONDecoder().decode(Envelope.self, from: data) else {
            throw MediaConnectionError.invalidResponse
        }
        return (decoded.MediaContainer.Directory ?? []).map {
            PlexLibrarySection(key: $0.key, title: $0.title, type: $0.type)
        }
    }

    static func parseItems(_ data: Data) throws -> [PlexMediaItem] {
        struct Envelope: Decodable {
            struct Container: Decodable {
                struct Metadata: Decodable {
                    struct Media: Decodable {
                        struct Part: Decodable {
                            let key: String?
                            let container: String?
                        }
                        let container: String?
                        let Part: [Part]?
                    }
                    let ratingKey: String
                    let title: String
                    let type: String?
                    let summary: String?
                    let year: Int?
                    let duration: Int?
                    let thumb: String?
                    let parentTitle: String?
                    let grandparentTitle: String?
                    let index: Int?
                    let parentIndex: Int?
                    let Media: [Media]?
                }
                let Metadata: [Metadata]?
            }
            let MediaContainer: Container
        }
        guard let decoded = try? JSONDecoder().decode(Envelope.self, from: data) else {
            throw MediaConnectionError.invalidResponse
        }
        return (decoded.MediaContainer.Metadata ?? []).map { entry in
            let firstMedia = entry.Media?.first
            let firstPart = firstMedia?.Part?.first
            return PlexMediaItem(
                ratingKey: entry.ratingKey,
                title: entry.title,
                type: entry.type ?? "video",
                summary: entry.summary,
                year: entry.year,
                durationMilliseconds: entry.duration,
                thumbPath: entry.thumb,
                partKey: firstPart?.key,
                container: firstPart?.container ?? firstMedia?.container,
                parentTitle: entry.parentTitle,
                grandparentTitle: entry.grandparentTitle,
                index: entry.index,
                parentIndex: entry.parentIndex
            )
        }
    }
}

// MARK: - Direct WebDAV Adapter

struct WebDAVConnection: Codable, Equatable, Identifiable, Sendable {
    var id: String { server.absoluteString }
    var name: String
    let server: URL
    var username: String
    var password: String
}

struct WebDAVEntry: Identifiable, Hashable, Sendable {
    let url: URL
    let name: String
    let isCollection: Bool
    let contentType: String?
    let contentLength: Int64?

    var id: String { url.absoluteString }

    private static let mediaExtensions: Set<String> = [
        "mp4", "m4v", "mov", "m3u8", "mkv", "ts", "webm", "avi", "mp3", "m4a", "aac", "flac", "wav", "ogg"
    ]

    var isPlayableMedia: Bool {
        if isCollection { return false }
        if let type = contentType?.lowercased(), type.hasPrefix("video/") || type.hasPrefix("audio/") || type.contains("mpegurl") {
            return true
        }
        return Self.mediaExtensions.contains(url.pathExtension.lowercased())
    }

    var formattedSize: String? {
        guard let contentLength, contentLength > 0 else { return nil }
        return ByteCountFormatter.string(fromByteCount: contentLength, countStyle: .file)
    }
}

enum WebDAVParser {
    private static let maxBytes = 8 * 1_024 * 1_024

    static func parse(data: Data, rootServer: URL, requestedDirectory: URL) throws -> [WebDAVEntry] {
        guard data.count <= maxBytes else { throw MediaConnectionError.invalidResponse }
        let delegate = Delegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse() else { throw MediaConnectionError.invalidResponse }

        let requestedPath = requestedDirectory.standardized.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        var entries: [WebDAVEntry] = []
        var seen: Set<String> = []

        for raw in delegate.items {
            guard let resolved = try? DirectStreamValidator.resolveChildURL(raw.href, base: rootServer) else {
                continue
            }
            let entryPath = resolved.standardized.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if entryPath == requestedPath { continue }
            guard seen.insert(resolved.absoluteString).inserted else { continue }
            let fallbackName = resolved.lastPathComponent.removingPercentEncoding ?? resolved.lastPathComponent
            let cleanName = raw.displayName?.trimmingCharacters(in: .whitespacesAndNewlines)
            let finalName = (cleanName?.isEmpty == false) ? cleanName! : (fallbackName.isEmpty ? resolved.absoluteString : fallbackName)
            let isDirectory = raw.isCollection || raw.href.hasSuffix("/")
            entries.append(WebDAVEntry(
                url: resolved,
                name: finalName,
                isCollection: isDirectory,
                contentType: raw.contentType?.trimmingCharacters(in: .whitespacesAndNewlines),
                contentLength: raw.contentLength
            ))
        }

        return entries.sorted { lhs, rhs in
            if lhs.isCollection != rhs.isCollection { return lhs.isCollection }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    private struct RawItem {
        var href = ""
        var displayName: String?
        var contentType: String?
        var contentLength: Int64?
        var isCollection = false
    }

    private final class Delegate: NSObject, XMLParserDelegate {
        var items: [RawItem] = []
        private var current: RawItem?
        private var currentElement = ""
        private var buffer = ""
        private var inResourceType = false

        private func localName(_ name: String) -> String {
            if let colon = name.lastIndex(of: ":") {
                return String(name[name.index(after: colon)...]).lowercased()
            }
            return name.lowercased()
        }

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
            let local = localName(elementName)
            currentElement = local
            buffer = ""
            if local == "response" {
                current = RawItem()
            } else if local == "resourcetype" {
                inResourceType = true
            } else if local == "collection", inResourceType {
                current?.isCollection = true
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if buffer.utf8.count < 8_192 { buffer += string }
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            let local = localName(elementName)
            let trimmed = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
            if local == "resourcetype" {
                inResourceType = false
            } else if local == "href", !trimmed.isEmpty {
                current?.href = trimmed
            } else if local == "displayname", !trimmed.isEmpty {
                current?.displayName = trimmed
            } else if local == "getcontenttype", !trimmed.isEmpty {
                current?.contentType = trimmed
            } else if local == "getcontentlength", let bytes = Int64(trimmed), bytes >= 0 {
                current?.contentLength = bytes
            } else if local == "response", let finished = current {
                if !finished.href.isEmpty { items.append(finished) }
                current = nil
            }
            buffer = ""
            currentElement = ""
        }
    }
}

struct WebDAVClient: Sendable {
    let connection: WebDAVConnection
    let session: URLSession

    init(connection: WebDAVConnection, session: URLSession = JellyfinAPI.transport) {
        self.connection = connection
        self.session = session
    }

    var authHeaders: [String: String] {
        guard !connection.username.isEmpty || !connection.password.isEmpty else { return [:] }
        let pair = "\(connection.username):\(connection.password)"
        let encoded = Data(pair.utf8).base64EncodedString()
        return ["Authorization": "Basic \(encoded)"]
    }

    func list(directory: URL? = nil) async throws -> [WebDAVEntry] {
        let target: URL
        if let directory {
            target = try DirectStreamValidator.resolveChildURL(directory.absoluteString, base: connection.server)
        } else {
            target = connection.server
        }
        var request = URLRequest(url: target)
        request.httpMethod = "PROPFIND"
        request.timeoutInterval = 18
        request.setValue("1", forHTTPHeaderField: "Depth")
        request.setValue("application/xml; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data("""
        <?xml version="1.0" encoding="utf-8"?>
        <D:propfind xmlns:D="DAV:">
          <D:prop>
            <D:displayname/>
            <D:resourcetype/>
            <D:getcontenttype/>
            <D:getcontentlength/>
          </D:prop>
        </D:propfind>
        """.utf8)
        for (field, value) in authHeaders { request.setValue(value, forHTTPHeaderField: field) }

        do {
            let (data, response) = try await session.data(for: request, delegate: SameOriginRedirects(server: connection.server))
            guard let http = response as? HTTPURLResponse else { throw MediaConnectionError.invalidResponse }
            guard (200..<300).contains(http.statusCode) else {
                if http.statusCode == 401 || http.statusCode == 403 { throw MediaConnectionError.unauthorized }
                throw MediaConnectionError.server(http.statusCode)
            }
            return try WebDAVParser.parse(data: data, rootServer: connection.server, requestedDirectory: target)
        } catch is CancellationError { throw CancellationError() }
        catch let error as URLError where error.code == .cancelled { throw CancellationError() }
        catch let error as MediaConnectionError { throw error }
        catch { throw MediaConnectionError.unavailable }
    }

    func playbackSource(for entry: WebDAVEntry) throws -> DirectPlaybackSource {
        let safeURL = try DirectStreamValidator.resolveChildURL(entry.url.absoluteString, base: connection.server)
        return DirectPlaybackSource(
            id: "webdav-\(safeURL.absoluteString)",
            title: entry.name,
            subtitle: [connection.name, entry.formattedSize].compactMap { $0 }.joined(separator: " · "),
            url: safeURL,
            headers: authHeaders,
            isLive: false,
            sourceKind: .webdav
        )
    }
}

// MARK: - M3U + XMLTV Direct IPTV

struct IPTVPlaylist: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    var name: String
    var m3uURL: URL?
    var xmltvURL: URL?
    var inlineM3U: String?

    init(id: UUID = UUID(), name: String, m3uURL: URL? = nil, xmltvURL: URL? = nil, inlineM3U: String? = nil) {
        self.id = id
        self.name = name
        self.m3uURL = m3uURL
        self.xmltvURL = xmltvURL
        self.inlineM3U = inlineM3U
    }
}

struct IPTVChannel: Identifiable, Hashable, Sendable {
    let id: String
    let playlistID: UUID
    let name: String
    let streamURL: URL
    let tvgID: String?
    let tvgName: String?
    let logoURL: URL?
    let groupTitle: String?
    let channelNumber: String?
    let userAgent: String?
}

struct IPTVProgram: Identifiable, Hashable, Sendable {
    let id: String
    let channelID: String
    let title: String
    let subtitle: String?
    let overview: String?
    let category: String?
    let start: Date
    let end: Date

    func isAiring(at now: Date = .now) -> Bool {
        start <= now && now < end
    }

    func progress(at now: Date = .now) -> Double {
        let total = end.timeIntervalSince(start)
        guard total > 0 else { return 0 }
        return min(1, max(0, now.timeIntervalSince(start) / total))
    }
}

struct XMLTVGuide: Equatable, Sendable {
    let channelDisplayNames: [String: [String]]
    let programsByChannel: [String: [IPTVProgram]]

    static let empty = XMLTVGuide(channelDisplayNames: [:], programsByChannel: [:])
}

enum M3UParser {
    private static let maxBytes = 16 * 1_024 * 1_024
    private static let maxChannels = 20_000

    static func parse(_ raw: String, playlistID: UUID = UUID()) throws -> [IPTVChannel] {
        guard raw.utf8.count <= maxBytes else { throw MediaConnectionError.invalidPlaylist }
        var channels: [IPTVChannel] = []
        var seenIDs: Set<String> = []
        var pendingName: String?
        var pendingAttributes: [String: String] = [:]
        var pendingGroup: String?
        var pendingUserAgent: String?

        for rawLine in raw.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }

            if line.hasPrefix("#EXTINF:") {
                pendingAttributes = [:]
                pendingGroup = nil
                pendingUserAgent = nil
                let payload = String(line.dropFirst("#EXTINF:".count))
                let (header, title) = splitExtInfHeaderAndTitle(payload)
                pendingAttributes = parseAttributes(header)
                let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
                let fallback = pendingAttributes["tvg-name"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                pendingName = !trimmedTitle.isEmpty ? trimmedTitle : fallback
            } else if line.hasPrefix("#EXTGRP:") {
                let value = String(line.dropFirst("#EXTGRP:".count)).trimmingCharacters(in: .whitespacesAndNewlines)
                if !value.isEmpty { pendingGroup = value }
            } else if line.hasPrefix("#EXTVLCOPT:http-user-agent=") {
                let value = String(line.dropFirst("#EXTVLCOPT:http-user-agent=".count)).trimmingCharacters(in: .whitespacesAndNewlines)
                if !value.isEmpty && !value.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) {
                    pendingUserAgent = value
                }
            } else if line.hasPrefix("#") {
                continue
            } else {
                defer {
                    pendingName = nil
                    pendingAttributes = [:]
                    pendingGroup = nil
                    pendingUserAgent = nil
                }
                guard channels.count < maxChannels,
                      let streamURL = try? DirectStreamValidator.validateStreamURL(line) else {
                    continue
                }
                let rawTitle = pendingName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let name = rawTitle.isEmpty ? (streamURL.lastPathComponent.isEmpty ? (streamURL.host ?? "Channel") : streamURL.lastPathComponent) : rawTitle
                let tvgID = nonEmpty(pendingAttributes["tvg-id"])
                let tvgName = nonEmpty(pendingAttributes["tvg-name"])
                let group = nonEmpty(pendingAttributes["group-title"]) ?? pendingGroup
                let number = nonEmpty(pendingAttributes["tvg-chno"])
                let logoURL = nonEmpty(pendingAttributes["tvg-logo"]).flatMap { try? DirectStreamValidator.validateStreamURL($0) }

                let baseID = "\(playlistID.uuidString)|\(tvgID ?? name)|\(streamURL.absoluteString)"
                let uniqueID = seenIDs.contains(baseID) ? "\(baseID)|\(channels.count)" : baseID
                seenIDs.insert(uniqueID)

                channels.append(IPTVChannel(
                    id: uniqueID,
                    playlistID: playlistID,
                    name: name,
                    streamURL: streamURL,
                    tvgID: tvgID,
                    tvgName: tvgName,
                    logoURL: logoURL,
                    groupTitle: group,
                    channelNumber: number,
                    userAgent: pendingUserAgent
                ))
            }
        }
        return channels
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }

    private static func splitExtInfHeaderAndTitle(_ payload: String) -> (String, String) {
        var inQuotes = false
        for index in payload.indices {
            let char = payload[index]
            if char == "\"" {
                inQuotes.toggle()
            } else if char == ",", !inQuotes {
                let header = String(payload[..<index])
                let title = String(payload[payload.index(after: index)...])
                return (header, title)
            }
        }
        return (payload, "")
    }

    private static func parseAttributes(_ header: String) -> [String: String] {
        var attributes: [String: String] = [:]
        var index = header.startIndex
        let end = header.endIndex

        while index < end {
            while index < end && (header[index].isWhitespace || header[index] == ",") {
                index = header.index(after: index)
            }
            let keyStart = index
            while index < end && header[index] != "=" && !header[index].isWhitespace {
                index = header.index(after: index)
            }
            guard index < end, header[index] == "=" else {
                while index < end && !header[index].isWhitespace {
                    index = header.index(after: index)
                }
                continue
            }
            let key = String(header[keyStart..<index]).lowercased()
            index = header.index(after: index) // skip '='
            guard index < end else { break }

            let value: String
            if header[index] == "\"" {
                index = header.index(after: index)
                let valueStart = index
                while index < end && header[index] != "\"" {
                    index = header.index(after: index)
                }
                value = String(header[valueStart..<index])
                if index < end { index = header.index(after: index) }
            } else {
                let valueStart = index
                while index < end && !header[index].isWhitespace {
                    index = header.index(after: index)
                }
                value = String(header[valueStart..<index])
            }
            if !key.isEmpty { attributes[key] = value }
        }
        return attributes
    }
}

enum XMLTVParser {
    private static let maxBytes = 32 * 1_024 * 1_024
    private static let maxPrograms = 100_000

    static func parse(_ data: Data) throws -> XMLTVGuide {
        guard data.count <= maxBytes else { throw MediaConnectionError.invalidResponse }
        let delegate = Delegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse() else { throw MediaConnectionError.invalidResponse }

        var grouped: [String: [IPTVProgram]] = [:]
        for program in delegate.programs {
            grouped[program.channelID.lowercased(), default: []].append(program)
        }
        for key in grouped.keys {
            grouped[key]?.sort { $0.start < $1.start }
        }
        return XMLTVGuide(channelDisplayNames: delegate.channelNames, programsByChannel: grouped)
    }

    static func parseTimestamp(_ raw: String?) -> Date? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 12, trimmed.count <= 32 else { return nil }
        let parts = trimmed.split(whereSeparator: \.isWhitespace)
        guard let datePart = parts.first else { return nil }
        let digits = Array(datePart)
        guard digits.count >= 12, digits.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }

        func slice(_ start: Int, _ length: Int) -> Int? {
            guard start + length <= digits.count else { return nil }
            return Int(String(digits[start..<(start + length)]))
        }
        guard let year = slice(0, 4), (1970...2200).contains(year),
              let month = slice(4, 2), (1...12).contains(month),
              let day = slice(6, 2), (1...31).contains(day),
              let hour = slice(8, 2), (0...23).contains(hour),
              let minute = slice(10, 2), (0...59).contains(minute) else { return nil }
        let second = digits.count >= 14 ? (slice(12, 2) ?? 0) : 0
        guard (0...59).contains(second) else { return nil }

        var offsetSeconds = 0
        if parts.count >= 2 {
            let zone = String(parts[1])
            if zone.uppercased() != "UTC" && zone.uppercased() != "Z" {
                let zoneChars = Array(zone)
                guard zoneChars.count == 5, zoneChars[0] == "+" || zoneChars[0] == "-",
                      let zh = Int(String(zoneChars[1...2])), (0...14).contains(zh),
                      let zm = Int(String(zoneChars[3...4])), (0...59).contains(zm) else { return nil }
                let sign = zoneChars[0] == "-" ? -1 : 1
                offsetSeconds = sign * (zh * 3600 + zm * 60)
            }
        }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: offsetSeconds) ?? TimeZone(secondsFromGMT: 0)!
        let components = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second)
        return calendar.date(from: components)
    }

    private final class Delegate: NSObject, XMLParserDelegate {
        var channelNames: [String: [String]] = [:]
        var programs: [IPTVProgram] = []

        private var activeChannelID: String?
        private var currentProgramChannel: String?
        private var currentStart: Date?
        private var currentEnd: Date?
        private var currentTitle: String?
        private var currentSubtitle: String?
        private var currentOverview: String?
        private var currentCategory: String?
        private var currentTag = ""
        private var buffer = ""

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
            let tag = elementName.lowercased()
            currentTag = tag
            buffer = ""
            if tag == "channel" {
                activeChannelID = attributeDict["id"]?.trimmingCharacters(in: .whitespacesAndNewlines)
            } else if tag == "programme", programs.count < maxPrograms {
                currentProgramChannel = attributeDict["channel"]?.trimmingCharacters(in: .whitespacesAndNewlines)
                currentStart = XMLTVParser.parseTimestamp(attributeDict["start"])
                currentEnd = XMLTVParser.parseTimestamp(attributeDict["stop"])
                currentTitle = nil
                currentSubtitle = nil
                currentOverview = nil
                currentCategory = nil
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if buffer.utf8.count < 8_192 { buffer += string }
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            let tag = elementName.lowercased()
            let trimmed = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
            if tag == "display-name", let id = activeChannelID, !id.isEmpty, !trimmed.isEmpty {
                channelNames[id.lowercased(), default: []].append(trimmed)
            } else if tag == "channel" {
                activeChannelID = nil
            } else if currentProgramChannel != nil {
                switch tag {
                case "title":
                    if currentTitle == nil && !trimmed.isEmpty { currentTitle = trimmed }
                case "sub-title":
                    if currentSubtitle == nil && !trimmed.isEmpty { currentSubtitle = trimmed }
                case "desc":
                    if currentOverview == nil && !trimmed.isEmpty { currentOverview = trimmed }
                case "category":
                    if currentCategory == nil && !trimmed.isEmpty { currentCategory = trimmed }
                case "programme":
                    if let channel = currentProgramChannel, !channel.isEmpty,
                       let start = currentStart, let end = currentEnd, end > start,
                       let title = currentTitle, !title.isEmpty {
                        let id = "\(channel)|\(Int(start.timeIntervalSince1970))|\(title)"
                        programs.append(IPTVProgram(
                            id: id,
                            channelID: channel,
                            title: title,
                            subtitle: currentSubtitle,
                            overview: currentOverview,
                            category: currentCategory,
                            start: start,
                            end: end
                        ))
                    }
                    currentProgramChannel = nil
                    currentStart = nil
                    currentEnd = nil
                default:
                    break
                }
            }
            buffer = ""
            currentTag = ""
        }
    }
}

enum IPTVGuideMatcher {
    static func matchedGuideChannelKey(for channel: IPTVChannel, in guide: XMLTVGuide) -> String? {
        if let tvgID = channel.tvgID?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           !tvgID.isEmpty, guide.programsByChannel[tvgID] != nil {
            return tvgID
        }
        let candidates = [channel.tvgName, channel.name]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }
        for candidate in candidates {
            if guide.programsByChannel[candidate] != nil { return candidate }
        }
        for (guideKey, names) in guide.channelDisplayNames {
            let loweredNames = names.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            if candidates.contains(where: { loweredNames.contains($0) }) {
                return guideKey
            }
        }
        return nil
    }

    static func currentProgram(for channel: IPTVChannel, in guide: XMLTVGuide, at now: Date = .now) -> IPTVProgram? {
        guard let key = matchedGuideChannelKey(for: channel, in: guide),
              let list = guide.programsByChannel[key] else { return nil }
        return list.first { $0.isAiring(at: now) }
    }

    static func programs(for date: Date, channels: [IPTVChannel], in guide: XMLTVGuide, calendar: Calendar = .current) -> [(channel: IPTVChannel, program: IPTVProgram)] {
        let dayStart = calendar.startOfDay(for: date)
        let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart.addingTimeInterval(86_400)
        var results: [(channel: IPTVChannel, program: IPTVProgram)] = []
        for channel in channels {
            guard let key = matchedGuideChannelKey(for: channel, in: guide),
                  let list = guide.programsByChannel[key] else { continue }
            for program in list where program.end > dayStart && program.start < dayEnd {
                results.append((channel, program))
            }
        }
        return results.sorted { $0.program.start < $1.program.start }
    }
}

@MainActor @Observable final class IPTVStore {
    static let shared = IPTVStore()

    private(set) var playlists: [IPTVPlaylist] = []
    private(set) var channels: [IPTVChannel] = []
    private(set) var guide: XMLTVGuide = .empty
    private(set) var loading = false
    private(set) var error: String?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let storageKey = "directIPTVPlaylists"
    @ObservationIgnored private let session: URLSession
    @ObservationIgnored private var generation = UUID()

    init(defaults: UserDefaults = .standard, session: URLSession = JellyfinAPI.transport) {
        self.defaults = defaults
        self.session = session
        loadSavedPlaylists()
    }

    var groups: [String] {
        var seen: Set<String> = []
        var result: [String] = []
        for channel in channels {
            if let group = channel.groupTitle, !group.isEmpty, seen.insert(group).inserted {
                result.append(group)
            }
        }
        return result
    }

    private func loadSavedPlaylists() {
        guard let data = defaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([IPTVPlaylist].self, from: data) else {
            playlists = []
            return
        }
        playlists = decoded
    }

    private func persistPlaylists() {
        if let data = try? JSONEncoder().encode(playlists) {
            defaults.set(data, forKey: storageKey)
        }
    }

    func addPlaylist(name: String, m3uURLRaw: String, xmltvURLRaw: String = "", inlineM3U: String = "") async throws {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedM3U = m3uURLRaw.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedXMLTV = xmltvURLRaw.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedInline = inlineM3U.trimmingCharacters(in: .whitespacesAndNewlines)

        let m3uURL: URL? = trimmedM3U.isEmpty ? nil : try DirectStreamValidator.validateStreamURL(trimmedM3U)
        let xmltvURL: URL? = trimmedXMLTV.isEmpty ? nil : try DirectStreamValidator.validateStreamURL(trimmedXMLTV)
        guard m3uURL != nil || !trimmedInline.isEmpty else {
            throw MediaConnectionError.invalidURL
        }

        let finalName = trimmedName.isEmpty ? (m3uURL?.host ?? "IPTV Playlist") : trimmedName
        let playlist = IPTVPlaylist(
            name: finalName,
            m3uURL: m3uURL,
            xmltvURL: xmltvURL,
            inlineM3U: trimmedInline.isEmpty ? nil : trimmedInline
        )

        // Validate immediately so broken playlists give actionable feedback before saving.
        let parsedChannels = try await fetchChannels(for: playlist)
        guard !parsedChannels.isEmpty else { throw MediaConnectionError.invalidPlaylist }

        playlists.append(playlist)
        persistPlaylists()
        await refreshAll()
    }

    func removePlaylist(id: UUID) async {
        playlists.removeAll { $0.id == id }
        persistPlaylists()
        await refreshAll()
    }

    func refreshAll() async {
        let current = UUID()
        generation = current
        guard !playlists.isEmpty else {
            channels = []
            guide = .empty
            error = nil
            loading = false
            return
        }
        loading = true
        error = nil
        defer { if generation == current { loading = false } }

        var allChannels: [IPTVChannel] = []
        var mergedNames: [String: [String]] = [:]
        var mergedPrograms: [String: [IPTVProgram]] = [:]
        var firstError: String?

        for playlist in playlists {
            do {
                let parsed = try await fetchChannels(for: playlist)
                try Task.checkCancellation()
                guard generation == current else { return }
                allChannels.append(contentsOf: parsed)
            } catch is CancellationError {
                return
            } catch {
                if firstError == nil { firstError = error.localizedDescription }
            }

            if let xmltvURL = playlist.xmltvURL {
                do {
                    let parsedGuide = try await fetchGuide(from: xmltvURL)
                    try Task.checkCancellation()
                    guard generation == current else { return }
                    for (key, names) in parsedGuide.channelDisplayNames {
                        mergedNames[key, default: []].append(contentsOf: names)
                    }
                    for (key, list) in parsedGuide.programsByChannel {
                        mergedPrograms[key, default: []].append(contentsOf: list)
                    }
                } catch is CancellationError {
                    return
                } catch {
                    if firstError == nil { firstError = error.localizedDescription }
                }
            }
        }

        guard generation == current else { return }
        for key in mergedPrograms.keys {
            mergedPrograms[key]?.sort { $0.start < $1.start }
        }
        channels = allChannels
        guide = XMLTVGuide(channelDisplayNames: mergedNames, programsByChannel: mergedPrograms)
        error = firstError
    }

    func playbackSource(for channel: IPTVChannel) -> DirectPlaybackSource {
        var headers: [String: String] = [:]
        if let agent = channel.userAgent, !agent.isEmpty {
            headers["User-Agent"] = agent
        }
        let currentTitle = IPTVGuideMatcher.currentProgram(for: channel, in: guide)?.title
        return DirectPlaybackSource(
            id: "iptv-\(channel.id)",
            title: channel.name,
            subtitle: currentTitle ?? channel.groupTitle,
            url: channel.streamURL,
            headers: headers,
            isLive: true,
            sourceKind: .iptv
        )
    }

    private func fetchChannels(for playlist: IPTVPlaylist) async throws -> [IPTVChannel] {
        if let inline = playlist.inlineM3U, !inline.isEmpty {
            return try M3UParser.parse(inline, playlistID: playlist.id)
        }
        guard let url = playlist.m3uURL else { throw MediaConnectionError.invalidURL }
        let data = try await fetchData(from: url)
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            throw MediaConnectionError.invalidPlaylist
        }
        return try M3UParser.parse(text, playlistID: playlist.id)
    }

    private func fetchGuide(from url: URL) async throws -> XMLTVGuide {
        let data = try await fetchData(from: url)
        return try XMLTVParser.parse(data)
    }

    private func fetchData(from url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 20
        do {
            let (data, response) = try await session.data(for: request, delegate: SameOriginRedirects(server: url))
            guard let http = response as? HTTPURLResponse else { throw MediaConnectionError.invalidResponse }
            guard (200..<300).contains(http.statusCode) else {
                if http.statusCode == 401 || http.statusCode == 403 { throw MediaConnectionError.unauthorized }
                throw MediaConnectionError.server(http.statusCode)
            }
            return data
        } catch is CancellationError { throw CancellationError() }
        catch let error as URLError where error.code == .cancelled { throw CancellationError() }
        catch let error as MediaConnectionError { throw error }
        catch { throw MediaConnectionError.unavailable }
    }
}

// MARK: - Trakt.tv Scrobbling & Watchlist

struct TraktAccount: Codable, Equatable, Sendable {
    let clientID: String
    let accessToken: String
    var refreshToken: String?
    var username: String?
    var expiresAt: Date?
}

struct TraktDeviceCode: Decodable, Equatable, Sendable {
    let device_code: String
    let user_code: String
    let verification_url: String
    let expires_in: Int
    let interval: Int
}

struct TraktTokenResponse: Decodable, Equatable, Sendable {
    let access_token: String
    let refresh_token: String?
    let expires_in: Int?
}

struct TraktWatchlistItem: Identifiable, Hashable, Sendable {
    let id: String
    let kind: String
    let title: String
    let year: Int?
    let traktID: Int?
    let imdbID: String?
    let tmdbID: Int?
    let listedAt: String?

    var subtitle: String {
        [kind == "show" ? "Series" : "Movie", year.map(String.init)].compactMap { $0 }.joined(separator: " · ")
    }
}

struct TraktScrobbleMedia: Equatable, Sendable {
    enum Kind: String, Sendable {
        case movie
        case episode
    }
    let kind: Kind
    let title: String
    let year: Int?
    let seriesTitle: String?
    let season: Int?
    let episode: Int?

    init(from item: MediaItem) {
        if item.Type == "Episode" {
            self.kind = .episode
            self.title = item.Name
            self.year = item.ProductionYear
            self.seriesTitle = item.SeriesName ?? item.title
            self.season = item.ParentIndexNumber
            self.episode = item.IndexNumber
        } else {
            self.kind = .movie
            self.title = item.Name
            self.year = item.ProductionYear
            self.seriesTitle = nil
            self.season = nil
            self.episode = nil
        }
    }

    init(kind: Kind, title: String, year: Int? = nil, seriesTitle: String? = nil, season: Int? = nil, episode: Int? = nil) {
        self.kind = kind
        self.title = title
        self.year = year
        self.seriesTitle = seriesTitle
        self.season = season
        self.episode = episode
    }

    func payload(progress: Double) -> [String: any Sendable] {
        let clamped = min(100, max(0, progress.isFinite ? progress : 0))
        switch kind {
        case .movie:
            var movie: [String: any Sendable] = ["title": title]
            if let year { movie["year"] = year }
            return ["movie": movie, "progress": clamped]
        case .episode:
            var show: [String: any Sendable] = ["title": seriesTitle ?? title]
            if let year { show["year"] = year }
            var episodeObj: [String: any Sendable] = ["title": title]
            if let season { episodeObj["season"] = season }
            if let episode { episodeObj["number"] = episode }
            return ["show": show, "episode": episodeObj, "progress": clamped]
        }
    }
}

enum TraktScrobbleAction: String, Sendable {
    case start
    case pause
    case stop
}

enum TraktSecureStore {
    private static let defaultService = ReelIdentity.service("trakt")
    private static let accountKey = "traktAccount"
    private static let cache = Mutex<[String: TraktAccount?]>([:])

    private static func query(service: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: accountKey
        ]
    }

    static func read(service: String = defaultService) throws -> TraktAccount? {
        try cache.withLock { cached in
            if let entry = cached[service] { return entry }
            var q = query(service: service)
            q[kSecReturnData as String] = true
            q[kSecMatchLimit as String] = kSecMatchLimitOne
            var result: CFTypeRef?
            let status = SecItemCopyMatching(q as CFDictionary, &result)
            if status == errSecItemNotFound {
                cached[service] = .some(nil)
                return nil
            }
            guard status == errSecSuccess, let data = result as? Data,
                  let decoded = try? JSONDecoder().decode(TraktAccount.self, from: data) else {
                throw MediaConnectionError.storage
            }
            cached[service] = decoded
            return decoded
        }
    }

    static func save(_ account: TraktAccount, service: String = defaultService) throws {
        let data = try JSONEncoder().encode(account)
        let q = query(service: service)
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        try cache.withLock { cached in
            let update = SecItemUpdate(q as CFDictionary, attributes as CFDictionary)
            if update == errSecItemNotFound {
                let insertion = q.merging(attributes) { _, new in new }
                guard SecItemAdd(insertion as CFDictionary, nil) == errSecSuccess else {
                    throw MediaConnectionError.storage
                }
            } else if update != errSecSuccess {
                throw MediaConnectionError.storage
            }
            cached[service] = account
        }
    }

    static func remove(service: String = defaultService) throws {
        let q = query(service: service)
        try cache.withLock { cached in
            let status = SecItemDelete(q as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else {
                throw MediaConnectionError.storage
            }
            cached[service] = .some(nil)
        }
    }
}

struct TraktClient: Sendable {
    static let defaultBaseURL = URL(string: "https://api.trakt.tv")!

    let baseURL: URL
    let clientID: String
    let accessToken: String?
    let session: URLSession

    init(clientID: String, accessToken: String? = nil, baseURL: URL = defaultBaseURL, session: URLSession = JellyfinAPI.transport) {
        self.clientID = clientID
        self.accessToken = accessToken
        self.baseURL = baseURL
        self.session = session
    }

    var isPreviewProtected: Bool {
        JellyfinAPI.previewProtected(server: baseURL)
    }

    func assertWriteAllowed(privateViewing: Bool, previewProtected: Bool) throws {
        if privateViewing { throw MediaConnectionError.privateViewingBlocked }
        if previewProtected || isPreviewProtected { throw MediaConnectionError.previewProtected }
    }

    func request(path: String, method: String = "GET", body: Data? = nil, authenticated: Bool = true) throws -> URLRequest {
        let url = try DirectStreamValidator.resolveChildURL(path.hasPrefix("/") ? path : "/" + path, base: baseURL)
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 18
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("2", forHTTPHeaderField: "trakt-api-version")
        req.setValue(clientID, forHTTPHeaderField: "trakt-api-key")
        if authenticated, let accessToken, !accessToken.isEmpty {
            req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return req
    }

    private func send(_ request: URLRequest) async throws -> Data {
        do {
            let (data, response) = try await session.data(for: request, delegate: SameOriginRedirects(server: baseURL))
            guard let http = response as? HTTPURLResponse else { throw MediaConnectionError.invalidResponse }
            guard (200..<300).contains(http.statusCode) else {
                if http.statusCode == 401 || http.statusCode == 403 { throw MediaConnectionError.unauthorized }
                throw MediaConnectionError.server(http.statusCode)
            }
            return data
        } catch is CancellationError { throw CancellationError() }
        catch let error as URLError where error.code == .cancelled { throw CancellationError() }
        catch let error as MediaConnectionError { throw error }
        catch { throw MediaConnectionError.unavailable }
    }

    func requestDeviceCode() async throws -> TraktDeviceCode {
        let body = try JSONSerialization.data(withJSONObject: ["client_id": clientID])
        let data = try await send(try request(path: "/oauth/device/code", method: "POST", body: body, authenticated: false))
        guard let decoded = try? JSONDecoder().decode(TraktDeviceCode.self, from: data),
              !decoded.device_code.isEmpty, !decoded.user_code.isEmpty else {
            throw MediaConnectionError.invalidResponse
        }
        return decoded
    }

    func pollDeviceToken(deviceCode: String, clientSecret: String) async throws -> TraktTokenResponse? {
        let body = try JSONSerialization.data(withJSONObject: [
            "code": deviceCode,
            "client_id": clientID,
            "client_secret": clientSecret
        ])
        let req = try request(path: "/oauth/device/token", method: "POST", body: body, authenticated: false)
        do {
            let (data, response) = try await session.data(for: req, delegate: SameOriginRedirects(server: baseURL))
            guard let http = response as? HTTPURLResponse else { throw MediaConnectionError.invalidResponse }
            if http.statusCode == 400 || http.statusCode == 429 { return nil } // Pending approval or slow down.
            guard (200..<300).contains(http.statusCode) else {
                if http.statusCode == 401 || http.statusCode == 403 || http.statusCode == 418 {
                    throw MediaConnectionError.unauthorized
                }
                throw MediaConnectionError.server(http.statusCode)
            }
            guard let decoded = try? JSONDecoder().decode(TraktTokenResponse.self, from: data),
                  !decoded.access_token.isEmpty else {
                throw MediaConnectionError.invalidResponse
            }
            return decoded
        } catch is CancellationError { throw CancellationError() }
        catch let error as URLError where error.code == .cancelled { throw CancellationError() }
        catch let error as MediaConnectionError { throw error }
        catch { throw MediaConnectionError.unavailable }
    }

    func fetchUsername() async throws -> String {
        struct SettingsEnvelope: Decodable {
            struct User: Decodable { let username: String }
            let user: User
        }
        let data = try await send(try request(path: "/users/settings"))
        guard let decoded = try? JSONDecoder().decode(SettingsEnvelope.self, from: data),
              !decoded.user.username.isEmpty else {
            throw MediaConnectionError.invalidResponse
        }
        return decoded.user.username
    }

    func fetchWatchlist() async throws -> [TraktWatchlistItem] {
        async let moviesData = send(try request(path: "/sync/watchlist/movies"))
        async let showsData = send(try request(path: "/sync/watchlist/shows"))
        let movies = try Self.parseWatchlist(try await moviesData, fallbackKind: "movie")
        let shows = try Self.parseWatchlist(try await showsData, fallbackKind: "show")
        return movies + shows
    }

    static func parseWatchlist(_ data: Data, fallbackKind: String) throws -> [TraktWatchlistItem] {
        struct Entry: Decodable {
            struct IDs: Decodable {
                let trakt: Int?
                let imdb: String?
                let tmdb: Int?
            }
            struct TitleInfo: Decodable {
                let title: String
                let year: Int?
                let ids: IDs?
            }
            let type: String?
            let listed_at: String?
            let movie: TitleInfo?
            let show: TitleInfo?
        }
        guard let entries = try? JSONDecoder().decode([Entry].self, from: data) else {
            throw MediaConnectionError.invalidResponse
        }
        return entries.compactMap { entry in
            let info = entry.movie ?? entry.show
            guard let info else { return nil }
            let kind = entry.type ?? (entry.show != nil ? "show" : fallbackKind)
            let unique = "\(kind)-\(info.ids?.trakt.map(String.init) ?? info.title)-\(info.year.map(String.init) ?? "")"
            return TraktWatchlistItem(
                id: unique,
                kind: kind,
                title: info.title,
                year: info.year,
                traktID: info.ids?.trakt,
                imdbID: info.ids?.imdb,
                tmdbID: info.ids?.tmdb,
                listedAt: entry.listed_at
            )
        }
    }

    func scrobble(action: TraktScrobbleAction, media: TraktScrobbleMedia, progress: Double,
                  privateViewing: Bool, previewProtected: Bool) async throws {
        try assertWriteAllowed(privateViewing: privateViewing, previewProtected: previewProtected)
        let body = try JSONSerialization.data(withJSONObject: media.payload(progress: progress))
        _ = try await send(try request(path: "/scrobble/\(action.rawValue)", method: "POST", body: body))
    }

    func removeFromWatchlist(_ item: TraktWatchlistItem, privateViewing: Bool, previewProtected: Bool) async throws {
        try assertWriteAllowed(privateViewing: privateViewing, previewProtected: previewProtected)
        var ids: [String: any Sendable] = [:]
        if let trakt = item.traktID { ids["trakt"] = trakt }
        if let imdb = item.imdbID { ids["imdb"] = imdb }
        if let tmdb = item.tmdbID { ids["tmdb"] = tmdb }
        var entry: [String: any Sendable] = ["title": item.title]
        if let year = item.year { entry["year"] = year }
        if !ids.isEmpty { entry["ids"] = ids }
        let key = item.kind == "show" ? "shows" : "movies"
        let body = try JSONSerialization.data(withJSONObject: [key: [entry]])
        _ = try await send(try request(path: "/sync/watchlist/remove", method: "POST", body: body))
    }
}

@MainActor @Observable final class TraktStore {
    static let shared = TraktStore()

    private(set) var account: TraktAccount?
    private(set) var watchlist: [TraktWatchlistItem] = []
    private(set) var deviceCode: TraktDeviceCode?
    private(set) var authorizing = false
    private(set) var loadingWatchlist = false
    private(set) var error: String?

    var scrobblingEnabled: Bool {
        didSet { defaults.set(scrobblingEnabled, forKey: enabledKey) }
    }

    var isConnected: Bool { account != nil }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let keychainService: String
    @ObservationIgnored private let baseURL: URL
    @ObservationIgnored private let session: URLSession
    @ObservationIgnored private let enabledKey = "traktScrobblingEnabled"
    @ObservationIgnored private var authTask: Task<Void, Never>?

    init(defaults: UserDefaults = .standard, keychainService: String = ReelIdentity.service("trakt"),
         baseURL: URL = TraktClient.defaultBaseURL, session: URLSession = JellyfinAPI.transport) {
        self.defaults = defaults
        self.keychainService = keychainService
        self.baseURL = baseURL
        self.session = session
        self.scrobblingEnabled = defaults.bool(forKey: enabledKey)
        self.account = (try? TraktSecureStore.read(service: keychainService)) ?? nil
    }

    func connectWithToken(clientID: String, accessToken: String) async throws {
        let trimmedClient = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedToken = accessToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedClient.isEmpty, !trimmedToken.isEmpty else {
            throw MediaConnectionError.unauthorized
        }
        error = nil
        let client = TraktClient(clientID: trimmedClient, accessToken: trimmedToken, baseURL: baseURL, session: session)
        let username = try await client.fetchUsername()
        let saved = TraktAccount(clientID: trimmedClient, accessToken: trimmedToken, username: username)
        try TraktSecureStore.save(saved, service: keychainService)
        account = saved
        await refreshWatchlist()
    }

    func beginDeviceAuthorization(clientID: String, clientSecret: String) {
        cancelDeviceAuthorization()
        let trimmedClient = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedSecret = clientSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedClient.isEmpty, !trimmedSecret.isEmpty else {
            error = "Enter your Trakt client ID and client secret to request a device code."
            return
        }
        authorizing = true
        error = nil
        let service = keychainService
        let base = baseURL
        let transport = session
        authTask = Task { [weak self] in
            guard let self else { return }
            defer { self.authorizing = false; self.deviceCode = nil; self.authTask = nil }
            do {
                let client = TraktClient(clientID: trimmedClient, baseURL: base, session: transport)
                let code = try await client.requestDeviceCode()
                try Task.checkCancellation()
                self.deviceCode = code
                let pollSeconds = max(5, code.interval)
                let deadline = Date.now.addingTimeInterval(TimeInterval(max(60, code.expires_in)))
                while Date.now < deadline {
                    try await Task.sleep(for: .seconds(pollSeconds))
                    try Task.checkCancellation()
                    if let token = try await client.pollDeviceToken(deviceCode: code.device_code, clientSecret: trimmedSecret) {
                        let authed = TraktClient(clientID: trimmedClient, accessToken: token.access_token, baseURL: base, session: transport)
                        let username = try? await authed.fetchUsername()
                        let expiry = token.expires_in.map { Date.now.addingTimeInterval(TimeInterval($0)) }
                        let saved = TraktAccount(clientID: trimmedClient, accessToken: token.access_token,
                                                 refreshToken: token.refresh_token, username: username, expiresAt: expiry)
                        try TraktSecureStore.save(saved, service: service)
                        self.account = saved
                        await self.refreshWatchlist()
                        return
                    }
                }
                self.error = "This Trakt code expired. Request a new code to try again."
            } catch is CancellationError {
                return
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    func cancelDeviceAuthorization() {
        authTask?.cancel()
        authTask = nil
        authorizing = false
        deviceCode = nil
    }

    func refreshWatchlist() async {
        guard let account else { watchlist = []; return }
        loadingWatchlist = true
        error = nil
        defer { loadingWatchlist = false }
        do {
            let client = TraktClient(clientID: account.clientID, accessToken: account.accessToken, baseURL: baseURL, session: session)
            watchlist = try await client.fetchWatchlist()
        } catch is CancellationError {
            return
        } catch {
            self.error = error.localizedDescription
        }
    }

    func scrobble(action: TraktScrobbleAction, item: MediaItem, progress: Double,
                  privateViewing: Bool, previewProtected: Bool) async throws {
        guard scrobblingEnabled, let account else { return }
        let client = TraktClient(clientID: account.clientID, accessToken: account.accessToken, baseURL: baseURL, session: session)
        try await client.scrobble(action: action, media: TraktScrobbleMedia(from: item), progress: progress,
                                  privateViewing: privateViewing, previewProtected: previewProtected)
    }

    func removeFromWatchlist(_ item: TraktWatchlistItem, privateViewing: Bool, previewProtected: Bool) async throws {
        guard let account else { return }
        let client = TraktClient(clientID: account.clientID, accessToken: account.accessToken, baseURL: baseURL, session: session)
        try await client.removeFromWatchlist(item, privateViewing: privateViewing, previewProtected: previewProtected)
        watchlist.removeAll { $0.id == item.id }
    }

    func disconnect() throws {
        cancelDeviceAuthorization()
        try TraktSecureStore.remove(service: keychainService)
        account = nil
        watchlist = []
        scrobblingEnabled = false
        error = nil
    }
}

// MARK: - Multi-Source Credentials Store (Plex, WebDAV, Recent Direct URLs)

struct RecentDirectStream: Codable, Equatable, Identifiable, Sendable {
    var id: String { displayURL }
    let title: String
    let displayURL: String
    let url: URL
    let savedAt: Date
}

struct MediaSourceVault: Codable, Equatable, Sendable {
    var plexConnections: [PlexConnection] = []
    var webDAVConnections: [WebDAVConnection] = []
}

enum MediaSourceSecureStore {
    private static let defaultService = ReelIdentity.service("mediaSources")
    private static let accountKey = "vault"

    private static func query(service: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: accountKey
        ]
    }

    static func read(service: String = defaultService) throws -> MediaSourceVault {
        var q = query(service: service)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        if status == errSecItemNotFound { return MediaSourceVault() }
        guard status == errSecSuccess, let data = result as? Data,
              let vault = try? JSONDecoder().decode(MediaSourceVault.self, from: data) else {
            throw MediaConnectionError.storage
        }
        return vault
    }

    static func save(_ vault: MediaSourceVault, service: String = defaultService) throws {
        let data = try JSONEncoder().encode(vault)
        let q = query(service: service)
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let update = SecItemUpdate(q as CFDictionary, attributes as CFDictionary)
        if update == errSecItemNotFound {
            let insertion = q.merging(attributes) { _, new in new }
            guard SecItemAdd(insertion as CFDictionary, nil) == errSecSuccess else {
                throw MediaConnectionError.storage
            }
        } else if update != errSecSuccess {
            throw MediaConnectionError.storage
        }
    }

    static func clear(service: String = defaultService) throws {
        let status = SecItemDelete(query(service: service) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw MediaConnectionError.storage
        }
    }
}

@MainActor @Observable final class MediaConnectionsStore {
    static let shared = MediaConnectionsStore()

    private(set) var plexConnections: [PlexConnection] = []
    private(set) var webDAVConnections: [WebDAVConnection] = []
    private(set) var recentDirectStreams: [RecentDirectStream] = []

    @ObservationIgnored private let keychainService: String
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let recentKey = "recentDirectStreams"

    init(keychainService: String = ReelIdentity.service("mediaSources"), defaults: UserDefaults = .standard) {
        self.keychainService = keychainService
        self.defaults = defaults
        reload()
    }

    func reload() {
        if let vault = try? MediaSourceSecureStore.read(service: keychainService) {
            plexConnections = vault.plexConnections
            webDAVConnections = vault.webDAVConnections
        }
        if let data = defaults.data(forKey: recentKey),
           let decoded = try? JSONDecoder().decode([RecentDirectStream].self, from: data) {
            recentDirectStreams = decoded
        }
    }

    private func persistVault() throws {
        let vault = MediaSourceVault(plexConnections: plexConnections, webDAVConnections: webDAVConnections)
        try MediaSourceSecureStore.save(vault, service: keychainService)
    }

    func savePlex(name: String, serverRaw: String, token: String, clientIdentifier: String, verifyConnection: Bool = true) async throws -> PlexConnection {
        let url = try DirectStreamValidator.validateBaseURL(serverRaw)
        let trimmedToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedToken.isEmpty else { throw MediaConnectionError.unauthorized }
        var resolvedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var machineID: String?
        if verifyConnection {
            let identity = try await PlexClient(server: url, token: trimmedToken, clientIdentifier: clientIdentifier).verify()
            if resolvedName.isEmpty { resolvedName = identity.friendlyName }
            machineID = identity.machineIdentifier
        }
        if resolvedName.isEmpty { resolvedName = url.host ?? "Plex Server" }
        let connection = PlexConnection(name: resolvedName, server: url, token: trimmedToken, machineIdentifier: machineID)
        if let index = plexConnections.firstIndex(where: { $0.id == connection.id }) {
            plexConnections[index] = connection
        } else {
            plexConnections.append(connection)
        }
        try persistVault()
        return connection
    }

    func removePlex(id: String) throws {
        plexConnections.removeAll { $0.id == id }
        try persistVault()
    }

    func saveWebDAV(name: String, serverRaw: String, username: String, password: String, verifyConnection: Bool = true) async throws -> WebDAVConnection {
        let url = try DirectStreamValidator.validateBaseURL(serverRaw)
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let connection = WebDAVConnection(
            name: trimmedName.isEmpty ? (url.host ?? "WebDAV Share") : trimmedName,
            server: url,
            username: username.trimmingCharacters(in: .whitespacesAndNewlines),
            password: password
        )
        if verifyConnection {
            _ = try await WebDAVClient(connection: connection).list()
        }
        if let index = webDAVConnections.firstIndex(where: { $0.id == connection.id }) {
            webDAVConnections[index] = connection
        } else {
            webDAVConnections.append(connection)
        }
        try persistVault()
        return connection
    }

    func removeWebDAV(id: String) throws {
        webDAVConnections.removeAll { $0.id == id }
        try persistVault()
    }

    func rememberDirectStream(url: URL, title: String?) {
        let sanitized = DirectStreamValidator.sanitizedDisplayURL(url)
        let trimmedTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let label = trimmedTitle.isEmpty ? (url.lastPathComponent.isEmpty ? (url.host ?? "Direct stream") : url.lastPathComponent) : trimmedTitle
        // Only persist the query-free sanitized URL so temporary tokens are never saved in UserDefaults.
        guard let safePersistedURL = URL(string: sanitized) else { return }
        recentDirectStreams.removeAll { $0.displayURL == sanitized }
        recentDirectStreams.insert(RecentDirectStream(title: label, displayURL: sanitized, url: safePersistedURL, savedAt: .now), at: 0)
        if recentDirectStreams.count > 10 {
            recentDirectStreams = Array(recentDirectStreams.prefix(10))
        }
        if let data = try? JSONEncoder().encode(recentDirectStreams) {
            defaults.set(data, forKey: recentKey)
        }
    }

    func clearRecentDirectStreams() {
        recentDirectStreams = []
        defaults.removeObject(forKey: recentKey)
    }
}
