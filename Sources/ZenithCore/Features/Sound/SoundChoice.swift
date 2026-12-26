import Foundation
import ZenithFoundation

/// Why an imported sound could not replace the one of the same name.
public enum SoundImportError: ZenithError, Equatable {
    case replaceFailed(errno: Int32)

    /// The system's own message for the error number, as Settings shows it.
    public var errorDescription: String? {
        switch self {
        case .replaceFailed(let number): return POSIXError(POSIXErrorCode(rawValue: number) ?? .EIO).localizedDescription
        }
    }

    package var category: ZenithLog.Category { .sound }
    package var code: String { "sound.import_replace_failed" }
    package var privateDetail: String? { errorDescription }
}

/// User audio feedback customization choice for semantic acoustic events across Zenith.
public enum SoundChoice: Codable, Sendable, Equatable, Hashable {
    case system(name: String)
    case custom(relativePath: String, displayName: String)
    case muted

    /// The 14 standard macOS system sounds located in `/System/Library/Sounds/`.
    public static let standardSystemSounds: [String] = [
        "Pop", "Tink", "Hero", "Bottle", "Funk", "Ping", "Purr",
        "Submarine", "Basso", "Blow", "Frog", "Glass", "Morse", "Sosumi"
    ]

    /// Directory URL where custom sounds are stored: `~/Library/Application Support/Zenith/Sounds/`.
    public static var customSoundsDirectoryURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("\(AppConfiguration.applicationSupportFolderName)/Sounds", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    /// User-facing label for UI pickers.
    public var displayName: String {
        switch self {
        case .system(let name):
            return name
        case .custom(_, let displayName):
            return displayName
        case .muted:
            return "Muted"
        }
    }

    /// Discovers all supported audio files imported in `~/Library/Application Support/Zenith/Sounds/`.
    public static func availableCustomSounds() -> [SoundChoice] {
        let dir = customSoundsDirectoryURL
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(atPath: dir.path) else { return [] }
        let audioExtensions: Set<String> = ["wav", "aiff", "aif", "m4a", "mp3"]
        var results: [SoundChoice] = []
        for file in files.sorted() {
            guard !file.hasPrefix(".") else { continue }
            let ext = (file as NSString).pathExtension.lowercased()
            if audioExtensions.contains(ext) {
                let displayName = (file as NSString).deletingPathExtension
                results.append(.custom(relativePath: file, displayName: displayName))
            }
        }
        return results
    }

    /// Copies the audio file at `source` into `folder`, in place of one of the same name. That one goes only once the
    /// new copy is there.
    public static func importCustomSound(from source: URL, into folder: URL = customSoundsDirectoryURL) throws {
        let target = folder.appendingPathComponent(source.lastPathComponent)
        // Chosen from the folder itself: compared as files, because the disk ignores capitals.
        var chosen = stat()
        var present = stat()
        if stat(source.path, &chosen) == 0, stat(target.path, &present) == 0,
           chosen.st_dev == present.st_dev, chosen.st_ino == present.st_ino {
            return
        }
        // Hidden, so the sound list never shows it.
        let temporary = folder.appendingPathComponent(".\(UUID().uuidString).import")
        defer { try? FileManager.default.removeItem(at: temporary) }
        try FileManager.default.copyItem(at: source, to: temporary)
        // `rename` swaps the new file in at once and leaves the old one alone when it fails.
        guard rename(temporary.path, target.path) == 0 else {
            throw SoundImportError.replaceFailed(errno: errno)
        }
    }

    /// Default mapping of semantic sound effects to system sound choices.
    public static var defaultAssignments: [String: SoundChoice] {
        var dict: [String: SoundChoice] = [:]
        for effect in SoundEffect.allCases {
            dict[effect.rawValue] = .system(name: effect.standardSoundName)
        }
        return dict
    }
}
