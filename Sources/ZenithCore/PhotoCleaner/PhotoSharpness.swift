import Accelerate
import CoreGraphics
import Foundation

/// A conservative screening signal. A high-detail region can veto a low whole-image score.
struct PhotoSharpness: Sendable {
    let variance: Float
    let detailVariance: Float
    var isBlurry: Bool { variance < 80 && detailVariance < 160 }
    var score: Double { min(1, Double(max(variance, detailVariance / 2)) / 320) }

    static func measure(_ image: CGImage) throws -> Self? {
        let short = min(image.width, image.height), long = max(image.width, image.height)
        guard short >= 96, long >= 192 else { return nil }
        let scale = 256.0 / Double(long)
        let width = Int(Double(image.width) * scale) / 2 * 2
        let height = Int(Double(image.height) * scale) / 2 * 2
        guard min(width, height) >= 64 else { return nil }
        let gray = try PhotoFeatures.grayscale(image, width: width, height: height)
        let pixels = vDSP.integerToFloatingPoint(gray, floatingPointType: Float.self)
        var laplace = [Float](repeating: 0, count: pixels.count)
        let kernel: [Float] = [0,1,0, 1,-4,1, 0,1,0]
        vDSP_imgfir(pixels, vDSP_Length(height), vDSP_Length(width), kernel, &laplace, 3, 3)
        var full = Moments(), detail: Float = 0
        // Inspect the strongest textured tile, including off-centre subjects. Ignore the convolution border.
        for row in 0..<4 {
            try Task.checkCancellation()
            for col in 0..<4 {
                var light = Moments(), edges = Moments()
                let x0 = max(1, width * col / 4), x1 = min(width-1, width * (col+1) / 4)
                let y0 = max(1, height * row / 4), y1 = min(height-1, height * (row+1) / 4)
                for y in y0..<y1 {
                    let start = y * width + x0, end = y * width + x1
                    light.add(pixels[start..<end])
                    edges.add(laplace[start..<end])
                }
                full.merge(edges)
                if light.variance >= 144 { detail = max(detail, edges.variance) }
            }
        }
        // No measurable texture, e.g. flat colour or smooth gradients, is not evidence of blur.
        guard detail >= 1 else { return nil }
        return Self(variance: full.variance, detailVariance: detail)
    }

    private struct Moments {
        var count: Float = 0, sum: Float = 0, squares: Float = 0
        var variance: Float { max(0, squares / count - (sum / count) * (sum / count)) }

        mutating func add(_ values: ArraySlice<Float>) {
            count += Float(values.count)
            sum += vDSP.sum(values)
            squares += vDSP.sumOfSquares(values)
        }

        mutating func merge(_ other: Self) {
            count += other.count
            sum += other.sum
            squares += other.squares
        }
    }
}

enum PhotoFocus: String, Sendable {
    case sharp, suspected, uncertain
    static let version = 1
}

struct PhotoBlurReport: Sendable {
    var suspected = Set<PhotoAsset.ID>()
    var uncertain = 0, failures = 0, cacheHits = 0
}

protocol PhotoFocusIndex: Sendable {
    func focus(_ item: PhotoAsset, source: PhotoSourceID) async throws -> PhotoFocus?
    func saveFocus(_ value: PhotoFocus, item: PhotoAsset, source: PhotoSourceID) async throws
}

struct PhotoBlurDetector: Sendable {
    func analyze(_ input: PhotoScanResult, sources: [PhotoSourceID: any PhotoSource], index: (any PhotoIndexStore)?,
                 progress: @Sendable (Int, Int) -> Void) async -> PhotoScanResult {
        var result = input
        var report = PhotoBlurReport()
        var last = ContinuousClock.now
        progress(0, input.assets.count)
        for (i, item) in input.assets.enumerated() {
            if Task.isCancelled { return input }
            if last.duration(to: .now) >= .milliseconds(100) {
                progress(i, input.assets.count)
                last = .now
            }
            guard item.media == .photo, item.revision != nil, !input.unverified.contains(item.id),
                  let key = item.sources.min(by: { $0.fields.lexicographicallyPrecedes($1.fields) }),
                  let source = sources[key], input.failures[key] == nil else {
                report.failures += 1
                continue
            }
            let store = input.limited.contains(key) || !item.canWitness ? nil : index as? any PhotoFocusIndex
            do {
                try await validate(item, source: source)
                var cached: PhotoFocus?
                do { cached = try await store?.focus(item, source: key) }
                catch { result.duplicates.cacheFailed = true }
                let verdict: PhotoFocus
                if let cached {
                    report.cacheHits += 1
                    verdict = cached
                } else {
                    let image = try await source.thumbnail(for: item.id, maxPixelSize: 512)
                    try Task.checkCancellation()
                    let quality = try PhotoSharpness.measure(image)
                    verdict = quality.map { $0.isBlurry ? .suspected : .sharp } ?? .uncertain
                    try await validate(item, source: source)
                    do { try await store?.saveFocus(verdict, item: item, source: key) }
                    catch { result.duplicates.cacheFailed = true }
                }
                switch verdict {
                case .suspected: report.suspected.insert(item.id)
                case .uncertain: report.uncertain += 1
                case .sharp: break
                }
            } catch { report.failures += 1 }
        }
        progress(input.assets.count, input.assets.count)
        result.blur = report
        return await result.checkingLibraryAccess(sources, index: index)
    }

    private func validate(_ item: PhotoAsset, source: any PhotoSource) async throws {
        let live = try await source.metadata(for: item.id)
        guard live.id == item.id, live.revision == item.revision, live.media == .photo,
              live.protections.isSubset(of: item.protections),
              live.byteCount == nil || live.byteCount == item.byteCount else { throw PhotoReadError.unavailable }
    }
}
