import AppKit

/// What the listener was looking at. Outlives the window so closing it loses nothing.
struct BrowseState {
    enum Tab { case library, queue, folders }
    var tab = Tab.library
    var showsQueue: Bool { tab == .queue }
    var showsFolders: Bool { tab == .folders }
    /// The open folder in the Folders tab. nil shows the added folders.
    var folder: String?
    /// Where the listener was in each folder they opened, until Pips quits. The top has an empty path.
    var places: [String: Place] = [:]
    struct Place {
        var folders: Set<String> = []
        var songs: Set<Int64> = []
        var scroll: CGFloat = 0
    }
    var place: Place {
        get { places[placeKey] ?? Place() }
        set { places[placeKey] = newValue }
    }
    /// Search results keep their own place, so clearing the search returns to the folder as it was.
    private var placeKey: String { searchesFolder ? "search" : folder ?? "" }
    var query = ""
    /// Searches the open folder. Kept apart from the Library search.
    var folderQuery = ""
    var searchesFolder: Bool { showsFolders && Library.match(folderQuery) != nil }
    var searchText: String {
        get { showsFolders ? folderQuery : query }
        set { if showsFolders { folderQuery = newValue } else { query = newValue } }
    }
    var sort = Sort(rawValue: UserDefaults.standard.string(forKey: "sort") ?? "") ?? .artist
    var selectedTracks: Set<Int64> = []
    var selectedQueueRows = IndexSet()
    var scroll: [Tab: CGFloat] = [:]
}

final class TrackCell: NSView {
    var track: Track?
    /// Set instead of a track for a folder row.
    var folder: Folder?
    /// Where an added folder is, because two can have the same name.
    var location = ""
    var note: String?
    var isCurrent = false
    var isPlayed = false
    override var isFlipped: Bool { true }

    static func columns(_ width: CGFloat) -> (title: NSRect, artist: NSRect, album: NSRect, time: NSRect) {
        let left = PlayerDefaults.margin + 16, timeWidth: CGFloat = 60, gap: CGFloat = 16
        let space = width - left - timeWidth - PlayerDefaults.margin - gap
        let title = space * 0.44, artist = space * 0.26
        return (NSRect(x: left, y: 0, width: title - gap, height: 0), NSRect(x: left + title, y: 0, width: artist - gap, height: 0),
                NSRect(x: left + title + artist, y: 0, width: space - title - artist - gap, height: 0),
                NSRect(x: width - PlayerDefaults.margin - timeWidth, y: 0, width: timeWidth, height: 0))
    }

    override func draw(_ dirtyRect: NSRect) {
        let columns = Self.columns(bounds.width)
        if isCurrent {
            PlayerDefaults.accent.setFill()
            NSBezierPath(ovalIn: NSRect(x: PlayerDefaults.margin, y: bounds.midY - 3, width: 6, height: 6)).fill()
        }
        if let folder {
            draw(folder.name + "/", columns.title, note != nil ? PlayerDefaults.dim : PlayerDefaults.bright)
            draw(note.map { "! " + $0 } ?? songs(folder), columns.artist, note != nil ? PlayerDefaults.text : PlayerDefaults.dim)
            draw(location, columns.album, PlayerDefaults.dim)
            draw(">", columns.time, PlayerDefaults.dim, .right)
        }
        guard let track else { return }
        let faded = !track.available || note != nil || isPlayed
        draw(track.title, columns.title, isCurrent ? PlayerDefaults.bright : faded ? PlayerDefaults.dim : PlayerDefaults.text)
        if let note = note ?? (track.available ? nil : "file missing") {
            draw("! " + note, columns.artist.union(columns.album), PlayerDefaults.text)
        } else {
            draw(track.artist, columns.artist, PlayerDefaults.dim)
            draw(track.album, columns.album, PlayerDefaults.dim)
        }
        draw(timeText(track.duration), columns.time, PlayerDefaults.dim, .right)
    }

    private func draw(_ text: String, _ column: NSRect, _ color: NSColor, _ alignment: NSTextAlignment = .left) {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        style.alignment = alignment
        (text as NSString).draw(in: NSRect(x: column.minX, y: (bounds.height - 16) / 2, width: column.width, height: 17),
                                withAttributes: [.font: PlayerDefaults.font, .foregroundColor: color, .paragraphStyle: style])
    }

