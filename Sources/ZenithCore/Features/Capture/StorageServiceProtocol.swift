import Foundation
import ZenithFoundation

/// Errors that can occur during history persistence operations.
public enum StorageError: ZenithError, Equatable {
    case encodingFailed(reason: String)
    case decodingFailed(reason: String)
    case ioError(reason: String)
    case fileNotFound

    // It stores the clipboard history, hence the category.
    package var category: ZenithLog.Category { .clipboard }

    package var code: String {
        switch self {
        case .encodingFailed: return "storage.encoding_failed"
        case .decodingFailed: return "storage.decoding_failed"
        case .ioError: return "storage.io_failed"
        case .fileNotFound: return "storage.file_not_found"
        }
    }

    package var privateDetail: String? {
        switch self {
        case .encodingFailed(let reason), .decodingFailed(let reason), .ioError(let reason): return reason
        case .fileNotFound: return nil
        }
    }
}

/// Service protocol for persisting and reading clipboard history entries.
public protocol StorageServiceProtocol: Sendable {
    /// Persists the list of clipboard items to durable storage.
    /// - Parameter items: The array of clipboard items to save.
    /// - Throws: `StorageError` if serialization or disk write fails.
    func saveItems(_ items: [ClipboardItem]) throws
    
    /// Loads previously saved clipboard items from durable storage.
    /// - Returns: An array of clipboard items in recency order.
    /// - Throws: `StorageError` if file read or deserialization fails.
    func loadItems() throws -> [ClipboardItem]
    
    /// Purges all stored items from storage.
    /// - Throws: `StorageError` if deletion fails.
    func clearItems() throws
}
