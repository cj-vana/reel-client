import AVFoundation
import CoreMedia
import Foundation
import Observation
import SwiftUI

// MARK: - Per-Show Intro Skip Memory

@MainActor @Observable final class TVIntroSkipMemory {
    private(set) var keys: Set<String> = []
    @ObservationIgnored private let defaults: UserDefaults
    private static let storageKey = "tvAlwaysSkipIntro.v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let saved = defaults.stringArray(forKey: Self.storageKey) ?? []
        keys = Set(saved)
    }

    func alwaysSkip(accountID: String?, seriesID: String?) -> Bool {
        guard let key = makeKey(accountID: accountID, seriesID: seriesID) else { return false }
        return keys.contains(key)
    }

    func setAlwaysSkip(_ enabled: Bool, accountID: String?, seriesID: String?) {
        guard let key = makeKey(accountID: accountID, seriesID: seriesID) else { return }
        if enabled { keys.insert(key) } else { keys.remove(key) }
        persist()
    }

    @discardableResult
    func toggle(accountID: String?, seriesID: String?) -> Bool {
        let next = !alwaysSkip(accountID: accountID, seriesID: seriesID)
        setAlwaysSkip(next, accountID: accountID, seriesID: seriesID)
        return next
    }

    func clear(accountID: String) {
        let prefix = accountID + "|"
        keys = keys.filter { !$0.hasPrefix(prefix) }
        persist()
    }

    private func makeKey(accountID: String?, seriesID: String?) -> String? {
        guard let accountID, !accountID.isEmpty, let seriesID, !seriesID.isEmpty else { return nil }
        return accountID + "|" + seriesID
    }

    private func persist() {
        defaults.set(Array(keys).sorted(), forKey: Self.storageKey)
    }
}

// MARK: - A-B Loop

struct TVABLoopState: Equatable, Sendable {
    private(set) var pointA: Double?
    private(set) var pointB: Double?
    static let minimumDuration: Double = 0.5

    var isActive: Bool {
        guard let a = pointA, let b = pointB else { return false }
        return a.isFinite && b.isFinite && b >= a + Self.minimumDuration
    }

    var hasAnyPoint: Bool { pointA != nil || pointB != nil }

    mutating func setA(_ seconds: Double) {
        guard seconds.isFinite, seconds >= 0 else { return }
        pointA = seconds
        if let b = pointB, b < seconds + Self.minimumDuration {
            pointB = nil
        }
    }

    mutating func setB(_ seconds: Double) {
        guard seconds.isFinite, seconds >= 0 else { return }
        if let a = pointA {
            if seconds >= a + Self.minimumDuration {
                pointB = seconds
            } else if a >= seconds + Self.minimumDuration {
                pointB = a
                pointA = seconds
            } else {
                pointB = a + Self.minimumDuration
            }
        } else {
            pointA = max(0, seconds - 10)
            pointB = max(Self.minimumDuration, seconds)
        }
    }

    mutating func clear() {
        pointA = nil
        pointB = nil
    }

    func loopTarget(at currentSeconds: Double) -> Double? {
        guard isActive, currentSeconds.isFinite, let a = pointA, let b = pointB, currentSeconds >= b else { return nil }
        return a
    }

    var badgeText: String? {
        if let a = pointA, let b = pointB, isActive {
            return "Loop A \(Self.clock(a)) to B \(Self.clock(b))"
        }
        if let a = pointA {
            return "Loop A \(Self.clock(a)) (set B)"
        }
        return nil
    }

    static func clock(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "00:00" }
        let total = Int(seconds.rounded(.down))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 { return String(format: "%d:%02d:%02d", hours, minutes, secs) }
        return String(format: "%02d:%02d", minutes, secs)
    }
}

// MARK: - Subtitle Style (AVTextStyleRule)

struct TVSubtitleStyle: Codable, Equatable, Sendable {
    enum Size: String, CaseIterable, Codable, Identifiable, Sendable {
        case small, standard, large, extraLarge
        var id: String { rawValue }
        var label: String {
            switch self {
            case .small: "Small"
            case .standard: "Standard"
            case .large: "Large"
            case .extraLarge: "Extra large"
            }
        }
        var percentage: Int {
            switch self {
            case .small: 80
            case .standard: 100
            case .large: 125
            case .extraLarge: 150
            }
        }
        var overlayFontSize: CGFloat {
            switch self {
            case .small: 34
            case .standard: 42
            case .large: 52
            case .extraLarge: 62
            }
        }
    }

    enum TextColor: String, CaseIterable, Codable, Identifiable, Sendable {
        case white, yellow, mint, lightGray
        var id: String { rawValue }
        var label: String {
            switch self {
            case .white: "White"
            case .yellow: "Yellow"
            case .mint: "Mint"
            case .lightGray: "Light grey"
            }
        }
        var argb: [NSNumber] {
            switch self {
            case .white: [1.0, 1.0, 1.0, 1.0]
            case .yellow: [1.0, 1.0, 0.92, 0.35]
            case .mint: [1.0, 0.61, 0.86, 0.76]
            case .lightGray: [1.0, 0.82, 0.82, 0.85]
            }
        }
        var swiftUIColor: Color {
            switch self {
            case .white: Color.white
            case .yellow: Color(red: 1.0, green: 0.92, blue: 0.35)
            case .mint: Color.reelBlue
            case .lightGray: Color(white: 0.84)
            }
        }
    }

