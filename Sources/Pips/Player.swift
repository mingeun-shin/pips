import AVFoundation
import CoreAudio
import MediaPlayer

enum RepeatMode: String, CaseIterable {
    case off, all, one
}

/// Plays one item and keeps the next one ready behind it, so tracks join without a gap. Knows nothing about windows.
@MainActor
final class Player {
    private let av = AVQueuePlayer()
    /// The item being heard. AVQueuePlayer moves on slightly before it says so, so this is tracked here.
    private var item: AVPlayerItem?
    /// The item waiting behind the current one, and the queue as it will be once that item starts.
    private var upcoming: (item: AVPlayerItem, queue: Queue)?
    private let library: Library
    private var statusObserver: NSKeyValueObservation?
    private var endObservers: [NSObjectProtocol] = []
    private var outputDevice = Player.defaultOutput()
    private(set) var queue = Queue()
    private(set) var track: Track?
    private(set) var quality: String?
    private(set) var isPlaying = false
    private(set) var errors: [Int64: String] = [:]
    private var reachedEnd = false
    /// Where a restored track will start. Its file stays closed until the listener presses Play.
    private var startAt = 0.0
    /// The latest seek, until it finishes. The player still reports the old time meanwhile.
    private var pendingSeek: CMTime?
    private var failuresInARow = 0
    var onChange: () -> Void = {}

    var shuffle = UserDefaults.standard.bool(forKey: "shuffle") {
        didSet {
            UserDefaults.standard.set(shuffle, forKey: "shuffle")
            queue.setShuffled(shuffle)
            saveQuietly()
            prepareNext()
            changed()
        }
    }

    var repeatMode = RepeatMode(rawValue: UserDefaults.standard.string(forKey: "repeat") ?? "") ?? .off {
        didSet {
            UserDefaults.standard.set(repeatMode.rawValue, forKey: "repeat")
            prepareNext()
            changed()
        }
    }

    var canGoNext: Bool { queue.hasNext || (repeatMode == .all && queue.current != nil) }

    var volume: Float {
        get { av.volume }
        set {
            av.volume = min(max(newValue, 0), 1)
            UserDefaults.standard.set(av.volume, forKey: "volume")
            onChange()
        }
    }

    var elapsed: Double {
        guard let item else { return startAt }
        let seconds = (pendingSeek ?? item.currentTime()).seconds
        return track != nil && seconds.isFinite ? max(seconds, 0) : 0
    }

    /// Prefers the opened file's own duration over the estimate stored at import.
    var duration: Double {
        if let seconds = item?.duration.seconds, seconds.isFinite, seconds > 0 { return seconds }
        return track?.duration ?? 0
    }

    init(library: Library) {
        self.library = library
        av.volume = UserDefaults.standard.object(forKey: "volume") as? Float ?? 0.8
        av.automaticallyWaitsToMinimizeStalling = false
        av.allowsExternalPlayback = false
        installMediaCommands()
        watchOutputDevice()
        restore()
        let timer = Timer.scheduledTimer(withTimeInterval: PlayerDefaults.savePlaceEvery, repeats: true) { [weak self] timer in
            guard let self else { return timer.invalidate() }
            MainActor.assumeIsolated { if self.isPlaying { self.saveQuietly() } }
        }
        timer.tolerance = 5
    }

    // MARK: Saved queue

    private struct Saved: Codable {
        var queue: Queue
        var position: Double
    }

    /// The queue as it is on disk. A large queue is written only when it changes, because that takes memory.
    private var savedQueue: Queue?

    func save() throws {
        var saved = Saved(queue: queue, position: elapsed)
        if reachedEnd {
            saved.queue.restart()
            saved.position = 0
        }
        if let track = saved.queue.current, let savedQueue, saved.queue.hasSameOrder(as: savedQueue) {
            return try library.savePlace(cursor: saved.queue.cursor, track: track, position: saved.position)
        }
        try library.savePlayback(String(decoding: JSONEncoder().encode(saved), as: UTF8.self))
        savedQueue = saved.queue
    }

    func saveQuietly() {
        do { try save() } catch { NSLog("Pips could not save the queue: %@", error.localizedDescription) }
    }

