import AppKit
import MediaPlayer
import XCTest
@testable import Pips

final class QueueTests: XCTestCase {
    func testQueueSurvivesSavingAndReadsTheOldFormat() throws {
        var queue = Queue()
        queue.play([5, Int64.max, 7, 7], at: 1, shuffled: true)
        let copy = try JSONDecoder().decode(Queue.self, from: JSONEncoder().encode(queue))
        XCTAssertEqual(copy.items, queue.items)
        var (a, b) = (copy, queue)
        a.setShuffled(false)
        b.setShuffled(false)
        XCTAssertEqual(a.items, b.items)
        XCTAssertEqual(a.items, [5, Int64.max, 7, 7])
        XCTAssertEqual(a.current, Int64.max)

        var old = try JSONDecoder().decode(Queue.self, from: Data(#"{"items":[9,8],"cursor":1,"order":[1,0]}"#.utf8))
        XCTAssertEqual(old.current, 8)
        old.setShuffled(false)
        XCTAssertEqual(old.items, [8, 9])
        let damaged = try JSONDecoder().decode(Queue.self, from: Data(#"{"items":"AAAA","cursor":0}"#.utf8))
        XCTAssertFalse(damaged.isValid)
    }

    func testShuffleKeepsCurrentPlaysEverythingAndRestoresOrder() {
        var queue = Queue()
        let ids = (1...200).map(Int64.init)
        queue.play(ids, at: 50, shuffled: false)
        queue.setShuffled(true)
        XCTAssertEqual(queue.current, 51)
        XCTAssertEqual(queue.cursor, 0)
        XCTAssertNotEqual(queue.items, ids)
        XCTAssertEqual(queue.items.sorted(), ids)
        XCTAssertTrue(queue.advance())
        let current = queue.current
        queue.setShuffled(false)
        XCTAssertEqual(queue.items, ids)
        XCTAssertEqual(queue.current, current)
    }

    func testInsertedTracksFollowTheirNeighbourWhenShuffleTurnsOff() {
        var queue = Queue()
        queue.play([1, 2, 3, 4], at: 1, shuffled: true)
        queue.playNext([8, 9])
        queue.append([7])
        XCTAssertEqual(Array(queue.items[0...2]), [2, 8, 9])
        queue.setShuffled(false)
        XCTAssertEqual(queue.items, [1, 2, 8, 9, 3, 4, 7])
        XCTAssertEqual(queue.cursor, 1)
    }

    func testEachShuffledLapHasANewOrder() {
        for count in [3, 4, 200] {
            var queue = Queue()
            let ids = (1...count).map(Int64.init)
            queue.play(ids, at: 0, shuffled: true)
            for _ in 0..<100 {
                let previous = queue.items
                while queue.advance() {}
                queue.startNextLap()
                XCTAssertEqual(queue.cursor, 0)
                XCTAssertNotEqual(queue.items, previous)
                XCTAssertNotEqual(queue.current, previous.last)
                XCTAssertEqual(queue.items.sorted(), ids)
            }
            queue.setShuffled(false)
            XCTAssertEqual(queue.items, ids)
            while queue.advance() {}
            queue.startNextLap()
            XCTAssertEqual(queue.items, ids, "an unshuffled queue keeps its order")
        }
    }

    func testRemovingTracksMovesToTheNextOneLeft() {
        for (gone, items, current) in [([1, 2], [3, 4, 5], 3), ([3], [1, 2, 4, 5], 4), ([3, 4, 5], [1, 2], 1), ([1, 2, 3, 4, 5], [], nil)] as [(Set<Int64>, [Int64], Int64?)] {
            var queue = Queue()
            queue.play([1, 2, 3, 4, 5], at: 2, shuffled: false)
            queue.removeAll(gone)
            XCTAssertEqual(queue.items, items)
            XCTAssertEqual(queue.current, current)
        }
        var shuffled = Queue()
        shuffled.play([1, 2, 3, 4, 5], at: 2, shuffled: true)
        shuffled.removeAll([1, 5])
        shuffled.setShuffled(false)
        XCTAssertEqual(shuffled.items, [2, 3, 4])
        XCTAssertEqual(shuffled.current, 3)
    }

    func testMovingKeepsTheCurrentSongAndTheOrderBeforeShuffle() {
        for (rows, row, items) in [([4], 2, [1, 2, 5, 3, 4]), ([0, 3], 5, [2, 3, 5, 1, 4]), ([1], 0, [2, 1, 3, 4, 5]),
                                   ([0, 2, 4], 3, [2, 1, 3, 5, 4]), ([2], 3, [1, 2, 3, 4, 5])] as [(IndexSet, Int, [Int64])] {
            var queue = Queue()
            queue.play([1, 2, 3, 4, 5], at: 1, shuffled: false)
            queue.move(rows, to: row)
            XCTAssertEqual(queue.items, items)
            XCTAssertEqual(queue.current, 2)
        }
        var shuffled = Queue()
        shuffled.play([1, 2, 3, 4, 5], at: 2, shuffled: true)
        shuffled.move([0, 4], to: 2)
        XCTAssertEqual(shuffled.current, 3)
        shuffled.setShuffled(false)
        XCTAssertEqual(shuffled.items, [1, 2, 3, 4, 5])
        XCTAssertEqual(shuffled.current, 3)
    }

    func testRepeatsRemoveAndClear() {
        var queue = Queue()
        queue.play([5, 5, 6, 5], at: 2, shuffled: false)
        queue.remove([0, 2])  // 2 is playing and stays
        XCTAssertEqual(queue.items, [5, 6, 5])
        XCTAssertEqual(queue.current, 6)
        queue.clearUpcoming()
        XCTAssertEqual(queue.items, [5, 6])
        XCTAssertFalse(queue.advance())
        XCTAssertTrue(queue.goBack())
        XCTAssertFalse(queue.goBack())
    }
}

class TemporaryLibraryTest: XCTestCase {
    var folder: URL!
    var library: Library!

    override func setUpWithError() throws {
        let raw = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: raw.appending(path: "music/sub"), withIntermediateDirectories: true)
        folder = URL(fileURLWithPath: Importer.canonical(raw.path))
        library = try Library(path: folder.appending(path: "library.sqlite").path)
    }

    override func tearDownWithError() throws {
        library = nil
        try FileManager.default.removeItem(at: folder)
    }

    var music: String { folder.appending(path: "music").path }

    @discardableResult
    func makeWAV(_ name: String, seconds: Double = 0.4) throws -> String {
        let bytes = UInt32(8000 * seconds) * 2
        var data = Data("RIFF".utf8)
        func put<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        put(36 + bytes); data.append(Data("WAVEfmt ".utf8)); put(UInt32(16)); put(UInt16(1)); put(UInt16(1))
        put(UInt32(8000)); put(UInt32(16000)); put(UInt16(2)); put(UInt16(16)); data.append(Data("data".utf8)); put(bytes)
        data.append(Data(count: Int(bytes)))
        let path = music + "/" + name
        try data.write(to: URL(fileURLWithPath: path))
        return path
    }

    @discardableResult
    func scan(_ paths: [String]) async throws -> Importer.Progress {
        var importer = try Importer(databasePath: library.path) { _ in }
        let progress = try await importer.run(paths)
        library.invalidate()
        return progress
    }

    func all(_ query: String = "") throws -> [Track] { try library.ids(matching: query, sort: .title).compactMap(library.track) }
}

final class LibraryTests: TemporaryLibraryTest {
    func testRescanSkipsUnchangedMarksMissingAndKeepsIDs() async throws {
        try makeWAV("a.wav"); let b = try makeWAV("sub/b.wav")
        try Data("not audio".utf8).write(to: URL(fileURLWithPath: music + "/broken.mp3"))
        try library.addSource(music)
        var progress = try await scan([music])
        XCTAssertEqual([progress.imported, progress.unchanged, progress.failed], [2, 0, 1])
        XCTAssertEqual(progress.failures, [music + "/broken.mp3"])
        progress = try await scan([b, music])  // the same file twice must not duplicate
        XCTAssertEqual([progress.imported, progress.unchanged], [0, 3])
        XCTAssertEqual(try all().count, 2)
        let id = try all("b").first?.id

        try FileManager.default.removeItem(atPath: b)
        try await scan([music])
        XCTAssertEqual(try all().map(\.available), [true, false])
        try makeWAV("sub/b.wav")
        try await scan([music])
        XCTAssertEqual(try all("b").first?.id, id)
        XCTAssertEqual(try all("b").first?.available, true)

        // One song leaves as another arrives, and a link points at a song that is already known.
        try FileManager.default.removeItem(atPath: b)
        try makeWAV("c.wav")
        try FileManager.default.createSymbolicLink(atPath: music + "/link.wav", withDestinationPath: music + "/a.wav")
        progress = try await scan([music])
        XCTAssertEqual([progress.imported, progress.unchanged], [1, 2])
        XCTAssertEqual(try all().map { "\($0.title) \($0.available)" }, ["a true", "b false", "c true"])
    }

    func testFLACDiscNumberIsRead() async throws {
        let wav = try makeWAV("source.wav", seconds: 3), flac = music + "/x.flac"
        let process = try Process.run(URL(fileURLWithPath: "/usr/bin/afconvert"), arguments: ["-f", "flac", "-d", "flac", wav, flac])
        process.waitUntilExit()
        var data = try Data(contentsOf: URL(fileURLWithPath: flac))
        func length(_ n: Int) -> Data { withUnsafeBytes(of: UInt32(n).littleEndian) { Data($0) } }
        var tags = length(0) + length(2)
        for tag in ["TRACKNUMBER=7", "discnumber=2/3"] { tags += length(tag.utf8.count) + Data(tag.utf8) }
        // Keep "fLaC" and the 38-byte stream header, and replace every other header block with the tags.
        var audio = 4, isLast = false
        while !isLast {
            isLast = data[audio] & 0x80 != 0
            audio += 4 + (Int(data[audio + 1]) << 16 | Int(data[audio + 2]) << 8 | Int(data[audio + 3]))
        }
        data.replaceSubrange(42..<audio, with: Data([0x84, 0, 0, UInt8(tags.count)]) + tags)
        data[4] &= 0x7F
        try data.write(to: URL(fileURLWithPath: flac))
        try await scan([flac])
        let track = try XCTUnwrap(all("x").first)
        XCTAssertEqual([track.disc, track.number], [2, 7])
    }

    func testDisconnectedFolderAndCancelledScanEraseNothing() async throws {
        try makeWAV("a.wav"); try library.addSource(music); try await scan([music])
        let id = try all()[0].id
        let moved = folder.appending(path: "moved").path
        try FileManager.default.moveItem(atPath: music, toPath: moved)
        try await scan([music])
        XCTAssertEqual(try all().map(\.available), [true])

        try library.relink(music, to: moved)
        XCTAssertEqual(try all().map(\.id), [id])
        XCTAssertEqual(try all().map(\.path), [moved + "/a.wav"])
        XCTAssertEqual(try library.sources(), [moved])

        try FileManager.default.removeItem(atPath: moved + "/a.wav")
        let path = library.path
        let cancelled = Task { [moved] in
            withUnsafeCurrentTask { $0?.cancel() }
            var importer = try Importer(databasePath: path) { _ in }
            _ = try await importer.run([moved])
        }
        try await cancelled.value
        XCTAssertEqual(try all().map(\.available), [true])
    }

    func testOnlySongsThatAreReallyGoneCountAsMissing() async throws {
        let paths = try ["back.wav", "gone.wav", "kept.wav"].map { try makeWAV($0) }
        let other = folder.appending(path: "other").path
        try FileManager.default.createDirectory(atPath: other, withIntermediateDirectories: true)
        try FileManager.default.copyItem(atPath: paths[0], toPath: other + "/offline.wav")
        try library.addSource(music); try library.addSource(other)
        try await scan([music, other])
        for path in [paths[0], paths[1], other + "/offline.wav"] { try FileManager.default.removeItem(atPath: path) }
        try await scan([music, other])
        try makeWAV("back.wav")  // returned after the scan
        try FileManager.default.removeItem(atPath: other)
        try library.db.run("INSERT INTO tracks(path,title,artist,album,disc,number,duration,size,mtime,available) VALUES('/Volumes/Pips Unplugged Drive/x.wav','x','','',0,0,1,1,1,0)")
        library.invalidate()
        XCTAssertEqual(try library.missingTracks(), [try XCTUnwrap(all("gone").first).id])
    }

    func testNestedFoldersCollapseAndLooseFilesAreKnown() async throws {
        try library.addSource(music + "/sub"); try library.addSource(music); try library.addSource(music + "/sub")
        XCTAssertEqual(try library.sources(), [music])
        let loose = folder.appending(path: "loose.wav").path
        try FileManager.default.moveItem(atPath: makeWAV("x.wav"), toPath: loose)
        try await scan([loose])
        XCTAssertEqual(try library.looseFiles(), [loose])
    }

    func testSearchMatchesPrefixesAcrossFields() throws {
        for (i, t) in [("Slow Dancing", "Joji", "Ballads 1"), ("聞きましょう", "国際交流基金", "いろどり"), ("Déjà \"Vu\"", "Beyoncé", "B'Day")].enumerated() {
            try library.db.run("INSERT INTO tracks(path,title,artist,album,disc,number,duration,size,mtime) VALUES(?,?,?,?,0,0,1,1,1)", ["/\(i)", t.0, t.1, t.2])
        }
        for (query, count) in [("jo ball", 1), ("BALLADS jo", 1), ("oji", 0), ("beyonce deja", 1), ("\"vu\"", 1), ("b'd", 1), ("国際", 1), ("- *", 3), ("jo OR", 0)] {
            XCTAssertEqual(try all(query).count, count, query)
        }
    }

    func testSearchFindsJapaneseChineseAndKoreanInsideWords() throws {
        func insert(_ path: String, _ title: String, _ artist: String) throws {
            try library.db.run("INSERT INTO tracks(path,title,artist,album,disc,number,duration,size,mtime) VALUES(?,?,?,'',0,0,1,1,1)", [path, title, artist])
        }
        // What version 0.6 left behind: the old triggers and an index with whole runs of characters.
        try library.db.transaction {
            for name in ["track_added", "track_removed", "track_changed"] { try library.db.run("DROP TRIGGER \(name)") }
            try library.db.run("DROP TABLE search")
            try library.db.run("CREATE VIRTUAL TABLE search USING fts5(title, artist, album, content='tracks', content_rowid='id', tokenize='unicode61 remove_diacritics 2', prefix='1 2')")
            try library.db.run("CREATE TRIGGER track_added AFTER INSERT ON tracks BEGIN INSERT INTO search(rowid,title,artist,album) VALUES(new.id,new.title,new.artist,new.album); END")
            try library.db.run("PRAGMA user_version=1")
        }
        try insert("/1", "夜の東京2020 Remix", "国際交流基金")
        XCTAssertEqual(try all("東京").count, 0)
        library = try Library(path: library.path)
        try insert("/2", "첫사랑", "방탄소년단")
        try insert("/3", "カ\u{3099}ラスの月", "月亮代表我的心")  // "ガ" in two parts, as in some file names
        try insert("/4", "京東 Song", "東")
        for (query, paths) in [("東京", ["/1"]), ("東", ["/1", "/4"]), ("交流 remi", ["/1"]), ("京2020", ["/1"]), ("202", ["/1"]), ("사랑", ["/2"]), ("소년 첫", ["/2"]),
                               ("ガラス", ["/3"]), ("カラス", []), ("代表", ["/3"]), ("月亮代表我的心", ["/3"]), ("京東 so", ["/4"]), ("ong", [])] as [(String, [String])] {
            XCTAssertEqual(try all(query).map(\.path).sorted(), paths, query)
        }
        try library.db.run("UPDATE tracks SET title='東京タワー' WHERE path='/2'")
        library.invalidate()
        XCTAssertEqual(try all("京タワ").map(\.path), ["/2"])
        XCTAssertEqual(try all("사랑").count, 0, "the old title is forgotten")
        try library.removeTracks([try XCTUnwrap(all("京タワ").first).id])
        XCTAssertEqual(try all("東京").map(\.path), ["/1"])
        library = try Library(path: library.path)
        XCTAssertEqual(try all("東京").map(\.path), ["/1"], "opening again changes nothing")
    }

    func testSearchStaysFastAt100kTracks() throws {
        let words = (0..<4000).map { i in ["ka", "mo", "ri", "ta", "el", "so"][i % 6] + ["ver", "lun", "dra", "min"][i % 4] + String(i, radix: 26) }
        try library.db.transaction {
            for i in 0..<100_000 {
                try library.db.run("INSERT INTO tracks(path,title,artist,album,disc,number,duration,size,mtime) VALUES(?,?,?,?,0,?,1,1,1)",
                                   ["/\(i)", words[i % 4000] + " " + words[i * 7 % 4000], words[i / 25 % 4000], words[i / 12 % 4000], i % 12])
            }
        }
        var times: [Double] = []
        for i in 0..<100 {
            let query = i % 10 == 0 ? "zzz" : i % 3 == 0 ? String(words[i].prefix(1)) : i % 3 == 1 ? String(words[i * 31].prefix(4)) : "\(words[i].prefix(2)) \(words[i * 17].prefix(3))"
            let start = Date()
            _ = try library.ids(matching: query, sort: .artist)
            times.append(-start.timeIntervalSinceNow * 1000)
        }
        print("SEARCH first(cold) \(times[0]) ms, p95 \(times.sorted()[94]) ms")
        XCTAssertLessThan(times.sorted()[94], 100)
    }
}

/// Stands in for a drag from Finder.
final class FakeDrag: NSObject, NSDraggingInfo {
    let draggingPasteboard = NSPasteboard.withUniqueName()
    init(_ urls: [URL]) { draggingPasteboard.clearContents(); draggingPasteboard.writeObjects(urls as [NSURL]) }
    var draggingDestinationWindow: NSWindow? { nil }
    var draggingSourceOperationMask: NSDragOperation { .every }
    var draggingLocation: NSPoint { .zero }
    var draggedImageLocation: NSPoint { .zero }
    var draggedImage: NSImage? { nil }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 0 }
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 0
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass],
                                searchOptions: [NSPasteboard.ReadingOptionKey: Any], using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
    func resetSpringLoading() {}
}

@MainActor
final class PlayerTests: TemporaryLibraryTest {
    /// macOS sends a real Pause when headphones come off or a media key is pressed, which used to stop tests at random.
    override class func setUp() {
        let center = MPRemoteCommandCenter.shared()
        for command in [center.playCommand, center.pauseCommand, center.togglePlayPauseCommand] { command.isEnabled = false }
    }

