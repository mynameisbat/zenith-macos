import Foundation
import ImageIO
import Synchronization
import UniformTypeIdentifiers
import ZenithFoundation

/// The files the shelf makes itself, for what was dropped without one: a picture that came as data, and a file its app
/// had only promised (a photo dragged out of Photos).
///
/// They are temporary, as the shelf's text is: a file goes when its item leaves the shelf, and all of them when Zenith
/// quits. A file that was changed after it arrived goes to the Trash instead, because the change exists nowhere else.
/// Files that were dropped as files are not kept here and are never touched.
public final class ShelfFileStore: Sendable {
    public static let shared = ShelfFileStore(
        root: URL.applicationSupportDirectory.appending(path: "\(AppConfiguration.applicationSupportFolderName)/Shelf", directoryHint: .isDirectory)
    )

    private let root: URL
    /// One folder per running Zenith, so that a second one does not clear the first one's shelf.
    private let folder: URL
    private let trash: @Sendable (URL) throws -> Void
    private let errorReporter: any ErrorReporting
    /// When each file was last changed on arrival, by `key`.
    private let arrivals = Mutex<[String: Date]>([:])
    /// Files whose address another app was given, by `key`.
    private let handedOut = Mutex<Set<String>>([])

    init(
        root: URL,
        process: pid_t = getpid(),
        errorReporter: any ErrorReporting = ErrorReporter.shared,
        trash: @escaping @Sendable (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }
    ) {
        self.root = root
        self.folder = root.appendingPathComponent(String(process), isDirectory: true)
        self.trash = trash
        self.errorReporter = errorReporter
    }

    /// Whether the shelf made this file.
    public func owns(_ file: URL) -> Bool {
        file.isFileURL && file.standardizedFileURL.path.hasPrefix(folder.standardizedFileURL.path + "/")
    }

    // MARK: - Arriving

    /// An empty folder for the files of one drop.
    public func makeFolder() throws -> URL {
        let new = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: new, withIntermediateDirectories: true)
        return new
    }

    /// Saves a picture and returns its file. A large one takes a moment: not for the main thread.
    public func save(picture data: Data) throws -> URL {
        let (picture, type) = try Self.file(for: data)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let file = try makeFolder()
            .appendingPathComponent("\(String(localized: "Image")) \(formatter.string(from: Date()))")
            .appendingPathExtension(for: type)
        try picture.write(to: file, options: .atomic)
        noteArrival(of: file)
        return file
    }

    /// Call once a file has been written into a folder from `makeFolder`.
    public func noteArrival(of file: URL) {
        guard let date = Self.changeDate(file) else { return }
        arrivals.withLock { $0[Self.key(file)] = date }
    }

    /// The drop's folder and the file's name. (Not the path: macOS spells some folders in two ways, /var and /private/var.)
    private static func key(_ file: URL) -> String { file.pathComponents.suffix(2).joined(separator: "/") }

    /// What to write for a picture: its own bytes, or a PNG for a TIFF, the uncompressed form most apps drag pictures in.
    private static func file(for data: Data) throws -> (Data, UTType) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let type = (CGImageSourceGetType(source) as String?).flatMap({ UTType($0) }) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        func pixels(_ index: Int) -> Int {
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
            return (properties?[kCGImagePropertyPixelWidth] as? Int ?? 0) * (properties?[kCGImagePropertyPixelHeight] as? Int ?? 0)
        }
        // One TIFF can hold the picture in several sizes, as an icon does.
        guard let largest = (0..<CGImageSourceGetCount(source)).max(by: { pixels($0) < pixels($1) }), pixels(largest) > 0 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        guard type == .tiff else { return (data, type) }
        let png = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(png, UTType.png.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImageFromSource(destination, source, largest, nil)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
        return (png as Data, .png)
    }

    // MARK: - Leaving

    /// Call when a file is copied, dragged out or opened. What other apps get is its address, and they may use it later,
    /// so the file then stays until Zenith quits, also when its item leaves the shelf.
    public func keepUntilQuit(_ file: URL) {
        guard owns(file) else { return }
        handedOut.withLock { _ = $0.insert(Self.key(file)) }
    }

    /// The item left the shelf, and its file goes with it. Does nothing for a file the shelf did not make.
    public func discard(_ file: URL) {
        guard owns(file), !handedOut.withLock({ $0.contains(Self.key(file)) }) else { return }
        remove(file)
        removeIfEmpty(file.deletingLastPathComponent())
    }

    /// Zenith is quitting.
    public func discardAll() {
        empty(folder)
    }

    /// At launch, before anything can be dropped: what a Zenith that ended without quitting has left behind. Nobody knows
    /// whether those files were changed, so they go to the Trash.
    public func discardLeftovers() {
        for old in Self.contents(of: root) {
            guard let process = pid_t(old.lastPathComponent) else { continue }
            let isRunning = old.lastPathComponent != folder.lastPathComponent && (kill(process, 0) == 0 || errno == EPERM)
            if !isRunning { empty(old) }
        }
    }

    private func empty(_ folder: URL) {
        for drop in Self.contents(of: folder) {
            Self.contents(of: drop).forEach(remove)
            removeIfEmpty(drop)
        }
        removeIfEmpty(folder)
    }

    private func remove(_ file: URL) {
        let arrived = arrivals.withLock { $0.removeValue(forKey: Self.key(file)) }
        if let arrived, arrived == Self.changeDate(file) {
            try? FileManager.default.removeItem(at: file)
        } else {
            do {
                try trash(file)
            } catch {
                errorReporter.report(error, operation: "move a changed shelf file to the Trash", category: .island, presentation: .logOnly)
            }
        }
    }

    /// (What Finder leaves in a folder that was looked at does not count.)
    private func removeIfEmpty(_ folder: URL) {
        guard Self.contents(of: folder).isEmpty else { return }
        try? FileManager.default.removeItem(at: folder)
    }

    private static func contents(of folder: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
    }

    /// Nil for a folder: a change inside it would not show.
    private static func changeDate(_ file: URL) -> Date? {
        let attributes = try? FileManager.default.attributesOfItem(atPath: file.path)
        guard attributes?[.type] as? FileAttributeType == .typeRegular else { return nil }
        return attributes?[.modificationDate] as? Date
    }
}
