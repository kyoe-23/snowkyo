// 앱 아이콘(PNG 묶음)을 그린다: swift scripts/make-icon.swift <출력 .iconset 폴더>
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func render(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px)
    let inset = s * 0.1
    let rect = NSRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let shape = NSBezierPath(roundedRect: rect, xRadius: rect.width * 0.225, yRadius: rect.width * 0.225)
    NSGradient(colors: [NSColor(calibratedRed: 0.16, green: 0.24, blue: 0.42, alpha: 1),
                        NSColor(calibratedRed: 0.42, green: 0.56, blue: 0.78, alpha: 1)])!
        .draw(in: shape, angle: 90)

    // 아래쪽에 쌓인 눈
    NSGraphicsContext.saveGraphicsState()
    shape.addClip()
    let drift = NSBezierPath()
    drift.move(to: NSPoint(x: rect.minX, y: rect.minY))
    drift.line(to: NSPoint(x: rect.minX, y: rect.minY + rect.height * 0.16))
    drift.curve(to: NSPoint(x: rect.maxX, y: rect.minY + rect.height * 0.2),
                controlPoint1: NSPoint(x: rect.minX + rect.width * 0.35, y: rect.minY + rect.height * 0.28),
                controlPoint2: NSPoint(x: rect.minX + rect.width * 0.6, y: rect.minY + rect.height * 0.08))
    drift.line(to: NSPoint(x: rect.maxX, y: rect.minY))
    drift.close()
    NSColor(calibratedWhite: 0.98, alpha: 1).setFill()
    drift.fill()
    NSGraphicsContext.restoreGraphicsState()

    // 눈송이 기호
    let config = NSImage.SymbolConfiguration(pointSize: s * 0.42, weight: .medium)
        .applying(.init(paletteColors: [.white]))
    if let flake = NSImage(systemSymbolName: "snowflake", accessibilityDescription: nil)?
        .withSymbolConfiguration(config) {
        let fs = flake.size
        flake.draw(in: NSRect(x: (s - fs.width) / 2, y: (s - fs.height) / 2 + s * 0.05,
                              width: fs.width, height: fs.height))
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for base in [16, 32, 128, 256, 512] {
    try render(base).write(to: out.appendingPathComponent("icon_\(base)x\(base).png"))
    try render(base * 2).write(to: out.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
