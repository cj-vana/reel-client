import AVFoundation
import CoreMedia
import Foundation
import Observation
#if os(iOS)
import MediaPlayer
import UIKit
#endif

// MARK: - Gesture routing & scrubber geometry

/// Deterministic gesture classification and scrubber geometry math for the iOS video player.
enum PlayerGestureRouter {
    enum TapZone: Equatable, Sendable {
        case left, center, right
    }

    enum DragIntent: Equatable, Sendable {
        case brightness, volume, dismiss, ignored
    }

    struct PreviewGeometry: Equatable, Sendable {
        let previewWidth: CGFloat
        let thumbnailWidth: CGFloat
        let thumbnailHeight: CGFloat
        let offsetX: CGFloat
    }

    static let edgeSwipeZoneRatio: CGFloat = 0.28
    static let doubleTapSideRatio: CGFloat = 0.32
    static let minimumDragDistance: CGFloat = 12
    static let verticalSlopeRatio: CGFloat = 1.35

    static func classifyTap(x: CGFloat, width: CGFloat) -> TapZone {
        guard width > 0 else { return .center }
        let ratio = x / width
        if ratio < doubleTapSideRatio { return .left }
        if ratio > 1 - doubleTapSideRatio { return .right }
        return .center
    }

    /// Locks one intent per drag gesture once movement crosses the dead zone.
    /// Returns nil while still inside the dead zone so minor jitter does not lock an axis.
    static func classifyDrag(
        startX: CGFloat,
        width: CGFloat,
        translation: CGSize,
        isTabletop: Bool,
        isLocked: Bool,
        isScrubbing: Bool,
        isHoldingSpeed: Bool,
        isSheetShown: Bool
    ) -> DragIntent? {
        let distance = hypot(translation.width, translation.height)
        guard distance >= minimumDragDistance else { return nil }
        guard !isLocked, !isScrubbing, !isHoldingSpeed, !isSheetShown else { return .ignored }
        let absX = abs(translation.width)
        let absY = abs(translation.height)
        guard absY >= absX * verticalSlopeRatio else { return .ignored }
        guard width > 0 else { return .ignored }
        let ratio = startX / width
        if !isTabletop, ratio < edgeSwipeZoneRatio {
            return .brightness
        }
        if !isTabletop, ratio > 1 - edgeSwipeZoneRatio {
            return .volume
        }
        if !isTabletop, translation.height > 0 {
            return .dismiss
        }
        return .ignored
    }

    /// Adjusts a 0...1 level from a vertical drag delta (dragging upward increases the value).
    static func adjustNormalizedValue(initial: Float, verticalDelta: CGFloat, travelHeight: CGFloat) -> Float {
        let range = max(160, travelHeight * 0.55)
        let delta = Float(-verticalDelta / range)
        return min(1, max(0, initial + delta))
    }

    static func dismissOffset(for translationY: CGFloat) -> CGFloat {
        max(0, translationY * 0.65)
    }

    static func shouldDismiss(translationY: CGFloat, predictedEndY: CGFloat) -> Bool {
        translationY > 115 || predictedEndY > 220
    }

    /// Computes a thumb-tracking preview card width and horizontal offset that stays inside narrow
    /// tracks (such as an iPhone Duo outer screen) as well as wide landscape and iPad tracks.
    static func previewGeometry(
        trackWidth: CGFloat,
        fraction: Double,
        knobInset: CGFloat = 12,
        maxPreviewWidth: CGFloat = 208
    ) -> PreviewGeometry {
        let clampedFraction = min(1, max(0, fraction.isFinite ? fraction : 0))
        let safeTrack = max(0, trackWidth)
        let previewWidth: CGFloat
        if safeTrack <= 0 {
            previewWidth = maxPreviewWidth
        } else {
            previewWidth = min(maxPreviewWidth, max(144, safeTrack - 8))
        }
        let thumbWidth = max(128, previewWidth - 16)
        let thumbHeight = (thumbWidth * 9 / 16).rounded()
        guard safeTrack > previewWidth else {
            return PreviewGeometry(
                previewWidth: previewWidth,
                thumbnailWidth: thumbWidth,
                thumbnailHeight: thumbHeight,
                offsetX: (safeTrack - previewWidth) / 2
            )
        }
        let usableInset = min(knobInset, safeTrack * 0.25)
        let usableWidth = max(1, safeTrack - usableInset * 2)
        let thumbCenterX = usableInset + usableWidth * CGFloat(clampedFraction)
        let minCenter = previewWidth / 2
        let maxCenter = safeTrack - previewWidth / 2
        let clampedCenter = min(maxCenter, max(minCenter, thumbCenterX))
        return PreviewGeometry(
            previewWidth: previewWidth,
            thumbnailWidth: thumbWidth,
            thumbnailHeight: thumbHeight,
            offsetX: clampedCenter - previewWidth / 2
        )
    }
}

