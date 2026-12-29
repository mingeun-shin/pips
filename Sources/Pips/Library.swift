import Foundation
import SQLite3

struct Track {
    var id: Int64 = 0
    var path: String
    var title: String
    var artist: String
    var album: String
    var disc: Int
    var number: Int
    var duration: Double
    var size: Int64
    var mtime: Double
    var available = true
}

struct Folder: Equatable {
    var path: String
    var count: Int
    var name: String { (path as NSString).lastPathComponent }
}

struct DatabaseError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

extension String {
    /// Puts spaces around each Japanese, Chinese and Korean character, so that search treats it as a word of its own. nil if there are none.
    var spacedForSearch: String? {
        func standsAlone(_ c: Unicode.Scalar) -> Bool {
            switch c.value {
            case 0x1100...0x11FF, 0x3005...0x3007, 0x3040...0x30FF, 0x3130...0x318F, 0x31F0...0x31FF, 0x3400...0x4DBF, 0x4E00...0x9FFF,
                 0xAC00...0xD7A3, 0xF900...0xFAFF, 0xFF66...0xFF9F, 0x20000...0x3FFFF: true
            default: false
            }
        }
        guard unicodeScalars.contains(where: standsAlone) else { return nil }
        var spaced = String.UnicodeScalarView()
        // File names can hold a character in parts, such as "か" and a separate voicing mark.
        for c in precomposedStringWithCanonicalMapping.unicodeScalars {
            if standsAlone(c) { spaced.append(contentsOf: [" ", c, " "]) } else { spaced.append(c) }
        }
        return String(spaced)
    }
}

final class Database {
    private var handle: OpaquePointer?
    private var statements: [String: OpaquePointer] = [:]

    init(path: String) throws {
        guard sqlite3_open_v2(path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else {
            throw error()
        }
        sqlite3_busy_timeout(handle, 5000)
        // Used by the triggers that fill the search index, so every connection needs it.
        sqlite3_create_function_v2(handle, "spaced", 1, SQLITE_UTF8 | SQLITE_DETERMINISTIC | SQLITE_INNOCUOUS, nil, { context, _, values in
            guard let value = values?[0], let bytes = sqlite3_value_text(value) else { return sqlite3_result_null(context) }
            let text = String(cString: bytes), spaced = text.spacedForSearch
            if spaced == nil { return sqlite3_result_value(context, value) }
            sqlite3_result_text(context, spaced, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        }, nil, nil, nil)
        try run("PRAGMA journal_mode=WAL")
        try run("PRAGMA cache_size=-1024")
    }

    deinit {
        statements.values.forEach { sqlite3_finalize($0) }
        sqlite3_close(handle)
    }

    private func error() -> DatabaseError { DatabaseError(message: String(cString: sqlite3_errmsg(handle))) }

    func run(_ sql: String, _ args: [Any] = [], row: ((Row) -> Void)? = nil) throws {
        var statement = statements[sql]
        if statement == nil {
            guard sqlite3_prepare_v3(handle, sql, -1, UInt32(SQLITE_PREPARE_PERSISTENT), &statement, nil) == SQLITE_OK else { throw error() }
            statements[sql] = statement
        }
        defer { sqlite3_reset(statement); sqlite3_clear_bindings(statement) }
        for (i, arg) in args.enumerated() {
            let n = Int32(i + 1)
            switch arg {
            case let v as String: sqlite3_bind_text(statement, n, v, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            case let v as Int64: sqlite3_bind_int64(statement, n, v)
            case let v as Int: sqlite3_bind_int64(statement, n, Int64(v))
            case let v as Double: sqlite3_bind_double(statement, n, v)
            default: preconditionFailure("unsupported binding \(type(of: arg))")
            }
        }
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: row?(Row(statement: statement))
            case SQLITE_DONE: return
            default: throw error()
            }
        }
    }

    func transaction(_ body: () throws -> Void) throws {
        try run("BEGIN IMMEDIATE")
        do { try body(); try run("COMMIT") } catch { try? run("ROLLBACK"); throw error }
    }

    struct Row {
        let statement: OpaquePointer?
        func int(_ i: Int32) -> Int64 { sqlite3_column_int64(statement, i) }
        func double(_ i: Int32) -> Double { sqlite3_column_double(statement, i) }
        func string(_ i: Int32) -> String { sqlite3_column_text(statement, i).map { String(cString: $0) } ?? "" }
    }
}

enum Sort: String, CaseIterable {
    case title, artist, album

