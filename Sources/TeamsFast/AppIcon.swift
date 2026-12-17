import AppKit
import Foundation

@MainActor
enum AppIcon {
    static func image(size: CGFloat = 1024, paddedForDock: Bool = true) -> NSImage {
        let img = NSImage(size: NSSize(width: size, height: size))
        img.lockFocusFlipped(false)
        if let ctx = NSGraphicsContext.current?.cgContext {
            draw(in: ctx, size: size, paddedForDock: paddedForDock)
        }
        img.unlockFocus()
        return img
    }

    static func writePNG(to path: String, size: Int = 1024) -> Bool {
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: size,
            pixelsHigh: size,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ), let graphicsContext = NSGraphicsContext(bitmapImageRep: rep) else {
            return false
        }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphicsContext
        draw(in: graphicsContext.cgContext, size: CGFloat(size), paddedForDock: true)
        NSGraphicsContext.restoreGraphicsState()

        guard let pngData = rep.representation(using: .png, properties: [:]) else { return false }
        let url = URL(fileURLWithPath: path)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try pngData.write(to: url)
            return true
        } catch {
            return false
        }
    }

    private static func draw(in ctx: CGContext, size: CGFloat, paddedForDock: Bool) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        let inset = paddedForDock ? size * 0.097 : 0
        let scale = (size - 2 * inset) / 216
        ctx.translateBy(x: inset, y: size - inset)
        ctx.scaleBy(x: scale, y: -scale)

        func color(_ rgb: Int) -> CGColor {
            CGColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
                    blue: CGFloat(rgb & 255) / 255, alpha: 1)
        }
        func rounded(_ rect: CGRect, radius: CGFloat) -> CGPath {
            CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        }
        func shade(_ path: CGPath, _ colors: [Int], from: CGPoint, to: CGPoint) {
            let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      colors: colors.map(color) as CFArray, locations: nil)!
            ctx.saveGState()
            ctx.addPath(path)
            ctx.clip()
            ctx.drawLinearGradient(gradient, start: from, end: to,
                                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            ctx.restoreGState()
        }

        let base = CGMutablePath()
        base.move(to: CGPoint(x: 108, y: 0))
        var corner = CGAffineTransform.identity
        for _ in 0..<4 {
            base.addLine(to: CGPoint(x: 143, y: 0), transform: corner)
            base.addCurve(to: CGPoint(x: 201, y: 15), control1: CGPoint(x: 174, y: 0),
                          control2: CGPoint(x: 188, y: 2), transform: corner)
            base.addCurve(to: CGPoint(x: 216, y: 73), control1: CGPoint(x: 214, y: 28),
                          control2: CGPoint(x: 216, y: 42), transform: corner)
            corner = corner.translatedBy(x: 216, y: 0).rotated(by: .pi / 2)
        }
        base.closeSubpath()
        ctx.saveGState()
        if paddedForDock {
            ctx.setShadow(offset: CGSize(width: 0, height: -size * 0.012),
                          blur: size * 0.025, color: CGColor(gray: 0, alpha: 0.24))
        }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.addPath(base)
        ctx.fillPath()
        ctx.restoreGState()

        let back = rounded(CGRect(x: 114, y: 92, width: 72, height: 97), radius: 28)
        shade(back, [0x54ECA2, 0x00BA80, 0x00695D], from: CGPoint(x: 188, y: 95), to: CGPoint(x: 128, y: 165))

        let front = CGMutablePath()
        front.move(to: CGPoint(x: 41, y: 106))
        front.addArc(tangent1End: CGPoint(x: 41, y: 81), tangent2End: CGPoint(x: 66, y: 81), radius: 25)
        front.addLine(to: CGPoint(x: 102, y: 81))
        front.addArc(tangent1End: CGPoint(x: 127, y: 81), tangent2End: CGPoint(x: 127, y: 106), radius: 25)
        front.addLine(to: CGPoint(x: 127, y: 159))
        front.addCurve(to: CGPoint(x: 157, y: 189), control1: CGPoint(x: 127, y: 176), control2: CGPoint(x: 140, y: 189))
        front.addLine(to: CGPoint(x: 85, y: 189))
        front.addArc(tangent1End: CGPoint(x: 41, y: 189), tangent2End: CGPoint(x: 41, y: 145), radius: 44)
        front.closeSubpath()
        shade(front, [0x69F1CE, 0x30DB97, 0x00A779], from: CGPoint(x: 64, y: 85), to: CGPoint(x: 108, y: 189))

        let largeHead = CGPath(ellipseIn: CGRect(x: 62, y: 22, width: 54, height: 54), transform: nil)
        shade(largeHead, [0x86F6CE, 0x36DE9F, 0x00AD76], from: CGPoint(x: 71, y: 28), to: CGPoint(x: 105, y: 74))
        let smallHead = CGPath(ellipseIn: CGRect(x: 127, y: 38, width: 48, height: 49), transform: nil)
        shade(smallHead, [0x64E9B7, 0x17CF99, 0x008575], from: CGPoint(x: 137, y: 40), to: CGPoint(x: 163, y: 87))

        let tile = rounded(CGRect(x: 27, y: 103, width: 70, height: 70), radius: 14)
        shade(tile, [0x10C690, 0x008664, 0x00473E], from: CGPoint(x: 31, y: 103), to: CGPoint(x: 91, y: 173))
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 47.5, y: 119, width: 29, height: 7))
        ctx.fill(CGRect(x: 58, y: 124, width: 8, height: 33))
    }
}
