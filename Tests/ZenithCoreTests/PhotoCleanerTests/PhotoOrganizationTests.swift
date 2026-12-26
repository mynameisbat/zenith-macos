import Foundation
import Testing
import Vision
@testable import ZenithCore

extension PhotoCleanerModelTests {
    @Test("CP-TEST-210 CP-TEST-212: organization pages are reachable")
    func organizationPages() {
        let pages = PhotoCleanerModel.Page.allCases.map { String(describing: $0) }
        for name in ["content", "videos", "filters", "history"] {
            #expect(pages.contains(name))
        }
    }
}

private typealias Sample = PhotoSamples

private func observation(_ lines: [String], codes: [VisionBarcodeType] = [], flat: Bool = false) -> VisionAnalysisResult {
    let text = lines.enumerated().map { i, line in
        VisionRecognizedTextLine(text: line, confidence: 1, normalizedBoundingBox:
            CGRect(x: 0.1, y: 0.8 - (flat ? 0 : Double(i) * 0.16), width: 0.65, height: 0.1))
    }
    return .init(textResult: .init(fullText: lines.joined(separator: "\n"), lines: text, executionDuration: 0, imageSize: .zero),
                 barcodes: codes.map { .init(payload: "https://example.invalid/private", symbology: $0,
                                              confidence: 1, normalizedBoundingBox: .zero) }, executionDuration: 0)
}

extension PhotoScreenshotTests {
    @Test("CP-TEST-203 CP-TEST-205: opt-in OCR, normalized search, session-only labels, revocation and close")
    @MainActor func contentSession() async throws {
        let tree = try PhotoTree()
        let store = try SQLitePhotoIndex(directory: tree.root)
        let item = try Sample.item("form", source: Sample.photos, size: Int64(tree.png.count))
        let source = try Sample.source([item], [tree.png])
        let analyzer = PhotoContentAnalyzer { _, options in
            #expect(options.textConfig.languages.contains(where: { $0.hasPrefix("vi-") }) && options.textConfig.languages.contains("en-US"))
            #expect(options.barcodeTypes.contains(.code128))
            return observation(["Đơn hàng", "Order number", "Điện thoại"])
        }
        let model = PhotoCleanerModel(writes: nil, coordinator: .init(index: store, contentAnalyzer: analyzer))
        model.replaceSources([source])
        await model.scan()
        model.navigate(.content)
        #expect(!model.hasContentScan && model.browseItems.isEmpty)
        await model.scan()
        for query in ["DON Hang", "đƠn hàng".decomposedStringWithCanonicalMapping, "order NUMBER"] {
            model.searchContent(query)
            #expect(model.browseItems == [item])
        }
        model.searchContent("no such term")
        #expect(model.browseItems.isEmpty)
        model.searchContent("don hang")
        model.selectContent(.documents)
        #expect(model.browseItems == [item])
        model.removeLabel(.documents, from: item.id)
        #expect(model.browseItems.isEmpty)
        model.selectContent(.all)
        #expect(model.browseItems == [item])
        model.smartSelect()
        #expect(model.sections.isEmpty)
        await source.setAccess(.denied)
        await model.refreshAccess()
        #expect(!model.hasContentScan && model.query.isEmpty && model.browseItems.isEmpty)
        await source.setAccess(.authorized)
        model.replaceSources([source])
        await model.scan()
        model.searchContent("order")
        model.close()
        #expect(!model.hasContentScan && model.query.isEmpty)
        let bytes = try Data(contentsOf: tree.root.appendingPathComponent("index.sqlite"))
        for term in ["don hang", "Đơn hàng", "order number"] {
            #expect(bytes.range(of: Data(term.utf8)) == nil)
        }
    }

    @Test("CP-TEST-204 CP-TEST-205 CP-TEST-206: presence only, layout and independent transaction evidence")
    func contentLabels() {
        let codes = PhotoContent(observation([], codes: [.qr, .ean13]))
        #expect(codes.labels == [.qr, .barcodes])
        #expect(!String(describing: codes).contains("example.invalid"))
        #expect(PhotoContent(observation([])).labels.isEmpty)
        #expect(PhotoContent(observation(["Room 309", "Floor 1", "West wing"], flat: true)).labels.isEmpty)
        for lines in [["12/05/2026", "Thanh toán", "Tổng cộng 150.000 đ"], ["Store: Sample", "Receipt", "Total $9.25"]] {
            #expect(PhotoContent(observation(lines)).labels == [.documents, .receipts])
        }
        for line in ["Room 123", "Receipt 12/10/2026", "Total $5.50", "Room 121 on 12/10/2026"] {
            #expect(!PhotoContent(observation([line])).labels.contains(.receipts))
        }
    }

