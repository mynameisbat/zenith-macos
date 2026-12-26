import Darwin
import Foundation
import SQLite3

private enum IndexError: Error {
    case unsafePath, invalidSchema, unavailable
}

/// Owned by a single SQLitePhotoIndex actor. No SQLite handle escapes.
private final class PhotoDatabase {
    private var handle: OpaquePointer?

    init(url: URL) throws {
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOFOLLOW
        guard sqlite3_open_v2(url.path, &handle, flags, nil) == SQLITE_OK else {
            sqlite3_close(handle)
            handle = nil
            throw IndexError.unavailable
        }
        sqlite3_busy_timeout(handle, 250)
    }

    deinit { sqlite3_close(handle) }

    @discardableResult
    func run(_ sql: String, _ values: [String] = []) throws -> [String] {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        try check(sqlite3_prepare_v2(handle, sql, -1, &statement, nil))
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (offset, value) in values.enumerated() {
            try check(sqlite3_bind_text(statement, Int32(offset + 1), value, -1, transient))
        }
        let status = sqlite3_step(statement)
        if status == SQLITE_DONE { return [] }
        guard status == SQLITE_ROW else { try check(status); return [] }
        return try (0..<sqlite3_column_count(statement)).map { column in
            guard let text = sqlite3_column_text(statement, column) else { throw IndexError.invalidSchema }
            return String(cString: text)
        }
    }

    private func check(_ code: Int32) throws {
        switch code {
        case SQLITE_OK: return
        case SQLITE_CORRUPT, SQLITE_NOTADB, SQLITE_SCHEMA: throw IndexError.invalidSchema
        default: throw IndexError.unavailable
        }
    }
}

