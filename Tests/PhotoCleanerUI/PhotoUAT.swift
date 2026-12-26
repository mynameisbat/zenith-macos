import CryptoKit
import Foundation

/// An isolated acceptance exercise. All writes are confined to a fresh fixture tree.
@main
struct PhotoUAT {
    enum Failure: Error { case fixture, detection, selection, cancelled, recovery, restored }

    static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    @MainActor static func main() async throws {
        let fm = FileManager.default
        guard let path = realpath(fm.temporaryDirectory.path, nil) else { throw Failure.fixture }
        defer { free(path) }
        let root = URL(fileURLWithPath: String(cString: path), isDirectory: true)
            .appendingPathComponent("zenith-acceptance-" + UUID().uuidString)
        let input = root.appendingPathComponent("input")
        let recovery = root.appendingPathComponent("recovery")
        for directory in [root, input, recovery] {
            try fm.createDirectory(at: directory, withIntermediateDirectories: false,
                                   attributes: [.posixPermissions: 0o700])
        }
        var manifest = [String: String]()
        var expected = Set<Set<String>>()
        for block in 0..<10 {
            let fixture = try PhotoFixtures.f100(block: block)
            expected.formUnion(fixture.groups)
            for file in fixture.files {
                try file.data.write(to: input.appendingPathComponent(file.name), options: .withoutOverwriting)
                manifest[file.name] = digest(file.data)
            }
        }
        try JSONEncoder().encode(manifest).write(to: root.appendingPathComponent("before.json"))
        func names(_ directory: URL) throws -> Set<String> {
            Set(try fm.contentsOfDirectory(atPath: directory.path))
        }
        let allowed = Set(manifest.keys)
        let adapters = PhotoWriteAdapters(coordinate: { _, _, access in access() }, trash: { url in
            guard url.deletingLastPathComponent().path == input.path,
                  allowed.contains(url.lastPathComponent) else { return .failed }
            do {
                try FileManager.default.moveItem(at: url, to: recovery.appendingPathComponent(url.lastPathComponent))
                return .processed
            } catch { return .failed }
        }, photos: { _, _ in fatalError("Unexpected library write") })
        let model = PhotoCleanerModel(writes: adapters)
        let rules = CleanerWhitelistService(storageURL: root.appendingPathComponent("rules.json"))
        let source = try FolderPhotoSource(root: input, whitelist: rules)
        model.replaceSources([source], folders: [source.id: input])
        await model.scan()
        let groups = Set(model.groups.map { Set($0.members.compactMap(\.name)) })
        guard groups == expected, model.summary.count == manifest.count, model.policy.selected.isEmpty,
              model.summary.errors == 0, model.summary.unverified == 0 else { throw Failure.detection }
        model.smartSelect()
        model.review()
        model.confirm(.files)
        guard let stale = model.approvalID, let section = model.sections.first else { throw Failure.selection }
        let targets = Set(section.targets.compactMap(\.name))
        guard targets.count == 290, expected.allSatisfy({ $0.subtracting(targets).count == 1 })
        else { throw Failure.selection }
        model.back()
        await model.approve(stale)
        let cancelled = try names(recovery).count
        guard cancelled == 0, try names(input) == allowed else { throw Failure.cancelled }
        model.confirm(.files)
        guard let token = model.approvalID, token != stale else { throw Failure.selection }
        await model.approve(token)
        let moved = try names(recovery), remaining = try names(input)
        let missing = expected.filter { $0.intersection(remaining).count != 1 }.count
        let wrong = moved.symmetricDifference(targets).count
        guard wrong == 0, missing == 0, remaining == allowed.subtracting(targets),
              model.report?.count(.processed) == moved.count else { throw Failure.recovery }
        model.close()
        for name in moved {
            try fm.moveItem(at: recovery.appendingPathComponent(name), to: input.appendingPathComponent(name))
        }
        let restored = try names(input)
        guard restored == allowed, try names(recovery).isEmpty else { throw Failure.restored }
        for (name, hash) in manifest {
            guard try digest(Data(contentsOf: input.appendingPathComponent(name))) == hash else { throw Failure.restored }
        }
        let result = ["groups": groups.count, "cancelledMoves": cancelled, "moved": moved.count,
                      "restored": restored.subtracting(remaining).count, "survivors": remaining.count,
                      "wrongTargets": wrong, "missingKeepers": missing]
        try JSONEncoder().encode(result).write(to: root.appendingPathComponent("result.json"))
        print(root.path)
    }
}
