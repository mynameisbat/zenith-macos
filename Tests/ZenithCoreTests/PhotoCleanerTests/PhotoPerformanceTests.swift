import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import ZenithCore

@Suite("Photo scan scale and decoding", .serialized)
struct PhotoPerformanceTests {
    @Test("CP-TEST-NFR-06: 8K PNG originals downsample to bounded thumbnails and form a single group")
    func eightK() async throws {
        let tree = try PhotoTree()
        let data = NSMutableData()
        try autoreleasepool {
            let width = 7680, height = 4320
            let pixels = Data(repeating: 72, count: width * height)
            let provider = try #require(CGDataProvider(data: pixels as CFData))
            let image = try #require(CGImage(width: width, height: height, bitsPerComponent: 8,
                bitsPerPixel: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: [], provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
            let dest = try #require(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
            CGImageDestinationAddImage(dest, image, nil)
            try #require(CGImageDestinationFinalize(dest))
        }
        for name in ["a.png", "b.png"] { try tree.write(name, data as Data) }
        let source = try FolderPhotoSource(root: tree.root, whitelist: tree.whitelist)
        let result = try await scanPhotos([source])
        #expect(result.duplicates.groups.count == 1 && result.summary.errors == 0)
        let item = try #require(result.assets.first)
        #expect(item.details.width == 7680 && item.details.height == 4320)
        let thumb = try await source.thumbnail(for: item.id, maxPixelSize: 512)
        #expect(thumb.width == 512 && thumb.height == 288)
        print("8K fixture PNG bytes=\(data.length), thumbnail=\(thumb.width)x\(thumb.height)")
    }

    @Test("CP-TEST-NFR-06: the stress manifest provides 500 disjoint blocks without seed collisions")
    func fixtureBoundaries() throws {
        var distinct = Set<Data>()
        for i in [0, 1, 3, 4, 99, 100, 255, 256, 499] {
            let block = try PhotoFixtures.f100(block: i)
            let payloads = Set(block.files.map(\.data))
            #expect(payloads.count == 71 && distinct.isDisjoint(with: payloads))
            distinct.formUnion(payloads)
        }
    }
}

extension PhotoScanCoordinatorTests {
    @MainActor @Test("CP-TEST-NFR-05: cancel 10 times per stage, separate UI acknowledgement from drain")
    func cancelLatency() async throws {
        for stage in ["list", "chunk", "waiting"] {
            var acknowledgements = [Double](), drains = [Double]()
            for _ in 0..<10 {
                let client = LibraryDouble(block: stage)
                let model = PhotoCleanerModel()
                model.replaceSources([PhotosLibrarySource(client: client, hasUsageDescription: true)])
                let scan = Task { await model.scan() }
                let deadline = ContinuousClock.now + .seconds(3)
                while await !client.waiting && ContinuousClock.now < deadline {
                    try await Task.sleep(for: .milliseconds(1))
                }
                try #require(await client.waiting)
                let start = ContinuousClock.now
                model.cancel()
                let acknowledged = ContinuousClock.now
                #expect(model.phase == .stopping && !model.canScan)
                #expect(start.duration(to: acknowledged) <= .milliseconds(500))
                await scan.value
                let end = ContinuousClock.now
                #expect(model.phase == .cancelled && model.canScan && model.groups.isEmpty)
                acknowledgements.append(milliseconds(start.duration(to: acknowledged)))
                drains.append(milliseconds(acknowledged.duration(to: end)))
                await client.late()
            }
            for (label, series) in [("UI", acknowledgements), ("drain", drains)] {
                let sorted = series.sorted()
                print("cancel \(stage) \(label) ms median=\((sorted[4]+sorted[5])/2) max=\(sorted[9])")
            }
        }
    }

    private func milliseconds(_ time: Duration) -> Double {
        Double(time.components.seconds) * 1000 + Double(time.components.attoseconds) / 1e15
    }
}
