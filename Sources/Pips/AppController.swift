import AppKit

@MainActor
final class AppController: NSObject, NSApplicationDelegate, NSMenuItemValidation, NSMenuDelegate {
    let library: Library
    let player: Player
    var browse = BrowseState()
    private(set) var window: MainWindow?
    private var importTask: Task<Void, Never>?
    var isImporting: Bool { importTask != nil }
    private var importProgress: Importer.Progress?
    private var message: String?
    private(set) var failures: [String] = []
    private var offline: [String] = []
    private var lastReload = Date.distantPast
    /// Songs added or updated by this scan that the list already shows.
    private var changesShown = 0

    init(libraryPath: String) throws {
        library = try Library(path: libraryPath)
        player = Player(library: library)
        super.init()
        player.onChange = { [weak self] in self?.window?.refresh() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = mainMenu()
        checkSources(thenRescan: true)
        showWindow()
        NSApp.activate()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { showWindow() }
        return false
    }

    /// Waits for the import to finish the batch it is writing before quitting.
    func applicationShouldTerminate(_ app: NSApplication) -> NSApplication.TerminateReply {
        player.pause()  // also saves the queue
        guard let importTask else { return .terminateNow }
        importTask.cancel()
        Task { await importTask.value; app.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }

    @objc func showWindow() {
        if window == nil { window = MainWindow(app: self) }
        window?.showWindow(nil)
        window?.window?.deminiaturize(nil)
    }

    func windowClosed() { DispatchQueue.main.async { self.window = nil } }

    // MARK: Library

    var libraryIsEmpty: Bool { browse.query.isEmpty && visibleTracks().isEmpty }

    func visibleTracks() -> [Int64] {
        do { return try library.ids(matching: browse.query, sort: browse.sort) } catch {
            message = error.localizedDescription
            return []
        }
    }

    /// What the Folders tab shows: the open folder, or the songs found in it and its subfolders. Goes back to the top if the open folder is no longer in the library.
    func openFolder() -> (folders: [Folder], songs: [Int64]) {
        do {
            if let folder = browse.folder, try !library.sources().contains(where: { folder == $0 || folder.hasPrefix($0 + "/") }) {
                browse.folder = nil
                browse.folderQuery = ""
            }
            if browse.searchesFolder { return ([], try library.songs(in: browse.folder, includingSubfolders: true, matching: browse.folderQuery)) }
            return (try library.folders(in: browse.folder), try library.songs(in: browse.folder, includingSubfolders: false))
        } catch {
            message = error.localizedDescription
            return ([], [])
        }
    }

    /// Every song in a folder and its subfolders.
    func songs(under folder: String?) -> [Int64] {
        do { return try library.songs(in: folder, includingSubfolders: true) } catch {
            report(error)
            return []
        }
    }

    /// The folder that contains this one, or nil at an added folder or one that has left the library.
    func parent(of folder: String) -> String? {
        let parent = (folder as NSString).deletingLastPathComponent
        let sources = (try? library.sources()) ?? []
        return !sources.contains(folder) && sources.contains { parent == $0 || parent.hasPrefix($0 + "/") } ? parent : nil
    }

    func isOffline(_ path: String) -> Bool { offline.contains { path == $0 || path.hasPrefix($0 + "/") } }

    /// Off the main thread because a sleeping or missing network drive can block.
    private func checkSources(thenRescan: Bool = false) {
        let sources = (try? library.sources()) ?? []
        Task.detached {
            let missing = sources.filter { !FileManager.default.fileExists(atPath: $0) }
            await MainActor.run {
                self.offline = missing
                self.window?.refresh()
                guard thenRescan else { return }
                let paths = sources.filter { !missing.contains($0) } + ((try? self.library.looseFiles()) ?? [])
                if !paths.isEmpty { self.startImport(paths, quietly: true) }
            }
        }
    }

    @objc func addFolder() { choose(folders: true) { self.add($0) } }
    @objc func addFiles() { choose(folders: false) { self.add($0) } }

    private func choose(folders: Bool, message: String? = nil, then action: @escaping ([String]) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = folders
        panel.canChooseFiles = !folders
        panel.allowsMultipleSelection = message == nil
        if !folders { panel.allowedContentTypes = [.audio] }
        if let message { panel.message = message }
        if panel.runModal() == .OK { action(panel.urls.map { Importer.canonical($0.path) }) }
    }

    func add(_ paths: [String]) {
        do {
            for path in paths {
                var isFolder: ObjCBool = false
                if FileManager.default.fileExists(atPath: path, isDirectory: &isFolder), isFolder.boolValue { try library.addSource(path) }
            }
            startImport(paths)
        } catch { report(error) }
    }

    @objc func rescan() {
        do { startImport(try library.sources().filter { FileManager.default.fileExists(atPath: $0) } + library.looseFiles()) } catch { report(error) }
    }

    @objc func locate() {
        guard let old = offline.first else { return }
        choose(folders: true, message: "Where is “\((old as NSString).lastPathComponent)” now?") { paths in
            do {
                try self.library.relink(old, to: paths[0])
                self.startImport(paths)
            } catch { self.report(error) }
        }
    }

    /// Fills the Remove Folder menu each time it opens.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for folder in (try? library.sources()) ?? [] {
            let item = menu.addItem(withTitle: (folder as NSString).abbreviatingWithTildeInPath, action: #selector(confirmRemoval(_:)), keyEquivalent: "")
            item.representedObject = folder
        }
        if menu.items.isEmpty { menu.addItem(withTitle: "No Folders Added", action: nil, keyEquivalent: "") }
    }

    @objc private func confirmRemoval(_ item: NSMenuItem) {
        guard let folder = item.representedObject as? String else { return }
        let alert = NSAlert()
        alert.messageText = "Remove “\((folder as NSString).lastPathComponent)” from Pips?"
        alert.informativeText = "Its songs leave the library and the queue. The files in \((folder as NSString).abbreviatingWithTildeInPath) stay where they are."
        alert.addButton(withTitle: "Remove")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn { remove(folder: folder) }
    }

    func remove(folder: String) {
        guard !isImporting else { return }
        do {
            let ids = try library.removeSource(folder)
            offline.removeAll { $0 == folder }
            try forget(ids, "removed \((folder as NSString).lastPathComponent) / files not touched")
        } catch { report(error) }
    }

    /// Only songs added one by one can go, because the next rescan would bring back a song from an added folder.
    func removable(_ ids: [Int64]) -> Set<Int64> { isImporting ? [] : ((try? library.looseTracks()) ?? []).intersection(ids) }

    func removeSongs(_ ids: [Int64]) {
        let songs = removable(ids)
        var detail = songs.count == 1 ? "It leaves the library and the queue. The file stays where it is." : "They leave the library and the queue. The files stay where they are."
        if songs.count < ids.count { detail += " Selected songs that belong to an added folder are kept." }
        confirmRemoval(of: songs, detail)
    }

    @objc func removeMissing() {
        do {
            let songs = try library.missingTracks()
            if songs.isEmpty {
                message = "no missing songs / rescan after you move or delete files"
                window?.refresh()
            }
            confirmRemoval(of: songs, "Pips can no longer find \(songs.count == 1 ? "its file" : "their files"). \(songs.count == 1 ? "It leaves" : "They leave") the library and the queue.")
        } catch { report(error) }
    }

    private func confirmRemoval(of songs: Set<Int64>, _ detail: String) {
        guard let first = songs.first else { return }
        let alert = NSAlert()
        alert.messageText = songs.count == 1 ? "Remove “\(library.track(first)?.title ?? "")” from Pips?" : "Remove \(songs.count) songs from Pips?"
        alert.informativeText = detail
        alert.addButton(withTitle: "Remove")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            try library.removeTracks(songs)
            try forget(songs, "removed \(songs.count) song\(songs.count == 1 ? "" : "s") / files not touched")
        } catch { report(error) }
    }