// MARK: - Screen brightness & system volume helpers (iOS)

#if os(iOS)
/// Safely reads and adjusts screen brightness via the active foreground window scene.
@MainActor enum ScreenBrightnessController {
    private static var fallbackLevel: Float = 0.5

    static func currentBrightness() -> Float {
        if let screen = activeScreen() {
            let value = Float(screen.brightness)
            if value.isFinite {
                let clamped = min(1, max(0, value))
                fallbackLevel = clamped
                return clamped
            }
        }
        return fallbackLevel
    }

    static func setBrightness(_ level: Float) {
        let clamped = min(1, max(0, level.isFinite ? level : fallbackLevel))
        fallbackLevel = clamped
        if let screen = activeScreen() {
            screen.brightness = CGFloat(clamped)
        }
    }

    private static func activeScreen() -> UIScreen? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return (scenes.first { $0.activationState == .foregroundActive } ?? scenes.first)?.screen
    }
}

/// Drives system media volume through a hidden MPVolumeView slider when hardware output supports it,
/// and falls back cleanly on simulator or headless test runs.
@MainActor final class SystemVolumeController {
    private weak var volumeSlider: UISlider?
    private var fallbackLevel: Float = 0.5

    func attach(_ volumeView: MPVolumeView) {
        volumeSlider = volumeView.subviews.compactMap { $0 as? UISlider }.first
    }

    func currentVolume() -> Float {
        let sessionVolume = AVAudioSession.sharedInstance().outputVolume
        if sessionVolume.isFinite && sessionVolume >= 0 && sessionVolume <= 1 {
            fallbackLevel = sessionVolume
            return sessionVolume
        }
        if let slider = volumeSlider {
            fallbackLevel = slider.value
            return slider.value
        }
        return fallbackLevel
    }

    func setVolume(_ level: Float) {
        let clamped = min(1, max(0, level.isFinite ? level : fallbackLevel))
        fallbackLevel = clamped
        guard let slider = volumeSlider else { return }
        slider.setValue(clamped, animated: false)
        slider.sendActions(for: .valueChanged)
    }
}
#endif

// MARK: - Subtitle timing offset & styling

enum SubtitleFontWeightOption: String, Codable, CaseIterable, Identifiable, Sendable {
    case regular, semibold, bold
    var id: String { rawValue }
    var label: String {
        switch self {
        case .regular: "Regular"
        case .semibold: "Medium"
        case .bold: "Bold"
        }
    }
    var usesBoldStyle: Bool { self != .regular }
}

struct SubtitleStylePreferences: Codable, Equatable, Sendable {
    static let storageKey = "reel.subtitleStyle.v1"
    static let sizeChoices = [75, 100, 125, 150, 175, 200]
    static let backgroundOpacityChoices: [Double] = [0.0, 0.35, 0.65, 0.85]
    /// -1 = lower, 0 = default, 1 = higher, 2 = upper
    static let verticalPositionChoices = [-1, 0, 1, 2]

    var sizePercent: Int = 100
    var fontWeight: SubtitleFontWeightOption = .regular
    var backgroundOpacity: Double = 0.65
    var verticalStep: Int = 0
    var customEnabled: Bool = false

    static let systemDefault = SubtitleStylePreferences()

    func validated() -> Self {
        var copy = self
        copy.sizePercent = min(200, max(75, sizePercent))
        copy.backgroundOpacity = backgroundOpacity.isFinite ? min(1, max(0, backgroundOpacity)) : 0.65
        copy.verticalStep = min(2, max(-1, verticalStep))
        return copy
    }

    var isSystemDefault: Bool {
        !customEnabled
            && sizePercent == Self.systemDefault.sizePercent
            && fontWeight == Self.systemDefault.fontWeight
            && abs(backgroundOpacity - Self.systemDefault.backgroundOpacity) < 0.001
            && verticalStep == Self.systemDefault.verticalStep
    }

