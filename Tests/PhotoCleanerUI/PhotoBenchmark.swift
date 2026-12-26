import AppKit
import Darwin
import Foundation
@testable import ZenithCore

/// Deterministic virtual volume. Do not include image synthesis or the fixture store in scan timings.
private actor FixtureVolume: PhotoSource {
    nonisolated let id = PhotoSourceID.folder(volume: "fixture", root: "PNG")
    let files: [PhotoFixtures.File]
    let size: Int64
    private var cursor = 0
    private var streams = [Int: Bool]()
    private var sequence = 0
    private(set) var highWater = 0
    private(set) var readBytes: Int64 = 0

    init(blocks: Int) throws {
        var dataset: [PhotoFixtures.File] = []
        for block in 0..<blocks {
            let chunk = try autoreleasepool { try PhotoFixtures.f100(block: block) }
            dataset.append(contentsOf: chunk.files)
        }
        files = dataset
        size = dataset.reduce(0) { $0 + Int64($1.data.count) }
    }

    func authorization() -> PhotoAuthorization { .authorized }

    func assets() -> AsyncThrowingStream<PhotoAsset, Error> {
        precondition(streams.isEmpty)
        cursor = 0
        highWater = 0
        readBytes = 0
        return .init(unfolding: { await self.next() })
    }

    private func next() -> PhotoAsset? {
        guard cursor < files.count else { return nil }
        defer { cursor += 1 }
        return item(cursor)
    }

    private func item(_ index: Int) -> PhotoAsset {
        let file = files[index]
        return PhotoAsset(id: .file(volume: "fixture", resource: String(index)), sources: [id],
                          revision: "1", name: file.name, byteCount: Int64(file.data.count))!
    }

    private func index(_ key: PhotoAsset.ID) throws -> Int {
        guard case .file("fixture", let raw) = key, let i = Int(raw), files.indices.contains(i) else {
            throw PhotoReadError.unavailable
        }
        return i
    }

    func metadata(for key: PhotoAsset.ID) throws -> PhotoAsset { item(try index(key)) }

    func thumbnail(for key: PhotoAsset.ID, maxPixelSize: Int) throws -> CGImage {
        let file = files[try index(key)]
        guard let image = ImageThumbnailService.shared.generateThumbnail(from: file.data, maxPixelDimension: maxPixelSize)
        else { throw PhotoReadError.invalidData }
        return image
    }

    func original(for key: PhotoAsset.ID, chunkSize: Int) -> AsyncThrowingStream<Data, Error> {
        sequence += 1
        let handle = sequence
        streams[handle] = false
        highWater = max(highWater, streams.count)
        return .init(unfolding: { try await self.read(key, handle, chunkSize) })
    }

    private func read(_ key: PhotoAsset.ID, _ handle: Int, _ limit: Int) throws -> Data? {
        guard streams[handle] == false else { streams[handle] = nil; return nil }
        let data = files[try index(key)].data
        precondition(data.count <= limit)
        streams[handle] = true
        readBytes += Int64(data.count)
        return data
    }

    func assertDrained() { precondition(streams.isEmpty && (1...4).contains(highWater)) }
}

private func rss() -> UInt64 {
    var info = mach_task_basic_info()
    var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.stride)
    let status = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
        }
    }
    precondition(status == KERN_SUCCESS && info.resident_size > 0)
    return UInt64(info.resident_size)
}

@main @MainActor
struct PhotoBenchmark {
    static func main() async throws {
        _ = NSApplication.shared
        let blocks = Int(CommandLine.arguments[1])!
        precondition([10, 100, 500].contains(blocks))
        let source = try FixtureVolume(blocks: blocks)
        // SQLite uses SQLITE_OPEN_NOFOLLOW. Foundation may return the /tmp alias even after resolution.
        guard let canonical = realpath(FileManager.default.temporaryDirectory.path, nil) else { throw CocoaError(.fileNoSuchFile) }
        defer { free(canonical) }
        let temp = URL(fileURLWithPath: String(cString: canonical), isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: temp) }
        let index = try SQLitePhotoIndex(directory: temp)
        let coordinator = PhotoScanCoordinator(index: index)
        let model = PhotoCleanerModel(writes: nil, coordinator: coordinator)
        let controller = PhotoCleanerWindowController { model }
        let window = controller.presentationWindow()
        defer { window.close() }
        if blocks == 10 {
            // A real directory complements the scale runs. Keep it separate from the SQLite store.
            let folder = temp.appendingPathComponent("F1K", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            for file in source.files { try file.data.write(to: folder.appendingPathComponent(file.name)) }
            let whitelist = CleanerWhitelistService(storageURL: temp.appendingPathComponent("rules.json"))
            let disk = try FolderPhotoSource(root: folder, whitelist: whitelist)
            model.replaceSources([disk], folders: [disk.id: folder])
        } else {
            model.replaceSources([source], folders: [source.id: URL(fileURLWithPath: "/Fixture")])
        }
        window.contentView?.layoutSubtreeIfNeeded()
        precondition(!window.isVisible)
        let hardware = ProcessInfo.processInfo
        print("macOS \(hardware.operatingSystemVersionString) arm64 CPUs=\(hardware.processorCount) RAM=\(hardware.physicalMemory)")
        print("PNG count=\(blocks * 100) bytes=\(source.size) HEIC=0 JPEG=0")
        for pass in (blocks != 500 ? ["cold", "warm"] : ["stress"]) {
            let baseline = rss()
            let sample = Task.detached {
                var peak = baseline
                while !Task.isCancelled {
                    peak = max(peak, rss())
                    do { try await Task.sleep(for: .milliseconds(100)) } catch { break }
                }
                return peak
            }
            let cpu = clock()
            let start = ContinuousClock.now
            await model.scan()
            let elapsed = start.duration(to: .now)
            let cpuTime = Double(clock() - cpu) / Double(CLOCKS_PER_SEC)
            window.contentView?.layoutSubtreeIfNeeded()
            let endRSS = rss()
            try await Task.sleep(for: .seconds(10))
            sample.cancel()
            let peak = max(await sample.value, endRSS)
            let metrics = model.scanMetrics
            let reads: String
            if blocks == 10 {
                reads = "disk"
            } else {
                await source.assertDrained()
                reads = "read=\(await source.readBytes) streams=\(await source.highWater)"
            }
            print("\(pass) wall=\(elapsed) cpu_s=\(cpuTime) base=\(baseline) peak=\(peak) delta=\(peak - baseline) \(reads) hash=\(metrics.hashed) hits=\(metrics.cacheHits) groups=\(model.groups.count)")
            precondition(model.phase == .finished && model.notice == nil)
            precondition(model.summary.count == blocks * 100 && model.summary.bytes == source.size)
            precondition(model.summary.errors == 0 && model.summary.unverified == 0)
            precondition(model.groups.count == blocks * 21 && model.policy.eligibleCount == blocks * 29)
            precondition(metrics.comparisons == blocks * 29)
            if pass == "warm" {
                precondition(metrics.hashed == 0 && metrics.cacheHits > 0)
            } else {
                precondition(metrics.cacheHits == 0 && metrics.hashed > 0)
            }
            if blocks == 100 { precondition(peak - baseline <= 500_000_000) }
        }
    }
}
