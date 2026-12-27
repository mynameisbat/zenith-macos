import Foundation
import CoreGraphics
import ImageIO
import Synchronization

/// Concurrency-safe service for high-performance image thumbnail generation and in-memory caching.
/// Prevents main-thread UI stalling by using ImageIO hardware-accelerated downsampled decoding.
public final class ImageThumbnailService: Sendable {
    public static let shared = ImageThumbnailService()

    // SAFETY: NSCache is documented as thread-safe; the SDK does not mark it Sendable.
    private nonisolated(unsafe) let cache = NSCache<NSUUID, CGImage>()
    public let defaultMaxPixelDimension: Int
    /// The decodes under way for each id, and whether it was removed meanwhile: such a decode must not put its picture
    /// back.
    private let decoding = Mutex<[UUID: (count: Int, isRemoved: Bool)]>([:])

    public init(maxCacheCount: Int = 80, defaultMaxPixelDimension: Int = 128, maxCacheBytes: Int = 10 * 1024 * 1024) {
        self.defaultMaxPixelDimension = defaultMaxPixelDimension
        self.cache.countLimit = maxCacheCount
        // 128x128 RGBA thumbnail ≈ 64KB. 80 items ≈ 5.1MB. Safety limit at 10MB.
        self.cache.totalCostLimit = maxCacheBytes
    }

    /// Fast synchronous memory cache lookup (< 0.01ms). Completely safe to call on MainActor.
    public func cachedThumbnail(for id: UUID) -> CGImage? {
        cache.object(forKey: id as NSUUID)
    }

    /// Stores a thumbnail in the in-memory cache.
    public func storeThumbnail(_ image: CGImage, for id: UUID) {
        let cost = image.bytesPerRow * image.height
        cache.setObject(image, forKey: id as NSUUID, cost: cost)
    }

    /// Drops the thumbnail of something that no longer exists, and that of a decode still under way for it.
    public func removeThumbnail(for id: UUID) {
        decoding.withLock { decoding in
            decoding[id]?.isRemoved = true
            cache.removeObject(forKey: id as NSUUID)
        }
    }

    /// Call before the decode is handed to another thread, and `finishDecoding` when it is done.
    func beginDecoding(_ id: UUID) {
        decoding.withLock { $0[id, default: (0, false)].count += 1 }
    }

    func finishDecoding(_ id: UUID, image: CGImage?) {
        decoding.withLock { decoding in
            guard let entry = decoding[id] else { return }
            decoding[id] = entry.count > 1 ? (entry.count - 1, entry.isRemoved) : nil
            if let image, !entry.isRemoved { storeThumbnail(image, for: id) }
        }
    }

    /// Purges all cached thumbnails from memory.
    public func clearCache() {
        cache.removeAllObjects()
    }

    /// Generates a downsampled thumbnail directly from raw image bytes via ImageIO.
    /// Does NOT allocate full-resolution image buffers in memory.
    public func generateThumbnail(from data: Data, maxPixelDimension: Int? = nil) -> CGImage? {
        let dimension = maxPixelDimension ?? defaultMaxPixelDimension
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return nil
        }

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: dimension,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true
        ]

        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// Generates a downsampled thumbnail directly from a file URL via ImageIO without loading full file into RAM.
    public func generateThumbnail(from url: URL, maxPixelDimension: Int? = nil) -> CGImage? {
        let dimension = maxPixelDimension ?? defaultMaxPixelDimension
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            return nil
        }

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: dimension,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true
        ]

        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// Retrieves cached thumbnail or generates one asynchronously on a background thread.
    public func thumbnail(for id: UUID, data: Data, maxPixelDimension: Int? = nil) async -> CGImage? {
        if let cached = cachedThumbnail(for: id) {
            return cached
        }

        let dimension = maxPixelDimension ?? defaultMaxPixelDimension
        beginDecoding(id)
        return await Task.detached(priority: .userInitiated) { [self] () -> CGImage? in
            let thumb = generateThumbnail(from: data, maxPixelDimension: dimension)
            finishDecoding(id, image: thumb)
            return thumb
        }.value
    }

    /// Retrieves cached thumbnail or generates one asynchronously from a file URL on a background thread.
    public func thumbnail(for id: UUID, url: URL, maxPixelDimension: Int? = nil) async -> CGImage? {
        if let cached = cachedThumbnail(for: id) {
            return cached
        }

        let dimension = maxPixelDimension ?? defaultMaxPixelDimension
        beginDecoding(id)
        return await Task.detached(priority: .userInitiated) { [self] () -> CGImage? in
            let thumb = generateThumbnail(from: url, maxPixelDimension: dimension)
            finishDecoding(id, image: thumb)
            return thumb
        }.value
    }

    /// Asynchronously pre-warms thumbnail cache from a file URL in the background at utility priority.
    public func preloadThumbnail(for id: UUID, url: URL, maxPixelDimension: Int? = nil) {
        if cachedThumbnail(for: id) != nil { return }
        let dimension = maxPixelDimension ?? defaultMaxPixelDimension
        Task.detached(priority: .utility) { [weak self] in
            guard let self = self else { return }
            if let thumb = self.generateThumbnail(from: url, maxPixelDimension: dimension) {
                self.storeThumbnail(thumb, for: id)
            }
        }
    }
}
