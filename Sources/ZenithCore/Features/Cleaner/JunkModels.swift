import Foundation

/// Individual cleanable file or directory item.
public struct JunkItem: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let name: String
    public let path: String
    public let size: Int64
    public var isSelected: Bool

    public init(id: UUID = UUID(), name: String, path: String, size: Int64, isSelected: Bool = true) {
        self.id = id
        self.name = name
        self.path = path
        self.size = size
        self.isSelected = isSelected
    }

    public var formattedSize: String {
        SystemCleanerService.formatBytes(size)
    }
}

/// Category grouping related junk items (e.g. Xcode DerivedData, Application Caches, User Logs).
public struct JunkCategory: Identifiable, Sendable, Equatable {
    public let id: String
    public let title: String
    public let description: String
    public let icon: String
    public var items: [JunkItem]
    public var isSelected: Bool
    public var isExpanded: Bool

    public init(
        id: String,
        title: String,
        description: String,
        icon: String,
        items: [JunkItem] = [],
        isSelected: Bool = true,
        isExpanded: Bool = false
    ) {
        self.id = id
        self.title = title
        self.description = description
        self.icon = icon
        self.items = items
        self.isSelected = isSelected
        self.isExpanded = isExpanded
    }

    public var totalSize: Int64 {
        items.reduce(0) { $0 + $1.size }
    }

    public var selectedSize: Int64 {
        items.filter(\.isSelected).reduce(0) { $0 + $1.size }
    }

    public var formattedTotalSize: String {
        SystemCleanerService.formatBytes(totalSize)
    }

    public var formattedSelectedSize: String {
        SystemCleanerService.formatBytes(selectedSize)
    }
}
