import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import ZenithCore

@Suite("Local visual matching", .serialized)
struct PhotoSimilarityTests {
    @Test("CP-TEST-101: the dedicated similar photos page is reachable")
    @MainActor func destination() {
        #expect(PhotoCleanerModel.Page.allCases.map { String(describing: $0) }.contains("similar"))
    }
}

private func sample(_ name: String, _ value: Float, _ digest: UInt8, hash: UInt64 = 0, revision: Int = 2,
                    source: PhotoSourceID = PhotoSamples.root, date: Date? = nil, burst: String? = nil,
                    lock: Set<PhotoProtection> = []) throws -> VisualSample {
    let a = try PhotoSamples.item(name, source: source, locked: lock, date: date)
    let item = try #require(PhotoAsset(id: a.id, sources: [source], revision: "1", name: name, createdAt: date,
                                      byteCount: 3, protections: lock, details: .init(burstID: burst, captureDate: date)))
    return VisualSample(item: item, digest: Data(repeating: digest, count: 32),
                        features: .init(hash: hash, vector: [value], revision: revision))
}

extension PhotoSimilarityTests {
    @Test("CP-TEST-101 CP-TEST-103: fixed representative, exact collapse, revision and root isolation")
    func groups() throws {
        let a = try sample("a", 0, 1), b = try sample("b", 0.32, 2, lock: [.edited])
        let c = try sample("c", 0.64, 3), d = try sample("d", 0, 1)
        let e = try sample("e", 0, 4, revision: 1), f = try sample("f", 0, 5, source: PhotoSamples.usb)
        let groups = SimilarityDetector.matches([c,d,f,e,b,a], level: .balanced)
        #expect(groups.count == 1)
        let group = try #require(groups.first?.group)
        #expect(group.kind == .similar)
        #expect(Set(group.members.map(\.id)) == [a.item.id,b.item.id])
        #expect(group.members.contains { $0.protections.contains(.edited) })
    }

    @Test("CP-TEST-109: nested distance cutoffs and invalid descriptors")
    func levels() throws {
        let a = try sample("a", 0, 1)
        for (value, expected) in [(Float(0.1),3),(0.32,2),(0.48,1),(0.9,0),(.nan,0)] {
            let b = try sample("b", value, 2)
            let counts = SimilarityLevel.allCases.map { SimilarityDetector.matches([a,b], level: $0).count }
            #expect(counts == counts.sorted())
            #expect(counts.reduce(0,+) == expected)
        }
    }

    @Test("CP-TEST-102: half-size JPEG and PNG share pHash candidates, independent originals")
    func resized() throws {
        let big = try scene(256), small = try scene(128, type: .jpeg)
        let h1 = try PhotoFeatures.perceptualHash(big), h2 = try PhotoFeatures.perceptualHash(small)
        #expect((h1 ^ h2).nonzeroBitCount <= 8)
        let a = try sample("a", 0, 1, hash: h1), b = try sample("b", 0.1, 2, hash: h2)
        #expect(SimilarityDetector.matches([a,b], level: .balanced).first?.group.kind == .similar)
    }

    @Test("CP-TEST-NFR-04: synthetic distance contract only, independent F-AI acceptance is separate")
    func syntheticPairs() throws {
        var tp = 0, fp = 0
        for i in 0..<200 {
            let anchor = try sample("a", Float(i) / 1000, 1, hash: UInt64(i))
            let positive = try sample("b", 0.25, 2, hash: UInt64(i) ^ 1)
            let negative = try sample("c", 0.95, 3, hash: UInt64(i))
            tp += SimilarityDetector.matches([anchor,positive], level: .balanced).count
            fp += SimilarityDetector.matches([anchor,negative], level: .balanced).count
        }
        #expect(tp == 200 && fp == 0)
    }

