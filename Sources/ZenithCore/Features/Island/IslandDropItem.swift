import Foundation
import ImageIO

/// Represents an item stored in the Dynamic Island's Drop Shelf.
public struct IslandDropItem: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let name: String
    public let fileURL: URL?
    public let textContent: String?
    public let timestamp: Date

    public init(
        id: UUID = UUID(),
        name: String,
        fileURL: URL? = nil,
        textContent: String? = nil,
        timestamp: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.fileURL = fileURL
        self.textContent = textContent
        self.timestamp = timestamp
    }

    public static func == (lhs: IslandDropItem, rhs: IslandDropItem) -> Bool {
        lhs.id == rhs.id
    }

    /// Lowercased file extension, or empty string if not a file URL.
    public var fileExtension: String {
        fileURL?.pathExtension.lowercased() ?? ""
    }

    /// Whether this item represents a previewable visual image format.
    public var isImageFile: Bool {
        let ext = fileExtension
        return ["png", "jpg", "jpeg", "heic", "heif", "webp", "gif", "tiff", "tif", "bmp", "svg", "ico", "icns"].contains(ext)
    }

    /// Whether this item represents readable text, markdown, or code source.
    public var isTextOrCodeFile: Bool {
        let ext = fileExtension
        return ["txt", "md", "markdown", "swift", "json", "js", "ts", "py", "sh", "zsh", "bash", "html", "css", "c", "cpp", "h", "hpp", "xml", "yaml", "yml", "csv", "log"].contains(ext)
    }

    /// Whether this item represents audio or video media.
    public var isAudioOrVideoFile: Bool {
        let ext = fileExtension
        return ["mp4", "mov", "m4v", "avi", "mkv", "mp3", "wav", "m4a", "flac", "aac", "ogg"].contains(ext)
    }

    /// Whether this item represents a PDF document.
    public var isPDF: Bool {
        fileExtension == "pdf"
    }

    /// Formatted file size string (e.g. "2.4 MB") if this item points to a valid file on disk.
    public var formattedFileSize: String? {
        guard let fileURL = fileURL else { return nil }
        if let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey]), let size = values.fileSize {
            return SystemCleanerService.formatBytes(Int64(size))
        }
        return nil
    }

    /// Pixel dimensions (width, height) extracted via ImageIO without loading full bitmap into memory.
    public var imageDimensions: CGSize? {
        guard isImageFile, let fileURL = fileURL, let source = CGImageSourceCreateWithURL(fileURL as CFURL, nil) else {
            return nil
        }
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? CGFloat,
              let height = properties[kCGImagePropertyPixelHeight] as? CGFloat else {
            return nil
        }
        return CGSize(width: width, height: height)
    }

    /// Safe text snippet extracted from payload or disk without exceeding memory bounds.
    public var textSnippet: String? {
        if let text = textContent, !text.isEmpty {
            return text
        }
        guard isTextOrCodeFile, let fileURL = fileURL else { return nil }
        if let handle = try? FileHandle(forReadingFrom: fileURL) {
            defer { try? handle.close() }
            let data = handle.readData(ofLength: 4096)
            if let str = String(data: data, encoding: .utf8) {
                return str
            }
        }
        return nil
    }
}