    /// Vertical anchor percentage from top of video (100 = bottom edge).
    var linePositionFromTopPercent: Double {
        min(96, max(54, 88 - Double(verticalStep) * 7))
    }

    var backgroundLabel: String {
        switch backgroundOpacity {
        case ..<0.05: "None"
        case ..<0.5: "Light"
        case ..<0.75: "Medium"
        default: "Dark"
        }
    }

    var verticalPositionLabel: String {
        switch verticalStep {
        case ..<0: "Lower"
        case 0: "Default"
        case 1: "Higher"
        default: "Top"
        }
    }

    /// Builds AVFoundation text style rules for native captions, or nil when system defaults apply.
    func textStyleRules() -> [AVTextStyleRule]? {
        let valid = validated()
        guard !valid.isSystemDefault else { return nil }
        var attributes: [String: Any] = [
            kCMTextMarkupAttribute_RelativeFontSize as String: Double(valid.sizePercent),
            kCMTextMarkupAttribute_BoldStyle as String: valid.fontWeight.usesBoldStyle,
            kCMTextMarkupAttribute_ForegroundColorARGB as String: [1.0, 1.0, 1.0, 1.0],
            kCMTextMarkupAttribute_GenericFontFamilyName as String: kCMTextMarkupGenericFontName_SansSerif as String,
            kCMTextMarkupAttribute_OrthogonalLinePositionPercentageRelativeToWritingDirection as String: valid.linePositionFromTopPercent,
        ]
        if valid.backgroundOpacity <= 0.01 {
            attributes[kCMTextMarkupAttribute_BackgroundColorARGB as String] = [0.0, 0.0, 0.0, 0.0]
            attributes[kCMTextMarkupAttribute_CharacterBackgroundColorARGB as String] = [0.0, 0.0, 0.0, 0.0]
            attributes[kCMTextMarkupAttribute_CharacterEdgeStyle as String] = kCMTextMarkupCharacterEdgeStyle_DropShadow as String
        } else {
            attributes[kCMTextMarkupAttribute_BackgroundColorARGB as String] = [valid.backgroundOpacity, 0.0, 0.0, 0.0]
            attributes[kCMTextMarkupAttribute_CharacterBackgroundColorARGB as String] = [0.0, 0.0, 0.0, 0.0]
            attributes[kCMTextMarkupAttribute_CharacterEdgeStyle as String] = kCMTextMarkupCharacterEdgeStyle_None as String
        }
        guard let rule = AVTextStyleRule(textMarkupAttributes: attributes) else { return nil }
        return [rule]
    }

    static func load(from defaults: UserDefaults = .standard) -> Self {
        guard let data = defaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode(Self.self, from: data) else { return .systemDefault }
        return decoded.validated()
    }

    func save(to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(validated()) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }
}

/// Clamps, steps, and formats real-time subtitle timing offset in tenths of a second.
enum SubtitleTimingOffset {
    static let minimum: Double = -10.0
    static let maximum: Double = 10.0

    static func clamp(_ seconds: Double) -> Double {
        guard seconds.isFinite else { return 0 }
        let rounded = (min(maximum, max(minimum, seconds)) * 10).rounded() / 10
        return abs(rounded) < 0.05 ? 0 : rounded
    }

    static func stepped(_ current: Double, by delta: Double) -> Double {
        clamp(current + delta)
    }

    static func formatted(_ seconds: Double) -> String {
        let value = clamp(seconds)
        if value == 0 { return "0.0s" }
        let prefix = value > 0 ? "+" : "−"
        return String(format: "%@%.1fs", prefix, abs(value))
    }
}

struct SubtitleCue: Equatable, Sendable {
    let start: Double
    let end: Double
    let text: String
}

/// Lightweight WebVTT and SRT cue parser for real-time subtitle timing shifts.
enum WebVTTParser {
    private static let tagRegex = try? NSRegularExpression(pattern: "<[^>]+>")