    func wait(_ what: String, _ condition: @escaping () -> Bool) async throws {
        for _ in 0..<100 { if condition() { return }; try await Task.sleep(for: .milliseconds(50)) }
        XCTFail("timed out: \(what)")
    }

    func testAdvancesPastBadFilesStopsAtEndAndRestarts() async throws {
        try makeWAV("1.wav"); let gone = try makeWAV("2.wav"); let corrupt = try makeWAV("3.wav"); try makeWAV("4.wav")
        try await scan([music])
        try FileManager.default.removeItem(atPath: gone)
        try Data("garbage".utf8).write(to: URL(fileURLWithPath: corrupt))
        let player = Player(library: library)
        player.volume = 0; player.shuffle = false; player.repeatMode = .off
        let ids = try all().map(\.id)
        player.play(ids, at: 0)
        try await wait("end of queue") { !player.isPlaying }
        XCTAssertEqual(player.track?.id, ids[3])
        XCTAssertEqual(Set(player.errors.keys), [ids[1], ids[2]])
        player.toggle()
        XCTAssertEqual(player.track?.id, ids[0])
        XCTAssertTrue(player.isPlaying)
        player.pause()
    }

    func testShuffleToggleDoesNotInterruptPlayback() async throws {
        for i in 1...5 { try makeWAV("\(i).wav", seconds: 20) }
        try await scan([music])
        let player = Player(library: library)
        player.volume = 0; player.shuffle = false; player.repeatMode = .off
        player.play(try all().map(\.id), at: 2)
        try await wait("audio") { player.elapsed > 0.3 }
        let track = player.track?.id, before = player.elapsed
        player.shuffle = true
        XCTAssertEqual(player.track?.id, track)
        XCTAssertGreaterThanOrEqual(player.elapsed, before)
        player.shuffle = false
        XCTAssertEqual(player.queue.items, try all().map(\.id))
        player.pause()
    }

