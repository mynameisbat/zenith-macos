import Foundation
import Testing

/// The module rules of docs/architecture/ARCHITECTURE.md that the compiler does not check.
@Suite("Module boundaries")
struct ModuleBoundaryTests {
    private let root = URL(fileURLWithPath: #filePath)  // …/Tests/ZenithArchitectureTests/ModuleBoundaryTests.swift
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    @Test("ZenithFoundation imports neither AppKit nor SwiftUI")
    func foundationStaysHeadless() throws {
        let folder = root.appendingPathComponent("Sources/ZenithFoundation")
        let files = try #require(FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        #expect(!files.isEmpty)
        let forbidden = #/(?m)^\s*(?:@\w+\s+)*(?:(?:public|package|internal|private)\s+)?import\s+(?:\w+\s+)?(?:AppKit|SwiftUI)\b/#
        for file in files {
            let source = try String(contentsOf: file, encoding: .utf8)
            #expect(source.firstMatch(of: forbidden) == nil, "\(file.lastPathComponent)")
        }
    }

    @Test("No shipping target depends on ZenithTestSupport")
    func testSupportDoesNotShip() throws {
        let manifest = try String(contentsOf: root.appendingPathComponent("Package.swift"), encoding: .utf8)
        // One piece of the manifest per target declaration, starting with its name.
        let targets = manifest.split(separator: #/\.(?=(?:target|executableTarget|testTarget)\()/#)
            .dropFirst()
        var shipping: [String] = []
        for target in targets where !target.hasPrefix("testTarget") {
            let name = String(try #require(target.firstMatch(of: #/name: "(\w+)"/#)).1)
            guard name != "ZenithTestSupport" else { continue }
            shipping.append(name)
            #expect(!target.contains("\"ZenithTestSupport\""), "\(name)")
        }
        #expect(Set(shipping).isSuperset(of: ["ZenithFoundation", "ZenithCore", "ZenithUI", "ZenithApp"]))
    }
}
