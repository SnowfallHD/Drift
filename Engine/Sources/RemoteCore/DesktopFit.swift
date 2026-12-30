import CoreGraphics
import Foundation

/// The desktop, pointer and zoom share a single aspect-fit transform.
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

    public func position(of pointer: CGPoint) -> CGPoint {
        CGPoint(x: image.minX + pointer.x * image.width, y: image.minY + pointer.y * image.height)
    }

    /// Pan only at the edge. The initializer keeps the desktop inside its scroll limits.
    public func following(_ pointer: CGPoint) -> Self {
        guard zoom > 1 else { return self }
        let point = position(of: pointer)
        func correction(_ value: CGFloat, length: CGFloat) -> CGFloat {
            let margin = min(24, length / 2)
            return max(margin, min(length - margin, value)) - value
        }
        return Self(panel: panel, source: source, zoom: zoom,
                    offset: CGSize(width: offset.width + correction(point.x, length: panel.width),
                                   height: offset.height + correction(point.y, length: panel.height)))
    }

    public func magnified(by value: CGFloat, anchor: CGPoint) -> Self {
        let next = min(5, max(1, zoom * value))
        let ratio = next / zoom
        let x = (anchor.x - panel.width / 2) * (1 - ratio) + offset.width * ratio
        let y = (anchor.y - panel.height / 2) * (1 - ratio) + offset.height * ratio
        return Self(panel: panel, source: source, zoom: next, offset: CGSize(width: x, height: y))
    }
}
