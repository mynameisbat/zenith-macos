import Testing
import Foundation
@testable import ZenithCore

@Suite("Cleaner, Purge and Sanitizer Data Safety Suite")
struct CleanerDataSafetyTests {

    // MARK: - Helpers

    private func makeTempDirectory(_ label: String) throws -> URL {
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("Zenith_\(label)_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func write(_ url: URL, bytes: Int = 4_096, contents: Data? = nil) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try (contents ?? Data(repeating: 0x41, count: bytes)).write(to: url)
    }

    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    // MARK: - System cleaner

    @Test("SAFE-01: Docker's VM disk (every image, container and volume) is never offered for cleaning")
    @MainActor
    func testDockerDataIsNeverOffered() async throws {
        let home = try makeTempDirectory("CleanHome")
        defer { try? FileManager.default.removeItem(at: home) }
        try write(home.appendingPathComponent("Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw"))
        try write(home.appendingPathComponent("Library/Caches/Homebrew/downloads/package.tar.gz"))

        let service = SystemCleanerService(homeDirectory: home.path)
        await service.scan()
        let offered = service.categories.flatMap { $0.items.map(\.path) }

        #expect(offered.contains { $0.hasSuffix("Library/Caches/Homebrew") })          // real caches still are
        #expect(!offered.contains { $0.contains("com.docker.docker") })

        // And even if something offered it, the deletion guard refuses.
        let dockerPath = home.appendingPathComponent("Library/Containers/com.docker.docker/Data/vms").path
        #expect(SystemCleanerService.isPathSafeForDeletion(dockerPath, home: home.path) == false)
        #expect(SystemCleanerService.isPathSafeForDeletion(dockerPath + "/0/data/Docker.raw", home: home.path) == false)
    }

    @Test("SAFE-02: The Trash is the user's data, so it is listed but not selected")
    @MainActor
    func testTrashIsOptIn() async throws {
        let home = try makeTempDirectory("CleanHome")
        defer { try? FileManager.default.removeItem(at: home) }
        try write(home.appendingPathComponent(".Trash/old-report.pdf"))
        try write(home.appendingPathComponent("Library/Caches/Homebrew/downloads/package.tar.gz"))

        let service = SystemCleanerService(homeDirectory: home.path)
        await service.scan()

        let trash = try #require(service.categories.first { $0.id == "user_trash" })
        #expect(!trash.isSelected)
        #expect(trash.items.allSatisfy { !$0.isSelected })
        #expect(trash.totalSize > 0)
        #expect(service.selectedJunkSize == service.totalJunkSize - trash.totalSize)
        #expect(!service.selectionSummary.contains("Trash"))
    }

    @Test("SAFE-03: Cleaning removes selected caches and leaves the Trash and Docker data alone")
    @MainActor
    func testCleanLeavesUnselectedAndProtectedData() async throws {
        let home = try makeTempDirectory("CleanHome")
        defer { try? FileManager.default.removeItem(at: home) }
        let brew = home.appendingPathComponent("Library/Caches/Homebrew")
        let trashed = home.appendingPathComponent(".Trash/old-report.pdf")
        let dockerDisk = home.appendingPathComponent("Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw")
        try write(brew.appendingPathComponent("downloads/package.tar.gz"))
        try write(trashed)
        try write(dockerDisk)

        let service = SystemCleanerService(homeDirectory: home.path)
        await service.scan()
        let freed = await service.cleanSelected()

        #expect(freed > 0)
        #expect(!exists(brew))
        #expect(exists(trashed))
        #expect(exists(dockerDisk))
    }

    @Test("SAFE-04: A symlinked folder between the root and the item cannot redirect a deletion; a symlinked root is fine")
    func testIntermediateSymlinksAreRefused() throws {
        let home = try makeTempDirectory("CleanHome")
        let outside = try makeTempDirectory("Outside")
        defer {
            try? FileManager.default.removeItem(at: home)
            try? FileManager.default.removeItem(at: outside)
        }
        let fm = FileManager.default

        // ~/.cache/uv/sneaky -> a folder that is not a cache
        try fm.createDirectory(at: home.appendingPathComponent(".cache/uv"), withIntermediateDirectories: true)
        try write(outside.appendingPathComponent("precious/thesis.docx"))
        try fm.createSymbolicLink(at: home.appendingPathComponent(".cache/uv/sneaky"), withDestinationURL: outside.appendingPathComponent("precious"))
        #expect(SystemCleanerService.isPathSafeForDeletion(home.path + "/.cache/uv/sneaky/thesis.docx", home: home.path) == false)

        // An ordinary subfolder of the same root is fine.
        try write(home.appendingPathComponent(".cache/uv/real/blob"))
        #expect(SystemCleanerService.isPathSafeForDeletion(home.path + "/.cache/uv/real/blob", home: home.path) == true)

        // The root itself being a symlink (a cache moved to another drive) is a legitimate setup.
        try write(outside.appendingPathComponent("npm/_cacache/index"))
        try fm.createSymbolicLink(at: home.appendingPathComponent(".npm"), withDestinationURL: outside.appendingPathComponent("npm"))
        #expect(SystemCleanerService.isPathSafeForDeletion(home.path + "/.npm/_cacache", home: home.path) == true)
    }

    @Test("SAFE-05: Offline-media, sync and Apple-managed caches are neither offered nor deletable; ordinary ones are")
    @MainActor
    func testDataBearingCachesAreLeftAlone() async throws {
        let home = try makeTempDirectory("CleanHome")
        defer { try? FileManager.default.removeItem(at: home) }
        let caches = home.appendingPathComponent("Library/Caches")
        let leftAlone = ["com.spotify.client", "com.getdropbox.dropbox", "com.google.drivefs", "com.apple.bird"]
        for name in leftAlone + ["com.apple.dt.Xcode", "com.acme.helper"] {
            try write(caches.appendingPathComponent("\(name)/blob"), bytes: 2_000_000)
        }

        let service = SystemCleanerService(homeDirectory: home.path)
        await service.scan()
        let applicationCaches = try #require(service.categories.first { $0.id == "user_caches" })
        #expect(Set(applicationCaches.items.map(\.name)) == ["com.acme.helper", "com.apple.dt.Xcode"])

        for name in leftAlone {
            #expect(SystemCleanerService.isPathSafeForDeletion(caches.path + "/" + name, home: home.path) == false)
            #expect(SystemCleanerService.isPathSafeForDeletion(caches.path + "/" + name + "/blob", home: home.path) == false)
        }
        #expect(SystemCleanerService.isPathSafeForDeletion(caches.path + "/com.acme.helper", home: home.path) == true)
    }

    @Test("SAFE-06: A partial download is only offered once nothing has written to it for a day")
    @MainActor
    func testOnlyAbandonedDownloadsAreOffered() async throws {
        let home = try makeTempDirectory("CleanHome")
        defer { try? FileManager.default.removeItem(at: home) }
        let downloads = home.appendingPathComponent("Downloads")
        try write(downloads.appendingPathComponent("in-progress.crdownload"))
        try write(downloads.appendingPathComponent("abandoned.crdownload"))
        try write(downloads.appendingPathComponent("report.pdf"))
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(-3 * 24 * 60 * 60)],
            ofItemAtPath: downloads.appendingPathComponent("abandoned.crdownload").path
        )

