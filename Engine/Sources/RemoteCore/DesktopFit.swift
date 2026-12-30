import CoreGraphics
import Foundation

/// All touch mapping and drawing share this single aspect-fit transform.
public struct DesktopFit: Equatable, Sendable {
    public let panel: CGSize
    public let source: CGSize
    public let zoom: CGFloat
    public let offset: CGSize
    public let image: CGRect

    public init(panel: CGSize, source: CGSize, zoom: CGFloat = 1, offset: CGSize = .zero) {
        self.panel = panel
        self.source = source
        self.zoom = min(5, max(1, zoom))
        let factor = min(max(panel.width, 1) / max(1, source.width), max(panel.height, 1) / max(1, source.height)) * self.zoom
        let w = source.width * factor, h = source.height * factor
        let dx = max(0, (w - panel.width) / 2), dy = max(0, (h - panel.height) / 2)
        self.offset = CGSize(width: min(dx, max(-dx, offset.width)), height: min(dy, max(-dy, offset.height)))
        image = CGRect(x: (panel.width - w) / 2 + self.offset.width, y: (panel.height - h) / 2 + self.offset.height,
                       width: w, height: h)
    }
    public func point(_ local: CGPoint, clamp: Bool = false) -> CGPoint? {
        guard image.width > 0, image.height > 0, clamp || image.contains(local) else { return nil }
        return CGPoint(x: max(0, min(1, (local.x - image.minX) / image.width)),
                       y: max(0, min(1, (local.y - image.minY) / image.height)))
    }

    public func magnified(by value: CGFloat, anchor: CGPoint) -> Self {
        let next = min(5, max(1, zoom * value))
        let ratio = next / zoom
        let x = (anchor.x - panel.width / 2) * (1 - ratio) + offset.width * ratio
        let y = (anchor.y - panel.height / 2) * (1 - ratio) + offset.height * ratio
        return Self(panel: panel, source: source, zoom: next, offset: CGSize(width: x, height: y))
    }
}