    static func parse(_ raw: String) -> [SubtitleCue] {
        let normalized = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let blocks = normalized.components(separatedBy: "\n\n")
        var cues: [SubtitleCue] = []
        cues.reserveCapacity(min(blocks.count, 4096))
        for block in blocks {
            let lines = block
                .split(separator: "\n", omittingEmptySubsequences: false)
                .map { String($0).trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            guard !lines.isEmpty else { continue }
            let first = lines[0]
            if first.hasPrefix("WEBVTT") || first.hasPrefix("NOTE") || first.hasPrefix("STYLE") || first.hasPrefix("REGION") {
                continue
            }
            guard let timingIndex = lines.firstIndex(where: { $0.contains("-->") }) else { continue }
            guard let (start, end) = parseTimingLine(lines[timingIndex]), end > start else { continue }
            let bodyLines = lines.dropFirst(timingIndex + 1)
            let joined = bodyLines.joined(separator: "\n")
            let cleaned = stripTagsAndDecodeEntities(joined).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else { continue }
            cues.append(SubtitleCue(start: start, end: end, text: cleaned))
        }
        return cues.sorted { $0.start < $1.start }
    }

    static func activeText(in cues: [SubtitleCue], at playbackSeconds: Double, offsetSeconds: Double) -> String? {
        guard !cues.isEmpty, playbackSeconds.isFinite else { return nil }
        let lookup = playbackSeconds - SubtitleTimingOffset.clamp(offsetSeconds)
        guard lookup >= 0 else { return nil }
        var lines: [String] = []
        for cue in cues {
            if cue.start > lookup { break }
            if cue.end > lookup {
                lines.append(cue.text)
            }
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    static func isTextSubtitleCodec(_ codec: String?) -> Bool {
        guard let codec = codec?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !codec.isEmpty else { return true }
        let bitmapCodecs: Set<String> = ["pgssub", "hdmv_pgs_subtitle", "dvdsub", "dvd_subtitle", "dvbsub", "dvb_subtitle", "vobsub", "xsub"]
        return !bitmapCodecs.contains(codec)
    }

    private static func parseTimingLine(_ line: String) -> (Double, Double)? {
        let parts = line.components(separatedBy: "-->")
        guard parts.count == 2 else { return nil }
        let startRaw = parts[0].trimmingCharacters(in: .whitespaces)
        let endRaw = parts[1].trimmingCharacters(in: .whitespaces).split(separator: " ").first.map(String.init) ?? ""
        guard let start = parseTimestamp(startRaw), let end = parseTimestamp(endRaw) else { return nil }
        return (start, end)
    }

    static func parseTimestamp(_ raw: String) -> Double? {
        let fixed = raw.replacingOccurrences(of: ",", with: ".")
        let components = fixed.split(separator: ":")
        guard components.count == 2 || components.count == 3 else { return nil }
        if components.count == 3 {
            guard let hours = Double(components[0]), let minutes = Double(components[1]), let seconds = Double(components[2]),
                  hours >= 0, minutes >= 0, seconds >= 0 else { return nil }
            return hours * 3600 + minutes * 60 + seconds
        }
        guard let minutes = Double(components[0]), let seconds = Double(components[1]),
              minutes >= 0, seconds >= 0 else { return nil }
        return minutes * 60 + seconds
    }

    private static func stripTagsAndDecodeEntities(_ input: String) -> String {
        var text = input
        if let regex = tagRegex {
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            text = regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: "")
        }
        return text
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "’")
            .replacingOccurrences(of: "&apos;", with: "’")
    }
}

@MainActor @Observable final class SubtitleCueLoader {
    private(set) var cues: [SubtitleCue] = []
    private(set) var loading = false
    private(set) var unavailableReason: String?
    @ObservationIgnored private var loadedKey: String?
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var activeTask: Task<Void, Never>?

    func reset() {
        generation = UUID()
        activeTask?.cancel()
        activeTask = nil
        cues = []
        loading = false
        unavailableReason = nil
        loadedKey = nil
    }

