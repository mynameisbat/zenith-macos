import Foundation
import Testing
@testable import ZenithCore

extension PhotoCleanerRegressionTests {
    @Test("CP-TEST-NFR-03: the release gate checks actual test IDs, benchmark, UI, localization and coverage")
    func releaseEvidence() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let workflow = try String(contentsOf: root.appendingPathComponent(".github/workflows/tests.yml"), encoding: .utf8)
        for name in ["test_each_suite.sh", "check_clean_photos.sh", "benchmark_photos.sh", "test_photo_ui.sh"] {
            #expect(workflow.contains(name))
            #expect(FileManager.default.isExecutableFile(atPath: root.appendingPathComponent("scripts/\(name)").path))
        }
        #expect(workflow.contains("upload-artifact"))
        let source = root.appendingPathComponent("Sources/ZenithCore/Features/PhotoCleaner")
        for file in try FileManager.default.contentsOfDirectory(at: source, includingPropertiesForKeys: nil)
            where file.pathExtension == "swift" {
            let code = try String(contentsOf: file, encoding: .utf8)
            #expect(!code.contains("URLSession") && !code.contains("import Network"))
        }
    }

    @Test("CP-TEST-NFR-07: all languages describe Photos access and the UI test covers final states")
    func localizedWindow() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        for lang in ["vi", "es", "de", "fr", "ko", "ja", "zh-Hans"] {
            let url = root.appendingPathComponent("Localization/\(lang).lproj/InfoPlist.strings")
            let table = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil)
            let usage = try #require((table as? [String: String])?["NSPhotoLibraryUsageDescription"])
            #expect(!usage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        let ui = try String(contentsOf: root.appendingPathComponent("Tests/PhotoCleanerUI/PhotoSmoke.swift"), encoding: .utf8)
        for state in ["empty", "denied", "cancelled", "partial", "success", "failure", "comparison"] {
            #expect(ui.contains("\"\(state)\""))
        }
    }
}

extension PhotoCleanerModelTests {
    @Test("CP-TEST-011: the protected count includes files locked by an ambiguous Photos reference")
    func referenceSummary() async throws {
        let items = try ["a", "b"].map { try PhotoSamples.item($0) }
        let shared = try PhotoSamples.item("linked", source: PhotoSamples.photos, locked: [.referenced, .unverified])
        let bytes = Data([1, 2, 3])
        let model = PhotoCleanerModel()
        model.replaceSources([try PhotoSamples.source(items, [bytes, bytes]), try PhotoSamples.source([shared], [bytes])])
        await model.scan()
        #expect(model.summary.protected == 3)
        #expect(model.policy.eligibleCount == 0)
        model.smartSelect()
        #expect(model.sections.isEmpty)
    }
}

extension PhotoSafetyTests {
    @MainActor @Test("CP-TEST-NFR-02: move only approved targets into a private test directory, check survivors and requests")
    func isolatedMoves() async throws {
        let tree = try PhotoTree()
        let files = try PhotoFixtures.f100().files.prefix(6)
        for file in files { try tree.write("input/\(file.name)", file.data) }
        let input = tree.root.appendingPathComponent("input")
        let bin = tree.root.appendingPathComponent("mock-bin")
        let fm = FileManager.default
        try fm.createDirectory(at: bin, withIntermediateDirectories: false)
        let library = LibraryDouble()
        let model = PhotoCleanerModel(writes: .init(coordinate: { _, _, access in access() }, trash: { url in
            guard url.deletingLastPathComponent().path == input.path else { return .failed }
            do {
                try FileManager.default.moveItem(at: url, to: bin.appendingPathComponent(url.lastPathComponent))
                return .processed
            } catch { return .failed }
        }, photos: { _, _ in Issue.record("Unexpected library write"); return .failed }))
        let source = try FolderPhotoSource(root: input, whitelist: tree.whitelist)
        model.replaceSources([source, PhotosLibrarySource(client: library, hasUsageDescription: true)])
        await model.scan()
        model.smartSelect()
        model.review()
        model.confirm(.files)
        let approved = Set(try #require(model.sections.first).targets.compactMap(\.name))
        try #require(approved.count == 3)
        #expect(try fm.contentsOfDirectory(atPath: bin.path).isEmpty)
        await model.approve(try #require(model.approvalID))
        #expect(Set(try fm.contentsOfDirectory(atPath: bin.path)) == approved)
        #expect(Set(try fm.contentsOfDirectory(atPath: input.path)) == Set(files.map(\.name)).subtracting(approved))
        for file in files {
            let directory = approved.contains(file.name) ? bin : input
            #expect(try Data(contentsOf: directory.appendingPathComponent(file.name)) == file.data)
        }
        #expect(model.report?.count(.processed) == 3)
        // The library double also contains a protected duplicate pair. The folder pass must leave it intact.
        #expect(model.groups.count == 1 && model.policy.selected.isEmpty)
        #expect(model.groups.first?.members.allSatisfy { $0.id.scope == .library("test") } == true)
        let requests = await library.requests
        #expect(!requests.isEmpty && !requests.contains(true))
    }
}
