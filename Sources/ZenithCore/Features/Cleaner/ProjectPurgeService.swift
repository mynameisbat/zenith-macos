import Foundation
import ZenithFoundation

/// Known rebuildable project artifact directories.
public enum PurgeArtifactType: String, CaseIterable, Sendable, Equatable {
    case nodeModules = "node_modules"
    case target = "target"
    case build = "build"
    case dist = "dist"
    case dotBuild = ".build"
    case venv = "venv"
    case dotVenv = ".venv"
    case pycache = "__pycache__"
    case pytestCache = ".pytest_cache"
    case next = ".next"
    case nuxt = ".nuxt"
    case turbo = ".turbo"
    case derivedData = "DerivedData"
    case pods = "Pods"
    case dartTool = ".dart_tool"
    case bin = "bin"
    case obj = "obj"

    public var title: String {
        switch self {
        case .nodeModules: return "Node Modules (JS/TS)"
        case .target: return "Cargo / Rust Target"
        case .build, .dist: return "Build & Distribution"
        case .dotBuild: return "Swift Package Build"
        case .venv, .dotVenv: return "Python Virtualenv"
        case .pycache, .pytestCache: return "Python Bytecode & Test Cache"
        case .next, .nuxt, .turbo: return "Modern Web Framework Cache"
        case .derivedData, .pods: return "Xcode DerivedData & CocoaPods"
        case .dartTool: return "Flutter / Dart Tool Cache"
        case .bin, .obj: return ".NET / C# Build Artifacts"
        }
    }
}

extension PurgeArtifactType {
    /// Files in the project folder showing that the project's own tooling rebuilds this folder. Entries starting with
    /// `*.` match by suffix. A `bin` next to a `package.json` is somebody's scripts, not a build output.
    var projectMarkers: [String] {
        switch self {
        case .nodeModules, .next, .nuxt, .turbo:
            return ["package.json"]
        case .target:
            return ["Cargo.toml", "pom.xml"]
        case .build:
            return ["package.json", "build.gradle", "build.gradle.kts", "pyproject.toml", "setup.py", "pubspec.yaml"]
        case .dist:
            return ["package.json", "pyproject.toml", "setup.py"]
        case .dotBuild:
            return ["Package.swift"]
        case .venv, .dotVenv, .pycache, .pytestCache:
            return ["requirements.txt", "pyproject.toml", "setup.py", "Pipfile"]
        case .derivedData:
            return ["*.xcodeproj", "*.xcworkspace", "Package.swift"]
        case .pods:
            return ["Podfile"]
        case .dartTool:
            return ["pubspec.yaml"]
        case .bin, .obj:
            return ["*.csproj", "*.fsproj", "*.vbproj", "*.sln"]
        }
    }

    /// Names that projects also use for files they commit: scripts in `bin`, hand-written assets in `build`/`dist`, and
    /// `Pods`, which many iOS teams commit on purpose so a checkout builds without running `pod install`.
    /// These are only offered when git says the folder is ignored (so it holds no committed content).
    var isAmbiguous: Bool {
        switch self {
        case .build, .dist, .bin, .obj, .pods: return true
        default: return false
        }
    }
}

public enum ProjectPurgeError: ZenithError, Equatable {
    /// Some folders could not be removed; `freedBytes` is what the others released.
    case someItemsFailed(paths: [String], freedBytes: Int64)

    public var errorDescription: String? {
        switch self {
        case .someItemsFailed(let paths, _):
            return paths.count == 1
                ? String(localized: "1 folder could not be removed.")
                : String(localized: "\(paths.count) folders could not be removed.")
        }
    }

    package var category: ZenithLog.Category { .cleaner }

    package var code: String {
        "cleaner.projects.partly_failed"
    }

    package var privateDetail: String? {
        switch self {
        case .someItemsFailed(let paths, _): return paths.joined(separator: ", ")
        }
    }
}

/// A discovered project artifact directory eligible for purging.
public struct ProjectArtifactItem: Identifiable, Sendable, Equatable {
    public let id: String
    public let projectName: String
    public let projectPath: String
    public let artifactName: String
    public let artifactPath: String
    public let sizeBytes: Int64
    public let lastModified: Date
    public let daysSinceModified: Int

