import Cocoa

let size = 1024
let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: size,
    pixelsHigh: size,
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .calibratedRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
)!

NSGraphicsContext.saveGraphicsState()
let ctx = NSGraphicsContext(bitmapImageRep: rep)!
NSGraphicsContext.current = ctx
let cg = ctx.cgContext

// 1. macOS Standard Squircle Bounds (824x824 centered inside 1024x1024) — Crisp Matte Off-White (#F6F7F8)
let iconRect = NSRect(x: 100, y: 100, width: 824, height: 824)
let bgPath = NSBezierPath(roundedRect: iconRect, xRadius: 185, yRadius: 185)
NSColor(srgbRed: 0.965, green: 0.969, blue: 0.973, alpha: 1.0).setFill()
bgPath.fill()

// Subtle matte neutral edge line (matches MacMerge v2.4)
NSColor(srgbRed: 0.865, green: 0.875, blue: 0.890, alpha: 1.0).setStroke()
let edgePath = NSBezierPath(roundedRect: iconRect.insetBy(dx: 1.5, dy: 1.5), xRadius: 183.5, yRadius: 183.5)
edgePath.lineWidth = 3.0
edgePath.stroke()

// Palette (Pure Flat Matte — Zero Gloss, Zero Gradient)
let petalOutlineCol = NSColor(srgbRed: 0.784, green: 0.369, blue: 0.169, alpha: 1.0) // #C85E2B
let petalFillCol    = NSColor(srgbRed: 0.933, green: 0.494, blue: 0.286, alpha: 1.0) // #EE7E49
let nibDarkCol      = NSColor(srgbRed: 0.149, green: 0.196, blue: 0.247, alpha: 1.0) // #26323F

// 2. Flat 5-Petal Apricot Blossom Silhouette (Seamless Two-Tone Rim, Zero Floating Wedges)
let center = CGPoint(x: 512, y: 496)

func makePetalPath(tipRadius: CGFloat, halfWidth: CGFloat, baseWidth: CGFloat) -> NSBezierPath {
    let p = NSBezierPath()
    p.move(to: NSPoint(x: -baseWidth, y: 0))
    p.curve(
        to: NSPoint(x: -halfWidth, y: tipRadius * 0.62),
        controlPoint1: NSPoint(x: -baseWidth * 1.35, y: tipRadius * 0.22),
        controlPoint2: NSPoint(x: -halfWidth * 1.08, y: tipRadius * 0.42)
    )
    p.curve(
        to: NSPoint(x: 0, y: tipRadius),
        controlPoint1: NSPoint(x: -halfWidth * 0.94, y: tipRadius * 0.88),
        controlPoint2: NSPoint(x: -halfWidth * 0.46, y: tipRadius)
    )
    p.curve(
        to: NSPoint(x: halfWidth, y: tipRadius * 0.62),
        controlPoint1: NSPoint(x: halfWidth * 0.46, y: tipRadius),
        controlPoint2: NSPoint(x: halfWidth * 0.94, y: tipRadius * 0.88)
    )
    p.curve(
        to: NSPoint(x: baseWidth, y: 0),
        controlPoint1: NSPoint(x: halfWidth * 1.08, y: tipRadius * 0.42),
        controlPoint2: NSPoint(x: baseWidth * 1.35, y: tipRadius * 0.22)
    )
    p.close()
    return p
}

// Outer terracotta blossom silhouette
petalOutlineCol.setFill()
NSBezierPath(ovalIn: NSRect(x: center.x - 148, y: center.y - 148, width: 296, height: 296)).fill()
let outerPetal = makePetalPath(tipRadius: 296, halfWidth: 136, baseWidth: 68)
for k in 0..<5 {
    cg.saveGState()
    cg.translateBy(x: center.x, y: center.y)
    cg.rotate(by: CGFloat(k) * (.pi * 2.0 / 5.0))
    outerPetal.fill()
    cg.restoreGState()
}

// Inner warm apricot-coral blossom fill (naturally forms crisp continuous terracotta rim + petal clefts!)
petalFillCol.setFill()
NSBezierPath(ovalIn: NSRect(x: center.x - 106, y: center.y - 106, width: 212, height: 212)).fill()
let innerPetal = makePetalPath(tipRadius: 266, halfWidth: 108, baseWidth: 46)
for k in 0..<5 {
    cg.saveGState()
    cg.translateBy(x: center.x, y: center.y)
    cg.rotate(by: CGFloat(k) * (.pi * 2.0 / 5.0))
    innerPetal.fill()
    cg.restoreGState()
}

// 3. Minimalist Flat Dark Slate-Charcoal Fountain Pen Nib Integrated at Center
cg.saveGState()

// Upper nib blade
let nibBody = NSBezierPath()
nibBody.move(to: NSPoint(x: 512, y: 650))   // Sharp tip
nibBody.line(to: NSPoint(x: 422, y: 484))   // Left shoulder
nibBody.line(to: NSPoint(x: 462, y: 366))   // Left waist
nibBody.line(to: NSPoint(x: 562, y: 366))   // Right waist
nibBody.line(to: NSPoint(x: 602, y: 484))   // Right shoulder
nibBody.close()
nibDarkCol.setFill()
nibBody.fill()

// Clean horizontal apricot collar gap between 344 and 366
petalFillCol.setFill()
NSRect(x: 458, y: 344, width: 108, height: 22).fill()

// Lower nib collar / stem flush with lower petal base
let nibBase = NSBezierPath()
nibBase.move(to: NSPoint(x: 462, y: 344))
nibBase.line(to: NSPoint(x: 562, y: 344))
nibBase.line(to: NSPoint(x: 576, y: 224))
nibBase.line(to: NSPoint(x: 448, y: 224))
nibBase.close()
nibDarkCol.setFill()
nibBase.fill()

// Nib breather hole & center slit cut out in warm apricot-coral
petalFillCol.setFill()
NSBezierPath(ovalIn: NSRect(x: 512 - 22, y: 492 - 22, width: 44, height: 44)).fill()
NSRect(x: 512 - 7, y: 504, width: 14, height: 150).fill()

cg.restoreGState()
NSGraphicsContext.restoreGraphicsState()

if let png = rep.representation(using: .png, properties: [:]), CommandLine.arguments.count > 1 {
    try? png.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
}
