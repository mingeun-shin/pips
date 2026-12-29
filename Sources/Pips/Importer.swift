import AVFoundation
import AudioToolbox

/// Scans files and folders one at a time, committing in batches so a cancelled scan keeps its progress.
struct Importer {
    struct Progress {
        var imported = 0, unchanged = 0
        var failures: [String] = []
        var failed: Int { failures.count }
    }

    static let extensions: Set<String> = ["mp3", "m4a", "wav", "aif", "aiff", "flac"]
    static let batchSize = 100

    let db: Database
    let report: (Progress) -> Void
    private var progress = Progress()
    private var batch: [Track] = []
    /// Known songs in the current folder that were found unchanged under their exact path.
    private var present: Int64 = 0

    init(databasePath: String, report: @escaping (Progress) -> Void) throws {
        db = try Database(path: databasePath)
        self.report = report
    }

    static func canonical(_ path: String) -> String {
        guard let real = realpath(path, nil) else { return path }
        defer { free(real) }
        return String(cString: real)
    }

    mutating func run(_ paths: [String]) async throws -> Progress {
        for path in paths where !Task.isCancelled {
            var isFolder: ObjCBool = false
            let exists = FileManager.default.fileExists(atPath: path, isDirectory: &isFolder)
            if exists && isFolder.boolValue {
                try await scan(folder: path)
            } else if exists {
                try await add(path)
            } else {
                try db.run("UPDATE tracks SET available=0 WHERE path=?", [path])
            }
        }
        try flush()
        return progress
    }

    private mutating func scan(folder: String) async throws {
        present = 0
        let files = FileManager.default.enumerator(at: URL(fileURLWithPath: folder), includingPropertiesForKeys: [],
                                                   options: [.skipsHiddenFiles, .skipsPackageDescendants], errorHandler: { _, _ in true })
        // The path is read inside the pool too, or a large folder leaves megabytes of temporary objects behind.
        while !Task.isCancelled, let path = autoreleasepool(invoking: { (files?.nextObject() as? URL)?.path }) {
            if Self.extensions.contains((path as NSString).pathExtension.lowercased()) { try await add(path) }
        }
        try flush()
        // Only a finished scan of a folder that is still there may mark files missing.
        guard !Task.isCancelled, FileManager.default.fileExists(atPath: folder) else { return }
        // Usually every known song was just seen, so there is no need to look for each one again.
        var known: Int64 = 0
        try db.run("SELECT count(*) FROM tracks WHERE available=1 AND path >= ?||'/' AND path < ?||'0'", [folder, folder]) { known = $0.int(0) }
        guard present != known else { return }
        var missing: [Int64] = []
        try db.run("SELECT id,path FROM tracks WHERE available=1 AND path >= ?||'/' AND path < ?||'0'", [folder, folder]) {
            var info = stat()
            if stat($0.string(1), &info) != 0 && errno == ENOENT { missing.append($0.int(0)) }
        }
        try db.transaction { for id in missing { try db.run("UPDATE tracks SET available=0 WHERE id=?", [id]) } }
    }

    /// Whether the library already has this exact file, unchanged.
    private mutating func isUnchanged(_ path: String, _ info: stat) throws -> Bool {
        var unchanged = false, available = false
        try db.run("SELECT size,mtime,available FROM tracks WHERE path=?", [path]) {
            unchanged = $0.int(0) == info.st_size && $0.double(1) == Self.modified(info)
            available = $0.int(2) != 0
        }
        guard unchanged else { return false }
        if !available { try db.run("UPDATE tracks SET available=1 WHERE path=?", [path]) }
        progress.unchanged += 1
        if progress.unchanged % 1000 == 0 { report(progress) }
        return true
    }

    private static func modified(_ info: stat) -> Double { Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1e9 }

    private mutating func add(_ rawPath: String) async throws {
        var info = stat()
        // Working out the canonical path is slow, and a known file that is not a link already has it.
        if lstat(rawPath, &info) == 0, info.st_mode & S_IFMT == S_IFREG, try isUnchanged(rawPath, info) {
            present += 1
            return
        }
        let path = Self.canonical(rawPath)
        guard stat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { progress.failures.append(path); return }
        if path != rawPath, try isUnchanged(path, info) { return }
        guard var track = autoreleasepool(invoking: { Self.readTags(path) }) else { progress.failures.append(path); return }
        track.disc = await Self.readDisc(path)
        track.size = Int64(info.st_size)
        track.mtime = Self.modified(info)
        batch.append(track)
        if batch.count >= Self.batchSize { try flush() }
    }

