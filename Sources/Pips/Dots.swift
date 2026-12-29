import AppKit

/// Everything drawn as dots: a 5x7 font, icons, and a small raster for other scripts.
struct DotPattern {
    var width: Int
    var height: Int
    var points: [(x: Int, y: Int)]

    init(_ rows: [String]) {
        width = rows.map(\.count).max() ?? 0
        height = rows.count
        points = rows.enumerated().flatMap { y, row in row.enumerated().compactMap { $1 == "#" ? (x: $0, y: y) : nil } }
    }

    init(text: String) {
        width = 0
        height = 7
        points = []
        for scalar in text.unicodeScalars {
            let glyph = Self.font[Int(scalar.value) - 32]
            for (x, column) in glyph.enumerated() {
                for y in 0..<8 where column >> y & 1 == 1 { points.append((width + x, y)) }
            }
            width += 6
        }
    }

    /// For Korean, Japanese and anything else outside the 5x7 font: 20 dots tall, drawn at a finer pitch.
    init(rasterizing text: String) {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 18, weight: .regular), .foregroundColor: NSColor.white,
        ]))
        width = max(Int(CTLineGetTypographicBounds(line, nil, nil, nil).rounded(.up)), 1)
        height = 20
        points = []
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return }
        context.textPosition = CGPoint(x: 0, y: 4)
        CTLineDraw(line, context)
        guard let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { return }
        for y in 0..<height { for x in 0..<width where pixels[y * width + x] > 105 { points.append((x, y)) } }
    }

    func draw(at origin: CGPoint, pitch: CGFloat, color: NSColor) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let size = pitch * 0.82
        for point in points {
            context.addEllipse(in: CGRect(x: origin.x + CGFloat(point.x) * pitch, y: origin.y + CGFloat(point.y) * pitch, width: size, height: size))
        }
        context.setFillColor(color.cgColor)
        context.fillPath()
    }

    /// One line of dot text cut to fit, in a flipped view.
    static func drawText(_ text: String, in rect: CGRect, pitch: CGFloat, color: NSColor, alignRight: Bool = false) {
        var text = text.uppercased()
        // Drop accents only when that yields plain ASCII. Folding Japanese would change its meaning.
        let folded = text.folding(options: .diacriticInsensitive, locale: nil)
            .replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "–", with: "-")
        let isPlain = folded.unicodeScalars.allSatisfy { (32...126).contains($0.value) }
        if isPlain { text = folded }
        let pitch = isPlain ? pitch : pitch * 0.45
        func pattern(_ text: String) -> DotPattern { isPlain ? DotPattern(text: text) : DotPattern(rasterizing: text) }

        var result = pattern(text)
        let available = Int(rect.width / pitch)
        if result.width > available {
            var keep = max(text.count * available / result.width, 0)
            repeat {
                result = pattern(text.prefix(keep).trimmingCharacters(in: .whitespaces) + "...")
                keep -= 1
            } while result.width > available && keep >= 0
        }
        let x = alignRight ? rect.maxX - CGFloat(result.width - 1) * pitch : rect.minX
        // The finer raster is taller than 7 dots, so lift it to stay centred on the same line.
        result.draw(at: CGPoint(x: x, y: rect.minY - (isPlain ? 0 : 3)), pitch: pitch, color: color)
    }

    static let play = DotPattern(["##.....", "####...", "######.", "#######", "######.", "####...", "##....."])
    static let pause = DotPattern([".##.##.", ".##.##.", ".##.##.", ".##.##.", ".##.##.", ".##.##.", ".##.##."])
    static let next = DotPattern(["#.....#", "##....#", "###...#", "####..#", "###...#", "##....#", "#.....#"])
    static let previous = DotPattern(["#.....#", "#....##", "#...###", "#..####", "#...###", "#....##", "#.....#"])
    static let shuffle = DotPattern([".......#.", "##...####", "..#.#..#.", "...#.....", "..#.#..#.", "##...####", ".......#."])

    static let repeatAll = DotPattern(["......#..", ".#######.", "#.....#..", "#.......#", "..#.....#", ".#######.", "..#......"])
    static let repeatOne = DotPattern(["......#..", ".##.#.##.", "#...#.#..", "#...#...#", "..#.#...#", ".##.#.##.", "..#......"])

    /// Classic 5x7 column font, ASCII 32-126. Lowercase is never drawn, so those slots are blank.
    private static let font: [[UInt8]] = {
        let head: [UInt8] = [
            0x00,0x00,0x00,0x00,0x00, 0x00,0x00,0x5F,0x00,0x00, 0x00,0x07,0x00,0x07,0x00, 0x14,0x7F,0x14,0x7F,0x14,
            0x24,0x2A,0x7F,0x2A,0x12, 0x23,0x13,0x08,0x64,0x62, 0x36,0x49,0x56,0x20,0x50, 0x00,0x00,0x07,0x00,0x00,
            0x00,0x1C,0x22,0x41,0x00, 0x00,0x41,0x22,0x1C,0x00, 0x2A,0x1C,0x7F,0x1C,0x2A, 0x08,0x08,0x3E,0x08,0x08,
            0x00,0x80,0x60,0x00,0x00, 0x08,0x08,0x08,0x08,0x08, 0x00,0x00,0x40,0x00,0x00, 0x20,0x10,0x08,0x04,0x02,
            0x3E,0x51,0x49,0x45,0x3E, 0x00,0x42,0x7F,0x40,0x00, 0x72,0x49,0x49,0x49,0x46, 0x21,0x41,0x49,0x4D,0x33,
            0x18,0x14,0x12,0x7F,0x10, 0x27,0x45,0x45,0x45,0x39, 0x3C,0x4A,0x49,0x49,0x31, 0x41,0x21,0x11,0x09,0x07,
            0x36,0x49,0x49,0x49,0x36, 0x46,0x49,0x49,0x29,0x1E, 0x00,0x00,0x14,0x00,0x00, 0x00,0x40,0x34,0x00,0x00,
            0x00,0x08,0x14,0x22,0x41, 0x14,0x14,0x14,0x14,0x14, 0x00,0x41,0x22,0x14,0x08, 0x02,0x01,0x59,0x09,0x06,
            0x3E,0x41,0x5D,0x59,0x4E, 0x7C,0x12,0x11,0x12,0x7C, 0x7F,0x49,0x49,0x49,0x36, 0x3E,0x41,0x41,0x41,0x22,
            0x7F,0x41,0x41,0x41,0x3E, 0x7F,0x49,0x49,0x49,0x41, 0x7F,0x09,0x09,0x09,0x01, 0x3E,0x41,0x41,0x51,0x73,
            0x7F,0x08,0x08,0x08,0x7F, 0x00,0x41,0x7F,0x41,0x00, 0x20,0x40,0x41,0x3F,0x01, 0x7F,0x08,0x14,0x22,0x41,
            0x7F,0x40,0x40,0x40,0x40, 0x7F,0x02,0x1C,0x02,0x7F, 0x7F,0x04,0x08,0x10,0x7F, 0x3E,0x41,0x41,0x41,0x3E,
            0x7F,0x09,0x09,0x09,0x06, 0x3E,0x41,0x51,0x21,0x5E, 0x7F,0x09,0x19,0x29,0x46, 0x26,0x49,0x49,0x49,0x32,
            0x01,0x01,0x7F,0x01,0x01, 0x3F,0x40,0x40,0x40,0x3F, 0x1F,0x20,0x40,0x20,0x1F, 0x3F,0x40,0x38,0x40,0x3F,
            0x63,0x14,0x08,0x14,0x63, 0x03,0x04,0x78,0x04,0x03, 0x61,0x51,0x49,0x45,0x43, 0x00,0x7F,0x41,0x41,0x00,
            0x02,0x04,0x08,0x10,0x20, 0x00,0x41,0x41,0x7F,0x00, 0x04,0x02,0x01,0x02,0x04, 0x40,0x40,0x40,0x40,0x40,
            0x00,0x03,0x04,0x00,0x00,
        ]
        let tail: [UInt8] = [0x00,0x08,0x36,0x41,0x00, 0x00,0x00,0x77,0x00,0x00, 0x00,0x41,0x36,0x08,0x00, 0x02,0x01,0x02,0x04,0x02]
        let bytes = head + [UInt8](repeating: 0, count: 26 * 5) + tail
        return stride(from: 0, to: bytes.count, by: 5).map { Array(bytes[$0..<$0 + 5]) }
    }()
}