    func testRepeatAllWrapsAndRepeatOneStays() async throws {
        try makeWAV("1.wav"); try makeWAV("2.wav")
        try await scan([music])
        let player = Player(library: library)
        player.volume = 0; player.shuffle = false
        let ids = try all().map(\.id)
        player.repeatMode = .all
        player.play(ids, at: 1)
        try await wait("wrap to the first track") { player.track?.id == ids[0] }
        player.repeatMode = .one
        try await wait("audio") { player.elapsed > 0.2 }
        for _ in 1...2 {
            try await wait("near the end") { player.elapsed > 0.2 }
            try await wait("start again") { player.elapsed < 0.2 }
            XCTAssertEqual(player.track?.id, ids[0])
        }
        XCTAssertTrue(player.isPlaying)
        player.next()  // Next still leaves the repeated track
        XCTAssertEqual(player.track?.id, ids[1])
        XCTAssertFalse(player.canGoNext)
        player.repeatMode = .off
        player.pause()
    }

    func testRepeatAllSkipsMissingFilesButStopsWhenNothingPlays() async throws {
        let first = try makeWAV("1.wav"); let last = try makeWAV("2.wav")
        try await scan([music])
        let player = Player(library: library)
        player.volume = 0; player.shuffle = false; player.repeatMode = .all
        let ids = try all().map(\.id)
        try FileManager.default.removeItem(atPath: last)
        player.play(ids, at: 1)
        try await wait("wrap past the missing file") { player.track?.id == ids[0] && player.elapsed > 0.1 }
        try FileManager.default.removeItem(atPath: first)
        try await wait("stop") { !player.isPlaying }
        player.repeatMode = .off
    }

    func testQueueComesBackPausedAtTheSamePlace() async throws {
        for i in 1...5 { try makeWAV("\(i).wav", seconds: 20) }
        try await scan([music])
        let ids = try all().map(\.id)
        let player = Player(library: library)
        player.volume = 0; player.shuffle = false; player.repeatMode = .off
        player.play(ids, at: 2)
        player.shuffle = true
        try await wait("audio") { player.elapsed > 0.1 }
        player.seek(to: 8)
        try await wait("seek") { player.elapsed >= 8 }
        player.pause()
        try player.save()

        let restored = Player(library: try Library(path: library.path))
        restored.volume = 0
        XCTAssertFalse(restored.isPlaying)
        XCTAssertEqual(restored.queue.items, player.queue.items)
        XCTAssertEqual(restored.track?.id, ids[2])
        XCTAssertEqual(restored.elapsed, player.elapsed, accuracy: 0.01)
        restored.seek(to: 12)  // moving the slider before pressing Play
        XCTAssertEqual(restored.elapsed, 12)
        restored.toggle()
        try await wait("resume at 12 seconds") { restored.elapsed > 12.1 }
        XCTAssertLessThan(restored.elapsed, 15)
        restored.shuffle = false
        XCTAssertEqual(restored.queue.items, ids)
        restored.pause()

        for bad in ["nonsense", #"{"queue":{"items":[1],"cursor":5},"position":0}"#, #"{"queue":{"items":[1,2],"cursor":0,"order":[0]},"position":0}"#] {
            try library.savePlayback(bad)
            XCTAssertNil(Player(library: library).track, bad)
        }
    }