    var columns: String {
        switch self {
        case .title: "title COLLATE NOCASE, path"
        case .artist: "artist COLLATE NOCASE, album COLLATE NOCASE, disc, number, path"
        case .album: "album COLLATE NOCASE, disc, number, path"
        }
    }
}

/// Tracks are identified by canonical path. Audio files are only ever read.
final class Library {
    let path: String
    let db: Database
    private var sorted: [Int64] = []
    private var sortedBy: Sort?

    init(path: String) throws {
        self.path = path
        db = try Database(path: path)
        var version: Int64 = 0
        try db.run("PRAGMA user_version") { version = $0.int(0) }
        guard version <= 2 else { throw DatabaseError(message: "This library was made by a newer version of the player.") }
        if version == 0 { try createSchema() }
        if version < 2 { try createSearch() }
        // Kept beside the tracks because the queue refers to their IDs. Older versions ignore this table.
        try db.run("CREATE TABLE IF NOT EXISTS playback(id INTEGER PRIMARY KEY CHECK(id=1), state TEXT NOT NULL)")
        // Present only when it is newer than the state above.
        try db.run("CREATE TABLE IF NOT EXISTS place(id INTEGER PRIMARY KEY CHECK(id=1), cursor INTEGER NOT NULL, track INTEGER NOT NULL, position REAL NOT NULL)")
    }

    private func createSchema() throws {
        try db.transaction {
            try db.run("CREATE TABLE sources(path TEXT PRIMARY KEY) WITHOUT ROWID")
            try db.run("""
                CREATE TABLE tracks(id INTEGER PRIMARY KEY, path TEXT NOT NULL UNIQUE, title TEXT NOT NULL,
                artist TEXT NOT NULL, album TEXT NOT NULL, disc INTEGER NOT NULL, number INTEGER NOT NULL,
                duration REAL NOT NULL, size INTEGER NOT NULL, mtime REAL NOT NULL, available INTEGER NOT NULL DEFAULT 1)
                """)
            for sort in Sort.allCases { try db.run("CREATE INDEX by_\(sort.rawValue) ON tracks(\(sort.columns))") }
            try db.run("PRAGMA user_version=1")
        }
    }

    /// Version 2 of the library. Version 1 indexed a run of Japanese or Chinese text as a single word.
    private func createSearch() throws {
        try db.transaction {
            for name in ["track_added", "track_removed", "track_changed"] { try db.run("DROP TRIGGER IF EXISTS \(name)") }
            try db.run("DROP TABLE IF EXISTS search")
            try db.run("""
                CREATE VIRTUAL TABLE search USING fts5(title, artist, album, content='tracks', content_rowid='id',
                tokenize='unicode61 remove_diacritics 2', prefix='1 2')
                """)
            let add = "INSERT INTO search(rowid,title,artist,album) VALUES(new.id,spaced(new.title),spaced(new.artist),spaced(new.album));"
            let drop = "INSERT INTO search(search,rowid,title,artist,album) VALUES('delete',old.id,spaced(old.title),spaced(old.artist),spaced(old.album));"
            try db.run("CREATE TRIGGER track_added AFTER INSERT ON tracks BEGIN \(add) END")
            try db.run("CREATE TRIGGER track_removed AFTER DELETE ON tracks BEGIN \(drop) END")
            try db.run("CREATE TRIGGER track_changed AFTER UPDATE OF title,artist,album ON tracks BEGIN \(drop) \(add) END")
            try db.run("INSERT INTO search(rowid,title,artist,album) SELECT id,spaced(title),spaced(artist),spaced(album) FROM tracks")
            try db.run("PRAGMA user_version=2")
        }
    }

    /// Call after an import writes through its own connection.
    func invalidate() { sortedBy = nil }

    /// Every query term must start a word in the title, artist or album.
    func ids(matching query: String, sort: Sort) throws -> [Int64] {
        if sortedBy != sort {
            sorted.removeAll(keepingCapacity: true)
            try db.run("SELECT id FROM tracks ORDER BY \(sort.columns)") { self.sorted.append($0.int(0)) }
            sortedBy = sort
        }
        guard let match = Self.match(query) else { return sorted }
        var hits = Set<Int64>()
        try db.run("SELECT rowid FROM search WHERE search MATCH ?", [match]) { hits.insert($0.int(0)) }
        // Filtering the sorted list is about 4x faster than having SQLite sort the matches.
        return hits.isEmpty ? [] : sorted.filter(hits.contains)
    }

