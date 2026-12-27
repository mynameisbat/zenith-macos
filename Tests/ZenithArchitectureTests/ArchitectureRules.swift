import Foundation

struct Violation: Equatable, CustomStringConvertible {
    let file: String
    let line: Int
    let message: String

    var description: String { "Sources/\(file):\(line): \(message)" }
}

/// The rules of docs/architecture/ARCHITECTURE.md as pure functions over a source file.
enum ArchitectureRules {
    // MARK: - Imports

    private static let foundationImports: Set<String> = ["Foundation", "os", "Synchronization", "Darwin", "Observation"]

    /// Whether the module table lets `module` import `imported`.
    static func allows(_ module: String, toImport imported: String) -> Bool {
        let isOwn = imported.hasPrefix("Zenith")
        switch module {
        case "ZenithFoundation": return foundationImports.contains(imported)
        case "ZenithCore":
            // SwiftUI is not listed for Core; the files that import it today are in the baseline.
            return isOwn ? ["ZenithFoundation", "ZenithDisplayPrivate"].contains(imported) : imported != "SwiftUI"
        case "ZenithUI": return !isOwn || ["ZenithFoundation", "ZenithCore", "ZenithDisplayPrivate"].contains(imported)
        case "ZenithApp": return ["AppKit", "Foundation", "Synchronization", "ZenithFoundation", "ZenithUI"].contains(imported)
        case "ZenithTestSupport": return !isOwn || ["ZenithFoundation", "ZenithCore"].contains(imported)
        case "ZenithNowPlayingAdapter": return !isOwn
        default: return false  // a new module has to be added to the table
        }
    }

    static func imports(_ file: SourceFile) -> [Violation] {
        let pattern = #/^\s*(?:@\w+(?:\([^)]*\))?\s+)*(?:(?:public|package|internal|fileprivate|private)\s+)?import\s+(?:(?:struct|class|enum|protocol|typealias|func|let|var|actor)\s+)?(\w+)/#
        return matching(file, containing: ["import"]) { line in
            guard let match = line.firstMatch(of: pattern) else { return nil }
            let imported = String(match.1)
            return allows(file.module, toImport: imported) ? nil : "\(file.module) must not import \(imported)"
        }
    }

    // MARK: - Banned names

