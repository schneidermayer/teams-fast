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
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let inset = paddedForDock ? size * 0.097 : 0
        let cardRect = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
        let cornerRadius = cardRect.width * 0.225
        let cardPath = CGPath(roundedRect: cardRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

        // Outer macOS dock shadow
        if paddedForDock {
            ctx.saveGState()
            ctx.setShadow(
                offset: CGSize(width: 0, height: -size * 0.016),
                blur: size * 0.036,
                color: CGColor(red: 0.06, green: 0.07, blue: 0.22, alpha: 0.34)
            )
            ctx.addPath(cardPath)
            ctx.setFillColor(CGColor(red: 0.24, green: 0.25, blue: 0.56, alpha: 1))
            ctx.fillPath()
            ctx.restoreGState()
        }

        // Clip interior to squircle
        ctx.saveGState()
        ctx.addPath(cardPath)
        ctx.clip()

        // Diagonal Teams indigo -> blurple gradient background
        let bgColors = [
            CGColor(red: 0.23, green: 0.24, blue: 0.56, alpha: 1), // #3B3D8F
            CGColor(red: 0.36, green: 0.38, blue: 0.78, alpha: 1), // #5B61C7
            CGColor(red: 0.44, green: 0.47, blue: 0.86, alpha: 1), // #7078DB
        ] as CFArray
        if let gradient = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0, 0.58, 1]) {
            ctx.drawLinearGradient(
                gradient,
                start: CGPoint(x: cardRect.minX, y: cardRect.maxY),
                end: CGPoint(x: cardRect.maxX, y: cardRect.minY),
                options: []
            )
        }

        // Subtle top-left glass sheen
        let sheenColors = [
            CGColor(red: 1, green: 1, blue: 1, alpha: 0.16),
            CGColor(red: 1, green: 1, blue: 1, alpha: 0.0),
        ] as CFArray
        if let sheen = CGGradient(colorsSpace: colorSpace, colors: sheenColors, locations: [0, 1]) {
            ctx.drawLinearGradient(
                sheen,
                start: CGPoint(x: cardRect.midX, y: cardRect.maxY),
                end: CGPoint(x: cardRect.midX, y: cardRect.midY),
                options: []
            )
        }

        let u = cardRect.width
        let ox = cardRect.minX
        let oy = cardRect.minY

        // Back-right smaller teammate figure (pale periwinkle)
        drawTeammate(
            in: ctx,
            headCenter: CGPoint(x: ox + u * 0.78, y: oy + u * 0.68),
            headRadius: u * 0.088,
            bodyRect: CGRect(x: ox + u * 0.65, y: oy + u * 0.24, width: u * 0.25, height: u * 0.31),
            bodyRadius: u * 0.095,
            fill: CGColor(red: 0.68, green: 0.71, blue: 0.98, alpha: 0.85)
        )

        // Foreground-right main teammate figure (vibrant lavender-indigo)
        drawTeammate(
            in: ctx,
            headCenter: CGPoint(x: ox + u * 0.60, y: oy + u * 0.71),
            headRadius: u * 0.112,
            bodyRect: CGRect(x: ox + u * 0.41, y: oy + u * 0.19, width: u * 0.36, height: u * 0.37),
            bodyRadius: u * 0.115,
            fill: CGColor(red: 0.51, green: 0.55, blue: 0.94, alpha: 1)
        )

        // Front-left elevated rounded tile holding the geometric "T"
        let tileRect = CGRect(x: ox + u * 0.115, y: oy + u * 0.245, width: u * 0.47, height: u * 0.47)
        let tileRadius = tileRect.width * 0.22
        let tilePath = CGPath(roundedRect: tileRect, cornerWidth: tileRadius, cornerHeight: tileRadius, transform: nil)

        ctx.saveGState()
        ctx.setShadow(
            offset: CGSize(width: u * 0.015, height: -u * 0.025),
            blur: u * 0.055,
            color: CGColor(red: 0.09, green: 0.10, blue: 0.32, alpha: 0.48)
        )
        ctx.addPath(tilePath)
        ctx.setFillColor(CGColor(red: 0.28, green: 0.30, blue: 0.71, alpha: 1))
        ctx.fillPath()
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(tilePath)
        ctx.clip()
        let tileColors = [
            CGColor(red: 0.34, green: 0.36, blue: 0.79, alpha: 1),
            CGColor(red: 0.25, green: 0.27, blue: 0.64, alpha: 1),
        ] as CFArray
        if let tileGrad = CGGradient(colorsSpace: colorSpace, colors: tileColors, locations: [0, 1]) {
            ctx.drawLinearGradient(
                tileGrad,
                start: CGPoint(x: tileRect.minX, y: tileRect.maxY),
                end: CGPoint(x: tileRect.maxX, y: tileRect.minY),
                options: []
            )
        }
        ctx.restoreGState()

        // Crisp subtle highlight border on the front tile
        ctx.addPath(tilePath)
        ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.22))
        ctx.setLineWidth(max(1, u * 0.008))
        ctx.strokePath()

        // Bold geometric white "T" centered inside the tile
        let tW = tileRect.width * 0.56
        let tH = tileRect.height * 0.58
        let barThick = tileRect.width * 0.145
        let barRadius = barThick * 0.34
        let topBar = CGRect(
            x: tileRect.midX - tW * 0.5,
            y: tileRect.midY + tH * 0.5 - barThick,
            width: tW,
            height: barThick
        )
        let stem = CGRect(
            x: tileRect.midX - barThick * 0.5,
            y: tileRect.midY - tH * 0.5,
            width: barThick,
            height: tH - barThick * 0.35
        )
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.98))
        ctx.addPath(CGPath(roundedRect: topBar, cornerWidth: barRadius, cornerHeight: barRadius, transform: nil))
        ctx.addPath(CGPath(roundedRect: stem, cornerWidth: barRadius, cornerHeight: barRadius, transform: nil))
        ctx.fillPath()

        ctx.restoreGState()
    }

    private static func drawTeammate(
        in ctx: CGContext,
        headCenter: CGPoint,
        headRadius: CGFloat,
        bodyRect: CGRect,
        bodyRadius: CGFloat,
        fill: CGColor
    ) {
        ctx.setFillColor(fill)
        let headRect = CGRect(
            x: headCenter.x - headRadius,
            y: headCenter.y - headRadius,
            width: headRadius * 2,
            height: headRadius * 2
        )
        ctx.fillEllipse(in: headRect)
        let bodyPath = CGPath(roundedRect: bodyRect, cornerWidth: bodyRadius, cornerHeight: bodyRadius, transform: nil)
        ctx.addPath(bodyPath)
        ctx.fillPath()
    }
}