    public init(
        projectName: String,
        projectPath: String,
        artifactName: String,
        artifactPath: String,
        sizeBytes: Int64,
        lastModified: Date = Date(),
        daysSinceModified: Int = 0
    ) {
        self.id = artifactPath
        self.projectName = projectName
        self.projectPath = projectPath
        self.artifactName = artifactName
        self.artifactPath = artifactPath
        self.sizeBytes = sizeBytes
        self.lastModified = lastModified
        self.daysSinceModified = daysSinceModified
    }
}

/// Summary of all discovered project artifacts and total reclaimable space.
public struct ProjectPurgeSummary: Sendable, Equatable {
    public let searchRoots: [String]
    public let totalProjectsFound: Int
    public let artifacts: [ProjectArtifactItem]
    public let totalReclaimableBytes: Int64

    public init(
        searchRoots: [String],
        totalProjectsFound: Int,
        artifacts: [ProjectArtifactItem]
    ) {
        self.searchRoots = searchRoots
        self.totalProjectsFound = totalProjectsFound
        self.artifacts = artifacts
        self.totalReclaimableBytes = artifacts.reduce(0) { $0 + $1.sizeBytes }
    }
}

/// Service providing discovery and purging of heavy, regenerable development
/// project artifacts (node_modules, target, .build, .venv, etc.).
public final class ProjectPurgeService: Sendable {
    public static let shared = ProjectPurgeService()

    // SAFETY: only FileManager's methods are called and no delegate is set, so it may be used from any thread.
    private nonisolated(unsafe) let fileManager: FileManager

    // Project indicator markers
    private static let projectIndicators: Set<String> = [
        "package.json",
        "Cargo.toml",
        "Package.swift",
        "go.mod",
        "pom.xml",
        "requirements.txt",
        "pyproject.toml",
        "pubspec.yaml",
        "composer.json",
        "build.gradle",
        "build.gradle.kts",
        "setup.py",
        "Pipfile",
        "Podfile"
    ]

    /// Project files recognised by extension rather than by name.
    private static let projectIndicatorSuffixes = [".xcodeproj", ".xcworkspace", ".sln", ".csproj", ".fsproj", ".vbproj"]

    private let runner: SystemCommandRunner
    private let homeOverride: String?

    /// - Parameters:
    ///   - homeDirectory: The home directory folders must be inside to be purged; the current user's when `nil`.
    ///   - runner: Runs `git` to learn whether a folder is ignored; tests substitute a fake.
    public init(
        fileManager: FileManager = .default,
        homeDirectory: String? = nil,
        runner: @escaping SystemCommandRunner = SystemCommand.processRunner
    ) {
        self.fileManager = fileManager
        self.homeOverride = homeDirectory
        self.runner = runner
    }

    /// Whether `type` is a regenerable artifact of the project at `projectPath`, judged by the project's own files and,
    /// for names that are also used for committed content, by git.
    func isEligible(_ type: PurgeArtifactType, projectPath: String, projectContents: [String]) -> Bool {
        let hasMarker = type.projectMarkers.contains { marker in
            if marker.hasPrefix("*.") {
                let suffix = String(marker.dropFirst())
                return projectContents.contains { $0.hasSuffix(suffix) }
            }
            return projectContents.contains(marker)
        }
        guard hasMarker else { return false }
        guard type.isAmbiguous else { return true }
        // Exit status 0 means "ignored"; 1 "not ignored"; anything else (no git, not a repository) is not enough.
        return runner("/usr/bin/git", ["-C", projectPath, "check-ignore", "-q", "--", type.rawValue])?.status == 0
    }

    /// Returns standard development workspace search roots for the current user.
    public static func defaultSearchRoots(home: String = NSHomeDirectory()) -> [String] {
        return [
            "\(home)/Projects",
            "\(home)/dev",
            "\(home)/Code",
            "\(home)/RiderProjects",
            "\(home)/GitHub",
            "\(home)/workspace",
            "\(home)/Documents"
        ]
    }

    // MARK: - Scanning

