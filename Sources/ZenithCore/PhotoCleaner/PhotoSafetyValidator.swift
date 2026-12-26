import CryptoKit
import Darwin
import Foundation
import Synchronization

/// Only the dedicated Clean Photos window opts in. Scanners and the default model have no write adapters.
struct PhotoWriteAdapters: Sendable {
    typealias Outcome = PhotoCleanupResult.Outcome
    typealias Coordinate = @Sendable (URL, URL, () -> Outcome) -> Outcome
    let coordinate: Coordinate
    let trash: @Sendable (URL) -> Outcome
    let photos: @Sendable (any PhotoSource, [PhotoCleanupPlan.Entry]) async -> Outcome

    static let system = Self(coordinate: { keeper, target, access in
        var result: Outcome = .skipped
        var error: NSError?
        NSFileCoordinator().coordinate(readingItemAt: keeper, options: .withoutChanges,
                                       writingItemAt: target, options: .forMoving, error: &error) { read, write in
            guard read.path == keeper.path, write.path == target.path else { return }
            result = access()
        }
        return result
    }, trash: { url in
        trashOutcome(url) {
            var location: NSURL?
            try FileManager.default.trashItem(at: url, resultingItemURL: &location)
            return location
        }
    }, photos: { source, entries in
        guard let library = source as? PhotosLibrarySource else { return .skipped }
        return await library.submitDeletion(entries)
    })

    static func trashOutcome(_ url: URL, perform: () throws -> NSURL?) -> Outcome {
        do {
            return try perform() == nil ? .unknown : .processed
        } catch let error as CocoaError where error.code == .userCancelled {
            return .cancelled
        } catch {
            // If the volume disappeared after submission the outcome cannot be inferred from an error.
            var info = stat()
            return lstat(url.path, &info) == 0 ? .failed : .unknown
        }
    }
}

struct PhotoFileBinding: Sendable {
    let url: URL
    let open: @Sendable () throws -> FileHandle

    // A descriptor can outlive a rename. Check both names again *after* both final opens.
    func stillBound(to handle: FileHandle, revision: String?) -> Bool {
        var opened = stat(), named = stat()
        return fstat(handle.fileDescriptor, &opened) == 0 && lstat(url.path, &named) == 0 &&
            named.st_mode & S_IFMT == S_IFREG && named.st_nlink == 1 &&
            named.st_dev == opened.st_dev && named.st_ino == opened.st_ino &&
            FolderPhotoSource.revision(named) == revision
    }
}

struct PhotoSafetyValidator: Sendable {
    typealias Outcome = PhotoCleanupResult.Outcome
    typealias Entry = PhotoCleanupPlan.Entry
    let coordinate: PhotoWriteAdapters.Coordinate
    let providers: [any PhotoSource]

    private func file(_ asset: PhotoAsset, target: Bool) async throws -> PhotoFileBinding {
        guard let folder = providers.first(where: { asset.sources.contains($0.id) }) as? FolderPhotoSource else {
            throw PhotoReadError.unavailable
        }
        return try await folder.bind(asset, target: target)
    }

    /// Coordinate the pair together. Keep both descriptors open through the final path/identity checks.
    func move(_ entry: Entry, trash: @escaping @Sendable (URL) -> Outcome) async -> Outcome {
        guard entry.target.id.scope == .files, entry.keeper.id.scope == .files,
              entry.target.id != entry.keeper.id, entry.target.protections.isEmpty, entry.keeper.canWitness,
              let target = try? await file(entry.target, target: true),
              let keeper = try? await file(entry.keeper, target: false) else { return .skipped }

        return coordinate(keeper.url, target.url) {
            do {
                let a = try target.open(), b = try keeper.open()
                try verifyFiles(a, b, entry: entry)
                return try withExtendedLifetime((a, b)) {
                    let keepCheck = try keeper.open()
                    let moveCheck = try target.open()
                    try Task.checkCancellation()
                    guard keeper.stillBound(to: keepCheck, revision: entry.keeper.revision),
                          target.stillBound(to: moveCheck, revision: entry.target.revision) else { return .skipped }
                    return withExtendedLifetime((keepCheck, moveCheck)) { trash(target.url) }
                }
            } catch {
                return Task.isCancelled ? .cancelled : .skipped
            }
        }
    }

    private func verifyFiles(_ target: FileHandle, _ keeper: FileHandle, entry: Entry) throws {
        if let expected = entry.similarKeeperDigest {
            guard entry.validRelationship else { throw PhotoReadError.invalidData }
            try verifySingle(target, asset: entry.target, expected: entry.digest)
            try verifySingle(keeper, asset: entry.keeper, expected: expected)
            return
        }
        guard let bytes = entry.target.byteCount, bytes > 0, bytes == entry.keeper.byteCount else {
            throw PhotoReadError.invalidData
        }
        var remaining = bytes
        var digest = SHA256()
        while remaining > 0 {
            try Task.checkCancellation()
            let limit = Int(min(remaining, 1 << 20))
            guard let a = try target.read(upToCount: limit), let b = try keeper.read(upToCount: limit),
                  a.count == limit, a == b else { throw PhotoReadError.invalidData }
            // Both originals supplied the exact same bytes for this block.
            digest.update(data: a)
            remaining -= Int64(limit)
        }
        guard try target.read(upToCount: 1)?.isEmpty != false,
              try keeper.read(upToCount: 1)?.isEmpty != false,
              Data(digest.finalize()) == entry.digest else { throw PhotoReadError.invalidData }
    }

