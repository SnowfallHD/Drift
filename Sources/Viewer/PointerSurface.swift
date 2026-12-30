import RemoteCore
import SwiftUI
import UIKit

struct PointerSurface: UIViewRepresentable {
    let model: ViewerModel
    var desktop: DesktopFit?
    var transform: ((DesktopFit) -> Void)?
    var relative: Bool { desktop == nil }

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isMultipleTouchEnabled = true
        view.backgroundColor = .clear
        view.isAccessibilityElement = true
        view.accessibilityLabel = relative ? "Trackpad" : "Mac desktop"
        view.accessibilityTraits = [.allowsDirectInteraction]
        context.coordinator.attach(view)
        return view
    }
    func updateUIView(_ view: UIView, context: Context) { context.coordinator.owner = self }
    static func dismantleUIView(_ view: UIView, coordinator: Coordinator) {
        if coordinator.dragging { coordinator.owner.model.releasePointer() }
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var owner: PointerSurface
        var dragging = false
        private var previous = CGPoint.zero
        private var pinching = false
        private var scrolling = CGPoint.zero
        private var model: ViewerModel { owner.model }
        init(_ parent: PointerSurface) { self.owner = parent }

        func attach(_ view: UIView) {
            let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
            let right = UITapGestureRecognizer(target: self, action: #selector(tapped))
            right.numberOfTouchesRequired = 2
            let move = UIPanGestureRecognizer(target: self, action: #selector(moved))
            move.maximumNumberOfTouches = 1
            let scroll = UIPanGestureRecognizer(target: self, action: #selector(scrolled))
            scroll.minimumNumberOfTouches = 2
            scroll.maximumNumberOfTouches = 2
            let drag = UILongPressGestureRecognizer(target: self, action: #selector(held))
            drag.minimumPressDuration = 0.32
            drag.allowableMovement = 8
            for recognizer in [tap, right, move, scroll, drag] as [UIGestureRecognizer] {
                recognizer.delegate = self
                view.addGestureRecognizer(recognizer)
            }
            if !owner.relative {
                let pinch = UIPinchGestureRecognizer(target: self, action: #selector(zoom))
                pinch.delegate = self
                view.addGestureRecognizer(pinch)
            }
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            gestureRecognizer is UIPinchGestureRecognizer || other is UIPinchGestureRecognizer
        }

        @objc private func tapped(_ tap: UITapGestureRecognizer) {
            guard tap.state == .ended, model.actualControl else { return }
            let p = tap.location(in: tap.view)
            let target = owner.relative ? model.pointer : owner.desktop?.point(p)
            guard let target else { return }
            let lowerRight = owner.relative && p.x > (tap.view?.bounds.width ?? 0) * 0.82 && p.y > (tap.view?.bounds.height ?? 0) * 0.76
            model.click(target, right: tap.numberOfTouchesRequired == 2 || lowerRight)
            UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.55)
        }

        @objc private func moved(_ pan: UIPanGestureRecognizer) {
            guard let view = pan.view, pan.state == .began || pan.state == .changed, !pinching else { return }
            let delta = pan.translation(in: view)
            pan.setTranslation(.zero, in: view)
            if let fit = owner.desktop {
                if fit.zoom > 1 {
                    owner.transform?(DesktopFit(panel: fit.panel, source: fit.source, zoom: fit.zoom,
                                               offset: CGSize(width: fit.offset.width + delta.x, height: fit.offset.height + delta.y)))
                } else if let point = fit.point(pan.location(in: view)) { model.pointerTo(point) }
            } else {
                moveRelative(delta, in: view.bounds.size, button: 0)
            }
        }

        private func moveRelative(_ delta: CGPoint, in size: CGSize, button: UInt8) {
            let gain = min(2.8, 0.65 + hypot(delta.x, delta.y) / 5)
            let reference = max(180, size.width)
            let aspect = model.screenSize.width / max(1, model.screenSize.height)
            model.pointerTo(CGPoint(x: model.pointer.x + delta.x * gain / reference,
                                    y: model.pointer.y + delta.y * gain * aspect / reference), mask: button)
        }

        @objc private func held(_ press: UILongPressGestureRecognizer) {
            guard let view = press.view else { return }
            let p = press.location(in: view)
            switch press.state {
            case .began:
                guard model.actualControl, let target = owner.relative ? model.pointer : owner.desktop?.point(p) else { return }
                dragging = true
                previous = p
                model.pointerTo(target, mask: 1)
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            case .changed where dragging:
                if let point = owner.desktop?.point(p, clamp: true) { model.pointerTo(point, mask: 1) }
                else if owner.relative { moveRelative(CGPoint(x: p.x - previous.x, y: p.y - previous.y), in: view.bounds.size, button: 1) }
                previous = p
            case .cancelled, .ended, .failed:
                if dragging { dragging = false; model.releasePointer() }
            default: break
            }
        }

        @objc private func scrolled(_ pan: UIPanGestureRecognizer) {
            guard !pinching else { pan.setTranslation(.zero, in: pan.view); return }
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
            pinching = pinch.state == .began || pinch.state == .changed
            if pinching {
                owner.transform?(fit.magnified(by: pinch.scale, anchor: pinch.location(in: pinch.view)))
                pinch.scale = 1
            }
        }
    }
}