    private func scene(_ size: Int, type: UTType = .png) throws -> CGImage {
        let ctx = try #require(CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                                         space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        ctx.scaleBy(x: CGFloat(size)/256, y: CGFloat(size)/256)
        ctx.setFillColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1)
        ctx.fill(CGRect(x: 0,y: 0,width: 256,height: 256))
        ctx.setFillColor(red: 1, green: 0.8, blue: 0.1, alpha: 1)
        ctx.fillEllipse(in: CGRect(x: 36,y: 54,width: 92,height: 104))
        ctx.fill(CGRect(x: 55,y: 187,width: 180,height: 34))
        let data = NSMutableData()
        let dest = try #require(CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, try #require(ctx.makeImage()), nil)
        try #require(CGImageDestinationFinalize(dest))
        let source = try #require(CGImageSourceCreateWithData(data, nil))
        return try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    }
}

extension PhotoGroupingTests {
    @Test("CP-TEST-104: burst ID and inferred sequence require visual evidence")
    func sequences() throws {
        let t = Date(timeIntervalSince1970: 42)
        let a = try sample("a", 0, 1, hash: 0, date: t)
        let b = try sample("b", 0.1, 2, hash: .max, date: t.addingTimeInterval(5))
        let c = try sample("c", 1, 3, date: t)
        #expect(SimilarityDetector.matches([a,b,c], level: .balanced).first?.sequence == .estimated)
        #expect(SimilarityDetector.matches([a,c], level: .wide).isEmpty)
        let x = try sample("x", 0, 4, hash: 0, burst: "burst")
        let y = try sample("y", 0.2, 5, hash: .max, burst: "burst")
        #expect(SimilarityDetector.matches([x,y], level: .balanced).first?.sequence == .burst)
    }
}

extension PhotoSimilarityTests {
    @Test("CP-TEST-103: pHash nominates a quarter turn even without matching timestamps")
    func rotatedVariant() throws {
        let image = try scene(256)
        let ctx = try #require(CGContext(data: nil, width: 256, height: 256, bitsPerComponent: 8, bytesPerRow: 0,
                                         space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        ctx.translateBy(x: 256, y: 0)
        ctx.rotate(by: .pi/2)
        ctx.draw(image, in: CGRect(x: 0,y: 0,width: 256,height: 256))
        let rotated = try #require(ctx.makeImage())
        let a = try sample("a", 0, 1, hash: PhotoFeatures.perceptualHash(image))
        let b = try sample("b", 0.2, 2, hash: PhotoFeatures.perceptualHash(rotated), lock: [.edited])
        #expect(SimilarityDetector.matches([a,b], level: .balanced).count == 1)
    }

    @Test("CP-TEST-101: a failed Vision pass preserves exact matches and blocks similar selection")
    @MainActor func failedVision() async throws {
        let tree = try PhotoTree()
        try tree.write("a.png")
        try tree.write("b.png")
        let detector = SimilarityDetector { _, _ in throw PhotoReadError.unavailable }
        let model = PhotoCleanerModel(writes: nil, coordinator: .init(similarity: detector))
        model.replaceSources([try FolderPhotoSource(root: tree.root, whitelist: tree.whitelist)])
        model.navigate(.similar)
        await model.scan()
        #expect(model.analyzedSimilar && model.skippedSimilar == 2)
        #expect(model.groups.isEmpty && model.policy.selected.isEmpty)
        model.navigate(.duplicates)
        #expect(model.groups.count == 1)
        model.smartSelect()
        #expect(model.policy.selected.count == 1)
        model.navigate(.similar)
        #expect(model.policy.selected.isEmpty)
    }

    @Test("CP-TEST-101 CP-TEST-109: identical hashes remain bounded, no transitive clustering")
    func crowdedBand() throws {
        let items = try (0..<180).map { try sample(String($0),0,UInt8($0)) }
        let groups = SimilarityDetector.matches(items, level: .balanced)
        #expect(groups.allSatisfy { (2...65).contains($0.group.members.count) })
        #expect(Set(groups.flatMap { $0.group.members.map(\.id) }).count == 180)
    }
}

