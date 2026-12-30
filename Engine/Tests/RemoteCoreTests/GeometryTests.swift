import Foundation
import Testing
import RemoteCore

@Test func pointerTracksFittedImage() {
    let fit = DesktopFit(panel: CGSize(width: 320, height: 480), source: CGSize(width: 1920, height: 1080))
    #expect(fit.image == CGRect(x: 0, y: 150, width: 320, height: 180))
    #expect(fit.position(of: .zero) == CGPoint(x: 0, y: 150))
    #expect(fit.position(of: CGPoint(x: 0.5, y: 0.5)) == CGPoint(x: 160, y: 240))
    #expect(fit.position(of: CGPoint(x: 1, y: 1)) == CGPoint(x: 320, y: 330))
    #expect(fit.following(.zero) == fit)
}

@Test func zoomFollowsPointerOnlyAtEdges() {
    let fit = DesktopFit(panel: CGSize(width: 400, height: 300), source: CGSize(width: 1600, height: 1200), zoom: 3)
    #expect(fit.following(CGPoint(x: 0.5, y: 0.5)) == fit)
    let point = CGPoint(x: 0.75, y: 0.25)
    let moved = fit.following(point)
    #expect(moved.position(of: point) == CGPoint(x: 376, y: 24))
    #expect(moved.following(CGPoint(x: 0.70, y: 0.30)) == moved)
    #expect(moved.following(.zero).image.origin == .zero)
    let far = moved.following(CGPoint(x: 1, y: 1))
    #expect(far.image.maxX == fit.panel.width)
    #expect(far.image.maxY == fit.panel.height)
}

@Test func zoomKeepsTouchStationaryAndClampsOffset() {
    let fit = DesktopFit(panel: CGSize(width: 400, height: 300), source: CGSize(width: 1600, height: 1200))
    let finger = CGPoint(x: 300, y: 100)
    let bigger = fit.magnified(by: 2, anchor: finger)
    let pointer = CGPoint(x: 0.75, y: 1.0 / 3)
    #expect(fit.position(of: pointer) == finger)
    #expect(bigger.position(of: pointer) == finger)
    #expect(bigger.magnified(by: 0.1, anchor: finger) == fit)
    let far = DesktopFit(panel: fit.panel, source: fit.source, zoom: 2, offset: CGSize(width: 990, height: -990))
    #expect(far.offset == CGSize(width: 200, height: -150))
}
