import CoreGraphics
import SwiftUI
import simd

enum Finish: String, CaseIterable {
    case glacier = "Glacier", titanium = "Titanium", dusk = "Dusk"

    var metal: SIMD3<Double> {
        switch self {
        case .glacier: SIMD3(0.62, 0.81, 0.86)
        case .titanium: SIMD3(0.83, 0.82, 0.78)
        case .dusk: SIMD3(0.42, 0.46, 0.61)
        }
    }
    var swatch: Color { Color(red: metal.x, green: metal.y, blue: metal.z) }
}

/// Orthographic camera. The base and lid are separate solids in millimeters.
/// Right is +x, up is +y and the front edge of the keyboard faces +z.
struct Laptop {
    private typealias V = SIMD3<Double>
    private let eye, right, down, tint: V
    private let lidAngle: Double
    private let origin: CGPoint
    private let scale: Double
    let screen: CGRect

    init(frame: CGRect, destination: CGRect?, finish: Finish, yaw: Double, pitch: Double,
         float: Double, turn: Double, open: Double, zoom: Double) {
        tint = finish.metal
        let a = yaw * (1 - turn)
        let b = pitch + (0.24 - pitch) * turn
        eye = V(sin(a) * cos(b), sin(b), cos(a) * cos(b))
        right = V(cos(a), 0, -sin(a))
        down = V(sin(a) * sin(b), -cos(b), cos(a) * sin(b))
        lidAngle = (.pi / 2 + 0.24) * open
        let startScale = min(frame.width / (409 - 8 * turn), frame.height / (354 - 8 * turn))
        let target = destination ?? frame
        let finalScale = max(target.width / 304, target.height / 190)
        let factor = startScale + (finalScale - startScale) * zoom
        let center = V(0, 1.3, -104) + V(0, sin(lidAngle), cos(lidAngle)) * 106
        let x = frame.midX + (target.midX - frame.midX) * zoom
        let offset = (float * (1 - turn) + 94 * open) * startScale
        let y = (frame.midY + offset) * (1 - zoom) + (target.midY - dot(down, center) * finalScale) * zoom
        scale = factor
        origin = CGPoint(x: x, y: y)
        // Once face-on the real desktop can appear inside the bezel without sampling or copying frames.
        screen = CGRect(x: x - 152 * factor, y: y + (dot(down, center) - 95) * factor,
                        width: 304 * factor, height: 190 * factor)
    }