    private func forget(_ ids: Set<Int64>, _ message: String) throws {
        failures = []
        self.message = message
        browse.selectedTracks.subtract(ids)
        for folder in browse.places.keys { browse.places[folder]?.songs.subtract(ids) }
        browse.selectedQueueRows = []
        player.forget(ids)
        window?.libraryChanged()
        // Replaces the queue saved at the last quit, which may still hold the removed IDs.
        try player.save()
    }

    /// A quiet import says nothing at the end unless it added or updated songs.
    private func startImport(_ paths: [String], quietly: Bool = false) {
        guard importTask == nil else { return }
        importProgress = .init()
        changesShown = 0
        message = nil
        failures = []
        let databasePath = library.path
        importTask = Task.detached(priority: .utility) {
            let result: Result<Importer.Progress, Error>
            do {
                var importer = try Importer(databasePath: databasePath) { progress in
                    DispatchQueue.main.async { self.importAdvanced(progress) }
                }
                result = .success(try await importer.run(paths))
            } catch { result = .failure(error) }
            let cancelled = Task.isCancelled
            await MainActor.run { self.importFinished(result, cancelled: cancelled, quietly: quietly) }
        }
        window?.refresh()
    }

    private func importAdvanced(_ progress: Importer.Progress) {
        guard importTask != nil else { return }
        importProgress = progress
        // Re-reading a large library after every batch would slow browsing, so once a second is enough.
        guard Date().timeIntervalSince(lastReload) > 1 else { return }
        lastReload = Date()
        guard progress.imported > changesShown else { window?.refresh(); return }
        changesShown = progress.imported
        library.invalidate()
        window?.libraryChanged()
    }

    private func importFinished(_ result: Result<Importer.Progress, Error>, cancelled: Bool, quietly: Bool) {
        importTask = nil
        importProgress = nil
        switch result {
        case .success(let p) where quietly && p.imported == 0: break
        case .success(let p):
            failures = p.failures
            message = "\(cancelled ? "cancelled" : "done") / \(p.imported) added or updated / \(p.unchanged) unchanged / \(p.failed) failed\(p.failed > 0 ? " (hover to see)" : "")"
        case .failure(let error): message = "import stopped: \(error.localizedDescription)"
        }
        library.invalidate()
        window?.libraryChanged()
        checkSources()
    }

