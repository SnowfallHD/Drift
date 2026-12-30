import SwiftUI

/// The two signals meet at center. Idle art is static to avoid redraws.
struct SignalArt: View {
  var pairing = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  var body: some View {
    TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !pairing || reduceMotion)) {
      timeline in
      let phase: Double =
        pairing && !reduceMotion ? timeline.date.timeIntervalSinceReferenceDate * 2 : 0
      Canvas { context, size in
        Self.draw(context: &context, size: size, phase: phase)
      }.accessibilityHidden(true)
    }
  }

  private static func draw(context: inout GraphicsContext, size: CGSize, phase: Double) {
    let unit = min(size.width / 360, size.height / 236)
    context.translateBy(x: size.width / 2, y: size.height / 2)
    context.scaleBy(x: unit, y: unit)
    let halo = GraphicsContext.Shading.radialGradient(
      Gradient(colors: [.signal.opacity(0.11), .signal.opacity(0)]),
      center: .zero, startRadius: 1, endRadius: 154)
    context.fill(Path(ellipseIn: CGRect(x: -160, y: -160, width: 320, height: 320)), with: halo)
    for radius: CGFloat in [52, 86, 112] {
      let circle = CGRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2)
      context.stroke(Path(ellipseIn: circle), with: .color(.signal.opacity(0.12)), lineWidth: 0.7)
    }
    for tick in 0..<80 {
      var path = Path()
      let angle = Double(tick) * .pi / 40
      let inner = tick.isMultiple(of: 5) ? 101.0 : 108.0
      path.move(to: .init(x: inner * cos(angle), y: inner * sin(angle)))
      path.addLine(to: .init(x: 112 * cos(angle), y: 112 * sin(angle)))
      context.stroke(
        path, with: .color(.signal.opacity(tick.isMultiple(of: 5) ? 0.45 : 0.25)), lineWidth: 1)
    }
    for i in 0...20 {
      let fraction: Double = Double(i) / 20
      var path = Path()
      for j in -172...172 {
        let p: Double = Double(j) / 172
        let weight: Double = pow(max(0.0, 1.0 - p * p), 2.5)
        let amplitude: Double = 52.0 + 24.0 * cos(fraction * Double.pi)
        let base: Double = (6.9 * p) + phase
        let pulse: Double = Darwin.sin(base + (fraction * 2.6))
        let wave: Double = cos(2.85 * p - fraction * 1.8)
        let y: Double = weight * amplitude * pulse * wave
        if j == -172 {
          path.move(to: CGPoint(x: Double(j), y: y))
        } else {
          path.addLine(to: CGPoint(x: Double(j), y: y))
        }
      }
      let strong = i == 0 || i == 20
      let alpha = strong ? 1.0 : 0.22 + 0.36 * abs(fraction - 0.5)
      context.stroke(
        path,
        with: .linearGradient(
          Gradient(colors: [
            Color.signal.opacity(alpha * 0.2), .signal.opacity(alpha), .white.opacity(alpha),
            Color(red: 0.4, green: 0.62, blue: 1).opacity(alpha), Color.blue.opacity(alpha * 0.2),
          ]), startPoint: .init(x: -170, y: 0), endPoint: .init(x: 170, y: 0)),
        style: .init(lineWidth: strong ? 2 : 0.85, lineCap: .round))
    }
    for sign in [-1.0, 1.0] {
      let rect = CGRect(x: sign * 144 - 26, y: -26, width: 52, height: 52)
      context.fill(Path(roundedRect: rect, cornerRadius: 16), with: .color(.deck))
      context.stroke(Path(roundedRect: rect, cornerRadius: 16), with: .color(.white.opacity(0.16)))
      let device = Image(systemName: sign < 0 ? "iphone" : "desktopcomputer")
      let symbol = context.resolve(
        Text(device).font(.system(size: 23, weight: .regular)).foregroundStyle(.white))
      context.draw(symbol, at: CGPoint(x: sign * 144, y: 0))
    }
  }
}
