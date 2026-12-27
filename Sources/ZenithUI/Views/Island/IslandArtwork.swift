import AppKit
import ZenithCore

/// Decoded artwork, kept for the few most recent tracks, with the colour worked out from each. The island's views
/// are re-evaluated about once a second while a track plays (its position moves); decoding the picture, or
/// reducing it to its colour, on each of those would be wasted work, so both happen once per cover.
@MainActor
enum IslandArtwork {
    private final class Entry {
        let image: NSImage
        /// `nil` until asked for; `.some(nil)` when the picture has no colour to take (and is not tried again).
        var palette: ArtworkPalette??

        init(image: NSImage) { self.image = image }
    }

    private static let cache: NSCache<NSData, Entry> = {
        let cache = NSCache<NSData, Entry>()
        cache.countLimit = 8
        return cache
    }()

    private static func entry(for data: Data) -> Entry? {
        let key = data as NSData
        if let cached = cache.object(forKey: key) { return cached }
        guard let image = NSImage(data: data) else { return nil }
        let entry = Entry(image: image)
        cache.setObject(entry, forKey: key)
        return entry
    }

    static func image(for data: Data) -> NSImage? {
        entry(for: data)?.image
    }

    /// The cover's dominant colour and glow, computed the first time and kept with the decoded picture.
    static func palette(for data: Data) -> ArtworkPalette? {
        guard let entry = entry(for: data) else { return nil }
        if let known = entry.palette { return known }
        var rect = CGRect(origin: .zero, size: entry.image.size)
        let palette = entry.image.cgImage(forProposedRect: &rect, context: nil, hints: nil).flatMap(ArtworkPalette.make(from:))
        entry.palette = .some(palette)
        return palette
    }
}