    /// Scans search roots for projects and their heavy artifact directories.
    public func scan(
        customSearchRoots: [String]? = nil,
        minAgeDays: Int = 0,
        maxDepth: Int = 4
    ) -> ProjectPurgeSummary {
        let home = homeOverride ?? NSHomeDirectory()
        let rootsToScan = (customSearchRoots ?? Self.defaultSearchRoots(home: home)).filter {
            fileManager.fileExists(atPath: $0)
        }

        var discoveredArtifacts: [ProjectArtifactItem] = []
        var projectPathsSeen = Set<String>()

        for root in rootsToScan {
            scanDirectory(
                currentPath: root,
                depth: 0,
                maxDepth: maxDepth,
                minAgeDays: minAgeDays,
                projectPathsSeen: &projectPathsSeen,
                artifacts: &discoveredArtifacts
            )
        }

        // Offer only what `purge` will remove: a folder it refuses would be ticked, confirmed, and still be there.
        // Search folders can overlap (one inside another, or a link to it), so each real folder is listed once.
        var foldersListed = Set<String>()
        let offered = discoveredArtifacts.filter {
            isPathSafeForPurge($0.artifactPath, home: home, searchRoots: rootsToScan)
                && foldersListed.insert(Self.resolved($0.artifactPath)).inserted
        }

        return ProjectPurgeSummary(
            searchRoots: rootsToScan,
            totalProjectsFound: projectPathsSeen.count,
            artifacts: offered
        )
    }

    private static func resolved(_ path: String) -> String {
        URL(fileURLWithPath: path).resolvingSymlinksInPath().path
    }

    private static let ignoredSystemDirectories: Set<String> = [
        "Library",
        "Applications",
        ".git"
    ]

    private func scanDirectory(
        currentPath: String,
        depth: Int,
        maxDepth: Int,
        minAgeDays: Int,
        projectPathsSeen: inout Set<String>,
        artifacts: inout [ProjectArtifactItem]
    ) {
        guard depth <= maxDepth else { return }

        // Skip system directories and applications
        let baseName = (currentPath as NSString).lastPathComponent
        if Self.ignoredSystemDirectories.contains(baseName) {
            return
        }

        guard let contents = try? fileManager.contentsOfDirectory(atPath: currentPath) else {
            return
        }

        let contentsSet = Set(contents)
        let isProject = !contentsSet.isDisjoint(with: Self.projectIndicators) ||
            contents.contains(where: { name in Self.projectIndicatorSuffixes.contains { name.hasSuffix($0) } })

        if isProject {
            projectPathsSeen.insert(Self.resolved(currentPath))
            let projectName = baseName

            let projectActivity = lastActivity(inProjectAt: currentPath, contents: contents)

            // Check for known artifact folders inside this project
            for artifactType in PurgeArtifactType.allCases {
                let artifactFolder = artifactType.rawValue
                if contentsSet.contains(artifactFolder),
                   isEligible(artifactType, projectPath: currentPath, projectContents: contents) {
                    let fullArtifactPath = "\(currentPath)/\(artifactFolder)"
                    var isDir: ObjCBool = false
                    if fileManager.fileExists(atPath: fullArtifactPath, isDirectory: &isDir), isDir.boolValue {
                        // Check last modified date
                        var statBuf = stat()
                        // A symlinked folder is not offered: its size would be the target's, and removing it frees nothing.
                        if lstat(fullArtifactPath, &statBuf) == 0, (statBuf.st_mode & S_IFMT) != S_IFLNK {
                            // "Untouched" means the project as well: a project edited today whose node_modules was installed
                            // months ago is in use, and its build folder may be what a running dev server reads.
                            let artifactTime = Date(timeIntervalSince1970: TimeInterval(statBuf.st_mtimespec.tv_sec))
                            let modTime = max(artifactTime, projectActivity)
                            let daysOld = Calendar.current.dateComponents([.day], from: modTime, to: Date()).day ?? 0

                            if daysOld >= minAgeDays {
                                let size = calculateSize(of: fullArtifactPath)
                                if size > 0 {
                                    artifacts.append(ProjectArtifactItem(
                                        projectName: projectName,
                                        projectPath: currentPath,
                                        artifactName: artifactFolder,
                                        artifactPath: fullArtifactPath,
                                        sizeBytes: size,
                                        lastModified: modTime,
                                        daysSinceModified: daysOld
                                    ))
                                }
                            }
                        }
                    }
                }
            }
        }

        // Recurse into subdirectories (skip known artifact directories to prevent deep traversal)
        let artifactNamesSet = Set(PurgeArtifactType.allCases.map { $0.rawValue })
        for item in contents where !item.hasPrefix(".") {
            if artifactNamesSet.contains(item) { continue }
            let subPath = "\(currentPath)/\(item)"
            // Links are not entered: they lead to a folder nobody chose, or to one that is listed under its own path.
            var info = stat()
            if lstat(subPath, &info) == 0, (info.st_mode & S_IFMT) == S_IFDIR {
                scanDirectory(
                    currentPath: subPath,
                    depth: depth + 1,
                    maxDepth: maxDepth,
                    minAgeDays: minAgeDays,
                    projectPathsSeen: &projectPathsSeen,
                    artifacts: &artifacts
                )
            }
        }
    }

