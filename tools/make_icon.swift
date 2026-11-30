// Rasterizes Icon/AppIcon.svg into Icon/AppIcon.iconset and builds Resources/AppIcon.icns.
// Usage: swift tools/make_icon.swift [--preview]
//   --preview also writes docs/snapshots/icon-preview.png (sizes on light and dark backgrounds).
import AppKit

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let svgURL = root.appendingPathComponent("Icon/AppIcon.svg")
let iconsetURL = root.appendingPathComponent("Icon/AppIcon.iconset")
let icnsURL = root.appendingPathComponent("Resources/AppIcon.icns")
let previewURL = root.appendingPathComponent("docs/snapshots/icon-preview.png")

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

func render(_ image: NSImage, pixels: Int) -> NSBitmapImageRep {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    ) else { fail("cannot allocate \(pixels)px bitmap") }
    rep.size = NSSize(width: pixels, height: pixels)
    guard let context = NSGraphicsContext(bitmapImageRep: rep) else { fail("no graphics context") }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    context.imageInterpolation = .high
    NSColor.clear.set()
    NSRect(x: 0, y: 0, width: pixels, height: pixels).fill()
    image.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels), from: .zero, operation: .sourceOver, fraction: 1)
    context.flushGraphics()
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

func pngData(_ rep: NSBitmapImageRep) -> Data {
    guard let data = rep.representation(using: .png, properties: [:]) else { fail("PNG encoding failed") }
    return data
}

guard let master = NSImage(contentsOf: svgURL) else { fail("cannot load \(svgURL.path)") }

// Iconset entries: file name -> pixel size.
let entries: [(String, Int)] = [
    ("icon_16x16.png", 16), ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32), ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256), ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512), ("icon_512x512@2x.png", 1024),
]

try? FileManager.default.removeItem(at: iconsetURL)
do {
    try FileManager.default.createDirectory(at: iconsetURL, withIntermediateDirectories: true)
    for (name, pixels) in entries {
        try pngData(render(master, pixels: pixels)).write(to: iconsetURL.appendingPathComponent(name))
    }
    try FileManager.default.createDirectory(at: icnsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
} catch {
    fail("iconset write failed: \(error)")
}

let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconsetURL.path, "-o", icnsURL.path]
do { try iconutil.run() } catch { fail("cannot run iconutil: \(error)") }
iconutil.waitUntilExit()
guard iconutil.terminationStatus == 0 else { fail("iconutil failed with status \(iconutil.terminationStatus)") }
print("wrote \(icnsURL.path)")

if CommandLine.arguments.contains("--preview") {
    let sizes = [1024, 256, 64, 32, 16]
    let pad = 60, gap = 60, labelHeight = 56
    let rowHeight = 1024 + 2 * pad + labelHeight
    let labelFont = NSFont.monospacedSystemFont(ofSize: 26, weight: .regular)
    let columnWidths = sizes.map { size -> CGFloat in
        max(CGFloat(size), ("\(size) px" as NSString).size(withAttributes: [.font: labelFont]).width)
    }
    let width = Int(columnWidths.reduce(0, +)) + gap * (sizes.count - 1) + 2 * pad
    let rows: [(NSColor, NSColor)] = [
        (NSColor(srgbRed: 0.95, green: 0.95, blue: 0.97, alpha: 1), NSColor(white: 0.25, alpha: 1)),
        (NSColor(srgbRed: 0.11, green: 0.11, blue: 0.12, alpha: 1), NSColor(white: 0.75, alpha: 1)),
    ]
    let height = rowHeight * rows.count
    guard let sheet = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    ) else { fail("cannot allocate preview bitmap") }
    guard let context = NSGraphicsContext(bitmapImageRep: sheet) else { fail("no graphics context") }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    context.imageInterpolation = .high
    let rowH = CGFloat(rowHeight), padF = CGFloat(pad), labelH = CGFloat(labelHeight), gapF = CGFloat(gap)
    for (row, (background, labelColor)) in rows.enumerated() {
        // Row 0 is drawn at the top of the image; NSImage coordinates start at the bottom.
        let rowBottom = CGFloat(height) - CGFloat(row + 1) * rowH
        background.set()
        NSRect(x: 0, y: rowBottom, width: CGFloat(width), height: rowH).fill()
        var x = padF
        for (index, size) in sizes.enumerated() {
            let side = CGFloat(size)
            master.draw(in: NSRect(x: x, y: rowBottom + labelH + padF, width: side, height: side), from: .zero, operation: .sourceOver, fraction: 1)
            let attributes: [NSAttributedString.Key: Any] = [.font: labelFont, .foregroundColor: labelColor]
            ("\(size) px" as NSString).draw(at: NSPoint(x: x, y: rowBottom + padF / 2), withAttributes: attributes)
            x += columnWidths[index] + gapF
        }
    }
    context.flushGraphics()
    NSGraphicsContext.restoreGraphicsState()
    try? FileManager.default.createDirectory(at: previewURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    do { try pngData(sheet).write(to: previewURL) } catch { fail("preview write failed: \(error)") }
    print("wrote \(previewURL.path)")
}