    enum Background: String, CaseIterable, Codable, Identifiable, Sendable {
        case none, subtle, dark, solid
        var id: String { rawValue }
        var label: String {
            switch self {
            case .none: "None"
            case .subtle: "Subtle"
            case .dark: "Dark"
            case .solid: "Solid"
            }
        }
        var alpha: Double {
            switch self {
            case .none: 0.0
            case .subtle: 0.35
            case .dark: 0.65
            case .solid: 0.88
            }
        }
    }

    enum Edge: String, CaseIterable, Codable, Identifiable, Sendable {
        case dropShadow, uniform, none
        var id: String { rawValue }
        var label: String {
            switch self {
            case .dropShadow: "Drop shadow"
            case .uniform: "Outline"
            case .none: "None"
            }
        }
        var markupValue: CFString {
            switch self {
            case .dropShadow: kCMTextMarkupCharacterEdgeStyle_DropShadow
            case .uniform: kCMTextMarkupCharacterEdgeStyle_Uniform
            case .none: kCMTextMarkupCharacterEdgeStyle_None
            }
        }
    }

    var size: Size = .standard
    var textColor: TextColor = .white
    var background: Background = .dark
    var edge: Edge = .dropShadow

    static let `default` = TVSubtitleStyle()
    var isDefault: Bool { self == .default }

    private static let storageKey = "tvSubtitleStyle.v1"

    static func load(defaults: UserDefaults = .standard) -> TVSubtitleStyle {
        guard let data = defaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode(TVSubtitleStyle.self, from: data) else {
            return .default
        }
        return decoded
    }

    func save(defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }

    func textStyleRules() -> [AVTextStyleRule] {
        var attributes: [String: Any] = [
            kCMTextMarkupAttribute_RelativeFontSize as String: NSNumber(value: size.percentage),
            kCMTextMarkupAttribute_ForegroundColorARGB as String: textColor.argb,
            kCMTextMarkupAttribute_CharacterEdgeStyle as String: edge.markupValue as String
        ]
        if background != .none {
            attributes[kCMTextMarkupAttribute_CharacterBackgroundColorARGB as String] = [
                NSNumber(value: background.alpha), NSNumber(value: 0.04), NSNumber(value: 0.04), NSNumber(value: 0.05)
            ]
        } else {
            attributes[kCMTextMarkupAttribute_CharacterBackgroundColorARGB as String] = [
                NSNumber(value: 0.0), NSNumber(value: 0.0), NSNumber(value: 0.0), NSNumber(value: 0.0)
            ]
        }
        guard let rule = AVTextStyleRule(textMarkupAttributes: attributes) else { return [] }
        return [rule]
    }

    @MainActor func apply(to item: AVPlayerItem?) {
        guard let item else { return }
        item.textStyleRules = isDefault ? nil : textStyleRules()
    }
}

// MARK: - WebVTT Parser & Timing Offset Engine

struct TVSubtitleCue: Equatable, Sendable {
    let start: Double
    let end: Double
    let text: String
}

enum TVWebVTTParser {
    static func parse(_ source: String) -> [TVSubtitleCue] {
        let normalized = source
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let blocks = normalized.components(separatedBy: "\n\n")
        var cues: [TVSubtitleCue] = []
        for block in blocks {
            let lines = block.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            guard let timingIndex = lines.firstIndex(where: { $0.contains("-->") }) else { continue }
            let timingLine = lines[timingIndex]
            let parts = timingLine.components(separatedBy: "-->")
            guard parts.count >= 2,
                  let start = parseTimestamp(parts[0]),
                  let end = parseTimestamp(parts[1]),
                  end > start else { continue }
            let rawText = lines[(timingIndex + 1)...].joined(separator: "\n")
            let cleaned = stripTags(rawText).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else { continue }
            cues.append(TVSubtitleCue(start: start, end: end, text: cleaned))
        }
        return cues.sorted { $0.start < $1.start }
    }

    static func activeText(in cues: [TVSubtitleCue], at playbackSeconds: Double, offsetSeconds: Double) -> String? {
        guard playbackSeconds.isFinite, offsetSeconds.isFinite, !cues.isEmpty else { return nil }
        // Positive offset delays subtitles (cue at 10s appears at 10s + offset).
        let cueTime = playbackSeconds - offsetSeconds
        let active = cues.filter { cueTime >= $0.start && cueTime < $0.end }
        guard !active.isEmpty else { return nil }
        return active.map(\.text).joined(separator: "\n")
    }

    static func parseTimestamp(_ raw: String) -> Double? {
        let token = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: " ", maxSplits: 1)
            .first.map(String.init) ?? ""
        let fixed = token.replacingOccurrences(of: ",", with: ".")
        let parts = fixed.split(separator: ":")
        guard parts.count == 2 || parts.count == 3 else { return nil }
        if parts.count == 3 {
            guard let h = Double(parts[0]), let m = Double(parts[1]), let s = Double(parts[2]),
                  h >= 0, m >= 0, s >= 0 else { return nil }
            return h * 3600 + m * 60 + s
        } else {
            guard let m = Double(parts[0]), let s = Double(parts[1]), m >= 0, s >= 0 else { return nil }
            return m * 60 + s
        }
    }

    private static func stripTags(_ input: String) -> String {
        var output = ""
        var insideTag = false
        for char in input {
            if char == "<" { insideTag = true; continue }
            if char == ">" { insideTag = false; continue }
            if !insideTag { output.append(char) }
        }
        return output
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&nbsp;", with: " ")
    }
}

// MARK: - Live Stats for Nerds HUD

struct TVAccessLogMetrics: Equatable, Sendable {
    let indicatedBitrate: Double
    let observedBitrate: Double
    let droppedFrames: Int
    let stalls: Int
}