    /// The newest modification date among the project's own files: its folder, its entries and theirs (two levels
    /// are enough to see an edit in `src/`, and an editor's save replaces the file and so touches its folder), plus
    /// Git's index and HEAD log, which a commit or checkout changes. Build folders are not entered and `.git` is
    /// read only for those files, so a big repository costs a few thousand `lstat` calls at most.
    func lastActivity(inProjectAt path: String, contents: [String], entryLimit: Int = 2_000) -> Date {
        var newest = Date.distantPast
        var examined = 0
        let artifactNames = Set(PurgeArtifactType.allCases.map(\.rawValue))

        func note(_ fullPath: String) -> Bool {
            var info = stat()
            guard lstat(fullPath, &info) == 0 else { return false }
            let date = Date(timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec))
            if date > newest { newest = date }
            return (info.st_mode & S_IFMT) == S_IFDIR
        }

        _ = note(path)
        for name in contents where name != ".git" && !artifactNames.contains(name) {
            guard examined < entryLimit else { break }
            examined += 1
            let child = "\(path)/\(name)"
            guard note(child), let grandchildren = try? fileManager.contentsOfDirectory(atPath: child) else { continue }
            for grandchild in grandchildren where !artifactNames.contains(grandchild) {
                guard examined < entryLimit else { break }
                examined += 1
                _ = note("\(child)/\(grandchild)")
            }
        }
        for gitFile in [".git/index", ".git/HEAD", ".git/logs/HEAD"] { _ = note("\(path)/\(gitFile)") }
        return newest
    }

    // MARK: - Purging Execution

    /// Purges the selected project artifact folders and records metrics in history tracker.
    ///
    /// Each folder is checked again right before it goes: the project may have changed since the scan. A folder that
    /// cannot be removed, or that the safety check refuses, does not stop the others; they are reported together once
    /// the rest are done.
    /// - Parameter searchRoots: The folders that were searched. One the user added may be outside the home directory.
    @discardableResult
    public func purge(
        artifacts: [ProjectArtifactItem],
        moveToTrash: Bool = true,
        searchRoots: [String] = []
    ) throws -> Int64 {
        var totalFreed: Int64 = 0
        var removedCount = 0
        var failedPaths: [String] = []

        for item in artifacts {
            guard isPathSafeForPurge(item.artifactPath, home: homeOverride ?? NSHomeDirectory(), searchRoots: searchRoots) else {
                failedPaths.append(item.artifactPath)
                continue
            }
            // No longer something the project rebuilds: left alone, and the next scan does not list it.
            guard isStillPurgeable(item) else { continue }
            let url = URL(fileURLWithPath: item.artifactPath)
            do {
                if moveToTrash {
                    try fileManager.trashItem(at: url, resultingItemURL: nil)
                } else {
                    try fileManager.removeItem(at: url)
                }
                totalFreed += item.sizeBytes
                removedCount += 1
            } catch {
                failedPaths.append(item.artifactPath)
            }
        }

        if totalFreed > 0 {
            SystemCleaningHistoryTracker.shared.record(
                operationName: "Project Build Artifacts",
                bytesFreed: totalFreed,
                itemCount: removedCount
            )
        }

        if !failedPaths.isEmpty {
            throw ProjectPurgeError.someItemsFailed(paths: failedPaths, freedBytes: totalFreed)
        }
        return totalFreed
    }

    private func isStillPurgeable(_ item: ProjectArtifactItem) -> Bool {
        guard let type = PurgeArtifactType(rawValue: (item.artifactPath as NSString).lastPathComponent) else { return false }
        let parent = (item.artifactPath as NSString).deletingLastPathComponent
        guard let contents = try? fileManager.contentsOfDirectory(atPath: parent) else { return false }
        return isEligible(type, projectPath: parent, projectContents: contents)
    }

    // MARK: - Safety Invariants

    /// Installed software and macOS itself. A build folder in there belongs to a program, not to a project.
    private static let softwareRoots = ["/System", "/usr", "/bin", "/sbin", "/opt/homebrew", "/opt/local"]

    /// Where `~/Library` holds the user's own files: iCloud Drive, and the folders of other cloud drives.
    private static let cloudFolders = ["Mobile Documents", "CloudStorage"]

    /// Validates that a path is safe for purging: a known artifact folder, not whitelisted, and either inside the
    /// user's home or inside a folder the user chose to search (`searchRoots`), on another drive for example.
    /// `~/Library` is off limits except for a chosen folder on a cloud drive.
    public func isPathSafeForPurge(_ path: String, home: String = NSHomeDirectory(), searchRoots: [String] = []) -> Bool {
        let canonical = (path as NSString).standardizingPath
        let homeCanonical = (home as NSString).standardizingPath

        // Last component must strictly be a known artifact directory name (so never Desktop, Documents, Downloads…)
        let lastComp = (canonical as NSString).lastPathComponent
        guard PurgeArtifactType.allCases.contains(where: { $0.rawValue == lastComp }) else {
            return false
        }

        // Never the home itself or a folder it is in, whatever they are called
        if canonical == homeCanonical || Self.isInside(homeCanonical, folder: canonical) {
            return false
        }

        // Custom user and statutory whitelist
        if CleanerWhitelistService.shared.protectsRemoval(of: canonical) {
            return false
        }

        // A link below the searched folder (the home folder when none is named) would take the removal somewhere else.
        let chosenFolders = searchRoots.map { ($0 as NSString).standardizingPath }
            .filter { $0 != "/" && Self.isInside(canonical, folder: $0) }
        let anchors = chosenFolders.isEmpty ? [homeCanonical] : chosenFolders
        guard anchors.contains(where: { DeletionGate().staysInsideRootPhysically(candidate: canonical, root: $0) }) else {
            return false
        }

        let library = homeCanonical + "/Library"
        if Self.isInside(canonical, folder: homeCanonical), !Self.isInside(canonical, folder: library) {
            return true
        }

        // Anywhere else only because the user picked the folder. The whole disk is not such a choice.
        guard !chosenFolders.isEmpty else { return false }

        if Self.isInside(canonical, folder: library) {
            return Self.cloudFolders.contains { Self.isInside(canonical, folder: "\(library)/\($0)") }
        }
        return !Self.softwareRoots.contains { Self.isInside(canonical, folder: $0) }
            && Self.ignoredSystemDirectories.isDisjoint(with: (canonical as NSString).pathComponents)
    }

    /// Whether `path` is somewhere below `folder` (not `folder` itself). Both are standardized paths.
    private static func isInside(_ path: String, folder: String) -> Bool {
        path.hasPrefix(folder + "/")
    }

    private func calculateSize(of path: String) -> Int64 {
        var isDir: ObjCBool = false
        guard fileManager.fileExists(atPath: path, isDirectory: &isDir) else { return 0 }
        if !isDir.boolValue {
            let attrs = try? fileManager.attributesOfItem(atPath: path)
            return (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        }
        guard let enumerator = fileManager.enumerator(
            at: URL(fileURLWithPath: path),
            includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .fileSizeKey],
            options: []   // hidden folders count: pnpm keeps node_modules' packages in node_modules/.pnpm
        ) else { return 0 }

        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            guard let vals = try? fileURL.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileSizeKey]) else { continue }
            total += Int64(vals.totalFileAllocatedSize ?? vals.fileSize ?? 0)
        }
        return total
    }
}