    static func observation(_ file: SourceFile) -> [Violation] {
        matching(file, containing: ["ObservableObject", "@Published", "Combine"]) { line in
            if line.contains(#/\bObservableObject\b/#) { return "ObservableObject: use @Observable" }
            if line.contains(#/@Published\b/#) { return "@Published: use @Observable" }
            if line.contains(#/\bimport\s+Combine\b/#) { return "import Combine: use Observation" }
            return nil
        }
    }

    /// Whatever a `willSet` calls runs in the middle of the change: a view drawn there keeps the old value.
    static func observedWillSet(_ file: SourceFile) -> [Violation] {
        guard file.code.contains(where: { $0.contains("@Observable") }) else { return [] }
        return matching(file, containing: ["willSet"]) { line in
            line.contains(#/\bwillSet\b/#) ? "willSet beside @Observable: report the change before it begins" : nil
        }
    }

    /// The command line modes, which are what standard output is for.
    static let printingFiles: Set<String> = [
        "ZenithApp/main.swift", "ZenithUI/ScreenshotRenderer.swift", "ZenithUI/ScreenCaptureDiagnostic.swift"
    ]

    static func logging(_ file: SourceFile) -> [Violation] {
        matching(file, containing: ["NSLog", "print"]) { line in
            if line.contains(#/\bNSLog\b/#) { return "NSLog: use ZenithLog" }
            if !printingFiles.contains(file.path), line.contains(#/(?:^|[^.\w]|\bSwift\.)(?:debugPrint|print)\(/#),
               !line.contains(#/\bfunc\s+(?:debugPrint|print)\(/#) {
                return "print outside a command line mode: use ZenithLog"
            }
            return nil
        }
    }

    static func nsError(_ file: SourceFile) -> [Violation] {
        matching(file, containing: ["NSError"]) { line in
            line.contains(#/\bNSError\(\s*domain:/#) ? "NSError(domain:): throw a ZenithError" : nil
        }
    }

    static func testDoubles(_ file: SourceFile) -> [Violation] {
        matching(file, containing: ["Mock", "Simulated", "Fake"]) { line in
            guard let match = line.firstMatch(of: #/\b(?:class|struct|enum|actor|protocol|typealias)\s+((?:Mock|Simulated|Fake)\w*)/#)
            else { return nil }
            return "\(match.1) belongs in ZenithTestSupport"
        }
    }

    // MARK: - Uses that are counted against a baseline

    static func uncheckedUses(_ file: SourceFile) -> [Violation] {
        matching(file, containing: ["@unchecked", "nonisolated(unsafe)"]) { line in
            if line.contains(#/@unchecked\s+Sendable\b/#) { return "@unchecked Sendable" }
            return line.contains("nonisolated(unsafe)") ? "nonisolated(unsafe)" : nil
        }
    }

    /// The uses that no `// SAFETY:` explains, on the same line or in the comment directly above.
    static func unexplainedUnchecked(_ file: SourceFile) -> [Violation] {
        uncheckedUses(file).filter { use in
            var index = use.line - 1
            if file.lines[index].contains("// SAFETY:") { return false }
            while index > 0 {
                index -= 1
                let above = file.lines[index].trimmingCharacters(in: .whitespaces)
                guard above.hasPrefix("//") || (above.hasPrefix("@") && !above.contains("{")) else { break }
                if above.contains("// SAFETY:") { return false }
            }
            return true
        }.map { Violation(file: $0.file, line: $0.line, message: "\($0.message) without // SAFETY: above it") }
    }

    static func processLaunches(_ file: SourceFile) -> [Violation] {
        guard !file.path.hasPrefix("ZenithFoundation/Process/") else { return [] }
        return matching(file, containing: ["Process", "posix_spawn"]) { line in
            line.contains(#/\bProcess(?:\.init)?\(|\bposix_spawnp?\(/#) ? "starts a process outside ZenithFoundation/Process" : nil
        }
    }

    static func singletons(_ file: SourceFile) -> [Violation] {
        matching(file, containing: ["shared"]) { line in
            line.contains(#/\bstatic\s+(?:nonisolated\(unsafe\)\s+)?(?:let|var)\s+shared\b/#) ? "static shared" : nil
        }
    }

    // MARK: - Error enums

    private static let errorProtocols: Set<String> = ["Error", "LocalizedError", "CustomNSError", "ZenithError"]

    private static func names(_ inheritance: Substring) -> [String] {
        inheritance.split(whereSeparator: { $0 == "," || $0 == "&" }).map {
            String($0.trimmingCharacters(in: .whitespaces).prefix { $0.isLetter || $0.isNumber || $0 == "_" })
        }
    }

    /// The type names that an extension in `file` makes conform to `ZenithError`, without the types around them.
    static func zenithErrorExtensions(_ file: SourceFile) -> Set<String> {
        var found: Set<String> = []
        for line in file.code where line.contains("ZenithError") {
            guard let match = line.firstMatch(of: #/\bextension\s+([\w.]+)\s*:([^{]*)/#),
                  names(match.2).contains("ZenithError"),
                  let name = match.1.split(separator: ".").last else { continue }
            found.insert(String(name))
        }
        return found
    }

    /// Enums declared as errors that do not conform to `ZenithError`, here or in one of the `extensions`.
    static func plainErrorEnums(_ file: SourceFile, conformingElsewhere extensions: Set<String>) -> [Violation] {
        matching(file, containing: ["enum"]) { line in
            guard let match = line.firstMatch(of: #/\benum\s+(\w+)(?:<[^>]*>)?\s*:([^{]*)/#) else { return nil }
            let inherited = names(match.2)
            let name = String(match.1)
            guard !errorProtocols.isDisjoint(with: inherited), !inherited.contains("ZenithError"),
                  !extensions.contains(name) else { return nil }
            return "error enum \(name) does not conform to ZenithError"
        }
    }

    // MARK: - Baselines

    static let lineLimit = 600

    /// 0 for a file within the limit, else its length rounded up to 50: the baseline then moves only when the file
    /// really grew or shrank.
    static func lengthCeiling(_ lines: Int) -> Int {
        lines > lineLimit ? (lines + 49) / 50 * 50 : 0
    }

    /// Compares counts with the baseline's. A baseline that could be lowered is a failure too, so it cannot go stale.
    static func ratchet(_ rule: String, actual: [String: Int], baseline: [String: Int]) -> [Violation] {
        Set(actual.keys).union(baseline.keys).sorted().compactMap { path in
            let found = actual[path] ?? 0
            let allowed = baseline[path] ?? 0
            guard found != allowed else { return nil }
            let advice = found > allowed ? "more than the baseline allows" : "lower it in ArchitectureBaseline.swift"
            return Violation(file: path, line: 1, message: "\(rule): \(found), baseline \(allowed): \(advice)")
        }
    }

    // MARK: -

    /// One violation per line of code for which `check` gives a message. `containing` is a cheap first filter.
    private static func matching(
        _ file: SourceFile, containing words: [String], _ check: (String) -> String?
    ) -> [Violation] {
        file.code.enumerated().compactMap { index, line in
            guard words.contains(where: { line.contains($0) }), let message = check(line) else { return nil }
            return Violation(file: file.path, line: index + 1, message: message)
        }
    }
}
