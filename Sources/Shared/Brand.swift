import SwiftUI

extension ShapeStyle where Self == Color {
    static var night: Color { Color(red: 0.027, green: 0.054, blue: 0.083) }
    static var deck: Color { Color(red: 0.065, green: 0.108, blue: 0.146) }
    static var line: Color { Color.white.opacity(0.11) }
    static var signal: Color { Color(red: 0.23, green: 0.92, blue: 0.81) }
    static var amber: Color { Color(red: 1, green: 0.7, blue: 0.39) }
    static var muted: Color { Color(red: 0.63, green: 0.72, blue: 0.77) }
}

struct DriftLogo: View {
    var body: some View {
        Canvas { context, size in
            context.withCGContext { DriftGlyph.draw(in: $0, edge: min(size.width, size.height)) }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

struct DriftBackground: View {
    var body: some View {
        LinearGradient(colors: [Color(red: 0.047, green: 0.112, blue: 0.15), .night, .night],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
        .ignoresSafeArea()
    }
}

struct DriftButton: ButtonStyle {
    var quiet = false
    var destructive = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(quiet ? Color.white : .night)
            .frame(maxWidth: .infinity, minHeight: 51)
            .background(quiet ? Color.white.opacity(0.08) : (destructive ? Color.amber : .signal), in: .rect(cornerRadius: 16))
            .contentShape(.rect(cornerRadius: 16))
            .opacity(!enabled ? 0.34 : (configuration.isPressed ? 0.72 : 1))
            .scaleEffect(configuration.isPressed ? 0.987 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

extension View {
    func instrumentPanel(radius: CGFloat = 22) -> some View {
        background(.deck, in: .rect(cornerRadius: radius))
            .overlay { RoundedRectangle(cornerRadius: radius).strokeBorder(.line, lineWidth: 1) }
    }
    func overline() -> some View {
        font(.system(size: 11, weight: .semibold, design: .monospaced)).tracking(1.4).foregroundStyle(.muted)
    }
}
