import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import Synchronization
import CryptoKit
import Foundation

/// Separate from synthetic CI. Missing labels, unavailable Vision and unreadable originals fail this run.
@main
struct PhotoEvaluation {
    struct Manifest: Decodable {
        let version: String
        let license: String
        let source: String
        let reviewers: [String]
        let calibrationScenes: [String]
        let scenes: [String: String] // SHA-256 → scene ID
        let pairs: [Pair]
    }

    struct Pair: Decodable {
        let a, b, category: String
        let similar: Bool
    }

    enum Failure: Error { case invalidManifest, incomplete, belowThreshold }

    struct Metrics {
        var tp = 0, fp = 0, fn = 0, tn = 0
        mutating func add(_ expected: Bool, _ actual: Bool) {
            switch (expected, actual) {
            case (true, true): tp += 1
            case (false, true): fp += 1
            case (true, false): fn += 1
            case (false, false): tn += 1
            }
        }
        var precision: Double { Double(tp) / Double(max(1,tp+fp)) }
        var recall: Double { Double(tp) / Double(max(1,tp+fn)) }
    }

    static func main() async {
        let args = Array(CommandLine.arguments.dropFirst())
        do {
            switch args.first {
            case "--fixture-check": try aspectBenchmark(checkOnly: true)
            case "--aspect-benchmark": try aspectBenchmark(checkOnly: false)
            case "--probe":
                let data = try PhotoFixtures.f100().files[0].data
                guard let image = ImageThumbnailService.shared.generateThumbnail(from: data) else { throw Failure.incomplete }
                let features = try PhotoFeatures.extract(fixture(0), image)
                print("Native Vision probe revision=\(features.revision) length=\(features.vector.count)")
            case "--benchmark": _ = try synthetic(vision: false)
            case "--vision-benchmark": _ = try synthetic(vision: true)
            case "--calibrate-synthetic": try calibrate()
            case "--pair-check":
                let labels = scenePairs((0..<48).map(String.init))
                let resize = labels.count(where: \.similar)
                let unique = Set(labels.map { [$0.a,$0.b].sorted() }).count
                print("resize=\(resize) different=\(labels.count-resize) unique=\(unique)")
            case "--validate" where args.count == 2:
                let manifest = try validate(Data(contentsOf: URL(fileURLWithPath: args[1])))
                print("Schema only pairs=\(manifest.pairs.count)")
            case let path? where path.hasPrefix("/") && args.count == 1:
                try await evaluate(URL(fileURLWithPath: path))
            default: throw Failure.invalidManifest
            }
        } catch {
            let code = error as NSError
            print("Evaluation unavailable or failed. Domain=\(code.domain) code=\(code.code)")
            exit(1)
        }
    }

    static func validate(_ data: Data) throws -> Manifest {
        let manifest = try JSONDecoder().decode(Manifest.self, from: data)
        func normalized(_ value: String) -> String {
            value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }
        let categories = Set(["similar","different","burst","portrait","night","screenshot"])
        let positives = manifest.pairs.count(where: \.similar)
        let unique = Set(manifest.pairs.map { [$0.a,$0.b].sorted() })
        let reviewers = Set(manifest.reviewers.map(normalized))
        let calibration = Set(manifest.calibrationScenes.map(normalized))
        let scenes = Set(manifest.scenes.values.map(normalized))
        guard [manifest.version, manifest.license, manifest.source].allSatisfy({ !normalized($0).isEmpty }),
              reviewers.count >= 2, !reviewers.contains(""),
              !calibration.isEmpty, !calibration.contains(""), !scenes.contains(""),
              calibration.isDisjoint(with: scenes),
              manifest.scenes.keys.allSatisfy({ key in
                  key.utf8.count == 64 && key.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
              }),
              unique.count == manifest.pairs.count, positives >= 200, manifest.pairs.count - positives >= 200,
              Set(manifest.pairs.map(\.category)) == categories,
              manifest.pairs.allSatisfy({ $0.a != $0.b && manifest.scenes[$0.a] != nil && manifest.scenes[$0.b] != nil })
        else { throw Failure.invalidManifest }
        return manifest
    }

