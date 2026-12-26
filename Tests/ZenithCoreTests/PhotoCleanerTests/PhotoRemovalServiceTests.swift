import Foundation
import Synchronization
import Testing
@testable import ZenithCore

private typealias S = PhotoSamples
private typealias Outcome = PhotoCleanupResult.Outcome

private final class WriteSpy: Sendable {
    let urls = Mutex<[URL]>([])
    let batches = Mutex<[[PhotoAsset.ID]]>([])
    let outcomes = Mutex<[Outcome]>([])
    var files: [URL] { urls.withLock { $0 } }
    var library: [[PhotoAsset.ID]] { batches.withLock { $0 } }
    func writers(coordinate: @escaping PhotoWriteAdapters.Coordinate = { _, _, access in access() },
                 afterFile: @escaping @Sendable (URL) -> Void = { _ in }) -> PhotoWriteAdapters {
        PhotoWriteAdapters(coordinate: coordinate, trash: { url in
            self.urls.withLock { $0.append(url) }
            afterFile(url)
            return self.next()
        }, photos: { _, entries in
            self.batches.withLock { $0.append(entries.map(\.target.id)) }
            return self.next()
        })
    }
    private func next() -> Outcome { outcomes.withLock { $0.isEmpty ? .processed : $0.removeFirst() } }
}

@MainActor
private func prepareApproval(_ model: PhotoCleanerModel, _ scope: PhotoRemovalScope = .files) async throws -> UUID {
    await model.scan()
    model.smartSelect()
    model.review()
    model.confirm(scope)
    return try #require(model.approvalID)
}

private func folder(_ tree: PhotoTree, count: Int = 3) throws -> FolderPhotoSource {
    for i in 0..<count { try tree.write("album/\(i).png") }
    return try FolderPhotoSource(root: tree.root, whitelist: tree.whitelist)
}

private func library() throws -> FakePhotoSource {
    let items = try ["p", "q", "r"].map { try S.item($0, source: S.photos) }
    return try S.source(items, Array(repeating: Data([1,2,3]), count: 3))
}

extension PhotoCleanerE2ETests {
    @Test("CP-TEST-013 CP-TEST-SAFE-01: review one source, no automatic writes, reselect after refresh")
    func scopedCleanup() async throws {
        let tree = try PhotoTree(), spy = WriteSpy()
        let files = try folder(tree), photos = try library()
        let model = PhotoCleanerModel(writes: spy.writers())
        model.replaceSources([files, photos])
        let url = tree.root.appendingPathComponent("album/0.png")
        let date = try url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        let token = try await prepareApproval(model)
        #expect(spy.files.isEmpty && spy.library.isEmpty)
        #expect(try url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate == date)
        #expect(try Data(contentsOf: url) == tree.png)
        let originalSession = model.session
        let fileSection = try #require(model.sections.first)
        let keep = try #require(model.policy.keeper(for: fileSection.targets[0].id))
        let keptPath = try #require(model.asset(keep)?.details.path)
        await model.approve(token)
        #expect(model.session != originalSession)
        #expect(model.policy.selected.isEmpty && model.approvalID == nil)
        #expect(Set(spy.files.map(\.path)) == Set(fileSection.targets.compactMap(\.details.path)))
        #expect(try Data(contentsOf: URL(fileURLWithPath: keptPath)) == tree.png)
        #expect(spy.library.isEmpty)
        #expect(model.report?.processedBytes == Int64(tree.png.count * 2))
        let other = try await prepareApproval(model, .library("library"))
        let selected = try #require(model.sections.last?.targets.map(\.id))
        await model.approve(other)
        #expect(spy.library == [selected])
        #expect(spy.files.count == 2)
        #expect(model.report?.processedBytes == 6)
        model.navigate(.history)
        await model.loadHistory()
        #expect(model.history.map(\.files) == [false, true])
        #expect(model.history.map(\.processed) == [2, 2])
        await model.clearHistory()
        #expect(model.history.isEmpty)
        model.close()
        #expect(model.report == nil)
    }