    func draw(in context: CGContext) {
        guard scale > 0 else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: origin.x, y: origin.y)
        context.scaleBy(x: scale, y: scale)
        let x = V(1, 0, 0), y = V(0, 1, 0), z = V(0, 0, 1)
        let base = V(-158, -10, -104)
        shell(context, base, z, y, rings: [(0, 4), (1.2, 1.7), (3, 0.45), (5, 0), (9.3, 0), (10, 0.65)])
        face(context, base + 10 * y, x, z) {
            metal(context, inset: 0.65, brightness: 0.77)
            if lidAngle > 0.01 { deck(context) }
        }
        face(context, V(158, 0, 104), -z, -y) { ports(context, left: false) }
        face(context, V(-158, 0, -104), z, -y) { ports(context, left: true) }
        face(context, V(-158, 0, 104), x, -y) {
            let notch = CGRect(x: 127, y: -0.3, width: 62, height: 3)
            rounded(context, notch.offsetBy(dx: 0, dy: 0.65), 1.6, silver(1.3))
            rounded(context, notch, 1.5, silver(0.25))
        }
        let hinge = V(-158, 1.3, -104)
        let depth = V(0, sin(lidAngle), cos(lidAngle))
        let normal = V(0, cos(lidAngle), -sin(lidAngle))
        if lidAngle < 0.04 {
            shell(context, base + 10 * y, z, y, rings: [(0, 1.5), (1.3, 1.5)], dark: true)
        }
        shell(context, hinge, depth, normal, rings: [(0, 0.65), (0.65, 0), (3.7, 0), (5.35, 1.6), (5.7, 2.4)])
        face(context, hinge + 5.7 * normal, x, depth) {
            metal(context, inset: 2.4, brightness: 1)
            emblem(context, at: CGPoint(x: 158, y: 104), size: 51)
        }
        face(context, hinge + 208 * depth, x, -depth) {
            rounded(context, CGRect(x: 0.7, y: 0.7, width: 314.6, height: 206.6), 13.3, gray(0.043))
            let panel = CGRect(x: 6, y: 7, width: 304, height: 190)
            gradient(context, path: CGPath(roundedRect: panel, cornerWidth: 8, cornerHeight: 8, transform: nil),
                     colors: [rgb(0.015, 0.05, 0.1), rgb(0.025, 0.21, 0.25), rgb(0.012, 0.045, 0.080)],
                     from: .zero, to: CGPoint(x: 316, y: 208))
            emblem(context, at: CGPoint(x: 158, y: 102), size: 42)
            rounded(context, CGRect(x: 156.8, y: 2.3, width: 2.4, height: 2.4), 1.2, silver(0.27))
        }
    }

    private func project(_ p: V) -> CGPoint { CGPoint(x: dot(p, right), y: dot(p, down)) }

    private func face(_ ctx: CGContext, _ origin: V, _ u: V, _ v: V, paint: () -> Void) {
        let p = project(origin), a = project(u), b = project(v)
        guard a.x * b.y - b.x * a.y > 0.001 else { return }
        ctx.saveGState()
        ctx.concatenate(CGAffineTransform(a: a.x, b: a.y, c: b.x, d: b.y, tx: p.x, ty: p.y))
        paint()
        ctx.restoreGState()
    }

    /// Beveled rings around a rounded chassis. Cull rear faces and shade the visible ones
    /// from their surface normals so the edge reflections follow a finger turn.
    private func shell(_ ctx: CGContext, _ corner: V, _ depth: V, _ normal: V,
                       rings: [(height: Double, inset: Double)], dark: Bool = false) {
        let x = V(1, 0, 0)
        let light = normalize(V(-0.3, 0.76, 0.5) + eye)
        var last: [(CGPoint, V)] = []
        var prior = rings[0]
        let centers = [(302.0, 14.0), (302, 194), (14, 194), (14, 14)]
        for ring in rings {
            var next: [(CGPoint, V)] = []
            for (index, center) in centers.enumerated() {
                let hub = corner + center.0 * x + center.1 * depth + ring.height * normal
                for j in 0...8 {
                    let theta = Double((index - 1) * 8 + j) * .pi / 16
                    let out = cos(theta) * x + sin(theta) * depth
                    next.append((project(hub + (14 - ring.inset) * out), out))
                }
            }
            if !last.isEmpty {
                let slope = (ring.inset - prior.inset) / (ring.height - prior.height)
                for i in next.indices {
                    let j = (i + 1) % next.count
                    let n = normalize(next[i].1 + next[j].1 + 2 * slope * normal)
                    guard dot(n, eye) > 0 else { continue }
                    let specular = pow(max(0, dot(n, light)), 24)
                    let edge = 0.23 + 0.48 * max(0, dot(n, light)) + 0.46 * specular
                    let color = dark ? gray(0.065) : silver(edge + 0.17 * abs(dot(n, right)))
                    ctx.beginPath()
                    ctx.addLines(between: [last[i].0, last[j].0, next[j].0, next[i].0])
                    ctx.closePath()
                    ctx.setFillColor(color)
                    ctx.setStrokeColor(color)
                    ctx.setLineWidth(0.46 / scale)
                    ctx.setLineJoin(.round)
                    ctx.drawPath(using: .fillStroke)
                }
            }
            last = next
            prior = ring
        }
    }

    private func metal(_ ctx: CGContext, inset: Double, brightness: Double) {
        let rect = CGRect(x: 0, y: 0, width: 316, height: 208).insetBy(dx: inset, dy: inset)
        let r = 14 - inset
        let shape = CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil)
        let shift = eye.x * 100
        let levels = [1.19, 1.04, 0.91, 0.76, 0.85, 1.12]
        gradient(ctx, path: shape, colors: levels.map { silver($0 * brightness) },
                 from: CGPoint(x: -24 + shift, y: 25), to: CGPoint(x: 312 + shift, y: 205))
        ctx.saveGState()
        ctx.addPath(shape)
        ctx.clip()
        // Fine milling lines in local coordinates stay attached to the metal as it rotates.
        ctx.setLineWidth(0.36)
        for n in 0..<200 {
            ctx.setStrokeColor(gray(n.isMultiple(of: 2) ? 1 : 0, 0.015 + 0.014 * sin(Double(n) * 17.1)))
            let y = 4 + Double(n)
            ctx.move(to: CGPoint(x: 0, y: y))
            ctx.addLine(to: CGPoint(x: 316, y: y))
            ctx.strokePath()
        }
        ctx.restoreGState()
        ctx.addPath(shape)
        ctx.setStrokeColor(gray(1, 0.49))
        ctx.setLineWidth(0.68)
        ctx.strokePath()
    }

    private func deck(_ ctx: CGContext) {
        rounded(ctx, CGRect(x: 39, y: 0, width: 238, height: 6), 2, gray(0.07))
        rounded(ctx, CGRect(x: 20, y: 12, width: 276, height: 104), 5, gray(0.23))
        for row in 0..<6 {
            let widths: [Double] = switch row {
            case 0: Array(repeating: 1, count: 14)
            case 1: Array(repeating: 1, count: 13) + [1.6]
            case 2: [1.45] + Array(repeating: 1, count: 12) + [1.45]
            case 3: [1.72] + Array(repeating: 1, count: 11) + [1.83]
            case 4: [2.18] + Array(repeating: 1, count: 10) + [2.18]
            default: [1, 1, 1, 1.3, 5.1, 1.3, 1, 1, 1, 1]
            }
            let unit = 272 / widths.reduce(0, +)
            var x = 22.0
            for width in widths {
                let key = CGRect(x: x + 0.8, y: 14 + Double(row) * 16.8, width: width * unit - 1.6, height: 14.8)
                rounded(ctx, key.offsetBy(dx: 0, dy: 0.75), 2.3, gray(0.035))
                rounded(ctx, key, 2.3, rgb(0.09, 0.11, 0.14))
                if width < 2 { rounded(ctx, CGRect(x: key.midX - 1.6, y: key.midY - 1, width: 3.2, height: 1.1), 0.5, gray(0.75)) }
                x += width * unit
            }
        }
        let pad = CGRect(x: 94, y: 123, width: 128, height: 78)
        rounded(ctx, pad.offsetBy(dx: 0, dy: 0.8), 6, silver(1.2))
        rounded(ctx, pad, 6, silver(0.36))
        rounded(ctx, pad.insetBy(dx: 0.95, dy: 0.95), 5, silver(0.79))
        for x in [9.5, 12.5, 303.5, 306.5] {
            for n in 0..<25 {
                rounded(ctx, CGRect(x: x, y: 20 + Double(n) * 3.6, width: 1.4, height: 1.4), 0.7, silver(0.32))
            }
        }
    }

    private func ports(_ ctx: CGContext, left: Bool) {
        for x in left ? [21.0, 38.0] : [160.0, 177.0] {
            let slot = CGRect(x: x, y: 2.55, width: 10.7, height: 3.8)
            rounded(ctx, slot.offsetBy(dx: 0, dy: 0.48), 1.9, silver(1.05))
            rounded(ctx, slot, 1.9, gray(0.047))
            rounded(ctx, slot.insetBy(dx: 2.35, dy: 1.44), 0.46, silver(0.44))
        }
        let x = left ? 58.0 : 146.0
        rounded(ctx, CGRect(x: x, y: 2.15, width: 4.8, height: 4.8), 2.4, gray(0.04))
    }

    private func emblem(_ ctx: CGContext, at center: CGPoint, size: Double) {
        ctx.saveGState()
        ctx.translateBy(x: center.x - size / 2, y: center.y - size / 2)
        ctx.setShadow(offset: CGSize(width: 0, height: 1), blur: 2, color: gray(0.035, 0.65))
        DriftGlyph.draw(in: ctx, edge: size)
        ctx.restoreGState()
    }

    private func rounded(_ ctx: CGContext, _ rect: CGRect, _ r: Double, _ color: CGColor) {
        ctx.setFillColor(color)
        ctx.addPath(CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil))
        ctx.fillPath()
    }

    private func gradient(_ ctx: CGContext, path: CGPath, colors: [CGColor], from: CGPoint, to: CGPoint) {
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: nil) else { return }
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        ctx.drawLinearGradient(gradient, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        ctx.restoreGState()
    }

    private func rgb(_ r: Double, _ g: Double, _ b: Double) -> CGColor { CGColor(red: r, green: g, blue: b, alpha: 1) }
    private func gray(_ amount: Double, _ alpha: Double = 1) -> CGColor { CGColor(gray: amount, alpha: alpha) }
    private func silver(_ factor: Double) -> CGColor { rgb(min(1, tint.x * factor), min(1, tint.y * factor), min(1, tint.z * factor)) }
}