    private mutating func flush() throws {
        guard !batch.isEmpty else { return }
        try db.transaction {
            for t in batch {
                try db.run("""
                    INSERT INTO tracks(path,title,artist,album,disc,number,duration,size,mtime) VALUES(?,?,?,?,?,?,?,?,?)
                    ON CONFLICT(path) DO UPDATE SET title=excluded.title,artist=excluded.artist,album=excluded.album,
                    disc=excluded.disc,number=excluded.number,duration=excluded.duration,size=excluded.size,mtime=excluded.mtime,available=1
                    """, [t.path, t.title, t.artist, t.album, t.disc, t.number, t.duration, t.size, t.mtime])
            }
        }
        progress.imported += batch.count
        batch.removeAll(keepingCapacity: true)
        report(progress)
    }

    /// AudioToolbox reads track numbers from older ID3 tags that AVFoundation misses. Returns nil if the file is not audio.
    static func readTags(_ path: String) -> Track? {
        var file: AudioFileID?
        guard AudioFileOpenURL(URL(fileURLWithPath: path) as CFURL, .readPermission, 0, &file) == noErr, let file else { return nil }
        defer { AudioFileClose(file) }
        var dictionary: Unmanaged<CFDictionary>?
        var size = UInt32(MemoryLayout.size(ofValue: dictionary))
        AudioFileGetProperty(file, kAudioFilePropertyInfoDictionary, &size, &dictionary)
        let tags = dictionary?.takeRetainedValue() as? [String: Any] ?? [:]
        var duration = 0.0
        size = 8
        AudioFileGetProperty(file, kAudioFilePropertyEstimatedDuration, &size, &duration)
        func tag(_ key: String) -> String? {
            let value = (tags[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return value?.isEmpty == false ? value : nil
        }
        return Track(path: path,
                     title: tag(kAFInfoDictionary_Title) ?? ((path as NSString).lastPathComponent as NSString).deletingPathExtension,
                     artist: tag(kAFInfoDictionary_Artist) ?? "Unknown Artist", album: tag(kAFInfoDictionary_Album) ?? "",
                     disc: 0, number: leadingNumber(tag(kAFInfoDictionary_TrackNumber)), duration: duration, size: 0, mtime: 0)
    }

    /// "FLAC 24/192" for lossless files, "MP3 320K" for the rest.
    static func readQuality(_ path: String) -> String? {
        var file: AudioFileID?
        guard AudioFileOpenURL(URL(fileURLWithPath: path) as CFURL, .readPermission, 0, &file) == noErr, let file else { return nil }
        defer { AudioFileClose(file) }
        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout.size(ofValue: format))
        guard AudioFileGetProperty(file, kAudioFilePropertyDataFormat, &size, &format) == noErr else { return nil }
        let name: String, bits: Int
        switch format.mFormatID {
        case kAudioFormatLinearPCM: (name, bits) = (path.lowercased().hasSuffix(".wav") ? "WAV" : "AIFF", Int(format.mBitsPerChannel))
        case kAudioFormatFLAC, kAudioFormatAppleLossless:
            // Both store the original bit depth as a code from 1 to 4.
            let depths = [0, 16, 20, 24, 32], code = Int(format.mFormatFlags)
            (name, bits) = (format.mFormatID == kAudioFormatFLAC ? "FLAC" : "ALAC", depths.indices.contains(code) ? depths[code] : 0)
        case kAudioFormatMPEGLayer3: (name, bits) = ("MP3", 0)
        default: (name, bits) = ("AAC", 0)
        }
        if bits > 0 { return "\(name) \(bits)/" + String(format: "%g", format.mSampleRate / 1000) }
        var rate: UInt32 = 0
        size = 4
        guard AudioFileGetProperty(file, kAudioFilePropertyBitRate, &size, &rate) == noErr, rate > 0 else { return name }
        return "\(name) \((Double(rate) / 1000).rounded().formatted(.number.grouping(.never)))K"
    }

    static func leadingNumber(_ text: String?) -> Int { Int((text ?? "").prefix { $0.isASCII && $0.isNumber }) ?? 0 }

    private static func readDisc(_ path: String) async -> Int {
        guard let items = try? await AVURLAsset(url: URL(fileURLWithPath: path)).load(.metadata) else { return 0 }
        for item in items {
            guard let id = item.identifier else { continue }
            if id == .id3MetadataPartOfASet || id.rawValue.hasSuffix("TPA") || id.rawValue.uppercased() == "VORB/DISCNUMBER" {
                return leadingNumber(try? await item.load(.stringValue))
            }
            if id == .iTunesMetadataDiscNumber, let data = try? await item.load(.dataValue), data.count >= 4 {
                return Int(data[data.startIndex + 2]) << 8 | Int(data[data.startIndex + 3])
            }
        }
        return 0
    }
}
