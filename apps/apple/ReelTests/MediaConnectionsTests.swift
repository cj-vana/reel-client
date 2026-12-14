import XCTest
@testable import Reel

final class MediaConnectionsTests: XCTestCase {

    // MARK: - Dual Local LAN + Remote Auto-Switching & Vault Compatibility

    func testAccountVaultDecodesLegacySingleAccountAndOldVaultFormat() throws {
        let remote = URL(string: "https://media.example.com/jellyfin")!
        let local = URL(string: "http://192.168.1.20:8096")!
        let account = Account(server: remote, token: "fixture-token", userID: "user-1", name: "Alex", serverName: "Home")

        // Legacy single-Account Keychain payload
        let legacyData = try JSONEncoder().encode(account)
        let fromLegacy = try AccountVault.decode(legacyData)
        XCTAssertEqual(fromLegacy.accounts, [account])
        XCTAssertEqual(fromLegacy.activeID, account.id)
        XCTAssertNil(fromLegacy.localServer(for: account.id))
        XCTAssertEqual(fromLegacy.backend(for: account.id), .jellyfin)

        // Older AccountVault JSON without localServers or backends keys
        let oldVaultJSON = """
        {"accounts":[\(String(decoding: legacyData, as: UTF8.self))],"activeID":"\(account.id)"}
        """
        let fromOldVault = try AccountVault.decode(Data(oldVaultJSON.utf8))
        XCTAssertEqual(fromOldVault, AccountVault(accounts: [account], activeID: account.id))

        // New metadata round-trip & cleanup on removal
        var upgraded = fromOldVault
        upgraded.setLocalServer(local, for: account.id)
        upgraded.setBackend(.emby, for: account.id)
        let redecoded = try AccountVault.decode(JSONEncoder().encode(upgraded))
        XCTAssertEqual(redecoded.localServer(for: account.id), local)
        XCTAssertEqual(redecoded.backend(for: account.id), .emby)

        var removed = redecoded
        removed.remove(account.id)
        XCTAssertTrue(removed.accounts.isEmpty)
        XCTAssertTrue(removed.localServers.isEmpty)
        XCTAssertTrue(removed.backends.isEmpty)
    }

    func testLocalServerNormalizationAndRouteResolutionFallback() async throws {
        let remote = URL(string: "https://media.example.com")!
        let local = try ServerRouteProber.normalizeLocal(" http://192.168.1.25:8096/ ", remote: remote)
        XCTAssertEqual(local.absoluteString, "http://192.168.1.25:8096")

        // IPv6 ULA local address is accepted as private
        let ipv6Local = try ServerRouteProber.normalizeLocal("http://[fd00::1]:8096", remote: remote)
        XCTAssertEqual(ipv6Local.host, "fd00::1")

        // Duplicate, insecure public HTTP, credentials, and traversal are rejected
        XCTAssertThrowsError(try ServerRouteProber.normalizeLocal(remote.absoluteString, remote: remote))
        XCTAssertThrowsError(try ServerRouteProber.normalizeLocal("http://public.example.com:8096", remote: remote))
        XCTAssertThrowsError(try ServerRouteProber.normalizeLocal("https://user:pass@192.168.1.25", remote: remote))
        XCTAssertThrowsError(try ServerRouteProber.normalizeLocal("https://192.168.1.25/a/../b", remote: remote))

        let onLAN = await ServerRouteProber.resolve(remote: remote, local: local, deviceID: "test") { _, _, _, _ in true }
        XCTAssertEqual(onLAN.url, local)
        XCTAssertEqual(onLAN.route, .local(local))

        let awayFromHome = await ServerRouteProber.resolve(remote: remote, local: local, deviceID: "test") { _, _, _, _ in false }
        XCTAssertEqual(awayFromHome.url, remote)
        XCTAssertEqual(awayFromHome.route, .remote)
    }

