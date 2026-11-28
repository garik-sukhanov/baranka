#!/usr/bin/env swift
import AppKit

// Иконка: тёмно-красный скруглённый квадрат с белым трёхспицевым рулём и красной меткой верха.
func renderIcon(size: CGFloat) -> Data? {
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                                     pixelsWide: Int(size), pixelsHigh: Int(size),
                                     bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                     isPlanar: false, colorSpaceName: .deviceRGB,
                                     bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    defer { NSGraphicsContext.restoreGraphicsState() }
    guard let ctx = NSGraphicsContext.current?.cgContext else { return nil }

    let inset = size * 0.055
    let rect = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
    let shape = NSBezierPath(roundedRect: rect, xRadius: size * 0.225, yRadius: size * 0.225)
    ctx.saveGState()
    shape.addClip()
    let colors = [NSColor(calibratedRed: 0.20, green: 0.21, blue: 0.25, alpha: 1).cgColor,
                  NSColor(calibratedRed: 0.08, green: 0.08, blue: 0.10, alpha: 1).cgColor]
    if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: [0, 1]) {
        ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: size), end: CGPoint(x: size, y: 0), options: [])
    }
    ctx.restoreGState()

    let c = CGPoint(x: size / 2, y: size / 2)
    let r = size * 0.31
    let white = NSColor(calibratedWhite: 0.96, alpha: 1)
    ctx.translateBy(x: c.x, y: c.y)
    ctx.rotate(by: -0.26) // руль чуть повёрнут — «в движении»

    // Обод.
    ctx.setStrokeColor(white.cgColor)
    ctx.setLineWidth(size * 0.07)
    ctx.strokeEllipse(in: CGRect(x: -r, y: -r, width: r * 2, height: r * 2))

    // Три спицы: влево, вправо, вниз.
    ctx.setLineCap(.round)
    ctx.setLineWidth(size * 0.06)
    for a in [CGFloat.pi, 0, -CGFloat.pi / 2] {
        ctx.move(to: .zero)
        ctx.addLine(to: CGPoint(x: cos(a) * r, y: sin(a) * r))
    }
    ctx.strokePath()

    // Ступица.
    white.setFill()
    let hub = size * 0.11
    ctx.fillEllipse(in: CGRect(x: -hub, y: -hub, width: hub * 2, height: hub * 2))

    // Красная метка верха на ободе.
    NSColor(calibratedRed: 0.93, green: 0.20, blue: 0.20, alpha: 1).setFill()
    let mw = size * 0.075, mh = size * 0.1
    let mark = NSBezierPath(roundedRect: CGRect(x: -mw / 2, y: r - mh / 2, width: mw, height: mh),
                            xRadius: mw / 2, yRadius: mw / 2)
    mark.fill()

    return rep.representation(using: .png, properties: [:])
}

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."
for s in [16, 32, 64, 128, 256, 512, 1024] {
    if let data = renderIcon(size: CGFloat(s)) {
        try? data.write(to: URL(fileURLWithPath: "\(out)/icon_\(s)x\(s).png"))
    }
}
print("ok")