extension PhotoIndexStoreTests {
    @Test("CP-TEST-111: only complete features with matching source, revision and original are reusable")
    func visualCache() async throws {
        let tree = try PhotoTree(), index = try SQLitePhotoIndex(directory: tree.root)
        let item = try PhotoSamples.item("asset"), changed = try PhotoSamples.item("asset", revision: "2")
        let digest = Data(repeating: 42, count: 32)
        let features = PhotoFeatures(hash: 57, vector: Array(repeating: 0.25, count: 768),
                                     quality: .init(aesthetics: 0.7, faces: [0.6]))
        try await index.saveFeatures(.init(item: item, digest: digest, features: features), source: PhotoSamples.root)
        let hit = try await index.features(item, source: PhotoSamples.root, digest: digest)
        #expect(hit?.hash == 57 && hit?.quality.face == 0.6)
        #expect(try await index.features(changed, source: PhotoSamples.root, digest: digest) == nil)
        #expect(try await index.features(item, source: PhotoSamples.usb, digest: digest) == nil)
        #expect(try await index.features(item, source: PhotoSamples.root, digest: Data(repeating: 1, count: 32)) == nil)
        try await index.invalidate(PhotoSamples.root)
        #expect(try await index.features(item, source: PhotoSamples.root, digest: digest) == nil)
    }
}

extension PhotoSimilarityTests {
    @Test("CP-TEST-101 CP-TEST-111: review and visual cache survive reopening without persisting selections")
    @MainActor func persistentReview() async throws {
        let tree = try PhotoTree()
        try tree.write("a.png")
        try tree.write("b.png", PhotoFixtures.f100().files[2].data)
        let folder = try FolderPhotoSource(root: tree.root, whitelist: tree.whitelist)
        let dir = tree.root.appending(path: "visual-cache")
        let preferences = tree.root.appending(path: "review-cache")
        func model(_ cold: Bool) throws -> PhotoCleanerModel {
            let detector = SimilarityDetector { item, image in
                guard cold else { Issue.record("unexpected feature extraction"); throw PhotoReadError.unavailable }
                return try PhotoFeatures.measured(item, image, vector: Array(repeating: 0.2, count: 768),
                                                  aesthetics: 0.4, faces: [])
            }
            let runner = try PhotoScanCoordinator(index: SQLitePhotoIndex(directory: dir), similarity: detector,
                                                  reviews: SQLitePhotoIndex(directory: preferences))
            let m = PhotoCleanerModel(writes: nil, coordinator: runner)
            m.replaceSources([folder])
            m.navigate(.similar)
            return m
        }
        let first = try model(true)
        await first.scan()
        let match = try #require(first.groups.first)
        first.toggleSuggestions()
        #expect(!first.suggestions)
        await first.ignore(match)
        first.close()
        let next = try model(false)
        await next.scan()
        #expect(next.hasIgnored && next.groups.isEmpty)
        await next.restoreIgnored()
        #expect(next.groups.first?.id == match.id)
        #expect(next.policy.selected.isEmpty)
    }

    @Test("CP-TEST-101 CP-TEST-SAFE-09: modified access at the end of visual analysis discards the library")
    func access() async throws {
        let item = try PhotoSamples.item("p", source: PhotoSamples.photos)
        let source = try PhotoSamples.source([item],[Data([0,1,2])])
        let input = PhotoScanResult(assets: [item])
        let detector = SimilarityDetector { _,_ in throw PhotoReadError.unavailable }
        await source.setAccess(.denied)
        let lost = await detector.analyze(input, sources: [source.id:source], index: nil, reviews: nil) { _,_ in }
        #expect(lost.assets.isEmpty && lost.failures[source.id] == .permissionDenied)
        await source.setAccess(.limited([item.id]))
        let limited = PhotoScanResult(assets: [item], limited: [source.id])
        let partial = await detector.analyze(limited, sources: [source.id:source], index: nil, reviews: nil) { _,_ in }
        #expect(partial.assets == [item] && partial.visual?.skipped == 1)
    }