actor SQLitePhotoIndex: PhotoIndexStore {
    private let url: URL
    private var connection: PhotoDatabase?
    private var db: PhotoDatabase {
        get throws {
            guard let connection else { throw IndexError.unavailable }
            return connection
        }
    }

    init(directory: URL) throws {
        guard directory.isFileURL else { throw IndexError.unsafePath }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        var info = stat()
        guard lstat(directory.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR, info.st_uid == getuid(),
              directory.resolvingSymlinksInPath().path == directory.standardizedFileURL.path,
              info.st_mode & 0o022 == 0 else { throw IndexError.unsafePath }
        url = directory.appendingPathComponent("index.sqlite")
        connection = try Self.open(url)
    }

    private static func ownedFiles(_ url: URL) throws -> [URL] {
        try ["", "-journal", "-wal", "-shm"].compactMap { suffix in
            let file = URL(fileURLWithPath: url.path + suffix)
            var info = stat()
            if lstat(file.path, &info) != 0 {
                if errno == ENOENT { return nil }
                throw IndexError.unavailable
            }
            guard info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1, info.st_uid == getuid() else {
                throw IndexError.unsafePath
            }
            return file
        }
    }

    private static func open(_ url: URL) throws -> PhotoDatabase {
        let files = try ownedFiles(url)
        let fresh = !files.contains { $0.path == url.path }
        if fresh {
            let fd = Darwin.open(url.path, O_CREAT | O_EXCL | O_RDWR | O_NOFOLLOW, 0o600)
            guard fd >= 0 else { throw IndexError.unavailable }
            close(fd)
        }
        do {
            let db = try PhotoDatabase(url: url)
            try db.run("PRAGMA trusted_schema=OFF")
            try db.run("PRAGMA secure_delete=ON")
            if fresh {
                try db.run("BEGIN IMMEDIATE")
                try db.run("""
                    CREATE TABLE records(
                        source TEXT NOT NULL, asset TEXT NOT NULL, version TEXT NOT NULL,
                        size INTEGER NOT NULL, digest TEXT NOT NULL, seen TEXT NOT NULL,
                        PRIMARY KEY(source, asset)
                    ) WITHOUT ROWID
                    """)
                try db.run("PRAGMA user_version=2")
                try db.run("COMMIT")
            } else {
                guard let version = try db.run("PRAGMA user_version").first, ["1", "2"].contains(version),
                      try db.run("PRAGMA quick_check(1)") == ["ok"],
                      try db.run("SELECT group_concat(name, ',') FROM pragma_table_info('records')") ==
                        ["source,asset,version,size,digest,seen"] else { throw IndexError.invalidSchema }
            }
            try db.run("""
                CREATE TABLE IF NOT EXISTS visual(
                    source TEXT NOT NULL, asset TEXT NOT NULL, version TEXT NOT NULL,
                    digest TEXT NOT NULL, features TEXT NOT NULL, seen TEXT, PRIMARY KEY(source,asset)
                ) WITHOUT ROWID
                """)
            try db.run("""
                CREATE TABLE IF NOT EXISTS focus(
                    source TEXT NOT NULL, asset TEXT NOT NULL, version TEXT NOT NULL,
                    verdict TEXT NOT NULL, seen TEXT, PRIMARY KEY(source,asset)
                ) WITHOUT ROWID
                """)
            if try db.run("PRAGMA user_version") == ["1"] {
                // Legacy source hashes cannot distinguish a retired PhotoKit session
                // from a folder. Reset only derived tables once, preserving reviews.
                try db.run("BEGIN IMMEDIATE")
                try db.run("DELETE FROM records")
                try db.run("DELETE FROM visual")
                try db.run("DELETE FROM focus")
                try db.run("PRAGMA user_version=2")
                try db.run("COMMIT")
            }
            return db
        } catch IndexError.invalidSchema {
            let tag = ".quarantine-" + UUID().uuidString
            for file in try ownedFiles(url) {
                try FileManager.default.moveItem(at: file, to: URL(fileURLWithPath: file.path + tag))
            }
            throw IndexError.invalidSchema
        }
    }

    private func version(_ asset: PhotoAsset, _ algorithm: Int) -> String {
        let flags = asset.protections.map { String(describing: $0) }.sorted()
        return photoKey([String(algorithm), asset.revision ?? ""] + flags).base64EncodedString()
    }

    func lookup(_ asset: PhotoAsset, algorithm: Int) throws -> PhotoAnalysis? {
        guard asset.media == .photo, asset.canWitness else { return nil }
        for source in asset.sources {
            let fields = try db.run("SELECT size,digest FROM records WHERE source=? AND asset=? AND version=?",
                                    [source.storageKey.base64EncodedString(),
                                     photoKey(asset.id.fields).base64EncodedString(), version(asset, algorithm)])
            if fields.count == 2, let count = Int64(fields[0]), count == asset.byteCount,
               let digest = Data(base64Encoded: fields[1]), digest.count == 32 {
                return .verified(digest: digest, byteCount: count)
            }
        }
        return nil
    }

    func save(_ analysis: PhotoAnalysis, for asset: PhotoAsset, algorithm: Int) throws {
        try commit([PhotoIndexEntry(asset: asset, analysis: analysis)], algorithm: algorithm, completed: [])
    }

    func commit(_ entries: [PhotoIndexEntry], algorithm: Int, completed: Set<PhotoSourceID>) throws {
        let token = UUID().uuidString
        let db = try db
        try db.run("BEGIN IMMEDIATE")
        do {
            let hasFocus = try !db.run("SELECT 1 FROM focus LIMIT 1").isEmpty
            let hasFeatures = try !db.run("SELECT 1 FROM visual LIMIT 1").isEmpty
            for entry in entries {
                try Task.checkCancellation()
                let asset = entry.asset
                guard asset.media == .photo, asset.canWitness, let size = asset.byteCount else { continue }
                for source in asset.sources {
                    let key = [source.storageKey.base64EncodedString(), photoKey(asset.id.fields).base64EncodedString(),
                               version(asset, algorithm), String(size)]
                    // Singletons can have a visual signature even if the exact pass never hashed them.
                    if hasFeatures {
                        try db.run("UPDATE visual SET seen=? WHERE source=? AND asset=? AND version=?",
                                   [token, key[0], key[1], version(asset, SimilarityDetector.version)])
                    }
                    if hasFocus {
                        try db.run("UPDATE focus SET seen=? WHERE source=? AND asset=? AND version=?",
                                   [token, key[0], key[1], version(asset, PhotoFocus.version)])
                    }
                    switch entry.analysis {
                    case let .verified(digest, count) where digest.count == 32 && count == size:
                        try db.run("INSERT OR REPLACE INTO records(source,asset,version,size,digest,seen) VALUES(?,?,?,?,?,?)",
                                   key + [digest.base64EncodedString(), token])
                    case .pending:
                        try db.run("UPDATE records SET seen=? WHERE source=? AND asset=? AND version=? AND size=?", [token] + key)
                    default: continue
                    }
                }
            }
            for source in completed {
                let key = source.storageKey.base64EncodedString()
                try db.run("DELETE FROM records WHERE source=? AND seen<>?", [key, token])
                if hasFocus {
                    try db.run("DELETE FROM focus WHERE source=? AND (seen IS NULL OR seen<>?)", [key, token])
                }
                if hasFeatures {
                    try db.run("DELETE FROM visual WHERE source=? AND (seen IS NULL OR seen<>?)", [key, token])
                }
            }
            try Task.checkCancellation()
            try db.run("COMMIT")
        } catch {
            _ = try? db.run("ROLLBACK")
            throw error
        }
    }

    func invalidate(_ source: PhotoSourceID) throws {
        do {
            let key = source.storageKey.base64EncodedString()
            try db.run("DELETE FROM focus WHERE source=?", [key])
            try db.run("DELETE FROM visual WHERE source=?", [key])
            try db.run("DELETE FROM records WHERE source=?", [key])
        }
        catch {
            connection = nil
            throw error
        }
    }

    func storageBytes() throws -> Int64 {
        try Self.ownedFiles(url).reduce(0) { sum, file in
            let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            return photoTotal(sum, Int64(size))
        }
    }

    func clear() throws {
        connection = nil
        for file in try Self.ownedFiles(url) { try FileManager.default.removeItem(at: file) }
        connection = try Self.open(url)
        guard try db.run("SELECT COUNT(*) FROM records") == ["0"] else { throw IndexError.unavailable }
    }
}

protocol PhotoVisualIndex: Sendable {
    func features(_ item: PhotoAsset, source: PhotoSourceID, digest: Data) async throws -> PhotoFeatures?
    func saveFeatures(_ sample: VisualSample, source: PhotoSourceID) async throws
}

protocol PhotoReviewStore: Sendable {
    func ignore(_ signature: Data) async throws
    func isIgnored(_ signature: Data) async throws -> Bool
    func restoreIgnored() async throws
}

extension SQLitePhotoIndex: PhotoVisualIndex, PhotoReviewStore {
    private func visualKey(_ item: PhotoAsset, source: PhotoSourceID, digest: Data) -> [String] {
        [source.storageKey.base64EncodedString(), photoKey(item.id.fields).base64EncodedString(),
         version(item, SimilarityDetector.version), digest.base64EncodedString()]
    }

    func features(_ item: PhotoAsset, source: PhotoSourceID, digest: Data) throws -> PhotoFeatures? {
        guard item.canWitness, item.sources.contains(source), digest.count == 32 else { return nil }
        let rows = try db.run("SELECT features FROM visual WHERE source=? AND asset=? AND version=? AND digest=?",
                              visualKey(item, source: source, digest: digest))
        guard let encoded = rows.first, let data = Data(base64Encoded: encoded),
              let value = try? JSONDecoder().decode(PhotoFeatures.self, from: data),
              value.revision == 2, value.vector.count == 768 else { return nil }
        return value
    }

    func saveFeatures(_ sample: VisualSample, source: PhotoSourceID) throws {
        guard sample.item.canWitness, sample.item.sources.contains(source), sample.digest.count == 32,
              sample.features.revision == 2, sample.features.vector.count == 768 else { return }
        try Task.checkCancellation()
        let key = visualKey(sample.item, source: source, digest: sample.digest)
        let payload = try JSONEncoder().encode(sample.features).base64EncodedString()
        try db.run("INSERT OR REPLACE INTO visual(source,asset,version,digest,features) VALUES(?,?,?,?,?)", key + [payload])
    }

    // The interactive model uses a separate Application Support database for these preferences.
    private func prepareReviews() throws {
        try db.run("CREATE TABLE IF NOT EXISTS ignored(signature TEXT PRIMARY KEY) WITHOUT ROWID")
    }

    func ignore(_ signature: Data) throws {
        guard signature.count == 32 else { throw PhotoReadError.invalidData }
        try prepareReviews()
        try db.run("INSERT OR IGNORE INTO ignored(signature) VALUES(?)", [signature.base64EncodedString()])
    }

    func isIgnored(_ signature: Data) throws -> Bool {
        try prepareReviews()
        return try !db.run("SELECT 1 FROM ignored WHERE signature=?", [signature.base64EncodedString()]).isEmpty
    }

    func restoreIgnored() throws {
        try prepareReviews()
        try db.run("DELETE FROM ignored")
    }
}

extension SQLitePhotoIndex: PhotoFocusIndex {
    private func focusKey(_ item: PhotoAsset, _ source: PhotoSourceID) -> [String] {
        [source.storageKey.base64EncodedString(), photoKey(item.id.fields).base64EncodedString(),
         version(item, PhotoFocus.version)]
    }

    func focus(_ item: PhotoAsset, source: PhotoSourceID) throws -> PhotoFocus? {
        guard item.canWitness, item.sources.contains(source) else { return nil }
        let row = try db.run("SELECT verdict FROM focus WHERE source=? AND asset=? AND version=?", focusKey(item, source))
        return row.first.flatMap(PhotoFocus.init(rawValue:))
    }

    func saveFocus(_ value: PhotoFocus, item: PhotoAsset, source: PhotoSourceID) throws {
        guard item.canWitness, item.sources.contains(source) else { return }
        try Task.checkCancellation()
        try db.run("INSERT OR REPLACE INTO focus(source,asset,version,verdict) VALUES(?,?,?,?)",
                   focusKey(item, source) + [value.rawValue])
    }
}

package struct PhotoHistoryEntry: Codable, Sendable {
    package let date: Date
    package let files: Bool
    package let total: Int
    package let processed: Int
    package let skipped: Int
    package let cancelled: Int
    package let failed: Int
    package let unknown: Int
    package let bytes: Int64

    init(_ result: PhotoCleanupResult, date: Date = Date()) {
        self.date = date
        files = result.scope == .files
        total = result.outcomes.count
        processed = result.count(.processed)
        skipped = result.count(.skipped)
        cancelled = result.count(.cancelled)
        failed = result.count(.failed)
        unknown = result.count(.unknown)
        bytes = result.processedBytes
    }
}

protocol PhotoHistoryStore: Sendable {
    func recordHistory(_ entry: PhotoHistoryEntry) async throws
    func history() async throws -> [PhotoHistoryEntry]
    func clearHistory() async throws
}

extension SQLitePhotoIndex: PhotoHistoryStore {
    private func prepareHistory() throws {
        try db.run("CREATE TABLE IF NOT EXISTS cleanup_history (summary TEXT NOT NULL)")
    }

    func recordHistory(_ entry: PhotoHistoryEntry) throws {
        try prepareHistory()
        let summary = String(decoding: try JSONEncoder().encode(entry), as: UTF8.self)
        try db.run("BEGIN IMMEDIATE")
        do {
            try db.run("INSERT INTO cleanup_history(summary) VALUES (?)", [summary])
            try db.run("DELETE FROM cleanup_history WHERE rowid NOT IN (SELECT rowid FROM cleanup_history ORDER BY rowid DESC LIMIT 30)")
            try db.run("COMMIT")
        } catch {
            _ = try? db.run("ROLLBACK")
            throw error
        }
    }

    func history() throws -> [PhotoHistoryEntry] {
        try prepareHistory()
        let row = try db.run("SELECT json_group_array(json(summary)) FROM (SELECT summary FROM cleanup_history ORDER BY rowid DESC LIMIT 30)")
        guard let json = row.first else { throw IndexError.invalidSchema }
        return try JSONDecoder().decode([PhotoHistoryEntry].self, from: Data(json.utf8))
    }

    func clearHistory() throws {
        try prepareHistory()
        try db.run("DELETE FROM cleanup_history")
    }
}