    func testEachNewSongSavesTheQueue() async throws {
        for i in 1...3 { try makeWAV("\(i).wav", seconds: i == 1 ? 1 : 20) }
        try await scan([music])
        let ids = try all().map(\.id)
        let player = Player(library: library)
        player.volume = 0; player.shuffle = false; player.repeatMode = .off
        func saved() -> Int64? { Player(library: library).track?.id }
        player.play(ids, at: 0)
        XCTAssertEqual(saved(), ids[0])
        try await wait("the second song") { player.track?.id == ids[1] }
        XCTAssertEqual(saved(), ids[1], "saved when one song runs into the next")
        player.next()
        XCTAssertEqual(saved(), ids[2])
        player.addToQueue([ids[0]])
        XCTAssertEqual(Player(library: library).queue.items, ids + [ids[0]], "edits are saved too")
        player.playNext(Array(repeating: ids[1], count: 20_000))
        XCTAssertEqual(Player(library: library).queue.items.count, 20_004, "even in a large queue")
        player.clearUpcoming()
        try library.savePlace(cursor: 0, track: ids[1], position: 3)
        XCTAssertEqual(saved(), ids[2], "a place from another queue is ignored")
        player.seek(to: 8)
        try await wait("seek") { player.elapsed >= 8 }
        player.pause()
        XCTAssertEqual(Player(library: library).elapsed, player.elapsed, accuracy: 0.01, "pausing saves the place")

        let restored = Player(library: library)
        restored.volume = 0
        restored.toggle()
        restored.pause()
        XCTAssertGreaterThanOrEqual(Player(library: library).elapsed, 8, "even before the file is ready")
        restored.toggle()
        XCTAssertGreaterThanOrEqual(Player(library: library).elapsed, 8, "resuming keeps the saved place")
        restored.pause()
    }

    func testRemovingAFolderForgetsItsSongsButKeepsTheFiles() async throws {
        _ = NSApplication.shared
        let other = folder.appending(path: "music2").path  // shares the start of its name with "music"
        try FileManager.default.createDirectory(atPath: other, withIntermediateDirectories: true)
        let a = try makeWAV("a.wav", seconds: 20), b = try makeWAV("sub/b.wav", seconds: 20)
        try FileManager.default.copyItem(atPath: a, toPath: other + "/keep.wav")
        let app = try AppController(libraryPath: library.path)
        app.showWindow()
        app.add([music, other])
        try await wait("scan") { !app.isImporting }
        app.player.volume = 0; app.player.shuffle = false; app.player.repeatMode = .off
        let ids = try app.library.ids(matching: "", sort: .title)
        app.player.play(ids, at: 0)
        try await wait("audio") { app.player.elapsed > 0.1 }
        app.browse.selectedTracks = Set(ids)
        try app.player.save()
        XCTAssertEqual(try app.library.ids(matching: "b", sort: .title), [ids[1]])
        let menu = try XCTUnwrap(app.mainMenu().item(withTitle: "File")?.submenu?.item(withTitle: "Remove Folder")?.submenu)
        menu.delegate?.menuNeedsUpdate?(menu)
        XCTAssertEqual(menu.items.map { $0.representedObject as? String }, [music, other])

        app.remove(folder: music)
        XCTAssertEqual(try app.library.sources(), [other])
        XCTAssertEqual(app.visibleTracks(), [ids[2]])
        XCTAssertEqual(app.browse.selectedTracks, [ids[2]])
        XCTAssertEqual(try app.library.ids(matching: "b", sort: .title), [], "search forgets them too")
        XCTAssertFalse(app.player.isPlaying)
        XCTAssertEqual(app.player.queue.items, [ids[2]])
        XCTAssertEqual(app.player.track?.title, "keep")
        XCTAssertEqual(Player(library: app.library).queue.items, [ids[2]], "the saved queue forgets them")
        XCTAssertTrue([a, b].allSatisfy(FileManager.default.fileExists))
        app.player.toggle()
        try await wait("the song that is left plays") { app.player.elapsed > 0.1 }

        // Removing a folder that is not playing must not interrupt the music.
        app.add([music])
        try await wait("second scan") { !app.isImporting }
        XCTAssertEqual(app.visibleTracks().count, 3)
        app.remove(folder: music)
        XCTAssertTrue(app.player.isPlaying)
        XCTAssertGreaterThan(app.player.elapsed, 0.1)
        app.remove(folder: other)
        XCTAssertNil(app.player.track)
        XCTAssertNil(app.player.queue.current)
        XCTAssertTrue(app.libraryIsEmpty)
        app.window?.window?.close()
        try await wait("window release") { app.window == nil }
    }

    func testDroppingFoldersAndFilesAddsThem() async throws {
        _ = NSApplication.shared
        let outside = folder.appending(path: "outside").path
        try FileManager.default.createDirectory(atPath: outside, withIntermediateDirectories: true)
        try makeWAV("a.wav"); try makeWAV("sub/b.wav")
        let loose = outside + "/loose.WAV", text = outside + "/notes.txt"
        try FileManager.default.moveItem(atPath: makeWAV("c.wav"), toPath: loose)
        try Data("hi".utf8).write(to: URL(fileURLWithPath: text))
        let app = try AppController(libraryPath: library.path)
        app.showWindow()
        let root = try XCTUnwrap(app.window?.window?.contentView)
        func drag(_ paths: [String]) -> FakeDrag { FakeDrag(paths.map { URL(fileURLWithPath: $0) }) }

        XCTAssertEqual(root.draggingEntered(drag([text])), [])
        XCTAssertFalse(root.performDragOperation(drag([text])))
        XCTAssertEqual(root.draggingEntered(drag([music, loose, text])), .copy)
        XCTAssertTrue(root.performDragOperation(drag([music, loose, text])))
        XCTAssertEqual(root.draggingEntered(drag([music])), [], "not while a scan is running")
        try await wait("scan") { !app.isImporting }
        XCTAssertEqual(try app.library.sources(), [music])
        XCTAssertEqual(try app.library.looseFiles(), [loose])
        XCTAssertEqual(app.visibleTracks().count, 3)
        XCTAssertEqual(app.failures, [])
        app.window?.window?.close()
        try await wait("window release") { app.window == nil }
    }

