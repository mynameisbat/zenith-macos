import Foundation
import Observation
import ZenithFoundation

/// What an import did.
public struct SnippetImportResult: Equatable, Sendable {
    public var added: Int
    public var replaced: Int

    public init(added: Int, replaced: Int) {
        self.added = added
        self.replaced = replaced
    }
}

public enum SnippetLibraryError: Error, Equatable, ZenithError {
    /// A file chosen for an import.
    case unreadable(String)
    /// Zenith's own snippets file.
    case libraryUnreadable(String)
    case unwritable(String)

    public var errorDescription: String? {
        switch self {
        case .unreadable(let detail):
            return String(localized: "The file is not a snippets file: \(detail)")
        case .libraryUnreadable(let detail):
            return String(localized: "Your saved snippets could not be read: \(detail)")
        case .unwritable(let detail):
            return String(localized: "Snippets could not be saved: \(detail)")
        }
    }

    package var category: ZenithLog.Category { .snippets }

    package var code: String {
        switch self {
        case .unreadable: return "snippets.import_unreadable"
        case .libraryUnreadable: return "snippets.library_unreadable"
        case .unwritable: return "snippets.library_unwritable"
        }
    }

    package var privateDetail: String? {
        switch self {
        case .unreadable(let detail), .libraryUnreadable(let detail), .unwritable(let detail): return detail
        }
    }
}

/// The user's snippets, saved as JSON (`Snippets.json` in Zenith's Application Support folder). Tests pass a
/// temporary folder.
@MainActor
@Observable
public final class SnippetLibrary {
    public static let shared = SnippetLibrary(directory: nil)
    public static let fileName = "Snippets.json"

    public private(set) var snippets: [Snippet] {
        didSet { for observer in snippetsObservers { observer(snippets) } }
    }
    /// The last save or load failure, for Settings to show; nil once a save works.
    public private(set) var lastError: String?
    /// Where the library file that could not be read is: in its place at first, then under the name the next save
    /// gives it. Its snippets exist nowhere else, so nothing ever replaces it.
    public private(set) var unreadableFileURL: URL?

    public let fileURL: URL
    /// Tests replace it to make a save fail.
    @ObservationIgnored var write: (Data, URL) throws -> Void = { try $0.write(to: $1, options: .atomic) }
    @ObservationIgnored private var snippetsObservers: [@MainActor ([Snippet]) -> Void] = []

    public init(directory: URL? = nil) {
        let folder = directory ?? Self.defaultDirectory
        self.fileURL = folder.appendingPathComponent(Self.fileName)
        self.snippets = []
        self.lastError = nil
        load()
    }