    @MainActor func testSessionSwitchesBetweenLocalLANAndRemoteAndResetsOnAccountSwitch() async throws {
        final class MemoryVault: AccountVaultStorage {
            var value: AccountVault
            init(_ value: AccountVault) { self.value = value }
            func read() throws -> AccountVault { value }
            func save(_ vault: AccountVault) throws { value = vault }
            func clear() throws { value = AccountVault() }
        }

        let suite = "Reel.MediaConnectionsTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let remoteA = URL(string: "https://home.example.com")!
        let localA = URL(string: "http://192.168.1.30:8096")!
        let remoteB = URL(string: "https://travel.example.com")!
        let accountA = Account(server: remoteA, token: "fixture-a", userID: "a", name: "A", serverName: "Home")
        let accountB = Account(server: remoteB, token: "fixture-b", userID: "b", name: "B", serverName: "Travel")
        let store = MemoryVault(AccountVault(accounts: [accountA, accountB], activeID: accountA.id))
        let session = Session(storage: store, defaults: defaults)

        // Probe succeeds -> switches active server URL to LAN
        session.routeProber = { url, _, _, _ in url == localA }
        try await session.setLocalServer(localA.absoluteString, for: accountA)
        XCTAssertEqual(session.activeRoute, .local(localA))
        XCTAssertEqual(session.activeServerURL, localA)
        XCTAssertEqual(session.api?.server, localA)

        // Away from home -> transparent fallback to remote URL
        session.routeProber = { _, _, _, _ in false }
        await session.probeActiveServer()
        XCTAssertEqual(session.activeRoute, .remote)
        XCTAssertEqual(session.activeServerURL, remoteA)
        XCTAssertEqual(session.api?.server, remoteA)

        // Switching to account B (no local server) stays on account B's remote server
        session.routeProber = { _, _, _, _ in true }
        await session.probeActiveServer()
        XCTAssertEqual(session.activeRoute, .local(localA))
        try await session.select(accountB)
        XCTAssertEqual(session.activeRoute, .remote)
        XCTAssertEqual(session.activeServerURL, remoteB)
        XCTAssertEqual(session.api?.server, remoteB)
    }

    // MARK: - Emby Protocol Compatibility & Stream Path Hygiene

