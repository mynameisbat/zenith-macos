import Testing
import Foundation
@testable import ZenithCore

/// What the deletion gate says about a table of paths. The table was written against the check before it moved into
/// `DeletionGate`, so a row that changes its verdict is a change of what Zenith may delete.
@Suite("DeletionGateTests")
struct DeletionGateTests {

    /// A home that does not exist and is not inside the temporary folder (which is itself a place deletions may happen),
    /// so these rows are judged by their spelling alone.
    static let fakeHome = "/Users/zenith-gate-nobody"

    /// `~` at the start stands for the home. `true` means the gate lets the path be deleted.
    static let table: [(path: String, allowed: Bool)] = [
        // Home, system roots, other users
        ("", false), ("/", false), ("~", false), ("~/", false), ("/Users", false), ("/System", false),
        ("/System/Library/Caches/com.acme.app", false), ("/Library", false), ("/Library/Caches/com.acme.app", false),
        ("/Applications", false), ("/Applications/Acme.app", false), ("/bin", false), ("/usr", false),
        ("/usr/local/bin/acme", false), ("/private", false), ("/var", false), ("/etc", false),
        ("/Users/someone-else", false), ("/Users/someone-else/Library/Caches/com.acme.app", false),
        ("~/Library", false), ("~/Documents", false), ("~/Desktop", false), ("~/Documents/thesis.docx", false),
        ("~/Pictures/photo.png", false), ("relative/path", false),
        // Containers: entries may go, the folder itself and its parent may not
        ("~/Library/Caches", false), ("~/Library/Caches/", false), ("~/Library/Caches/com.acme.app", true),
        ("~/Library/Caches/com.acme.app/", true), ("~/Library/Caches//com.acme.app", true),
        ("~/Library//Caches/com.acme.app/blob", true), ("~/Library/CachesExtra/com.acme.app", false),
        ("~/library/caches/com.acme.app", false), ("~/Library/Caches/../Preferences/com.acme.app.plist", false),
        ("~/Library/Caches/com.acme.app/..", false), ("~/Library/Caches/../..", false),
        ("~/Library/Developer/Xcode", false), ("~/Library/Developer/Xcode/DerivedData", false),
        ("~/Library/Developer/Xcode/DerivedData/App-abc", true),
        ("~/Library/Developer/Xcode/DerivedDataOld/App-abc", false),
        ("~/Library/Developer/Xcode/iOS DeviceSupport", false),
        ("~/Library/Developer/Xcode/iOS DeviceSupport/17.0", true),
        ("~/Library/Developer/Xcode/Archives/App.xcarchive", false),
        ("~/Library/Logs", false), ("~/Library/Logs/acme.log", true), ("~/Library/Logs2/acme.log", false),
        ("~/Library/Saved Application State", false), ("~/Library/Saved Application State/com.acme.app.savedState", true),
        ("~/Library/Containers/com.apple.mail/Data/Library/Mail Downloads", false),
        ("~/Library/Containers/com.apple.mail/Data/Library/Mail Downloads/a.pdf", true),
        ("~/Library/Containers/com.apple.mail/Data/Library/Mail/V10/message.emlx", false),
        ("~/.Trash", false), ("~/.Trash/old.txt", true), ("~/.Trashed/old.txt", false),
        // Item roots: the folder itself and what is in it, nothing beside it
        ("~/Library/Developer/CoreSimulator/Caches", true), ("~/Library/Developer/CoreSimulator/Caches/dyld", true),
        ("~/Library/Developer/CoreSimulator", false), ("~/Library/Developer/CoreSimulator/Devices/x", false),
        ("~/Library/pnpm/store", true), ("~/Library/pnpm", false), ("~/Library/pnpm/store-old/x", false),
        ("~/Library/iTunes/iPhone Software Updates", true), ("~/Library/iTunes/iPad Software Updates/fw.ipsw", true),
        ("~/Library/iTunes/Album Artwork", false), ("~/Library/Application Support/Cursor/Cache", true),
        ("~/Library/Application Support/Cursor/User", false), ("~/.npm/_cacache", true), ("~/.npm", false),
        ("~/.npm/_cacache2/x", false), ("~/.pnpm-store/v3", true), ("~/.bun/install/cache/react", true),
        ("~/.cache/uv", true), ("~/.cache/uv/wheels/", true), ("~/.cache", false), ("~/.cargo/registry/cache", true),
        ("~/.cargo/git/db/repo", true), ("~/.cargo/bin/tool", false), ("~/.gradle/caches", true),
        ("~/.gradle/wrapper/dists", false), ("~/.android/cache", true), ("~/.android/avd/pixel.avd", false),
        ("~/go/pkg/mod/cache/download", true), ("~/go/pkg/mod", false), ("~/.cargo/registry/cache/../../bin", false),
        // Docker's disk, data-bearing and Apple caches
        ("~/Library/Containers/com.docker.docker/Data/vms", false),
        ("~/Library/Caches/x/Containers/com.docker.docker/disk", false),
        ("~/Library/Caches/com.spotify.client", false), ("~/Library/Caches/com.spotify.client/data", false),
        ("~/Library/Caches/iCloudDrive", false), ("~/Library/Caches/com.apple.bird", false),
        ("~/Library/Caches/COM.APPLE.bird", false), ("~/Library/Caches/com.apple.dt.Xcode/x", true),
        ("~/Library/Caches/com.apple.dt.instruments", true),
        ("~/Library/Caches/Quick Look", true), ("~/Library/Caches/com.apple.QuickLook.thumbnailcache", false),
        // JetBrains: only what an IDE rebuilds
        ("~/Library/Caches/JetBrains", false), ("~/Library/Caches/JetBrains/Rider", false),
        ("~/Library/Caches/JetBrains/Rider/index", true), ("~/Library/Caches/JetBrains/Rider/caches/sub", true),
        ("~/Library/Caches/JetBrains/Rider/tmp", true), ("~/Library/Caches/JetBrains/Rider/vcs-log", true),
        ("~/Library/Caches/jetbrains/Rider/LocalHistory", false), ("~/Library/Caches/JetBrains/Rider/Index", false),
        // Downloads: only partial downloads
        ("~/Downloads", false), ("~/Downloads/a.crdownload", true), ("~/Downloads/a.zip.DOWNLOAD", true),
        ("~/Downloads/a.part", true), ("~/Downloads/a.pdf", false), ("~/Downloads/folder", false),
        ("~/DownloadsOld/a.part", false),
        // Models, games, protected bundles
        ("~/Library/Caches/com.apple.e5rt.e5bundlecache/m", false),
        ("~/Library/Caches/acme/com.apple.e5rt.e5bundlecache", false),
        ("~/.Trash/Steam/steamapps/common", false), ("~/.Trash/Epic Games/Game", false),
        ("~/Library/Caches/com.apple.Safari", false), ("~/Library/Logs/com.apple.security.log", false),
        ("~/.Trash/com.apple.mail", false), ("~/Library/Caches/com.google.Chrome/Default/Cache", true)
    ]