    /// The query in SQLite's search syntax, or nil if it has nothing to look for.
    static func match(_ query: String) -> String? {
        let terms = query.split(whereSeparator: \.isWhitespace).map(String.init).filter { $0.contains { $0.isLetter || $0.isNumber } }
        return terms.isEmpty ? nil : terms.map { "\"\(($0.spacedForSearch ?? $0).replacingOccurrences(of: "\"", with: "\"\""))\"*" }.joined(separator: " ")
    }

    /// The folders directly inside a folder that hold songs at any depth, in Finder's order. nil gives the added folders.
    func folders(in folder: String?) throws -> [Folder] {
        var found: [Folder] = []
        if let folder {
            try db.run("""
                SELECT substr(rest,1,instr(rest,'/')-1) AS name, count(*) FROM (SELECT substr(path,length(?1)+2) AS rest FROM tracks
                WHERE path >= ?1||'/' AND path < ?1||'0') WHERE instr(rest,'/')>0 GROUP BY name
                """, [folder]) { found.append(Folder(path: folder + "/" + $0.string(0), count: Int($0.int(1)))) }
        } else {
            for source in try sources() {
                try db.run("SELECT count(*) FROM tracks WHERE path >= ?1||'/' AND path < ?1||'0'", [source]) { found.append(Folder(path: source, count: Int($0.int(0)))) }
            }
        }
        return found.sorted { Self.comesBefore([$0.name, $0.path], [$1.name, $1.path]) }
    }

    /// Songs in Finder's order, subfolders first to match the list on screen. nil gives the added folders, then songs added one by one.
    func songs(in folder: String?, includingSubfolders: Bool, matching query: String = "") throws -> [Int64] {
        let match = Self.match(query), filter = match == nil ? "" : " AND id IN (SELECT rowid FROM search WHERE search MATCH ?)"
        guard let folder else {
            let inFolders = includingSubfolders ? try folders(in: nil).flatMap { try songs(in: $0.path, includingSubfolders: true, matching: query) } : []
            var loose: [(id: Int64, name: [String])] = []
            try db.run("SELECT id,path FROM tracks WHERE \(Self.isLoose)\(filter)", match.map { [$0] } ?? []) { loose.append(($0.int(0), [($0.string(1) as NSString).lastPathComponent])) }
            return inFolders + loose.sorted { Self.comesBefore($0.name, $1.name) }.map(\.id)
        }
        var found: [(id: Int64, parts: [String])] = []
        try db.run("SELECT id, substr(path,length(?1)+2) AS rest FROM tracks WHERE path >= ?1||'/' AND path < ?1||'0' AND (?2 OR instr(rest,'/')=0)\(filter)",
                   [folder, includingSubfolders ? 1 : 0] + (match.map { [$0] } ?? [])) { found.append(($0.int(0), $0.string(1).split(separator: "/").map(String.init))) }
        return found.sorted { Self.comesBefore($0.parts, $1.parts) }.map(\.id)
    }

    /// Compares paths one name at a time the way Finder does, so "2" comes before "10". The last name is the file.
    private static func comesBefore(_ a: [String], _ b: [String]) -> Bool {
        for i in 0..<min(a.count, b.count) {
            let aIsFile = i == a.count - 1, bIsFile = i == b.count - 1
            if aIsFile != bIsFile { return bIsFile }
            if a[i] == b[i] { continue }
            let order = a[i].localizedStandardCompare(b[i])
            return order == .orderedSame ? a[i] < b[i] : order == .orderedAscending
        }
        return false
    }

    func track(_ id: Int64) -> Track? {
        var track: Track?
        try? db.run("SELECT id,path,title,artist,album,disc,number,duration,size,mtime,available FROM tracks WHERE id=?", [id]) {
            track = Track(id: $0.int(0), path: $0.string(1), title: $0.string(2), artist: $0.string(3), album: $0.string(4),
                          disc: Int($0.int(5)), number: Int($0.int(6)), duration: $0.double(7), size: $0.int(8),
                          mtime: $0.double(9), available: $0.int(10) != 0)
        }
        return track
    }

    func savePlayback(_ state: String) throws {
        try db.transaction {
            try db.run("INSERT OR REPLACE INTO playback VALUES(1,?)", [state])
            try db.run("DELETE FROM place")
        }
    }

    /// Updates the place in the saved queue without writing the queue again.
    func savePlace(cursor: Int, track: Int64, position: Double) throws {
        try db.run("INSERT OR REPLACE INTO place VALUES(1,?,?,?)", [cursor, track, position])
    }

    func savedPlace() throws -> (cursor: Int, track: Int64, position: Double)? {
        var place: (Int, Int64, Double)?
        try db.run("SELECT cursor,track,position FROM place") { place = (Int($0.int(0)), $0.int(1), $0.double(2)) }
        return place
    }

    func savedPlayback() throws -> String? {
        var state: String?
        try db.run("SELECT state FROM playback") { state = $0.string(0) }
        return state
    }

    func sources() throws -> [String] {
        var paths: [String] = []
        try db.run("SELECT path FROM sources ORDER BY path") { paths.append($0.string(0)) }
        return paths
    }

    /// Matches files added one by one, outside every source folder.
    private static let isLoose = "NOT EXISTS(SELECT 1 FROM sources s WHERE tracks.path >= s.path||'/' AND tracks.path < s.path||'0')"

    func looseFiles() throws -> [String] {
        var paths: [String] = []
        try db.run("SELECT path FROM tracks WHERE \(Self.isLoose)") { paths.append($0.string(0)) }
        return paths
    }

    func looseTracks() throws -> Set<Int64> {
        var ids = Set<Int64>()
        try db.run("SELECT id FROM tracks WHERE \(Self.isLoose)") { ids.insert($0.int(0)) }
        return ids
    }

    /// Songs the last scan could not find and that are still gone. Songs on an unplugged drive or in an offline folder do not count.
    func missingTracks() throws -> Set<Int64> {
        let files = FileManager.default
        let offline = try sources().filter { !files.fileExists(atPath: $0) }
        var ids = Set<Int64>()
        try db.run("SELECT id,path FROM tracks WHERE available=0") {
            let path = $0.string(1)
            let drive = path.hasPrefix("/Volumes/") ? path.split(separator: "/").prefix(2).map { "/" + $0 }.joined() : "/"
            var info = stat()
            if files.fileExists(atPath: drive), !offline.contains(where: { path.hasPrefix($0 + "/") }),
               stat(path, &info) != 0, errno == ENOENT { ids.insert($0.int(0)) }
        }
        return ids
    }

    /// The same warning about reused IDs applies as for removeSource.
    func removeTracks(_ ids: Set<Int64>) throws {
        try db.transaction { for id in ids { try db.run("DELETE FROM tracks WHERE id=?", [id]) } }
        invalidate()
    }

    /// Overlapping folders collapse into the outermost one.
    func addSource(_ folder: String) throws {
        if try sources().contains(where: { folder == $0 || folder.hasPrefix($0 + "/") }) { return }
        try db.transaction {
            try db.run("DELETE FROM sources WHERE path >= ?||'/' AND path < ?||'0'", [folder, folder])
            try db.run("INSERT INTO sources VALUES(?)", [folder])
        }
    }

    /// Forgets a folder and its tracks, and returns their IDs. SQLite may give those IDs to new tracks, so callers must drop them.
    func removeSource(_ folder: String) throws -> Set<Int64> {
        var ids = Set<Int64>()
        try db.transaction {
            try db.run("SELECT id FROM tracks WHERE path >= ?||'/' AND path < ?||'0'", [folder, folder]) { ids.insert($0.int(0)) }
            try db.run("DELETE FROM tracks WHERE path >= ?||'/' AND path < ?||'0'", [folder, folder])
            try db.run("DELETE FROM sources WHERE path=?", [folder])
        }
        invalidate()
        return ids
    }

    /// Points a moved folder at its new location, keeping track IDs.
    func relink(_ old: String, to new: String) throws {
        try db.transaction {
            try db.run("UPDATE OR IGNORE tracks SET path=?||substr(path,length(?)+1) WHERE path >= ?||'/' AND path < ?||'0'", [new, old, old, old])
            try db.run("DELETE FROM sources WHERE path=?", [old])
        }
        try addSource(new)
        invalidate()
    }
}