    func testEmbyHeadersAndStreamAuthRemainIsolatedFromJellyfin() throws {
        let server = URL(string: "https://media.example.com/emby")!
        let emby = JellyfinAPI(server: server, token: "fixture-emby-token", userID: "u1", deviceID: "dev1", backend: .emby)
        let embyReq = emby.request("Items")
        XCTAssertEqual(embyReq.value(forHTTPHeaderField: "X-Emby-Token"), "fixture-emby-token")
        XCTAssertEqual(embyReq.value(forHTTPHeaderField: "X-Emby-Authorization"), emby.authorization)
        XCTAssertEqual(embyReq.value(forHTTPHeaderField: "Authorization"), emby.authorization)

        let item = MediaItem(Id: "m1", Name: "Movie")
        let source = MediaSource(Id: "s1", SupportsDirectPlay: true)
        let embyStream = try emby.streamURL(item: item, source: source, sessionID: "sess1")
        let embyQuery = URLComponents(url: embyStream.url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertEqual(embyQuery.first(where: { $0.name == "api_key" })?.value, "fixture-emby-token")

        let jellyfin = JellyfinAPI(server: URL(string: "https://media.example.com/jellyfin")!, token: "fixture-jf-token", userID: "u1", deviceID: "dev1", backend: .jellyfin)
        let jfReq = jellyfin.request("Items")
        XCTAssertNil(jfReq.value(forHTTPHeaderField: "X-Emby-Token"))
        XCTAssertNil(jfReq.value(forHTTPHeaderField: "X-Emby-Authorization"))

        // Reject path traversal in TranscodingUrl
        let traversalSource = MediaSource(Id: "s2", TranscodingUrl: "/jellyfin/../other/master.m3u8")
        XCTAssertThrowsError(try jellyfin.streamURL(item: item, source: traversalSource, sessionID: "sess2"))

        // ProductName auto-detection
        let embyProbe = try JSONDecoder().decode(PublicServerProbe.self, from: Data(#"{"ServerName":"Living Room","ProductName":"Emby Server"}"#.utf8))
        XCTAssertEqual(embyProbe.detectedBackend, .emby)
        let jfProbe = try JSONDecoder().decode(PublicServerProbe.self, from: Data(#"{"ServerName":"Home","ProductName":"Jellyfin Server"}"#.utf8))
        XCTAssertEqual(jfProbe.detectedBackend, .jellyfin)
    }

    // MARK: - Plex Server Adapter

    func testPlexParsingAndSameOriginStreamValidation() throws {
        let server = URL(string: "https://plex.example.com:32400")!
        let client = PlexClient(server: server, token: "fixture-plex-token", clientIdentifier: "reel-test")

        let identityJSON = Data(#"{"MediaContainer":{"friendlyName":"Home Plex","machineIdentifier":"machine-123","version":"1.40"}}"#.utf8)
        let identity = try PlexClient.parseIdentity(identityJSON)
        XCTAssertEqual(identity.friendlyName, "Home Plex")
        XCTAssertEqual(identity.machineIdentifier, "machine-123")

        let sectionsJSON = Data(#"{"MediaContainer":{"Directory":[{"key":"1","title":"Movies","type":"movie"},{"key":"2","title":"TV Shows","type":"show"}]}}"#.utf8)
        let sections = try PlexClient.parseLibraries(sectionsJSON)
        XCTAssertEqual(sections.map(\.title), ["Movies", "TV Shows"])

        let itemsJSON = Data(#"{"MediaContainer":{"Metadata":[{"ratingKey":"42","title":"Sample Film","type":"movie","year":2024,"duration":5400000,"Media":[{"container":"mp4","Part":[{"key":"/library/parts/99/file.mp4","container":"mp4"}]}]}]}}"#.utf8)
        let items = try PlexClient.parseItems(itemsJSON)
        XCTAssertEqual(items.count, 1)
        let movie = try XCTUnwrap(items.first)
        XCTAssertEqual(movie.durationText, "1h 30m")

        let source = try client.playbackSource(for: movie)
        XCTAssertEqual(source.url.absoluteString, "https://plex.example.com:32400/library/parts/99/file.mp4")
        XCTAssertEqual(source.headers["X-Plex-Token"], "fixture-plex-token")

        let unsafeForeign = PlexMediaItem(ratingKey: "99", title: "Bad", type: "movie", summary: nil, year: nil, durationMilliseconds: nil,
                                          thumbPath: nil, partKey: "https://evil.example.com/steal.mp4", container: nil, parentTitle: nil,
                                          grandparentTitle: nil, index: nil, parentIndex: nil)
        XCTAssertThrowsError(try client.playbackSource(for: unsafeForeign))

        let traversalItem = PlexMediaItem(ratingKey: "100", title: "Bad", type: "movie", summary: nil, year: nil, durationMilliseconds: nil,
                                          thumbPath: nil, partKey: "/library/../../etc/passwd", container: nil, parentTitle: nil,
                                          grandparentTitle: nil, index: nil, parentIndex: nil)
        XCTAssertThrowsError(try client.playbackSource(for: traversalItem))

        let encodedTraversalItem = PlexMediaItem(ratingKey: "101", title: "Bad", type: "movie", summary: nil, year: nil, durationMilliseconds: nil,
                                                 thumbPath: nil, partKey: "/library/%2e%2e/%2e%2e/etc/passwd", container: nil, parentTitle: nil,
                                                 grandparentTitle: nil, index: nil, parentIndex: nil)
        XCTAssertThrowsError(try client.playbackSource(for: encodedTraversalItem))
    }

    // MARK: - Direct WebDAV Share Adapter

    func testWebDAVParserHandlesNamespacesAndDropsEscapingPaths() throws {
        let root = URL(string: "https://nas.example.com/dav/media")!
        let xml = """
        <?xml version="1.0" encoding="utf-8"?>
        <D:multistatus xmlns:D="DAV:" xmlns:lp1="DAV:">
          <D:response>
            <D:href>/dav/media/</D:href>
            <D:propstat><D:prop><D:resourcetype><D:collection/></D:resourcetype></D:prop></D:propstat>
          </D:response>
          <D:response>
            <D:href>/dav/media/Movies/</D:href>
            <D:propstat><D:prop><D:displayname>Movies</D:displayname><D:resourcetype><D:collection/></D:resourcetype></D:prop></D:propstat>
          </D:response>
          <D:response>
            <D:href>/dav/media/Sample%20Clip.mp4</D:href>
            <D:propstat><D:prop><lp1:getcontenttype>video/mp4</lp1:getcontenttype><lp1:getcontentlength>1048576</lp1:getcontentlength></D:prop></D:propstat>
          </D:response>
          <D:response>
            <D:href>/dav/media/readme.txt</D:href>
            <D:propstat><D:prop><D:getcontenttype>text/plain</D:getcontenttype></D:prop></D:propstat>
          </D:response>
          <D:response>
            <D:href>/dav/other/secret.mp4</D:href>
            <D:propstat><D:prop><D:getcontenttype>video/mp4</D:getcontenttype></D:prop></D:propstat>
          </D:response>
          <D:response>
            <D:href>https://evil.example.com/dav/media/phish.mp4</D:href>
            <D:propstat><D:prop><D:getcontenttype>video/mp4</D:getcontenttype></D:prop></D:propstat>
          </D:response>
        </D:multistatus>
        """
        let entries = try WebDAVParser.parse(data: Data(xml.utf8), rootServer: root, requestedDirectory: root)
        XCTAssertEqual(entries.map(\.name), ["Movies", "readme.txt", "Sample Clip.mp4"])
        XCTAssertTrue(entries[0].isCollection)
        XCTAssertFalse(entries[1].isPlayableMedia)
        XCTAssertTrue(entries[2].isPlayableMedia)

        let conn = WebDAVConnection(name: "NAS", server: root, username: "demo", password: "fixture-dav-password")
        let client = WebDAVClient(connection: conn)
        let playback = try client.playbackSource(for: entries[2])
        XCTAssertEqual(playback.url.absoluteString, "https://nas.example.com/dav/media/Sample%20Clip.mp4")
        XCTAssertTrue(playback.headers["Authorization"]?.hasPrefix("Basic ") == true)
    }

    // MARK: - Direct Stream URL Validation & Sanitization

    func testDirectStreamValidationAndTokenStripping() throws {
        let validHTTPS = try DirectStreamValidator.validateStreamURL("https://stream.example.com/live/master.m3u8?token=fixture-secret")
        XCTAssertEqual(validHTTPS.scheme, "https")
        XCTAssertEqual(DirectStreamValidator.sanitizedDisplayURL(validHTTPS), "https://stream.example.com/live/master.m3u8")

        let validLAN = try DirectStreamValidator.validateStreamURL("http://192.168.1.40:8080/live.ts")
        XCTAssertEqual(validLAN.host, "192.168.1.40")

        for unsafe in [
            "file:///etc/passwd",
            "javascript:alert(1)",
            "ftp://stream.example.com/video.mp4",
            "http://public.example.com/video.mp4",
            "https://user:pass@example.com/video.mp4",
            "https://stream.example.com/a/../b.m3u8",
            "https://stream.example.com/live\r\n.m3u8"
        ] {
            XCTAssertThrowsError(try DirectStreamValidator.validateStreamURL(unsafe), unsafe)
        }
    }

    // MARK: - M3U + XMLTV Direct IPTV Parsing & EPG Matching

    func testM3UAndXMLTVParsingAndGuideMatching() throws {
        let m3u = """
        #EXTM3U
        #EXTINF:-1 tvg-id="news.hd" tvg-name="News, HD" tvg-logo="https://cdn.example.com/news.png" tvg-chno="101" group-title="News & Info",World News HD
        #EXTVLCOPT:http-user-agent=ReelIPTV/1.0
        https://tv.example.com/streams/news.m3u8
        #EXTINF:-1 tvg-id="local.tv" group-title="Local",Local Broadcast
        http://192.168.1.50:5004/auto/v2.1
        #EXTINF:-1 tvg-id="bad.stream",Unsafe Remote HTTP
        http://untrusted.example.com/stream.m3u8
        #EXTINF:-1 tvg-id="bad.file",Local File Scheme
        file:///tmp/video.mp4
        """
        let channels = try M3UParser.parse(m3u)
        XCTAssertEqual(channels.count, 2)
        XCTAssertEqual(channels[0].name, "World News HD")
        XCTAssertEqual(channels[0].tvgID, "news.hd")
        XCTAssertEqual(channels[0].tvgName, "News, HD")
        XCTAssertEqual(channels[0].groupTitle, "News & Info")
        XCTAssertEqual(channels[0].channelNumber, "101")
        XCTAssertEqual(channels[0].userAgent, "ReelIPTV/1.0")
        XCTAssertEqual(channels[0].logoURL?.absoluteString, "https://cdn.example.com/news.png")
        XCTAssertEqual(channels[1].streamURL.absoluteString, "http://192.168.1.50:5004/auto/v2.1")

        let xmltv = """
        <?xml version="1.0" encoding="UTF-8"?>
        <tv>
          <channel id="news.hd">
            <display-name>World News HD</display-name>
          </channel>
          <channel id="local-guide-id">
            <display-name>Local Broadcast</display-name>
          </channel>
          <programme start="20261214140000 +0000" stop="20261214150000 +0000" channel="news.hd">
            <title>Afternoon Briefing</title>
            <sub-title>Global Edition</sub-title>
            <desc>Live coverage.</desc>
          </programme>
          <programme start="20261214143000 +0000" stop="20261214153000 +0000" channel="local-guide-id">
            <title>Local Weather</title>
          </programme>
        </tv>
        """
        let guide = try XMLTVParser.parse(Data(xmltv.utf8))
        let midAfternoon = try XCTUnwrap(XMLTVParser.parseTimestamp("20261214144500 +0000"))

        let currentNews = IPTVGuideMatcher.currentProgram(for: channels[0], in: guide, at: midAfternoon)
        XCTAssertEqual(currentNews?.title, "Afternoon Briefing")
        XCTAssertEqual(currentNews?.subtitle, "Global Edition")
        XCTAssertEqual(currentNews?.progress(at: midAfternoon) ?? 0, 0.75, accuracy: 0.01)

        // Fallback match via <display-name> when tvg-id doesn't match XMLTV channel id
        let currentLocal = IPTVGuideMatcher.currentProgram(for: channels[1], in: guide, at: midAfternoon)
        XCTAssertEqual(currentLocal?.title, "Local Weather")

        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let dayEntries = IPTVGuideMatcher.programs(for: midAfternoon, channels: channels, in: guide, calendar: utc)
        XCTAssertEqual(dayEntries.count, 2)
    }

    func testXMLTVTimestampOffsetsAndInvalidDates() throws {
        let utc = try XCTUnwrap(XMLTVParser.parseTimestamp("20261214120000 +0000"))
        let plusTwo = try XCTUnwrap(XMLTVParser.parseTimestamp("20261214140000 +0200"))
        let minusFive = try XCTUnwrap(XMLTVParser.parseTimestamp("20261214070000 -0500"))
        XCTAssertEqual(utc, plusTwo)
        XCTAssertEqual(utc, minusFive)
        XCTAssertNil(XMLTVParser.parseTimestamp("not-a-date"))
        XCTAssertNil(XMLTVParser.parseTimestamp("20269914120000 +0000"))
    }

    // MARK: - Trakt.tv Scrobbling, Keychain & Write Guards

    func testTraktKeychainRoundTripAndWriteGuards() async throws {
        let testService = "app.reelclient.tests.trakt." + UUID().uuidString
        defer { try? TraktSecureStore.remove(service: testService) }

        let account = TraktAccount(clientID: "fixture-client-id", accessToken: "fixture-trakt-token", refreshToken: "fixture-refresh", username: "demo-user")
        try TraktSecureStore.save(account, service: testService)
        XCTAssertEqual(try TraktSecureStore.read(service: testService), account)
        try TraktSecureStore.remove(service: testService)
        XCTAssertNil(try TraktSecureStore.read(service: testService))

        // Payload formatting and progress clamping
        let episode = MediaItem(Id: "ep1", Name: "Pilot", Type: "Episode", ProductionYear: 2025, SeriesName: "Test Show", IndexNumber: 1, ParentIndexNumber: 2)
        let payload = TraktScrobbleMedia(from: episode).payload(progress: 145)
        XCTAssertEqual(payload["progress"] as? Double, 100)

        // Watchlist decoding
        let watchlistData = Data(#"[{"type":"movie","listed_at":"2026-12-01T00:00:00Z","movie":{"title":"Interstellar","year":2014,"ids":{"trakt":102156,"imdb":"tt0816692","tmdb":157336}}}]"#.utf8)
        let watchlist = try TraktClient.parseWatchlist(watchlistData, fallbackKind: "movie")
        XCTAssertEqual(watchlist.first?.title, "Interstellar")
        XCTAssertEqual(watchlist.first?.year, 2014)

        // Private viewing MUST block Trakt writes before any network request
        let loopbackClient = TraktClient(clientID: "fixture-client", accessToken: "fixture-token", baseURL: URL(string: "http://127.0.0.1:18766")!)
        do {
            try await loopbackClient.scrobble(action: .start, media: TraktScrobbleMedia(kind: .movie, title: "Film"),
                                              progress: 20, privateViewing: true, previewProtected: false)
            XCTFail("Private viewing allowed Trakt scrobble")
        } catch {
            XCTAssertEqual(error as? MediaConnectionError, .privateViewingBlocked)
        }

        // Simulator preview MUST block Trakt writes to api.trakt.tv before any network request
        let prodClient = TraktClient(clientID: "fixture-client", accessToken: "fixture-token")
        do {
            try await prodClient.scrobble(action: .stop, media: TraktScrobbleMedia(kind: .movie, title: "Film"),
                                          progress: 92, privateViewing: false, previewProtected: false)
            XCTFail("Simulator preview allowed Trakt write to api.trakt.tv")
        } catch {
            XCTAssertEqual(error as? MediaConnectionError, .previewProtected)
        }
    }

    // MARK: - External Player Handoff

    func testExternalPlayerHandoffEncodingAndValidation() throws {
        let stream = URL(string: "https://media.example.com/Videos/m1/stream?static=true&ApiKey=fixture-key&a=1+2")!
        let subtitle = URL(string: "https://media.example.com/Videos/m1/Subtitles/en.srt")!

        let infuse = try ExternalPlayerHandoff.handoffURL(for: .infuse, streamURL: stream, title: "My Movie", subtitleURL: subtitle, startSeconds: 120)
        XCTAssertEqual(infuse.scheme, "infuse")
        XCTAssertEqual(infuse.host, "x-callback-url")
        XCTAssertEqual(infuse.path, "/play")
        let infuseQuery = try XCTUnwrap(URLComponents(url: infuse, resolvingAgainstBaseURL: false)?.percentEncodedQuery)
        XCTAssertTrue(infuseQuery.contains("url=https%3A%2F%2Fmedia.example.com%2FVideos%2Fm1%2Fstream%3Fstatic%3Dtrue%26ApiKey%3Dfixture-key%26a%3D1%2B2"))
        XCTAssertTrue(infuseQuery.contains("filename=My%20Movie"))
        XCTAssertTrue(infuseQuery.contains("position=120"))

        let vlc = try ExternalPlayerHandoff.handoffURL(for: .vlc, streamURL: stream, title: "My Movie")
        XCTAssertEqual(vlc.scheme, "vlc-x-callback")
        XCTAssertEqual(vlc.path, "/stream")

        let outplayer = try ExternalPlayerHandoff.handoffURL(for: .outplayer, streamURL: stream, title: "My Movie", startSeconds: 45)
        XCTAssertEqual(outplayer.scheme, "outplayer")
        XCTAssertEqual(outplayer.path, "/play")
        XCTAssertTrue(outplayer.absoluteString.contains("title=My%20Movie"))
        XCTAssertTrue(outplayer.absoluteString.contains("position=45"))

        // Reject unsafe stream URLs and unsafe subtitle URLs
        XCTAssertThrowsError(try ExternalPlayerHandoff.handoffURL(for: .infuse, streamURL: URL(string: "file:///etc/passwd")!))
        XCTAssertThrowsError(try ExternalPlayerHandoff.handoffURL(for: .vlc, streamURL: URL(string: "http://public.example.com/movie.mp4")!))
        XCTAssertThrowsError(try ExternalPlayerHandoff.handoffURL(for: .outplayer, streamURL: stream, subtitleURL: URL(string: "javascript:alert(1)")!))
    }
}