    private func expand(_ path: String, home: String) -> String {
        path.hasPrefix("~") ? home + path.dropFirst() : path
    }

    private func allows(_ path: String, home: String, whitelist: CleanerWhitelistService) -> Bool {
        DeletionGate().isPathSafeForDeletion(path, home: home, whitelist: whitelist)
    }

    private func makeFolder() throws -> URL {
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("gate-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url.resolvingSymlinksInPath()
    }

    private func emptyWhitelist(in folder: URL) -> CleanerWhitelistService {
        CleanerWhitelistService(storageURL: folder.appendingPathComponent("whitelist.json"))
    }

    private func write(_ url: URL, age: TimeInterval = 0) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-age)], ofItemAtPath: url.path)
    }

    @Test("GATE-01: the table of paths")
    func table() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let whitelist = emptyWhitelist(in: folder)
        #expect(Self.table.count >= 60)
        for row in Self.table {
            #expect(allows(expand(row.path, home: Self.fakeHome), home: Self.fakeHome, whitelist: whitelist) == row.allowed,
                    "\(row.path)")
        }
    }

    @Test("GATE-02: the home may be given unnormalised, and the temporary folder is a place to delete from")
    func homeSpellingAndTemporaryFolder() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let whitelist = emptyWhitelist(in: folder)
        for home in [Self.fakeHome + "/", "/Users/./zenith-gate-nobody", "/Users/x/../zenith-gate-nobody"] {
            #expect(allows("\(home)/Library/Caches/com.acme.app", home: home, whitelist: whitelist), "\(home)")
            #expect(!allows("\(home)/Documents", home: home, whitelist: whitelist), "\(home)")
        }
        let temporary = NSTemporaryDirectory()
        #expect(allows(temporary + "zenith-gate-scratch", home: Self.fakeHome, whitelist: whitelist))
        #expect(!allows(temporary, home: Self.fakeHome, whitelist: whitelist))
        #expect(!allows(temporary + "..", home: Self.fakeHome, whitelist: whitelist))
    }

    @Test("GATE-03: links below a root are not followed")
    func symbolicLinks() throws {
        let home = try makeFolder()
        let outside = try makeFolder()
        defer {
            try? FileManager.default.removeItem(at: home)
            try? FileManager.default.removeItem(at: outside)
        }
        let whitelist = emptyWhitelist(in: outside)
        let manager = FileManager.default
        try write(outside.appendingPathComponent("real/thesis.docx"))
        try write(home.appendingPathComponent(".cache/uv/plain/blob"))
        try manager.createSymbolicLink(at: home.appendingPathComponent(".cache/uv/sneaky"),
                                       withDestinationURL: outside.appendingPathComponent("real"))
        // A root that is itself a link, as when a cache lives on another drive.
        try manager.createDirectory(at: home.appendingPathComponent(".gradle"), withIntermediateDirectories: true)
        try manager.createSymbolicLink(at: home.appendingPathComponent(".gradle/caches"),
                                       withDestinationURL: outside.appendingPathComponent("real"))

        for (relative, allowed) in [(".cache/uv/plain/blob", true), (".cache/uv/sneaky", true),
                                    (".cache/uv/sneaky/thesis.docx", false), (".gradle/caches", true),
                                    (".gradle/caches/thesis.docx", true)] {
            #expect(allows("\(home.path)/\(relative)", home: home.path, whitelist: whitelist) == allowed, "\(relative)")
        }
    }

    @Test("GATE-04: a download written to within the last day stays")
    func recentDownloads() throws {
        let home = try makeFolder()
        defer { try? FileManager.default.removeItem(at: home) }
        let whitelist = emptyWhitelist(in: home)
        let day: TimeInterval = 24 * 60 * 60
        try write(home.appendingPathComponent("Downloads/new.part"))
        try write(home.appendingPathComponent("Downloads/old.part"), age: 2 * day)
        // Safari's download is a folder: the file in it is newer than the folder.
        try write(home.appendingPathComponent("Downloads/safari.download/data"))
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-2 * day)],
                                              ofItemAtPath: home.appendingPathComponent("Downloads/safari.download").path)
        for (name, allowed) in [("new.part", false), ("old.part", true), ("safari.download", false),
                                ("missing.part", true)] {
            #expect(allows("\(home.path)/Downloads/\(name)", home: home.path, whitelist: whitelist) == allowed, "\(name)")
        }
    }

    @Test("GATE-05: the user's list, and a list that cannot be read")
    func userList() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("whitelist.json")
        let home = Self.fakeHome
        let list: [String: [String]] = ["paths": ["\(home)/Library/Caches/com.acme.app/keep"],
                                        "bundleIds": ["com.acme.tool"]]
        try JSONSerialization.data(withJSONObject: list).write(to: file)
        let listed = CleanerWhitelistService(storageURL: file)
        for (relative, allowed) in [("Library/Caches/com.acme.app", false), ("Library/Caches/com.acme.app/keep", false),
                                    ("Library/Caches/com.acme.app/keep/x", false), ("Library/Caches/com.acme.app/other", true),
                                    ("Library/Caches/com.acme.tool", false), ("Library/Caches/com.acme.other", true)] {
            #expect(allows("\(home)/\(relative)", home: home, whitelist: listed) == allowed, "\(relative)")
        }
        try Data("{ not json".utf8).write(to: file)
        let broken = CleanerWhitelistService(storageURL: file)
        #expect(!allows("\(home)/Library/Caches/com.acme.other", home: home, whitelist: broken))
    }

    @Test("GATE-06: what the gate reads from the machine can be stood in for")
    func fileSystemSeam() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let whitelist = emptyWhitelist(in: folder)
        let home = Self.fakeHome
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let gate = DeletionGate(fileSystem: DeletionGate.FileSystem(
            // `Caches/linked` leads out of the home; everything else is where it says.
            resolvingSymlinks: { $0.path.hasSuffix("/Caches/linked") ? URL(fileURLWithPath: "/Volumes/other") : $0 },
            attributes: { path in
                let age: TimeInterval = path.hasSuffix("fresh.part") ? 60 : 3 * 24 * 60 * 60
                return [.modificationDate: now.addingTimeInterval(-age), .type: FileAttributeType.typeRegular]
            },
            directoryContents: { _ in [] },
            temporaryDirectory: { "/Volumes/scratch" },
            now: { now }
        ))
        for (path, allowed) in [("\(home)/Library/Caches/plain/blob", true), ("\(home)/Library/Caches/linked/blob", false),
                                ("\(home)/Downloads/fresh.part", false), ("\(home)/Downloads/stale.part", true),
                                ("/Volumes/scratch/x", true), ("/Volumes/scratch", false)] {
            #expect(gate.isPathSafeForDeletion(path, home: home, whitelist: whitelist) == allowed, "\(path)")
        }
    }
}
