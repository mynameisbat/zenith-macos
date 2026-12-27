import Foundation
import Testing

/// What the baseline is compared with: the counts the sources have now.
struct ArchitectureCounts {
    var coreSwiftUIImports: [String: Int] = [:]
    var uncheckedSendable: [String: Int] = [:]
    var processLaunches: [String: Int] = [:]
    var longFiles: [String: Int] = [:]
    var singletons: [String: Int] = [:]
    var plainErrorEnums: [String: Int] = [:]

    /// `ZenithTestSupport` is left out: it does not ship.
    init(_ files: [SourceFile]) {
        let conforming = files.reduce(into: Set<String>()) { $0.formUnion(ArchitectureRules.zenithErrorExtensions($1)) }
        for file in files where file.module != "ZenithTestSupport" {
            func record(_ count: Int, in counts: inout [String: Int]) {
                if count > 0 { counts[file.path] = count }
            }
            if file.module == "ZenithCore" {
                record(ArchitectureRules.imports(file).filter { $0.message.hasSuffix("SwiftUI") }.count, in: &coreSwiftUIImports)
            }
            record(ArchitectureRules.uncheckedUses(file).count, in: &uncheckedSendable)
            record(ArchitectureRules.processLaunches(file).count, in: &processLaunches)
            record(ArchitectureRules.lengthCeiling(file.lineCount), in: &longFiles)
            record(ArchitectureRules.singletons(file).count, in: &singletons)
            record(ArchitectureRules.plainErrorEnums(file, conformingElsewhere: conforming).count, in: &plainErrorEnums)
        }
    }

    private static let errorBaselineFolders = ["ZenithCore/Features/PhotoCleaner/", "ZenithCore/Features/Vision/"]

    /// The whole of `ArchitectureBaseline.swift` for these counts.
    var baselineSource: String {
        func table(_ comment: String, _ name: String, _ counts: [String: Int]) -> String {
            let entries = counts.sorted { $0.key < $1.key }.map { "        \"\($0.key)\": \($0.value)" }
            let value = entries.isEmpty ? "[:]" : "[\n\(entries.joined(separator: ",\n"))\n    ]"
            return "    /// \(comment)\n    static let \(name): [String: Int] = \(value)\n"
        }
        let tables = [
            table("Core files that import SwiftUI, which the module table does not give Core.",
                  "coreSwiftUIImports", coreSwiftUIImports),
            table("Uses of `@unchecked Sendable` and `nonisolated(unsafe)`.", "uncheckedSendable", uncheckedSendable),
            table("Processes started outside `ZenithFoundation/Process`.", "processLaunches", processLaunches),
            table("Files over 600 lines: their length, rounded up to 50, so that not every small edit touches this list.", "longFiles", longFiles),
            table("`static let shared` declarations.", "singletons", singletons),
            table("Error enums that do not conform to `ZenithError`: only these two features may have one.",
                  "plainErrorEnums", plainErrorEnums.filter { entry in
                      Self.errorBaselineFolders.contains { entry.key.hasPrefix($0) }
                  })
        ]
        return """
        // Exact numbers: a test fails when one is exceeded and when one could be lowered. Paths are under `Sources/`.
        // Regenerate with:
        //   ZENITH_PRINT_ARCHITECTURE_BASELINE=1 swift test --filter printBaseline
        enum ArchitectureBaseline {
        \(tables.joined(separator: "\n"))}
        """
    }
}

@Suite("Architecture rules")
struct ArchitectureTests {
    private static let sources: [SourceFile] = {
        let folder = URL(fileURLWithPath: #filePath)  // …/Tests/ZenithArchitectureTests/ArchitectureTests.swift
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources")
        let paths = FileManager.default.enumerator(atPath: folder.path)?.compactMap { $0 as? String } ?? []
        return paths.filter { $0.hasSuffix(".swift") }.sorted().compactMap { path in
            (try? String(contentsOf: folder.appendingPathComponent(path), encoding: .utf8))
                .map { SourceFile(path: path, text: $0) }
        }
    }()

    private static let counts = ArchitectureCounts(sources)

    private func expectNone(_ violations: [Violation], sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(!Self.sources.isEmpty, sourceLocation: sourceLocation)
        let list = violations.map(\.description).joined(separator: "\n")
        #expect(violations.isEmpty, "\(violations.count) violation(s):\n\(list)", sourceLocation: sourceLocation)
    }

    private func expectRatchet(
        _ rule: String, _ actual: [String: Int], _ baseline: [String: Int],
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        expectNone(ArchitectureRules.ratchet(rule, actual: actual, baseline: baseline), sourceLocation: sourceLocation)
    }

    @Test("ArchitectureBaseline.swift for the sources as they are (printed on request, never written)")
    func printBaseline() {
        guard ProcessInfo.processInfo.environment["ZENITH_PRINT_ARCHITECTURE_BASELINE"] == "1" else { return }
        print("----- ArchitectureBaseline.swift -----\n\(Self.counts.baselineSource)\n----- end -----")
    }

    @Test("Modules import only what the table allows")
    func imports() {
        expectNone(Self.sources.flatMap(ArchitectureRules.imports)
            .filter { !($0.file.hasPrefix("ZenithCore/") && $0.message.hasSuffix("SwiftUI")) })
        expectRatchet("SwiftUI imports in Core", Self.counts.coreSwiftUIImports, ArchitectureBaseline.coreSwiftUIImports)
    }

    @Test("No ObservableObject, @Published or Combine")
    func observation() {
        expectNone(Self.sources.flatMap(ArchitectureRules.observation))
    }

    @Test("No willSet in a file with an observable type")
    func observedWillSet() {
        expectNone(Self.sources.flatMap(ArchitectureRules.observedWillSet))
    }

    @Test("No NSLog, and no print outside the command line modes")
    func logging() {
        expectNone(Self.sources.flatMap(ArchitectureRules.logging))
    }

    @Test("Every unchecked Sendable says why it is safe, and there are no new ones")
    func unchecked() {
        expectNone(Self.sources.filter { $0.module != "ZenithTestSupport" }.flatMap(ArchitectureRules.unexplainedUnchecked))
        expectRatchet("unchecked uses", Self.counts.uncheckedSendable, ArchitectureBaseline.uncheckedSendable)
    }

    @Test("Processes are started in ZenithFoundation/Process")
    func processes() {
        expectRatchet("process launches", Self.counts.processLaunches, ArchitectureBaseline.processLaunches)
    }

    @Test("No NSError(domain:)")
    func nsError() {
        expectNone(Self.sources.flatMap(ArchitectureRules.nsError))
    }

    @Test("Files stay under 600 lines, or under their ceiling")
    func fileLength() {
        expectRatchet("lines", Self.counts.longFiles, ArchitectureBaseline.longFiles)
    }

    @Test("No new singletons")
    func singletons() {
        expectRatchet("static shared", Self.counts.singletons, ArchitectureBaseline.singletons)
    }

    @Test("Test doubles do not ship")
    func testDoubles() {
        expectNone(Self.sources.filter { $0.module != "ZenithTestSupport" }.flatMap(ArchitectureRules.testDoubles))
    }

    @Test("Error enums conform to ZenithError")
    func errorEnums() {
        expectRatchet("plain error enums", Self.counts.plainErrorEnums, ArchitectureBaseline.plainErrorEnums)
    }
}