        let service = SystemCleanerService(homeDirectory: home.path)
        await service.scan()
        let partial = try #require(service.categories.first { $0.id == "incomplete_downloads" })
        #expect(partial.items.map(\.name) == ["abandoned.crdownload"])

        _ = await service.cleanSelected()
        #expect(exists(downloads.appendingPathComponent("in-progress.crdownload")))
        #expect(exists(downloads.appendingPathComponent("report.pdf")))
        #expect(!exists(downloads.appendingPathComponent("abandoned.crdownload")))
    }

    @Test("SAFE-08: A download that is running again is not deleted, though the scan found it abandoned")
    @MainActor
    func testResumedDownloadsStay() async throws {
        let home = try makeTempDirectory("CleanHome")
        defer { try? FileManager.default.removeItem(at: home) }
        let downloads = home.appendingPathComponent("Downloads")
        let file = downloads.appendingPathComponent("movie.crdownload")
        // Safari's download is a folder, and writing inside it does not touch the folder's own date.
        let folder = downloads.appendingPathComponent("archive.zip.download")
        let inside = folder.appendingPathComponent("archive.zip")
        try write(file)
        try write(inside)
        func setDate(_ date: Date, _ url: URL) throws {
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        }
        let old = Date().addingTimeInterval(-3 * 24 * 60 * 60)
        for url in [file, inside, folder] { try setDate(old, url) }

        let service = SystemCleanerService(homeDirectory: home.path)
        await service.scan()
        let partial = try #require(service.categories.first { $0.id == "incomplete_downloads" })
        #expect(Set(partial.items.map(\.name)) == ["movie.crdownload", "archive.zip.download"])

        // Both are resumed before the user clicks Clean.
        try setDate(Date(), file)
        try setDate(Date(), inside)
        #expect(!SystemCleanerService.isPathSafeForDeletion(file.path, home: home.path))
        #expect(!SystemCleanerService.isPathSafeForDeletion(folder.path, home: home.path))
        _ = await service.cleanSelected()
        #expect(exists(file))
        #expect(exists(inside))
        #expect(Set(service.lastFailedItemNames) == ["movie.crdownload", "archive.zip.download"])

        await service.scan()
        #expect(!service.categories.contains { $0.id == "incomplete_downloads" })
    }

    @Test("SAFE-07: The confirmation names what is about to go, not just category totals")
    @MainActor
    func testSelectionSummaryNamesItems() async throws {
        let home = try makeTempDirectory("CleanHome")
        defer { try? FileManager.default.removeItem(at: home) }
        for index in 1...6 {
            try write(home.appendingPathComponent("Library/Caches/com.acme.app\(index)/blob"), bytes: 2_000_000 + index * 1_000)
        }

        let service = SystemCleanerService(homeDirectory: home.path)
        await service.scan()
        let summary = service.selectionSummary
        #expect(summary.hasPrefix("• Application Caches — "))
        #expect(summary.contains("com.acme.app6, com.acme.app5, com.acme.app4, com.acme.app3"))   // largest first
        #expect(summary.contains("and 2 more"))
    }

    // MARK: - Project purge

    private func gitRunner(ignoring ignored: Set<String>) -> SystemCommandRunner {
        { executable, arguments in
            guard executable == "/usr/bin/git", arguments.contains("check-ignore"), let name = arguments.last else { return nil }
            return SystemCommandResult(status: ignored.contains(name) ? 0 : 1, output: "")
        }
    }

    private func makeWorkspace() throws -> (home: URL, projects: URL) {
        let home = try makeTempDirectory("PurgeHome")
        let projects = home.appendingPathComponent("Projects")
        let layout: [(String, String)] = [
            ("node-app", "package.json"), ("node-app", "node_modules/dep/index.js"), ("node-app", "bin/run.sh"), ("node-app", "dist/out.js"),
            ("dotnet-app", "App.csproj"), ("dotnet-app", "bin/App.dll"), ("dotnet-app", "obj/App.pdb"),
            ("go-app", "go.mod"), ("go-app", "bin/tool"),
            ("rust-app", "Cargo.toml"), ("rust-app", "target/debug/app"),
            ("py-app", "requirements.txt"), ("py-app", ".venv/lib/site.py"), ("py-app", "build/helper.py")
        ]
        for (project, file) in layout {
            try write(projects.appendingPathComponent(project).appendingPathComponent(file))
        }
        return (home, projects)
    }

    private func offered(_ service: ProjectPurgeService, in projects: URL) -> Set<String> {
        Set(service.scan(customSearchRoots: [projects.path], minAgeDays: 0).artifacts.map { "\($0.projectName)/\($0.artifactName)" })
    }

    @Test("PURGE-03: A folder is only offered when this kind of project rebuilds it; committed-looking names need git's word")
    func testArtifactsMustBelongToTheProjectType() throws {
        let (home, projects) = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: home) }

        // git ignores nothing: only folders that cannot hold committed work are offered.
        let unambiguous = offered(ProjectPurgeService(homeDirectory: home.path, runner: gitRunner(ignoring: [])), in: projects)
        #expect(unambiguous == ["node-app/node_modules", "rust-app/target", "py-app/.venv"])

        // git ignores bin/obj/build/dist: they are offered, but only where the project type actually builds into them.
        let ignoring = offered(ProjectPurgeService(homeDirectory: home.path, runner: gitRunner(ignoring: ["bin", "obj", "build", "dist"])), in: projects)
        #expect(ignoring == unambiguous.union(["node-app/dist", "dotnet-app/bin", "dotnet-app/obj"]), "offered: \(ignoring.sorted())")
        #expect(!ignoring.contains("node-app/bin"))     // a Node project's bin/ holds scripts
        #expect(!ignoring.contains("go-app/bin"))       // go.mod is not a marker for bin
        #expect(!ignoring.contains("py-app/build"))     // requirements.txt alone is not a marker for build
    }

    @Test("PURGE-04: A symlinked artifact folder is not offered")
    func testSymlinkedArtifactIsSkipped() throws {
        let home = try makeTempDirectory("PurgeHome")
        defer { try? FileManager.default.removeItem(at: home) }
        let app = home.appendingPathComponent("Projects/app")
        try write(app.appendingPathComponent("package.json"))
        try write(home.appendingPathComponent("Projects/shared-store/pkg/index.js"))
        try FileManager.default.createSymbolicLink(
            at: app.appendingPathComponent("node_modules"),
            withDestinationURL: home.appendingPathComponent("Projects/shared-store")
        )

        let service = ProjectPurgeService(homeDirectory: home.path, runner: gitRunner(ignoring: []))
        #expect(offered(service, in: home.appendingPathComponent("Projects")).isEmpty)
    }

    @Test("PURGE-05: One folder that cannot be removed does not stop the rest, and is reported with what was freed")
    func testPurgeContinuesPastFailures() throws {
        let home = try makeTempDirectory("PurgeHome")
        let locked = home.appendingPathComponent("Projects/locked")
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path)
            try? FileManager.default.removeItem(at: home)
        }
        for name in ["locked", "open"] {
            try write(home.appendingPathComponent("Projects/\(name)/package.json"))
            try write(home.appendingPathComponent("Projects/\(name)/node_modules/dep/index.js"))
        }
        let service = ProjectPurgeService(homeDirectory: home.path, runner: gitRunner(ignoring: []))
        let artifacts = service.scan(customSearchRoots: [home.appendingPathComponent("Projects").path], minAgeDays: 0).artifacts
        #expect(artifacts.count == 2)

        // A read-only project folder cannot have entries removed from it.
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: locked.path)

        do {
            _ = try service.purge(artifacts: artifacts, moveToTrash: false)
            Issue.record("purge should have reported the folder it could not remove")
        } catch let ProjectPurgeError.someItemsFailed(paths, freedBytes) {
            #expect(paths == [locked.appendingPathComponent("node_modules").path])
            #expect(freedBytes > 0)
        }
        #expect(!exists(home.appendingPathComponent("Projects/open/node_modules")))
        #expect(exists(locked.appendingPathComponent("node_modules")))
    }

    @Test("PURGE-06: A folder is checked again when it is about to go; a project that changed since the scan is left alone")
    func testPurgeRechecksTheProject() throws {
        let home = try makeTempDirectory("PurgeHome")
        defer { try? FileManager.default.removeItem(at: home) }
        let app = home.appendingPathComponent("Projects/app")
        try write(app.appendingPathComponent("package.json"))
        try write(app.appendingPathComponent("node_modules/dep/index.js"))

        let service = ProjectPurgeService(homeDirectory: home.path, runner: gitRunner(ignoring: []))
        let artifacts = service.scan(customSearchRoots: [home.appendingPathComponent("Projects").path], minAgeDays: 0).artifacts
        #expect(artifacts.count == 1)

        try FileManager.default.removeItem(at: app.appendingPathComponent("package.json"))   // no longer a Node project
        #expect(try service.purge(artifacts: artifacts, moveToTrash: false) == 0)
        #expect(exists(app.appendingPathComponent("node_modules")))
    }

    @Test("PURGE-07: With real git, an ignored dist/ is offered and a committed one is not")
    func testRealGitIgnoreDecidesAmbiguousFolders() throws {
        let home = try makeTempDirectory("PurgeHome")
        defer { try? FileManager.default.removeItem(at: home) }
        let app = home.appendingPathComponent("Projects/app")
        try write(app.appendingPathComponent("package.json"))
        try write(app.appendingPathComponent(".gitignore"), contents: Data("dist/\n".utf8))
        try write(app.appendingPathComponent("dist/bundle.js"))
        try write(app.appendingPathComponent("build/hand-written.js"))
        let gitInit = SystemCommand.processRunner("/usr/bin/git", ["-C", app.path, "init", "-q"])
        #expect(gitInit?.status == 0)

        let service = ProjectPurgeService(homeDirectory: home.path)
        #expect(offered(service, in: home.appendingPathComponent("Projects")) == ["app/dist"])
    }

    @Test("PURGE-08: A folder the user added on another drive is offered and goes; taken off the list, it stays and is reported")
    func testChosenFolderOutsideHome() throws {
        let home = try makeTempDirectory("PurgeHome")
        let drive = try makeTempDirectory("WorkDrive")
        defer {
            try? FileManager.default.removeItem(at: home)
            try? FileManager.default.removeItem(at: drive)
        }
        let app = drive.appendingPathComponent("Code/app")
        try write(app.appendingPathComponent("package.json"))
        try write(app.appendingPathComponent("node_modules/dep/index.js"))
        let modules = app.appendingPathComponent("node_modules")
        let roots = [drive.appendingPathComponent("Code").path]

        let service = ProjectPurgeService(homeDirectory: home.path, runner: gitRunner(ignoring: []))
        let artifacts = service.scan(customSearchRoots: roots, minAgeDays: 0).artifacts
        #expect(artifacts.map(\.artifactPath) == [modules.path])

        do {
            _ = try service.purge(artifacts: artifacts, moveToTrash: false)
            Issue.record("a folder that was refused should have been reported")
        } catch let ProjectPurgeError.someItemsFailed(paths, freedBytes) {
            #expect(paths == [modules.path])
            #expect(freedBytes == 0)
        }
        #expect(exists(modules))

        #expect(try service.purge(artifacts: artifacts, moveToTrash: false, searchRoots: roots) > 0)
        #expect(!exists(modules))
        #expect(exists(app.appendingPathComponent("package.json")))
    }

    @Test("PURGE-09: A chosen folder opens that folder only: no neighbour, no installed software, no Library, not the whole disk")
    func testLimitsOfAChosenFolder() {
        let service = ProjectPurgeService()
        func isSafe(_ path: String, _ roots: String..., home: String = "/Users/someone") -> Bool {
            service.isPathSafeForPurge(path, home: home, searchRoots: roots)
        }
        let modules = "/Volumes/Work/Code/app/node_modules"
        #expect(isSafe(modules, "/Volumes/Work/Code"))
        #expect(isSafe(modules, "/Volumes/Work/Code/"))
        #expect(isSafe(modules, "/Volumes/Work"))
        #expect(!isSafe(modules))
        #expect(!isSafe(modules, "/"))
        #expect(!isSafe(modules, "/Volumes/Work/Co"))
        #expect(!isSafe("/Volumes/Work/Code2/app/node_modules", "/Volumes/Work/Code"))
        #expect(!isSafe("/Volumes/Work/Code/../Other/node_modules", "/Volumes/Work/Code"))
        #expect(!isSafe("/Volumes/Work/Code/app/src", "/Volumes/Work/Code"))

        #expect(!isSafe("/opt/homebrew/Cellar/tool/1.0/libexec/node_modules", "/opt/homebrew/Cellar"))
        #expect(!isSafe("/usr/local/lib/tool/node_modules", "/usr/local"))
        #expect(!isSafe("/Applications/Tool.app/Contents/Resources/app/node_modules", "/Applications"))
        #expect(!isSafe("/Volumes/Work/Applications/Tool.app/Contents/Resources/app/node_modules", "/Volumes/Work"))

        // ~/Library holds what apps depend on, except where cloud drives keep the user's own files.
        let library = "/Users/someone/Library"
        #expect(!isSafe("\(library)/Application Support/Editor/extensions/x/node_modules", "\(library)/Application Support"))
        #expect(isSafe("\(library)/Mobile Documents/com~apple~CloudDocs/Code/app/node_modules", "\(library)/Mobile Documents/com~apple~CloudDocs/Code"))
        #expect(!isSafe("\(library)/Mobile Documents/com~apple~CloudDocs/Code/app/node_modules"))

        // A user called "build", and a drive called "build" that holds the home folder.
        #expect(!isSafe("/Users/build", "/Users", home: "/Users/build"))
        #expect(!isSafe("/Volumes/build", "/Volumes", home: "/Volumes/build/Users/someone"))
    }

    @Test("PURGE-10: A link below a searched folder is not entered, and nothing is purged through one; a linked search folder is")
    func testLinksBelowASearchedFolder() throws {
        let home = try makeTempDirectory("PurgeHome")
        let drive = try makeTempDirectory("Drive")
        defer {
            try? FileManager.default.removeItem(at: home)
            try? FileManager.default.removeItem(at: drive)
        }
        let fm = FileManager.default
        let projects = home.appendingPathComponent("Projects")
        let inLibrary = home.appendingPathComponent("Library/Tool")
        let unchosen = drive.appendingPathComponent("unchosen")
        for project in [projects.appendingPathComponent("app"), inLibrary, unchosen] {
            try write(project.appendingPathComponent("package.json"))
            try write(project.appendingPathComponent("node_modules/dep/index.js"))
        }
        for (name, target) in [("tool", inLibrary), ("elsewhere", unchosen), ("again", projects.appendingPathComponent("app"))] {
            try fm.createSymbolicLink(at: projects.appendingPathComponent(name), withDestinationURL: target)
        }

        let service = ProjectPurgeService(homeDirectory: home.path, runner: gitRunner(ignoring: []))
        #expect(offered(service, in: projects) == ["app/node_modules"])
        // The gate would hide what a link leads to; the count shows whether the scan went in.
        #expect(service.scan(customSearchRoots: [projects.path], minAgeDays: 0).totalProjectsFound == 1)
        for name in ["tool", "elsewhere", "again"] {
            let through = projects.path + "/\(name)/node_modules"
            #expect(!service.isPathSafeForPurge(through, home: home.path, searchRoots: [projects.path]))
            #expect(!service.isPathSafeForPurge(through, home: home.path))   // in the home folder, no folder named
        }
        // A folder the user added that is the link itself passes, though another searched folder holds it too.
        #expect(service.isPathSafeForPurge(
            projects.path + "/elsewhere/node_modules", home: home.path,
            searchRoots: [projects.path, projects.path + "/elsewhere"]
        ))

        // The whole search folder moved to another drive, with a link left in its place.
        let moved = drive.appendingPathComponent("Moved")
        try write(moved.appendingPathComponent("web/package.json"))
        try write(moved.appendingPathComponent("web/node_modules/dep/index.js"))
        let code = home.appendingPathComponent("Code")
        try fm.createSymbolicLink(at: code, withDestinationURL: moved)
        let roots = [code.path]
        let artifacts = service.scan(customSearchRoots: roots, minAgeDays: 0).artifacts
        #expect(artifacts.map(\.artifactPath) == [code.path + "/web/node_modules"])

        // The project is swapped for a link between the scan and the removal.
        try fm.removeItem(at: moved.appendingPathComponent("web"))
        try fm.createSymbolicLink(at: moved.appendingPathComponent("web"), withDestinationURL: unchosen)
        #expect(throws: ProjectPurgeError.self) {
            try service.purge(artifacts: artifacts, moveToTrash: false, searchRoots: roots)
        }
        #expect(exists(unchosen.appendingPathComponent("node_modules/dep/index.js")))
    }

    @Test("PURGE-11: A folder that two search folders reach is listed and counted once, and can still be purged")
    func testOverlappingSearchFolders() throws {
        let home = try makeTempDirectory("PurgeHome")
        defer { try? FileManager.default.removeItem(at: home) }
        let documents = home.appendingPathComponent("Documents")
        let app = documents.appendingPathComponent("Code/app")
        try write(app.appendingPathComponent("package.json"))
        try write(app.appendingPathComponent("node_modules/dep/index.js"))
        let link = home.appendingPathComponent("dev")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: documents)
        let service = ProjectPurgeService(homeDirectory: home.path, runner: gitRunner(ignoring: []))
        let size = service.scan(customSearchRoots: [documents.path], minAgeDays: 0).totalReclaimableBytes
        #expect(size > 0)

        // A folder added inside a searched one, and a search folder that is a link to another, in both orders.
        for roots in [[documents.path, documents.path + "/Code"], [documents.path, link.path], [link.path, documents.path]] {
            let summary = service.scan(customSearchRoots: roots, minAgeDays: 0)
            #expect(summary.searchRoots == roots)
            #expect(summary.artifacts.map(\.artifactPath) == [roots[0] + "/Code/app/node_modules"])
            #expect(summary.totalReclaimableBytes == size)
            #expect(summary.totalProjectsFound == 1)
        }

        let roots = [link.path, documents.path]
        let summary = service.scan(customSearchRoots: roots, minAgeDays: 0)
        #expect(try service.purge(artifacts: summary.artifacts, moveToTrash: false, searchRoots: roots) == size)
        #expect(!exists(app.appendingPathComponent("node_modules")))
    }

    // MARK: - External drive sanitizer

    private func appleDouble() -> Data {
        var data = Data([0x00, 0x05, 0x16, 0x07])
        data.append(Data(repeating: 0, count: 252))
        return data
    }

    @Test("EXT-01: Only the root of a mounted external volume can be sanitized")
    func testRefusesAnythingButAVolume() async throws {
        let home = try makeTempDirectory("ExtHome")
        let volume = try makeTempDirectory("Volume")
        defer {
            try? FileManager.default.removeItem(at: home)
            try? FileManager.default.removeItem(at: volume)
        }
        try write(home.appendingPathComponent("Documents/.DS_Store"))
        try write(volume.appendingPathComponent("Folder/.DS_Store"))

        let service = ExternalDriveSanitizerService(volumeProvider: { [volume] in [volume] })

        await #expect(throws: ExternalDriveError.self) { try await service.sanitize(volumeURL: home) }
        await #expect(throws: ExternalDriveError.self) { try await service.sanitize(volumeURL: volume.appendingPathComponent("Folder")) }
        #expect(exists(home.appendingPathComponent("Documents/.DS_Store")))
        #expect(exists(volume.appendingPathComponent("Folder/.DS_Store")))

        let result = try await service.sanitize(volumeURL: volume)
        #expect(result.removedCount == 1)
    }

    @Test("EXT-02: A ._ file is only removed if it really is AppleDouble metadata; Windows folder settings are kept")
    func testNameAloneDoesNotMakeAFilePhantom() async throws {
        let volume = try makeTempDirectory("Volume")
        defer { try? FileManager.default.removeItem(at: volume) }
        try write(volume.appendingPathComponent("Photos/._IMG_0001.jpg"), contents: appleDouble())       // junk
        try write(volume.appendingPathComponent("Photos/IMG_0001.jpg"))
        try write(volume.appendingPathComponent("Notes/._my-notes"), contents: Data("remember the milk".utf8))   // user's file
        try write(volume.appendingPathComponent("Shared/desktop.ini"), contents: Data("[.ShellClassInfo]".utf8))
        try write(volume.appendingPathComponent("Shared/Thumbs.db"))
        try write(volume.appendingPathComponent(".DS_Store"))

        let service = ExternalDriveSanitizerService(volumeProvider: { [volume] in [volume] })
        let result = try await service.sanitize(volumeURL: volume)

        #expect(result.removedCount == 3)       // ._IMG_0001.jpg, Thumbs.db, .DS_Store
        #expect(!exists(volume.appendingPathComponent("Photos/._IMG_0001.jpg")))
        #expect(!exists(volume.appendingPathComponent("Shared/Thumbs.db")))
        #expect(!exists(volume.appendingPathComponent(".DS_Store")))
        #expect(exists(volume.appendingPathComponent("Photos/IMG_0001.jpg")))
        #expect(exists(volume.appendingPathComponent("Notes/._my-notes")))
        #expect(exists(volume.appendingPathComponent("Shared/desktop.ini")))
    }

    @Test("EXT-03: macOS's volume-level folders are removed at the root only, and counted by their real size")
    func testVolumeRootFoldersOnlyAtTheRoot() async throws {
        let volume = try makeTempDirectory("Volume")
        defer { try? FileManager.default.removeItem(at: volume) }
        try write(volume.appendingPathComponent(".Spotlight-V100/Store-V2/index"), bytes: 20_000)
        try write(volume.appendingPathComponent("Backups/Old Mac/.fseventsd/000001"), bytes: 4_096)   // someone's copy of a disk

        let service = ExternalDriveSanitizerService(volumeProvider: { [volume] in [volume] })
        let scan = await service.scanVolume(url: volume)
        #expect(scan.fileCount == 1)
        #expect(scan.byteSize >= 20_000)

        let result = try await service.sanitize(volumeURL: volume)
        #expect(result.removedCount == 1)
        #expect(result.freedBytes >= 20_000)
        #expect(!exists(volume.appendingPathComponent(".Spotlight-V100")))
        #expect(exists(volume.appendingPathComponent("Backups/Old Mac/.fseventsd/000001")))
    }

    @Test("EXT-04: Only what was really removed is counted, and a link named like junk is never followed")
    func testFailuresAreNotCountedAndLinksAreSkipped() async throws {
        let volume = try makeTempDirectory("Volume")
        let outside = try makeTempDirectory("Outside")
        let readOnly = volume.appendingPathComponent("Locked")
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: readOnly.path)
            try? FileManager.default.removeItem(at: volume)
            try? FileManager.default.removeItem(at: outside)
        }
        try write(readOnly.appendingPathComponent(".DS_Store"))
        try write(volume.appendingPathComponent("Open/.DS_Store"))
        try write(outside.appendingPathComponent("important.txt"))
        try FileManager.default.createDirectory(at: volume.appendingPathComponent("Linked"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: volume.appendingPathComponent("Linked/.DS_Store"),
            withDestinationURL: outside.appendingPathComponent("important.txt")
        )
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: readOnly.path)

        let service = ExternalDriveSanitizerService(volumeProvider: { [volume] in [volume] })
        let result = try await service.sanitize(volumeURL: volume)

        #expect(result.removedCount == 1)                                   // only Open/.DS_Store
        #expect(exists(readOnly.appendingPathComponent(".DS_Store")))
        #expect(exists(outside.appendingPathComponent("important.txt")))
    }

    @Test("EXT-05: The count holds only what can go: nothing protected, and no volume folder macOS keeps closed")
    func testOnlyRemovableJunkIsCounted() async throws {
        let volume = try makeTempDirectory("Volume")
        let closed = volume.appendingPathComponent(".Spotlight-V100")
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: closed.path)
            try? FileManager.default.removeItem(at: volume)
        }
        try write(closed.appendingPathComponent("Store-V2/index"))
        try write(volume.appendingPathComponent("Epic Games/.DS_Store"))      // a game library is always protected
        try write(volume.appendingPathComponent("Photos/.DS_Store"), bytes: 6_148)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: closed.path)

        let service = ExternalDriveSanitizerService(volumeProvider: { [volume] in [volume] })
        let drive = await service.measured(ExternalVolumeItem(id: "drive", name: "Drive", url: volume))
        #expect(drive.id == "drive")
        #expect(drive.phantomFileCount == 1)
        #expect(drive.phantomBytes == 6_148)

        let result = try await service.sanitize(volumeURL: volume)
        #expect(result.removedCount == 1)
        #expect(exists(volume.appendingPathComponent("Epic Games/.DS_Store")))
        // What the count promised is gone, and nothing is left to offer.
        #expect(await service.scanVolume(url: volume).fileCount == 0)
    }

    @Test("EXT-07: The ._ companion of a protected file or folder is protected with it")
    func testCompanionsOfProtectedItemsStay() async throws {
        let volume = try makeTempDirectory("Volume")
        let home = try makeTempDirectory("ExtHome")
        defer {
            try? FileManager.default.removeItem(at: volume)
            try? FileManager.default.removeItem(at: home)
        }
        let kept = ["._font.suit", "._Album", "Archive/._notes.txt"]
        for companion in kept + ["._other.txt"] {
            try write(volume.appendingPathComponent(companion), contents: appleDouble())
        }
        for file in ["font.suit", "Album/photo.jpg", "Archive/notes.txt", "other.txt"] {
            try write(volume.appendingPathComponent(file))
        }
        let list = CleanerWhitelistService(storageURL: home.appendingPathComponent("whitelist.json"))
        for listed in ["font.suit", "Album", "Archive/notes.txt"] {
            list.addPath(volume.appendingPathComponent(listed).path)
        }

        let service = ExternalDriveSanitizerService(volumeProvider: { [volume] in [volume] }, whitelist: list)
        #expect(await service.scanVolume(url: volume).fileCount == 1)

        let result = try await service.sanitize(volumeURL: volume)
        #expect(result.removedCount == 1)
        #expect(!exists(volume.appendingPathComponent("._other.txt")))
        for companion in kept {
            #expect(exists(volume.appendingPathComponent(companion)), "\(companion) was deleted")
        }
    }

    @Test("EXT-06: A Time Machine disk is recognised, so its backups are neither walked nor offered")
    func testTimeMachineDiskIsRecognised() throws {
        let plain = try makeTempDirectory("Plain")
        let hfs = try makeTempDirectory("BackupHFS")
        let apfs = try makeTempDirectory("BackupAPFS")
        defer { for url in [plain, hfs, apfs] { try? FileManager.default.removeItem(at: url) } }
        try write(plain.appendingPathComponent("Backups/photo.jpg"))
        try write(hfs.appendingPathComponent("Backups.backupdb/Mac/Latest/file"))
        try write(apfs.appendingPathComponent("backup_manifest.plist"))
        #expect(!ExternalDriveSanitizerService.holdsTimeMachineBackups(plain))
        #expect(ExternalDriveSanitizerService.holdsTimeMachineBackups(hfs))
        #expect(ExternalDriveSanitizerService.holdsTimeMachineBackups(apfs))
    }
}

extension CleanerDataSafetyTests {
    @Test("A14-1: cache and download protections survive alternate spellings of the home directory")
    func equivalentHomePaths() throws {
        let home = try makeTempDirectory("AliasHome")
        defer { try? FileManager.default.removeItem(at: home) }
        let original = home.path
        let alternate = home.deletingLastPathComponent().path + "/./" + home.lastPathComponent
        let cases = [
            ("Library/Caches/com.spotify.client/data", false),
            ("Library/Caches/JetBrains/IDE/LocalHistory/history", false),
            ("Library/Caches/com.acme.helper/blob", true),
            ("Downloads/photo.png", false),
            ("Downloads/test.part", true)
        ]
        for (relative, allowed) in cases {
            let file = home.appendingPathComponent(relative)
            try write(file, bytes: 8)
            // Old enough that no download is still writing to it.
            try FileManager.default.setAttributes([.modificationDate: Date.distantPast], ofItemAtPath: file.path)
            for root in [original, alternate, home.standardizedFileURL.path] {
                for candidate in [file.path, file.standardizedFileURL.path] {
                    #expect(SystemCleanerService.isPathSafeForDeletion(candidate, home: root) == allowed,
                            "Unexpected eligibility for \(relative)")
                }
            }
        }
    }
}
