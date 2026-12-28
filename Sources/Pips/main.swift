import AppKit

MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    do {
        // PIPS_DATA points tests and benchmarks at a throwaway library.
        let folder = ProcessInfo.processInfo.environment["PIPS_DATA"].map { URL(fileURLWithPath: $0) }
            ?? URL.applicationSupportDirectory.appending(path: "Pips")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let controller = try AppController(libraryPath: folder.appending(path: "library.sqlite").path)
        app.delegate = controller
        withExtendedLifetime(controller) { app.run() }
    } catch {
        let alert = NSAlert()
        alert.messageText = "The music library could not be opened"
        alert.informativeText = error.localizedDescription
        alert.runModal()
    }
}