    func loadIfNeeded(itemID: String, mediaSourceID: String?, subtitleIndex: Int?, codec: String?, api: JellyfinAPI?) {
        guard let api, let mediaSourceID, !mediaSourceID.isEmpty, let subtitleIndex, subtitleIndex >= 0 else {
            reset()
            unavailableReason = "Choose a text subtitle track to adjust timing."
            return
        }
        guard WebVTTParser.isTextSubtitleCodec(codec) else {
            reset()
            unavailableReason = "Image subtitles can’t be shifted in real time."
            return
        }
        let key = "\(api.server.absoluteString)|\(itemID)|\(mediaSourceID)|\(subtitleIndex)"
        if loadedKey == key, !cues.isEmpty { return }
        activeTask?.cancel()
        let current = UUID()
        generation = current
        loading = true
        unavailableReason = nil
        activeTask = Task { [weak self] in
            guard let self else { return }
            defer { if self.generation == current { self.loading = false } }
            let paths = [
                "Videos/\(itemID)/\(mediaSourceID)/Subtitles/\(subtitleIndex)/0/Stream.vtt",
                "Videos/\(itemID)/\(mediaSourceID)/Subtitles/\(subtitleIndex)/Stream.vtt",
            ]
            for path in paths {
                do {
                    var req = api.request(path)
                    req.setValue("text/vtt, text/plain;q=0.9, */*;q=0.5", forHTTPHeaderField: "Accept")
                    let data = try await api.send(req)
                    try Task.checkCancellation()
                    guard self.generation == current, data.count <= 8 * 1024 * 1024 else { return }
                    let parsed = await Task.detached(priority: .userInitiated) { () -> [SubtitleCue] in
                        let raw = String(decoding: data, as: UTF8.self)
                        return WebVTTParser.parse(raw)
                    }.value
                    try Task.checkCancellation()
                    guard self.generation == current else { return }
                    if !parsed.isEmpty {
                        self.cues = parsed
                        self.loadedKey = key
                        self.unavailableReason = nil
                        return
                    }
                } catch is CancellationError {
                    return
                } catch {
                    continue
                }
            }
            if self.generation == current {
                self.cues = []
                self.loadedKey = nil
                self.unavailableReason = "Timed text cues couldn’t be loaded for this subtitle track."
            }
        }
    }
}

// MARK: - In-player remote subtitle search & download

struct RemoteSubtitleOption: Decodable, Identifiable, Equatable, Sendable {
    let Id: String?
    let Name: String?
    let ProviderName: String?
    let Format: String?
    let ThreeLetterISOLanguageName: String?
    let DownloadCount: Int?
    let CommunityRating: Double?
    let IsHashMatch: Bool?
    let IsHearingImpaired: Bool?

    var id: String {
        if let Id, !Id.isEmpty { return Id }
        return "\(ProviderName ?? "")|\(Name ?? "")|\(Format ?? "")"
    }

    var displayTitle: String {
        let trimmed = Name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? "Subtitle file" : trimmed
    }

    var detailLine: String {
        var parts: [String] = []
        if let provider = ProviderName?.trimmingCharacters(in: .whitespacesAndNewlines), !provider.isEmpty {
            parts.append(provider)
        }
        if let format = Format?.trimmingCharacters(in: .whitespacesAndNewlines), !format.isEmpty {
            parts.append(format.uppercased())
        }
        if let count = DownloadCount, count > 0 {
            parts.append("\(count) downloads")
        }
        if let rating = CommunityRating, rating > 0 {
            parts.append(String(format: "%.1f★", rating))
        }
        return parts.joined(separator: " · ")
    }
}

struct SubtitleLanguageOption: Identifiable, Hashable, Sendable {
    let code: String
    let name: String
    var id: String { code }

    static let common: [SubtitleLanguageOption] = [
        .init(code: "eng", name: "English"),
        .init(code: "spa", name: "Spanish"),
        .init(code: "fre", name: "French"),
        .init(code: "ger", name: "German"),
        .init(code: "ita", name: "Italian"),
        .init(code: "por", name: "Portuguese"),
        .init(code: "jpn", name: "Japanese"),
        .init(code: "kor", name: "Korean"),
        .init(code: "chi", name: "Chinese"),
        .init(code: "dut", name: "Dutch"),
        .init(code: "pol", name: "Polish"),
        .init(code: "swe", name: "Swedish"),
        .init(code: "ara", name: "Arabic"),
        .init(code: "rus", name: "Russian"),
    ]
}

enum SubtitleSearchService {
    /// Sanitizes an ISO-639 language code so path components remain strictly alphanumeric.
    static func sanitizeLanguageCode(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard (2...3).contains(trimmed.count), trimmed.allSatisfy({ $0.isASCII && $0.isLetter }) else { return "eng" }
        return trimmed
    }

