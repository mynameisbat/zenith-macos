import Foundation
import Testing
@testable import ZenithCore

/// The user's own list of things no cleaning tool may remove. It is a JSON file written by hand, so it can hold a
/// mistake, and it can change while Zenith runs.
@Suite("Cleaner whitelist")
struct CleanerWhitelistTests {
    /// A list in a throwaway folder, never the user's own.
    private final class Sandbox {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("zenith_list_\(UUID().uuidString)", isDirectory: true)
        var file: URL { folder.appendingPathComponent("whitelist.json") }

        init(_ contents: String? = nil) throws {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if let contents { try write(contents) }
        }

        deinit {
            chmod(file.path, 0o600)
            try? FileManager.default.removeItem(at: folder)
        }

        func write(_ contents: String) throws { try Data(contents.utf8).write(to: file) }
        func read() throws -> String { String(decoding: try Data(contentsOf: file), as: UTF8.self) }

        /// The folder by its real path: the temporary folder itself is behind a link (`/var`).
        func realFolder() throws -> String {
            let real = try #require(realpath(folder.path, nil))
            defer { free(real) }
            return String(cString: real)
        }

        func make(_ path: String) throws {
            try FileManager.default.createDirectory(at: folder.appendingPathComponent(path), withIntermediateDirectories: true)
        }

        func link(_ path: String, to target: String) throws {
            try FileManager.default.createSymbolicLink(atPath: folder.appendingPathComponent(path).path, withDestinationPath: target)
        }
    }

    @Test("LIST-01: while the list cannot be read, nothing may be removed", arguments: [
        #"{"paths": ["/Volumes/Work/keep""#,             // cut off
        "{\n  \"paths\": [\n    \"/a\" \"/b\"\n  ]\n}",  // a comma is missing
        "",                                              // an empty file
        #"{"paths": "/Volumes/Work/keep"}"#,             // not a list
        #"{"paths": ["/Volumes/Work/keep", 7]}"#,        // not only names
        #"{"path": ["/Volumes/Work/keep"]}"#,            // a word Zenith does not know, so the list would do nothing
        #"["/Volumes/Work/keep"]"#
    ])
    func damaged(contents: String) throws {
        let sandbox = try Sandbox(contents)
        let list = CleanerWhitelistService(storageURL: sandbox.file)
        #expect(list.isWhitelisted(path: "/Volumes/Work/keep/build"))
        #expect(list.protectsRemoval(of: "/Volumes/Work"))
        #expect(list.protectsApp(at: "/Applications/Example.app", identifier: "com.example.app"))
    }