    /// Comes back paused. An unreadable queue is ignored, because it must never stop the app from opening.
    private func restore() {
        guard let state = try? library.savedPlayback(), let saved = try? JSONDecoder().decode(Saved.self, from: Data(state.utf8)),
              saved.queue.isValid else { return }
        queue = saved.queue
        savedQueue = queue
        startAt = saved.position
        // The track check ignores a place left over from another queue, such as one saved by an older version.
        if let place = try? library.savedPlace(), queue.items.indices.contains(place.cursor), queue.items[place.cursor] == place.track {
            queue.jump(to: place.cursor)
            startAt = place.position
        }
        track = queue.current.flatMap(library.track)
    }

    // MARK: Transport

    func play(_ ids: [Int64], at index: Int) {
        guard ids.indices.contains(index) else { return }
        queue.play(ids, at: index, shuffled: shuffle)
        load()
    }

    func jump(to index: Int) {
        queue.jump(to: index)
        load()
    }

    func toggle() { isPlaying ? pause() : resume() }

    func resume() {
        guard queue.current != nil else { return }
        if reachedEnd { queue.restart() }
        if reachedEnd || item == nil { return load(at: startAt) }
        isPlaying = true
        av.play()
        changed()
    }

    func pause() {
        isPlaying = false
        av.pause()
        saveQuietly()
        changed()
    }

    func next() { if advance() { load() } }

    private func advance() -> Bool {
        guard canGoNext else { return false }
        queue = following()
        return true
    }

    private func following() -> Queue {
        var next = queue
        if !next.advance() { next.startNextLap() }
        return next
    }

    func previous() {
        if elapsed <= PlayerDefaults.previousRestartsAfter, queue.goBack() { load() } else { seek(to: 0) }
    }

