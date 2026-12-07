#!/usr/bin/env swift
import Cocoa
import CoreGraphics

let icnsOutputPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Resources/AppIcon.icns"
let brandOutputPath = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : "Resources/AppBrandIcon.png"
let previewOutputPath = CommandLine.arguments.count > 3 ? CommandLine.arguments[3] : nil

let fm = FileManager.default
let tempDir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("LockItIcon-\(UUID().uuidString).iconset", isDirectory: true)
try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)

func makeCGColor(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1.0) -> CGColor {
    CGColor(srgbRed: r, green: g, blue: b, alpha: a)
}

/// Smooth continuous-feeling macOS app icon squircle.
func makeSquirclePath(in rect: CGRect, radiusRatio: CGFloat = 0.2237) -> CGPath {
    let r = min(rect.width, rect.height) * radiusRatio
    let bezier = NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r)
    let path = CGMutablePath()
    var pts = [NSPoint](repeating: .zero, count: 3)
    for i in 0..<bezier.elementCount {
        switch bezier.element(at: i, associatedPoints: &pts) {
        case .moveTo: path.move(to: pts[0])
        case .lineTo: path.addLine(to: pts[0])
        case .curveTo, .cubicCurveTo: path.addCurve(to: pts[2], control1: pts[0], control2: pts[1])
        case .quadraticCurveTo: path.addQuadCurve(to: pts[1], control: pts[0])
        case .closePath: path.closeSubpath()
        @unknown default: break
        }
    }
    return path
}

/// Sleek chamfered aerospace monolith silhouette with smooth micro-fillets.
func makeChamferedMonolithPath(in rect: CGRect, chamfer: CGFloat) -> CGPath {
    let minX = rect.minX, maxX = rect.maxX
    let minY = rect.minY, maxY = rect.maxY
    let c = min(chamfer, min(rect.width, rect.height) * 0.28)
    let fillet = c * 0.36

    let vertices: [CGPoint] = [
        CGPoint(x: minX + c, y: maxY),
        CGPoint(x: maxX - c, y: maxY),
        CGPoint(x: maxX, y: maxY - c),
        CGPoint(x: maxX, y: minY + c),
        CGPoint(x: maxX - c, y: minY),
        CGPoint(x: minX + c, y: minY),
        CGPoint(x: minX, y: minY + c),
        CGPoint(x: minX, y: maxY - c)
    ]

    let path = CGMutablePath()
    let count = vertices.count
    for i in 0..<count {
        let prev = vertices[(i - 1 + count) % count]
        let curr = vertices[i]
        let next = vertices[(i + 1) % count]

        let v1 = CGPoint(x: prev.x - curr.x, y: prev.y - curr.y)
        let v2 = CGPoint(x: next.x - curr.x, y: next.y - curr.y)
        let len1 = hypot(v1.x, v1.y)
        let len2 = hypot(v2.x, v2.y)
        let f = min(fillet, min(len1, len2) * 0.44)

        let pStart = CGPoint(x: curr.x + v1.x / len1 * f, y: curr.y + v1.y / len1 * f)
        let pEnd = CGPoint(x: curr.x + v2.x / len2 * f, y: curr.y + v2.y / len2 * f)

        if i == 0 { path.move(to: pStart) } else { path.addLine(to: pStart) }
        path.addQuadCurve(to: pEnd, control: curr)
    }
    path.closeSubpath()
    return path
}

