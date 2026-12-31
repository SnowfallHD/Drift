import RemoteCore
import SwiftUI
import UIKit

struct PointerSurface: UIViewRepresentable {
    let model: ViewerModel
    var desktop: DesktopFit?
    var transform: ((DesktopFit) -> Void)?

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isMultipleTouchEnabled = true
        view.backgroundColor = .clear
        view.isAccessibilityElement = true
        view.accessibilityLabel = desktop == nil ? "Trackpad" : "Mac desktop"
        view.accessibilityTraits = [.allowsDirectInteraction]
        context.coordinator.attach(view)
        return view
    }
    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.owner = self
        if !model.actualControl { context.coordinator.cancel() }
        view.accessibilityHint = model.actualControl
            ? "Swipe to move the pointer. Tap to click, hold to right-click and keep moving, or tap then swipe to drag."
            : "View only"
    }
    static func dismantleUIView(_ view: UIView, coordinator: Coordinator) {
        coordinator.cancel()
    }

    // Use the event timestamp even if a busy display delays UIKit callbacks.
    private final class PrimaryTap: UITapGestureRecognizer {
        private(set) var liftedAt: TimeInterval = 0
        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
            liftedAt = event.timestamp
            super.touchesEnded(touches, with: event)
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var owner: PointerSurface
        private var lastTap: (location: CGPoint, time: TimeInterval, count: UInt8)?
        private var tapCount: UInt8 = 1
        private var dragging = false
        private var previous = CGPoint.zero
        private var scrolling = CGPoint.zero
        private var model: ViewerModel { owner.model }
        init(_ parent: PointerSurface) { self.owner = parent }

        func attach(_ view: UIView) {
            let tap = PrimaryTap(target: self, action: #selector(tapped))
            let right = UITapGestureRecognizer(target: self, action: #selector(tapped))
            right.numberOfTouchesRequired = 2
            let move = UIPanGestureRecognizer(target: self, action: #selector(moved))
            move.maximumNumberOfTouches = 1
            let scroll = UIPanGestureRecognizer(target: self, action: #selector(scrolled))
            scroll.minimumNumberOfTouches = 2
            scroll.maximumNumberOfTouches = 2
            let hold = UILongPressGestureRecognizer(target: self, action: #selector(held))
            hold.minimumPressDuration = 0.4
            hold.allowableMovement = 10
            hold.delegate = self
            // A two-finger gesture must never click the remote desktop when
            // its fingers lift. Only one recognizer can send events per touch.
            right.require(toFail: scroll)
            tap.require(toFail: hold)
            for recognizer in [tap, right, move, scroll, hold] as [UIGestureRecognizer] {
                view.addGestureRecognizer(recognizer)
            }
            if owner.desktop != nil {
                let pinch = UIPinchGestureRecognizer(target: self, action: #selector(zoom))
                right.require(toFail: pinch)
                tap.require(toFail: pinch)
                view.addGestureRecognizer(pinch)
            }
        }

        // Decide at touch-down so the time spent holding never counts against
        // the double-tap interval. A first tap still clicks without a delay.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            let p = touch.location(in: recognizer.view)
            tapCount = 1
            if let lastTap {
                let gap = touch.timestamp - lastTap.time
                let nearby = hypot(lastTap.location.x - p.x, lastTap.location.y - p.y) <= 16
                if nearby && (0...0.22).contains(gap) { tapCount = min(3, lastTap.count + 1) }
            }
            lastTap = nil
            return model.actualControl
        }

        func cancel() {
            lastTap = nil
            tapCount = 1
            if dragging {
                dragging = false
                model.releasePointer()
            }
        }

        @objc private func tapped(_ tap: UITapGestureRecognizer) {
            guard tap.state == .ended, model.actualControl, !model.leftButtonDown else { return }
            let secondary = tap.numberOfTouchesRequired == 2
            lastTap = (tap as? PrimaryTap).map { ($0.location(in: $0.view), $0.liftedAt, tapCount) }
            model.click(right: secondary, count: tapCount)
            feedback(secondary ? .rigid : .light)
        }

        private func feedback(_ style: UIImpactFeedbackGenerator.FeedbackStyle) {
            UIImpactFeedbackGenerator(style: style).impactOccurred()
        }

        private func beginDrag() {
            dragging = true
            model.pointerTo(model.pointer, mask: 1, clickCount: 1)
            feedback(.heavy)
        }

        @objc private func moved(_ pan: UIPanGestureRecognizer) {
            switch pan.state {
            case .began:
                // Press at the old pointer location before applying the first pan delta.
                if tapCount > 1 && model.actualControl && !model.leftButtonDown { beginDrag() }
            case .changed: break
            case .ended, .cancelled, .failed:
                cancel()
                return
            default: return
            }
            guard let view = pan.view else { return }
            let delta = pan.translation(in: view)
            pan.setTranslation(.zero, in: view)
            if model.actualControl {
                guard model.leftButtonDown == dragging else { return }
                // Scale by points per second so precision is independent of refresh rate.
                let velocity = pan.velocity(in: view)
                let gain = min(2.5, 0.5 + hypot(velocity.x, velocity.y) / 370)
                moveRelative(delta, width: view.bounds.width, gain: gain)
            } else if let fit = owner.desktop, fit.zoom > 1 {
                owner.transform?(DesktopFit(panel: fit.panel, source: fit.source, zoom: fit.zoom,
                                           offset: CGSize(width: fit.offset.width + delta.x, height: fit.offset.height + delta.y)))
            }
        }

        private func moveRelative(_ delta: CGPoint, width: CGFloat, gain: CGFloat) {
            let reference = max(215, min(460, width)) * (owner.desktop?.zoom ?? 1)
            let aspect = model.screenSize.width / max(1, model.screenSize.height)
            model.pointerTo(CGPoint(x: model.pointer.x + delta.x * gain / reference,
                                    y: model.pointer.y + delta.y * gain * aspect / reference), mask: dragging ? 1 : 0)
        }

        @objc private func held(_ press: UILongPressGestureRecognizer) {
            switch press.state {
            case .began:
                guard model.actualControl, !model.leftButtonDown else { return }
                previous = press.location(in: press.view)
                if tapCount > 1 {
                    beginDrag()
                } else {
                    model.click(right: true)
                    feedback(.rigid)
                }
            case .changed:
                // A right-click is already released. Continue tracking with no button down.
                guard let view = press.view, model.actualControl, model.leftButtonDown == dragging else {
                    cancel()
                    return
                }
                let p = press.location(in: view)
                moveRelative(CGPoint(x: p.x - previous.x, y: p.y - previous.y), width: view.bounds.width, gain: 1.2)
                previous = p
            case .cancelled, .ended, .failed:
                cancel()
            default: break
            }
        }

        @objc private func scrolled(_ pan: UIPanGestureRecognizer) {
            guard model.actualControl, !model.leftButtonDown else { return }
            if pan.state == .began { scrolling = .zero }
            guard pan.state == .began || pan.state == .changed else { return }
            let d = pan.translation(in: pan.view)
            pan.setTranslation(.zero, in: pan.view)
            scrolling.x += d.x * 2
            scrolling.y += d.y * 2
            let threshold: CGFloat = model.sharing ? 24 : 2
            let x = abs(scrolling.x) >= threshold ? Int(scrolling.x) : 0
            let y = abs(scrolling.y) >= threshold ? Int(scrolling.y) : 0
            if x != 0 || y != 0 {
                model.scroll(dx: x, dy: y)
                scrolling.x -= CGFloat(x)
                scrolling.y -= CGFloat(y)
            }
        }

        @objc private func zoom(_ pinch: UIPinchGestureRecognizer) {
            guard let fit = owner.desktop else { return }
            if pinch.state == .began || pinch.state == .changed {
                owner.transform?(fit.magnified(by: pinch.scale, anchor: pinch.location(in: pinch.view)))
                pinch.scale = 1
            }
        }
    }
}
