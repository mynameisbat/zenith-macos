import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import ZenithCore

@Suite("GIFWriterTests")
struct GIFWriterTests {
    private static let width = 320
    private static let height = 200

    /// Coloured bands with a square that moves, or stands still.
    private static func picture(_ index: Int, moving: Bool = true, width: Int = width, height: Int = height) throws -> CGImage {
        let sRGB = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: sRGB, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        for band in 0..<8 {
            context.setFillColor(red: CGFloat(band) / 8, green: 0.5, blue: 1 - CGFloat(band) / 8, alpha: 1)
            context.fill(CGRect(x: 0, y: band * height / 8, width: width, height: height / 8 + 1))
        }
        context.setFillColor(red: 1, green: 1, blue: 0, alpha: 1)
        context.fill(CGRect(x: moving ? (index * 11) % (width - 40) : 20, y: height / 3, width: 40, height: 40))
        return try #require(context.makeImage())
    }

    private static func pixels(_ image: CGImage) throws -> [UInt8] {
        let sRGB = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        try bytes.withUnsafeMutableBytes { raw in
            let context = try #require(CGContext(
                data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: sRGB, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return bytes
    }

    private static func difference(_ a: [UInt8], _ b: [UInt8]) -> Double {
        Double(zip(a, b).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }) / Double(a.count)
    }

    private static func temporaryGIF() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("zenith-gif-\(UUID().uuidString).gif")
    }

    private static func write(_ count: Int, moving: Bool = true, to url: URL) throws {
        let writer = try GIFWriter(url: url, frameDelay: 0.12)
        for index in 0..<count { try writer.add(try picture(index, moving: moving)) }
        try writer.finish()
    }

    @Test("GIF-01: every frame arrives, in order, with its delay, and the file repeats", arguments: [1, 4, 5, 6, 10, 23])
    func framesArrive(count: Int) throws {
        let url = Self.temporaryGIF()
        defer { try? FileManager.default.removeItem(at: url) }
        try Self.write(count, to: url)

        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        #expect(CGImageSourceGetStatus(source) == .statusComplete)
        #expect(CGImageSourceGetCount(source) == count)
        let file = try #require(CGImageSourceCopyProperties(source, nil) as? [CFString: Any])
        #expect((file[kCGImagePropertyGIFDictionary] as? [CFString: Any])?[kCGImagePropertyGIFLoopCount] as? Int == 0)
        for index in 0..<count {
            let frame = try #require(CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any])
            let gif = try #require(frame[kCGImagePropertyGIFDictionary] as? [CFString: Any])
            #expect(gif[kCGImagePropertyGIFUnclampedDelayTime] as? Double == 0.12)
            let shown = try #require(CGImageSourceCreateImageAtIndex(source, index, nil))
            let difference = Self.difference(try Self.pixels(shown), try Self.pixels(try Self.picture(index)))
            #expect(difference < 3, "frame \(index)")
        }
    }

    @Test("GIF-02: a picture that does not change keeps all its frames")
    func stillPicture() throws {
        let url = Self.temporaryGIF()
        defer { try? FileManager.default.removeItem(at: url) }
        try Self.write(17, moving: false, to: url)
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        #expect(CGImageSourceGetCount(source) == 17)
    }

    @Test("GIF-03: the file is hardly larger than one ImageIO writes at once")
    func fileSize() throws {
        let url = Self.temporaryGIF()
        let reference = Self.temporaryGIF()
        defer { for file in [url, reference] { try? FileManager.default.removeItem(at: file) } }
        try Self.write(60, to: url)
        let destination = try #require(CGImageDestinationCreateWithURL(reference as CFURL, UTType.gif.identifier as CFString, 60, nil))
        for index in 0..<60 { CGImageDestinationAddImage(destination, try Self.picture(index), nil) }
        #expect(CGImageDestinationFinalize(destination))
        let sizes = try [url, reference].map { try Data(contentsOf: $0).count }
        #expect(Double(sizes[0]) < Double(sizes[1]) * 1.6, "\(sizes)")
    }

    @Test("GIF-04: memory does not grow with the length of the clip")
    func memory() throws {
        let url = Self.temporaryGIF()
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try GIFWriter(url: url, frameDelay: 0.1)
        let before = Self.peakFootprint()
        // 200 MB of pixels; ImageIO alone needs about 570 MB for them.
        for index in 0..<200 { try autoreleasepool { try writer.add(try Self.picture(index, width: 640, height: 400)) } }
        try writer.finish()
        #expect(Self.peakFootprint() - before < 120_000_000)
    }

    @Test("GIF-05: no frames, no GIF")
    func noFrames() throws {
        let url = Self.temporaryGIF()
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(throws: RecordingExportError.self) { try GIFWriter(url: url, frameDelay: 0.1).finish() }
    }

    @Test("GIF-06: a GIF cut short anywhere is refused, not read past its end")
    func truncated() throws {
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, UTType.gif.identifier as CFString, 2, nil))
        for index in 0..<2 { CGImageDestinationAddImage(destination, try Self.picture(index, width: 24, height: 16), nil) }
        #expect(CGImageDestinationFinalize(destination))
        let bytes = [UInt8](data as Data)
        #expect(GIFBlocks(bytes)?.frames.count == 2)
        for length in 0..<bytes.count { #expect(GIFBlocks(Array(bytes.prefix(length))) == nil, "\(length)") }
        #expect(GIFBlocks([UInt8](repeating: 0x21, count: 200)) == nil)
    }

    private static func peakFootprint() -> Int64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? info.ledger_phys_footprint_peak : 0
    }
}
