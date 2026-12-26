import Foundation
import Testing
@testable import ZenithCore

@Suite("Best shot evidence")
struct PhotoQualityTests {
    @Test("CP-TEST-106: deterministic ties, missing measurements and no invented recommendation")
    func ranking() throws {
        let a = try PhotoSamples.item("a"), b = try PhotoSamples.item("b", date: .distantPast)
        let equal = PhotoQuality(aesthetics: 0.7)
        #expect(PhotoQuality.best([a,b], scores: [:]) == nil)
        #expect(PhotoQuality.best([a,b], scores: [a.id: equal]) == nil)
        #expect(PhotoQuality.best([a,b], scores: [a.id: equal, b.id: equal]) == b.id)
        #expect(PhotoQuality.best([b,a], scores: [b.id: equal, a.id: .init(aesthetics: 1)]) == a.id)
        #expect(PhotoQuality(aesthetics: .nan, faces: [-1, 2]).score == nil)
    }

    @Test("CP-TEST-107: no face penalty, one face and median for even and odd counts")
    func faces() throws {
        let none = PhotoQuality(aesthetics: 0.8, exposure: 0.8)
        #expect(abs((none.score ?? 0) - 0.8) < 0.00001)
        #expect(none.weights[.face] == nil)
        for scores in [[0.4], [0.8,0.2,0.4], [0.2,0.1,0.6,1]] {
            let q = PhotoQuality(aesthetics: 0.8, faces: scores)
            #expect(abs(q.weights.values.reduce(0,+) - 1) < 0.00001)
            #expect(abs((q.face ?? 0) - 0.4) < 0.00001)
        }
    }

    @Test("CP-TEST-108: clipped extremes reported independently, night tones do not imply clipping")
    func clipping() {
        #expect(PhotoQuality.clipping([0,4,30]) == [.shadows])
        #expect(PhotoQuality.clipping([251,255,30]) == [.highlights])
        #expect(PhotoQuality.clipping([5,8,15,250]).isEmpty)
        #expect(PhotoQuality.clipping([]).isEmpty)
    }
}

extension PhotoCleanerModelTests {
    @Test("CP-TEST-110: at most two explanations, no face claim when evidence is missing")
    func explanations() {
        let baseline = PhotoQuality(aesthetics: 0.3, resolution: 0.1, exposure: 0.3)
        let winner = PhotoQuality(aesthetics: 0.9, resolution: 1, exposure: 1)
        let reasons = winner.advantages(over: [baseline])
        #expect(reasons.count == 2)
        #expect(!reasons.contains(.face))
        #expect(winner.advantages(over: [winner]).isEmpty)
        #expect(winner.advantages(over: [.init()]).isEmpty)
    }
}

extension PhotoIndexStoreTests {
    @Test("CP-TEST-111: persistent ignore scoped to membership, content and algorithm")
    func reviewedMatches() async throws {
        let tree = try PhotoTree()
        let a = try PhotoSamples.item("a"), b = try PhotoSamples.item("b")
        let c = try PhotoSamples.item("c"), edit = try PhotoSamples.item("b", revision: "2")
        func key(_ members: [PhotoAsset], _ revision: Int = 1) throws -> Data {
            let group = try #require(PhotoGroup(members: members, keeper: a.id, kind: .similar))
            return SimilarityDetector.signature(group, revision: revision)
        }
        let index = try SQLitePhotoIndex(directory: tree.root)
        try await index.ignore(key([a,b]))
        let reopened = try SQLitePhotoIndex(directory: tree.root)
        #expect(try await reopened.isIgnored(key([b,a])))
        #expect(try await !reopened.isIgnored(key([a,b,c])))
        #expect(try await !reopened.isIgnored(key([a,edit])))
        #expect(try await !reopened.isIgnored(key([a,b], 2)))
        try await reopened.restoreIgnored()
        #expect(try await !index.isIgnored(key([a,b])))
    }
}