    @Test("CP-TEST-203: failed vision and withdrawn permission do not leak results")
    func unavailableContent() async throws {
        let tree = try PhotoTree()
        let item = try Sample.item("img", source: Sample.photos, size: Int64(tree.png.count))
        let source = try Sample.source([item], [tree.png])
        let failing = PhotoScanCoordinator(contentAnalyzer: .init { _, _ in throw PhotoReadError.unavailable })
        let failed = try await failing.start(sources: [source], content: true).result.value
        #expect(failed.content?.failures == 1)
        let revoked = PhotoScanCoordinator(contentAnalyzer: .init { _, _ in
            await source.setAccess(.denied)
            return observation(["secret"])
        })
        let scan = try await revoked.start(sources: [source], content: true).result.value
        #expect(scan.assets.isEmpty && scan.content?.items.isEmpty != false)
    }
}

private func movie(_ key: String, size: Int64 = 3, locked: Set<PhotoProtection> = []) throws -> PhotoAsset {
    try #require(PhotoAsset(id: .file(volume: "ssd", resource: key), sources: [Sample.root], revision: "rev",
                            name: key, media: .video, byteCount: size, protections: locked))
}

extension PhotoLibrarySourceTests {
    @Test("CP-TEST-208: independent videos, decimal inclusive threshold and no Live Photo companion")
    @MainActor func videoCatalog() async throws {
        let items = try [movie("a", size: 100_000_000), movie("b", size: 99_999_999),
                         movie("side.mov", size: 125_000_000, locked: [.livePhoto]), Sample.item("still", size: 120_000_000)]
        let model = PhotoCleanerModel()
        model.replaceSources([try Sample.source(items, [nil,nil,nil,nil])])
        await model.scan()
        #expect(model.summary.count == 1)
        model.navigate(.videos)
        await model.scan()
        #expect(model.browseItems == [items[0]] && model.summary.count == 2)
        model.setVideoMinimum(99_999_999)
        #expect(model.browseItems == Array(items.prefix(2)))
        model.navigate(.duplicates)
        #expect(model.groups.isEmpty && model.summary.count == 0)
    }
}

extension PhotoDuplicateDetectorTests {
    @Test("CP-TEST-209: complete video streams, collision, last frame difference, no write path")
    @MainActor func videoDuplicates() async throws {
        let items = try [movie("a"), movie("b", locked: [.edited, .sidecar]), movie("c")]
        let a = Data([1,2,3])
        let source = try Sample.source(items, [a,a,Data([1,2,4])], chunk: 1)
        let model = PhotoCleanerModel(writes: nil, coordinator: .init(detector: .init(transform: { _ in Data(repeating: 1, count: 32) })))
        model.replaceSources([source])
        model.navigate(.videos)
        await model.scan()
        model.showVideoDuplicates(true)
        #expect(model.videoGroups.count == 1)
        #expect(Set(model.browseItems.map(\.id)) == [items[0].id,items[1].id])
        #expect(model.scanMetrics.hashed == 3 && model.scanMetrics.comparisons >= 2)
        model.toggle(items[1].id)
        model.smartSelect()
        model.review()
        #expect(model.sections.isEmpty && model.layer == .grid)
    }
}

