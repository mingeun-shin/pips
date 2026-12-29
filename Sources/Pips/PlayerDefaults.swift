import AppKit

/// Cosmetic and behavioural defaults. Edit, then run ./build.sh to apply.
enum PlayerDefaults {
    // Look
    static let background = NSColor.black
    static let bright = NSColor.white
    static let text = NSColor(white: 0.78, alpha: 1)
    static let dim = NSColor(white: 0.55, alpha: 1)
    static let faint = NSColor(white: 0.22, alpha: 1)
    static let accent = NSColor(red: 0.95, green: 0.16, blue: 0.16, alpha: 1)  // playback state only
    static let rowHeight: CGFloat = 26
    static let margin: CGFloat = 20
    static let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
    static let smallFont = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .regular)

    // Behaviour
    static let previousRestartsAfter = 3.0  // seconds
    static let savePlaceEvery = 30.0  // seconds, so a crash loses little of a long song
    static let volumeStep: Float = 0.05

    // Single-key shortcuts, active whenever you are not typing in search
    static let shuffleKey = "s"
    static let repeatKey = "r"
    static let searchKey = "/"
}
