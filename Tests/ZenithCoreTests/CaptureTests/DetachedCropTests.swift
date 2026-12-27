import Testing
import Foundation
import CoreGraphics
@testable import ZenithCore

@Suite("DetachedCropTests")
struct DetachedCropTests {

    private static let width = 64
    private static let height = 48
    private static let rect = CGRect(x: 5, y: 7, width: 20, height: 10)
    private static let bgra = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
    private static let rgba = CGImageAlphaInfo.premultipliedLast.rawValue

    /// Set by the data provider when CoreGraphics lets go of the source's pixels.
    private final class Source {
        let released = UnsafeMutablePointer<Bool>.allocate(capacity: 1)
        init() { released.initialize(to: false) }
        deinit { released.deallocate() }

        func image(
            _ bytes: [UInt8], space: CGColorSpace, bitmapInfo: UInt32, bitsPerComponent: Int = 8
        ) -> CGImage? {
            let data = UnsafeMutablePointer<UInt8>.allocate(capacity: bytes.count)
            data.initialize(from: bytes, count: bytes.count)
            guard let provider = CGDataProvider(dataInfo: released, data: data, size: bytes.count, releaseData: { info, data, _ in
                info?.assumingMemoryBound(to: Bool.self).pointee = true
                UnsafeMutableRawPointer(mutating: data).deallocate()
            }) else { return nil }
            let pixelBytes = bytes.count / (DetachedCropTests.width * DetachedCropTests.height)
            return CGImage(
                width: DetachedCropTests.width, height: DetachedCropTests.height, bitsPerComponent: bitsPerComponent,
                bitsPerPixel: pixelBytes * 8, bytesPerRow: DetachedCropTests.width * pixelBytes, space: space,
                bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo), provider: provider, decode: nil,
                shouldInterpolate: false, intent: .defaultIntent
            )
        }
    }

    /// Valid premultiplied pixels with every alpha, different everywhere.
    private static func bytes(opaque: Bool) -> [UInt8] {
        (0..<(width * height)).flatMap { i -> [UInt8] in
            let alpha = opaque ? 255 : i % 256
            let color = [i % 251, (i * 7) % 241, (i * 13) % 239].map { UInt8($0 * alpha / 255) }
            return color + [UInt8(alpha)]  // alpha last in memory, for little-endian BGRA and for RGBA
        }
    }

    private static func stored(_ image: CGImage) -> [UInt8] {
        let data = image.dataProvider!.data! as Data
        let row = image.width * image.bitsPerPixel / 8
        return (0..<image.height).flatMap { data[($0 * image.bytesPerRow)..<($0 * image.bytesPerRow + row)] }
    }

    private static func expected(_ bytes: [UInt8], _ rect: CGRect) -> [UInt8] {
        (Int(rect.minY)..<Int(rect.maxY)).flatMap { y in
            bytes[((y * width + Int(rect.minX)) * 4)..<((y * width + Int(rect.maxX)) * 4)]
        }
    }

    @Test("CROP-01: the source goes while the crop is held, with the same bytes, format and colour space")
    func detaches() throws {
        let noneSkip = CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        for name in [CGColorSpace.sRGB, CGColorSpace.displayP3] {
            let space = try #require(CGColorSpace(name: name))
            for info in [Self.bgra, Self.rgba, noneSkip] {
                let bytes = Self.bytes(opaque: info == noneSkip)
                let source = Source()
                let crop: CGImage = try autoreleasepool {
                    let image = try #require(source.image(bytes, space: space, bitmapInfo: info))
                    return try #require(image.detachedCrop(to: Self.rect))
                }
                #expect(source.released.pointee, "\(name) \(info)")
                #expect(crop.width == 20 && crop.height == 10)
                #expect(crop.colorSpace?.name == name)
                #expect(crop.bitmapInfo.rawValue == info)
                #expect(crop.bitsPerComponent == 8)
                #expect(Self.stored(crop) == Self.expected(bytes, Self.rect), "\(name) \(info)")
            }
        }
    }

    @Test("CROP-02: a large crop and formats a context cannot hold stay plain crops")
    func fallsBack() throws {
        let sRGB = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let extended = try #require(CGColorSpace(name: CGColorSpace.extendedSRGB))
        let indexed = try #require(CGColorSpace(indexedBaseSpace: sRGB, last: 1, colorTable: [0, 0, 0, 255, 255, 255]))
        let floats = CGImageAlphaInfo.premultipliedLast.rawValue
            | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder16Little.rawValue
        let pixels = Self.width * Self.height
        let cases: [(String, [UInt8], CGColorSpace, UInt32, Int, CGRect)] = [
            ("over half", Self.bytes(opaque: true), sRGB, Self.bgra, 8,
             CGRect(x: 0, y: 0, width: 64, height: 30)),
            ("float", [UInt8](repeating: 0, count: pixels * 8), extended, floats, 16, Self.rect),
            ("indexed", [UInt8](repeating: 1, count: pixels), indexed, CGImageAlphaInfo.none.rawValue, 8, Self.rect),
            ("not premultiplied", Self.bytes(opaque: false), sRGB,
             CGImageAlphaInfo.last.rawValue, 8, Self.rect)
        ]
        for (name, bytes, space, info, depth, rect) in cases {
            let source = Source()
            let crop: CGImage = try autoreleasepool {
                let image = try #require(source.image(bytes, space: space, bitmapInfo: info, bitsPerComponent: depth), "\(name)")
                return try #require(image.detachedCrop(to: rect), "\(name)")
            }
            // Still the view into the source, so the source is still there.
            #expect(!source.released.pointee, "\(name)")
            #expect(crop.bitmapInfo.rawValue == info && crop.bitsPerComponent == depth, "\(name)")
            withExtendedLifetime(crop) {}
        }
    }

    @Test("CROP-03: averaging a region for the blur keeps no hold on the picture")
    func averagedCellsLetsGo() throws {
        let sRGB = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let source = Source()
        let cells: CGImage = try autoreleasepool {
            let image = try #require(source.image(Self.bytes(opaque: true), space: sRGB, bitmapInfo: Self.bgra))
            return try #require(PrivacyPixelation.averagedCells(of: image, region: Self.rect, cellSize: 4))
        }
        #expect(source.released.pointee)
        withExtendedLifetime(cells) {}
    }
}
