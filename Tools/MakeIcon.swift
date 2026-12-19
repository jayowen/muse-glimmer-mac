import AppKit

guard (2...3).contains(CommandLine.arguments.count) else {
    FileHandle.standardError.write(Data("Usage: swift Tools/MakeIcon.swift <destination.iconset> [app.icns]\n".utf8))
    exit(64)
}

let destination = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let sizes = [16, 32, 128, 256, 512]
var icon: CGImageDestination?
if CommandLine.arguments.count == 3 {
    let url = URL(fileURLWithPath: CommandLine.arguments[2])
    icon = CGImageDestinationCreateWithURL(url as CFURL, "com.apple.icns" as CFString, sizes.count * 2, nil)
    guard icon != nil else { throw CocoaError(.fileWriteUnknown) }
}

func color(_ rgb: Int, _ alpha: CGFloat = 1) -> CGColor {
    let components = [16, 8, 0].map { CGFloat((rgb >> $0) & 255) / 255 } + [alpha]
    return CGColor(colorSpace: space, components: components)!
}

func gradient(_ colors: [CGColor]) -> CGGradient {
    CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil)!
}

func glimmer(_ center: CGPoint, _ w: CGFloat, _ h: CGFloat) -> CGPath {
    let shape = CGMutablePath()
    shape.move(to: CGPoint(x: center.x, y: center.y + h))
    for quadrant in 0..<4 {
        let signX: CGFloat = quadrant < 2 ? 1 : -1
        let signY: CGFloat = (quadrant == 0 || quadrant == 3) ? 1 : -1
        let v = CGPoint(x: center.x, y: center.y + signY * h)
        let u = CGPoint(x: center.x + signX * w, y: center.y)
        let a = CGPoint(x: v.x + signX * w * 0.14, y: v.y - signY * h * 0.74)
        let b = CGPoint(x: u.x - signX * w * 0.74, y: u.y + signY * h * 0.14)
        if quadrant.isMultiple(of: 2) {
            shape.addCurve(to: u, control1: a, control2: b)
        } else {
            shape.addCurve(to: v, control1: b, control2: a)
        }
    }
    shape.closeSubpath()
    return shape
}

func drawIcon(in ctx: CGContext, size: Int) {
    func fillGradient(_ path: CGPath, _ colors: [CGColor], from: CGPoint, to: CGPoint) {
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        ctx.drawLinearGradient(gradient(colors), start: from, end: to,
                               options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        ctx.restoreGState()
    }
    func glow(_ x: CGFloat, _ y: CGFloat, radius: CGFloat, rgb: Int, alpha: CGFloat) {
        let center = CGPoint(x: x, y: y)
        let colors = [color(rgb, alpha), color(rgb, alpha * 0.48), color(rgb, 0)]
        ctx.drawRadialGradient(gradient(colors), startCenter: center, startRadius: 0,
                               endCenter: center, endRadius: radius, options: [])
    }

    let scale = CGFloat(size) / 1024
    ctx.scaleBy(x: scale, y: scale)

    // Rounded tile with a soft, continuous transition between each side and corner.
    let tile = CGMutablePath()
    tile.move(to: CGPoint(x: 100, y: 512))
    for i in 0..<4 {
        let t = CGAffineTransform(translationX: 512, y: 512)
            .rotated(by: CGFloat(i) * .pi / 2).translatedBy(x: -512, y: -512)
        tile.addLine(to: CGPoint(x: 100, y: 360), transform: t)
        tile.addCurve(to: CGPoint(x: 360, y: 100), control1: CGPoint(x: 100, y: 163),
                      control2: CGPoint(x: 163, y: 100), transform: t)
        tile.addLine(to: CGPoint(x: 512, y: 100), transform: t)
    }
    tile.closeSubpath()
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -13 * scale), blur: 24 * scale,
                  color: color(0x06082C, 0.38))
    ctx.setFillColor(color(0x1B1640))
    ctx.addPath(tile)
    ctx.fillPath()
    ctx.restoreGState()

    ctx.addPath(tile)
    ctx.clip()
    fillGradient(tile, [color(0x2C386E), color(0x0C1032), color(0x211351)],
                 from: CGPoint(x: 230, y: 900), to: CGPoint(x: 650, y: 100))
    glow(80, 790, radius: 555, rgb: 0x4687E7, alpha: 0.63)
    glow(785, 31, radius: 628, rgb: 0x8B52FF, alpha: 0.89)
    glow(509, 554, radius: 384, rgb: 0x544FCF, alpha: 0.44)
    glow(833, 878, radius: 343, rgb: 0xB71AFF, alpha: 0.21)

    // The path of light passes behind the central star.
    ctx.saveGState()
    ctx.translateBy(x: 512, y: 505)
    ctx.rotate(by: .pi / 6.0)
    let orbit = CGMutablePath()
    orbit.addEllipse(in: CGRect(x: -376, y: -126, width: 752, height: 252))
    orbit.addEllipse(in: CGRect(x: -354, y: -97, width: 698, height: 211))
    ctx.addPath(orbit)
    ctx.clip(using: .evenOdd)
    ctx.drawLinearGradient(gradient([color(0x94DCFF, 0.93), color(0x6176FF, 0.05),
                                     color(0xB794FF, 0.87)]),
                           start: CGPoint(x: -340, y: -26), end: CGPoint(x: 363, y: 79),
                           options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    ctx.restoreGState()

    let main = glimmer(CGPoint(x: 488, y: 501), 264, 316)
    let little = glimmer(CGPoint(x: 713, y: 703), 78, 95)
    for star in [main, little] {
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: 41 * scale, color: color(0x80C4FF, 0.74))
        ctx.setFillColor(color(0xD7FBFF))
        ctx.addPath(star)
        ctx.fillPath()
        ctx.restoreGState()
    }
    fillGradient(main, [color(0xFFFCE8), color(0xF9FCFF), color(0x8CEBFF)],
                 from: CGPoint(x: 402, y: 715), to: CGPoint(x: 554, y: 274))
    fillGradient(little, [color(0xFFFEEA), color(0xDCD3FF)],
                 from: CGPoint(x: 700, y: 790), to: CGPoint(x: 680, y: 653))
    ctx.setStrokeColor(color(0xFFFFFF, 0.2))
    ctx.setLineWidth(5)
    ctx.addPath(tile)
    ctx.strokePath()
}

for points in sizes {
    for density in [1, 2] {
        let size = points * density
        let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                            bytesPerRow: size * 4, space: space,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        drawIcon(in: ctx, size: size)
        let image = ctx.makeImage()!
        if let icon {
            let dpi = 72 * density
            let props = [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi]
            CGImageDestinationAddImage(icon, image, props as CFDictionary)
        }
        let rep = NSBitmapImageRep(cgImage: image)
        rep.size = NSSize(width: points, height: points)
        let file = "icon_\(points)x\(points)\(density == 2 ? "@2x" : "").png"
        try rep.representation(using: .png, properties: [:])!.write(to: destination.appendingPathComponent(file))
    }
}
if let icon, !CGImageDestinationFinalize(icon) { throw CocoaError(.fileWriteUnknown) }
