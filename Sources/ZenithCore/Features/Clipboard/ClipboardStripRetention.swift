import Foundation

/// How long a closed clipboard strip keeps its window, view model and decoded pictures, so that opening it again
/// straight away is instant. The same 30 s the Command Hub keeps its popover.
@MainActor
public final class ClipboardStripRetention {
    public static let releaseDelay: TimeInterval = 30

    private let scheduler: DelayScheduling
    private var pending: ScheduledAction?

    public init(scheduler: DelayScheduling = MainQueueScheduler()) {
        self.scheduler = scheduler
    }

    /// The strip is opening: keep everything.
    public func keep() {
        pending?.cancel()
        pending = nil
    }

    /// The strip closed: `release` runs after the delay unless it opens again first.
    public func releaseLater(_ release: @escaping @MainActor @Sendable () -> Void) {
        keep()
        pending = scheduler.schedule(after: Self.releaseDelay) { [weak self] in
            self?.pending = nil
            release()
        }
    }
}

/// What the strip's cards work out and decode from history items. It holds clipboard content, so an item's entries go
/// as soon as the item does.
public struct ClipboardCardCaches: Sendable {
    public let thumbnails: ImageThumbnailService
    public let contents: ClipboardCardContentCache

    public init(thumbnails: ImageThumbnailService, contents: ClipboardCardContentCache = .shared) {
        self.thumbnails = thumbnails
        self.contents = contents
    }

    public func forget(_ ids: [UUID]) {
        for id in ids {
            thumbnails.removeThumbnail(for: id)
            contents.remove(for: id)
        }
    }

    public func removeAll() {
        thumbnails.clearCache()
        contents.removeAll()
    }
}
