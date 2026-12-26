import AppKit
import Foundation
import Testing
import UniformTypeIdentifiers
@testable import ZenithCore

/// Where a drop on the island goes, read from private pasteboards. While something is dragged over the island, its left
/// half is the shelf and its right half is Clean Photos.
@MainActor
@Suite("Island drops")
struct IslandDropTests {
    private func drop(_ objects: [any NSPasteboardWriting], onPhotoTarget: Bool) -> IslandDrop? {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        if !objects.isEmpty { pasteboard.writeObjects(objects) }
        return IslandDrop(pasteboard, onPhotoTarget: onPhotoTarget)
    }

    @Test("DRP-01: text and web links go to the shelf, also when released on the Clean Photos half", arguments: [false, true])
    func textAndLinks(onPhotoTarget: Bool) throws {
        #expect(drop(["Call Anna at 5" as NSString], onPhotoTarget: onPhotoTarget) == .text("Call Anna at 5"))
        let page = try #require(URL(string: "https://example.com/page"))
        #expect(drop([page as NSURL], onPhotoTarget: onPhotoTarget) == .links([page]))
    }

    @Test("DRP-02: files go to the half they are released on")
    func files() {
        let files = [URL(fileURLWithPath: "/tmp/Holiday", isDirectory: true), URL(fileURLWithPath: "/tmp/a.png")]
        #expect(drop(files.map { $0 as NSURL }, onPhotoTarget: true) == .photos(files))
        #expect(drop(files.map { $0 as NSURL }, onPhotoTarget: false) == .links(files))
    }

    /// What an app writes when an `NSImage` is dragged out of it: a TIFF, and nothing else.
    private static let picture = NSImage(size: NSSize(width: 6, height: 4), flipped: false) {
        NSColor.red.setFill()
        $0.fill()
        return true
    }

    @Test("DRP-04: pictures that come without a file or a link go to the shelf from both halves", arguments: [false, true])
    func pictureData(onPhotoTarget: Bool) throws {
        let tiff = try #require(Self.picture.tiffRepresentation)
        #expect(drop([Self.picture], onPhotoTarget: onPhotoTarget) == .pictures([tiff]))
        #expect(drop([Self.picture, Self.picture], onPhotoTarget: onPhotoTarget) == .pictures([tiff, tiff]))

        // Several forms of the same picture: the one its app lists first, and TIFF only when there is nothing else.
        let jpeg = NSPasteboard.PasteboardType(UTType.jpeg.identifier)
        for forms in [[NSPasteboard.PasteboardType.tiff, .png, jpeg], [.tiff, jpeg, .png]] {
            let item = NSPasteboardItem()
            for form in forms { item.setData(Data(form.rawValue.utf8), forType: form) }
            #expect(drop([item], onPhotoTarget: onPhotoTarget) == .pictures([Data(forms[1].rawValue.utf8)]))
        }
    }

    @Test("DRP-05: a picture dragged out of a text is the picture, not the mark that stands for it there")
    func pictureInText() throws {
        let photo = FileWrapper(regularFileWithContents: Data([1, 2, 3]))
        photo.preferredFilename = "cat.jpg"
        let alone = NSMutableAttributedString(attachment: NSTextAttachment(fileWrapper: photo))
        #expect(alone.string == "\u{FFFC}")
        #expect(drop([alone], onPhotoTarget: false) == .pictures([Data([1, 2, 3])]))
        #expect(drop(["\u{FFFC}\n" as NSString], onPhotoTarget: false) == nil)

        let withWords = NSMutableAttributedString(string: "My cat ")
        withWords.append(alone)
        guard case .text(let words) = drop([withWords], onPhotoTarget: false) else {
            Issue.record("a text with a picture in it stays a text")
            return
        }
        #expect(words.hasPrefix("My cat"))
    }

    private final class Exporter: NSObject, NSFilePromiseProviderDelegate {
        func filePromiseProvider(_ provider: NSFilePromiseProvider, fileNameForType type: String) -> String { "IMG_1.HEIC" }
        func filePromiseProvider(_ provider: NSFilePromiseProvider, writePromiseTo url: URL, completionHandler: @escaping ((any Error)?) -> Void) {
            completionHandler(nil)
        }
    }

    @Test("DRP-06: files an app has only promised go to the shelf from both halves, as photos from Photos do", arguments: [false, true])
    func promises(onPhotoTarget: Bool) throws {
        let exporter = Exporter()
        let photos = (1...2).map { _ in NSFilePromiseProvider(fileType: UTType.heic.identifier, delegate: exporter) }
        guard case .promised(let promises) = drop(photos, onPhotoTarget: onPhotoTarget) else {
            Issue.record("two promised files expected")
            return
        }
        #expect(promises.map(\.fileTypes) == [[UTType.heic.identifier], [UTType.heic.identifier]])
    }

    @Test("DRP-07: macOS offers the island every kind of drag it can take")
    func offered() throws {
        let page = try #require(URL(string: "https://example.com/page")), exporter = Exporter()
        let drags: [any NSPasteboardWriting] = [
            page as NSURL, URL(fileURLWithPath: "/tmp/a.png") as NSURL, "Call Anna" as NSString, Self.picture,
            NSFilePromiseProvider(fileType: UTType.heic.identifier, delegate: exporter)
        ]
        for drag in drags {
            let pasteboard = NSPasteboard.withUniqueName()
            defer { pasteboard.releaseGlobally() }
            pasteboard.clearContents()
            pasteboard.writeObjects([drag])
            #expect(pasteboard.availableType(from: IslandDrop.types) != nil, "\(drag)")
            #expect(IslandDrop(pasteboard, onPhotoTarget: false) != nil, "\(drag)")
        }
    }

    @Test("DRP-03: a drag with nothing in it is refused on both halves", arguments: [false, true])
    func nothing(onPhotoTarget: Bool) {
        #expect(drop([], onPhotoTarget: onPhotoTarget) == nil)
        #expect(drop([" \n\t" as NSString], onPhotoTarget: onPhotoTarget) == nil)
    }
}
