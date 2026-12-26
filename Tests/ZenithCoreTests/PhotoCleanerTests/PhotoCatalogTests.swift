import Darwin
import Foundation
import Testing
@testable import ZenithCore

extension PhotoScreenshotTests {
    @Test("CP-TEST-201: capture metadata survives rename, a filename alone is insufficient")
    @MainActor func folderEvidence() async throws {
        let tree = try PhotoTree()
        let url = try tree.write("capture.png")
        let tag = try PropertyListSerialization.data(fromPropertyList: true, format: .binary, options: 0)
        let status = tag.withUnsafeBytes {
            setxattr(url.path, "com.apple.metadata:kMDItemIsScreenCapture", $0.baseAddress, $0.count, 0, 0)
        }
        try #require(status == 0)
        let renamed = tree.root.appendingPathComponent("report.png")
        try FileManager.default.moveItem(at: url, to: renamed)
        try tree.write("Screenshot 2026-12-16.png")
        let folder = try FolderPhotoSource(root: tree.root, whitelist: tree.whitelist)
        let model = PhotoCleanerModel()
        model.replaceSources([folder])
        await model.scan()
        model.smartSelect()
        #expect(model.policy.selected.count == 1)
        model.navigate(.screenshots)
        #expect(model.browseItems.compactMap(\.name) == ["report.png"])
        #expect(model.policy.selected.isEmpty && model.groups.isEmpty)
        let shot = try #require(model.browseItems.first)
        model.toggle(shot.id)
        model.smartSelect()
        model.review()
        model.confirm(.files)
        #expect(model.approvalID == nil && model.layer == .grid && model.sections.isEmpty)
        model.openPreview(shot.id)
        #expect(model.current == shot)
        model.back()
        model.navigate(.duplicates)
        #expect(model.groups.count == 1 && model.policy.selected.isEmpty)
        #expect(try Data(contentsOf: renamed) == tree.png)
    }

    @Test("CP-TEST-202: local calendar days, strict boundaries across DST, capture before creation and undated")
    @MainActor func timeline() async throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let now = try #require(calendar.date(from: .init(year: 2026, month: 3, day: 10, hour: 0, minute: 15)))
        let clock = ManualPhotoClock()
        await clock.advance(by: now.timeIntervalSince1970)
        let days = [6,7,8,29,30,31,89,90,91]
        func shot(_ days: Int?, capture: Bool = false) throws -> PhotoAsset {
            let date = days.flatMap { calendar.date(byAdding: .day, value: -$0, to: now) }
            let key = days.map(String.init) ?? "unknown"
            return try #require(PhotoAsset(id: .file(volume: "ssd", resource: key), sources: [PhotoSamples.root],
                                           revision: "1", name: key, createdAt: capture ? now : date,
                                           byteCount: Int64((days ?? 0) + 1),
                                           details: .init(captureDate: capture ? date : nil, isScreenshot: true)))
        }
        let items = try days.map { try shot($0, capture: $0 == 8) } + [shot(nil)]
        let source = try PhotoSamples.source(items, Array(repeating: nil, count: items.count))
        let model = PhotoCleanerModel(writes: nil, coordinator: .init(clock: clock), calendar: calendar)
        model.replaceSources([source])
        model.navigate(.screenshots)
        await model.scan()
        #expect(model.browseItems.count == 10)
        await clock.advance(by: 86400 * 5)
        for (age, cutoff) in [(PhotoScreenshotAge.over7,7),(.over30,30),(.over90,90)] {
            model.setAge(age)
            #expect(model.browseItems.compactMap(\.name) == days.filter { $0 > cutoff }.map(String.init))
        }
        model.setAge(.undated)
        #expect(model.browseItems.compactMap(\.name) == ["unknown"])
        model.setAge(.over90)
        await model.scan()
        #expect(model.browseItems.count == 3)
        model.close()
        #expect(model.browseItems.isEmpty)
    }
}

extension PhotoCleanerModelTests {
    @Test("CP-TEST-207: decimal bytes, inclusive boundary, protected RAW, descending size and no write path")
    func largePhotos() async throws {
        let items = try [9_999_999,10_000_000,10_000_001].map {
            try PhotoSamples.item(String($0), size: Int64($0), locked: $0 > 10_000_000 ? [.raw] : [])
        }
        let model = PhotoCleanerModel()
        model.replaceSources([try PhotoSamples.source(items, [nil,nil,nil])])
        model.navigate(.large)
        await model.scan()
        #expect(model.minimumBytes == 10_000_000)
        #expect(model.browseItems == [items[2],items[1]])
        #expect(model.browseBytes == 20_000_001)
        #expect(model.browseItems.first?.protections.contains(.raw) == true)
        model.smartSelect()
        model.toggle(items[1].id)
        model.keep(items[2].id)
        model.review()
        #expect(model.policy.selected.isEmpty && model.layer == .grid && !model.canSubmit)
        model.movePhoto(-1)
        #expect(model.focus == items[1].id)
        model.setMinimumBytes(9_999_999)
        #expect(model.browseItems == Array(items.reversed()))
        model.setMinimumBytes(0)
        #expect(model.minimumBytes == 9_999_999)
        model.setMinimumBytes(.max)
        #expect(model.browseItems.isEmpty && model.focus == nil)
        model.navigate(.overview)
        #expect(model.browseItems.isEmpty)
    }
}