    static var defaultDirectory: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return support.appendingPathComponent(AppConfiguration.applicationSupportFolderName, isDirectory: true)
    }

    /// Snippets a first launch starts with, so the feature shows what it does.
    public static var examples: [Snippet] {
        [
            Snippet(name: String(localized: "Today's date"), trigger: ";date", body: "{date}"),
            Snippet(name: String(localized: "Email signature"), trigger: ";sig",
                    body: String(localized: "Best regards,\n{cursor}"))
        ]
    }

    /// Calls `observer` with the new list as part of every change, so the next key typed already meets it.
    /// Observation would only deliver it in a later job.
    func addSnippetsObserver(_ observer: @escaping @MainActor ([Snippet]) -> Void) {
        snippetsObservers.append(observer)
    }

    // MARK: Editing

    public func add(_ snippet: Snippet) {
        snippets.append(snippet)
        save()
    }

    /// Replaces the snippet with the same id; adds it if there is none.
    public func update(_ snippet: Snippet) {
        if let index = snippets.firstIndex(where: { $0.id == snippet.id }) {
            guard snippets[index] != snippet else { return }
            snippets[index] = snippet
        } else {
            snippets.append(snippet)
        }
        save()
    }

    public func delete(id: UUID) {
        let before = snippets.count
        snippets.removeAll { $0.id == id }
        if snippets.count != before { save() }
    }

    public func snippet(id: UUID) -> Snippet? {
        snippets.first { $0.id == id }
    }

    // MARK: Import / export

    public func exportData() throws -> Data {
        try SnippetLibraryFile(snippets: snippets).encoded()
    }

    /// Adds the snippets in `data`. One with the id or the trigger of an existing snippet replaces it (keeping the
    /// existing id); everything else is added at the end.
    @discardableResult
    public func importSnippets(from data: Data) throws -> SnippetImportResult {
        let incoming: [Snippet]
        do {
            incoming = try SnippetLibraryFile.decode(data)
        } catch {
            throw SnippetLibraryError.unreadable(error.localizedDescription)
        }
        var result = SnippetImportResult(added: 0, replaced: 0)
        var updated = snippets
        for var snippet in incoming {
            if let index = updated.firstIndex(where: { $0.id == snippet.id })
                ?? (snippet.trigger.isEmpty ? nil : updated.firstIndex(where: { $0.trigger == snippet.trigger })) {
                snippet.id = updated[index].id
                updated[index] = snippet
                result.replaced += 1
            } else {
                updated.append(snippet)
                result.added += 1
            }
        }
        snippets = updated
        save()
        return result
    }

    // MARK: File

    private func load() {
        do {
            snippets = try SnippetLibraryFile.decode(Data(contentsOf: fileURL))
        } catch {
            // No file yet: a first launch. Start with the examples, but do not write them until the user edits.
            guard FileManager.default.fileExists(atPath: fileURL.path) else {
                snippets = Self.examples
                return
            }
            // Keep the unreadable file as it is (no save happens until an edit), and say so.
            unreadableFileURL = fileURL
            lastError = SnippetLibraryError.libraryUnreadable(error.localizedDescription).errorDescription
        }
    }

    private func save() {
        let movesUnreadableFile = unreadableFileURL == fileURL
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            let data = try SnippetLibraryFile(snippets: snippets).encoded()
            if movesUnreadableFile { unreadableFileURL = try setAsideLibraryFile() }
            try write(data, fileURL)
            if lastError != nil { lastError = nil }
        } catch {
            // Back to its place, or the next launch finds no file and takes this for a first launch.
            if movesUnreadableFile, let moved = unreadableFileURL, moved != fileURL,
               (try? FileManager.default.moveItem(at: moved, to: fileURL)) != nil {
                unreadableFileURL = fileURL
            }
            lastError = SnippetLibraryError.unwritable(error.localizedDescription).errorDescription
        }
    }

    /// Renames the library file to a name nothing has yet, so one that was set aside earlier stays too. Unlike a copy,
    /// a rename also works on a file that may not be opened. Nil when the file is gone by now.
    private func setAsideLibraryFile() throws -> URL? {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return nil }
        let name = fileURL.deletingPathExtension().lastPathComponent
        var number = 1
        while true {
            let mark = number == 1 ? "unreadable" : "unreadable \(number)"
            let destination = fileURL.deletingLastPathComponent().appendingPathComponent("\(name) (\(mark)).json")
            do {
                try FileManager.default.moveItem(at: fileURL, to: destination)
                return destination
            } catch CocoaError.fileWriteFileExists {
                number += 1
            }
        }
    }
}

/// Typed expansion on/off and the apps it stays out of. Saved in `UserDefaults`.
@MainActor
@Observable
public final class SnippetSettings {
    public static let shared = SnippetSettings(userDefaults: .standard)

    public enum Keys {
        public static let typedExpansionEnabled = "zenith_snippets_typed_expansion"
        public static let excludedApps = "zenith_snippets_excluded_apps"
    }

    /// Expand a trigger as it is typed (needs Accessibility). Off by default: it watches every key press.
    public var isTypedExpansionEnabled: Bool {
        didSet { userDefaults.set(isTypedExpansionEnabled, forKey: Keys.typedExpansionEnabled) }
    }

    /// Bundle identifiers of apps where triggers are never expanded, in the order they were added.
    public private(set) var excludedAppBundleIdentifiers: [String] {
        didSet { userDefaults.set(excludedAppBundleIdentifiers, forKey: Keys.excludedApps) }
    }

    private let userDefaults: UserDefaults

    public init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
        self.isTypedExpansionEnabled = userDefaults.object(forKey: Keys.typedExpansionEnabled) as? Bool ?? false
        self.excludedAppBundleIdentifiers = userDefaults.stringArray(forKey: Keys.excludedApps) ?? []
    }

    public func isExcluded(bundleIdentifier: String) -> Bool {
        let key = bundleIdentifier.lowercased()
        return excludedAppBundleIdentifiers.contains { $0.lowercased() == key }
    }

    /// Returns false for an empty identifier, one with spaces, or one already listed (any case).
    @discardableResult
    public func addExcludedApp(bundleIdentifier: String) -> Bool {
        let trimmed = bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(where: \.isWhitespace), !isExcluded(bundleIdentifier: trimmed) else {
            return false
        }
        excludedAppBundleIdentifiers.append(trimmed)
        return true
    }

    public func removeExcludedApp(bundleIdentifier: String) {
        let key = bundleIdentifier.lowercased()
        excludedAppBundleIdentifiers.removeAll { $0.lowercased() == key }
    }
}