struct TVPlaybackStats: Equatable, Sendable {
    let playMethod: String
    let videoCodec: String
    let resolution: String
    let dynamicRange: String
    let audioSummary: String
    let bitrateText: String
    let bufferHealthText: String
    let droppedFrames: Int
    let stalls: Int

    var rows: [(String, String)] {
        [
            ("Play method", playMethod),
            ("Video", "\(videoCodec) · \(resolution)"),
            ("Dynamic range", dynamicRange),
            ("Audio", audioSummary),
            ("Bitrate", bitrateText),
            ("Buffer", bufferHealthText),
            ("Dropped frames", "\(droppedFrames) · Stalls \(stalls)")
        ]
    }

    @MainActor
    static func capture(playback: PlaybackController, accessMetrics: TVAccessLogMetrics? = nil) -> TVPlaybackStats {
        let source = playback.currentMediaSource
        let streams = source?.MediaStreams ?? []
        let video = streams.first { $0.Type == "Video" }
        let audios = streams.filter { $0.Type == "Audio" }
        let audioIndex = playback.currentAudioIndex
        let audio = audioIndex.flatMap { idx in audios.first { $0.Index == idx } } ?? audios.first

        let methodLabel: String
        switch playback.method {
        case "DirectPlay": methodLabel = "Direct Play"
        case "DirectStream": methodLabel = "Direct Stream"
        case "Transcode": methodLabel = "Transcode"
        case "Offline": methodLabel = "Offline"
        default: methodLabel = playback.preparing ? "Preparing" : (playback.method.isEmpty ? "Unknown" : playback.method)
        }

        let videoCodec = PlaybackFormat.codecs[video?.Codec?.lowercased() ?? ""]
            ?? video?.Codec?.uppercased()
            ?? "Unknown"

        let currentItem = playback.player.currentItem
        let presSize = currentItem?.presentationSize ?? .zero
        let resolution: String
        if presSize.width > 0 && presSize.height > 0 {
            resolution = "\(Int(presSize.width.rounded())) × \(Int(presSize.height.rounded()))"
        } else if let w = video?.Width, let h = video?.Height, w > 0, h > 0 {
            resolution = "\(w) × \(h)"
        } else {
            resolution = "Unknown"
        }

        var rangeParts: [String] = []
        if let range = video?.VideoRangeType, !range.isEmpty {
            rangeParts.append(PlaybackFormat.ranges[range] ?? range)
        } else {
            rangeParts.append("SDR")
        }
        if let dv = video?.DvProfile, dv > 0 {
            rangeParts.append("Profile \(dv)")
        }
        if let depth = video?.BitDepth, depth > 0 {
            rangeParts.append("\(depth)-bit")
        }
        let dynamicRange = rangeParts.joined(separator: " · ")

        var audioParts: [String] = []
        if let codec = audio?.Codec?.lowercased() {
            audioParts.append(PlaybackFormat.codecs[codec] ?? codec.uppercased())
        } else {
            audioParts.append("Unknown")
        }
        if let channels = audio?.Channels, channels > 0 {
            if channels >= 8 { audioParts.append("7.1") }
            else if channels >= 6 { audioParts.append("5.1") }
            else if channels == 2 { audioParts.append("2.0") }
            else { audioParts.append("\(channels)ch") }
        }
        if let spatial = audio?.AudioSpatialFormat, spatial.localizedCaseInsensitiveContains("atmos") {
            audioParts.append("Atmos")
        }
        let audioSummary = audioParts.joined(separator: " · ")

        let observed = accessMetrics?.observedBitrate ?? 0
        let indicated = accessMetrics?.indicatedBitrate ?? 0
        let sourceBitrate = Double(video?.BitRate ?? playback.currentBitrate ?? 0)
        let bitrateText: String
        if indicated > 0 && observed > 0 {
            bitrateText = "\(formatBitrate(indicated)) (net \(formatBitrate(observed)))"
        } else if indicated > 0 {
            bitrateText = formatBitrate(indicated)
        } else if observed > 0 {
            bitrateText = formatBitrate(observed)
        } else if sourceBitrate > 0 {
            bitrateText = formatBitrate(sourceBitrate)
        } else {
            bitrateText = "Measuring…"
        }

        let currentSeconds = playback.player.currentTime().seconds
        var bufferedAhead: Double = 0
        if currentSeconds.isFinite, let ranges = currentItem?.loadedTimeRanges {
            for value in ranges {
                let range = value.timeRangeValue
                let start = range.start.seconds
                let end = start + range.duration.seconds
                if start.isFinite, end.isFinite, currentSeconds >= start - 0.5, end > currentSeconds {
                    bufferedAhead = max(bufferedAhead, end - currentSeconds)
                }
            }
        }
        let bufferHealthText: String
        if playback.isBuffering {
            bufferHealthText = String(format: "%.1fs ahead (buffering)", bufferedAhead)
        } else {
            bufferHealthText = String(format: "%.1fs ahead", bufferedAhead)
        }

        let droppedFrames = max(0, accessMetrics?.droppedFrames ?? 0)
        let stalls = max(0, accessMetrics?.stalls ?? 0)

        return TVPlaybackStats(
            playMethod: methodLabel,
            videoCodec: videoCodec,
            resolution: resolution,
            dynamicRange: dynamicRange,
            audioSummary: audioSummary,
            bitrateText: bitrateText,
            bufferHealthText: bufferHealthText,
            droppedFrames: droppedFrames,
            stalls: stalls
        )
    }