    private func verifySingle(_ file: FileHandle, asset: PhotoAsset, expected: Data) throws {
        guard var remaining = asset.byteCount, remaining > 0 else { throw PhotoReadError.invalidData }
        var digest = SHA256()
        while remaining > 0 {
            try Task.checkCancellation()
            guard let data = try file.read(upToCount: Int(min(remaining, 1 << 20))), !data.isEmpty else {
                throw PhotoReadError.invalidData
            }
            digest.update(data: data)
            remaining -= Int64(data.count)
        }
        guard try file.read(upToCount: 1)?.isEmpty != false,
              Data(digest.finalize()) == expected else { throw PhotoReadError.invalidData }
    }

    func libraryEntryIsCurrent(_ entry: Entry, source: any PhotoSource) async -> Bool {
        do {
            guard await source.authorization() == .authorized, entry.target.id != entry.keeper.id,
                  entry.target.protections.isEmpty, entry.keeper.canWitness else { return false }
            for asset in [entry.target, entry.keeper] {
                guard asset.sources == [source.id], asset.id.belongs(to: source.id) else { return false }
                let current = try await source.metadata(for: asset.id)
                guard current.id == asset.id, current.sources == asset.sources, current.revision == asset.revision,
                      current.media == .photo, current.protections == asset.protections,
                      current.byteCount == nil || current.byteCount == asset.byteCount else { return false }
            }
            return true
        } catch { return false }
    }

    func verifyLibrary(_ entry: Entry, source: any PhotoSource) async -> Bool {
        guard await libraryEntryIsCurrent(entry, source: source) else { return false }
        do {
            try await DuplicateDetector().verifyOriginals(entry, source: source)
            return true
        } catch { return false }
    }
}

/// Cancellation and the first submission are mutually exclusive, including during coordinated reads.
final class PhotoSubmissionGate: Sendable {
    private enum State { case pending, cancelled, submitted }
    private let state = Mutex<State>(.pending)

    func cancel() -> Bool {
        state.withLock {
            guard $0 == .pending else { return false }
            $0 = .cancelled
            return true
        }
    }

    func begin() -> Bool {
        state.withLock {
            guard $0 != .cancelled, !Task.isCancelled else { return false }
            $0 = .submitted
            return true
        }
    }
}

/// A single-use executor bound to the exact plan consumed on the main actor.
actor ApprovedPhotoRemoval: PhotoRemovalService {
    private var approved: PhotoCleanupPlan?
    private let validator: PhotoSafetyValidator
    private let adapters: PhotoWriteAdapters
    private let begin: @Sendable () -> Bool

    init(approved: PhotoCleanupPlan, providers: [any PhotoSource], adapters: PhotoWriteAdapters,
         begin: @escaping @Sendable () -> Bool) {
        self.approved = approved
        validator = PhotoSafetyValidator(coordinate: adapters.coordinate, providers: providers)
        self.adapters = adapters
        self.begin = begin
    }

    func remove(_ plan: PhotoCleanupPlan) async throws -> PhotoCleanupResult {
        guard approved == plan else { throw PhotoReadError.permissionDenied }
        approved = nil
        var outcomes = Dictionary(uniqueKeysWithValues: plan.entries.map { ($0.target.id, PhotoCleanupResult.Outcome.skipped) })
        switch plan.scope {
        case .files:
            for entry in plan.entries {
                guard !Task.isCancelled else { break }
                let outcome = await validator.move(entry) { [begin, adapters] url in
                    guard begin() else { return .cancelled }
                    return adapters.trash(url)
                }
                outcomes[entry.target.id] = outcome
                if outcome == .unknown || outcome == .cancelled { break }
            }
        case let .library(name):
            if let source = validator.providers.first(where: { $0.id == .library(name) }) {
                var verified: [PhotoCleanupPlan.Entry] = []
                for entry in plan.entries {
                    if Task.isCancelled { break }
                    if await validator.verifyLibrary(entry, source: source) { verified.append(entry) }
                }
                var ready: [PhotoCleanupPlan.Entry] = []
                for entry in verified {
                    if await validator.libraryEntryIsCurrent(entry, source: source) { ready.append(entry) }
                }
                if !ready.isEmpty, await source.authorization() == .authorized, !Task.isCancelled, begin() {
                    let status = await adapters.photos(source, ready)
                    for entry in ready { outcomes[entry.target.id] = status }
                }
            }
        }
        if Task.isCancelled {
            for id in outcomes.keys where outcomes[id] == .skipped { outcomes[id] = .cancelled }
        }
        guard let result = PhotoCleanupResult(plan: plan, outcomes: outcomes) else { throw PhotoReadError.invalidData }
        return result
    }
}
