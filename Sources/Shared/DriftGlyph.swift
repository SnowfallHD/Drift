import CoreGraphics

enum DriftGlyph {
    static func draw(in context: CGContext, edge: CGFloat) {
        context.saveGState()
        defer { context.restoreGState() }
        context.scaleBy(x: edge / 100, y: edge / 100)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.setLineWidth(10.5)

        // Two paths follow the same turn, leaving the left edge open.
        let outer = CGMutablePath()
        outer.move(to: CGPoint(x: 26, y: 17))
        outer.addLine(to: CGPoint(x: 60, y: 17))
        outer.addCurve(to: CGPoint(x: 88, y: 50), control1: CGPoint(x: 82, y: 17), control2: CGPoint(x: 92, y: 32))
        outer.addCurve(to: CGPoint(x: 45, y: 83), control1: CGPoint(x: 83, y: 71), control2: CGPoint(x: 68, y: 83))
        outer.addLine(to: CGPoint(x: 10, y: 83))
        outer.addLine(to: CGPoint(x: 22, y: 38))
        context.addPath(outer)
        context.setStrokeColor(red: 0.92, green: 0.98, blue: 1, alpha: 1)
        context.strokePath()

        let inner = CGMutablePath()
        inner.move(to: CGPoint(x: 43, y: 38))
        inner.addLine(to: CGPoint(x: 58, y: 38))
        inner.addCurve(to: CGPoint(x: 67, y: 50), control1: CGPoint(x: 66, y: 38), control2: CGPoint(x: 69, y: 43))
        inner.addCurve(to: CGPoint(x: 47, y: 62), control1: CGPoint(x: 64, y: 58), control2: CGPoint(x: 58, y: 62))
        inner.addLine(to: CGPoint(x: 36, y: 62))
        context.addPath(inner)
        context.setStrokeColor(red: 0.20, green: 0.93, blue: 0.81, alpha: 1)
        context.strokePath()
    }
}