    @Test("LIST-02: a list Zenith may not open counts as damaged, not as empty")
    func closed() throws {
        let sandbox = try Sandbox(#"{"paths": ["/Volumes/Work/keep"]}"#)
        #expect(chmod(sandbox.file.path, 0) == 0)
        #expect(CleanerWhitelistService(storageURL: sandbox.file).protectsRemoval(of: "/Volumes/Work/keep"))
    }

    @Test("LIST-03: a change never replaces a list that could not be read")
    func editsKeepDamagedFile() throws {
        let damaged = #"{"paths": ["/Volumes/Work/keep""#
        let sandbox = try Sandbox(damaged)
        let list = CleanerWhitelistService(storageURL: sandbox.file)
        list.addPath("/Volumes/Work/other")
        list.removePath("/Volumes/Work/keep")
        list.addBundleId("com.example.app")
        list.removeBundleId("com.example.app")
        list.resetToDefaults()
        _ = list.allPaths    // waits for a change that is still being made
        #expect(try sandbox.read() == damaged)
        #expect(list.isWhitelisted(path: "/Volumes/Work/keep"))
    }

    @Test("LIST-04: a change made by hand counts at the next check, without starting Zenith again")
    func editedByHand() throws {
        let sandbox = try Sandbox()
        let list = CleanerWhitelistService(storageURL: sandbox.file)
        #expect(!list.isWhitelisted(path: "/Volumes/Work/keep"))
        try sandbox.write(#"{"paths": ["/Volumes/Work/keep"]}"#)
        #expect(list.protectsRemoval(of: "/Volumes/Work"))
        #expect(!list.isWhitelisted(path: "/Volumes/Work/other"))
        try sandbox.write(#"{"paths": ["/Volumes/Work/keep"}"#)
        #expect(list.isWhitelisted(path: "/Volumes/Work/other"))
        try sandbox.write(#"{"paths": ["/Volumes/Work/other"]}"#)
        #expect(list.isWhitelisted(path: "/Volumes/Work/other"))
        #expect(!list.isWhitelisted(path: "/Volumes/Work/keep"))
        try FileManager.default.removeItem(at: sandbox.file)
        #expect(!list.isWhitelisted(path: "/Volumes/Work/other"))
    }

    @Test("LIST-05: no list, or an empty one, protects only what Zenith always protects", arguments: [nil, "{}", #"{"paths": []}"#])
    func empty(contents: String?) throws {
        let sandbox = try Sandbox(contents)
        let list = CleanerWhitelistService(storageURL: sandbox.file)
        #expect(!list.isWhitelisted(path: "/Volumes/Work/keep"))
        #expect(!list.protectsRemoval(of: "/Volumes/Work"))
        #expect(!list.protectsApp(at: "/Applications/Example.app", identifier: "com.example.app"))
        #expect(list.isWhitelisted(path: "/Volumes/Games/Steam/steamapps/common"))
        list.addPath("/Volumes/Work/keep")
        #expect(CleanerWhitelistService(storageURL: sandbox.file).allPaths == ["/Volumes/Work/keep"])
    }

    @Test("LIST-06: the problem names the file, and the line when it is known, until the file is right again")
    func problem() throws {
        let sandbox = try Sandbox("{\n  \"paths\": [\n    \"/a\" \"/b\"\n  ]\n}")
        let list = CleanerWhitelistService(storageURL: sandbox.file)
        let problem = try #require(list.problem)
        #expect(problem.file == sandbox.file && problem.line == 3)
        #expect(problem.location.hasSuffix("/whitelist.json:3"))

        try sandbox.write(#"["/a"]"#)
        #expect(try #require(list.problem).location.hasSuffix("/whitelist.json"))

        try sandbox.write(#"{"paths": ["/a"]}"#)
        #expect(list.problem == nil)
        #expect(chmod(sandbox.file.path, 0) == 0)
        #expect(list.problem != nil)
        #expect(chmod(sandbox.file.path, 0o600) == 0)
        #expect(list.problem == nil && list.allPaths == ["/a"])

        try FileManager.default.removeItem(at: sandbox.file)
        #expect(list.problem == nil)
        try FileManager.default.createSymbolicLink(at: sandbox.file, withDestinationURL: sandbox.folder.appendingPathComponent("gone.json"))
        #expect(list.problem != nil, "a link to a list that is not there now, on a drive that was taken out for example")
    }

    @Test("LIST-07: the system cleaner removes nothing while the list is damaged, says why, and obeys it once corrected")
    @MainActor func systemCleaner() async throws {
        let home = try Sandbox()
        let caches = home.folder.appendingPathComponent("Library/Caches", isDirectory: true)
        let kept = caches.appendingPathComponent("com.acme.kept"), junk = caches.appendingPathComponent("com.acme.junk")
        for folder in [kept, junk] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(count: 2_000_000).write(to: folder.appendingPathComponent("blob"))
        }
        let cleaner = SystemCleanerService(homeDirectory: home.folder.path, whitelist: CleanerWhitelistService(storageURL: home.file))
        await cleaner.scan()
        #expect(cleaner.selectedJunkSize >= 4_000_000)

        try home.write(#"{"paths": ["\#(kept.path)""#)
        #expect(await cleaner.cleanSelected() == 0)
        #expect(FileManager.default.fileExists(atPath: kept.path) && FileManager.default.fileExists(atPath: junk.path))
        #expect(cleaner.statusMessage == CleanerWhitelistService(storageURL: home.file).problem?.message)
        await cleaner.scan()
        #expect(cleaner.totalItemCount == 2, "finding nothing would hide that something is wrong")

        try home.write(#"{"paths": ["\#(kept.path)"]}"#)
        #expect(await cleaner.cleanSelected() >= 2_000_000)
        #expect(FileManager.default.fileExists(atPath: kept.path) && !FileManager.default.fileExists(atPath: junk.path))
        #expect(cleaner.lastFailedItemNames == ["com.acme.kept"], "ticked before it was protected: what stays is named")
    }

    @Test("LIST-19: a word Zenith does not know is a mistake also beside one it knows, shown with its line", arguments: [
        "\"bundleIds\": [\"com.spotify.client\"],\n  \"path\": [\"/x/keep\"]",
        "\"paths\": [],\n  \"bundleIDs\": [\"com.spotify.client\"]",
        "\"paths\": [\"/x/keep\"],\n  \"comment\": \"old drive\""
    ])
    func unknownWord(entries: String) throws {
        let sandbox = try Sandbox("{\n  \(entries)\n}")
        let list = CleanerWhitelistService(storageURL: sandbox.file)
        #expect(try #require(list.problem).line == 3)
        #expect(list.protectsRemoval(of: "/x/other"))
    }

    @Test("LIST-20: a pattern, a path pasted with backslashes or a space at the end is a mistake, shown with its line", arguments: [
        #"/Volumes/Work/*"#,
        #"/Volumes/Work/keep "#,
        #"/Volumes/Work/keep\n"#,
        #"/Volumes/Work/keep\t/"#,
        #"/Volumes/Work/My\\ Stuff"#
    ])
    func pathThatFitsNothing(entry: String) throws {
        let sandbox = try Sandbox("{\n  \"paths\": [\n    \"/Volumes/Work/keep\",\n    \"\(entry)\"\n  ]\n}")
        let list = CleanerWhitelistService(storageURL: sandbox.file)
        #expect(try #require(list.problem).line == 4)
        #expect(list.protectsRemoval(of: "/Volumes/Work/other"))
    }

    @Test("LIST-21: a name that really holds such a character is not a mistake", arguments: ["a*b", #"c\d"#, "keep "])
    func oddName(name: String) throws {
        let sandbox = try Sandbox()
        try sandbox.make(name)
        let path = sandbox.folder.appendingPathComponent(name).path
        try sandbox.write(String(decoding: try JSONSerialization.data(withJSONObject: ["paths": [path]]), as: UTF8.self))
        let list = CleanerWhitelistService(storageURL: sandbox.file)
        #expect(list.problem == nil)
        #expect(list.protectsRemoval(of: path))
        #expect(!list.protectsRemoval(of: sandbox.folder.appendingPathComponent("other").path))
    }

    @Test("LIST-22: a folder with something of the app up to two levels down stays, and a link is not followed")
    func folderHoldingAppFilesDeeper() throws {
        let sandbox = try Sandbox(#"{"bundleIds": ["com.acme.app"]}"#)
        let list = CleanerWhitelistService(storageURL: sandbox.file)
        for folder in ["Two/Sub/com.acme.app", "Three/Sub/Deeper/AB12.com.Acme.App", "Other/Sub/com.acme.editor", "Linked/Sub"] {
            try sandbox.make(folder)
        }
        try sandbox.link("Linked/Sub/shortcut", to: sandbox.folder.appendingPathComponent("Two").path)
        try sandbox.link("Linked/direct", to: sandbox.folder.appendingPathComponent("Two/Sub").path)
        for (folder, isKept) in [("Two", true), ("Three/Sub", true), ("Other", false), ("Linked", false)] {
            let path = sandbox.folder.appendingPathComponent(folder).path
            #expect(list.protectsRemoval(of: path) == isKept, "\(folder)")
            #expect(!list.isWhitelisted(path: path), "\(folder)")
        }
    }

    // MARK: Apps

    @Test("LIST-08: an app on the list keeps what is named after its identifier, in capitals or not, and nothing else", arguments: [
        ("Library/Caches/com.Acme.Player", true),
        ("Library/Caches/com.acme.player/Cache.db", true),
        ("Library/Caches/com.Acme.Player.helper", true),
        ("Library/Saved Application State/com.Acme.Player.savedState", true),
        ("Library/Preferences/com.Acme.Player.plist", true),
        ("Library/Group Containers/AB12CD34EF.com.Acme.Player", true),
        ("Library/Caches/com.Acme.PlayerTwo", false),
        ("Library/Caches/com.Acme", false),
        ("Library/Caches/Player", false)
    ])
    func appByIdentifier(path: String, isKept: Bool) throws {
        let sandbox = try Sandbox(#"{"bundleIds": ["com.Acme.Player"]}"#)
        let list = CleanerWhitelistService(storageURL: sandbox.file)
        #expect(list.isWhitelisted(path: "/Users/someone/\(path)") == isKept)
        #expect(list.protectsRemoval(of: "/Users/someone/\(path)") == isKept)
    }

    @Test("LIST-09: a folder with something of the app right inside it stays too")
    func folderHoldingAppFiles() throws {
        let sandbox = try Sandbox(#"{"bundleIds": ["com.acme.player"]}"#)
        let list = CleanerWhitelistService(storageURL: sandbox.file)
        let reports = sandbox.folder.appendingPathComponent("Library/Caches/com.crashlytics.data")
        let other = sandbox.folder.appendingPathComponent("Library/Caches/com.other.reports")
        for folder in [reports.appendingPathComponent("com.Acme.Player"), other.appendingPathComponent("com.acme.editor")] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        #expect(list.protectsRemoval(of: reports.path))
        #expect(!list.isWhitelisted(path: reports.path))
        #expect(!list.protectsRemoval(of: other.path))
    }

    /// Folders the System scan offers under an app's name, or next to those.
    @Test("LIST-10: an app's caches are its own also where they are not named after its identifier", arguments: [
        ("com.google.Chrome", "Library/Caches/Google/Chrome", "Library/Caches/Google/Chrome Beta"),
        ("com.google.android.studio", "Library/Caches/Google/AndroidStudio2026.2", "Library/Caches/Google/Chrome"),
        ("com.brave.Browser", "Library/Caches/BraveSoftware/Brave-Browser", "Library/Caches/BraveSoftware/Brave-Browser-Nightly"),
        ("com.microsoft.edgemac", "Library/Caches/Microsoft Edge", "Library/Caches/Microsoft"),
        ("company.thebrowser.Browser", "Library/Caches/Arc", "Library/Caches/Archive"),
        ("org.mozilla.firefox", "Library/Caches/Firefox/Profiles", "Library/Caches/Thunderbird"),
        ("com.apple.dt.Xcode", "Library/Developer/Xcode/DerivedData/App-abc", "Library/Caches/org.swift.swiftpm"),
        ("com.apple.dt.Xcode", "Library/Developer/CoreSimulator/Caches/dyld", "Library/Developer/Other"),
        ("com.apple.iphonesimulator", "Library/Developer/CoreSimulator/Caches/dyld", "Library/Developer/Xcode/DerivedData"),
        ("com.todesktop.230313mzl4w4u92", "Library/Application Support/Cursor/Cache", "Library/Application Support/Code/Cache"),
        ("com.anthropic.claudefordesktop", "Library/Logs/Claude", "Library/Logs/ClaudeMonitor"),
        ("com.google.android.studio", "Library/Logs/Google/AndroidStudio2026.2", "Library/Logs/Google/Other"),
        ("com.apple.dt.Xcode", "Library/Logs/CoreSimulator", "Library/Logs/CoreMedia"),
        ("com.jetbrains.rider", "Library/Logs/JetBrains/Rider2026.3", "Library/Logs/JetBrains/WebStorm2026.3"),
        ("com.jetbrains.rider", "Library/Caches/JetBrains/Rider2026.3/index", "Library/Caches/JetBrains/WebStorm2026.3/index"),
        ("com.jetbrains.WebStorm", "Library/Caches/JetBrains/WebStorm2026.3/index", "Library/Caches/JetBrains/Rider2026.3/index"),
        ("com.jetbrains.intellij", "Library/Caches/JetBrains/IntelliJIdea2026.3/index", "Library/Caches/JetBrains/IdeaIC2026.3/index"),
        ("com.jetbrains.intellij-EAP", "Library/Caches/JetBrains/IntelliJIdea2026.3/index", "Library/Caches/JetBrains/Rider2026.3/index"),
        ("com.jetbrains.intellij.ce", "Library/Caches/JetBrains/IdeaIC2026.3/index", "Library/Caches/JetBrains/IntelliJIdea2026.3/index"),
        ("com.jetbrains.pycharm", "Library/Caches/JetBrains/PyCharm2026.3/index", "Library/Caches/JetBrains/PyCharmCE2025.2/index"),
        ("com.jetbrains.pycharm.ce", "Library/Caches/JetBrains/PyCharmCE2025.2/index", "Library/Caches/JetBrains/PyCharm2026.3/index")
    ])
    func appByFolder(identifier: String, own: String, other: String) throws {
        let sandbox = try Sandbox(#"{"bundleIds": ["\#(identifier)"]}"#)
        let list = CleanerWhitelistService(storageURL: sandbox.file)
        #expect(list.isWhitelisted(path: "/Users/someone/\(own)"))
        #expect(!list.protectsRemoval(of: "/Users/someone/\(other)"))
        // The folder it is in would take it along.
        let folder = sandbox.folder.appendingPathComponent(own, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        #expect(list.protectsRemoval(of: folder.deletingLastPathComponent().path))
    }

    @Test("LIST-11: an entry that could protect nothing is a mistake in the list, shown with its line", arguments: [
        "\"bundleIds\": [\n    \"com.acme.player\",\n    \"Spotify\"\n  ]",     // a name where an identifier belongs
        "\"bundleIds\": [\n    \"com.acme.player\",\n    \"com.acme.*\"\n  ]",  // a pattern
        "\"paths\": [\n    \"/Volumes/Work/keep\",\n    \"Documents/keep\"\n  ]",  // from no particular folder
        "\"paths\": [\n    \"~/keep\",\n    \"\"\n  ]"
    ])
    func entryThatProtectsNothing(entries: String) throws {
        let sandbox = try Sandbox("{\n  \(entries)\n}")
        let list = CleanerWhitelistService(storageURL: sandbox.file)
        #expect(try #require(list.problem).line == 4)
        #expect(list.protectsRemoval(of: "/Volumes/Work/other"))
    }

    @Test("LIST-14: a path counts in capitals or not, as it does on the disk")
    func pathInOtherCase() throws {
        let sandbox = try Sandbox(#"{"paths": ["/Users/someone/documents/Keep"]}"#)
        let list = CleanerWhitelistService(storageURL: sandbox.file)
        #expect(list.isWhitelisted(path: "/Users/someone/Documents/keep/notes.txt"))
        #expect(list.protectsRemoval(of: "/Users/someone/Documents"))
        #expect(!list.protectsRemoval(of: "/Users/someone/Documents/keeper"))
        #expect(list.protectsApp(at: "/Users/someone/Documents/KEEP/Player.app", identifier: nil))
    }

    @Test("LIST-12: the System scan leaves out what the list protects and still offers the 15 largest of the rest")
    @MainActor func scanLeavesOutProtected() async throws {
        let home = try Sandbox()
        func store(_ path: String, bytes: Int) throws {
            let folder = home.folder.appendingPathComponent(path, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(count: bytes).write(to: folder.appendingPathComponent("blob"))
        }
        let others = (1...15).map { "com.other.app\($0)" }
        for other in others { try store("Library/Caches/\(other)", bytes: 1_100_000) }
        try store("Library/Caches/com.Acme.Player", bytes: 2_000_000)
        try store("Library/Caches/Vendor/keep", bytes: 2_000_000)
        try store("Library/Caches/Google/Chrome", bytes: 2_000_000)
        try store("Library/Logs/com.acme.player", bytes: 4_000)
        try store("Library/Logs/Other", bytes: 4_000)
        try home.write(#"{"bundleIds": ["com.Acme.Player", "com.google.Chrome"], "paths": ["\#(home.folder.path)/Library/Caches/Vendor/keep"]}"#)

        let cleaner = SystemCleanerService(homeDirectory: home.folder.path, whitelist: CleanerWhitelistService(storageURL: home.file))
        await cleaner.scan()
        let offered = cleaner.categories.flatMap(\.items).map { ($0.path as NSString).lastPathComponent }
        #expect(Set(offered) == Set(others + ["Other"]))
        #expect(offered.count == 16)
    }

    @Test("LIST-13: what the user protects after the scan leaves the results, and ticks stay as they are")
    @MainActor func protectedAfterScan() async throws {
        let home = try Sandbox()
        let caches = home.folder.appendingPathComponent("Library/Caches", isDirectory: true)
        for name in ["com.acme.kept", "com.acme.junk", "com.acme.unticked"] {
            let folder = caches.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(count: 2_000_000).write(to: folder.appendingPathComponent("blob"))
        }
        let cleaner = SystemCleanerService(homeDirectory: home.folder.path, whitelist: CleanerWhitelistService(storageURL: home.file))
        func offered(ticked: Bool) -> Set<String> {
            Set(cleaner.categories.flatMap(\.items).filter { $0.isSelected == ticked }.map(\.name))
        }
        await cleaner.scan()
        let category = try #require(cleaner.categories.first)
        cleaner.toggleItem(categoryId: category.id, itemId: try #require(category.items.first { $0.name == "com.acme.unticked" }).id)
        cleaner.leaveOutProtectedItems()
        #expect(offered(ticked: true) == ["com.acme.kept", "com.acme.junk"] && offered(ticked: false) == ["com.acme.unticked"])
        let status = cleaner.statusMessage

        try home.write(#"{"bundleIds": ["com.acme.kept"]}"#)
        cleaner.leaveOutProtectedItems()
        #expect(offered(ticked: true) == ["com.acme.junk"] && offered(ticked: false) == ["com.acme.unticked"])
        #expect(!cleaner.selectionSummary.contains("com.acme.kept"))
        #expect(cleaner.statusMessage != status)

        try home.write("{")
        cleaner.leaveOutProtectedItems()
        #expect(cleaner.totalItemCount == 2, "a damaged list protects everything, which is not a reason to show nothing")

        try home.write(#"{"paths": ["\#(caches.path)/com.acme.junk"]}"#)
        cleaner.leaveOutProtectedItems()
        #expect(offered(ticked: false) == ["com.acme.unticked"])
        #expect(cleaner.categories.map(\.isSelected) == [false])
        try home.write(#"{"paths": ["\#(caches.path)"]}"#)
        cleaner.leaveOutProtectedItems()
        #expect(cleaner.categories.isEmpty)
    }

    // MARK: Symbolic links

    @Test("LIST-15: a listed path counts whether it is spelled through a symbolic link or by its real path",
          arguments: [("Dropbox", "Storage"), ("Storage", "Dropbox")])
    func throughLinks(listed: String, asked: String) throws {
        let sandbox = try Sandbox()
        let base = try sandbox.realFolder()
        for folder in ["Storage/keep", "Storage/keeper", "Elsewhere/keep"] { try sandbox.make(folder) }
        try sandbox.link("Dropbox", to: "\(base)/Storage")
        try sandbox.link("Other", to: "\(base)/Elsewhere")
        try sandbox.write(#"{"paths": ["\#(base)/\#(listed)/keep"]}"#)
        let list = CleanerWhitelistService(storageURL: sandbox.file)
        let folder = "\(base)/\(asked)"

        for path in ["\(folder)/keep", "\(folder)/KEEP", "\(folder)/keep/not-there/notes.txt"] {
            #expect(list.isWhitelisted(path: path), "\(path)")
            #expect(list.protectsRemoval(of: path), "\(path)")
        }
        // The same folder by the data volume's own path, which is no symbolic link.
        #expect(list.isWhitelisted(path: "/System/Volumes/Data\(folder)/keep"))
        // The folder above the listed one takes it along, but is not itself on the list.
        #expect(list.protectsRemoval(of: folder))
        #expect(!list.isWhitelisted(path: folder))
        #expect(list.protectsApp(at: "\(folder)/keep/Player.app", identifier: nil))
        #expect(list.protectsApp(at: folder, identifier: nil))

        for path in ["\(folder)/keeper", "\(base)/Elsewhere/keep", "\(base)/Other/keep", "\(base)/Other"] {
            #expect(!list.isWhitelisted(path: path), "\(path)")
            #expect(!list.protectsRemoval(of: path), "\(path)")
            #expect(!list.protectsApp(at: path, identifier: nil), "\(path)")
        }
    }

    @Test("LIST-16: an app bundle on the list is kept when a link leads to it, and the other way round")
    func appThroughLinks() throws {
        let sandbox = try Sandbox()
        let base = try sandbox.realFolder()
        for folder in ["Apps/Player.app", "Apps/Editor.app", "Shortcuts"] { try sandbox.make(folder) }
        try sandbox.link("Shortcuts/Player.app", to: "\(base)/Apps/Player.app")
        try sandbox.link("Shortcuts/Editor.app", to: "\(base)/Apps/Editor.app")
        for (listed, asked) in [("Apps", "Shortcuts"), ("Shortcuts", "Apps")] {
            try sandbox.write(#"{"paths": ["\#(base)/\#(listed)/Player.app"]}"#)
            let list = CleanerWhitelistService(storageURL: sandbox.file)
            #expect(list.protectsApp(at: "\(base)/\(asked)/Player.app", identifier: nil), "\(listed)")
            #expect(list.protectsRemoval(of: "\(base)/\(asked)/Player.app"), "\(listed)")
            #expect(!list.protectsApp(at: "\(base)/\(asked)/Editor.app", identifier: nil), "\(listed)")
        }
    }

    @Test("LIST-23: a link inside a listed folder, and an entry spelled through one, count by their spelling as well")
    func linksInsideFolders() throws {
        let sandbox = try Sandbox()
        let base = try sandbox.realFolder()
        for folder in ["Storage/keep", "Elsewhere/keep", "Elsewhere/notes", "Caches/Foo", "Caches/Bar"] { try sandbox.make(folder) }
        try sandbox.link("Dropbox", to: "\(base)/Storage")
        try sandbox.link("Storage/keep/out", to: "\(base)/Elsewhere")
        try sandbox.link("Caches/Foo/in", to: "\(base)/Elsewhere")
        try sandbox.link("Shortcut", to: "\(base)/Caches")

        // Listed through one link, and asked for what lies behind another in the listed folder.
        try sandbox.write(#"{"paths": ["\#(base)/Dropbox/keep"]}"#)
        let list = CleanerWhitelistService(storageURL: sandbox.file)
        for name in ["notes", "not-there"] {
            #expect(list.protectsRemoval(of: "\(base)/Storage/keep/out/\(name)"), "\(name)")
            #expect(!list.protectsRemoval(of: "\(base)/Elsewhere/\(name)"), "\(name)")
        }

        // The entry leads out of a folder that is itself reached through a link.
        try sandbox.write(#"{"paths": ["\#(base)/Caches/Foo/in/keep"]}"#)
        #expect(list.protectsRemoval(of: "\(base)/Shortcut/Foo"))
        #expect(!list.protectsRemoval(of: "\(base)/Shortcut/Bar"))
    }

    @Test("LIST-17: a listed path that is not there keeps what it spells, and a changed link counts at once")
    func missingAndChangedLinks() throws {
        let sandbox = try Sandbox()
        let base = try sandbox.realFolder()
        for folder in ["First", "Second/keep"] { try sandbox.make(folder) }
        try sandbox.link("Projects", to: "\(base)/First")
        try sandbox.link("Drive", to: "/Volumes/zenith-not-mounted-\(UUID().uuidString)")
        try sandbox.write(#"{"paths": ["\#(base)/Projects/keep", "\#(base)/Drive/keep", "\#(base)/Missing/keep"]}"#)
        let list = CleanerWhitelistService(storageURL: sandbox.file)

        for path in ["Drive/keep", "Missing/keep", "Projects/keep", "First/keep"] {
            #expect(list.protectsRemoval(of: "\(base)/\(path)"), "\(path)")
        }
        #expect(!list.protectsRemoval(of: "\(base)/Second/keep"))
        #expect(!list.isWhitelisted(path: "\(base)/Drive/other"))

        try FileManager.default.removeItem(atPath: "\(base)/Projects")
        try sandbox.link("Projects", to: "\(base)/Second")
        #expect(list.protectsRemoval(of: "\(base)/Second/keep"))
        #expect(!list.protectsRemoval(of: "\(base)/First/keep"))
    }
}
