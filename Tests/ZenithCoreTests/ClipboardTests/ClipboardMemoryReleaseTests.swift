import Testing
import Foundation
import AppKit
import ZenithTestSupport
@testable import ZenithCore

@Suite("ClipboardMemoryReleaseTests")
@MainActor
struct ClipboardMemoryReleaseTests {

    private func png() throws -> Data {
        let image = MockScreenCaptureService.makeSyntheticPattern(width: 40, height: 40)
        return try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
    }

    @Test("CLIP-REL-01: copying a picture decodes no thumbnail nobody reads")
    func noPreload() async throws {
        let store = ClipboardStore(capacity: 5)
        let item = ClipboardItem.image(data: try png(), width: 40, height: 40)
        store.add(item)
        // The removed preload ran at once on a background task and had cached a 40 px picture well within this.
        try await Task.sleep(for: .milliseconds(150))
        #expect(ImageThumbnailService.shared.cachedThumbnail(for: item.id) == nil)
    }

    @Test("CLIP-REL-02: rich text counts its plain text too, so the memory budget holds")
    func richTextSize() {
        func rich(_ marker: String) -> ClipboardItem {
            .richText(rtfData: Data(marker.utf8) + Data(count: 399), plainText: String(repeating: marker, count: 600))
        }
        #expect(rich("a").byteSize == 1_000)
        let store = ClipboardStore(capacity: 100, maxTotalBytes: 2_500)
        for marker in ["a", "b", "c", "d"] { store.add(rich(marker)) }
        #expect(store.items.count == 2)  // counting the 400 bytes of RTF alone, all four stayed
    }

    @Test("CLIP-REL-03: a closed strip is let go after 30 s, unless it opens again first")
    func retention() {
        let scheduler = ManualScheduler()
        let retention = ClipboardStripRetention(scheduler: scheduler)
        var releases = 0

        retention.releaseLater { releases += 1 }
        retention.releaseLater { releases += 1 }  // closing twice leaves one release waiting
        #expect(scheduler.pendingCount == 1)
        scheduler.advance(by: 29)
        #expect(releases == 0)
        retention.keep()
        #expect(scheduler.pendingCount == 0)
        scheduler.advance(by: 60)
        #expect(releases == 0)

        retention.releaseLater { releases += 1 }
        scheduler.advance(by: 30)
        #expect(releases == 1)
        #expect(scheduler.pendingCount == 0)
    }

    @Test("CLIP-REL-04: whatever leaves the history takes its thumbnail and card text with it")
    func removedItemsAreForgotten() throws {
        let caches = ClipboardCardCaches(
            thumbnails: ImageThumbnailService(), contents: ClipboardCardContentCache()
        )
        let store = ClipboardStore(capacity: 10)
        store.removalHandler = { caches.forget($0) }
        let picture = try #require(caches.thumbnails.generateThumbnail(from: try png()))
        func held(_ items: [ClipboardItem]) -> Int {
            items.filter {
                caches.thumbnails.cachedThumbnail(for: $0.id) != nil || caches.contents.cachedContent(for: $0.id) != nil
            }.count
        }
        let items = (1...5).map { ClipboardItem.text("item \($0)") }
        for item in items {
            store.add(item)
            caches.thumbnails.storeThumbnail(picture, for: item.id)
            _ = caches.contents.content(for: item)
        }
        #expect(held(items) == 5)

        store.togglePin(id: items[0].id)
        store.removeItem(id: items[4].id)
        #expect(held(items) == 4)
        store.updateCapacity(3)  // eviction
        #expect(held(items) == 3)
        store.clearUnpinnedHistory()
        #expect(held(items) == 1)
        store.clearAllHistory()
        #expect(held(items) == 0)

    }

    @Test("CLIP-REL-05: a decode still running when its item goes does not put the picture back")
    func removedWhileDecoding() throws {
        let service = ImageThumbnailService()
        let picture = try #require(service.generateThumbnail(from: try png()))
        let id = UUID()
        service.beginDecoding(id)
        service.beginDecoding(id)
        service.removeThumbnail(for: id)
        service.finishDecoding(id, image: picture)
        service.finishDecoding(id, image: picture)
        #expect(service.cachedThumbnail(for: id) == nil)
        // Nothing is remembered about it once they are done.
        service.beginDecoding(id)
        service.finishDecoding(id, image: picture)
        #expect(service.cachedThumbnail(for: id) != nil)
    }
}
