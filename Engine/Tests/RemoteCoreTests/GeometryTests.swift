import Foundation
import Testing
import RemoteCore

@Test func directTouchAvoidsLetterbox() {
    let fit = DesktopFit(panel: CGSize(width: 320, height: 480), source: CGSize(width: 1920, height: 1080))
    #expect(fit.image == CGRect(x: 0, y: 150, width: 320, height: 180))
    #expect(fit.point(CGPoint(x: 5, y: 30)) == nil)
    #expect(fit.point(CGPoint(x: 160, y: 240)) == CGPoint(x: 0.5, y: 0.5))
    #expect(fit.point(CGPoint(x: -5, y: 480), clamp: true) == CGPoint(x: 0, y: 1))
}

@Test func zoomKeepsTouchStationaryAndClampsOffset() {
    let fit = DesktopFit(panel: CGSize(width: 400, height: 300), source: CGSize(width: 1600, height: 1200))
    let finger = CGPoint(x: 300, y: 100)
    let bigger = fit.magnified(by: 2, anchor: finger)
    #expect(fit.point(finger) == bigger.point(finger))
    #expect(bigger.magnified(by: 0.1, anchor: finger) == fit)
    let far = DesktopFit(panel: fit.panel, source: fit.source, zoom: 2, offset: CGSize(width: 990, height: -990))
    #expect(far.offset == CGSize(width: 200, height: -150))
}