    static func formatBitrate(_ bps: Double) -> String {
        guard bps.isFinite, bps > 0 else { return "0 kbps" }
        if bps >= 1_000_000 {
            return String(format: "%.1f Mbps", bps / 1_000_000)
        }
        return String(format: "%.0f kbps", bps / 1_000)
    }
}

struct TVStatsHUDView: View {
    let stats: TVPlaybackStats?
    let loopBadge: String?
    let subtitleCue: String?
    let subtitleStyle: TVSubtitleStyle

    var body: some View {
        ZStack {
            VStack {
                HStack(alignment: .top) {
                    if let stats {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Stats for nerds")
                                .font(.system(size: 20, weight: .bold))
                                .foregroundStyle(Color.reelBlue)
                            ForEach(Array(stats.rows.enumerated()), id: \.offset) { _, row in
                                HStack(alignment: .firstTextBaseline, spacing: 14) {
                                    Text(row.0)
                                        .font(.system(size: 18, weight: .semibold))
                                        .foregroundStyle(Color.tvMuted)
                                        .frame(width: 155, alignment: .leading)
                                    Text(row.1)
                                        .font(.system(size: 18, weight: .medium, design: .monospaced))
                                        .foregroundStyle(Color.reelText)
                                        .lineLimit(1)
                                }
                            }
                        }
                        .padding(.horizontal, 22)
                        .padding(.vertical, 18)
                        .background(Color.reelBackground.opacity(0.84), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
                        .accessibilityIdentifier("statsForNerdsHUD")
                    }
                    Spacer()
                    if let loopBadge {
                        Label(loopBadge, systemImage: "repeat")
                            .font(.system(size: 20, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Color.reelText)
                            .padding(.horizontal, 20)
                            .padding(.vertical, 12)
                            .background(Color.reelBackground.opacity(0.84), in: Capsule())
                            .overlay(Capsule().strokeBorder(Color.reelBlue.opacity(0.7), lineWidth: 1.5))
                            .accessibilityIdentifier("abLoopBadge")
                    }
                }
                .padding(.top, 46)
                .padding(.horizontal, 64)

                Spacer()

                if let subtitleCue, !subtitleCue.isEmpty {
                    Text(subtitleCue)
                        .font(.system(size: subtitleStyle.size.overlayFontSize, weight: .semibold))
                        .foregroundStyle(subtitleStyle.textColor.swiftUIColor)
                        .multilineTextAlignment(.center)
                        .shadow(
                            color: subtitleStyle.edge == .none ? .clear : Color.black.opacity(0.9),
                            radius: subtitleStyle.edge == .uniform ? 2 : 4,
                            y: subtitleStyle.edge == .dropShadow ? 3 : 0
                        )
                        .padding(.horizontal, 24)
                        .padding(.vertical, 10)
                        .background(
                            Color.black.opacity(subtitleStyle.background.alpha),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                        )
                        .padding(.horizontal, 120)
                        .padding(.bottom, 96)
                        .accessibilityIdentifier("offsetSubtitleCue")
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(false)
    }
}

// MARK: - In-Player Remote Subtitle Search & Download

struct TVRemoteSubtitleOption: Decodable, Hashable, Identifiable, Sendable {
    let Id: String
    var Name: String?
    var Format: String?
    var ProviderName: String?
    var CommunityRating: Double?
    var DownloadCount: Int?
    var IsHashMatch: Bool?
    var ThreeLetterISOLanguageName: String?
    var IsHearingImpaired: Bool?
    var id: String { Id }

    var displayName: String {
        let trimmed = Name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? "Subtitle \(Id)" : trimmed
    }

    var detailLine: String {
        var parts: [String] = []
        if let provider = ProviderName, !provider.isEmpty { parts.append(provider) }
        if let format = Format, !format.isEmpty { parts.append(format.uppercased()) }
        if IsHashMatch == true { parts.append("Hash match") }
        if IsHearingImpaired == true { parts.append("SDH") }
        if let downloads = DownloadCount, downloads > 0 { parts.append("\(downloads) downloads") }
        if let rating = CommunityRating, rating > 0 { parts.append(String(format: "★ %.1f", rating)) }
        return parts.joined(separator: " · ")
    }
}

enum TVSubtitleLanguage: String, CaseIterable, Identifiable, Sendable {
    case eng, spa, fre, ger, jpn, por, ita, kor, chi, dut, pol, rus
    var id: String { rawValue }
    var label: String {
        switch self {
        case .eng: "English"
        case .spa: "Spanish"
        case .fre: "French"
        case .ger: "German"
        case .jpn: "Japanese"
        case .por: "Portuguese"
        case .ita: "Italian"
        case .kor: "Korean"
        case .chi: "Chinese"
        case .dut: "Dutch"
        case .pol: "Polish"
        case .rus: "Russian"
        }
    }
}

@MainActor @Observable final class TVRemoteSubtitleStore {
    private(set) var results: [TVRemoteSubtitleOption] = []
    private(set) var searching = false
    private(set) var downloadingID: String?
    private(set) var error: String?
    private(set) var statusMessage: String?
    var language: TVSubtitleLanguage = .eng
    @ObservationIgnored private var generation = UUID()

    func search(itemID: String, api: JellyfinAPI) async {
        let current = UUID()
        generation = current
        searching = true
        error = nil
        statusMessage = nil
        defer { if generation == current { searching = false } }

        do {
            let fetched: [TVRemoteSubtitleOption] = try await api.get("Items/\(itemID)/RemoteSearch/Subtitles/\(language.rawValue)")
            try Task.checkCancellation()
            guard generation == current else { return }
            results = fetched
            if fetched.isEmpty {
                statusMessage = "No remote subtitles found for \(language.label)."
            }
        } catch is CancellationError {
        } catch {
            if generation == current {
                self.error = error.localizedDescription
            }
        }
    }

    @discardableResult
    func download(_ option: TVRemoteSubtitleOption, itemID: String, api: JellyfinAPI) async -> Bool {
        guard downloadingID == nil else { return false }
        guard !api.isSimulatorPreview else {
            error = ReelError.previewProtected.localizedDescription
            return false
        }
        guard !option.Id.isEmpty,
              let encodedID = option.Id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            error = ReelError.invalidResponse.localizedDescription
            return false
        }
        downloadingID = option.Id
        error = nil
        statusMessage = nil
        defer { downloadingID = nil }
        do {
            _ = try await api.send(api.request("Items/\(itemID)/RemoteSearch/Subtitles/\(encodedID)", method: "POST"))
            statusMessage = "Downloaded “\(option.displayName)”. Choose it from the Subtitles menu."
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }

    func reset() {
        generation = UUID()
        results = []
        searching = false
        downloadingID = nil
        error = nil
        statusMessage = nil
    }
}

// MARK: - Player Tools Coordinator (Stats, A-B Loop, Subtitle Offset/Style/Search)

@MainActor @Observable final class TVPlayerToolsState {
    var showStats = false {
        didSet { if !showStats { stats = nil } }
    }
    private(set) var stats: TVPlaybackStats?
    private(set) var loop = TVABLoopState()
    var subtitleStyle: TVSubtitleStyle {
        didSet {
            subtitleStyle.save(defaults: defaults)
            applyStyleToCurrentItem()
        }
    }
    private(set) var subtitleOffsetSeconds: Double = 0
    private(set) var subtitleCueText: String?
    private(set) var subtitleOffsetNotice: String?
    private(set) var subtitleSearchPresented = false
    private(set) var subtitleAppearancePresented = false
    let remoteSubtitles = TVRemoteSubtitleStore()

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private weak var owner: TVCoordinator?
    @ObservationIgnored private var presentationID: UUID?
    @ObservationIgnored private var cues: [TVSubtitleCue] = []
    @ObservationIgnored private var loadedCueKey = ""
    @ObservationIgnored private var cueLoadTask: Task<Void, Never>?
    @ObservationIgnored private var accessLogTask: Task<Void, Never>?
    @ObservationIgnored private var latestAccessMetrics: TVAccessLogMetrics?
    @ObservationIgnored private var lastAccessLogPoll = Date.distantPast
    @ObservationIgnored private var lastStyledItem: ObjectIdentifier?
    @ObservationIgnored private var resumeAfterModal = false
    @ObservationIgnored private var lastLoopSeekAt = Date.distantPast

    var anyModalPresented: Bool { subtitleSearchPresented || subtitleAppearancePresented }
    var hasOverlayContent: Bool { showStats || loop.hasAnyPoint || (subtitleCueText != nil) }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        subtitleStyle = TVSubtitleStyle.load(defaults: defaults)
    }

    func bind(owner: TVCoordinator, presentationID: UUID) {
        self.owner = owner
        self.presentationID = presentationID
        applyStyleToCurrentItem()
    }

    func toggleStats() {
        showStats.toggle()
        if showStats, let owner {
            stats = TVPlaybackStats.capture(playback: owner.playback, accessMetrics: latestAccessMetrics)
            refreshAccessLog(for: owner.playback.player.currentItem)
        } else {
            accessLogTask?.cancel()
            accessLogTask = nil
            latestAccessMetrics = nil
        }
    }

    func setLoopA() {
        guard let owner else { return }
        let seconds = owner.playback.player.currentTime().seconds
        loop.setA(seconds)
    }

    func setLoopB() {
        guard let owner else { return }
        let seconds = owner.playback.player.currentTime().seconds
        loop.setB(seconds)
    }

    func clearLoop() {
        loop.clear()
    }

    func adjustSubtitleOffset(by delta: Double) {
        let next = ((subtitleOffsetSeconds + delta) * 10).rounded() / 10
        setSubtitleOffset(min(10.0, max(-10.0, next)))
    }

    func resetSubtitleOffset() {
        setSubtitleOffset(0)
    }

    func setSubtitleOffset(_ seconds: Double) {
        let clamped = min(10.0, max(-10.0, (seconds * 10).rounded() / 10))
        subtitleOffsetSeconds = clamped
        if abs(clamped) < 0.05 {
            subtitleOffsetSeconds = 0
            subtitleCueText = nil
            subtitleOffsetNotice = nil
            cueLoadTask?.cancel()
            cueLoadTask = nil
            loadedCueKey = ""
            cues = []
            restoreNativeSubtitleTrackIfNeeded()
        } else {
            loadOffsetCuesIfNeeded()
        }
    }

    func resetSubtitleStyle() {
        subtitleStyle = .default
    }

    func openSubtitleSearch() {
        guard let owner, owner.presentationID == presentationID, !subtitleSearchPresented else { return }
        subtitleAppearancePresented = false
        pauseForModal(owner: owner)
        subtitleSearchPresented = true
    }

    func closeSubtitleSearch() {
        subtitleSearchPresented = false
        resumeFromModalIfNeeded()
    }

    func openSubtitleAppearance() {
        guard let owner, owner.presentationID == presentationID, !subtitleAppearancePresented else { return }
        subtitleSearchPresented = false
        pauseForModal(owner: owner)
        subtitleAppearancePresented = true
    }

    func closeSubtitleAppearance() {
        subtitleAppearancePresented = false
        resumeFromModalIfNeeded()
    }

    func closeAnyModal() {
        if subtitleSearchPresented { closeSubtitleSearch() }
        else if subtitleAppearancePresented { closeSubtitleAppearance() }
    }

    func tick() {
        guard let owner, owner.presentationID == presentationID, owner.showingPlayer else { return }
        let playback = owner.playback
        if let item = playback.player.currentItem {
            let itemID = ObjectIdentifier(item)
            if lastStyledItem != itemID {
                lastStyledItem = itemID
                subtitleStyle.apply(to: item)
            }
        } else {
            lastStyledItem = nil
        }

        if showStats {
            stats = TVPlaybackStats.capture(playback: playback, accessMetrics: latestAccessMetrics)
            if Date().timeIntervalSince(lastAccessLogPoll) >= 1.0 {
                refreshAccessLog(for: playback.player.currentItem)
            }
        }

        let currentSeconds = playback.player.currentTime().seconds
        if playback.isPlaying, !playback.preparing, !playback.ended, !owner.changingSubtitles,
           let target = loop.loopTarget(at: currentSeconds),
           Date().timeIntervalSince(lastLoopSeekAt) > 0.6 {
            lastLoopSeekAt = Date()
            playback.seek(to: Int64(max(0, target) * ticksPerSecond))
        }

        if abs(subtitleOffsetSeconds) >= 0.05 {
            loadOffsetCuesIfNeeded()
            if !cues.isEmpty {
                let text = TVWebVTTParser.activeText(in: cues, at: currentSeconds, offsetSeconds: subtitleOffsetSeconds)
                if subtitleCueText != text { subtitleCueText = text }
            } else if subtitleCueText != nil {
                subtitleCueText = nil
            }
        } else if subtitleCueText != nil {
            subtitleCueText = nil
        }
    }

    func invalidate() {
        cueLoadTask?.cancel()
        cueLoadTask = nil
        accessLogTask?.cancel()
        accessLogTask = nil
        latestAccessMetrics = nil
        cues = []
        loadedCueKey = ""
        subtitleCueText = nil
        subtitleOffsetSeconds = 0
        subtitleOffsetNotice = nil
        loop.clear()
        showStats = false
        stats = nil
        subtitleSearchPresented = false
        subtitleAppearancePresented = false
        remoteSubtitles.reset()
        owner = nil
        presentationID = nil
    }

    private func refreshAccessLog(for item: AVPlayerItem?) {
        lastAccessLogPoll = Date()
        guard let item else { latestAccessMetrics = nil; return }
        accessLogTask?.cancel()
        accessLogTask = Task { [weak self, weak item] in
            guard let item else { return }
            let log = await item.accessLog
            guard !Task.isCancelled, let self, self.showStats else { return }
            if let event = log?.events.last {
                self.latestAccessMetrics = TVAccessLogMetrics(
                    indicatedBitrate: event.indicatedBitrate,
                    observedBitrate: event.observedBitrate,
                    droppedFrames: event.numberOfDroppedVideoFrames,
                    stalls: event.numberOfStalls
                )
            }
            if let owner = self.owner {
                self.stats = TVPlaybackStats.capture(playback: owner.playback, accessMetrics: self.latestAccessMetrics)
            }
        }
    }

    private func applyStyleToCurrentItem() {
        guard let item = owner?.playback.player.currentItem else { return }
        subtitleStyle.apply(to: item)
        lastStyledItem = ObjectIdentifier(item)
    }

    private func pauseForModal(owner: TVCoordinator) {
        if !anyModalPresented {
            resumeAfterModal = owner.playback.player.rate > 0
            owner.playback.player.pause()
            owner.playback.reportPauseState()
        }
    }

    private func resumeFromModalIfNeeded() {
        guard !anyModalPresented, resumeAfterModal, let owner,
              owner.presentationID == presentationID, !owner.playback.ended, owner.playback.error == nil else {
            resumeAfterModal = false
            return
        }
        owner.playback.player.playImmediately(atRate: owner.playback.speed)
        owner.playback.reportPauseState()
        resumeAfterModal = false
    }

    private func loadOffsetCuesIfNeeded() {
        guard let owner, let api = owner.activeAPI, let item = owner.playback.activeItem,
              let sourceID = owner.playback.currentSourceID else { return }
        let selectedIndex = owner.subtitleChoice ?? owner.playback.currentSubtitleIndex
        guard let index = selectedIndex, index >= 0 else {
            subtitleOffsetNotice = "Choose a subtitle track first to shift its timing."
            cues = []
            loadedCueKey = ""
            return
        }
        let key = "\(item.id)|\(sourceID)|\(index)"
        guard key != loadedCueKey else { return }
        loadedCueKey = key
        cues = []
        subtitleOffsetNotice = "Loading subtitle timing data…"
        cueLoadTask?.cancel()
        cueLoadTask = Task { [weak self] in
            guard let self else { return }
            do {
                let data = try await api.send(api.request("Videos/\(item.id)/\(sourceID)/Subtitles/\(index)/Stream.vtt"))
                try Task.checkCancellation()
                guard self.loadedCueKey == key else { return }
                let text = String(decoding: data, as: UTF8.self)
                let parsed = TVWebVTTParser.parse(text)
                if parsed.isEmpty {
                    self.subtitleOffsetNotice = "Timing offset isn’t available for image-based or burned-in subtitles."
                } else {
                    self.cues = parsed
                    self.subtitleOffsetNotice = nil
                    self.muteNativeLegibleTrack()
                }
            } catch is CancellationError {
            } catch {
                guard self.loadedCueKey == key else { return }
                self.subtitleOffsetNotice = "Timing offset applies to text subtitles supported by your server."
            }
        }
    }

    private func muteNativeLegibleTrack() {
        guard let playerItem = owner?.playback.player.currentItem else { return }
        Task {
            if let group = try? await playerItem.asset.loadMediaSelectionGroup(for: .legible), group.allowsEmptySelection {
                playerItem.select(nil, in: group)
            }
        }
    }

    private func restoreNativeSubtitleTrackIfNeeded() {
        guard let owner, let playerItem = owner.playback.player.currentItem else { return }
        Task {
            if let group = try? await playerItem.asset.loadMediaSelectionGroup(for: .legible),
               owner.subtitleChoice != -1,
               let first = group.defaultOption ?? group.options.first {
                playerItem.select(first, in: group)
            }
        }
    }
}

// MARK: - Modal Views (Hosted inside TVPlaybackStatus)

struct TVSubtitleSearchView: View {
    let coordinator: TVCoordinator
    let tools: TVPlayerToolsState

    private var itemID: String? { coordinator.playback.activeItem?.id }
    private var api: JellyfinAPI? { coordinator.activeAPI }

    var body: some View {
        @Bindable var store = tools.remoteSubtitles
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Search & download subtitles")
                            .font(.system(size: 50, weight: .bold))
                            .tracking(-0.6)
                            .accessibilityIdentifier("subtitleSearchTitle")
                        Text(coordinator.playback.activeItem?.title ?? "Current title")
                            .font(.system(size: 26))
                            .foregroundStyle(Color.tvMuted)
                    }
                    Spacer(minLength: 40)
                    Button("Return to playback") { tools.closeSubtitleSearch() }
                        .font(.system(size: 24, weight: .semibold))
                        .accessibilityIdentifier("closeSubtitleSearch")
                }
                .focusSection()

                HStack(spacing: 24) {
                    Menu("Language: " + store.language.label) {
                        ForEach(TVSubtitleLanguage.allCases) { lang in
                            Button(lang.label) {
                                store.language = lang
                                triggerSearch()
                            }
                        }
                    }
                    .accessibilityIdentifier("subtitleSearchLanguage")

                    Button(store.searching ? "Searching…" : "Search") {
                        triggerSearch()
                    }
                    .disabled(store.searching || itemID == nil || api == nil)
                    .accessibilityIdentifier("runSubtitleSearch")
                }
                .font(.system(size: 24, weight: .semibold))
                .focusSection()

                if api?.isSimulatorPreview == true {
                    Label("Downloading subtitles is disabled on real servers in simulator preview.", systemImage: "lock")
                        .font(.system(size: 23))
                        .foregroundStyle(Color.tvMuted)
                        .accessibilityIdentifier("subtitleSearchPreviewGuard")
                }

                if let error = store.error {
                    Text(error)
                        .font(.system(size: 24))
                        .foregroundStyle(.orange)
                        .accessibilityIdentifier("subtitleSearchError")
                }

                if let status = store.statusMessage {
                    Text(status)
                        .font(.system(size: 24, weight: .medium))
                        .foregroundStyle(Color.reelBlue)
                        .accessibilityIdentifier("subtitleSearchStatus")
                }

                if store.searching {
                    HStack(spacing: 18) {
                        ProgressView()
                        Text("Searching subtitle providers…")
                            .font(.system(size: 25))
                            .foregroundStyle(Color.tvMuted)
                    }
                } else {
                    ForEach(store.results) { option in
                        HStack(spacing: 28) {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(option.displayName)
                                    .font(.system(size: 27, weight: .semibold))
                                    .lineLimit(2)
                                if !option.detailLine.isEmpty {
                                    Text(option.detailLine)
                                        .font(.system(size: 21))
                                        .foregroundStyle(Color.tvMuted)
                                        .lineLimit(1)
                                }
                            }
                            Spacer(minLength: 24)
                            Button(store.downloadingID == option.Id ? "Downloading…" : "Download") {
                                guard let itemID, let api else { return }
                                Task {
                                    if await store.download(option, itemID: itemID, api: api) {
                                        coordinator.loadSubtitleMetadata(force: true)
                                    }
                                }
                            }
                            .font(.system(size: 23, weight: .semibold))
                            .disabled(store.downloadingID != nil || api?.isSimulatorPreview == true)
                            .accessibilityIdentifier("downloadSubtitle-" + option.Id)
                        }
                        .padding(.horizontal, 28)
                        .padding(.vertical, 22)
                        .background(Color.reelSurface, in: RoundedRectangle(cornerRadius: TVLayout.artworkRadius, style: .continuous))
                        .focusSection()
                    }
                }
            }
            .padding(.horizontal, TVLayout.margin)
            .padding(.vertical, 60)
        }
        .scrollClipDisabled()
        .ignoresSafeArea(edges: .horizontal)
        .background(Color.reelBackground.opacity(0.96))
        .onAppear {
            if store.results.isEmpty && !store.searching {
                triggerSearch()
            }
        }
        .onExitCommand { tools.closeSubtitleSearch() }
    }

    private func triggerSearch() {
        guard let itemID, let api else { return }
        Task { await tools.remoteSubtitles.search(itemID: itemID, api: api) }
    }
}