    /// Rejects path traversal, separators, query characters, or control characters in remote IDs.
    static func sanitizePathComponent(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.utf8.count <= 256 else { return nil }
        guard !trimmed.contains("/"), !trimmed.contains("\\"), !trimmed.contains(".."),
              !trimmed.contains("?"), !trimmed.contains("#"), !trimmed.contains("%") else { return nil }
        guard trimmed.unicodeScalars.allSatisfy({ $0.value >= 33 && $0.value != 127 }) else { return nil }
        return trimmed
    }

    static func sortResults(_ options: [RemoteSubtitleOption]) -> [RemoteSubtitleOption] {
        options.sorted { lhs, rhs in
            let leftHash = lhs.IsHashMatch == true
            let rightHash = rhs.IsHashMatch == true
            if leftHash != rightHash { return leftHash }
            let leftDownloads = lhs.DownloadCount ?? 0
            let rightDownloads = rhs.DownloadCount ?? 0
            if leftDownloads != rightDownloads { return leftDownloads > rightDownloads }
            return (lhs.CommunityRating ?? 0) > (rhs.CommunityRating ?? 0)
        }
    }

    static func search(itemID: String, language: String, api: JellyfinAPI) async throws -> [RemoteSubtitleOption] {
        guard let cleanItem = sanitizePathComponent(itemID) else { throw ReelError.invalidResponse }
        let lang = sanitizeLanguageCode(language)
        let results: [RemoteSubtitleOption] = try await api.get("Items/\(cleanItem)/RemoteSearch/Subtitles/\(lang)")
        return sortResults(results)
    }

    static func download(itemID: String, subtitleID: String, api: JellyfinAPI) async throws {
        guard !api.isSimulatorPreview else { throw ReelError.previewProtected }
        guard let cleanItem = sanitizePathComponent(itemID),
              let cleanSub = sanitizePathComponent(subtitleID) else {
            throw ReelError.invalidResponse
        }
        let req = api.request("Items/\(cleanItem)/RemoteSearch/Subtitles/\(cleanSub)", method: "POST")
        _ = try await api.send(req)
    }
}

// MARK: - A-B Loop

struct ABLoopState: Equatable, Sendable {
    var pointA: Double?
    var pointB: Double?

    var isActive: Bool { pointA != nil && pointB != nil }

    mutating func setA(_ seconds: Double) {
        guard seconds.isFinite else { return }
        let clamped = max(0, seconds)
        pointA = clamped
        if let b = pointB, b <= clamped + 0.5 {
            pointB = nil
        }
    }

    mutating func setB(_ seconds: Double) {
        guard seconds.isFinite else { return }
        let clamped = max(0, seconds)
        guard let a = pointA else {
            pointA = clamped
            return
        }
        if clamped >= a + 0.5 {
            pointB = clamped
        } else if a >= clamped + 0.5 {
            pointA = clamped
            pointB = a
        }
    }

    mutating func clear() {
        pointA = nil
        pointB = nil
    }

    /// Returns point A when playback reaches or passes point B, otherwise nil.
    func loopTarget(at currentSeconds: Double) -> Double? {
        guard let a = pointA, let b = pointB, currentSeconds.isFinite, b > a + 0.25 else { return nil }
        return currentSeconds >= b - 0.08 ? a : nil
    }

    func normalizedRange(duration: Double) -> ClosedRange<Double>? {
        guard let a = pointA, let b = pointB, duration.isFinite, duration > 0, b > a else { return nil }
        let lower = min(1, max(0, a / duration))
        let upper = min(1, max(lower, b / duration))
        return lower...upper
    }
}

// MARK: - Per-show intro skip memory

/// Remembers series for which the user chose to always skip intros, scoped per account.
final class SeriesIntroSkipMemory: @unchecked Sendable {
    static let shared = SeriesIntroSkipMemory(defaults: .standard)
    static let storageKey = "reel.seriesIntroSkip.v1"

    private let defaults: UserDefaults
    private let lock = NSLock()
    private var entries: Set<String>

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let saved = defaults.stringArray(forKey: Self.storageKey) ?? []
        entries = Set(saved.filter { !$0.isEmpty })
    }

    static func key(accountID: String, seriesID: String) -> String {
        accountID + "|" + seriesID
    }

    func shouldAlwaysSkipIntro(accountID: String, seriesID: String) -> Bool {
        guard !accountID.isEmpty, !seriesID.isEmpty else { return false }
        let lookup = Self.key(accountID: accountID, seriesID: seriesID)
        return lock.withLock { entries.contains(lookup) }
    }

