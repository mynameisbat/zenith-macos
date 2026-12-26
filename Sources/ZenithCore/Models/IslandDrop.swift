import AppKit
import UniformTypeIdentifiers

/// What was dropped on the island, and where it goes.
public enum IslandDrop: Equatable {
    /// Files released on the Clean Photos half: they are scanned there, never changed.
    case photos([URL])
    /// Files and web links for the shelf.
    case links([URL])
    /// Text for the shelf.
    case text(String)
    /// Files for the shelf that their app has yet to write, such as photos dragged out of Photos.
    case promised([NSFilePromiseReceiver])
    /// Pictures for the shelf that came as data, without a file or a link.
    case pictures([Data])

    /// The forms a picture may come in.
    private static let pictureTypes = [UTType.png, .jpeg, .heic, .gif, .webP, .tiff].map { NSPasteboard.PasteboardType($0.identifier) }

    /// What the island asks macOS to offer it.
    public static var types: [NSPasteboard.PasteboardType] {
        [.fileURL, .URL, .string] + pictureTypes + NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) }
    }

    /// Nil when the drag holds nothing the island can take.
    public init?(_ pasteboard: NSPasteboard, onPhotoTarget: Bool) {
        // Clean Photos takes files only. Anything else released on its half goes to the shelf, as on the other half.
        if onPhotoTarget,
           let files = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !files.isEmpty {
            self = .photos(files)
        } else if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL], !urls.isEmpty {
            self = .links(urls)
        } else if let string = pasteboard.string(forType: .string), Self.hasWords(string) {
            self = .text(string)
        } else if let promises = pasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver],
                  !promises.isEmpty {
            self = .promised(promises)
        } else {
            let pictures = Self.pictures(on: pasteboard)
            guard !pictures.isEmpty else { return nil }
            self = .pictures(pictures)
        }
    }

    /// A picture dragged out of a text comes with a string that holds only the mark of its place, U+FFFC.
    private static func hasWords(_ string: String) -> Bool {
        !string.trimmingCharacters(in: .whitespacesAndNewlines.union(["\u{FFFC}"])).isEmpty
    }

    private static func pictures(on pasteboard: NSPasteboard) -> [Data] {
        let items = (pasteboard.pasteboardItems ?? []).compactMap { item in
            // An app lists the form that suits its picture best first. TIFF is what pictures get converted to: the last choice.
            let forms = item.types.filter { pictureTypes.contains($0) && $0 != .tiff } + [.tiff]
            return forms.lazy.compactMap { item.data(forType: $0) }.first
        }
        guard items.isEmpty, let rtfd = pasteboard.data(forType: .rtfd),
              let text = NSAttributedString(rtfd: rtfd, documentAttributes: nil) else { return items }
        var inText: [Data] = []
        text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length)) { attachment, _, _ in
            if let data = (attachment as? NSTextAttachment)?.fileWrapper?.regularFileContents { inText.append(data) }
        }
        return inText
    }
}
