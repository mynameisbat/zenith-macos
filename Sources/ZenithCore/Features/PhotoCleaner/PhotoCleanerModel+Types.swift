import Foundation

package enum PhotoScreenshotAge: Int, CaseIterable, Sendable {
    case all = 0, over7 = 7, over30 = 30, over90 = 90, undated = -1
}

extension PhotoCleanerModel {
    package enum Page: CaseIterable {
        case overview, duplicates, similar, screenshots, blurry, large, content, videos, filters, comparison, history, settings
        package var isCatalog: Bool { [.screenshots, .blurry, .large, .content, .videos, .filters].contains(self) }
    }
    package enum PhotoAccessStatus { case authorized, limited, denied, unavailable }
    package enum Layer: Equatable { case grid, preview, compare, review, confirmation(PhotoRemovalScope) }
    package enum Phase { case ready, authorizing, scanning, stopping, cancelled, finished, failed, validating, removing }
    package enum Notice: Equatable {
        case denied, limited, inaccessible, changed, cache
        /// The user's list of protected items cannot be read, so no folder may be cleaned.
        case protectedList(CleanerWhitelistService.Problem)
    }
    package struct Source: Identifiable, Sendable {
        package let id: PhotoSourceID
        package let folder: URL?
    }
    package struct Summary {
        package var count = 0, unknown = 0, protected = 0, unverified = 0, errors = 0, skipped = 0
        package var bytes: Int64 = 0
    }
    package struct Section: Identifiable {
        package let scope: PhotoRemovalScope
        package var id: PhotoRemovalScope { scope }
        package let targets: [PhotoAsset]
        package var bytes: Int64 { targets.reduce(0) { photoTotal($0, $1.byteCount ?? 0) } }
    }
    package struct ImageTicket: Hashable {
        let session: UUID
        let id: PhotoAsset.ID
    }
}
