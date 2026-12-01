// Renders the DMG window background: a cool mid-grey with a faint grid and a row
// of green chevrons from the app icon to the Applications link.
// Usage: swift dmg-background.swift <output.png> <scale>
import AppKit

let args = CommandLine.arguments
let output = URL(fileURLWithPath: args[1])
let scale = CGFloat(Double(args[2]) ?? 1)

// Points. Must match window_rect and icon_locations in dmg-settings.py.
let size = CGSize(width: 640, height: 400)
let iconCenterY: CGFloat = 180 // from the top

// The grey sits at relative luminance ~0.18, so Finder's black (light mode) and
// white (dark mode) labels both have about 4.5:1 contrast.
let background = NSColor(srgbRed: 0x73 / 255, green: 0x78 / 255, blue: 0x84 / 255, alpha: 1)
let gridLine = NSColor(white: 1, alpha: 0.07)
let green = NSColor(srgbRed: 0xa8 / 255, green: 0xeb / 255, blue: 0xb3 / 255, alpha: 1)

let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
rep.size = size

NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

background.setFill()
NSRect(origin: .zero, size: size).fill()

// Faint grid, one device pixel wide.
gridLine.setFill()
let cell: CGFloat = 20
let line = 1 / scale
for x in stride(from: cell, to: size.width, by: cell) {
    NSRect(x: x, y: 0, width: line, height: size.height).fill()
}
for y in stride(from: cell, to: size.height, by: cell) {
    NSRect(x: 0, y: y, width: size.width, height: line).fill()
}

// Five chevrons, fading in towards Applications.
let config = NSImage.SymbolConfiguration(pointSize: 26, weight: .bold)
    .applying(NSImage.SymbolConfiguration(paletteColors: [green]))
let chevron = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil)!
    .withSymbolConfiguration(config)!
let step: CGFloat = 22
let count = 5
let centerY = size.height - iconCenterY
let startX = size.width / 2 - step * CGFloat(count - 1) / 2
for i in 0..<count {
    let center = CGPoint(x: startX + step * CGFloat(i), y: centerY)
    let rect = NSRect(
        x: center.x - chevron.size.width / 2, y: center.y - chevron.size.height / 2,
        width: chevron.size.width, height: chevron.size.height)
    chevron.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 0.2 + 0.2 * CGFloat(i))
}

NSGraphicsContext.restoreGraphicsState()
try rep.representation(using: .png, properties: [:])!.write(to: output)
