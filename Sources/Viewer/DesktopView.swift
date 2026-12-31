import SwiftUI
import UIKit
import RemoteCore

struct DesktopView: View {
    let model: ViewerModel
    @Binding var zoom: CGFloat
    let showFit: Bool
    @State private var pan = CGSize.zero
    @Environment(\.displayScale) private var displayScale
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        GeometryReader { geo in
            let fit = DesktopFit(panel: geo.size, source: model.screenSize, zoom: zoom, offset: pan)
            ZStack {
                Color.black
                DesktopImage(model: model)
                    // Only the copy in the moving bezel is visible until it reaches this exact frame.
                    .opacity(model.entering ? 0 : 1)
                    .frame(width: fit.image.width, height: fit.image.height)
                    .anchorPreference(key: DesktopAnchor.self, value: .bounds) { model.entering ? $0 : nil }
                    .position(x: fit.image.midX, y: fit.image.midY)
                if model.actualControl {
                    // The host video may arrive a frame or more after the input.
                    // Keep the actual click target visible locally in the meantime.
                    Circle().stroke(.black.opacity(0.62), lineWidth: 3)
                        .overlay { Circle().stroke(Color.signal, lineWidth: 1.5) }
                        .frame(width: 17, height: 17)
                        .position(fit.position(of: model.pointer))
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                PointerSurface(model: model, desktop: fit) { next in
                    zoom = next.zoom
                    pan = model.actualControl ? next.following(model.pointer).offset : next.offset
                }
                if showFit && zoom > 1 {
                    VStack {
                        Spacer()
                        HStack {
                            Spacer()
                            Button { zoom = 1 } label: {
                                Label("Fit", systemImage: "arrow.down.right.and.arrow.up.left")
                                    .font(.caption.bold()).padding(12).background(.ultraThinMaterial, in: .capsule)
                            }.accessibilityLabel("Fit desktop").padding(8)
                        }
                    }
                }
            }
            .clipped()
            .contentShape(.rect)
            .onChange(of: geo.size, initial: true) { _, size in
                zoom = 1
                pan = .zero
                updateSize(size, zoom: 1)
            }
            .onChange(of: zoom > 1 && model.actualControl ? model.pointer : nil) { _, pointer in
                if let pointer { pan = fit.following(pointer).offset }
            }
            .onChange(of: zoom) { _, level in
                if level == 1 { pan = .zero }
                updateSize(geo.size, zoom: level)
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { updateSize(geo.size, zoom: zoom) }
            }
        }
    }

    private func updateSize(_ size: CGSize, zoom: CGFloat) {
        let screen = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }?.screen
        model.updateViewport(size: size, scale: displayScale, zoom: zoom, fps: screen?.maximumFramesPerSecond ?? 60)
    }
}

/// The anchor vanishes with the workspace when the Duo lid is closed.
struct DesktopAnchor: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = nextValue() ?? value
    }
}

struct DesktopImage: View {
    let model: ViewerModel
    var body: some View {
        if model.phase == .practice {
            PracticeDesktop(model: model)
        } else {
            DisplaySurface(model: model)
        }
    }
}

/// Only this view observes frames. SwiftUI may create or discard surfaces
/// during a layout change, so each one draws from the same current image.
private struct DisplaySurface: View {
    let model: ViewerModel
    var body: some View {
        if let frame = model.frame {
            Image(decorative: frame, scale: 1).resizable().interpolation(.medium)
        } else {
            Color.black
        }
    }
}

