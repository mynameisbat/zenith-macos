import Foundation
import ImageIO
import UniformTypeIdentifiers

struct PhotoFixtures {
    struct File: Equatable {
        let name: String
        let data: Data
    }

    let files: [File]
    let groups: Set<Set<String>>

    /// Membership comes from the recipe, independent of hashing, image decoding or grouping code.
    static func f100(block: Int = 0) throws -> Self {
        let counts = Array(repeating: 2, count: 20) + [10] + Array(repeating: 1, count: 50)
        var files: [File] = []
        var groups: Set<Set<String>> = []
        for (seed, count) in counts.enumerated() {
            let data = try png(seed: UInt16(block * 71 + seed))
            let names = (0..<count).map { "image-\(block * 100 + files.count + $0).png" }
            if count > 1 { groups.insert(Set(names)) }
            files.append(contentsOf: names.map { File(name: $0, data: data) })
        }
        return Self(files: files, groups: groups)
    }

    private enum FixtureError: Error { case encodeFailed }

    private static func png(seed: UInt16) throws -> Data {
        var pixels = Data(repeating: UInt8(truncatingIfNeeded: seed), count: 16 * 16)
        if seed >= 256 { pixels[0] = UInt8(seed >> 8); pixels[1] = UInt8(seed >> 8) ^ 255 }
        let output = NSMutableData()
        guard let provider = CGDataProvider(data: pixels as CFData),
              let image = CGImage(width: 16, height: 16, bitsPerComponent: 8, bitsPerPixel: 8,
                                  bytesPerRow: 16, space: CGColorSpaceCreateDeviceGray(),
                                  bitmapInfo: [], provider: provider, decode: nil,
                                  shouldInterpolate: false, intent: .defaultIntent),
              let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil)
        else { throw FixtureError.encodeFailed }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw FixtureError.encodeFailed }
        return output as Data
    }
}
