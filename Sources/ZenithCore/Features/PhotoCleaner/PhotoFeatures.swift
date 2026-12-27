import CoreGraphics
import Foundation
import Vision

struct PhotoFeatures: Sendable, Codable {
    let hash: UInt64
    let vector: [Float]
    var revision = 2
    var quality = PhotoQuality()

    static func extract(_ item: PhotoAsset, _ image: CGImage) throws -> Self {
        try autoreleasepool {
            let request = VNGenerateImageFeaturePrintRequest()
            request.revision = VNGenerateImageFeaturePrintRequestRevision2
            let canonical = try canonicalHash(image)
            try VNImageRequestHandler(cgImage: image, orientation: canonical.orientation).perform([request])
            guard let observation = request.results?.first, observation.elementType == .float,
                  observation.elementCount == 768, observation.data.count == 768 * MemoryLayout<Float>.size
            else { throw PhotoReadError.invalidData }
            var vector = [Float](repeating: 0, count: observation.elementCount)
            _ = vector.withUnsafeMutableBytes { observation.data.copyBytes(to: $0) }
            guard vector.allSatisfy(\.isFinite) else { throw PhotoReadError.invalidData }

            // Unavailable optional requests must not erase a valid feature print.
            let handler = VNImageRequestHandler(cgImage: image)
            let aesthetics = VNCalculateImageAestheticsScoresRequest()
            let faces = VNDetectFaceCaptureQualityRequest()
            try Task.checkCancellation()
            try? handler.perform([aesthetics])
            try Task.checkCancellation()
            try? handler.perform([faces])
            return try measured(item, image, vector: vector,
                                aesthetics: aesthetics.results?.first.map { (Double($0.overallScore) + 1) / 2 },
                                faces: faces.results?.compactMap { $0.faceCaptureQuality.map(Double.init) } ?? [],
                                hash: canonical.hash)
        }
    }

    static func measured(_ item: PhotoAsset, _ image: CGImage, vector: [Float], aesthetics: Double?,
                         faces: [Double], hash: UInt64? = nil) throws -> Self {
        let samples = try grayscale(image, side: 256)
        let clipped = samples.count { $0 <= 4 || $0 >= 251 }
        var resolution: Double?
        if let w = item.details.width, let h = item.details.height, w > 0, h > 0 {
            resolution = min(1, sqrt(Double(w) * Double(h) / 48_000_000))
        }
        let quality = PhotoQuality(aesthetics: aesthetics, faces: faces, resolution: resolution,
                                   exposure: 1 - Double(clipped) / Double(samples.count),
                                   sharpness: try PhotoSharpness.measure(image)?.score,
                                   warnings: PhotoQuality.clipping(samples))
        return try Self(hash: hash ?? perceptualHash(image), vector: vector, quality: quality)
    }

    private static func grayscale(_ image: CGImage, side: Int) throws -> [UInt8] {
        try grayscale(image, width: side, height: side)
    }

    static func grayscale(_ image: CGImage, width: Int, height: Int) throws -> [UInt8] {
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let data = ctx.data else { throw PhotoReadError.invalidData }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: width * height))
    }

    private static let basis: [[Double]] = (0..<8).map { k in
        (0..<32).map { n in cos(Double((2*n+1)*k) * .pi / 64) }
    }

    static func perceptualHash(_ image: CGImage) throws -> UInt64 { try canonicalHash(image).hash }

    // Choose a common quarter-turn for the feature print. Quality always uses the upright original.
    private static func canonicalHash(_ image: CGImage) throws -> (hash: UInt64, orientation: CGImagePropertyOrientation) {
        var pixels = try grayscale(image, side: 32)
        // Uniform inputs have no AC energy. Floating point noise must not decide their hash.
        if pixels.allSatisfy({ $0 == pixels[0] }) { return (0, .up) }
        var best = (hash: dctHash(pixels), orientation: CGImagePropertyOrientation.up)
        for turn in [CGImagePropertyOrientation.right, .down, .left] {
            var rotated = pixels
            for y in 0..<32 {
                for x in 0..<32 { rotated[x*32+31-y] = pixels[y*32+x] }
            }
            pixels = rotated
            let hash = dctHash(pixels)
            if hash < best.hash { best = (hash, turn) }
        }
        return best
    }

    // Separable DCT-II. Only compute the low 8x8 block. DC does not set the median.
    private static func dctHash(_ pixels: [UInt8]) -> UInt64 {
        var coefficients: [Double] = []
        for horizontal in basis {
            var rows = [Double](repeating: 0, count: 32)
            for y in 0..<32 {
                for x in 0..<32 { rows[y] += Double(pixels[y*32+x]) * horizontal[x] }
            }
            for vertical in basis {
                var sum = 0.0
                for i in 0..<32 { sum += rows[i] * vertical[i] }
                coefficients.append(sum)
            }
        }
        let median = coefficients.dropFirst().sorted()[31]
        return coefficients.reduce(UInt64(0)) { ($0 << 1) | ($1 > median ? 1 : 0) }
    }
}