    func testRemovingASingleSongKeepsItsFileAndFolderSongs() async throws {
        _ = NSApplication.shared
        let outside = folder.appending(path: "outside").path
        try FileManager.default.createDirectory(atPath: outside, withIntermediateDirectories: true)
        try makeWAV("in folder.wav", seconds: 20)
        let loose = ["a loose", "b loose"].map { "\(outside)/\($0).wav" }
        for path in loose { try FileManager.default.moveItem(atPath: makeWAV("x.wav", seconds: 20), toPath: path) }
        let app = try AppController(libraryPath: library.path)
        app.browse.sort = .title
        app.showWindow()
        let window = try XCTUnwrap(app.window)
        app.add([music] + loose)
        try await wait("scan") { !app.isImporting }
        let ids = app.visibleTracks()  // a loose, b loose, in folder
        app.player.volume = 0; app.player.shuffle = false; app.player.repeatMode = .off
        app.player.play(ids, at: 0)
        try await wait("audio") { app.player.elapsed > 0.1 }

        let item = try XCTUnwrap(app.mainMenu().item(withTitle: "File")?.submenu?.item(withTitle: "Remove from Library…"))
        func choose(_ selection: Set<Int64>, _ button: String) {
            app.browse.selectedTracks = selection
            window.reload()
            XCTAssertTrue(window.validateMenuItem(item))
            let press = Timer(timeInterval: 0.2, repeats: false) { _ in
                MainActor.assumeIsolated {
                    func buttons(_ view: NSView) -> [NSButton] { (view as? NSButton).map { [$0] } ?? view.subviews.flatMap(buttons) }
                    NSApp.modalWindow?.contentView.map(buttons)?.first { $0.title == button }?.performClick(nil)
                }
            }
            RunLoop.main.add(press, forMode: .common)
            window.removeFromLibrary()
        }
        app.browse.selectedTracks = [ids[2]]
        window.reload()
        XCTAssertFalse(window.validateMenuItem(item), "a rescan would bring this one back")
        choose([ids[1]], "Cancel")
        XCTAssertEqual(app.visibleTracks(), ids)
        choose([ids[1], ids[2]], "Remove")
        XCTAssertEqual(app.visibleTracks(), [ids[0], ids[2]])
        XCTAssertEqual(app.player.queue.items, [ids[0], ids[2]])
        XCTAssertTrue(app.player.isPlaying, "removing another song does not interrupt this one")
        choose([ids[0]], "Remove")
        XCTAssertFalse(app.player.isPlaying)
        XCTAssertEqual(app.player.track?.id, ids[2])
        XCTAssertEqual(Player(library: app.library).queue.items, [ids[2]], "the saved queue forgets them")
        app.rescan()
        try await wait("rescan") { !app.isImporting }
        XCTAssertEqual(app.visibleTracks(), [ids[2]], "a rescan does not bring them back")
        XCTAssertTrue(loose.allSatisfy(FileManager.default.fileExists))
        window.window?.close()
        try await wait("window release") { app.window == nil }
    }

    func testOpeningRescansAndMissingSongsCanBeRemoved() async throws {
        _ = NSApplication.shared
        let a = try makeWAV("a.wav"); try makeWAV("b.wav")
        try library.addSource(music)
        try await scan([music])
        let ids = try all().map(\.id)
        try FileManager.default.removeItem(atPath: a)
        try makeWAV("c.wav")
        let app = try AppController(libraryPath: library.path)
        app.browse.sort = .title
        app.player.volume = 0
        app.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        try await wait("the new song") { !app.isImporting && app.visibleTracks().count == 3 }
        XCTAssertEqual(app.library.track(ids[0])?.available, false)

        app.player.addToQueue(ids)
        func choose(_ button: String) {
            let press = Timer(timeInterval: 0.2, repeats: false) { _ in
                MainActor.assumeIsolated {
                    func buttons(_ view: NSView) -> [NSButton] { (view as? NSButton).map { [$0] } ?? view.subviews.flatMap(buttons) }
                    NSApp.modalWindow?.contentView.map(buttons)?.first { $0.title == button }?.performClick(nil)
                }
            }
            RunLoop.main.add(press, forMode: .common)
            app.removeMissing()
        }
        choose("Cancel")
        XCTAssertEqual(app.visibleTracks().count, 3)
        choose("Remove")
        XCTAssertEqual(app.visibleTracks().count, 2)
        XCTAssertEqual(app.player.queue.items, [ids[1]])
        XCTAssertEqual(Player(library: app.library).queue.items, [ids[1]], "the saved queue forgets it")
        app.removeMissing()  // nothing left, so no question is asked
        XCTAssertTrue(app.statusText(shown: 2).contains("no missing songs"))
        app.window?.window?.close()
        try await wait("window release") { app.window == nil }

        try library.db.run("UPDATE tracks SET available=0 WHERE id=?", [ids[1]])  // the rescan puts this right, which shows that it ran
        let again = try AppController(libraryPath: library.path)
        again.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        try await wait("a rescan that adds nothing new") { !again.isImporting && again.library.track(ids[1])?.available == true }
        XCTAssertEqual(again.statusText(shown: 2), "2 tracks", "an unchanged library opens without a message")
        again.window?.window?.close()
        try await wait("window release") { again.window == nil }
    }

    func testAddButtonsAreOffDuringAScan() async throws {
        _ = NSApplication.shared
        try makeWAV("a.wav")
        let app = try AppController(libraryPath: library.path)
        app.showWindow()
        func addButton() throws -> NSButton {
            try XCTUnwrap(app.window?.window?.contentView?.subviews.compactMap { $0 as? NSButton }.first { $0.accessibilityLabel() == "Add folder" })
        }
        XCTAssertTrue(try addButton().isEnabled)
        app.add([music])
        XCTAssertFalse(try addButton().isEnabled)
        try await wait("scan") { !app.isImporting }
        XCTAssertTrue(try addButton().isEnabled)
        app.window?.window?.close()
        try await wait("window release") { app.window == nil }
    }

    func testClickingAnywhereElseLeavesTheSearchBar() async throws {
        _ = NSApplication.shared
        for i in 1...3 { try makeWAV("\(i).wav") }
        try await scan([music])
        let app = try AppController(libraryPath: library.path)
        app.showWindow()
        let window = try XCTUnwrap(app.window?.window), content = try XCTUnwrap(window.contentView)
        content.layoutSubtreeIfNeeded()
        func click(_ point: NSPoint) throws {
            func event(_ type: NSEvent.EventType) throws -> NSEvent {
                try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            }
            window.postEvent(try event(.leftMouseUp), atStart: false)  // ends the tracking loop that mouse-down starts
            window.sendEvent(try event(.leftMouseDown))
        }
        func center(_ view: NSView) -> NSPoint { view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil) }
        let search = try XCTUnwrap(content.subviews.compactMap { $0 as? NSTextField }.first)
        let shuffle = try XCTUnwrap(content.subviews.first { $0.accessibilityLabel() == "Shuffle" })
        let scroll = try XCTUnwrap(content.subviews.compactMap { $0 as? NSScrollView }.first)
        let row = scroll.convert(NSPoint(x: 100, y: 10), to: nil), below = scroll.convert(NSPoint(x: 100, y: 200), to: nil)
        for (name, point) in [("song", row), ("space under the songs", below), ("button", center(shuffle)), ("background", NSPoint(x: 300, y: 5))] {
            app.window?.focusSearch()
            XCTAssertNotNil(search.currentEditor(), name)
            try click(point)
            XCTAssertNil(search.currentEditor(), "still typing after clicking the \(name)")
            XCTAssertTrue(window.firstResponder is TrackTable, name)
        }
        app.window?.focusSearch()
        try click(center(search))
        XCTAssertNotNil(search.currentEditor(), "clicking the search bar itself keeps typing")
        window.close()
        try await wait("window release") { app.window == nil }
    }

    func testDraggingReordersUpNextOnly() async throws {
        _ = NSApplication.shared
        for i in 1...4 { try makeWAV("\(i).wav") }
        try await scan([music])
        let app = try AppController(libraryPath: library.path)
        app.player.volume = 0; app.player.shuffle = false; app.player.repeatMode = .off
        let ids = try all().map(\.id)
        app.player.addToQueue(ids)
        app.showWindow()
        let window = try XCTUnwrap(app.window), content = try XCTUnwrap(window.window?.contentView)
        let table = try XCTUnwrap(content.subviews.compactMap { $0 as? NSScrollView }.first?.documentView as? NSTableView)
        let drag = FakeDrag([]), session = NSDraggingSession()
        func drop(_ rows: IndexSet, at row: Int, during change: () -> Void = {}) -> Bool {
            window.tableView(table, draggingSession: session, willBeginAt: .zero, forRowIndexes: rows)
            change()
            defer { window.tableView(table, draggingSession: session, endedAt: .zero, operation: .move) }
            return window.tableView(table, validateDrop: drag, proposedRow: row, proposedDropOperation: .above) == .move
                && window.tableView(table, acceptDrop: drag, row: row, dropOperation: .above)
        }
        XCTAssertNil(window.tableView(table, pasteboardWriterForRow: 0), "library songs cannot be dragged")
        XCTAssertFalse(drop([0], at: 2))
        window.showQueue()
        XCTAssertNotNil(window.tableView(table, pasteboardWriterForRow: 0))
        XCTAssertTrue(drop([1, 3], at: 1))
        XCTAssertEqual(app.player.queue.items, [ids[0], ids[1], ids[3], ids[2]])
        XCTAssertEqual(table.selectedRowIndexes, [1, 2])
        XCTAssertEqual(app.browse.selectedQueueRows, [1, 2])
        XCTAssertFalse(drop([1], at: 0) { app.player.clearUpcoming() }, "the dragged songs left the queue")
        XCTAssertEqual(app.player.queue.items, [ids[0]])
        window.window?.close()
        try await wait("window release") { app.window == nil }
    }