    func seek(to seconds: Double) {
        guard track != nil else { return }
        reachedEnd = false
        let target = min(max(seconds, 0), duration)
        guard item != nil else {
            startAt = target
            return changed()
        }
        let time = CMTime(seconds: target, preferredTimescale: 600)
        pendingSeek = time
        av.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self else { return }
                if self.pendingSeek == time { self.pendingSeek = nil }
                self.changed()
            }
        }
    }

    // MARK: Queue edits

    func playNext(_ ids: [Int64]) { queue.playNext(ids); queueEdited() }
    func addToQueue(_ ids: [Int64]) { queue.append(ids); queueEdited() }
    func removeFromQueue(_ rows: IndexSet) { queue.remove(rows); queueEdited() }
    func moveInQueue(_ rows: IndexSet, to row: Int) { queue.move(rows, to: row); queueEdited() }
    func clearUpcoming() { queue.clearUpcoming(); queueEdited() }

    /// For tracks that left the library. If one of them is current, playback stops and the next track left waits, paused.
    func forget(_ ids: Set<Int64>) {
        let losesCurrent = queue.current.map(ids.contains) ?? false
        queue.removeAll(ids)
        errors = errors.filter { !ids.contains($0.key) }
        if losesCurrent {
            unload()
            reachedEnd = false
            isPlaying = false
            track = queue.current.flatMap(library.track)
        }
        queueEdited()
    }

    private func queueEdited() {
        queue.setShuffled(shuffle)
        saveQuietly()
        prepareNext()
        changed()
    }

    // MARK: Loading

    private func load(at start: Double = 0, afterFailure: Bool = false) {
        guard let id = queue.current else { return }
        if !afterFailure { failuresInARow = 0 }
        unload()
        reachedEnd = false
        isPlaying = true
        track = library.track(id)
        guard let track, FileManager.default.fileExists(atPath: track.path) else {
            return fail("file not found")
        }
        let item = AVPlayerItem(url: URL(fileURLWithPath: track.path))
        av.insert(item, after: nil)
        started(item)
        // A restored song is already saved with its position, which the player does not know until the seek finishes.
        if start > 0 { seek(to: start) } else { saveQuietly() }
        av.play()
        changed()
    }

    private func unload() {
        startAt = 0
        detach()
        item = nil
        upcoming = nil
        quality = nil
        av.removeAllItems()
    }

    private func started(_ item: AVPlayerItem) {
        self.item = item
        pendingSeek = nil
        av.actionAtItemEnd = .pause
        guard let track else { return }
        errors[track.id] = nil
        quality = Importer.readQuality(track.path)
        // Each callback checks its item, so a late one from a skipped track is ignored.
        statusObserver = item.observe(\.status, options: .initial) { [weak self] item, _ in
            DispatchQueue.main.async {
                guard let self, item === self.item else { return }
                switch item.status {
                case .failed: self.fail(item.error?.localizedDescription ?? "cannot be played")
                case .readyToPlay:
                    self.prepareNext()
                    self.changed()
                default: break
                }
            }
        }
        let center = NotificationCenter.default
        endObservers = [
            center.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak self, weak item] _ in
                MainActor.assumeIsolated { if let self, let item, item === self.item { self.finished() } }
            },
            center.addObserver(forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: item, queue: .main) { [weak self, weak item] _ in
                MainActor.assumeIsolated { if let self, let item, item === self.item { self.fail("stopped unexpectedly") } }
            },
        ]
    }

    /// Call whenever what comes next may have changed. A missing file is left for load() to report when its turn comes.
    private func prepareNext() {
        if let old = upcoming { av.remove(old.item) }
        upcoming = nil
        av.actionAtItemEnd = .pause
        guard let item, item.status == .readyToPlay, !reachedEnd, repeatMode == .one || canGoNext else { return }
        let next = repeatMode == .one ? queue : following()
        guard let path = next.current.flatMap(library.track)?.path, FileManager.default.fileExists(atPath: path) else { return }
        let nextItem = AVPlayerItem(url: URL(fileURLWithPath: path))
        guard av.canInsert(nextItem, after: item) else { return }
        av.insert(nextItem, after: item)
        av.actionAtItemEnd = .advance
        upcoming = (nextItem, next)
    }

    private func detach() {
        statusObserver = nil
        endObservers.forEach(NotificationCenter.default.removeObserver)
        endObservers = []
    }

    private func finished() {
        guard let next = upcoming, next.item.status != .failed else {
            if repeatMode == .one || advance() { load() } else { stop() }
            return
        }
        // The next item is already playing, so only the bookkeeping has to catch up.
        detach()
        upcoming = nil
        failuresInARow = 0
        queue = next.queue
        track = queue.current.flatMap(library.track)
        started(next.item)
        saveQuietly()
        changed()
    }

    private func stop() {
        reachedEnd = true
        pause()
    }

    private func fail(_ reason: String) {
        guard let id = queue.current else { return }
        errors[id] = reason
        detach()
        failuresInARow += 1
        // Two laps of failures, because reshuffling can put the only playable track last in the second one.
        guard canGoNext, failuresInARow < queue.items.count * 2 else { return stop() }
        changed()
        // Next run-loop turn, so a long run of missing files cannot overflow the stack or freeze the window.
        DispatchQueue.main.async { [self] in
            if queue.current == id, isPlaying, advance() { load(afterFailure: true) }
        }
    }

    // MARK: System integration

    private func changed() {
        publishNowPlaying()
        onChange()
    }

    private func publishNowPlaying() {
        let center = MPNowPlayingInfoCenter.default()
        guard let track else {
            center.nowPlayingInfo = nil
            center.playbackState = .stopped
            return
        }
        center.nowPlayingInfo = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artist,
            MPMediaItemPropertyAlbumTitle: track.album,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: elapsed,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
        ]
        center.playbackState = isPlaying ? .playing : .paused
        MPRemoteCommandCenter.shared().nextTrackCommand.isEnabled = canGoNext
    }

    private func installMediaCommands() {
        let center = MPRemoteCommandCenter.shared()
        func on(_ command: MPRemoteCommand, _ action: @escaping @MainActor (Player, MPRemoteCommandEvent) -> Void) {
            command.addTarget { [weak self] event in
                DispatchQueue.main.async { if let self { action(self, event) } }
                return .success
            }
        }
        on(center.playCommand) { player, _ in player.resume() }
        on(center.pauseCommand) { player, _ in player.pause() }
        on(center.togglePlayPauseCommand) { player, _ in player.toggle() }
        on(center.nextTrackCommand) { player, _ in player.next() }
        on(center.previousTrackCommand) { player, _ in player.previous() }
        on(center.changePlaybackPositionCommand) { player, event in
            if let event = event as? MPChangePlaybackPositionCommandEvent { player.seek(to: event.positionTime) }
        }
    }

    // MARK: Output device

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    private static func read(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32? {
        var address = address(selector), value: UInt32 = 0, size: UInt32 = 4
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : nil
    }

    private static func defaultOutput() -> AudioObjectID {
        read(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice) ?? 0
    }

    /// Pause when the device in use vanishes. Switching outputs on purpose leaves the old one alive and keeps playing.
    private func watchOutputDevice() {
        var address = Self.address(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main) { [weak self] _, _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let wasLost = Self.read(self.outputDevice, kAudioDevicePropertyDeviceIsAlive) != 1
                self.outputDevice = Self.defaultOutput()
                if wasLost && self.isPlaying { self.pause() }
            }
        }
    }
}