    func setAlwaysSkipIntro(_ enabled: Bool, accountID: String, seriesID: String) {
        guard !accountID.isEmpty, !seriesID.isEmpty else { return }
        let entry = Self.key(accountID: accountID, seriesID: seriesID)
        lock.withLock {
            if enabled {
                entries.insert(entry)
            } else {
                entries.remove(entry)
            }
            defaults.set(Array(entries).sorted(), forKey: Self.storageKey)
        }
    }

    func forget(accountID: String) {
        guard !accountID.isEmpty else { return }
        let prefix = accountID + "|"
        lock.withLock {
            entries = entries.filter { !$0.hasPrefix(prefix) }
            defaults.set(Array(entries).sorted(), forKey: Self.storageKey)
        }
    }
}

// MARK: - Colored timeline segment regions

struct TimelineSegmentMarker: Identifiable, Equatable, Sendable {
    enum Kind: String, Equatable, Sendable {
        case intro, outro, recap, preview, commercial, other
    }

    let id: String
    let kind: Kind
    let startFraction: Double
    let endFraction: Double

    static func markers(from segments: [MediaSegment], duration: Double) -> [TimelineSegmentMarker] {
        guard duration.isFinite, duration > 0 else { return [] }
        return segments.compactMap { segment in
            let startSeconds = Double(segment.StartTicks) / ticksPerSecond
            let endSeconds = Double(segment.EndTicks) / ticksPerSecond
            guard startSeconds.isFinite, endSeconds.isFinite, endSeconds > startSeconds else { return nil }
            let lower = min(1, max(0, startSeconds / duration))
            let upper = min(1, max(lower, endSeconds / duration))
            guard upper - lower >= 0.002 else { return nil }
            let kind: Kind
            switch segment.Type {
            case "Intro": kind = .intro
            case "Outro": kind = .outro
            case "Recap": kind = .recap
            case "Preview": kind = .preview
            case "Commercial": kind = .commercial
            default: kind = .other
            }
            return TimelineSegmentMarker(id: segment.id, kind: kind, startFraction: lower, endFraction: upper)
        }
    }
}

// MARK: - Live Stats for Nerds

struct PlayerStatsSnapshot: Equatable, Sendable {
    let playMethod: String
    let videoCodec: String
    let resolution: String
    let dynamicRange: String
    let audioSummary: String
    let bitrateSummary: String
    let bufferAheadSeconds: Double
    let droppedFrames: Int
    let stalls: Int
    let playbackRate: Float
    let dialogueBoost: Bool
    let backgroundAudio: Bool

    static func bufferAhead(currentTime: Double, loadedRanges: [(start: Double, duration: Double)]) -> Double {
        guard currentTime.isFinite, currentTime >= 0 else { return 0 }
        var ahead: Double = 0
        for range in loadedRanges where range.start.isFinite && range.duration.isFinite && range.duration > 0 {
            let end = range.start + range.duration
            if range.start <= currentTime + 0.5 && end > currentTime {
                ahead = max(ahead, end - currentTime)
            }
        }
        return ahead
    }

    static func formatBitrate(_ bitsPerSecond: Double) -> String {
        guard bitsPerSecond.isFinite, bitsPerSecond > 0 else { return "Measuring…" }
        if bitsPerSecond >= 1_000_000 {
            return String(format: "%.1f Mbps", bitsPerSecond / 1_000_000)
        }
        return String(format: "%.0f kbps", bitsPerSecond / 1_000)
    }

    @MainActor static func captureLive(
        player: AVPlayer,
        source: MediaSource?,
        method: String,
        audioIndex: Int?,
        dialogueBoost: Bool,
        backgroundAudio: Bool
    ) async -> PlayerStatsSnapshot {
        let log: AVPlayerItemAccessLog? = if let item = player.currentItem {
            await item.accessLog
        } else {
            nil
        }
        return capture(
            player: player,
            source: source,
            method: method,
            audioIndex: audioIndex,
            dialogueBoost: dialogueBoost,
            backgroundAudio: backgroundAudio,
            accessLog: log
        )
    }

