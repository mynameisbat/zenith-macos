import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import ZenithCore

private enum FocusScene {
    case crisp, shake, portrait, flat, faint

    func image(side: Int = 256) throws -> CGImage {
        var pixels = Data()
        for y in 0..<side {
            for x in 0..<side {
                let sharpPatch = (84..<108).contains(x) && (78..<106).contains(y)
                let radius = self == .crisp || (self == .portrait && sharpPatch) ? 0 : 7
                var total = 0
                // Average 15 horizontally displaced exposures of the same vertical edges.
                for offset in -radius...radius {
                    total += ((x + 48 + offset) / 24).isMultiple(of: 2) ? 36 : 220
                }
                let value = total / (2*radius+1)
                pixels.append(UInt8(self == .flat ? 120 : self == .faint ? 120 + value/48 : value))
            }
        }
        let provider = try #require(CGDataProvider(data: pixels as CFData))
        return try #require(CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 8,
                                    bytesPerRow: side, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: [],
                                    provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
    }

    func png() throws -> Data {
        let data = NSMutableData()
        let output = try #require(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(output, try image(), nil)
        try #require(CGImageDestinationFinalize(output))
        return data as Data
    }
}

extension PhotoQualityTests {
    @Test("CP-TEST-105: motion blur, crisp subject on soft background and insufficient contrast")
    func laplacian() throws {
        let clear = try #require(try PhotoSharpness.measure(FocusScene.crisp.image()))
        let shake = try #require(try PhotoSharpness.measure(FocusScene.shake.image()))
        let portrait = try #require(try PhotoSharpness.measure(FocusScene.portrait.image()))
        #expect(!clear.isBlurry && shake.isBlurry && !portrait.isBlurry)
        // This fixture would be incorrectly flagged by the whole-image cutoff alone.
        #expect(portrait.variance < 80 && portrait.detailVariance >= 160)
        print("Laplacian global/local: crisp=\(clear.variance)/\(clear.detailVariance) shake=\(shake.variance)/\(shake.detailVariance) patch=\(portrait.variance)/\(portrait.detailVariance)")
        #expect(clear.score > shake.score && portrait.score > shake.score)
        #expect(try PhotoSharpness.measure(FocusScene.flat.image()) == nil)
        #expect(try PhotoSharpness.measure(FocusScene.faint.image()) == nil)
        #expect(try PhotoSharpness.measure(FocusScene.crisp.image(side: 16)) == nil)
        let item = try PhotoSamples.item("test")
        let sharp = try PhotoFeatures.measured(item, FocusScene.crisp.image(), vector: [1], aesthetics: 0.6, faces: [0.5])
        let soft = try PhotoFeatures.measured(item, FocusScene.shake.image(), vector: [1], aesthetics: 0.6, faces: [0.5])
        #expect(sharp.quality.advantages(over: [soft.quality]) == [.sharpness])
        #expect(PhotoQuality(aesthetics: 1, faces: [1], resolution: 1, exposure: 1, sharpness: 1).weights[.sharpness] == 0.25)
    }

    @MainActor @Test("CP-TEST-105 CP-TEST-SAFE-03: opt-in scan, protected originals and no cleanup")
    func blurPage() async throws {
        let tree = try PhotoTree()
        let blurred = try FocusScene.shake.png()
        let target = try tree.write("shake.png", blurred)
        try tree.write("shake.xmp", Data([0]))
        try tree.write("sharp.png", FocusScene.crisp.png())
        try tree.write("portrait.png", FocusScene.portrait.png())
        try tree.write("flat.png", FocusScene.flat.png())
        let source = try FolderPhotoSource(root: tree.root, whitelist: tree.whitelist)
        let model = PhotoCleanerModel()
        model.replaceSources([source])
        await model.scan()
        model.navigate(.blurry)
        #expect(!model.hasBlurScan && model.browseItems.isEmpty)
        await model.scan()
        #expect(model.hasBlurScan && model.blurUncertain == 1 && model.blurFailures == 0)
        #expect(model.browseItems.compactMap(\.name) == ["shake.png"])
        let item = try #require(model.browseItems.first)
        #expect(item.protections.contains(.sidecar))
        model.smartSelect()
        model.toggle(item.id)
        model.review()
        #expect(!model.canSubmit && model.sections.isEmpty && model.layer == .grid)
        #expect(try Data(contentsOf: target) == blurred)
        await model.remove(source.id)
        #expect(!model.hasBlurScan && model.browseItems.isEmpty)
    }

    @Test("CP-TEST-105: bad thumbnails, missing originals and revision-scoped cache")
    func blurIndex() async throws {
        let tree = try PhotoTree(), bytes = try FocusScene.shake.png()
        let db = try SQLitePhotoIndex(directory: tree.root)
        let coordinator = PhotoScanCoordinator(index: db)
        let good = try PhotoSamples.item("good", size: Int64(bytes.count))
        let bad = try PhotoSamples.item("bad", size: 3)
        let source = try PhotoSamples.source([good,bad], [bytes,Data([1,2,3])])
        let cold = try await coordinator.start(sources: [source], blur: true).result.value
        #expect(cold.blur?.failures == 1 && cold.blur?.suspected == [good.id])
        let warm = try await coordinator.start(sources: [source], blur: true).result.value
        #expect(warm.blur?.cacheHits == 1)
        let changed = try PhotoSamples.item("good", revision: "new", size: Int64(bytes.count))
        let different = try PhotoSamples.source([changed], [bytes])
        let again = try await coordinator.start(sources: [different], blur: true).result.value
        #expect(again.blur?.cacheHits == 0)
        await coordinator.forget(source.id)
        let forgotten = try await coordinator.start(sources: [different], blur: true).result.value
        #expect(forgotten.blur?.cacheHits == 0)
    }

    @Test("CP-TEST-105 CP-TEST-SAFE-09: cloud-only asset with a preview is not analyzed")
    func cloudBlur() async throws {
        let bytes = try FocusScene.shake.png()
        let item = try PhotoSamples.item("cloud", source: PhotoSamples.photos, size: nil)
        let source = FakePhotoSource(id: PhotoSamples.photos, assets: [item], originals: [:],
                                     access: .authorized, previews: [item.id:bytes])
        let result = try await PhotoScanCoordinator().start(sources: [source], blur: true).result.value
        #expect(result.blur?.suspected.isEmpty == true)
        #expect(result.unverified.contains(item.id))
    }
}