    private func songs(_ folder: Folder) -> String { "\(folder.count) track\(folder.count == 1 ? "" : "s")" }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .staticText }
    override func accessibilityValue() -> Any? {
        if let folder { return (isCurrent ? "Contains the current track. " : "") + "\(folder.name), folder, \(note ?? songs(folder))" }
        guard let track else { return nil }
        let state = isCurrent ? "Current track. " : ""
        return state + [track.title, note ?? (track.available ? track.artist : "file missing"), track.album, timeText(track.duration)].joined(separator: ", ")
    }
}

final class TrackRow: NSTableRowView {
    override func drawBackground(in dirtyRect: NSRect) {}
    override func drawSelection(in dirtyRect: NSRect) {
        NSColor(white: isEmphasized ? 0.17 : 0.10, alpha: 1).setFill()
        bounds.fill()
        guard isEmphasized else { return }
        PlayerDefaults.bright.setFill()
        NSRect(x: 0, y: 0, width: 2, height: bounds.height).fill()
    }
}

final class TrackTable: NSTableView {
    var onKey: (NSEvent) -> Bool = { _ in false }
    override func keyDown(with event: NSEvent) { if !onKey(event) { super.keyDown(with: event) } }
}

/// macOS switches to a wide scroll bar when a mouse is attached, which would shift the columns. Keep the slim one.
final class OverlayScrollView: NSScrollView {
    override var scrollerStyle: NSScroller.Style {
        get { .overlay }
        set { super.scrollerStyle = .overlay }
    }
}

/// Title, artist and time of the current track.
final class NowPlayingView: NSView {
    var track: Track?
    var quality: String?
    var time = ""
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let timeWidth: CGFloat = 170
        guard let track else {
            DotPattern.drawText("Nothing playing", in: NSRect(x: 0, y: 2, width: bounds.width, height: 22), pitch: 2.6, color: PlayerDefaults.faint)
            return
        }
        DotPattern.drawText(track.title, in: NSRect(x: 0, y: 2, width: bounds.width - timeWidth, height: 22), pitch: 2.6, color: PlayerDefaults.bright)
        DotPattern.drawText(time, in: NSRect(x: 0, y: 4, width: bounds.width, height: 16), pitch: 2, color: PlayerDefaults.text, alignRight: true)
        if let quality {
            DotPattern.drawText(quality, in: NSRect(x: 0, y: 31, width: bounds.width, height: 11), pitch: 1.5, color: PlayerDefaults.dim, alignRight: true)
        }
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        let detail = track.album.isEmpty ? track.artist : "\(track.artist) / \(track.album)"
        (detail as NSString).draw(in: NSRect(x: 0, y: 28, width: bounds.width - timeWidth, height: 17),
                                  withAttributes: [.font: PlayerDefaults.font, .foregroundColor: PlayerDefaults.dim, .paragraphStyle: style])
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .staticText }
    override func accessibilityValue() -> Any? { track.map { [$0.title, $0.artist, time, quality].compactMap { $0 }.joined(separator: ", ") } ?? "Nothing playing" }
}

final class RootView: NSView {
    var onLayout: (NSRect) -> Void = { _ in }
    var canDrop: () -> Bool = { false }
    var onDrop: ([String]) -> Void = { _ in }
    override var isFlipped: Bool { true }
    override func layout() { super.layout(); onLayout(bounds) }
    override func draw(_ dirtyRect: NSRect) { PlayerDefaults.background.setFill(); dirtyRect.fill() }

    /// The folders and music files in a drag. Anything else in it is ignored.
    private func music(in drag: NSDraggingInfo) -> [String] {
        let urls = drag.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        return urls.filter { $0.hasDirectoryPath || Importer.extensions.contains($0.pathExtension.lowercased()) }.map(\.path)
    }

    override func draggingEntered(_ drag: NSDraggingInfo) -> NSDragOperation { canDrop() && !music(in: drag).isEmpty ? .copy : [] }

    override func performDragOperation(_ drag: NSDraggingInfo) -> Bool {
        let paths = music(in: drag)
        guard canDrop(), !paths.isEmpty else { return false }
        onDrop(paths)
        return true
    }
}

/// Rows and buttons do not take keyboard focus when clicked, so the window has to end typing itself.
final class PlayerWindow: NSWindow {
    var onMouseDown: (NSEvent) -> Void = { _ in }
    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown || event.type == .rightMouseDown { onMouseDown(event) }
        super.sendEvent(event)
    }
}

