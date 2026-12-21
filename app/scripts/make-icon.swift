// Draws the app icon (1024 px PNG): a dark rounded square with three
// overlapping profile badges in the profile colors.
//   swift scripts/make-icon.swift out.png
import AppKit

let out = CommandLine.arguments.dropFirst().first ?? "icon.png"
let size: CGFloat = 1024
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
guard let ctx = CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8,
                          bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
    fatalError("no context")
}

func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: r, green: g, blue: b, alpha: a)
}

// Background tile, inset like Apple's icon grid.
let inset: CGFloat = 100
let tile = CGRect(x: inset, y: inset, width: size - 2 * inset, height: size - 2 * inset)
let tilePath = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: rgb(0, 0, 0, 0.35))
ctx.addPath(tilePath)
ctx.setFillColor(rgb(0.13, 0.14, 0.18))
ctx.fillPath()
ctx.restoreGState()
ctx.saveGState()
ctx.addPath(tilePath)
ctx.clip()
let bg = CGGradient(colorsSpace: cs, colors: [rgb(0.22, 0.24, 0.30), rgb(0.11, 0.12, 0.16)] as CFArray,
                    locations: [0, 1])!
ctx.drawLinearGradient(bg, start: CGPoint(x: 0, y: tile.maxY), end: CGPoint(x: 0, y: tile.minY), options: [])
ctx.restoreGState()

// Person glyph inside a colored disc.
func badge(center: CGPoint, radius: CGFloat, color: CGColor) {
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -8), blur: 22, color: rgb(0, 0, 0, 0.45))
    ctx.setFillColor(color)
    ctx.fillEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
    ctx.clip()
    ctx.setFillColor(rgb(1, 1, 1, 0.95))
    let head = radius * 0.30
    ctx.fillEllipse(in: CGRect(x: center.x - head, y: center.y + radius * 0.02, width: head * 2, height: head * 2))
    let body = radius * 0.62
    ctx.fillEllipse(in: CGRect(x: center.x - body, y: center.y - radius * 1.02, width: body * 2, height: body * 1.7))
    ctx.restoreGState()

    ctx.setStrokeColor(rgb(0.13, 0.14, 0.18))
    ctx.setLineWidth(14)
    ctx.strokeEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
}

let r: CGFloat = 170
badge(center: CGPoint(x: 370, y: 590), radius: r, color: rgb(0.33, 0.56, 0.83))   // blue
badge(center: CGPoint(x: 654, y: 590), radius: r, color: rgb(0.36, 0.69, 0.42))   // green
badge(center: CGPoint(x: 512, y: 395), radius: r * 1.08, color: rgb(0.85, 0.47, 0.34)) // orange, front

guard let image = ctx.makeImage(),
      let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: out) as CFURL, "public.png" as CFString, 1, nil) else {
    fatalError("cannot write \(out)")
}
CGImageDestinationAddImage(dest, image, nil)
CGImageDestinationFinalize(dest)
print("wrote \(out)")
