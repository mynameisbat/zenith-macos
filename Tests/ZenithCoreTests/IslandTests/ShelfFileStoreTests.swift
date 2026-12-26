import AppKit
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import ZenithCore

/// The files the shelf makes for what was dropped without one, in a throwaway folder with a throwaway Trash.
@MainActor
@Suite("Shelf files")
struct ShelfFileStoreTests {
    private final class Sandbox {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("zenith_shelf_\(UUID().uuidString)", isDirectory: true)
        var root: URL { folder.appendingPathComponent("Shelf", isDirectory: true) }
        var trash: URL { folder.appendingPathComponent("Trash", isDirectory: true) }

        init() throws { try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true) }
        deinit { try? FileManager.default.removeItem(at: folder) }

        func store(process: pid_t = getpid()) -> ShelfFileStore {
            ShelfFileStore(root: root, process: process) { [trash] file in
                try FileManager.default.moveItem(at: file, to: trash.appendingPathComponent(file.lastPathComponent))
            }
        }

        /// Everything left in the shelf's folder, and what is in the Trash.
        var files: [String] { FileManager.default.enumerator(atPath: root.path)?.compactMap { $0 as? String } ?? [] }
        var trashed: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: trash.path)) ?? []).sorted() }
    }

    private func bitmap(_ width: Int, _ height: Int) throws -> NSBitmapImageRep {
        try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
                                      samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                      bytesPerRow: 0, bitsPerPixel: 0))
    }

    private func tiff(_ width: Int = 6, _ height: Int = 4) throws -> Data { try #require(bitmap(width, height).tiffRepresentation) }

    private func exists(_ file: URL) -> Bool { FileManager.default.fileExists(atPath: file.path) }

    @Test("SHF-01: a TIFF is saved as a PNG in its largest size, any other picture as it came")
    func saves() throws {
        let sandbox = try Sandbox(), store = sandbox.store()
        let icon = try #require(NSBitmapImageRep.representationOfImageReps(in: [bitmap(16, 16), bitmap(64, 48), bitmap(32, 32)], using: .tiff, properties: [:]))
        let png = try store.save(picture: icon)
        #expect(png.pathExtension == "png" && store.owns(png))
        let saved = try #require(NSBitmapImageRep(data: Data(contentsOf: png)))
        #expect(saved.pixelsWide == 64 && saved.pixelsHigh == 48)
        #expect(CGImageSourceGetType(try #require(CGImageSourceCreateWithURL(png as CFURL, nil))) as String? == UTType.png.identifier)

        let jpeg = try #require(bitmap(6, 4).representation(using: .jpeg, properties: [:]))
        let photo = try store.save(picture: jpeg)
        #expect(["jpg", "jpeg"].contains(photo.pathExtension))
        #expect(try Data(contentsOf: photo) == jpeg)
        #expect(IslandDropItem(name: "a", fileURL: png).isImageFile && IslandDropItem(name: "b", fileURL: photo).isImageFile)
    }

    @Test("SHF-02: what is not a picture is refused and leaves nothing behind", arguments: [Data(), Data("not a picture".utf8)])
    func refuses(data: Data) throws {
        let sandbox = try Sandbox(), store = sandbox.store()
        #expect(throws: (any Error).self) { try store.save(picture: data) }
        #expect(sandbox.files.isEmpty)
    }

    @Test("SHF-03: pictures join the shelf, and their files go when they leave it, by whatever way")
    func leaving() async throws {
        let sandbox = try Sandbox(), island = ZenithIslandState()
        island.shelfFiles = sandbox.store()
        #expect(await island.addPictures([try tiff(), Data("not a picture".utf8), try tiff()]) == 2)
        let files = island.droppedItems.compactMap(\.fileURL)
        #expect(files.count == 2 && files.allSatisfy(exists) && island.droppedItems.allSatisfy(\.isImageFile))
        #expect(island.droppedItems.map(\.name) == files.map(\.lastPathComponent))

        island.removeItem(id: island.droppedItems[0].id)
        #expect(!exists(files[0]) && exists(files[1]))
        for number in 1...8 { island.addItem(name: "Text \(number)", textContent: "x") }    // the shelf holds eight
        #expect(!exists(files[1]))

        #expect(await island.addPictures([try tiff()]) == 1)
        island.clearAll()
        #expect(sandbox.files.allSatisfy { !$0.contains(".png") } && sandbox.trashed.isEmpty)
    }

    @Test("SHF-04: a file that is on the shelf twice stays until its last item goes; a dropped file is never touched")
    func sharedAndForeign() async throws {
        let sandbox = try Sandbox(), island = ZenithIslandState()
        island.shelfFiles = sandbox.store()
        let own = sandbox.folder.appendingPathComponent("holiday.png")
        try tiff().write(to: own)
        island.addItem(name: "holiday.png", fileURL: own)
        #expect(await island.addPictures([try tiff()]) == 1)
        let made = try #require(island.droppedItems[0].fileURL)
        island.addItem(name: "again", fileURL: made)
        island.removeItem(id: island.droppedItems[0].id)
        #expect(exists(made))
        island.clearAll()
        #expect(!exists(made) && exists(own) && sandbox.trashed.isEmpty)
    }

    @Test("SHF-05: a file that was changed after it arrived goes to the Trash, not away")
    func changed() throws {
        let sandbox = try Sandbox(), store = sandbox.store()
        let file = try store.save(picture: tiff())
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: file.path)
        store.discard(file)
        #expect(!exists(file) && sandbox.trashed == [file.lastPathComponent])

        // A promised folder: a change inside it would not show, so it is never just deleted.
        let package = try store.makeFolder().appendingPathComponent("Report.pages", isDirectory: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        store.noteArrival(of: package)
        store.discard(package)
        #expect(sandbox.trashed.contains("Report.pages"))
    }

    @Test("SHF-06: a file another app was given stays until Zenith quits; then every file goes, and changed ones to the Trash")
    func quitting() throws {
        let sandbox = try Sandbox(), store = sandbox.store()
        let copied = try store.save(picture: tiff()), waiting = try store.save(picture: tiff())
        store.keepUntilQuit(copied)
        store.discard(copied)
        #expect(exists(copied) && exists(waiting))
        let edited = copied.deletingLastPathComponent().appendingPathComponent("saved here by hand.png")
        try tiff().write(to: edited)
        try Data().write(to: copied.deletingLastPathComponent().appendingPathComponent(".DS_Store"))
        store.discardAll()
        #expect(sandbox.files == [])
        #expect(sandbox.trashed == ["saved here by hand.png"])
    }

    @Test("SHF-07: what an ended Zenith left goes to the Trash at launch; another one that runs keeps its files")
    func leftovers() throws {
        let sandbox = try Sandbox()
        // launchd always runs. No process has the highest number: macOS stops at 99999.
        let running = try sandbox.store(process: 1).save(picture: tiff())
        let ended = try sandbox.store(process: 999_999).save(picture: tiff(8, 8))
        let sameNumber = try sandbox.store().save(picture: tiff(9, 9))
        let names = [ended, sameNumber].enumerated().map { "left \($0.offset).png" }
        for (file, name) in zip([ended, sameNumber], names) {
            try FileManager.default.moveItem(at: file, to: file.deletingLastPathComponent().appendingPathComponent(name))
        }
        let other = sandbox.root.appendingPathComponent("notes")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)

        sandbox.store().discardLeftovers()
        #expect(exists(running) && exists(other))
        #expect(sandbox.trashed == names)
        #expect(!sandbox.files.contains { $0.hasPrefix("999999") || $0.hasPrefix("\(getpid())") })
    }
}
