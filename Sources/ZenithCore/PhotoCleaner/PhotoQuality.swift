import Foundation

package enum PhotoSignal: String, Codable, Sendable, CaseIterable {
    case aesthetics, sharpness, face, resolution, exposure, shadows, highlights
}

struct PhotoQuality: Sendable, Codable {
    private let values: [PhotoSignal: Double]
    let warnings: [PhotoSignal]
    var face: Double? { values[.face] }

    init(aesthetics: Double? = nil, faces: [Double] = [], resolution: Double? = nil,
         exposure: Double? = nil, sharpness: Double? = nil, warnings: [PhotoSignal] = []) {
        var valid: [PhotoSignal: Double] = [:]
        valid[.aesthetics] = aesthetics
        valid[.resolution] = resolution
        valid[.exposure] = exposure
        valid[.sharpness] = sharpness
        let sorted = faces.filter { (0...1).contains($0) }.sorted()
        if !sorted.isEmpty { valid[.face] = (sorted[(sorted.count-1)/2] + sorted[sorted.count/2])/2 }
        self.values = valid.filter { (0...1).contains($0.value) }
        self.warnings = warnings
    }

    // Missing evidence contributes neither a zero nor its weight.
    var weights: [PhotoSignal: Double] {
        let base: [PhotoSignal: Double] = [.aesthetics: 35, .sharpness: 25, .face: 20, .resolution: 10, .exposure: 10]
        let available = base.filter { values[$0.key] != nil }
        let sum = available.values.reduce(0,+)
        return available.mapValues { $0 / sum }
    }

    var score: Double? {
        let w = weights
        guard !w.isEmpty else { return nil }
        return PhotoSignal.allCases.reduce(0) { $0 + (w[$1] ?? 0) * (values[$1] ?? 0) }
    }

    static func best(_ items: [PhotoAsset], scores: [PhotoAsset.ID: Self]) -> PhotoAsset.ID? {
        guard items.count > 1, items.allSatisfy({ scores[$0.id]?.score != nil }) else { return nil }
        return items.min {
            let a = scores[$0.id]?.score ?? 0, b = scores[$1.id]?.score ?? 0
            if a != b { return a > b }
            if $0.createdAt != $1.createdAt { return ($0.createdAt ?? .distantFuture) < ($1.createdAt ?? .distantFuture) }
            return $0.id.fields.lexicographicallyPrecedes($1.id.fields)
        }?.id
    }

    func advantages(over others: [Self]) -> [PhotoSignal] {
        Array(PhotoSignal.allCases.filter { signal in
            guard let mine = values[signal], !others.isEmpty else { return false }
            return others.allSatisfy { ($0.values[signal] ?? .infinity) < mine }
        }.prefix(2))
    }

    static func clipping(_ samples: [UInt8]) -> [PhotoSignal] {
        guard !samples.isEmpty else { return [] }
        var reasons: [PhotoSignal] = []
        if samples.count(where: { $0 <= 4 }) * 20 >= samples.count { reasons.append(.shadows) }
        if samples.count(where: { $0 >= 251 }) * 20 >= samples.count { reasons.append(.highlights) }
        return reasons
    }
}