    static func hex(_ digest: Data) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }

    static func evaluate(_ url: URL) async throws {
        let data = try Data(contentsOf: url)
        let manifest = try validate(data)
        let folder = url.deletingLastPathComponent().appending(path: "images")
        let rules = CleanerWhitelistService(storageURL: URL.temporaryDirectory.appending(path: UUID().uuidString))
        let source = try FolderPhotoSource(root: folder, whitelist: rules)
        let features = Mutex<[PhotoAsset.ID: PhotoFeatures]>([:])
        let detector = SimilarityDetector { asset, image in
            let value = try PhotoFeatures.extract(asset, image)
            features.withLock { $0[asset.id] = value }
            return value
        }
        let result = try await PhotoScanCoordinator(similarity: detector).start(sources: [source], similar: true).result.value
        guard result.phase == .completed, let report = result.visual, report.skipped == 0,
              report.evidence.count == manifest.scenes.count, result.summary.errors == 0,
              result.summary.unverified == 0, result.assets.count == report.evidence.count,
              Set(report.evidence.values.map(hex)) == Set(manifest.scenes.keys) else { throw Failure.incomplete }
        let samples = try result.assets.map { item in
            guard let digest = report.evidence[item.id], let value = features.withLock({ $0[item.id] })
            else { throw Failure.incomplete }
            return VisualSample(item: item, digest: digest, features: value)
        }
        print("Manifest SHA256=\(hex(Data(SHA256.hash(data: data))))")
        let metrics = try score(samples, pairs: manifest.pairs, matches: report.matches)
        guard metrics.precision >= 0.95 && metrics.recall >= 0.85 else { throw Failure.belowThreshold }
        print("balanced accepted=true")
    }

    // Each dataset represents one folder, with exactly one original per digest.
    static func score(_ samples: [VisualSample], pairs: [Pair],
                      matches: [SimilarityLevel: [PhotoMatch]]) throws -> Metrics {
        let ordered = samples.sorted { $0.item.id.fields.lexicographicallyPrecedes($1.item.id.fields) }
        let keys = ordered.map { hex($0.digest) }
        let byID = Dictionary(uniqueKeysWithValues: zip(ordered.map(\.item.id), keys))
        let positions = Dictionary(uniqueKeysWithValues: zip(keys, ordered.indices))
        var positives: [Int: Set<Int>] = [:]
        for pair in pairs where pair.similar {
            guard let a = positions[pair.a], let b = positions[pair.b] else { throw Failure.incomplete }
            positives[min(a,b), default: []].insert(max(a,b))
        }
        let candidates = VisualCandidates(ordered)
        var missed = 0
        for (i, expected) in positives {
            missed += expected.subtracting(candidates.neighbors(i)).count
        }
        print("revision=2 algorithm=\(SimilarityDetector.version) candidateMisses=\(missed) positives=\(pairs.count(where: \.similar))")
        var balanced = Metrics()
        for level in SimilarityLevel.allCases {
            var membership: [String: Data] = [:]
            for match in matches[level] ?? [] {
                for asset in match.group.members {
                    guard let digest = byID[asset.id], membership[digest] == nil else { throw Failure.incomplete }
                    membership[digest] = match.signature
                }
            }
            var all = Metrics(), detail: [String: Metrics] = [:]
            for pair in pairs {
                let positive = membership[pair.a] != nil && membership[pair.a] == membership[pair.b]
                all.add(pair.similar, positive)
                detail[pair.category, default: Metrics()].add(pair.similar, positive)
            }
            detail["overall"] = all
            for key in detail.keys.sorted() {
                guard let m = detail[key] else { continue }
                print("\(level) \(key) TP=\(m.tp) FP=\(m.fp) FN=\(m.fn) TN=\(m.tn) precision=\(m.precision) recall=\(m.recall) cutoff=\(level.cutoff)")
            }
            if level == .balanced { balanced = all }
        }
        return balanced
    }

    // A second, fixed experiment. Derive the JPEG from the same master rather
    // than drawing the two inputs independently. Never read a user library.
    static func encoded(_ image: CGImage, type: UTType) throws -> Data {
        let bytes = NSMutableData()
        guard let writer = CGImageDestinationCreateWithData(bytes, type.identifier as CFString, 1, nil)
        else { throw Failure.incomplete }
        let settings = [kCGImageDestinationLossyCompressionQuality: 0.78] as CFDictionary
        CGImageDestinationAddImage(writer, image, type == .jpeg ? settings : nil)
        guard CGImageDestinationFinalize(writer) else { throw Failure.incomplete }
        return bytes as Data
    }

    static func aspectBenchmark(checkOnly: Bool) throws {
        let sizes = [(960,640), (640,960), (960,540), (540,960)]
        var originals = [Data]()
        for (index, (w, h)) in sizes.enumerated() {
            for n in 0..<6 {
                let pair = try autoreleasepool {
                    let master = try scene(200+index*6+n, side: 960)
                    guard let crop = master.cropping(to: CGRect(x: (960-w)/2, y: (960-h)/2, width: w, height: h))
                    else { throw Failure.incomplete }
                    let png = try encoded(crop, type: .png)
                    guard let small = ImageThumbnailService.shared.generateThumbnail(from: png, maxPixelDimension: 240+n*16)
                    else { throw Failure.incomplete }
                    return [png, try encoded(small, type: .jpeg)]
                }
                originals += pair
            }
        }
        print("synthetic aspect PNG=24 JPEG=24 independent F-AI pending")
        for side in [512, 192] {
            var samples = [VisualSample]()
            for (i, data) in originals.enumerated() {
                let (w,h) = sizes[i/12]
                guard let image = ImageThumbnailService.shared.generateThumbnail(from: data, maxPixelDimension: side),
                      abs(image.width*h - image.height*w) <= max(w,h),
                      max(image.width,image.height) == min(side, i.isMultiple(of: 2) ? 960 : 240+(i/2%6)*16)
                else { throw Failure.incomplete }
                if i.isMultiple(of: 12) { print("side=\(side) \(image.width)x\(image.height) pairs=6") }
                if checkOnly { continue }
                let asset = try fixture(i)
                samples.append(.init(item: asset, digest: Data(SHA256.hash(data: data)),
                                     features: try PhotoFeatures.extract(asset, image)))
            }
            if checkOnly { continue }
            let ids = samples.map { hex($0.digest) }
            guard Set(ids).count == 48 else { throw Failure.incomplete }
            let matches = Dictionary(uniqueKeysWithValues: SimilarityLevel.allCases.map {
                ($0, SimilarityDetector.matches(samples, level: $0))
            })
            _ = try score(samples, pairs: scenePairs(ids), matches: matches)
        }
    }

    static func fixture(_ id: Int) throws -> PhotoAsset {
        guard let asset = PhotoAsset(id: .file(volume: "test", resource: String(format: "%05d", id)),
                                     sources: [.folder(volume: "test", root: "fixture")],
                                     revision: "1", name: nil, byteCount: 1) else { throw Failure.incomplete }
        return asset
    }

    // Exhaustive labels are limited to the small generated corpus, never library scans.
    static func scenePairs(_ ids: [String]) -> [Pair] {
        var labels: [Pair] = []
        for i in ids.indices {
            for j in (i+1)..<ids.count {
                let sameScene = i/2 == j/2
                labels.append(.init(a: ids[i], b: ids[j], category: sameScene ? "resize" : "different",
                                    similar: sameScene))
            }
        }
        return labels
    }

    // This diagnostic cannot change the app or use the independent manifest.
    static func calibrate() throws {
        var best = 0, bestScore = -1.0
        for side in [0, 128, 192, 256] {
            print("split=development side=\(side)")
            let m = try synthetic(vision: true, target: side)
            let f1 = 2 * Double(m.tp) / Double(max(1, 2*m.tp+m.fp+m.fn))
            if f1 > bestScore { best = side; bestScore = f1 }
        }
        print("split=unseen baseline side=0")
        _ = try synthetic(vision: true, seed: 100)
        print("split=unseen selected side=\(best)")
        if best != 0 { _ = try synthetic(vision: true, seed: 100, target: best) }
    }

    static func synthetic(vision: Bool, seed: Int = 0, target: Int = 0) throws -> Metrics {
        print("synthetic \(vision ? "Vision" : "vectors") only, independent F-AI pending")
        var samples: [VisualSample] = [], pairs: [Pair] = []
        for i in 0..<(vision ? 24 : 400) {
            let distance: Float
            switch i {
            case 0..<100: distance = 0.20
            case 100..<180: distance = 0.30
            case 180..<200: distance = 0.48
            case 200..<205: distance = 0.33
            case 205..<230: distance = 0.50
            default: distance = 0.8
            }
            let baseHash = photoKey(["hash",String(i)]).prefix(8).reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
            for offset in 0...1 {
                let id = 2*i + offset, asset = try fixture(id)
                let features: PhotoFeatures
                if vision {
                    let original = try scene(seed+i, side: offset == 0 ? 384 : 192)
                    let input: CGImage
                    if target == 0 {
                        input = original
                    } else {
                        guard let context = canvas(target) else { throw Failure.incomplete }
                        context.interpolationQuality = .high
                        context.draw(original, in: CGRect(x: 0, y: 0, width: target, height: target))
                        guard let image = context.makeImage() else { throw Failure.incomplete }
                        input = image
                    }
                    features = try PhotoFeatures.extract(asset, input)
                } else {
                    let hash = offset == 0 ? baseHash : baseHash ^ 0x0101_0101_0101_0101
                    features = .init(hash: hash, vector: [Float(i)*2, offset == 0 ? 0 : distance])
                }
                samples.append(.init(item: asset, digest: photoKey(["fixture", String(id)]), features: features))
            }
            if !vision {
                let a = hex(samples[2*i].digest), b = hex(samples[2*i+1].digest)
                pairs.append(.init(a: a, b: b, category: "distance", similar: i < 200))
            }
        }
        if vision { pairs = scenePairs(samples.map { hex($0.digest) }) }
        let matches = Dictionary(uniqueKeysWithValues: SimilarityLevel.allCases.map {
            ($0, SimilarityDetector.matches(samples, level: $0))
        })
        return try score(samples, pairs: pairs, matches: matches)
    }

    static func canvas(_ side: Int) -> CGContext? {
        CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    }

    // Render the same composition at two scales. The seed fixes shape, geometry and colour.
    static func scene(_ seed: Int, side: Int) throws -> CGImage {
        guard let c = canvas(side) else { throw Failure.incomplete }
        c.scaleBy(x: CGFloat(side)/256, y: CGFloat(side)/256)
        c.setFillColor(gray: 0.94, alpha: 1)
        c.fill(CGRect(x: 0, y: 0, width: 256, height: 256))
        for i in 0..<9 {
            let v = Array(photoKey([String(seed),String(i)]))
            c.setFillColor(red: CGFloat(v[0])/255, green: CGFloat(v[1])/255, blue: CGFloat(v[2])/255, alpha: 1)
            let rect = CGRect(x: Int(v[3])%190, y: Int(v[4])%190, width: 18+Int(v[5])%100, height: 18+Int(v[6])%100)
            if v[7].isMultiple(of: 2) { c.fill(rect) } else { c.fillEllipse(in: rect) }
        }
        guard let image = c.makeImage() else { throw Failure.incomplete }
        return image
    }
}