    private func report(_ error: Error) {
        message = error.localizedDescription
        window?.refresh()
    }

    // MARK: Status line

    func statusText(shown: Int, folders: Int = 0) -> String {
        if let p = importProgress { return "scanning / \(p.imported) added / \(p.unchanged) unchanged / \(p.failed) failed / click to cancel" }
        if let folder = offline.first { return "! folder offline: \(folder) / click to locate" }
        let songs = "\(shown) track\(shown == 1 ? "" : "s")"
        let count = folders == 0 ? songs : "\(folders) folder\(folders == 1 ? "" : "s")" + (shown == 0 ? "" : " / \(songs)")
        return message.map { "\(count) / \($0)" } ?? count
    }

    @objc func statusClicked() {
        if let importTask { importTask.cancel() } else if !offline.isEmpty { locate() }
    }

    @objc func volumeUp() { player.volume += PlayerDefaults.volumeStep }
    @objc func volumeDown() { player.volume -= PlayerDefaults.volumeStep }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(addFolder), #selector(addFiles), #selector(rescan), #selector(confirmRemoval(_:)), #selector(removeMissing): return importTask == nil
        case #selector(locate): return importTask == nil && !offline.isEmpty
        case #selector(volumeUp), #selector(volumeDown): return !(window?.window?.firstResponder is NSTextView)
        default: return true
        }
    }

    // MARK: Menu bar

    func mainMenu() -> NSMenu {
        let bar = NSMenu()
        func menu(_ title: String, _ items: [(String, Selector, String)?]) {
            let menu = NSMenu(title: title)
            for item in items {
                if let item { menu.addItem(withTitle: item.0, action: item.1, keyEquivalent: item.2) } else { menu.addItem(.separator()) }
            }
            bar.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = menu
        }
        let left = "\u{F702}", right = "\u{F703}", up = "\u{F700}", down = "\u{F701}"
        menu("Pips", [("About Pips", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), ""), nil,
                              ("Hide Pips", #selector(NSApplication.hide(_:)), "h"), nil,
                              ("Quit Pips", #selector(NSApplication.terminate(_:)), "q")])
        menu("File", [("Add Folder…", #selector(addFolder), "o"), ("Add Files…", #selector(addFiles), "O"), nil,
                      ("Rescan", #selector(rescan), "r"), ("Locate Offline Folder…", #selector(locate), ""), nil,
                      ("Close Window", #selector(NSWindow.performClose(_:)), "w")])
        let folders = NSMenu(title: "Remove Folder")
        folders.delegate = self
        let file = bar.items.last!.submenu!
        file.insertItem(withTitle: "Remove Folder", action: nil, keyEquivalent: "", at: file.indexOfItem(withTitle: "Locate Offline Folder…") + 1).submenu = folders
        file.insertItem(withTitle: "Remove from Library…", action: #selector(MainWindow.removeFromLibrary), keyEquivalent: "", at: file.indexOfItem(withTitle: "Remove Folder") + 1)
        file.insertItem(withTitle: "Remove Missing Songs…", action: #selector(removeMissing), keyEquivalent: "", at: file.indexOfItem(withTitle: "Remove from Library…") + 1)
        menu("Edit", [("Undo", Selector(("undo:")), "z"), ("Redo", Selector(("redo:")), "Z"), nil, ("Cut", #selector(NSText.cut(_:)), "x"),
                      ("Copy", #selector(NSText.copy(_:)), "c"), ("Paste", #selector(NSText.paste(_:)), "v"),
                      ("Select All", #selector(NSText.selectAll(_:)), "a"), nil, ("Find", #selector(MainWindow.focusSearch), "f")])
        menu("Playback", [("Play or Pause", #selector(MainWindow.togglePlay), "p"), ("Next", #selector(MainWindow.nextTrack), right),
                          ("Previous", #selector(MainWindow.previousTrack), left), ("Shuffle", #selector(MainWindow.toggleShuffle), "s"),
                          ("Repeat", #selector(MainWindow.cycleRepeat), "R"), nil,
                          ("Volume Up", #selector(volumeUp), up), ("Volume Down", #selector(volumeDown), down), nil,
                          ("Play Folder", #selector(MainWindow.playFolder), ""), ("Play Next", #selector(MainWindow.playNext), "\r"), ("Add to Queue", #selector(MainWindow.addToQueue), "e"),
                          ("Remove from Queue", #selector(MainWindow.removeFromQueue), ""), ("Clear Upcoming", #selector(MainWindow.clearUpcoming), "")])
        menu("Window", [("Library", #selector(MainWindow.showLibrary), "1"), ("Up Next", #selector(MainWindow.showQueue), "2"), ("Folders", #selector(MainWindow.showFolders), "3"), nil,
                        ("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"), ("Show Player", #selector(showWindow), "0")])
        return bar
    }
}
