import Testing
import Foundation
@testable import ZenithCore

/// A folder with no read permission stands in for one macOS blocks: both refuse the listing the same way.
@Suite("Blocked Folder Suite")
struct BlockedFolderTests {

    @MainActor
    private func withSandbox(_ body: @MainActor (URL, URL) async throws -> Void) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("zenith-blocked-\(UUID().uuidString)")
        let folder = root.appendingPathComponent("Containers/com.gone.app")
        let inner = folder.appendingPathComponent("Data")
        try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
        try Data(count: 4096).write(to: inner.appendingPathComponent("save"))
        let old = Date(timeIntervalSinceNow: -90 * 86_400)
        for url in [inner.appendingPathComponent("save"), inner, folder] {
            try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: url.path)
        }
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: inner.path)
            try? FileManager.default.removeItem(at: root)
        }
        try await body(root, inner)
    }

    private func service(_ root: URL) -> OrphanedAppLeftoversService {
        OrphanedAppLeftoversService(
            homeDirectory: root,
            locations: [(root.appendingPathComponent("Containers"), "Containers")],
            applicationRoots: [],
            isBundleIdentifierInUse: { _ in false }
        )
    }

    @Test("BF-01: A readable leftover is offered; once a folder inside is blocked it is reported and not offered")
    @MainActor
    func testBlockedLeftover() async throws {
        try await withSandbox { root, inner in
            let readable = await service(root).report()
            #expect(readable.orphans.count == 1 && readable.blockedPaths.isEmpty)

            try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: inner.path)
            #expect(!FolderAccess.isFullyReadable(inner.deletingLastPathComponent()))
            let blocked = await service(root).report()
            #expect(blocked.orphans.isEmpty)
            #expect(blocked.blockedPaths.map { ($0 as NSString).lastPathComponent } == ["com.gone.app"])

            // An item listed before the block is not removed after it.
            let freed = try await service(root).purge(items: readable.orphans, moveToTrash: false)
            #expect(freed == 0)
            #expect(FileManager.default.fileExists(atPath: inner.path))
        }
    }

    @Test("BF-02: The leftovers tool says what was blocked")
    @MainActor
    func testToolNotice() async throws {
        try await withSandbox { root, inner in
            try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: inner.path)
            let model = CleanupToolModel.leftovers(service: service(root))
            await model.scan()
            #expect(model.candidates.isEmpty)
            #expect(model.blockedNotice?.contains("com.gone.app") == true)
        }
    }

    @Test("BF-03: A row of unknown size says so instead of showing zero")
    func testUnknownSizeText() {
        let row = CleanupCandidate(id: "a", title: "A", detail: "", bytes: 0, sizeUnknown: true)
        #expect(row.sizeText == String(localized: "Size unknown"))
    }
}