extension PhotoCleanerModelTests {
    @Test("CP-TEST-210: calendar day, UTI, source and size intersect without retaining hidden selection")
    @MainActor func intersectFilters() async throws {
        let day = Date(timeIntervalSince1970: 86400)
        func sample(_ key: String, source: PhotoSourceID = Sample.root, size: Int64 = 3,
                    format: String = "public.png", date: Date? = day) throws -> PhotoAsset {
            let a = try Sample.item(key, source: source)
            return try #require(PhotoAsset(id: a.id, sources: [source], revision: "1", name: key, createdAt: date,
                                           byteCount: size, details: .init(format: format)))
        }
        let items = try [sample("match"), sample("small",size: 2), sample("jpeg",format: "public.jpeg"),
                         sample("old", date: day.addingTimeInterval(-86400)), sample("unknown", date: nil)]
        let data = Data([1,2,3])
        let model = PhotoCleanerModel()
        model.replaceSources([try Sample.source(items,[data,Data([1,2]),data,data,data]),
                              try Sample.source([sample("usb", source: Sample.usb)],[data])])
        await model.scan()
        model.smartSelect()
        #expect(!model.policy.selected.isEmpty)
        model.navigate(.filters)
        #expect(model.browseItems.count == 6 && model.formats == ["public.jpeg","public.png"])
        model.applyFilter(.init(day: day, format: "public.png", source: Sample.root, minimumBytes: 3))
        #expect(model.browseItems == [items[0]])
        model.review()
        #expect(model.layer == .grid && model.sections.isEmpty && model.policy.selected.isEmpty)
        model.applyFilter(.init())
        #expect(model.browseItems.count == 6)
    }
}

extension PhotoSourceComparisonTests {
    @Test("CP-TEST-211: directional results require complete opposite access")
    @MainActor func directional() async throws {
        let left = try Sample.item("left"), right = try Sample.item("right", source: Sample.photos)
        let library = try Sample.source([right], [Data([4,5,6])])
        let model = PhotoCleanerModel()
        model.replaceSources([try Sample.source([left],[Data([1,2,3])]), library])
        model.navigate(.comparison)
        await model.scan()
        #expect(model.comparison?.missing(fromFiles: true) == [left.id])
        #expect(model.comparison?.missing(fromFiles: false) == [right.id])
        #expect(model.comparison?.libraryComplete == true && model.comparison?.filesComplete == true)
        await library.setAccess(.limited([right.id]))
        await model.refreshAccess()
        #expect(model.comparison?.missing(fromFiles: true).isEmpty != false)
        await model.scan()
        #expect(model.comparison?.libraryComplete == false && model.comparison?.unverified == [left.id])
        #expect(model.comparison?.missing(fromFiles: false) == [right.id])
        await library.setAccess(.denied)
        await model.refreshAccess()
        #expect(model.comparison == nil)
    }
}

extension PhotoIndexStoreTests {
    @Test("CP-TEST-212: cap 30, reopen, no identifiers or names, clear separately")
    func cleanupHistory() async throws {
        let tree = try PhotoTree()
        let index = try SQLitePhotoIndex(directory: tree.root)
        let target = try Sample.item("private-ID", name: "/private/secret.png")
        let keeper = try Sample.item("keeper")
        let plan = try #require(PhotoCleanupPlan(scanID: UUID(), entries: [
            .init(target: target, keeper: keeper, digest: Data(repeating: 0, count: 32))]))
        let result = try #require(PhotoCleanupResult(plan: plan, outcomes: [target.id: .processed]))
        for n in 1...31 {
            try await index.recordHistory(.init(result, date: Date(timeIntervalSince1970: Double(n))))
        }
        let reopened = try SQLitePhotoIndex(directory: tree.root)
        let history = try await reopened.history()
        #expect(history.count == 30 && history.first?.date.timeIntervalSince1970 == 31)
        #expect(history.last?.date.timeIntervalSince1970 == 2)
        #expect(history.first?.files == true && history.first?.processed == 1 && history.first?.total == 1)
        let db = try Data(contentsOf: tree.root.appendingPathComponent("index.sqlite"))
        for value in ["private-ID","secret.png","private-root","keeper"] { #expect(db.range(of: Data(value.utf8)) == nil) }
        try await reopened.clearHistory()
        #expect(try await index.history().isEmpty)
    }
}

extension PhotoLibrarySourceTests {
    @Test("CP-TEST-208 CP-TEST-209: folder excludes paired MOV, disguised photos and linked video paths")
    func folderVideo() async throws {
        let tree = try PhotoTree()
        try tree.write("still.png")
        try tree.write("still.MOV", tree.png)
        try tree.write("not-video.mp4", tree.png)
        try tree.write("bad.m4v", Data())
        try FileManager.default.createSymbolicLink(at: tree.root.appendingPathComponent("alias.mov"),
                                                   withDestinationURL: tree.root.appendingPathComponent("still.png"))
        let folder = try FolderPhotoSource(root: tree.root, whitelist: tree.whitelist)
        let result = try await PhotoScanCoordinator().start(sources: [folder], videos: true).result.value
        #expect(result.assets.isEmpty && result.summary.errors == 2)
    }
}