    @Test("CP-TEST-018: partial result survives refresh failure and never retries")
    func failedRefresh() async throws {
        let tree = try PhotoTree(), spy = WriteSpy()
        let root = tree.root
        spy.outcomes.withLock { $0 = [.processed, .failed] }
        let model = PhotoCleanerModel(writes: spy.writers(afterFile: { _ in
            if spy.files.count == 2 { try? FileManager.default.moveItem(at: root.appendingPathComponent("album"),
                                                                       to: root.appendingPathComponent("moved")) }
        }))
        _ = try folder(tree)
        let album = tree.root.appendingPathComponent("album")
        try tree.write("album/bad.png", Data([0]))
        model.replaceSources([try FolderPhotoSource(root: album, whitelist: tree.whitelist)])
        let token = try await prepareApproval(model)
        #expect(model.summary.errors > 0)
        await model.approve(token)
        #expect(model.phase == .failed)
        #expect(model.report?.count(.processed) == 1)
        #expect(model.report?.count(.failed) == 1)
        #expect(model.report?.processedBytes == Int64(tree.png.count))
        #expect(spy.files.count == 2)
    }
}

@MainActor
@Suite("Single use photo approvals", .serialized)
struct PhotoRemovalServiceTests {
    @Test("CP-TEST-SAFE-05: wrong, cancelled, superseded and double approvals")
    func once() async throws {
        let tree = try PhotoTree(), spy = WriteSpy()
        let model = PhotoCleanerModel(writes: spy.writers())
        model.replaceSources([try folder(tree)])
        let first = try await prepareApproval(model)
        await model.approve(UUID())
        model.back()
        await model.approve(first)
        model.confirm(.files)
        let changed = try #require(model.approvalID)
        model.toggle(try #require(model.sections.first?.targets.first?.id))
        await model.approve(changed)
        let stale = try await prepareApproval(model)
        let valid = try await prepareApproval(model)
        await model.approve(stale)
        #expect(spy.files.isEmpty)
        async let a: Void = model.approve(valid)
        async let b: Void = model.approve(valid)
        _ = await (a, b)
        await model.approve(valid)
        #expect(spy.files.count == 2)
        #expect(spy.library.isEmpty)
    }

    @Test("CP-TEST-SAFE-06 CP-TEST-SAFE-16: refusal, success and lost response are final")
    func partial() async throws {
        let tree = try PhotoTree(), spy = WriteSpy()
        spy.outcomes.withLock { $0 = [.failed, .processed, .unknown] }
        let model = PhotoCleanerModel(writes: spy.writers())
        model.replaceSources([try folder(tree, count: 4)])
        let token = try await prepareApproval(model)
        await model.approve(token)
        let report = try #require(model.report)
        #expect(report.count(.failed) == 1 && report.count(.processed) == 1 && report.count(.unknown) == 1)
        #expect(report.processedBytes == Int64(tree.png.count))
        #expect(Set(spy.files).count == 3 && spy.files.count == 3)
        for file in spy.files { #expect(try Data(contentsOf: file) == tree.png) }
    }

    @Test("CP-TEST-SAFE-07: one Photos transaction, no fallback after system cancellation")
    func photosCancel() async throws {
        let spy = WriteSpy()
        spy.outcomes.withLock { $0 = [.cancelled] }
        let model = PhotoCleanerModel(writes: spy.writers())
        model.replaceSources([try library()])
        let old = try await prepareApproval(model, .library("library"))
        model.back()
        await model.approve(old)
        #expect(spy.library.isEmpty)
        model.confirm(.library("library"))
        let accepted = try #require(model.approvalID)
        await model.approve(accepted)
        #expect(spy.files.isEmpty && spy.library.count == 1)
        #expect(model.report?.count(.cancelled) == 2)
        #expect(model.report?.processedBytes == 0)
    }
}

extension PhotoSafetyTests {
    @MainActor @Test("CP-TEST-SAFE-04: losing the keeper after first write skips remaining targets")
    func lostKeeper() async throws {
        let tree = try PhotoTree(), spy = WriteSpy()
        let path = Mutex<String?>(nil)
        let model = PhotoCleanerModel(writes: spy.writers(afterFile: { _ in
            if let file = path.withLock({ $0 }) { try? FileManager.default.moveItem(atPath: file, toPath: file + ".away") }
        }))
        model.replaceSources([try folder(tree)])
        let token = try await prepareApproval(model)
        let group = try #require(model.groups.first)
        let keeper = try #require(model.keeper(group))
        let file = try #require(keeper.details.path)
        path.withLock { $0 = file }
        let invalid = PhotoCleanupPlan(scanID: model.session, entries: group.members.map {
            .init(target: $0, keeper: keeper, digest: Data(repeating: 1, count: 32))
        })
        #expect(invalid == nil)
        await model.approve(token)
        #expect(spy.files.count == 1)
        #expect(model.report?.count(.skipped) == 1)
    }

    @MainActor @Test("CP-TEST-SAFE-10 CP-TEST-SAFE-11 CP-TEST-SAFE-12 CP-TEST-SAFE-13: changes after review",
                      arguments: ["inode", "both", "symlink", "ancestor", "hardlink", "whitelist", "parent", "damaged", "sidecar", "fullname", "raw"])
    func tamper(_ mode: String) async throws {
        let tree = try PhotoTree(), spy = WriteSpy()
        let model = PhotoCleanerModel(writes: spy.writers())
        model.replaceSources([try folder(tree, count: 2)])
        let token = try await prepareApproval(model)
        let target = try #require(model.sections.first?.targets.first)
        let url = URL(fileURLWithPath: try #require(target.details.path))
        let parent = url.deletingLastPathComponent()
        let fm = FileManager.default
        switch mode {
        case "inode": try tree.png.write(to: url, options: .atomic)
        case "both":
            for item in try #require(model.groups.first?.members) {
                let path = try #require(item.details.path)
                let stamp = try fm.attributesOfItem(atPath: path)[.modificationDate]
                var bytes = tree.png
                bytes[bytes.count - 1] ^= 1
                try bytes.write(to: URL(fileURLWithPath: path))
                try fm.setAttributes([.modificationDate: try #require(stamp)], ofItemAtPath: path)
            }
        case "symlink":
            let other = try tree.write("other.png")
            try fm.moveItem(at: url, to: url.appendingPathExtension("old"))
            try fm.createSymbolicLink(at: url, withDestinationURL: other)
        case "ancestor":
            let moved = tree.root.appendingPathComponent("album-copy")
            try fm.moveItem(at: parent, to: moved)
            try fm.createSymbolicLink(at: parent, withDestinationURL: moved)
        case "hardlink": try fm.linkItem(at: url, to: tree.root.appendingPathComponent("other.png"))
        case "whitelist": tree.whitelist.addPath(url.path)
        case "parent": tree.whitelist.addPath(parent.path)
        case "damaged": try tree.write("rules.json", Data(#"{"paths": ["#.utf8))
        case "raw": try tree.png.write(to: url.deletingPathExtension().appendingPathExtension("NEF"))
        case "fullname": try Data([1]).write(to: url.appendingPathExtension("xmp"))
        default: try Data([1]).write(to: url.deletingPathExtension().appendingPathExtension("XMP"))
        }
        await model.approve(token)
        #expect(spy.files.isEmpty)
        #expect(model.report?.count(.skipped) == 1)
        #expect(model.report?.processedBytes == 0)
    }

    @MainActor @Test("CP-TEST-SAFE-18: revoked authorization, disconnected volume or unavailable original")
    func lostAccess() async throws {
        for mode in ["denied", "limited", "lost", "missing"] {
            let source = try library(), spy = WriteSpy()
            let model = PhotoCleanerModel(writes: spy.writers())
            model.replaceSources([source])
            let token = try await prepareApproval(model, .library("library"))
            switch mode {
            case "denied": await source.setAccess(.denied)
            case "limited": await source.setAccess(.limited([]))
            case "lost": await source.disconnect()
            default: await source.failSecondRead(try #require(model.groups.first?.keeper))
            }
            await model.approve(token)
            #expect(spy.library.isEmpty && spy.files.isEmpty)
            #expect(model.report?.count(.skipped) == 2)
        }
    }
}

extension PhotoSourceComparisonTests {
    @MainActor @Test("CP-TEST-SAFE-14: uncertain Photos references also lock matching folder files")
    func ambiguousReference() async throws {
        let tree = try PhotoTree(), spy = WriteSpy()
        let p = try PhotoSamples.item("p", source: PhotoSamples.photos, size: nil, locked: [.referenced, .unverified])
        let model = PhotoCleanerModel(writes: spy.writers())
        model.replaceSources([try folder(tree), try PhotoSamples.source([p], [tree.png])])
        await model.scan()
        #expect(model.comparison?.matches.count == 1)
        #expect(model.policy.eligibleCount == 0)
        model.smartSelect()
        model.review()
        model.confirm(.files)
        #expect(model.approvalID == nil)
        #expect(spy.files.isEmpty && spy.library.isEmpty)
    }
}

extension PhotoSafetyTests {
    @MainActor @Test("CP-TEST-SAFE-11: denied file coordination never falls back to an uncoordinated move")
    func deniedCoordination() async throws {
        let tree = try PhotoTree(), spy = WriteSpy()
        let model = PhotoCleanerModel(writes: spy.writers(coordinate: { _, _, _ in .skipped }))
        model.replaceSources([try folder(tree, count: 2)])
        let token = try await prepareApproval(model)
        await model.approve(token)
        #expect(spy.files.isEmpty)
        #expect(model.report?.count(.skipped) == 1)
    }

    @MainActor @Test("CP-TEST-SAFE-10: matching new originals with unchanged revision are not the approved bytes")
    func staleDigest() async throws {
        let source = try library(), spy = WriteSpy()
        let model = PhotoCleanerModel(writes: spy.writers())
        model.replaceSources([source])
        let token = try await prepareApproval(model, .library("library"))
        for item in try #require(model.groups.first?.members) {
            await source.replaceOriginal(item.id, with: Data([1, 2, 4]))
        }
        await model.approve(token)
        #expect(spy.library.isEmpty)
        #expect(model.report?.count(.skipped) == 2)
        model.dismissReport()
        #expect(model.report == nil)
    }

    @MainActor @Test("CP-TEST-SAFE-12: manual selection and direct plans reject every protection")
    func protectedTargets() async throws {
        let keeper = try S.item("k", source: S.photos)
        let flags: [PhotoProtection] = [.favorite, .raw, .livePhoto, .edited, .hidden, .shared,
                                        .referenced, .burst, .sidecar, .unverified]
        for flag in flags {
            let target = try S.item("t", source: S.photos, locked: [flag])
            let model = PhotoCleanerModel(writes: WriteSpy().writers())
            model.replaceSources([try S.source([keeper, target], Array(repeating: Data([1,2,3]), count: 2))])
            await model.scan()
            model.keep(keeper.id)
            model.toggle(target.id)
            #expect(model.policy.selected.isEmpty)
            #expect(PhotoCleanupPlan(scanID: model.session, entries: [
                .init(target: target, keeper: keeper, digest: Data(repeating: 0, count: 32))
            ]) == nil)
        }
    }
}

extension PhotoSafetyTests {
    @MainActor @Test("CP-TEST-SAFE-04: keeper moved during the final target open")
    func keeperRace() async throws {
        let tree = try PhotoTree(), spy = WriteSpy()
        _ = try folder(tree, count: 2)
        let swap = Mutex<(target: String, keeper: String, opens: Int)?>(nil)
        let source = try FolderPhotoSource(root: tree.root, whitelist: tree.whitelist, environment: .init(opened: { url in
            swap.withLock { state in
                guard var next = state, url.path == next.target else { return }
                next.opens += 1
                if next.opens == 2 {
                    try? FileManager.default.moveItem(atPath: next.keeper, toPath: next.keeper + ".absent")
                }
                state = next
            }
        }))
        let model = PhotoCleanerModel(writes: spy.writers())
        model.replaceSources([source])
        let token = try await prepareApproval(model)
        let target = try #require(model.sections.first?.targets.first?.details.path)
        let group = try #require(model.groups.first)
        let keeper = try #require(model.keeper(group)?.details.path)
        swap.withLock { $0 = (target, keeper, 0) }
        await model.approve(token)
        #expect(!FileManager.default.fileExists(atPath: keeper))
        #expect(spy.files.isEmpty)
        #expect(model.report?.count(.skipped) == 1)
    }
}

extension PhotoRemovalServiceTests {
    @Test("CP-TEST-SAFE-05: cancellation wins before the first submission")
    func cancellation() async throws {
        let tree = try PhotoTree(), spy = WriteSpy()
        let resume = DispatchSemaphore(value: 0)
        let model = PhotoCleanerModel(writes: spy.writers(coordinate: { _, _, access in
            guard resume.wait(timeout: .now() + 5) == .success else { return .skipped }
            return access()
        }))
        model.replaceSources([try folder(tree)])
        let token = try await prepareApproval(model)
        let task = Task { await model.approve(token) }
        let limit = ContinuousClock.now + .seconds(3)
        while model.approvalID != nil && ContinuousClock.now < limit { await Task.yield() }
        #expect(model.phase == .validating)
        model.cancel()
        resume.signal()
        await task.value
        #expect(spy.files.isEmpty && model.report?.count(.cancelled) == 2)
        let gate = PhotoSubmissionGate()
        #expect(gate.begin())
        #expect(!gate.cancel())
    }

    @Test("CP-TEST-SAFE-16: an unknown outcome stops the remaining queue")
    func uncertainSubmission() async throws {
        let tree = try PhotoTree(), spy = WriteSpy()
        spy.outcomes.withLock { $0 = [.unknown] }
        let model = PhotoCleanerModel(writes: spy.writers())
        model.replaceSources([try folder(tree)])
        let token = try await prepareApproval(model)
        await model.approve(token)
        #expect(spy.files.count == 1)
        #expect(model.report?.count(.unknown) == 1 && model.report?.count(.skipped) == 1)
    }
}

extension PhotoRemovalServiceTests {
    @Test("CP-TEST-SAFE-06: map Trash replies without touching Trash, no retries after an error")
    func trashOutcomes() throws {
        let tree = try PhotoTree()
        let file = try tree.write("sample.png")
        let keeper = try tree.write("keeper.png")
        let outcome = PhotoWriteAdapters.system.coordinate(keeper, file) { .cancelled }
        #expect(outcome == .cancelled || outcome == .skipped)
        #expect(PhotoWriteAdapters.trashOutcome(file) { file as NSURL } == .processed)
        #expect(PhotoWriteAdapters.trashOutcome(file) { nil } == .unknown)
        #expect(PhotoWriteAdapters.trashOutcome(file) { throw CocoaError(.userCancelled) } == .cancelled)
        #expect(PhotoWriteAdapters.trashOutcome(file) { throw CocoaError(.fileWriteVolumeReadOnly) } == .failed)
        #expect(PhotoWriteAdapters.trashOutcome(file) { throw CocoaError(.fileWriteNoPermission) } == .failed)
        #expect(PhotoWriteAdapters.trashOutcome(tree.root.appendingPathComponent("missing")) {
            throw CocoaError(.fileNoSuchFile)
        } == .unknown)
        #expect(try Data(contentsOf: file) == tree.png)
    }

    @Test("CP-TEST-SAFE-05: no pending approval on launch and invalidation on removing a Photos source")
    func removeSource() async throws {
        let fresh = PhotoCleanerModel.interactive()
        #expect(!fresh.canSubmit && fresh.sources.isEmpty)
        let spy = WriteSpy()
        let model = PhotoCleanerModel(writes: spy.writers())
        model.replaceSources([try library()])
        await model.scan()
        let group = try #require(model.currentGroup)
        let item = try #require(group.members.last)
        model.compare(group.keeper)
        model.candidate(item.id)
        #expect(model.current?.id == item.id)
        model.back()
        model.smartSelect()
        model.review()
        let section = try #require(model.sections.first)
        model.confirm(section.id)
        let token = try #require(model.approvalID)
        #expect(model.canSubmit)
        await model.toggleLibrary()
        await model.approve(token)
        #expect(!model.canSubmit && model.sources.isEmpty && spy.library.isEmpty)
    }
}

extension PhotoSelectionPolicyTests {
    @Test("CP-TEST-112 CP-TEST-109 CP-TEST-SAFE-03: manual keeper wins, only explicit toggles, rethreshold without extraction")
    @MainActor func manualSimilar() async throws {
        let tree = try PhotoTree(), spy = WriteSpy()
        try tree.write("a.png")
        try tree.write("b.png", PhotoFixtures.f100().files[2].data)
        let calls = Mutex(0)
        let detector = SimilarityDetector { item, _ in
            calls.withLock { $0 += 1 }
            let first = item.name == "a.png"
            return PhotoFeatures(hash: 0, vector: [first ? 0 : 0.32], quality: .init(aesthetics: first ? 1 : 0))
        }
        let model = PhotoCleanerModel(writes: spy.writers(), coordinator: .init(similarity: detector))
        model.replaceSources([try FolderPhotoSource(root: tree.root, whitelist: tree.whitelist)])
        model.navigate(.similar)
        await model.scan()
        let group = try #require(model.groups.first)
        let a = try #require(group.members.first(where: { $0.name == "a.png" }))
        let b = try #require(group.members.first(where: { $0.name == "b.png" }))
        #expect(model.match(group)?.best == a.id)
        model.smartSelect()
        #expect(model.policy.selected.isEmpty)
        model.keep(b.id)
        model.toggle(a.id)
        model.toggle(b.id)
        #expect(model.policy.selected == [a.id])
        model.setLevel(.wide)
        #expect(model.keeper(group)?.id == b.id)
        #expect(calls.withLock { $0 } == 2)
        model.setLevel(.strict)
        #expect(model.groups.isEmpty && model.policy.selected.isEmpty)
        model.setLevel(.balanced)
        await model.ignore(group)
        #expect(model.groups.isEmpty)
        await model.restoreIgnored()
        #expect(model.groups.count == 1)
        model.keep(b.id)
        model.toggle(a.id)
        model.review()
        model.confirm(.files)
        let stale = try #require(model.approvalID)
        model.back()
        await model.approve(stale)
        #expect(spy.files.isEmpty)
        model.confirm(.files)
        let approval = try #require(model.approvalID)
        await model.approve(approval)
        #expect(spy.files.map(\.lastPathComponent) == ["a.png"])
        #expect(model.report?.count(.processed) == 1)
    }