/// Renders the refined Space Black Titanium + Smoked Liquid Glass LockIt icon.
func renderIcon(pixelSize: Int, fullBleed: Bool) -> Data {
    let size = CGFloat(pixelSize)
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
    guard let ctx = CGContext(
        data: nil,
        width: pixelSize,
        height: pixelSize,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: bitmapInfo
    ) else {
        fatalError("Failed to create graphics context")
    }

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high

    // Authentic macOS icon canvas geometry (824x824 squircle centered in 1024x1024)
    let inset: CGFloat = fullBleed ? 0 : size * (100.0 / 1024.0)
    let cardRect = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
    let s = cardRect.width
    let cx = cardRect.midX
    let cy = cardRect.midY
    let squircle = fullBleed
        ? CGPath(rect: cardRect, transform: nil)
        : makeSquirclePath(in: cardRect)

    // 1. Ambient macOS icon shadow (non-fullBleed only)
    if !fullBleed {
        ctx.saveGState()
        ctx.setShadow(
            offset: CGSize(width: 0, height: -s * 0.022),
            blur: s * 0.044,
            color: makeCGColor(0.0, 0.0, 0.0, 0.52)
        )
        ctx.addPath(squircle)
        ctx.setFillColor(makeCGColor(0.02, 0.03, 0.05, 1.0))
        ctx.fillPath()
        ctx.restoreGState()
    }

    // 2. Clipped Space Black Obsidian & Aurora Surface
    ctx.saveGState()
    ctx.addPath(squircle)
    ctx.clip()

    // Deep obsidian Space Black base gradient
    let bgColors = [
        makeCGColor(0.020, 0.025, 0.045, 1.0), // bottom deep black-navy
        makeCGColor(0.036, 0.046, 0.082, 1.0), // mid smoked obsidian
        makeCGColor(0.058, 0.072, 0.130, 1.0)  // top cool graphite
    ] as CFArray
    if let bgGrad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 0.55, 1.0]) {
        ctx.drawLinearGradient(
            bgGrad,
            start: CGPoint(x: cardRect.minX, y: cardRect.minY),
            end: CGPoint(x: cardRect.maxX, y: cardRect.maxY),
            options: []
        )
    }

    // Dual-tone aurora backlight behind the lock monolith (electric indigo top-left + bioluminescent cyan bottom-right)
    let indigoBloom = [
        makeCGColor(0.38, 0.30, 1.00, 0.34),
        makeCGColor(0.28, 0.24, 0.85, 0.12),
        makeCGColor(0.10, 0.10, 0.30, 0.0)
    ] as CFArray
    if let grad = CGGradient(colorsSpace: colorSpace, colors: indigoBloom, locations: [0.0, 0.45, 1.0]) {
        let p = CGPoint(x: cx - s * 0.18, y: cy + s * 0.18)
        ctx.drawRadialGradient(grad, startCenter: p, startRadius: 0, endCenter: p, endRadius: s * 0.54, options: [])
    }

    let cyanBloom = [
        makeCGColor(0.06, 0.90, 1.00, 0.38),
        makeCGColor(0.08, 0.62, 0.96, 0.14),
        makeCGColor(0.04, 0.18, 0.40, 0.0)
    ] as CFArray
    if let grad = CGGradient(colorsSpace: colorSpace, colors: cyanBloom, locations: [0.0, 0.42, 1.0]) {
        let p = CGPoint(x: cx + s * 0.12, y: cy - s * 0.16)
        ctx.drawRadialGradient(grad, startCenter: p, startRadius: 0, endCenter: p, endRadius: s * 0.50, options: [])
    }

    // Subtle precision micro-dot grid in the dark obsidian corners (developer/hardware aesthetic)
    if s >= 96 {
        ctx.saveGState()
        let step = s / 16.0
        let dotR = max(0.65, s * 0.0024)
        for ix in 1..<16 {
            for iy in 1..<16 {
                let px = cardRect.minX + CGFloat(ix) * step
                let py = cardRect.minY + CGFloat(iy) * step
                let dist = hypot(px - cx, py - cy) / (s * 0.62)
                let fade = max(0.0, min(1.0, (dist - 0.32) * 1.4)) * (1.0 - max(0.0, dist - 0.85) * 3.0)
                if fade > 0.05 {
                    ctx.setFillColor(makeCGColor(0.70, 0.85, 1.0, 0.095 * fade))
                    ctx.fillEllipse(in: CGRect(x: px - dotR, y: py - dotR, width: dotR * 2, height: dotR * 2))
                }
            }
        }
        ctx.restoreGState()
    }

    // Diagonal curved liquid-glass reflection sheen across top edge
    if s >= 48 {
        ctx.saveGState()
        let topSheen = CGMutablePath()
        topSheen.move(to: CGPoint(x: cardRect.minX, y: cardRect.maxY))
        topSheen.addLine(to: CGPoint(x: cardRect.maxX, y: cardRect.maxY))
        topSheen.addLine(to: CGPoint(x: cardRect.maxX, y: cardRect.midY + s * 0.14))
        topSheen.addQuadCurve(
            to: CGPoint(x: cardRect.minX, y: cardRect.midY - s * 0.04),
            control: CGPoint(x: cx, y: cardRect.midY + s * 0.06)
        )
        topSheen.closeSubpath()
        ctx.addPath(topSheen)
        ctx.clip()
        let sheenCols = [
            makeCGColor(1.0, 1.0, 1.0, 0.085),
            makeCGColor(0.75, 0.88, 1.0, 0.015),
            makeCGColor(1.0, 1.0, 1.0, 0.0)
        ] as CFArray
        if let sg = CGGradient(colorsSpace: colorSpace, colors: sheenCols, locations: [0.0, 0.55, 1.0]) {
            ctx.drawLinearGradient(
                sg,
                start: CGPoint(x: cx, y: cardRect.maxY),
                end: CGPoint(x: cx, y: cardRect.midY - s * 0.06),
                options: []
            )
        }
        ctx.restoreGState()
    }

    // 3. Sleek Dark Anodized Space-Black Titanium Shackle
    let shackleR = s * 0.142
    let shackleStrokeW = max(2.0, s * 0.054)
    let shackleCenterY = cy + s * 0.165
    let shackleBottomY = cy + s * 0.015

    let shackleCenterline = CGMutablePath()
    shackleCenterline.move(to: CGPoint(x: cx - shackleR, y: shackleBottomY))
    shackleCenterline.addLine(to: CGPoint(x: cx - shackleR, y: shackleCenterY))
    shackleCenterline.addArc(
        center: CGPoint(x: cx, y: shackleCenterY),
        radius: shackleR,
        startAngle: .pi,
        endAngle: 0,
        clockwise: true
    )
    shackleCenterline.addLine(to: CGPoint(x: cx + shackleR, y: shackleBottomY))

    let shackleOutline = shackleCenterline.copy(
        strokingWithWidth: shackleStrokeW,
        lineCap: .butt,
        lineJoin: .round,
        miterLimit: 4
    )

    // Shackle drop shadow
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -s * 0.022),
        blur: s * 0.040,
        color: makeCGColor(0.0, 0.0, 0.0, 0.78)
    )
    ctx.addPath(shackleOutline)
    ctx.setFillColor(makeCGColor(0.08, 0.10, 0.15, 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    // Dark anodized titanium shackle fill (dark, moody metallic — NOT overly bright chrome)
    ctx.saveGState()
    ctx.addPath(shackleOutline)
    ctx.clip()

    let darkTitanium = [
        makeCGColor(0.11, 0.14, 0.21, 1.0), // left shadow
        makeCGColor(0.28, 0.35, 0.48, 1.0), // mid gunmetal
        makeCGColor(0.66, 0.76, 0.90, 1.0), // razor top-left brushed specular
        makeCGColor(0.26, 0.33, 0.46, 1.0), // right dark titanium
        makeCGColor(0.09, 0.12, 0.19, 1.0)  // right shadow
    ] as CFArray
    if let sg = CGGradient(colorsSpace: colorSpace, colors: darkTitanium, locations: [0.0, 0.24, 0.46, 0.74, 1.0]) {
        ctx.drawLinearGradient(
            sg,
            start: CGPoint(x: cx - shackleR - shackleStrokeW * 0.6, y: shackleCenterY + shackleR * 0.9),
            end: CGPoint(x: cx + shackleR + shackleStrokeW * 0.6, y: shackleBottomY),
            options: []
        )
    }

    // Subtle cyan + indigo bounce light along inner curve of shackle
    let shackleBounce = [
        makeCGColor(0.14, 0.92, 1.0, 0.35),
        makeCGColor(0.42, 0.40, 1.0, 0.14),
        makeCGColor(0.14, 0.92, 1.0, 0.0)
    ] as CFArray
    if let bg = CGGradient(colorsSpace: colorSpace, colors: shackleBounce, locations: [0.0, 0.45, 1.0]) {
        ctx.drawLinearGradient(
            bg,
            start: CGPoint(x: cx, y: shackleBottomY),
            end: CGPoint(x: cx, y: shackleCenterY + shackleR * 0.5),
            options: []
        )
    }
    ctx.restoreGState()

    // Razor-thin specular rim along shackle outer edge
    ctx.saveGState()
    ctx.addPath(shackleOutline)
    ctx.setStrokeColor(makeCGColor(0.82, 0.92, 1.0, 0.38))
    ctx.setLineWidth(max(0.75, s * 0.0052))
    ctx.strokePath()
    ctx.restoreGState()

    // 4. Sculptural Chamfered Smoked-Glass & Space-Black Titanium Monolith Body
    let bodyW = s * 0.500
    let bodyH = s * 0.435
    let bodyRect = CGRect(x: cx - bodyW / 2, y: cy - s * 0.335, width: bodyW, height: bodyH)
    let outerChamfer = s * 0.082
    let outerBodyPath = makeChamferedMonolithPath(in: bodyRect, chamfer: outerChamfer)

    // Deep grounding shadow
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -s * 0.036),
        blur: s * 0.072,
        color: makeCGColor(0.0, 0.0, 0.0, 0.86)
    )
    ctx.addPath(outerBodyPath)
    ctx.setFillColor(makeCGColor(0.05, 0.07, 0.12, 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    // Outer machined dark-titanium chamfered bezel
    ctx.saveGState()
    ctx.addPath(outerBodyPath)
    ctx.clip()

    let bodyBevel = [
        makeCGColor(0.08, 0.11, 0.18, 1.0), // bottom-right deep obsidian metal
        makeCGColor(0.16, 0.21, 0.32, 1.0), // anodized dark titanium
        makeCGColor(0.42, 0.52, 0.68, 1.0), // brushed metallic edge
        makeCGColor(0.78, 0.88, 1.00, 1.0)  // crisp top-left specular bevel
    ] as CFArray
    if let bGrad = CGGradient(colorsSpace: colorSpace, colors: bodyBevel, locations: [0.0, 0.45, 0.84, 1.0]) {
        ctx.drawLinearGradient(
            bGrad,
            start: CGPoint(x: bodyRect.maxX, y: bodyRect.minY),
            end: CGPoint(x: bodyRect.minX, y: bodyRect.maxY),
            options: []
        )
    }

    // Electric cyan + violet edge refraction along bottom bevel
    let edgeRefract = [
        makeCGColor(0.12, 0.94, 1.00, 0.72),
        makeCGColor(0.45, 0.42, 1.00, 0.35),
        makeCGColor(0.12, 0.94, 1.00, 0.0)
    ] as CFArray
    if let rGrad = CGGradient(colorsSpace: colorSpace, colors: edgeRefract, locations: [0.0, 0.46, 1.0]) {
        let p = CGPoint(x: bodyRect.midX + bodyW * 0.10, y: bodyRect.minY)
        ctx.drawRadialGradient(rGrad, startCenter: p, startRadius: 0, endCenter: p, endRadius: bodyW * 0.62, options: [])
    }
    ctx.restoreGState()

    // Inner recessed Smoked Sapphire Liquid-Glass Plate
    let bevelInset = max(1.3, s * 0.020)
    let innerRect = bodyRect.insetBy(dx: bevelInset, dy: bevelInset)
    let innerBodyPath = makeChamferedMonolithPath(in: innerRect, chamfer: outerChamfer * 0.80)

    ctx.saveGState()
    ctx.addPath(innerBodyPath)
    ctx.clip()

    let glassBase = [
        makeCGColor(0.022, 0.030, 0.056, 1.0),
        makeCGColor(0.044, 0.062, 0.115, 1.0),
        makeCGColor(0.072, 0.098, 0.175, 1.0)
    ] as CFArray
    if let fg = CGGradient(colorsSpace: colorSpace, colors: glassBase, locations: [0.0, 0.58, 1.0]) {
        ctx.drawLinearGradient(
            fg,
            start: CGPoint(x: innerRect.midX, y: innerRect.minY),
            end: CGPoint(x: innerRect.midX, y: innerRect.maxY),
            options: []
        )
    }

    // Rich internal bioluminescent cyan-violet aurora inside the smoked glass
    let coreCenter = CGPoint(x: cx, y: innerRect.midY)
    let innerAurora = [
        makeCGColor(0.12, 0.96, 1.00, 0.56),
        makeCGColor(0.22, 0.62, 1.00, 0.28),
        makeCGColor(0.46, 0.30, 1.00, 0.14),
        makeCGColor(0.03, 0.05, 0.12, 0.0)
    ] as CFArray
    if let ag = CGGradient(colorsSpace: colorSpace, colors: innerAurora, locations: [0.0, 0.30, 0.64, 1.0]) {
        ctx.drawRadialGradient(ag, startCenter: coreCenter, startRadius: 0, endCenter: coreCenter, endRadius: bodyW * 0.46, options: [])
    }

    // Crisp diagonal glass prism facet reflection
    if s >= 32 {
        ctx.saveGState()
        let facet = CGMutablePath()
        facet.move(to: CGPoint(x: innerRect.minX, y: innerRect.maxY))
        facet.addLine(to: CGPoint(x: innerRect.maxX - innerRect.width * 0.22, y: innerRect.maxY))
        facet.addLine(to: CGPoint(x: innerRect.minX, y: innerRect.minY + innerRect.height * 0.24))
        facet.closeSubpath()
        ctx.addPath(facet)
        ctx.clip()
        let fCols = [
            makeCGColor(1.0, 1.0, 1.0, 0.11),
            makeCGColor(0.75, 0.92, 1.0, 0.0)
        ] as CFArray
        if let fGrad = CGGradient(colorsSpace: colorSpace, colors: fCols, locations: [0.0, 1.0]) {
            ctx.drawLinearGradient(
                fGrad,
                start: CGPoint(x: innerRect.minX, y: innerRect.maxY),
                end: CGPoint(x: innerRect.midX, y: innerRect.midY),
                options: []
            )
        }
        ctx.restoreGState()
    }
    ctx.restoreGState()

    // Crisp recessed hairline rim on inner glass plate
    ctx.saveGState()
    ctx.addPath(innerBodyPath)
    ctx.setStrokeColor(makeCGColor(0.50, 0.90, 1.0, 0.24))
    ctx.setLineWidth(max(0.7, s * 0.0040))
    ctx.strokePath()
    ctx.restoreGState()

    // 5. Signature Precision "Awake Sentinel" Core (Luxury Watch Bezel + Vertical Energy Aperture)
    // Fine precision outer bezel ring with 4 cardinal micro-ticks
    let outerBezelR = s * 0.132
    ctx.saveGState()
    ctx.setStrokeColor(makeCGColor(0.55, 0.88, 1.0, 0.30))
    ctx.setLineWidth(max(0.8, s * 0.0048))
    ctx.strokeEllipse(in: CGRect(x: coreCenter.x - outerBezelR, y: coreCenter.y - outerBezelR, width: outerBezelR * 2, height: outerBezelR * 2))

    if s >= 48 {
        ctx.setStrokeColor(makeCGColor(0.45, 0.94, 1.0, 0.78))
        ctx.setLineWidth(max(1.0, s * 0.0075))
        ctx.setLineCap(.round)
        let tickInner = outerBezelR - s * 0.014
        let tickOuter = outerBezelR + s * 0.006
        for angle in [0.0, CGFloat.pi / 2, CGFloat.pi, CGFloat.pi * 1.5] {
            let cosA = cos(angle), sinA = sin(angle)
            ctx.move(to: CGPoint(x: coreCenter.x + cosA * tickInner, y: coreCenter.y + sinA * tickInner))
            ctx.addLine(to: CGPoint(x: coreCenter.x + cosA * tickOuter, y: coreCenter.y + sinA * tickOuter))
        }
        ctx.strokePath()
    }
    ctx.restoreGState()

    // Sleek recessed dark precision dial well inside bezel
    let dialR = s * 0.104
    ctx.saveGState()
    ctx.setFillColor(makeCGColor(0.015, 0.024, 0.048, 0.82))
    ctx.fillEllipse(in: CGRect(x: coreCenter.x - dialR, y: coreCenter.y - dialR, width: dialR * 2, height: dialR * 2))
    ctx.setStrokeColor(makeCGColor(0.20, 0.92, 1.0, 0.55))
    ctx.setLineWidth(max(1.0, s * 0.0085))
    ctx.strokeEllipse(in: CGRect(x: coreCenter.x - dialR, y: coreCenter.y - dialR, width: dialR * 2, height: dialR * 2))
    ctx.restoreGState()

    // Glowing architectural sentinel keyhole: precision diamond prism + crisp vertical laser beam
    let diamondY = coreCenter.y + s * 0.026
    let dRx = s * 0.036
    let dRy = s * 0.042
    let diamond = CGMutablePath()
    diamond.move(to: CGPoint(x: cx, y: diamondY + dRy))
    diamond.addLine(to: CGPoint(x: cx + dRx, y: diamondY))
    diamond.addLine(to: CGPoint(x: cx, y: diamondY - dRy))
    diamond.addLine(to: CGPoint(x: cx - dRx, y: diamondY))
    diamond.closeSubpath()

    let beamW = max(1.8, s * 0.024)
    let beamH = s * 0.072
    let beamRect = CGRect(x: cx - beamW / 2, y: diamondY - dRy * 0.45 - beamH, width: beamW, height: beamH)
    let beamPath = CGPath(roundedRect: beamRect, cornerWidth: beamW * 0.45, cornerHeight: beamW * 0.45, transform: nil)

    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: s * 0.038, color: makeCGColor(0.14, 0.95, 1.0, 0.98))

    let coreGradCols = [
        makeCGColor(1.00, 1.00, 1.00, 1.0),
        makeCGColor(0.30, 0.96, 1.00, 1.0),
        makeCGColor(0.45, 0.48, 1.00, 1.0)
    ] as CFArray
    if let cg = CGGradient(colorsSpace: colorSpace, colors: coreGradCols, locations: [0.0, 0.50, 1.0]) {
        // Vertical laser beam
        ctx.saveGState()
        ctx.addPath(beamPath)
        ctx.clip()
        ctx.drawLinearGradient(
            cg,
            start: CGPoint(x: cx, y: diamondY + dRy),
            end: CGPoint(x: cx, y: beamRect.minY),
            options: []
        )
        ctx.restoreGState()

        // Precision diamond head
        ctx.saveGState()
        ctx.addPath(diamond)
        ctx.clip()
        ctx.drawLinearGradient(
            cg,
            start: CGPoint(x: cx, y: diamondY + dRy),
            end: CGPoint(x: cx, y: diamondY - dRy),
            options: []
        )
        ctx.restoreGState()
    }
    ctx.restoreGState()

    // Crisp pure-white inner diamond spark
    let innerD = CGMutablePath()
    innerD.move(to: CGPoint(x: cx, y: diamondY + dRy * 0.46))
    innerD.addLine(to: CGPoint(x: cx + dRx * 0.46, y: diamondY))
    innerD.addLine(to: CGPoint(x: cx, y: diamondY - dRy * 0.46))
    innerD.addLine(to: CGPoint(x: cx - dRx * 0.46, y: diamondY))
    innerD.closeSubpath()
    ctx.saveGState()
    ctx.addPath(innerD)
    ctx.setFillColor(makeCGColor(1.0, 1.0, 1.0, 0.96))
    ctx.fillPath()
    ctx.restoreGState()

    // 6. Outer Squircle Specular Titanium Rim (non-fullBleed only)
    ctx.restoreGState() // exit squircle clip
    if !fullBleed {
        ctx.saveGState()
        ctx.addPath(squircle)
        ctx.clip()

        let rimPath = makeSquirclePath(in: cardRect.insetBy(dx: max(0.5, s * 0.004), dy: max(0.5, s * 0.004)))
        let rimStroke = rimPath.copy(
            strokingWithWidth: max(1.2, s * 0.011),
            lineCap: .round,
            lineJoin: .round,
            miterLimit: 4
        )
        ctx.addPath(rimStroke)
        ctx.clip()

        let rimCols = [
            makeCGColor(0.16, 0.90, 1.00, 0.42), // electric cyan bottom catchlight
            makeCGColor(0.45, 0.42, 0.96, 0.20), // subtle violet side rim
            makeCGColor(1.00, 1.00, 1.00, 0.36)  // crisp white-titanium top rim
        ] as CFArray
        if let rg = CGGradient(colorsSpace: colorSpace, colors: rimCols, locations: [0.0, 0.50, 1.0]) {
            ctx.drawLinearGradient(
                rg,
                start: CGPoint(x: cx, y: cardRect.minY),
                end: CGPoint(x: cx, y: cardRect.maxY),
                options: []
            )
        }
        ctx.restoreGState()
    }

    guard let cgImage = ctx.makeImage() else {
        fatalError("Failed to make CGImage")
    }
    let rep = NSBitmapImageRep(cgImage: cgImage)
    guard let png = rep.representation(using: .png, properties: [:]) else {
        fatalError("Failed to encode PNG")
    }
    return png
}

