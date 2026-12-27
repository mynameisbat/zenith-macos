import Testing

/// Each rule on a sample that breaks it and one that does not.
@Suite("Architecture rule samples")
struct ArchitectureRuleSampleTests {
    private func file(_ text: String, at path: String = "ZenithCore/Features/X/X.swift") -> SourceFile {
        SourceFile(path: path, text: text)
    }

    private func lines(_ violations: [Violation]) -> [Int] { violations.map(\.line) }

    @Test("Comments and literal text are blanked; lines and interpolated code stay")
    func stripping() {
        let source = #####"""
        a // NSLog
        /* NSLog /* nested */ NSLog */ b
        let s = "NSLog \" NSLog \(value("NSLog")) NSLog"
        let r = #"NSLog " NSLog"#
        let m = """
            NSLog "quoted"
            """
        let x = #/NSLog"/#
        #if DEBUG
        NSLog("kept")
        """#####
        let code = file(source).code
        #expect(code.count == 10)
        #expect(code.enumerated().filter { $0.element.contains("NSLog") }.map(\.offset) == [9])
        #expect(code[1].hasSuffix(" b"))
        #expect(code[2].contains("value("))
        #expect(code[8] == "#if DEBUG")
    }

    @Test("Imports")
    func imports() {
        let bad = file("import Foundation\n@preconcurrency import AppKit", at: "ZenithFoundation/A.swift")
        #expect(lines(ArchitectureRules.imports(bad)) == [2])
        #expect(lines(ArchitectureRules.imports(file("package import struct SwiftUI.Color"))) == [1])
        #expect(lines(ArchitectureRules.imports(file("import ZenithUI"))) == [1])
        #expect(lines(ArchitectureRules.imports(file("import ZenithTestSupport", at: "ZenithUI/A.swift"))) == [1])
        #expect(lines(ArchitectureRules.imports(file("import ZenithCore", at: "ZenithApp/main.swift"))) == [1])
        #expect(ArchitectureRules.imports(file("import AppKit\nimport ZenithFoundation\n// import SwiftUI")).isEmpty)
    }

    @Test("Observation")
    func observation() {
        let bad = file("import Combine\nclass A: ObservableObject {\n    @Published var a = 0\n}")
        #expect(lines(ArchitectureRules.observation(bad)) == [1, 2, 3])
        #expect(ArchitectureRules.observation(file("@Observable final class A {} // was ObservableObject")).isEmpty)
    }

    @Test("willSet beside an observable type")
    func observedWillSet() {
        let hook = "    var a = 0 { willSet { tell(newValue) } }\n}"
        #expect(lines(ArchitectureRules.observedWillSet(file("@Observable\nclass A {\n\(hook)"))) == [3])
        #expect(ArchitectureRules.observedWillSet(file("class A {\n\(hook)")).isEmpty)
        #expect(ArchitectureRules.observedWillSet(file("@Observable class A { // no willSet\n}")).isEmpty)
    }

    @Test("Logging")
    func logging() {
        let bad = file("NSLog(\"a\")\nprint(\"b\")\nSwift.print(1)")
        #expect(lines(ArchitectureRules.logging(bad)) == [1, 2, 3])
        let good = file("printer.print(a)\nfootprint(1)\nfunc print(_ a: Int)\nlet s = \"print(\"")
        #expect(ArchitectureRules.logging(good).isEmpty)
        #expect(ArchitectureRules.logging(file("print(1)", at: "ZenithApp/main.swift")).isEmpty)
    }

    @Test("Unchecked Sendable and nonisolated(unsafe)")
    func unchecked() {
        let bad = file("// SAFETY: a queue.\nlet a = 0\nfinal class A: @unchecked Sendable {}\nnonisolated(unsafe) var b = 0")
        #expect(lines(ArchitectureRules.uncheckedUses(bad)) == [3, 4])
        #expect(lines(ArchitectureRules.unexplainedUnchecked(bad)) == [3, 4])
        let good = file("""
            // SAFETY: one serial queue
            // guards everything.
            @MainActor
            final class A: @unchecked Sendable {}
            nonisolated(unsafe) var b = 0  // SAFETY: never written.
            """)
        #expect(lines(ArchitectureRules.uncheckedUses(good)) == [4, 5])
        #expect(ArchitectureRules.unexplainedUnchecked(good).isEmpty)
    }

    @Test("Process launches")
    func processes() {
        let source = "let a = Process()\nposix_spawn(&pid, path, nil, nil, argv, env)"
        #expect(lines(ArchitectureRules.processLaunches(file(source))) == [1, 2])
        #expect(ArchitectureRules.processLaunches(file(source, at: "ZenithFoundation/Process/A.swift")).isEmpty)
        let good = file("shutDownProcess()\nProcessInfo()\nposix_spawn_file_actions_init(&a)")
        #expect(ArchitectureRules.processLaunches(good).isEmpty)
    }

    @Test("NSError, singletons and test doubles")
    func names() {
        #expect(lines(ArchitectureRules.nsError(file("throw NSError(domain: \"a\", code: 1)"))) == [1])
        #expect(ArchitectureRules.nsError(file("let e = error as NSError")).isEmpty)
        #expect(lines(ArchitectureRules.singletons(file("public static let shared = A()"))) == [1])
        #expect(ArchitectureRules.singletons(file("static let sharedQueue = 1\nlet a = A.shared")).isEmpty)
        #expect(lines(ArchitectureRules.testDoubles(file("final class MockA {}\nstruct FakeB {}"))) == [1, 2])
        #expect(ArchitectureRules.testDoubles(file("let mock = MockA()\nstruct Mouse {}")).isEmpty)
    }

    @Test("Error enums")
    func errorEnums() {
        let bad = file("enum AError: Error {}\nprivate enum B: Int, LocalizedError {}")
        #expect(lines(ArchitectureRules.plainErrorEnums(bad, conformingElsewhere: [])) == [1, 2])
        let good = file("enum CError: ZenithError, Equatable {}\nenum DError: Error {}\nenum Failure { case a }")
        let elsewhere = ArchitectureRules.zenithErrorExtensions(file("extension Outer.DError: ZenithError {}"))
        #expect(elsewhere == ["DError"])
        #expect(ArchitectureRules.plainErrorEnums(good, conformingElsewhere: elsewhere).isEmpty)
    }

    @Test("A baseline fails both when exceeded and when it could be lowered")
    func ratchet() {
        let found = ArchitectureRules.ratchet("n", actual: ["a": 2, "b": 1, "new": 1], baseline: ["a": 1, "b": 1, "gone": 3])
        #expect(found.map(\.file) == ["a", "gone", "new"])
        #expect(found[1].message.contains("lower it"))
        #expect([600, 601, 650, 651].map(ArchitectureRules.lengthCeiling) == [0, 650, 650, 700])
        #expect(SourceFile(path: "a", text: "1\n2\n").lineCount == 2)
        #expect(SourceFile(path: "a", text: "1\n2").lineCount == 2)
    }
}