    @Test("CP-TEST-112 CP-TEST-SAFE-10: stale target or keeper never reaches Trash")
    @MainActor func staleSimilar() async throws {
        for name in ["a.png","b.png"] {
            let tree = try PhotoTree(), spy = WriteSpy()
            try tree.write("a.png")
            try tree.write("b.png", PhotoFixtures.f100().files[2].data)
            let detector = SimilarityDetector { _, _ in PhotoFeatures(hash: 0, vector: [0]) }
            let model = PhotoCleanerModel(writes: spy.writers(), coordinator: .init(similarity: detector))
            model.replaceSources([try FolderPhotoSource(root: tree.root, whitelist: tree.whitelist)])
            model.navigate(.similar)
            await model.scan()
            let items = try #require(model.groups.first?.members)
            model.keep(try #require(items.first { $0.name == "a.png" }).id)
            model.toggle(try #require(items.first { $0.name == "b.png" }).id)
            model.review()
            model.confirm(.files)
            let id = try #require(model.approvalID)
            try tree.write(name, PhotoFixtures.f100().files[4].data)
            await model.approve(id)
            #expect(spy.files.isEmpty)
            #expect(model.report?.count(.skipped) == 1)
        }
    }
}

extension PhotoSelectionPolicyTests {
    @Test("CP-TEST-112 CP-TEST-SAFE-10: library comparison rehashes each independent original, even on unchanged revisions")
    @MainActor func independentOriginals() async throws {
        let files = try PhotoFixtures.f100().files
        let a = files[0].data, b = files[2].data
        let first = try S.item("a", source: S.photos, size: Int64(a.count))
        let second = try S.item("b", source: S.photos, size: Int64(b.count))
        for changed in [first.id,second.id,nil] {
            let source = try S.source([first,second],[a,b])
            let spy = WriteSpy()
            let detector = SimilarityDetector { _,_ in .init(hash: 1, vector: [1]) }
            let model = PhotoCleanerModel(writes: spy.writers(), coordinator: .init(similarity: detector))
            model.replaceSources([source])
            model.navigate(.similar)
            await model.scan()
            model.keep(first.id)
            model.toggle(second.id)
            model.review()
            model.confirm(.library("library"))
            let approval = try #require(model.approvalID)
            if let changed {
                var bytes = changed == first.id ? a : b
                bytes[0] ^= 1
                await source.replaceOriginal(changed, with: bytes)
            }
            await model.approve(approval)
            #expect(spy.library == (changed == nil ? [[second.id]] : []))
        }
    }
}

extension PhotoCleanerE2ETests {
    @MainActor @Test("CP-TEST-003 CP-TEST-SAFE-04: Smart Select never offers the Mac's only copy while an older one is on a drive")
    func driveCopyGoesFirst() async throws {
        let mac = try PhotoTree(), drive = try PhotoTree(), spy = WriteSpy()
        let here = try mac.write("Pictures/beach.png"), there = try drive.write("Backup/beach.png")
        try FileManager.default.setAttributes([.creationDate: Date(timeIntervalSince1970: 946_684_800)], ofItemAtPath: there.path)
        let model = PhotoCleanerModel(writes: spy.writers())
        model.replaceSources([
            try FolderPhotoSource(root: mac.root, whitelist: mac.whitelist),
            try FolderPhotoSource(root: drive.root, whitelist: drive.whitelist,
                                  environment: .init(volume: { _ in "usb" }, external: { _ in true }))
        ])
        let token = try await prepareApproval(model)
        #expect(model.groups.first.flatMap { model.keeper($0) }?.details.path == here.path)
        #expect(model.sections.flatMap(\.targets).map(\.details.path) == [there.path])
        await model.approve(token)
        #expect(spy.files == [there])
    }

    @Test("CP-TEST-212: confirmed partial cleanup persists, cancelling review writes no history")
    func durableHistory() async throws {
        let tree = try PhotoTree(), spy = WriteSpy()
        let index = tree.root.appendingPathComponent("cache")
        let source = try folder(tree)
        let model = PhotoCleanerModel(writes: spy.writers(), coordinator: .indexed(directory: index))
        model.replaceSources([source])
        _ = try await prepareApproval(model)
        model.back()
        model.back()
        model.navigate(.history)
        await model.loadHistory()
        #expect(model.history.isEmpty && spy.files.isEmpty)
        model.navigate(.duplicates)
        let token = try await prepareApproval(model)
        spy.outcomes.withLock { $0 = [.processed,.failed] }
        await model.approve(token)
        model.close()
        let next = PhotoCleanerModel(writes: nil, coordinator: .indexed(directory: index))
        next.navigate(.history)
        await next.loadHistory()
        let entry = try #require(next.history.first)
        #expect(next.history.count == 1 && entry.processed == 1 && entry.failed == 1 && entry.files)
        #expect(entry.bytes == tree.png.count)
        await next.clearHistory()
        await next.loadHistory()
        #expect(!next.historyFailed && next.history.isEmpty)
    }
}