func timeText(_ seconds: Double) -> String {
    let total = Int(max(seconds, 0))
    return total >= 3600 ? String(format: "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60)
        : String(format: "%d:%02d", total / 60, total % 60)
}

// MARK: Controls. Standard AppKit classes underneath keep keyboard and VoiceOver support.

final class DotButton: NSButton {
    var icon: DotPattern? { didSet { needsDisplay = true } }
    var isLit = true { didSet { needsDisplay = true } }
    var showsMarker = false { didSet { needsDisplay = true } }

    init(icon: DotPattern? = nil, label: String, target: AnyObject, action: Selector) {
        self.icon = icon
        super.init(frame: .zero)
        title = label
        setAccessibilityLabel(label)
        isBordered = false
        self.target = target
        self.action = action
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let color = !isEnabled ? PlayerDefaults.faint : isHighlighted ? PlayerDefaults.dim : isLit ? PlayerDefaults.bright : PlayerDefaults.dim
        let pitch: CGFloat = icon == nil ? 2 : 2.5
        let pattern = icon ?? DotPattern(text: title.uppercased())
        let y = ((bounds.height - 7 * pitch) / 2).rounded()
        let x = icon == nil ? 0 : ((bounds.width - CGFloat(pattern.width) * pitch) / 2).rounded()
        pattern.draw(at: CGPoint(x: x, y: y), pitch: pitch, color: color)
        // A shape as well as brightness, so the state does not depend on telling greys apart.
        if showsMarker {
            PlayerDefaults.accent.setFill()
            let markerX = icon == nil ? 0 : bounds.midX - 2
            NSBezierPath(ovalIn: NSRect(x: markerX, y: y + 7 * pitch + 4, width: 4, height: 4)).fill()
        }
    }

    static func width(_ label: String) -> CGFloat { CGFloat(label.count * 6) * 2 }
}

/// A row of dots that fills up to the current value, or a waveform if there are levels to show.
final class DotSliderCell: NSSliderCell {
    /// 0...1 from start to end.
    var levels: [Float] = [] {
        didSet {
            stencil = nil
            controlView?.needsDisplay = true
        }
    }

    override func drawBar(inside rect: NSRect, flipped: Bool) {
        guard let bounds = controlView?.bounds else { return }
        let fraction = maxValue > minValue ? (doubleValue - minValue) / (maxValue - minValue) : 0
        if !levels.isEmpty { return drawWaveform(in: bounds, fraction: fraction) }
        let pitch: CGFloat = 6, count = Int(bounds.width / pitch)
        let filled = isEnabled ? Int((Double(count) * fraction).rounded()) : 0
        for i in 0..<count {
            (i < filled ? PlayerDefaults.bright : PlayerDefaults.faint).setFill()
            let size: CGFloat = i == filled - 1 ? 5 : 3
            NSBezierPath(ovalIn: NSRect(x: CGFloat(i) * pitch + (pitch - size) / 2, y: bounds.midY - size / 2, width: size, height: size)).fill()
        }
    }

    /// The dots as a stencil, drawn once per song and window width. Drawing them every second took 2.5% of a core.
    private var stencil: CGImage?

    private func drawWaveform(in bounds: NSRect, fraction: Double) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let pitch: CGFloat = 4, columns = Int(bounds.width / pitch), scale = controlView?.window?.backingScaleFactor ?? 2
        if stencil?.width != Int(bounds.width * scale) { stencil = makeStencil(bounds.size, pitch, columns, scale) }
        guard let stencil else { return }
        let x = CGFloat(min(Int(Double(columns) * fraction), columns - 1)) * pitch
        context.saveGState()
        context.clip(to: bounds, mask: stencil)
        for (color, start, end) in [(PlayerDefaults.bright, 0, x), (PlayerDefaults.accent, x, x + pitch), (PlayerDefaults.faint, x + pitch, bounds.width)] {
            context.setFillColor(color.cgColor)
            context.fill(CGRect(x: start, y: 0, width: end - start, height: bounds.height))
        }
        context.restoreGState()
    }

    private func makeStencil(_ size: CGSize, _ pitch: CGFloat, _ columns: Int, _ scale: CGFloat) -> CGImage? {
        guard let context = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return nil }
        context.scaleBy(x: scale, y: scale)
        context.setFillColor(gray: 1, alpha: 1)
        let rows = Int(size.height / pitch), dot = pitch * 0.82
        for x in 0..<columns {
            let first = x * levels.count / columns, last = max((x + 1) * levels.count / columns, first + 1)
            // Silence still gets one dot, so the bar has no holes.
            let height = 1 + Int((levels[first..<last].max()! * Float(rows - 1)).rounded())
            // Counted from the top of the image, because the slider's view is flipped.
            for y in rows - height..<rows { context.fillEllipse(in: CGRect(x: CGFloat(x) * pitch, y: CGFloat(y) * pitch, width: dot, height: dot)) }
        }
        return context.makeImage()
    }

    /// Leaves no room for a knob, so a click lands on the dot under the pointer.
    override var knobThickness: CGFloat { 0 }
    override func knobRect(flipped: Bool) -> NSRect {
        let bounds = controlView?.bounds ?? .zero
        return NSRect(x: bounds.width * (maxValue > minValue ? (doubleValue - minValue) / (maxValue - minValue) : 0), y: 0, width: 0, height: bounds.height)
    }
    override func drawKnob(_ knobRect: NSRect) {}
}

func dotSlider(label: String, target: AnyObject, action: Selector) -> NSSlider {
    let slider = NSSlider()
    slider.cell = DotSliderCell()
    slider.target = target
    slider.action = action
    slider.setAccessibilityLabel(label)
    return slider
}