    @Test("CP-TEST-103: real crop and color variants reach the candidate stage, synthetic Vision distances")
    func editing() throws {
        let image = try scene(256)
        let crop = try #require(image.cropping(to: CGRect(x: 3,y: 3,width: 250,height: 250)))
        let ctx = try #require(CGContext(data: nil, width: 256, height: 256, bitsPerComponent: 8, bytesPerRow: 0,
                                         space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let bounds = CGRect(x: 0,y: 0,width: 256,height: 256)
        ctx.draw(image, in: bounds)
        ctx.setFillColor(red: 0.4, green: 0.3, blue: 0, alpha: 0.25)
        ctx.fill(bounds)
        let color = try #require(ctx.makeImage())
        let anchor = try sample("a", 0, 1, hash: PhotoFeatures.perceptualHash(image))
        for variant in [crop,color] {
            let b = try sample("b", 0.2, 2, hash: PhotoFeatures.perceptualHash(variant), lock: [.edited])
            #expect(SimilarityDetector.matches([anchor,b], level: .balanced).count == 1)
        }
    }
}

extension PhotoGroupingTests {
    @Test("CP-TEST-104: simultaneous imports are not bursts, original EXIF capture time is preferred")
    func captureDates() async throws {
        let tree = try PhotoTree()
        let input = try #require(CGImageSourceCreateWithData(tree.png as CFData, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(input,0,nil))
        for i in 0..<2 {
            let data = NSMutableData()
            let dest = try #require(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString,1,nil))
            let stamp = "2026:09:01 08:04:0\(i)"
            let meta: [CFString:Any] = [kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal:stamp]]
            CGImageDestinationAddImage(dest, image, meta as CFDictionary)
            try #require(CGImageDestinationFinalize(dest))
            try tree.write("shot\(i).jpg", data as Data)
        }
        try tree.write("one.png")
        try tree.write("two.png", PhotoFixtures.f100().files[2].data)
        let source = try FolderPhotoSource(root: tree.root, whitelist: tree.whitelist)
        let detector = SimilarityDetector { item,_ in
            PhotoFeatures(hash: 1, vector: [item.name?.hasSuffix(".jpg") == true ? 0 : 1])
        }
        let coordinator = PhotoScanCoordinator(similarity: detector)
        let report = try await coordinator.start(sources: [source], similar: true).result.value
        let matches = try #require(report.visual?.matches[.balanced])
        #expect(matches.count == 2)
        for match in matches {
            let jpeg = match.group.members.first?.name?.hasSuffix(".jpg") == true
            #expect(match.sequence == (jpeg ? .estimated : nil))
        }
    }
}

extension PhotoSimilarityTests {
    @Test("AI15-1 CP-TEST-102: eight changes spread across all hash bytes still reach the vector comparison")
    func distributedHashChanges() throws {
        let a = try sample("a", 0, 1, hash: 0xaaaa_aaaa_5555_5555)
        let b = try sample("b", 0.20, 2, hash: 0xabab_abab_5454_5454)
        let far = try sample("c", 1, 3, hash: b.features.hash)
        #expect((a.features.hash ^ b.features.hash).nonzeroBitCount == 8)
        let matches = SimilarityDetector.matches([far,b,a], level: .balanced)
        #expect(matches.first?.group.members.map(\.id) == [a.item.id, b.item.id])
    }

    @Test("AI15-1 CP-TEST-104: a tie in a crowded timeline uses the local window, even at its tail")
    func crowdedTimeline() throws {
        let date = Date(timeIntervalSince1970: 42)
        var input = try (0..<70).map { i in
            try sample(String(format: "s%03d", i), Float(i+2), UInt8(i), hash: 0xaaaa_aaaa_aaaa_aaaa, date: date)
        }
        let a = try sample("x", 0, 80, hash: 0, date: date)
        let b = try sample("y", 0.2, 81, hash: .max, date: date)
        input += [a,b]
        #expect(SimilarityDetector.matches(input.reversed(), level: .balanced).first?.group.members.map(\.id) == [a.item.id,b.item.id])
    }
}