extension PhotoLibrarySourceTests {
    /// Two lossless frames in a self-contained QuickTime movie. No codecs, cameras or external files needed to write it.
    private func quickTime(_ first: Data, _ last: Data) -> Data {
        func words(_ values: UInt32...) -> Data {
            var data = Data()
            for value in values { withUnsafeBytes(of: value.bigEndian) { data.append(contentsOf: $0) } }
            return data
        }
        func atom(_ tag: String, _ body: Data) -> Data {
            words(UInt32(body.count + 8)) + Data(tag.utf8) + body
        }
        let ftyp = atom("ftyp", Data("qt  \0\0\0\0qt  ".utf8))
        let matrix = words(65536,0,0,0,65536,0,0,0,0x40000000)
        let mvhd = atom("mvhd", words(0,0,0,1,2,65536,0x01000000,0,0) + matrix + words(0,0,0,0,0,0,2))
        let tkhd = atom("tkhd", words(7,0,0,1,0,2,0,0,0,0) + matrix + words(16 << 16,16 << 16))
        let mdhd = atom("mdhd", words(0,0,0,1,2,0))
        let hdlr = atom("hdlr", words(0) + Data("mhlrvide".utf8) + words(0,0,0,0))
        let dinf = atom("dinf", atom("dref", words(0,1) + atom("url ", words(1))))
        let visual = words(0,1,0,0,0,0,0x00100010,72 << 16,72 << 16,0)
        let png = atom("png ", visual + Data([0,1]) + Data(repeating: 0, count: 32) + words(0x0018ffff))
        var table = atom("stsd", words(0,1) + png)
        table += atom("stts", words(0,1,2,1))
        table += atom("stsc", words(0,1,1,2,1))
        table += atom("stsz", words(0,0,2,UInt32(first.count),UInt32(last.count)))
        table += atom("stco", words(0,1,UInt32(ftyp.count + 8)))
        let minf = atom("minf", atom("vmhd", words(1,0,0)) + dinf + atom("stbl",table))
        let trak = atom("trak", tkhd + atom("mdia", mdhd + hdlr + minf))
        return ftyp + atom("mdat", first + last) + atom("moov", mvhd + trak)
    }

    @Test("CP-TEST-208 CP-TEST-209: real two-frame MOV files, changed last frame, MOV beside a still")
    func localMovies() async throws {
        let tree = try PhotoTree()
        let frames = try PhotoFixtures.f100().files
        let clip = quickTime(tree.png, tree.png)
        let other = quickTime(tree.png, frames[10].data)
        try tree.write("one.mov", clip)
        try tree.write("two.MOV", clip)
        try tree.write("three.mov", other)
        try tree.write("live.heic", tree.png)
        try tree.write("live.mov", clip)
        let folder = try FolderPhotoSource(root: tree.root, whitelist: tree.whitelist)
        let result = try await PhotoScanCoordinator().start(sources: [folder], videos: true).result.value
        #expect(result.assets.count == 3)
        #expect(Sample.names(result) == [["one.mov","two.MOV"]])
        #expect(result.assets.first?.details.width == 16)
    }
}

extension PhotoLibrarySourceTests {
    @Test("CP-TEST-208: cloud originals stay unverified and outside local video totals")
    @MainActor func offlineVideos() async throws {
        let item = try #require(PhotoAsset(id: .library(library: "library", local: "clip"), sources: [Sample.photos],
                                           revision: "1", name: nil, media: .video, byteCount: 150_000_000))
        let model = PhotoCleanerModel()
        model.replaceSources([try Sample.source([item], [nil])])
        model.navigate(.videos)
        await model.scan()
        #expect(model.summary.unverified == 1 && model.browseItems.isEmpty && model.browseBytes == 0)
    }
}

extension PhotoScreenshotTests {
    @Test("CP-TEST-203: select the actual Vietnamese and English identifiers supported by accurate Vision")
    func nativeLanguages() throws {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        let supported = try request.supportedRecognitionLanguages()
        let languages = PhotoContentAnalyzer.options.textConfig.languages
        #expect(languages.allSatisfy(supported.contains))
        #expect(languages.contains { $0.hasPrefix("vi-") })
        #expect(languages.contains("en-US"))
    }
}
