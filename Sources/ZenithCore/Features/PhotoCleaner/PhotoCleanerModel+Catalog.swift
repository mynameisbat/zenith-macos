import Foundation

extension PhotoCleanerModel {
    package func setAge(_ value: PhotoScreenshotAge) {
        guard page == .screenshots, !busy, layer == .grid else { return }
        age = value
        refreshCatalog()
    }

    package func setMinimumBytes(_ value: Int64) {
        guard page == .large, !busy, layer == .grid, value > 0 else { return }
        minimumBytes = value
        refreshCatalog()
    }

    package func searchContent(_ text: String) {
        guard page == .content, !busy, layer == .grid else { return }
        query = text
        refreshCatalog()
    }

    package func selectContent(_ label: PhotoContentCategory) {
        guard page == .content, !busy, layer == .grid else { return }
        category = label
        refreshCatalog()
    }

    package func labels(for id: PhotoAsset.ID) -> [PhotoContentCategory] {
        PhotoContentCategory.allCases.filter { content?.items[id]?.labels.contains($0) == true }
    }

    package func removeLabel(_ label: PhotoContentCategory, from id: PhotoAsset.ID) {
        guard page == .content, layer == .grid, label == .documents || label == .receipts else { return }
        content?.items[id]?.labels.remove(label)
        refreshCatalog()
    }

    package func applyFilter(_ value: PhotoCatalogFilter) {
        guard page == .filters, !busy, layer == .grid, value.minimumBytes >= 0 else { return }
        filter = value
        refreshCatalog()
    }

    package func setVideoMinimum(_ value: Int64) {
        guard page == .videos, !busy, layer == .grid, value > 0 else { return }
        videoMinimum = value
        refreshCatalog()
    }

    package func showVideoDuplicates(_ value: Bool) {
        guard page == .videos, !busy, layer == .grid else { return }
        duplicateVideos = value
        refreshCatalog()
    }

    package func videoGroupNumber(_ id: PhotoAsset.ID) -> Int? { videoPositions[id].map { $0 + 1 } }

    func refreshCatalog() {
        let normalized = PhotoContent.normalized(query)
        let cutoff = calendar.date(byAdding: .day, value: -age.rawValue, to: calendar.startOfDay(for: scannedAt))
        let visible = assets.values.filter { item in
            if page == .videos {
                guard !unverifiedVideos.contains(item.id) else { return false }
                return duplicateVideos ? videoPositions[item.id] != nil : (item.byteCount ?? 0) >= videoMinimum
            }
            guard item.media == .photo else { return false }
            switch page {
            case .content: return content?.items[item.id]?.matches(normalized, category) == true
            case .filters: return filter.accepts(item, calendar: calendar)
            case .screenshots:
                guard item.details.isScreenshot else { return false }
                if age == .all { return true }
                if age == .undated { return item.photoDate == nil }
                guard let date = item.photoDate, let cutoff else { return false }
                return date < cutoff
            case .large: return (item.byteCount ?? 0) >= minimumBytes
            case .blurry: return blur?.suspected.contains(item.id) == true
            default: return false
            }
        }
        browseItems = visible.sorted {
            if page == .videos, duplicateVideos, let a = videoPositions[$0.id], let b = videoPositions[$1.id], a != b {
                return a < b
            }
            if page == .large || page == .videos, $0.byteCount != $1.byteCount { return ($0.byteCount ?? 0) > ($1.byteCount ?? 0) }
            if $0.photoDate != $1.photoDate { return ($0.photoDate ?? .distantPast) > ($1.photoDate ?? .distantPast) }
            return $0.id.fields.lexicographicallyPrecedes($1.id.fields)
        }
        browseBytes = visible.reduce(Int64(0)) { photoTotal($0, $1.byteCount ?? 0) }
        focus = browseItems.first?.id
    }
}