let iconSizes: [(name: String, px: Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

for item in iconSizes {
    let data = renderIcon(pixelSize: item.px, fullBleed: false)
    try data.write(to: tempDir.appendingPathComponent(item.name))
}

let icnsURL = URL(fileURLWithPath: icnsOutputPath)
try fm.createDirectory(at: icnsURL.deletingLastPathComponent(), withIntermediateDirectories: true)

let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
proc.arguments = ["-c", "icns", tempDir.path, "-o", icnsURL.path]
try proc.run()
proc.waitUntilExit()

if let previewPath = previewOutputPath {
    let previewURL = URL(fileURLWithPath: previewPath)
    try fm.createDirectory(at: previewURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    try renderIcon(pixelSize: 1024, fullBleed: false).write(to: previewURL)
}

try? fm.removeItem(at: tempDir)

if proc.terminationStatus != 0 {
    fputs("iconutil failed with status \(proc.terminationStatus)\n", stderr)
    exit(proc.terminationStatus)
}

let brandURL = URL(fileURLWithPath: brandOutputPath)
try fm.createDirectory(at: brandURL.deletingLastPathComponent(), withIntermediateDirectories: true)
try renderIcon(pixelSize: 512, fullBleed: true).write(to: brandURL)

print("Generated \(icnsURL.path) and \(brandURL.path)")
