import Darwin
import Foundation
import Testing
@testable import ZenithCore

/// Logs of hundreds of megabytes are read when the app starts: these hold how little of them is ever in memory.
@Suite("AI agents: reading large logs in small pieces", .serialized)
struct AIAgentLogReadingTests {
    private let folder: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("zenith-ai-logs-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func cleanUp() { try? FileManager.default.removeItem(at: folder) }

    private func reply(_ id: String, text: String) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "type": "assistant", "sessionId": "s1", "cwd": "/Users/someone/demo", "timestamp": Date().ISO8601Format(),
            "message": [
                "id": id, "model": "claude-test-1", "stop_reason": "tool_use",
                "content": [["type": "text", "text": text]],
                "usage": ["input_tokens": 1, "output_tokens": 2]
            ]
        ], options: [.sortedKeys])
    }

    @Test("ALR-01: Long strings are emptied and everything around them stays, whatever they hold")
    func testLongStringsAreEmptied() throws {
        defer { cleanUp() }
        let long = String(repeating: #"say "hi" \ to C:\\temp\"# + "\n界 ", count: 1_000)
        let line = try JSONSerialization.data(withJSONObject: [
            "a": "first", "b": long, "c": ["d": long + "\\", "e": #"short "quoted" \"#, "f": [1, 2.5, true]], "g": "last"
        ], options: [.sortedKeys])

        let short = AIAgentJSON.withoutLongStrings(line)
        #expect(short.count < 200)
        let object = try #require(try JSONSerialization.jsonObject(with: short) as? NSDictionary)
        #expect(object == [
            "a": "first", "b": "", "c": ["d": "", "e": #"short "quoted" \"#, "f": [1, 2.5, true]], "g": "last"
        ] as NSDictionary)

        let plain = Data(#"{"type":"user","text":"nothing long"}"#.utf8)
        #expect(AIAgentJSON.withoutLongStrings(plain) == plain)
        // A string that never ends is left for the decoder to refuse.
        let broken = Data((#"{"type":"assistant","text":""# + String(repeating: "x", count: 20_000)).utf8)
        #expect(AIAgentJSON.withoutLongStrings(broken) == broken)
        #expect(ClaudeCodeLogParser().parse(line: broken) == .malformed)
    }

    @Test("ALR-02: A reply reads the same with a long text as with a short one")
    func testLongReplyParsesTheSame() throws {
        defer { cleanUp() }
        let parser = ClaudeCodeLogParser()
        guard case .record(var long) = parser.parse(line: try reply("m1", text: String(repeating: "\"tool\" output\n", count: 20_000))),
              case .record(let short) = parser.parse(line: try reply("m1", text: "ok")) else {
            Issue.record("a reply was not read")
            return
        }
        #expect(long.usage == AIAgentTokenUsage(input: 1, output: 2, cacheRead: 0, cacheWrite: 0))
        long.timestamp = short.timestamp
        #expect(long == short)
    }

    @Test("ALR-03: Lines longer and shorter than a piece come back whole and in order, across passes")
    func testLinesAcrossPieces() throws {
        defer { cleanUp() }
        let chunk = AIAgentLogTailer.chunkBytes
        let sizes = [10, chunk - 11, chunk, 3 * chunk + 7, 1, 0, 200_000, 5]
        let lines = sizes.enumerated().map { Data(repeating: UInt8(ascii: "a") + UInt8($0.offset), count: $0.element) }
        let file = folder.appendingPathComponent("log.jsonl")
        try Data(lines.joined(separator: [0x0A]) + [0x0A]).write(to: file)

        for budgetPerPass in [100_000, chunk + 1, 50_000_000] {
            let tailer = AIAgentLogTailer()
            var read: [Data] = []
            var hasMore = true
            var passes = 0
            while hasMore, passes < 1_000 {
                var budget = budgetPerPass
                hasMore = tailer.readNewLines(path: file.path, budget: &budget) { read.append($0) }
                #expect(budget >= 0)
                passes += 1
            }
            #expect(read == lines.filter { !$0.isEmpty })
        }
    }

    @Test("ALR-04: A line too long to keep is passed over, even when it arrives in parts, and the next one is read")
    func testOverlongLineIsPassedOver() throws {
        defer { cleanUp() }
        let file = folder.appendingPathComponent("log.jsonl")
        let part = Data(repeating: UInt8(ascii: "x"), count: AIAgentLogTailer.maxPendingBytes - 100)
        try (Data("before\n".utf8) + part).write(to: file)
        let tailer = AIAgentLogTailer()
        var read: [String] = []
        func pass() {
            var budget = Int.max
            #expect(!tailer.readNewLines(path: file.path, budget: &budget) { read.append(String(decoding: $0.prefix(20), as: UTF8.self)) })
        }
        pass()
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: part)
        pass()
        try handle.write(contentsOf: Data("end\nafter\n".utf8))
        pass()
        #expect(read == ["before", "after"])
    }

    @Test("ALR-05: Reading a large log needs a few megabytes, not the log's size several times over")
    func testMemoryStaysSmall() throws {
        defer { cleanUp() }
        let file = folder.appendingPathComponent("s1.jsonl")
        FileManager.default.createFile(atPath: file.path, contents: nil)
        let handle = try FileHandle(forWritingTo: file)
        let text = String(repeating: "\"output\" of a tool\n", count: 10_000)
        let lines = 200
        for index in 0..<lines {
            try autoreleasepool { try handle.write(contentsOf: reply("m\(index)", text: text) + [0x0A]) }
        }
        let size = try handle.offset()
        try handle.close()
        #expect(size > 40_000_000)

        let source = JSONLinesAgentSource(
            kind: .claudeCode, roots: [folder], parser: ClaudeCodeLogParser(), sessionKey: .fromRecord, maxDepth: 4
        )
        let before = Self.peakFootprint()
        var result = try source.update(changedPaths: nil, now: Date())
        while result.hasMoreWork { result = try source.update(changedPaths: [], now: Date()) }
        let grown = Self.peakFootprint() - before
        #expect(result.snapshot.sessionUsage?.total == lines * 3)
        #expect(grown < 16_000_000, "the peak grew by \(grown) bytes")
    }

    @Test("ALR-06: Times are read with and without fractions, with an offset, and as epoch numbers")
    func testDates() {
        defer { cleanUp() }
        let expected = Date(timeIntervalSince1970: 1_794_581_044)
        for text in ["2026-11-13T14:44:04Z", "2026-11-13T21:44:04+07:00", "2026-11-13T14:44:04.000Z"] {
            #expect(AIAgentJSON.date(text) == expected)
        }
        #expect(AIAgentJSON.date("2026-11-13T14:44:04.662Z").map { abs($0.timeIntervalSince(expected) - 0.662) < 0.001 } == true)
        #expect(AIAgentJSON.date(1_794_581_044) == expected)
        #expect(AIAgentJSON.date(1_794_581_044_000) == expected)
        #expect(AIAgentJSON.date("yesterday") == nil)
        #expect(AIAgentJSON.date(nil) == nil)
    }

    private static func peakFootprint() -> Int64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? info.ledger_phys_footprint_peak : 0
    }
}