    @MainActor static func capture(
        player: AVPlayer,
        source: MediaSource?,
        method: String,
        audioIndex: Int?,
        dialogueBoost: Bool,
        backgroundAudio: Bool,
        accessLog: AVPlayerItemAccessLog? = nil
    ) -> PlayerStatsSnapshot {
        let streams = source?.MediaStreams ?? []
        let video = streams.first { $0.Type == "Video" }
        let audios = streams.filter { $0.Type == "Audio" }
        let selectedAudio = audioIndex.flatMap { idx in audios.first { $0.Index == idx } }
            ?? source?.DefaultAudioStreamIndex.flatMap { idx in audios.first { $0.Index == idx } }
            ?? audios.first

        let methodLabel: String
        switch method {
        case "DirectPlay": methodLabel = "Direct Play"
        case "Transcode": methodLabel = "Transcode"
        case "Offline": methodLabel = "Offline"
        case "": methodLabel = "Preparing"
        default: methodLabel = method
        }

        let baseVideoCodec = PlaybackFormat.codecs[video?.Codec?.lowercased() ?? ""]
            ?? video?.Codec?.uppercased()
            ?? "Unknown"
        let videoCodec = PlaybackFormat.valid(video?.BitDepth, max: 64)
            ? "\(baseVideoCodec) \(video!.BitDepth!)-bit"
            : baseVideoCodec

        let presentation = player.currentItem?.presentationSize ?? .zero
        let resolution: String
        if presentation.width > 0 && presentation.height > 0 {
            resolution = "\(Int(presentation.width.rounded())) × \(Int(presentation.height.rounded()))"
        } else if PlaybackFormat.valid(video?.Width, max: 16384), PlaybackFormat.valid(video?.Height, max: 16384) {
            resolution = "\(video!.Width!) × \(video!.Height!)"
        } else {
            resolution = "Unknown"
        }

        let dynamicRange = PlaybackFormat.ranges[video?.VideoRangeType ?? ""]
            ?? (video?.VideoRangeType ?? "SDR")

        var audioParts: [String] = []
        if let audioCodec = selectedAudio?.Codec?.lowercased() {
            audioParts.append(PlaybackFormat.codecs[audioCodec] ?? audioCodec.uppercased())
        } else {
            audioParts.append("Unknown")
        }
        if let channels = selectedAudio?.Channels, channels > 0 {
            switch channels {
            case 8: audioParts.append("7.1")
            case 6: audioParts.append("5.1")
            case 2: audioParts.append("Stereo")
            case 1: audioParts.append("Mono")
            default: audioParts.append("\(channels) ch")
            }
        }
        if selectedAudio?.AudioSpatialFormat == "DolbyAtmos" {
            audioParts.append("Atmos")
        }

        let event = accessLog?.events.last
        let indicated = event?.indicatedBitrate ?? 0
        let observed = event?.observedBitrate ?? 0
        let sourceBitrate = Double(video?.BitRate ?? 0) + Double(selectedAudio?.BitRate ?? 0)
        let bitrateSummary: String
        if indicated > 0 && observed > 0 {
            bitrateSummary = "\(formatBitrate(indicated)) (net \(formatBitrate(observed)))"
        } else if indicated > 0 {
            bitrateSummary = formatBitrate(indicated)
        } else if sourceBitrate > 0 {
            bitrateSummary = formatBitrate(sourceBitrate)
        } else {
            bitrateSummary = "Measuring…"
        }

        let loadedRanges: [(start: Double, duration: Double)] = (player.currentItem?.loadedTimeRanges ?? []).map {
            let range = $0.timeRangeValue
            return (range.start.seconds, range.duration.seconds)
        }
        let bufferAhead = bufferAhead(currentTime: player.currentTime().seconds, loadedRanges: loadedRanges)

        return PlayerStatsSnapshot(
            playMethod: methodLabel,
            videoCodec: videoCodec,
            resolution: resolution,
            dynamicRange: dynamicRange,
            audioSummary: audioParts.joined(separator: " · "),
            bitrateSummary: bitrateSummary,
            bufferAheadSeconds: bufferAhead,
            droppedFrames: max(0, event?.numberOfDroppedVideoFrames ?? 0),
            stalls: max(0, event?.numberOfStalls ?? 0),
            playbackRate: player.defaultRate > 0 ? player.defaultRate : 1,
            dialogueBoost: dialogueBoost,
            backgroundAudio: backgroundAudio
        )
    }
}
