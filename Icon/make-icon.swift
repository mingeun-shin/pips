// Draws Icon/Pips.icns. After changing the pattern, run: swift Icon/make-icon.swift
import AppKit

let rows = [".######", ".######", ".#....#", ".#....#", ".#....#", "##...##", "##...##"].map(Array.init)

func icon(_ size: Int) -> Data {
    let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    // Apple's icon grid: an 824-point rounded square inside 1024.
    let unit = CGFloat(size) / 1024
    let square = CGRect(x: 100 * unit, y: 100 * unit, width: 824 * unit, height: 824 * unit)
    context.addPath(CGPath(roundedRect: square, cornerWidth: 185 * unit, cornerHeight: 185 * unit, transform: nil))
    context.setFillColor(CGColor(gray: 0.03, alpha: 1))
    context.fillPath()
    let pitch = square.width / 10.5, dot = pitch * 0.82
    for y in 0..<7 {
        for x in 0..<7 {
            let isLit = rows[y][x] == "#"
            // Unlit dots only blur the symbol when the icon is small.
            guard isLit || size >= 128 else { continue }
            context.setFillColor(CGColor(gray: isLit ? 1 : 0.15, alpha: 1))
            context.fillEllipse(in: CGRect(x: square.midX + CGFloat(x - 3) * pitch - dot / 2, y: square.midY - CGFloat(y - 3) * pitch - dot / 2, width: dot, height: dot))
        }
    }
    return NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
}

let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
let set = FileManager.default.temporaryDirectory.appending(path: "Pips-\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    try icon(points).write(to: set.appending(path: "icon_\(points)x\(points).png"))
    try icon(points * 2).write(to: set.appending(path: "icon_\(points)x\(points)@2x.png"))
}
let tool = try Process.run(URL(fileURLWithPath: "/usr/bin/iconutil"), arguments: ["-c", "icns", set.path, "-o", folder.appending(path: "Pips.icns").path])
tool.waitUntilExit()
try FileManager.default.removeItem(at: set)
exit(tool.terminationStatus)