private struct PracticeDesktop: View {
    let model: ViewerModel
    var body: some View {
        GeometryReader { geo in
            ZStack {
                LinearGradient(colors: [Color(red: 0.03, green: 0.38, blue: 0.48), Color(red: 0.15, green: 0.8, blue: 0.73),
                                        Color(red: 0.98, green: 0.74, blue: 0.51)], startPoint: .bottomLeading, endPoint: .topTrailing)
                Canvas { ctx, _ in
                    for wave in 0..<8 {
                        let y = CGFloat(wave) * 47
                        var ridge = Path()
                        ridge.move(to: CGPoint(x: -40, y: 205 + y))
                        ridge.addCurve(to: CGPoint(x: 1030, y: 105 + y),
                                       control1: CGPoint(x: 490, y: -330 + 1.8 * y), control2: CGPoint(x: 390, y: 750 - y * 0.5))
                        ridge.addLine(to: CGPoint(x: 1030, y: 650))
                        ridge.addLine(to: CGPoint(x: -40, y: 650))
                        ridge.closeSubpath()
                        ctx.fill(ridge, with: .linearGradient(Gradient(colors: [
                            Color(hue: 0.51 + Double(wave) * 0.011, saturation: 0.76, brightness: 0.84 - Double(wave)*0.067),
                            Color(hue: 0.56 + Double(wave) * 0.01, saturation: 0.82, brightness: 0.53 - Double(wave)*0.045)
                        ]), startPoint: .init(x: 0, y: 0), endPoint: .init(x: 820, y: 590)))
                    }
                }
                VStack {
                    HStack(spacing: 24) {
                        DriftLogo().frame(width: 25)
                        Text("Practice").fontWeight(.bold)
                        Text("Local desktop")
                        Spacer()
                        Text("No connection").foregroundStyle(.white.opacity(0.85))
                    }
                    .font(.system(size: 19, weight: .medium))
                    .padding(.horizontal, 26).frame(height: 42).background(.black.opacity(0.33))
                    Spacer()
                    VStack(spacing: 0) {
                        HStack(spacing: 10) {
                            ForEach([Color.red, Color.yellow, Color.green], id: \.self) { color in
                                Circle().fill(color).frame(width: 14, height: 14)
                            }
                            Spacer()
                            Text("Scratchpad").font(.system(size: 22, weight: .medium))
                            Spacer()
                            Text("Aa").foregroundStyle(.muted).frame(width: 60)
                        }.padding(.horizontal, 22).frame(height: 55).background(.white.opacity(0.08))
                        VStack(alignment: .leading, spacing: 19) {
                            Text(model.practiceText.isEmpty ? "Try typing here" : String(model.practiceText.suffix(240)))
                                .font(.system(size: 33, weight: .medium, design: .rounded)).lineLimit(4)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            if model.practiceText.isEmpty {
                                Text("Swipe to move. Tap to click.\nHold to right-click. Tap then swipe to drag.")
                                    .font(.system(size: 23)).lineSpacing(7).foregroundStyle(.muted)
                            }
                            Spacer(minLength: 0)
                            HStack(spacing: 24) {
                                Label(model.clicks == 0 ? "0 clicks" : "\(model.practiceAction) · \(model.clicks)", systemImage: "cursorarrow.click.2")
                                Label("Scroll \(model.practiceScroll)", systemImage: "arrow.up.and.down")
                            }.font(.system(size: 20, weight: .medium, design: .monospaced)).foregroundStyle(.signal)
                        }.padding(30).frame(height: 250)
                    }
                    .frame(width: 590).background(Color.night.opacity(0.95), in: .rect(cornerRadius: 23))
                    .overlay { RoundedRectangle(cornerRadius: 23).strokeBorder(.white.opacity(0.27), lineWidth: 1.5) }
                    .shadow(color: .black.opacity(0.35), radius: 26, y: 16)
                    Spacer()
                    HStack(spacing: 14) {
                        dock("folder.fill", .blue)
                        dock("terminal.fill", .black)
                        dock("pencil.line", .orange)
                        dock("envelope.fill", .indigo)
                        dock("gearshape.fill", .gray)
                    }.padding(10).background(.white.opacity(0.25), in: .rect(cornerRadius: 21)).padding(.bottom, 11)
                }
                Image(systemName: "cursorarrow").symbolVariant(.fill)
                    .font(.system(size: 38, weight: .bold)).foregroundStyle(.white)
                    .shadow(color: .black, radius: 3, y: 2)
                    .position(x: model.pointer.x * 1000 + 11, y: model.pointer.y * 625 + 14)
            }
            .frame(width: 1000, height: 625).clipped()
            .scaleEffect(geo.size.width / 1000, anchor: .topLeading)
        }
    }
    private func dock(_ icon: String, _ color: Color) -> some View {
        Image(systemName: icon).font(.system(size: 27, weight: .medium)).frame(width: 51, height: 51)
            .background(color.gradient, in: .rect(cornerRadius: 13))
    }
}
