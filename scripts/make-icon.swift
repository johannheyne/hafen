// Zeichnet das Hafen-App-Icon (1024×1024 PNG).
// Aufruf: swift scripts/make-icon.swift <ausgabe.png>   (wird von scripts/make-icon.sh verwendet)
import AppKit
import CoreGraphics

let size: CGFloat = 1024
let out = CommandLine.arguments.dropFirst().first ?? "AppIcon.png"

let space = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0,
                    space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
// Koordinaten wie auf dem Bildschirm: Ursprung oben links, y nach unten.
ctx.translateBy(x: 0, y: size)
ctx.scaleBy(x: 1, y: -1)

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

// macOS-Raster: Icon-Fläche 824×824, zentriert, Eckenradius ~185.
let body = CGRect(x: 100, y: 100, width: 824, height: 824)
let shape = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)

// Schatten unter der Fläche
ctx.saveGState()
// Schatten-Offsets gelten im Geräteraum (nicht gespiegelt): negativ = nach unten.
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: color(0x000000, 0.35))
ctx.addPath(shape)
ctx.setFillColor(color(0x0B2A4A))
ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(shape)
ctx.clip()

// Hintergrund: Nachthimmel → Hafenblau
let sky = CGGradient(colorsSpace: space, colors: [color(0x0E3A66), color(0x1667A8), color(0x1E86C8)] as CFArray,
                     locations: [0, 0.6, 1])!
ctx.drawLinearGradient(sky, start: CGPoint(x: 512, y: 100), end: CGPoint(x: 512, y: 924), options: [])

// Wellen (drei Lagen, nach vorne heller)
func wave(baseY: CGFloat, amplitude: CGFloat, wavelength: CGFloat, phase: CGFloat, fill: CGColor) {
    let path = CGMutablePath()
    path.move(to: CGPoint(x: 0, y: size))
    path.addLine(to: CGPoint(x: 0, y: baseY))
    var x: CGFloat = 0
    while x <= size {
        let y = baseY + amplitude * sin((x / wavelength) * 2 * .pi + phase)
        path.addLine(to: CGPoint(x: x, y: y))
        x += 4
    }
    path.addLine(to: CGPoint(x: size, y: size))
    path.closeSubpath()
    ctx.addPath(path)
    ctx.setFillColor(fill)
    ctx.fillPath()
}
wave(baseY: 735, amplitude: 16, wavelength: 260, phase: 0.6, fill: color(0x2FA7E0, 0.55))
wave(baseY: 780, amplitude: 18, wavelength: 300, phase: 2.4, fill: color(0x46C2EE, 0.65))
wave(baseY: 835, amplitude: 14, wavelength: 240, phase: 4.1, fill: color(0x7FDBF7, 0.75))
ctx.restoreGState()

// Anker (weiß, mit leichtem Schatten)
ctx.saveGState()
ctx.addPath(shape)
ctx.clip()
ctx.setShadow(offset: CGSize(width: 0, height: -8), blur: 18, color: color(0x06203A, 0.45))
ctx.beginTransparencyLayer(auxiliaryInfo: nil)

let white = color(0xFFFFFF)
ctx.setStrokeColor(white)
ctx.setFillColor(white)
ctx.setLineCap(.round)
ctx.setLineJoin(.round)

let cx: CGFloat = 512
// Ring
ctx.setLineWidth(30)
ctx.strokeEllipse(in: CGRect(x: cx - 50, y: 232, width: 100, height: 100))
// Schaft (oben gerade abgeschnitten, damit er sauber am Ring ansetzt)
ctx.setLineWidth(40)
ctx.setLineCap(.butt)
ctx.move(to: CGPoint(x: cx, y: 340))
ctx.addLine(to: CGPoint(x: cx, y: 742))
ctx.strokePath()
ctx.setLineCap(.round)
// Querbalken (Stock)
ctx.setLineWidth(36)
ctx.move(to: CGPoint(x: cx - 125, y: 410))
ctx.addLine(to: CGPoint(x: cx + 125, y: 410))
ctx.strokePath()
// Arme: Bogen unten
let armRadius: CGFloat = 215
let armCenter = CGPoint(x: cx, y: 530)
let startAngle: CGFloat = .pi * 0.16    // rechts
let endAngle: CGFloat = .pi * 0.84      // links
ctx.setLineWidth(40)
ctx.addArc(center: armCenter, radius: armRadius, startAngle: startAngle, endAngle: endAngle, clockwise: false)
ctx.strokePath()
// Flunken (Pfeilspitzen an den Bogenenden, nach außen-oben zeigend)
func fluke(at angle: CGFloat, outward: CGFloat) {
    let tip = CGPoint(x: armCenter.x + armRadius * cos(angle), y: armCenter.y + armRadius * sin(angle))
    let p = CGMutablePath()
    p.move(to: CGPoint(x: tip.x + outward * 30, y: tip.y - 78))           // Spitze
    p.addLine(to: CGPoint(x: tip.x + outward * 62, y: tip.y + 24))        // außen
    p.addLine(to: CGPoint(x: tip.x - outward * 46, y: tip.y + 2))         // innen
    p.closeSubpath()
    ctx.addPath(p)
    ctx.fillPath()
}
fluke(at: startAngle, outward: 1)
fluke(at: endAngle, outward: -1)

ctx.endTransparencyLayer()
ctx.restoreGState()

// Dezenter Glanz oben
ctx.saveGState()
ctx.addPath(shape)
ctx.clip()
let gloss = CGGradient(colorsSpace: space, colors: [color(0xFFFFFF, 0.16), color(0xFFFFFF, 0)] as CFArray,
                       locations: [0, 1])!
ctx.drawLinearGradient(gloss, start: CGPoint(x: 512, y: 100), end: CGPoint(x: 512, y: 470), options: [])
ctx.restoreGState()

let image = ctx.makeImage()!
let rep = NSBitmapImageRep(cgImage: image)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("✓ \(out)")