final class MainWindow: NSWindowController, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate, NSMenuItemValidation {
    private unowned let app: AppController
    private var player: Player { app.player }
    private let table = TrackTable()
    private let scroll = OverlayScrollView()
    private let search = NSTextField()
    private let nowPlaying = NowPlayingView()
    private var libraryTab, queueTab, foldersTab, playButton, previousButton, nextButton, shuffleButton, repeatButton, addButton, addFolder, addFiles: DotButton!
    private var sortButtons: [Sort: NSButton] = [:]
    private var status, back, playAllButton: NSButton!
    private var progress, volume: NSSlider!
    private var timer: Timer?
    private var waveformPath: String?
    private var waveformTask: Task<Void, Never>?
    /// Rows are folders first, then songs. Only the Folders tab has folders.
    private var folders: [Folder] = []
    private var ids: [Int64] = []
    private var restoring = false
    private static let queueRow = NSPasteboard.PasteboardType("io.github.mingeun-shin.pips.queue-row")
    /// Rows of Up Next being dragged. Emptied if the list changes during the drag, because they would then be other songs.
    private var draggedRows = IndexSet()

    init(app: AppController) {
        self.app = app
        let window = PlayerWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 620),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: true)
        super.init(window: window)
        window.title = "Pips"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = PlayerDefaults.background
        window.minSize = NSSize(width: 720, height: 360)
        window.isReleasedWhenClosed = false
        window.delegate = self
        build(in: window)
        window.onMouseDown = { [weak self] in self?.leaveSearch(clicking: $0) }
        window.center()
        window.setFrameAutosaveName("main")
        reload()
        window.makeFirstResponder(table)
    }

    required init?(coder: NSCoder) { fatalError() }

    private func textButton(_ text: String, _ action: Selector) -> NSButton {
        let button = NSButton(title: text, target: self, action: action)
        button.isBordered = false
        button.font = PlayerDefaults.smallFont
        button.contentTintColor = PlayerDefaults.dim
        button.alignment = .left
        return button
    }

    private func build(in window: NSWindow) {
        let root = RootView()
        libraryTab = DotButton(label: "Library", target: self, action: #selector(showLibrary))
        queueTab = DotButton(label: "Up Next", target: self, action: #selector(showQueue))
        foldersTab = DotButton(label: "Folders", target: self, action: #selector(showFolders))
        previousButton = DotButton(icon: .previous, label: "Previous", target: self, action: #selector(previousTrack))
        playButton = DotButton(icon: .play, label: "Play", target: self, action: #selector(togglePlay))
        nextButton = DotButton(icon: .next, label: "Next", target: self, action: #selector(nextTrack))
        shuffleButton = DotButton(icon: .shuffle, label: "Shuffle", target: self, action: #selector(toggleShuffle))
        shuffleButton.toolTip = "Shuffle (\(PlayerDefaults.shuffleKey.uppercased()))"
        repeatButton = DotButton(icon: .repeatAll, label: "Repeat", target: self, action: #selector(cycleRepeat))
        addButton = DotButton(label: "+", target: app, action: #selector(AppController.addFolder))
        addButton.setAccessibilityLabel("Add folder")
        addButton.toolTip = "Add folder (⌘O)"
        addFolder = DotButton(label: "+ Add folder", target: app, action: #selector(AppController.addFolder))
        addFiles = DotButton(label: "+ Add files", target: app, action: #selector(AppController.addFiles))
        back = textButton("", #selector(goBack))
        back.cell?.lineBreakMode = .byTruncatingHead
        playAllButton = textButton("PLAY ALL", #selector(playOpenFolder))
        playAllButton.alignment = .right
        playAllButton.toolTip = "Play this folder and its subfolders"
        for sort in Sort.allCases {
            let button = textButton(sort.rawValue.uppercased(), #selector(changeSort))
            button.identifier = NSUserInterfaceItemIdentifier(sort.rawValue)
            sortButtons[sort] = button
        }
        status = textButton("", #selector(AppController.statusClicked))
        status.target = app
        progress = dotSlider(label: "Position", target: self, action: #selector(seek))
        progress.isContinuous = false
        volume = dotSlider(label: "Volume", target: self, action: #selector(changeVolume))
        volume.maxValue = 1
        volume.toolTip = "Volume"

        search.font = PlayerDefaults.font
        search.textColor = PlayerDefaults.bright
        search.isBordered = false
        search.drawsBackground = false
        search.focusRingType = .none
        search.cell?.isScrollable = true
        search.cell?.usesSingleLineMode = true
        search.delegate = self
        search.setAccessibilityLabel("Search title, artist and album")

        let column = NSTableColumn(identifier: .init("track"))
        table.addTableColumn(column)
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.headerView = nil
        table.style = .plain
        table.backgroundColor = PlayerDefaults.background
        table.rowHeight = PlayerDefaults.rowHeight
        table.intercellSpacing = .zero
        table.allowsMultipleSelection = true
        table.focusRingType = .none
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(playClicked)
        table.onKey = { [weak self] in self?.handleKey($0) ?? false }
        table.setAccessibilityLabel("Tracks")
        table.menu = contextMenu()
        table.registerForDraggedTypes([Self.queueRow])
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.drawsBackground = false
        scroll.automaticallyAdjustsContentInsets = false

        let buttons: [DotButton] = [libraryTab, queueTab, foldersTab, previousButton, playButton, nextButton, shuffleButton, repeatButton, addButton]
        let others: [NSView] = [back, playAllButton, search, scroll, status, nowPlaying, progress, volume, addFolder, addFiles]
        buttons.forEach(root.addSubview)
        sortButtons.values.forEach(root.addSubview)
        others.forEach(root.addSubview)
        root.registerForDraggedTypes([.fileURL])
        root.canDrop = { [weak self] in self.map { !$0.app.isImporting } ?? false }
        root.onDrop = { [weak self] in self?.app.add($0.map(Importer.canonical)) }
        root.onLayout = { [weak self] in self?.layout($0) }
        window.contentView = root
    }

    private func layout(_ bounds: NSRect) {
        let m = PlayerDefaults.margin, w = bounds.width, h = bounds.height
        let bar = h - 128
        scroll.frame = NSRect(x: 0, y: 98, width: w, height: bar - 98 - 24)
        table.tableColumns[0].width = scroll.contentSize.width
        let columns = TrackCell.columns(w)
        libraryTab.frame = NSRect(x: m, y: 34, width: DotButton.width("Library"), height: 34)
        queueTab.frame = NSRect(x: libraryTab.frame.maxX + 24, y: 34, width: DotButton.width("Up Next"), height: 34)
        foldersTab.frame = NSRect(x: queueTab.frame.maxX + 24, y: 34, width: DotButton.width("Folders"), height: 34)
        back.frame = NSRect(x: columns.title.minX, y: 78, width: w - columns.title.minX - m - 100, height: 16)
        playAllButton.frame = NSRect(x: w - m - 80, y: 78, width: 80, height: 16)
        addButton.frame = NSRect(x: w - m - 10, y: 34, width: 14, height: 34)
        search.frame = NSRect(x: columns.album.minX - 2, y: 42, width: addButton.frame.minX - columns.album.minX - 14, height: 18)
        for (sort, column) in [(Sort.title, columns.title), (.artist, columns.artist), (.album, columns.album)] {
            sortButtons[sort]?.frame = NSRect(x: column.minX, y: 78, width: 90, height: 16)
        }
        status.frame = NSRect(x: m, y: bar - 20, width: w - 2 * m, height: 16)
        previousButton.frame = NSRect(x: m - 8, y: bar + 22, width: 34, height: 40)
        playButton.frame = NSRect(x: m + 30, y: bar + 22, width: 34, height: 40)
        nextButton.frame = NSRect(x: m + 68, y: bar + 22, width: 34, height: 40)
        shuffleButton.frame = NSRect(x: m + 112, y: bar + 22, width: 40, height: 40)
        repeatButton.frame = NSRect(x: m + 156, y: bar + 22, width: 40, height: 40)
        nowPlaying.frame = NSRect(x: m + 220, y: bar + 22, width: w - 2 * m - 220, height: 48)
        progress.frame = NSRect(x: m, y: bar + 80, width: w - 2 * m - 120, height: 32)
        volume.frame = NSRect(x: w - m - 90, y: bar + 86, width: 90, height: 20)
        let total = DotButton.width("+ Add folder") + 40 + DotButton.width("+ Add files")
        addFolder.frame = NSRect(x: (w - total) / 2, y: scroll.frame.midY - 17, width: DotButton.width("+ Add folder"), height: 34)
        addFiles.frame = NSRect(x: addFolder.frame.maxX + 40, y: addFolder.frame.minY, width: DotButton.width("+ Add files"), height: 34)
    }

    // MARK: Content

    /// Rebuilds the list while keeping the listener's selection and scroll position.
    func reload() {
        restoring = true
        defer { restoring = false }
        let old = ids
        folders = []
        switch app.browse.tab {
        case .library: ids = app.visibleTracks()
        case .queue: ids = player.queue.items
        case .folders: (folders, ids) = app.openFolder()
        }
        if ids != old { draggedRows = [] }
        if search.stringValue != app.browse.searchText { search.stringValue = app.browse.searchText }
        let folder = app.browse.showsFolders ? app.browse.folder.map { " " + ($0 as NSString).lastPathComponent } : nil
        search.placeholderAttributedString = NSAttributedString(string: "> search" + (folder ?? ""), attributes: [.font: PlayerDefaults.font, .foregroundColor: PlayerDefaults.dim])
        table.reloadData()
        let place = app.browse.place, songs = app.browse.showsFolders ? place.songs : app.browse.selectedTracks
        let rows = app.browse.showsQueue ? app.browse.selectedQueueRows.filteredIndexSet { $0 < ids.count }
            : IndexSet(folders.indices.filter { place.folders.contains(folders[$0].path) })
                .union(songs.isEmpty ? [] : IndexSet(ids.indices.filter { songs.contains(ids[$0]) }.map { $0 + folders.count }))
        table.selectRowIndexes(rows, byExtendingSelection: false)
        window?.contentView?.layoutSubtreeIfNeeded()
        table.scroll(NSPoint(x: 0, y: app.browse.showsFolders ? place.scroll : app.browse.scroll[app.browse.tab] ?? 0))
        refresh()
    }

    /// Updates playback state. Cheap enough to call on every change.
    func refresh() {
        if app.browse.showsQueue && ids != player.queue.items { return reload() }
        let isEmpty = app.libraryIsEmpty && !app.browse.showsQueue
        addFolder.isHidden = !isEmpty
        addFiles.isHidden = !isEmpty
        for button in [addButton, addFolder, addFiles] { button?.isEnabled = !app.isImporting }
        for (button, tab) in [(libraryTab, .library), (queueTab, .queue), (foldersTab, .folders)] as [(DotButton?, BrowseState.Tab)] {
            button?.isLit = app.browse.tab == tab
            button?.showsMarker = app.browse.tab == tab
        }
        back.isHidden = !app.browse.showsFolders
        back.isEnabled = app.browse.folder != nil || app.browse.searchesFolder
        back.title = openFolderTitle
        back.setAccessibilityLabel(app.browse.folder == nil ? "Added folders" : "Back from \(openFolderTitle.dropFirst(2))")
        playAllButton.isHidden = !app.browse.showsFolders || rowCount == 0
        for (sort, button) in sortButtons {
            button.isHidden = app.browse.showsFolders
            button.isEnabled = !app.browse.showsQueue
            button.title = sort.rawValue.uppercased() + (sort == app.browse.sort && !app.browse.showsQueue ? " v" : "")
        }
        playButton.icon = player.isPlaying ? .pause : .play
        playButton.setAccessibilityLabel(player.isPlaying ? "Pause" : "Play")
        playButton.isEnabled = player.queue.current != nil || rowCount > 0
        previousButton.isEnabled = player.track != nil
        nextButton.isEnabled = player.canGoNext
        shuffleButton.isLit = player.shuffle
        shuffleButton.showsMarker = player.shuffle
        shuffleButton.setAccessibilityValue(player.shuffle ? "on" : "off")
        repeatButton.icon = player.repeatMode == .one ? .repeatOne : .repeatAll
        repeatButton.isLit = player.repeatMode != .off
        repeatButton.showsMarker = player.repeatMode != .off
        repeatButton.toolTip = "Repeat: \(player.repeatMode.rawValue) (\(PlayerDefaults.repeatKey.uppercased()))"
        repeatButton.setAccessibilityValue(player.repeatMode.rawValue)
        volume.floatValue = player.volume
        volume.setAccessibilityValueDescription("\(Int(player.volume * 100)) percent")
        status.title = app.statusText(shown: ids.count, folders: folders.count)
        status.toolTip = app.failures.isEmpty ? nil : "Could not read:\n" + app.failures.prefix(30).joined(separator: "\n")
        table.enumerateAvailableRowViews { view, row in
            if let cell = view.view(atColumn: 0) as? TrackCell { self.configure(cell, row: row) }
        }
        updateTime()
        updateTimer()
        updateWaveform()
    }

    /// Reads the current song once it is open. A restored song shows a plain line until Play, because its file stays closed.
    private func updateWaveform() {
        let path = player.quality == nil ? nil : player.track?.path
        guard path != waveformPath, let slider = progress.cell as? DotSliderCell else { return }
        waveformPath = path
        waveformTask?.cancel()
        slider.levels = []
        guard let path else { return }
        waveformTask = Task.detached(priority: .utility) {
            let levels = Waveform.read(path)
            await MainActor.run { if !Task.isCancelled { slider.levels = levels } }
        }
    }

    private func updateTime() {
        let elapsed = player.elapsed, duration = player.duration
        nowPlaying.track = player.track
        nowPlaying.quality = player.quality
        nowPlaying.time = "\(timeText(elapsed)) / \(timeText(duration))"
        nowPlaying.needsDisplay = true
        progress.isEnabled = player.track != nil
        // Leave the slider alone while it is being dragged.
        if NSEvent.pressedMouseButtons == 0 {
            progress.maxValue = max(duration, 1)
            progress.doubleValue = elapsed
        }
        progress.setAccessibilityValueDescription(nowPlaying.time)
    }

    /// The clock only runs while someone can see it.
    private func updateTimer() {
        let needed = player.isPlaying && window?.occlusionState.contains(.visible) == true
        if needed && timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.updateTime() } }
            timer?.tolerance = 0.1
        } else if !needed {
            timer?.invalidate()
            timer = nil
        }
    }

    private var rowCount: Int { folders.count + ids.count }

    /// "< Music / Joji / Nectar", starting at the added folder.
    private var openFolderTitle: String {
        var names: [String] = [], folder = app.browse.folder
        while let path = folder {
            names.insert((path as NSString).lastPathComponent, at: 0)
            folder = app.parent(of: path)
        }
        return names.isEmpty ? "ADDED FOLDERS" : "< " + names.joined(separator: " / ")
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rowCount }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { TrackRow() }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("cell")
        let cell = tableView.makeView(withIdentifier: id, owner: nil) as? TrackCell ?? TrackCell()
        cell.identifier = id
        configure(cell, row: row)
        return cell
    }

    // MARK: Dragging in Up Next

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard app.browse.showsQueue else { return nil }
        let item = NSPasteboardItem()
        item.setString("", forType: Self.queueRow)
        return item
    }

    func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, willBeginAt screenPoint: NSPoint, forRowIndexes rows: IndexSet) {
        draggedRows = rows
    }

    func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        draggedRows = []
    }

    func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int, proposedDropOperation operation: NSTableView.DropOperation) -> NSDragOperation {
        guard app.browse.showsQueue, !draggedRows.isEmpty else { return [] }
        tableView.setDropRow(row, dropOperation: .above)
        return .move
    }

    func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int, dropOperation: NSTableView.DropOperation) -> Bool {
        let rows = draggedRows
        guard app.browse.showsQueue, !rows.isEmpty else { return false }
        saveScroll()
        player.moveInQueue(rows, to: row)
        let first = row - rows.count(in: 0..<row)
        table.selectRowIndexes(IndexSet(integersIn: first..<first + rows.count), byExtendingSelection: false)
        return true
    }

    private func configure(_ cell: TrackCell, row: Int) {
        cell.needsDisplay = true
        cell.folder = folders.indices.contains(row) ? folders[row] : nil
        if let folder = cell.folder {
            cell.track = nil
            cell.location = app.browse.folder == nil ? ((folder.path as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath : ""
            cell.isCurrent = player.track?.path.hasPrefix(folder.path + "/") == true
            cell.note = app.isOffline(folder.path) ? "folder offline" : nil
            return
        }
        guard ids.indices.contains(row - folders.count) else { return }
        let id = ids[row - folders.count], inQueue = app.browse.showsQueue
        cell.track = app.library.track(id)
        cell.isCurrent = inQueue ? row == player.queue.cursor : id == player.track?.id
        cell.isPlayed = inQueue && row < player.queue.cursor
        cell.note = player.errors[id] ?? cell.track.flatMap { app.isOffline($0.path) ? "folder offline" : nil }
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !restoring else { return }
        if app.browse.showsQueue { return app.browse.selectedQueueRows = table.selectedRowIndexes }
        let songs = Set(songs(at: table.selectedRowIndexes))
        guard app.browse.showsFolders else { return app.browse.selectedTracks = songs }
        app.browse.place.folders = Set(folders(at: table.selectedRowIndexes).map(\.path))
        app.browse.place.songs = songs
    }

    private func saveScroll() {
        let y = scroll.contentView.bounds.minY
        if app.browse.showsFolders { app.browse.place.scroll = y } else { app.browse.scroll[app.browse.tab] = y }
    }

    /// Saves the scroll position first, so an import running in the background never moves the list.
    func libraryChanged() {
        saveScroll()
        reload()
    }

    // MARK: Actions

    private func folders(at rows: IndexSet) -> [Folder] { rows.filter(folders.indices.contains).map { folders[$0] } }
    private func songs(at rows: IndexSet) -> [Int64] { rows.map { $0 - folders.count }.filter(ids.indices.contains).map { ids[$0] } }

    private func show(_ tab: BrowseState.Tab) {
        guard app.browse.tab != tab else { return }
        saveScroll()
        app.browse.tab = tab
        reload()
    }

    /// Returns to the row last selected there, or the top row the first time. Going back selects the folder that was open.
    private func open(_ folder: String?, selecting selected: String? = nil) {
        saveScroll()
        app.browse.folder = folder
        app.browse.folderQuery = ""
        if let selected {
            app.browse.place.folders = [selected]
            app.browse.place.songs = []
        }
        reload()
        selectTopRow()
        table.scrollRowToVisible(table.selectedRow)
        window?.makeFirstResponder(table)
    }

    /// So the arrow keys and Return work right away.
    private func selectTopRow() {
        if table.selectedRow < 0 && rowCount > 0 { table.selectRowIndexes([0], byExtendingSelection: false) }
    }

    /// Leaves the search results first, then the folder.
    @objc private func goBack() {
        if app.browse.searchesFolder { return open(app.browse.folder) }
        if app.browse.showsFolders, let folder = app.browse.folder { open(app.parent(of: folder), selecting: folder) }
    }

    @objc func showLibrary() { show(.library) }
    @objc func showQueue() { show(.queue) }
    @objc func showFolders() {
        show(.folders)
        selectTopRow()
    }
    @objc func nextTrack() { player.next() }
    @objc func previousTrack() { player.previous() }
    @objc func toggleShuffle() { player.shuffle.toggle() }
    @objc func cycleRepeat() {
        let modes = RepeatMode.allCases
        player.repeatMode = modes[(modes.firstIndex(of: player.repeatMode)! + 1) % modes.count]
    }
    @objc private func seek() { player.seek(to: progress.doubleValue) }
    @objc private func changeVolume() { player.volume = volume.floatValue }
    @objc private func playClicked() { if table.clickedRow >= 0 { play(row: table.clickedRow) } }

    /// Opens a folder, or plays a song and the rest of the list.
    private func play(row: Int) {
        if folders.indices.contains(row) { return open(folders[row].path) }
        if app.browse.showsQueue { player.jump(to: row) } else { player.play(ids, at: row - folders.count) }
    }

    /// Plays the songs found while searching, or else the whole folder.
    @objc private func playOpenFolder() { playAll(app.browse.searchesFolder ? ids : app.songs(under: app.browse.folder)) }
    /// Plays the folders that are clicked or selected.
    @objc func playFolder() { playAll(folders(at: targetRows).flatMap { app.songs(under: $0.path) }) }

    private func playAll(_ songs: [Int64]) {
        if !songs.isEmpty { player.play(songs, at: player.shuffle ? Int.random(in: songs.indices) : 0) }
    }

    /// With nothing queued, Play starts what is on screen: the selection, or a random track when shuffling.
    @objc func togglePlay() {
        if player.queue.current != nil { return player.toggle() }
        if !folders(at: table.selectedRowIndexes).isEmpty { return playFolder() }
        if app.browse.showsFolders && table.selectedRow < 0 { return playOpenFolder() }
        guard !ids.isEmpty else { return }
        play(row: table.selectedRowIndexes.first ?? (player.shuffle ? Int.random(in: ids.indices) : 0))
    }

    @objc private func changeSort(_ sender: NSButton) {
        guard let sort = Sort(rawValue: sender.identifier?.rawValue ?? "") else { return }
        app.browse.sort = sort
        app.browse.scroll[.library] = 0
        UserDefaults.standard.set(sort.rawValue, forKey: "sort")
        reload()
    }

    @objc func focusSearch() {
        if app.browse.showsQueue { show(.library) }
        window?.makeFirstResponder(search)
    }

    private func leaveSearch(clicking event: NSEvent) {
        guard search.currentEditor() != nil, !search.bounds.contains(search.convert(event.locationInWindow, from: nil)) else { return }
        window?.makeFirstResponder(table)
    }

    /// Up Next has no search of its own, so typing there searches the Library.
    private func setSearch(_ text: String) {
        saveScroll()
        if app.browse.showsQueue { app.browse.tab = .library }
        app.browse.searchText = text
        if app.browse.searchesFolder { app.browse.place.scroll = 0 } else if !app.browse.showsFolders { app.browse.scroll[.library] = 0 }
        reload()
    }

    func controlTextDidChange(_ notification: Notification) {
        setSearch(search.stringValue)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(cancelOperation):
            setSearch("")
        case #selector(insertNewline), #selector(moveDown):
            if !ids.isEmpty && table.selectedRow < 0 { table.selectRowIndexes([0], byExtendingSelection: false) }
        default: return false
        }
        window?.makeFirstResponder(table)
        return true
    }

    override func keyDown(with event: NSEvent) { if !handleKey(event) { super.keyDown(with: event) } }

    private func moveSelection(by step: Int) {
        guard rowCount > 0 else { return }
        let row = min(max(table.selectedRow + step, 0), rowCount - 1)
        table.selectRowIndexes([row], byExtendingSelection: false)
        table.scrollRowToVisible(row)
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option])
        if modifiers == .control, let step = ["n": 1, "p": -1][event.charactersIgnoringModifiers] {
            moveSelection(by: step)
            return true
        }
        guard modifiers.isEmpty else { return false }
        switch event.charactersIgnoringModifiers {
        case " ": togglePlay()
        case "\r", "\u{3}": if table.selectedRow >= 0 { play(row: table.selectedRow) }
        case "\u{7F}": removeFromQueue()
        case "\u{F702}" where app.browse.showsFolders: goBack()
        case "\u{F703}" where app.browse.showsFolders: if folders.indices.contains(table.selectedRow) { play(row: table.selectedRow) }
        case PlayerDefaults.shuffleKey: toggleShuffle()
        case PlayerDefaults.repeatKey: cycleRepeat()
        case PlayerDefaults.searchKey: focusSearch()
        default: return false
        }
        return true
    }

    // MARK: Queue menu

    private func contextMenu() -> NSMenu {
        let menu = NSMenu()
        for (title, action) in [("Play Folder", #selector(playFolder)), ("Play Next", #selector(playNext)), ("Add to Queue", #selector(addToQueue)),
                                ("Remove from Queue", #selector(removeFromQueue)), ("Clear Upcoming", #selector(clearUpcoming)),
                                ("Show in Finder", #selector(showInFinder)), ("Remove from Library…", #selector(removeFromLibrary))] {
            menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
        }
        return menu
    }

    /// Right-clicking outside the selection acts on the clicked row.
    private var targetRows: IndexSet {
        let clicked = table.clickedRow
        return clicked >= 0 && !table.selectedRowIndexes.contains(clicked) ? [clicked] : table.selectedRowIndexes
    }

    /// The target songs, with every song under a target folder.
    private var targetSongs: [Int64] {
        let rows = targetRows
        return folders(at: rows).flatMap { app.songs(under: $0.path) } + songs(at: rows)
    }

    /// The folder or song that was right-clicked, or nil if its file is gone. One only, so a large selection cannot open many Finder windows.
    var fileToShow: String? {
        let row: IndexSet = table.clickedRow >= 0 ? [table.clickedRow] : IndexSet(table.selectedRowIndexes.prefix(1))
        let path = folders(at: row).first?.path ?? songs(at: row).first.flatMap(app.library.track)?.path
        return path.flatMap { FileManager.default.fileExists(atPath: $0) ? $0 : nil }
    }

    @objc func showInFinder() {
        if let fileToShow { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: fileToShow)]) }
    }
    @objc func playNext() { player.playNext(targetSongs) }
    @objc func addToQueue() { player.addToQueue(targetSongs) }
    @objc func removeFromQueue() {
        guard app.browse.showsQueue else { return }
        let rows = targetRows
        app.browse.selectedQueueRows = []
        saveScroll()
        player.removeFromQueue(rows)
    }
    @objc func clearUpcoming() { player.clearUpcoming() }
    @objc func removeFromLibrary() { app.removeSongs(songs(at: targetRows)) }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        // Command-arrows move the insertion point while typing.
        let typing = window?.firstResponder is NSTextView
        switch item.action {
        case #selector(nextTrack): return !typing && player.canGoNext
        case #selector(previousTrack): return !typing && player.track != nil
        case #selector(playFolder): return !folders(at: targetRows).isEmpty
        case #selector(showInFinder): return fileToShow != nil
        case #selector(playNext), #selector(addToQueue): return !targetRows.isEmpty
        case #selector(removeFromQueue): return app.browse.showsQueue && targetRows.contains { $0 != player.queue.cursor }
        case #selector(clearUpcoming): return player.queue.hasNext
        case #selector(removeFromLibrary): return !app.browse.showsQueue && !app.removable(songs(at: targetRows)).isEmpty
        case #selector(toggleShuffle): item.state = player.shuffle ? .on : .off
        case #selector(cycleRepeat):
            item.state = player.repeatMode == .off ? .off : .on
            item.title = "Repeat: \(player.repeatMode.rawValue.capitalized)"
        default: break
        }
        return true
    }

    // MARK: Window

    func windowDidChangeOcclusionState(_ notification: Notification) { refresh() }

    func windowWillClose(_ notification: Notification) {
        saveScroll()
        timer?.invalidate()
        timer = nil
        waveformTask?.cancel()
        app.windowClosed()
    }
}
