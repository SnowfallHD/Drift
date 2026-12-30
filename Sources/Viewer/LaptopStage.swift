import SwiftUI

struct LaptopSpin {
    var yaw = 0.655
    var pitch = 0.98
    var momentum = 0.0
    var release = Date.distantPast

    func angle(at date: Date) -> Double {
        yaw + momentum * (1 - exp(-4.6 * max(0, date.timeIntervalSince(release))))
    }

    mutating func turn(_ value: DragGesture.Value, reduceMotion: Bool) {
        let next = angle(at: value.time) + value.translation.width / 82
        yaw = atan2(sin(next), cos(next))
        pitch = min(1.43, max(0.28, pitch - value.translation.height / 185))
        release = value.time
        let delta = value.predictedEndTranslation.width - value.translation.width
        momentum = reduceMotion ? 0 : min(3.8, max(-3.8, delta / 160))
    }
}

struct LaptopStage: View {
    let model: ViewerModel
    let space: CGRect
    let destination: CGRect?
    let spin: LaptopSpin
    let drag: CGSize
    let finish: Finish
    @Binding var fading: Bool
    @State private var started: Date?
    @State private var elapsed = 0.0
    private let opened = 1.07
    private let diveDuration = 0.62
    let paused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.scenePhase) private var phase

    var body: some View {
        let waiting = model.phase == .connecting && elapsed >= opened
        TimelineView(.animation(minimumInterval: model.entering ? 1 / 60 : 1 / 30,
                                paused: reduced || paused || phase != .active || waiting)) { tick in
            let now = tick.date
            let idle = reduced ? 0 : (started ?? now).timeIntervalSinceReferenceDate
            let turn = ease(elapsed / 0.62)
            let opening = ease((elapsed - 0.27) / 0.78)
            let zoom = ease((elapsed - opened) / diveDuration)
            let raw = spin.angle(at: started ?? now) + drag.width / 82 + 0.087 * sin(idle * 0.65)
            let elevation = min(1.45, max(0.25, spin.pitch - drag.height / 185 + 0.047 * sin(idle * 0.82)))
            let laptop = Laptop(frame: space, destination: destination, finish: finish,
                                yaw: atan2(sin(raw), cos(raw)), pitch: elevation, float: 7.8 * sin(idle * 1.32),
                                turn: turn, open: opening, zoom: zoom)
            ZStack(alignment: .topLeading) {
                Canvas { canvas, _ in
                    canvas.withCGContext { laptop.draw(in: $0) }
                }.opacity(1 - ease((zoom - 0.44) / 0.56))
                if zoom > 0, let destination, destination.width > 0, destination.height > 0 {
                    let fit = min(laptop.screen.width / destination.width, laptop.screen.height / destination.height)
                    DesktopImage(model: model)
                        .frame(width: destination.width, height: destination.height)
                        .scaleEffect(fit)
                        .position(x: laptop.screen.midX, y: laptop.screen.midY)
                        .opacity(ease(zoom / 0.35))
                }
            }
            .onChange(of: now) { previous, current in
                guard model.entering, !reduced, !paused, phase == .active else { return }
                if started == nil { started = current }
                // Cap catch-up when the first desktop layout stalls the main thread. An open
                // lid waits for the first frame, even when authentication takes longer.
                let step = min(1.0 / 24, max(0, current.timeIntervalSince(previous)))
                elapsed = min(elapsed + step, model.phase == .connecting ? opened : opened + diveDuration)
                if elapsed >= opened + 0.23 && !fading {
                    withAnimation(.easeInOut(duration: 0.39)) { fading = true }
                }
                if elapsed >= opened + diveDuration { model.entering = false }
            }
        }
        .onChange(of: model.entering) { _, entering in
            if !entering { started = nil; elapsed = 0 }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func ease(_ t: Double) -> Double {
        let u = min(1, max(0, t))
        return u * u * (3 - 2 * u)
    }
}