struct TVSubtitleAppearanceView: View {
    let tools: TVPlayerToolsState

    private var offsetLabel: String {
        let value = tools.subtitleOffsetSeconds
        if abs(value) < 0.05 { return "0.0s (in sync)" }
        return String(format: "%+.1fs", value)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 36) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Subtitle timing & style")
                            .font(.system(size: 50, weight: .bold))
                            .tracking(-0.6)
                            .accessibilityIdentifier("subtitleAppearanceTitle")
                        Text("Adjust subtitle sync and appearance for playback on this Apple TV.")
                            .font(.system(size: 26))
                            .foregroundStyle(Color.tvMuted)
                    }
                    Spacer(minLength: 40)
                    Button("Return to playback") { tools.closeSubtitleAppearance() }
                        .font(.system(size: 24, weight: .semibold))
                        .accessibilityIdentifier("closeSubtitleAppearance")
                }
                .focusSection()

                // Timing offset controls
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 24) {
                        Text("Timing offset")
                            .font(.system(size: 30, weight: .bold))
                        Text(offsetLabel)
                            .font(.system(size: 28, weight: .semibold, design: .monospaced))
                            .foregroundStyle(abs(tools.subtitleOffsetSeconds) < 0.05 ? Color.tvMuted : Color.reelBlue)
                            .accessibilityIdentifier("subtitleOffsetValue")
                    }
                    HStack(spacing: 20) {
                        Button("-0.5s") { tools.adjustSubtitleOffset(by: -0.5) }.accessibilityIdentifier("subtitleOffsetMinusHalf")
                        Button("-0.1s") { tools.adjustSubtitleOffset(by: -0.1) }.accessibilityIdentifier("subtitleOffsetMinusTenth")
                        Button("Reset 0.0s") { tools.resetSubtitleOffset() }
                            .disabled(abs(tools.subtitleOffsetSeconds) < 0.05)
                            .accessibilityIdentifier("subtitleOffsetReset")
                        Button("+0.1s") { tools.adjustSubtitleOffset(by: 0.1) }.accessibilityIdentifier("subtitleOffsetPlusTenth")
                        Button("+0.5s") { tools.adjustSubtitleOffset(by: 0.5) }.accessibilityIdentifier("subtitleOffsetPlusHalf")
                    }
                    .font(.system(size: 24, weight: .semibold))
                    .focusSection()

                    if let notice = tools.subtitleOffsetNotice {
                        Text(notice)
                            .font(.system(size: 22))
                            .foregroundStyle(Color.tvMuted)
                    }
                }
                .padding(28)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.reelSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                // Style controls
                VStack(alignment: .leading, spacing: 24) {
                    HStack {
                        Text("Appearance")
                            .font(.system(size: 30, weight: .bold))
                        Spacer()
                        Button("Reset style") { tools.resetSubtitleStyle() }
                            .disabled(tools.subtitleStyle.isDefault)
                            .font(.system(size: 22, weight: .semibold))
                            .accessibilityIdentifier("resetSubtitleStyle")
                    }
                    .focusSection()

                    styleRow("Text size") {
                        ForEach(TVSubtitleStyle.Size.allCases) { option in
                            Button(option.label) { tools.subtitleStyle.size = option }
                                .buttonStyle(TVChipStyle(selected: tools.subtitleStyle.size == option))
                                .accessibilityIdentifier("subtitleSize-" + option.rawValue)
                        }
                    }

                    styleRow("Text color") {
                        ForEach(TVSubtitleStyle.TextColor.allCases) { option in
                            Button(option.label) { tools.subtitleStyle.textColor = option }
                                .buttonStyle(TVChipStyle(selected: tools.subtitleStyle.textColor == option))
                                .accessibilityIdentifier("subtitleColor-" + option.rawValue)
                        }
                    }

                    styleRow("Background") {
                        ForEach(TVSubtitleStyle.Background.allCases) { option in
                            Button(option.label) { tools.subtitleStyle.background = option }
                                .buttonStyle(TVChipStyle(selected: tools.subtitleStyle.background == option))
                                .accessibilityIdentifier("subtitleBackground-" + option.rawValue)
                        }
                    }

                    styleRow("Edge style") {
                        ForEach(TVSubtitleStyle.Edge.allCases) { option in
                            Button(option.label) { tools.subtitleStyle.edge = option }
                                .buttonStyle(TVChipStyle(selected: tools.subtitleStyle.edge == option))
                                .accessibilityIdentifier("subtitleEdge-" + option.rawValue)
                        }
                    }

                    // Live preview
                    HStack {
                        Spacer()
                        Text("Sample subtitle line for preview")
                            .font(.system(size: tools.subtitleStyle.size.overlayFontSize, weight: .semibold))
                            .foregroundStyle(tools.subtitleStyle.textColor.swiftUIColor)
                            .shadow(
                                color: tools.subtitleStyle.edge == .none ? .clear : Color.black.opacity(0.9),
                                radius: tools.subtitleStyle.edge == .uniform ? 2 : 4,
                                y: tools.subtitleStyle.edge == .dropShadow ? 3 : 0
                            )
                            .padding(.horizontal, 24)
                            .padding(.vertical, 12)
                            .background(
                                Color.black.opacity(tools.subtitleStyle.background.alpha),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                            )
                        Spacer()
                    }
                    .padding(.vertical, 18)
                    .background(Color.reelBackground.opacity(0.7), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .padding(28)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.reelSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .padding(.horizontal, TVLayout.margin)
            .padding(.vertical, 60)
        }
        .scrollClipDisabled()
        .ignoresSafeArea(edges: .horizontal)
        .background(Color.reelBackground.opacity(0.96))
        .onExitCommand { tools.closeSubtitleAppearance() }
    }

    private func styleRow<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(label)
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(Color.tvMuted)
            HStack(spacing: 18) {
                content()
            }
            .font(.system(size: 22, weight: .semibold))
            .focusSection()
        }
    }
}
