// Dessine l'icône de l'app (celle d'Android, au format Mac) dans un dossier .iconset : swift make_icon.swift <dossier>
import AppKit

let folder = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

func draw(_ size: CGFloat) {
    // Grille des icônes Mac : carré arrondi de 824 centré dans 1024.
    let unit = size / 1024
    let plate = NSRect(x: 100 * unit, y: 100 * unit, width: 824 * unit, height: 824 * unit)
    let shape = NSBezierPath(roundedRect: plate, xRadius: 185 * unit, yRadius: 185 * unit)
    NSGradient(starting: NSColor(srgbRed: 0x7B / 255, green: 0x4D / 255, blue: 1, alpha: 1),
               ending: NSColor(srgbRed: 0x1B / 255, green: 0x2A / 255, blue: 0x8F / 255, alpha: 1))!.draw(in: shape, angle: -45)

    // Casque de ic_launcher.xml : dessin de 24 de côté, axe vertical vers le bas.
    let scale = 25 * unit
    let transform = NSAffineTransform()
    transform.translateX(by: size / 2 - 12 * scale, yBy: size / 2 + 12.5 * scale)
    transform.scaleX(by: scale, yBy: -scale)
    transform.concat()
    NSColor.white.set()
    let band = NSBezierPath()
    band.move(to: NSPoint(x: 4, y: 15))
    band.line(to: NSPoint(x: 4, y: 12))
    band.appendArc(withCenter: NSPoint(x: 12, y: 12), radius: 8, startAngle: 180, endAngle: 360)
    band.line(to: NSPoint(x: 20, y: 15))
    band.lineWidth = 2
    band.lineCapStyle = .round
    band.stroke()
    for x in [3.0, 15.0] { NSBezierPath(roundedRect: NSRect(x: x, y: 14, width: 6, height: 7), xRadius: 2, yRadius: 2).fill() }
}

for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = points * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
                                      hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        draw(CGFloat(pixels))
        let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        try bitmap.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name))
    }
}