    func testWaveformFollowsLoudnessAndClicksLandWhereTheyPoint() async throws {
        _ = NSApplication.shared
        // 20 seconds: silence, then quiet, then loud, then half as loud.
        let path = try makeWAV("a.wav", seconds: 20), url = URL(fileURLWithPath: path)
        var data = try Data(contentsOf: url)
        for i in 0..<160_000 {
            let sample = Int16([0, 2000, 20000, 10000][i / 40_000] * (i % 20 < 10 ? 1 : -1))
            withUnsafeBytes(of: sample.littleEndian) { data.replaceSubrange(44 + i * 2..<46 + i * 2, with: $0) }
        }
        try data.write(to: url)
        let levels = Waveform.read(path)
        XCTAssertEqual(levels.count, Waveform.count)
        for (i, level) in [(50, 0), (150, 0.1), (250, 1), (350, 0.5)] as [(Int, Float)] { XCTAssertEqual(levels[i], level, accuracy: 0.01) }
        let broken = music + "/broken.mp3"
        try Data("garbage".utf8).write(to: URL(fileURLWithPath: broken))
        XCTAssertEqual(Waveform.read(broken), [])

        try await scan([path])
        let app = try AppController(libraryPath: library.path)
        app.player.volume = 0; app.player.shuffle = false; app.player.repeatMode = .off
        app.showWindow()
        let window = try XCTUnwrap(app.window?.window), content = try XCTUnwrap(window.contentView)
        content.layoutSubtreeIfNeeded()
        let slider = try XCTUnwrap(content.subviews.compactMap { $0 as? NSSlider }.first { $0.accessibilityLabel() == "Position" })
        let cell = try XCTUnwrap(slider.cell as? DotSliderCell)
        app.player.play(try all().map(\.id), at: 0)
        try await wait("waveform") { cell.levels == levels }
        app.player.pause()
        let picture = try XCTUnwrap(slider.bitmapImageRepForCachingDisplay(in: slider.bounds))
        slider.cacheDisplay(in: slider.bounds, to: picture)
        func isLit(_ x: Double, fromTop y: Double) -> Bool {
            let scale = Double(picture.pixelsWide) / slider.bounds.width
            return (picture.colorAt(x: Int((x * 4 + 1.6) * scale), y: Int(y * scale))?.brightnessComponent ?? 0) > 0.15
        }
        let height = slider.bounds.height
        XCTAssertTrue(isLit(10, fromTop: height - 2.4), "silence is one dot at the bottom")
        XCTAssertFalse(isLit(10, fromTop: 1.6))
        XCTAssertTrue(isLit((slider.bounds.width / 4 * 0.62).rounded(), fromTop: 1.6), "the loudest part reaches the top")
        for (number, fraction) in [0.01, 0.25, 0.75, 0.97].enumerated() {
            let point = slider.convert(NSPoint(x: slider.bounds.width * fraction, y: slider.bounds.midY), to: nil)
            func event(_ type: NSEvent.EventType) throws -> NSEvent {
                try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: window.windowNumber, context: nil, eventNumber: number + 1, clickCount: 1, pressure: 1))
            }
            // The slider ignores a mouse-up that comes at the same moment as the mouse-down.
            let up = Timer(timeInterval: 0.05, repeats: false) { _ in MainActor.assumeIsolated { if let up = try? event(.leftMouseUp) { window.postEvent(up, atStart: false) } } }
            RunLoop.main.add(up, forMode: .common)
            RunLoop.main.add(up, forMode: .eventTracking)
            window.postEvent(try event(.leftMouseDown), atStart: false)
            // Nothing else delivers events here, because the test never calls NSApplication.run().
            let end = Date(timeIntervalSinceNow: 0.3)
            while let event = NSApp.nextEvent(matching: .any, until: end, inMode: .default, dequeue: true) { NSApp.sendEvent(event) }
// The column under the pointer is half a percent of the song.
            try await wait("a click at \(fraction) lands there") { abs(app.player.elapsed / 20 - fraction) < 0.005 }
        }
        window.close()
        try await wait("window release") { app.window == nil }
    }

    func testFoldersTabBrowsesAndPlaysInFinderOrder() async throws {
        _ = NSApplication.shared
        for name in ["Joji/Nectar", "Joji/BALLADS 1", "Mix 10", "Mix 2", "Empty", "Mix 2x"] {
            try FileManager.default.createDirectory(atPath: music + "/" + name, withIntermediateDirectories: true)
        }
        let names = ["top.wav", "Joji/Nectar/10 b.wav", "Joji/Nectar/2 a.wav", "Joji/BALLADS 1/1.wav", "Joji/single.wav", "Mix 10/x.wav", "Mix 2/y.wav", "Mix 2x/z.wav"]
        for name in names { try makeWAV(name) }
        let outside = folder.appending(path: "loose.wav").path
        try FileManager.default.copyItem(atPath: music + "/top.wav", toPath: outside)
        let app = try AppController(libraryPath: library.path)
        app.player.volume = 0; app.player.shuffle = false; app.player.repeatMode = .off
        app.add([music, outside])
        try await wait("scan") { !app.isImporting }
        app.showWindow()
        let window = try XCTUnwrap(app.window), content = try XCTUnwrap(window.window?.contentView)
        let table = try XCTUnwrap(content.subviews.compactMap { $0 as? NSScrollView }.first?.documentView as? NSTableView)
        func path(_ id: Int64) -> String { app.library.track(id)!.path.replacingOccurrences(of: music + "/", with: "") }
        func rows() -> [String] {
            (0..<table.numberOfRows).map { row in
                let cell = window.tableView(table, viewFor: nil, row: row) as! TrackCell
                return cell.folder.map { "\($0.name)/ \($0.count)" } ?? (cell.track!.path as NSString).lastPathComponent
            }
        }
        func press(_ key: String, on row: Int? = nil, _ modifiers: NSEvent.ModifierFlags = [.function, .numericPad]) throws {
            if let row { table.selectRowIndexes([row], byExtendingSelection: false) }
            table.keyDown(with: try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
                windowNumber: 0, context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: 0)))
        }
        let left = "\u{F702}", right = "\u{F703}"
        window.showFolders()
        XCTAssertEqual(rows(), ["music/ 8", "loose.wav"])
        XCTAssertEqual(table.selectedRowIndexes, [0], "the tab opens with the top row selected")
        try press(right)
        XCTAssertEqual(table.selectedRowIndexes, [0], "so does a folder")
        XCTAssertEqual(app.browse.place.folders, [music + "/Joji"])
        XCTAssertEqual(rows(), ["Joji/ 4", "Mix 2/ 1", "Mix 2x/ 1", "Mix 10/ 1", "top.wav"], "2 comes before 10, and folders without songs are left out")
        for (key, row) in [("p", 0), ("n", 1), ("n", 2), ("n", 3), ("n", 4), ("n", 4), ("p", 3), ("p", 2), ("p", 1), ("p", 0)] {
            try press(key, .control)
            XCTAssertEqual(table.selectedRowIndexes, [row], "Control-\(key) stops at both ends")
        }
        try press("\r")
        XCTAssertEqual(rows(), ["BALLADS 1/ 1", "Nectar/ 2", "single.wav"])
        XCTAssertEqual(app.statusText(shown: 1, folders: 2), "2 folders / 1 track / done / 9 added or updated / 0 unchanged / 0 failed")

        XCTAssertTrue(app.statusText(shown: 0, folders: 1).hasPrefix("1 folder / done"))

        let show = NSMenuItem(title: "", action: #selector(MainWindow.showInFinder), keyEquivalent: "")
        for (row, name) in [(0, "/Joji/BALLADS 1"), (2, "/Joji/single.wav")] {
            table.selectRowIndexes([row], byExtendingSelection: false)
            XCTAssertEqual(window.fileToShow, music + name)
            XCTAssertTrue(window.validateMenuItem(show))
        }
        try FileManager.default.moveItem(atPath: music + "/Joji/single.wav", toPath: music + "/Joji/away")
        XCTAssertFalse(window.validateMenuItem(show), "a missing file cannot be shown")
        try FileManager.default.moveItem(atPath: music + "/Joji/away", toPath: music + "/Joji/single.wav")

        table.deselectAll(nil)
        XCTAssertFalse(window.validateMenuItem(show))
        window.playFolder()
        XCTAssertNil(app.player.track, "nothing selected")
        table.selectRowIndexes([1, 2], byExtendingSelection: false)
        window.addToQueue()
        XCTAssertEqual(app.player.queue.items.map(path), ["Joji/Nectar/2 a.wav", "Joji/Nectar/10 b.wav", "Joji/single.wav"])
        try press("\r", on: 2)
        XCTAssertEqual(app.player.queue.items.map(path), ["Joji/single.wav"], "a song plays with the songs beside it")
        try press(left)
        XCTAssertEqual(app.browse.place.folders, [music + "/Joji"], "going back selects the folder that was open")
        XCTAssertEqual(table.selectedRowIndexes, [0])
        window.playFolder()
        XCTAssertEqual(app.player.queue.items.map(path), ["Joji/BALLADS 1/1.wav", "Joji/Nectar/2 a.wav", "Joji/Nectar/10 b.wav", "Joji/single.wav"])
        app.player.pause()
        XCTAssertEqual(app.songs(under: nil).count, 9)

        try press(left)
        XCTAssertNil(app.browse.folder)
        try press(right)
        table.selectRowIndexes([3], byExtendingSelection: false)
        try press(left)
        try press(right)
        XCTAssertEqual(table.selectedRowIndexes, [3], "a folder opens where it was left")
        window.showLibrary()
        table.selectRowIndexes([1], byExtendingSelection: false)
        window.showFolders()
        XCTAssertEqual(table.selectedRowIndexes, [3], "selecting in Library does not change it")
        try press(right)
        XCTAssertEqual(rows(), ["x.wav"])
        let gone = try XCTUnwrap(app.browse.place.songs.first)
        try FileManager.default.removeItem(atPath: music + "/Mix 10/x.wav")
        try press(left)
        app.rescan()
        try await wait("rescan") { !app.isImporting }
        try app.library.removeTracks([gone])
        window.libraryChanged()
        XCTAssertEqual(rows(), ["Joji/ 4", "Mix 2/ 1", "Mix 2x/ 1", "top.wav"])
        try press(left)
        try press(right)
        XCTAssertEqual(table.selectedRowIndexes, [0], "a remembered folder that is gone falls back to the top row")
        window.showLibrary()
        XCTAssertEqual(table.numberOfRows, 8)
        app.remove(folder: music)
        window.showFolders()
        XCTAssertEqual(rows(), ["loose.wav"], "a removed folder closes")
        window.window?.close()
        try await wait("window release") { app.window == nil }
    }

    func testSearchInTheFoldersTabStaysInTheOpenFolder() async throws {
        _ = NSApplication.shared
        for name in ["Gym/Deep", "Chill"] { try FileManager.default.createDirectory(atPath: music + "/" + name, withIntermediateDirectories: true) }
        for name in ["Gym/10 run.wav", "Gym/2 run.wav", "Gym/walk.wav", "Gym/Deep/run.wav", "Chill/run.wav"] { try makeWAV(name) }
        let outside = folder.appending(path: "run loose.wav").path
        try FileManager.default.copyItem(atPath: music + "/Chill/run.wav", toPath: outside)
        let app = try AppController(libraryPath: library.path)
        app.player.volume = 0; app.player.shuffle = false; app.player.repeatMode = .off
        app.add([music, outside])
        try await wait("scan") { !app.isImporting }
        app.showWindow()
        let window = try XCTUnwrap(app.window), content = try XCTUnwrap(window.window?.contentView)
        let table = try XCTUnwrap(content.subviews.compactMap { $0 as? NSScrollView }.first?.documentView as? NSTableView)
        let search = try XCTUnwrap(content.subviews.compactMap { $0 as? NSTextField }.first)
        let playAll = try XCTUnwrap(content.subviews.compactMap { $0 as? NSButton }.first { $0.title == "PLAY ALL" })
        func path(_ id: Int64) -> String { app.library.track(id)!.path.replacingOccurrences(of: music + "/", with: "") }
        func rows() -> [String] {
            (0..<table.numberOfRows).map { row in
                let cell = window.tableView(table, viewFor: nil, row: row) as! TrackCell
                return cell.folder.map { $0.name + "/" } ?? path(cell.track!.id)
            }
        }
        func type(_ text: String) {
            search.stringValue = text
            window.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        }
        func press(_ key: String) throws {
            table.keyDown(with: try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.function, .numericPad], timestamp: 0,
                windowNumber: 0, context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: 0)))
        }
        type("walk")
        XCTAssertEqual(rows(), ["Gym/walk.wav"], "Library searches everything")

        window.showFolders()
        XCTAssertEqual(search.stringValue, "", "each tab keeps its own search")
        window.focusSearch()
        XCTAssertTrue(app.browse.showsFolders)
        type("run")
        XCTAssertEqual(rows(), ["Chill/run.wav", "Gym/Deep/run.wav", "Gym/2 run.wav", "Gym/10 run.wav", outside], "the top level covers every folder")
        type("")
        window.window?.makeFirstResponder(table)
        table.selectRowIndexes([0], byExtendingSelection: false)
        try press("\u{F703}")
        table.selectRowIndexes([1], byExtendingSelection: false)
        try press("\u{F703}")
        XCTAssertEqual(rows(), ["Deep/", "Gym/2 run.wav", "Gym/10 run.wav", "Gym/walk.wav"])
        XCTAssertEqual(search.placeholderAttributedString?.string, "> search Gym")
        table.selectRowIndexes([3], byExtendingSelection: false)

        type("  ")
        XCTAssertEqual(table.numberOfRows, 4, "nothing to look for yet")
        type("RU")
        XCTAssertEqual(rows(), ["Gym/Deep/run.wav", "Gym/2 run.wav", "Gym/10 run.wav"])
        playAll.performClick(nil)
        XCTAssertEqual(app.player.queue.items.map(path), ["Gym/Deep/run.wav", "Gym/2 run.wav", "Gym/10 run.wav"], "only the songs found")
        app.player.pause()

        window.showLibrary()
        XCTAssertEqual(search.stringValue, "walk")
        XCTAssertEqual(rows(), ["Gym/walk.wav"])
        window.showFolders()
        XCTAssertEqual(table.numberOfRows, 3, "still there")
        try press("\u{F702}")
        XCTAssertEqual(search.stringValue, "")
        XCTAssertEqual(app.browse.folder, music + "/Gym", "going back leaves the search first")
        XCTAssertEqual(table.selectedRowIndexes, [3], "and returns to the same row")
        type("run")
        XCTAssertTrue(window.control(search, textView: NSTextView(), doCommandBy: #selector(NSResponder.cancelOperation(_:))))
        XCTAssertEqual(table.numberOfRows, 4, "Escape clears it too")

        type("run")
        app.remove(folder: music)
        XCTAssertEqual(search.stringValue, "", "a removed folder takes its search with it")
        XCTAssertEqual(rows(), [outside])
        window.showQueue()
        type("loose")
        XCTAssertEqual(app.browse.tab, .library)
        window.window?.close()
        try await wait("window release") { app.window == nil }
    }

    /// When the track started, on the system clock, worked out from its position partway through.
    private func startTime(of player: Player) -> Double {
        while true {
            let before = ProcessInfo.processInfo.systemUptime, elapsed = player.elapsed
            // A pause between the two readings would look like a gap, so read again.
            if ProcessInfo.processInfo.systemUptime - before < 0.002 { return before - elapsed }
        }
    }

    func testTracksJoinWithoutAGap() async throws {
        for i in 1...3 { try makeWAV("\(i).wav", seconds: 1.5) }
        try await scan([music])
        let player = Player(library: library)
        player.volume = 0; player.shuffle = false; player.repeatMode = .off
        let ids = try all().map(\.id)
        player.play(ids, at: 0)
        var starts: [Double] = []
        for id in ids {
            try await wait("track \(id)") { player.track?.id == id && player.elapsed > 0.5 }
            starts.append(startTime(of: player))
        }
        // Loading each track only after the last one ended took 50 to 140 ms.
        XCTAssertEqual(starts[1] - starts[0], 1.5, accuracy: 0.02)
        XCTAssertEqual(starts[2] - starts[1], 1.5, accuracy: 0.02)
        try await wait("end") { !player.isPlaying }
        XCTAssertEqual(player.track?.id, ids[2])
    }

    func testChangesAfterTheNextTrackIsReadyStillCount() async throws {
        for i in 1...4 { try makeWAV("\(i).wav", seconds: 1.5) }
        try await scan([music])
        let player = Player(library: library)
        player.volume = 0; player.shuffle = false; player.repeatMode = .off
        let ids = try all().map(\.id)
        func plays(_ id: Int64, after change: () -> Void) async throws {
            player.play([ids[0], ids[1]], at: 0)
            try await wait("audio") { player.elapsed > 0.5 }
            change()
            let before = startTime(of: player)
            try await wait("next track") { player.isPlaying && self.startTime(of: player) > before + 1 }
            try await wait("track \(id)") { player.track?.id == id && player.elapsed > 0.2 }
        }
        try await plays(ids[2]) { player.playNext([ids[2]]) }
        try await plays(ids[3]) { player.addToQueue([ids[3]]); player.removeFromQueue([1]) }
        try await plays(ids[2]) { player.addToQueue([ids[2]]); player.moveInQueue([2], to: 1) }
        try await plays(ids[0]) { player.repeatMode = .one }
        player.repeatMode = .off
        try await plays(ids[0]) { player.repeatMode = .all; player.clearUpcoming() }
        player.repeatMode = .off
        player.play([ids[0], ids[1]], at: 0)
        try await wait("audio") { player.elapsed > 0.5 }
        player.clearUpcoming()
        try await wait("stop") { !player.isPlaying }
        XCTAssertEqual(player.track?.id, ids[0])
    }

    func testEveryAdvertisedFormatImportsAndPlays() async throws {
        let wav = try makeWAV("source.wav", seconds: 3)
        for (name, args) in [("aac.m4a", ["-f", "m4af", "-d", "aac"]), ("alac.m4a", ["-f", "m4af", "-d", "alac"]),
                             ("x.flac", ["-f", "flac", "-d", "flac"]), ("x.aiff", ["-f", "AIFF", "-d", "BEI16"])] {
            let process = try Process.run(URL(fileURLWithPath: "/usr/bin/afconvert"), arguments: args + [wav, music + "/" + name])
            process.waitUntilExit()
        }
        try await scan([music])
        let tracks = try all()
        XCTAssertEqual(tracks.count, 5)
        let player = Player(library: library)
        player.volume = 0; player.shuffle = false; player.repeatMode = .off
        for track in tracks {
            player.play([track.id], at: 0)
            try await wait(track.title) { player.elapsed > 0.1 }
            XCTAssertNil(player.errors[track.id], track.title)
            let labels = ["aac": "AAC", "alac": "ALAC 16/8", "x": track.path.hasSuffix("flac") ? "FLAC 16/8" : "AIFF 16/8", "source": "WAV 16/8"]
            XCTAssertTrue(player.quality?.hasPrefix(try XCTUnwrap(labels[track.title])) == true, "\(track.title): \(player.quality ?? "none")")
        }
        player.pause()
    }

    /// Set SNAPSHOT_DIR to save pictures of the window.
    func testWindowRendersAndIsReleasedOnClose() async throws {
        _ = NSApplication.shared
        let songs = [("WANTED U", "Joji", "BALLADS 1"), ("SLOW DANCING IN THE DARK", "Joji", "BALLADS 1"), ("Doja", "Central Cee", "Doja"),
                     ("聞きましょう", "国際交流基金", "いろどり"), ("봄날", "방탄소년단", "You Never Walk Alone"), ("The Absence of Adepti", "Yu-Peng Chen", "Jade Moon Upon a Sea of Clouds")]
        let file = try makeWAV("a.wav", seconds: 214)
        let app = try AppController(libraryPath: library.path)
        func snapshot(_ name: String) throws {
            guard let directory = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"], let view = app.window?.window?.contentView else { return }
            view.layoutSubtreeIfNeeded()
            let image = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width) * 2, pixelsHigh: Int(view.bounds.height) * 2,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            image.size = view.bounds.size
            view.cacheDisplay(in: view.bounds, to: image)
            try XCTUnwrap(image.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: "\(directory)/\(name).png"))
        }
        app.showWindow()
        try snapshot("empty")
        for i in 0..<30 {
            let s = songs[i % songs.count], path = i < 6 ? "\(music)/\(i).wav" : "\(music)/missing\(i).wav"
            if i < 6 { try FileManager.default.linkItem(atPath: file, toPath: path) }
            try app.library.db.run("INSERT INTO tracks(path,title,artist,album,disc,number,duration,size,mtime,available) VALUES(?,?,?,?,0,?,214,1,1,?)", [path, s.0, s.1, s.2, i, i == 29 ? 0 : 1])
        }
        app.library.invalidate()
        app.window?.libraryChanged()
        app.player.volume = 0; app.player.shuffle = true; app.player.repeatMode = .off
        let ids = try app.library.ids(matching: "", sort: .artist)
        for (name, i) in [("latin", 2), ("japanese", 4), ("korean", 5)] {
            app.player.play(ids, at: try XCTUnwrap(ids.firstIndex(of: Int64(i))))
            try await wait(name) { app.player.elapsed > 0.1 }
            app.player.seek(to: 80)
            try await wait("seek") { app.player.elapsed >= 80 }
            app.window?.refresh()
            try snapshot(name)
            app.window?.cycleRepeat()
        }
        XCTAssertEqual(app.player.repeatMode, .off, "three presses go all the way round")
        app.window?.showQueue()
        try snapshot("queue")
        func cells(_ view: NSView) -> [TrackCell] { (view as? TrackCell).map { [$0] } ?? view.subviews.flatMap(cells) }
        let content = try XCTUnwrap(app.window?.window?.contentView)
        XCTAssertEqual(try XCTUnwrap(cells(content).first).frame.width, content.bounds.width, "rows must line up with the headers")

        weak var closed = app.window
        for _ in 0..<50 {
            app.window?.window?.close()
            try await wait("window release") { app.window == nil }
            app.showWindow()
        }
        XCTAssertTrue(app.browse.showsQueue)
        app.window?.window?.close()
        try await wait("first window freed") { closed == nil }
        XCTAssertTrue(app.player.isPlaying)
        app.player.pause()
    }
}
