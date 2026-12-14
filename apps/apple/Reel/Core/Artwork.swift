import SwiftUI
import ImageIO

/// Thread-safe in-memory decoded image cache so scrolling and back-navigation render
/// cached posters and backdrops on frame 0 with zero placeholder flash.
final class DecodedArtworkCache: @unchecked Sendable {
    static let shared = DecodedArtworkCache()
    private let cache = NSCache<NSString, UIImage>()

    private init() {
        cache.totalCostLimit = 96 * 1024 * 1024
        cache.countLimit = 320
    }

    func image(forKey key: String) -> UIImage? {
        cache.object(forKey: key as NSString)
    }

    func store(_ image: UIImage, forKey key: String) {
        let pixels = Int(image.size.width * image.scale * image.size.height * image.scale)
        cache.setObject(image, forKey: key as NSString, cost: max(1, pixels * 4))
    }

    func clear() {
        cache.removeAllObjects()
    }
}

actor ArtworkPipeline {
    static let shared = ArtworkPipeline()
    private let cache = NSCache<NSString, NSData>()
    private var pending: [String: Task<Data, Error>] = [:]
    private var generation = UUID()

    init() { cache.totalCostLimit = 48 * 1024 * 1024; cache.countLimit = 240 }
    func clear() {
        generation = UUID()
        pending.values.forEach { $0.cancel() }
        pending.removeAll()
        cache.removeAllObjects()
        DecodedArtworkCache.shared.clear()
    }
    func data(request: URLRequest, userID: String, server: URL) async throws -> Data {
        let key = userID + "|" + (request.url?.absoluteString ?? "")
        if let hit = cache.object(forKey: key as NSString) { return hit as Data }
        if let task = pending[key] { return try await task.value }
        let current = generation
        let task = Task {
            let (data, response) = try await JellyfinAPI.transport.data(for: request, delegate: SameOriginRedirects(server: server))
            guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode),
                  data.count < 16 * 1024 * 1024 else { throw ReelError.invalidResponse }
            return data
        }
        pending[key] = task
        do {
            let data = try await task.value
            guard generation == current else { throw CancellationError() }
            pending[key] = nil
            cache.setObject(data as NSData, forKey: key as NSString, cost: data.count)
            return data
        } catch { if generation == current { pending[key] = nil }; throw error }
    }
}

struct Artwork: View {
    let item: MediaItem
    var backdrop = false
    var width = 500
    var placeholderSymbol: String? = nil
    @Environment(Session.self) private var session
    @State private var image: UIImage?
    @State private var loadedKey = ""
    @Environment(\.displayScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var targetPixelSize: Int {
        max(1, min(max(1, width), Int(CGFloat(max(1, width)) * max(1, scale))))
    }

    private var cacheKey: String? {
        guard let api = session.api else { return nil }
        let request = api.imageRequest(item, backdrop: backdrop, width: width)
        return "\(session.revision)|\(api.userID ?? "")|\(request.url?.absoluteString ?? "")|\(targetPixelSize)"
    }

    private var taskIdentity: String {
        cacheKey ?? "none|\(session.revision)|\(item.id)|\(backdrop)|\(width)"
    }

    private var displayedImage: UIImage? {
        if let key = cacheKey {
            if loadedKey == key, let image { return image }
            if let hit = DecodedArtworkCache.shared.image(forKey: key) { return hit }
        }
        return nil
    }

    var body: some View {
        let resolved = displayedImage
        // The color takes exactly the offered size; the filled image is drawn
        // over it and clipped, so overflow never covers neighbouring controls.
        Color.reelSurface
            .overlay {
                if let resolved { Image(uiImage: resolved).resizable().scaledToFill().transition(.opacity) }
                else {
                    LinearGradient(colors: [Color.reelSurfaceRaised, Color.reelSurface], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: placeholderSymbol ?? (item.isSeries ? "tv" : "film"))
                        .font(.system(size: 30, weight: .ultraLight))
                        .foregroundStyle(.white.opacity(0.15))
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: resolved != nil)
            .clipped()
            .contentShape(Rectangle())
        .accessibilityHidden(true)
        .task(id: taskIdentity) {
            guard let api = session.api, let key = cacheKey else { image = nil; loadedKey = ""; return }
            if let hit = DecodedArtworkCache.shared.image(forKey: key) {
                image = hit
                loadedKey = key
                return
            }
            if loadedKey != key { image = nil; loadedKey = "" }
            let request = api.imageRequest(item, backdrop: backdrop, width: width)
            do {
                let data = try await ArtworkPipeline.shared.data(request: request, userID: api.userID ?? "", server: api.server)
                try Task.checkCancellation()
                let pixelSize = targetPixelSize
                let cgImage = await Task.detached(priority: .utility) {
                    guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil as CGImage? }
                    return CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceThumbnailMaxPixelSize: pixelSize, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary)
                }.value
                try Task.checkCancellation()
                guard cacheKey == key else { return }
                if let cgImage {
                    let decoded = UIImage(cgImage: cgImage)
                    DecodedArtworkCache.shared.store(decoded, forKey: key)
                    image = decoded
                    loadedKey = key
                }
            } catch { /* Artwork is optional; the title and playback remain available. */ }
        }
    }
}
