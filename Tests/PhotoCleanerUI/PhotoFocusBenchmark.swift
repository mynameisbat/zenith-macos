import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers
@testable import ZenithCore

/// Three known textures repeated over distinct virtual files. This checks throughput and cache reuse,
/// not real-world precision. No user photos, Photos authorization or writes to original files.
@main
struct PhotoFocusBenchmark {
    private static func fixture(_ mode: Int) -> Data {
        let width = 384, height = 256
        var pixels = Data()
        for y in 0..<height {
            for x in 0..<width {
                let pos = x + y / 48
                let level: Int
                switch mode {
                case 0: level = 105
                case 1: level = pos % 64 < 32 ? 20 : 220
                default: level = Int(100 + 75 * sin(Double(pos) / 16))
                }
                pixels.append(UInt8(level))
            }
        }
        let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width,
                            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: [],
                            provider: CGDataProvider(data: pixels as CFData)!, decode: nil,
                            shouldInterpolate: false, intent: .defaultIntent)!
        let bytes = NSMutableData()
        let dest = CGImageDestinationCreateWithData(bytes, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, image, nil)
        precondition(CGImageDestinationFinalize(dest))
        return bytes as Data
    }

    static func main() async throws {
        let root = PhotoSourceID.folder(volume: "mock", root: "focus")
        let variants = (0..<3).map(fixture)
        var assets: [PhotoAsset] = []
        var payload: [PhotoAsset.ID: Data] = [:]
        var expected = Set<PhotoAsset.ID>()
        for n in 0..<1000 {
            let bytes = variants[n % 3]
            let id = PhotoAsset.ID.file(volume: "mock", resource: String(n))
            assets.append(PhotoAsset(id: id, sources: [root], revision: "one", name: nil, byteCount: Int64(bytes.count))!)
            payload[id] = bytes
            if n % 3 == 2 { expected.insert(id) }
        }
        guard let canonical = realpath(CommandLine.arguments[1], nil) else { throw CocoaError(.fileNoSuchFile) }
        defer { free(canonical) }
        let folder = URL(fileURLWithPath: String(cString: canonical), isDirectory: true).appending(path: UUID().uuidString)
        let coordinator = try PhotoScanCoordinator(index: SQLitePhotoIndex(directory: folder))
        let source = FakePhotoSource(id: root, assets: assets, originals: payload, access: .authorized)
        print("1,000 virtual images, 3 PNG patterns, 384×256, logical bytes \(payload.values.reduce(0) { $0 + $1.count })")
        for pass in 0..<2 {
            let start = ContinuousClock.now
            let result = try await coordinator.start(sources: [source], blur: true).result.value
            let time = start.duration(to: .now)
            let report = result.blur!
            print("pass=\(pass) wall=\(time) suspected=\(report.suspected.count) flat=\(report.uncertain) failures=\(report.failures) hits=\(report.cacheHits)")
            precondition(result.phase == .completed && report.cacheHits == pass * 1000 && report.failures == 0)
            precondition(report.suspected == expected && report.uncertain == 334 && result.assets.count == 1000)
        }
    }
}
