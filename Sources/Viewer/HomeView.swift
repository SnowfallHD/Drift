import RemoteCore
import SwiftUI

struct HomeView: View {
    let model: ViewerModel
    let destination: CGRect?
    @AppStorage("finish") private var finish = Finish.glacier
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var phase
    @State private var pendingWidget: URL?
    @State private var sheet: Sheet?
    @State private var remove: SavedMac?
    @State private var spin = LaptopSpin()
    @GestureState private var drag = CGSize.zero
    @State private var fading = false

    private enum Sheet: String, Identifiable {
        case setup, sharing, help, activity
        var id: String { rawValue }
    }

    private var mac: SavedMac? { model.selectedMac }
    private var busy: Bool { model.entering }

    var body: some View {
        GeometryReader { geo in
            layout(geo)
                .background {
                    LinearGradient(colors: [Color(red: 0.02, green: 0.04, blue: 0.065),
                                            Color(red: 0.025, green: 0.065, blue: 0.085), .black],
                                   startPoint: .top, endPoint: .bottom).ignoresSafeArea()
                }
                .opacity(fading ? 0 : 1)
                .overlayPreferenceValue(LaptopAnchor.self) { anchor in
                    if let anchor {
                        LaptopStage(model: model, space: geo[anchor], destination: destination,
                                    spin: spin, drag: drag, finish: finish, fading: $fading,
                                    paused: sheet != nil || remove != nil)
                    }
                }
        }
        .task { await model.checkTunnel() }
        .onChange(of: busy) { _, entering in if !entering { fading = false } }
        .onChange(of: reduced && (model.phase == .live || model.phase == .practice), initial: true) { _, skip in
            if skip { model.entering = false }
        }
        .onOpenURL { url in
            guard !model.sessionActive, sheet == nil, remove == nil, WidgetLink.parse(url) != nil else { return }
            pendingWidget = url
        }
        .onChange(of: phase == .active ? pendingWidget : nil) { _, url in
            // A widget can open the app while UIKit is still presenting its launch or privacy cover.
            guard let url, let link = WidgetLink.parse(url) else { return }
            pendingWidget = nil
            guard !model.sessionActive, sheet == nil, remove == nil else { return }
            guard let saved = model.saved.first(where: { $0.id == link.id }) else {
                model.problem = "This Mac is no longer saved. Edit the widget to choose a paired Mac."
                return
            }
            switch link.action {
            case .connect: model.connect(.saved(saved), name: saved.name)
            case .activity: model.select(saved); sheet = .activity
            }
        }
        .sheet(item: $sheet) { route in
            switch route {
            case .activity: SystemActivityView(model: model)
            case .help: Instructions()
            case .setup, .sharing:
                PairingSheet(legacy: route == .sharing) { login, name in
                    sheet = nil
                    model.connect(login, name: name)
                }
            }
        }
        .confirmationDialog("Forget this Mac?", isPresented: Binding(get: { remove != nil },
                            set: { if !$0 { remove = nil } }), presenting: remove) { mac in
            Button("Forget \(mac.name)", role: .destructive) { model.forget(mac) }
        } message: { _ in Text("This removes its pairing key and last widget reading from this iPhone.") }
    }

    @ViewBuilder private func layout(_ geo: GeometryProxy) -> some View {
        let size = geo.size
        let split = geo.division
        let wide = split.map { $0.height > $0.width } ?? (size.width > 610 && size.width > size.height * 0.92)
        if wide {
            let width = split?.minX ?? size.width * 0.53
            HStack(spacing: split?.width ?? 0) {
                VStack(spacing: 0) {
                    header
                    laptop
                    Spacer(minLength: 8)
                }
                .frame(width: width)
                choices(height: size.height)
            }
        } else if let split {
            VStack(spacing: split.height) {
                VStack(spacing: 0) { header; laptop }.frame(height: max(0, split.minY))
                choices(height: max(0, size.height - split.maxY))
            }
        } else {
            ScrollView {
                VStack(spacing: 0) {
                    header
                    heading(compact: size.height < 620).padding(.top, min(42, size.height * 0.046))
                    laptop.frame(minHeight: 178)
                    actions.padding(.bottom, 13)
                }
                .frame(maxWidth: 580, minHeight: size.height).frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private func choices(height: CGFloat) -> some View {
        ScrollView {
            VStack(spacing: height < 410 ? 12 : 38) {
                heading(compact: height < 410)
                actions
            }
            .frame(maxWidth: 460, minHeight: max(0, height - 24)).padding(.vertical, 12).frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private var header: some View {
        HStack(spacing: 8) {
            DriftLogo().frame(width: 33)
            Text("Drift").font(.system(size: 25, weight: .semibold, design: .rounded)).tracking(-0.7)
            Spacer()
            if let mac {
                Button { sheet = .setup } label: { topIcon("plus") }.accessibilityLabel("Pair another Mac")
                Menu {
                    Button("Use Screen Sharing", systemImage: "rectangle.on.rectangle") { sheet = .sharing }
                    Button("Try the controls", systemImage: "hand.tap") { model.practice() }
                    Button("Setup guide", systemImage: "questionmark.circle") { sheet = .help }
                    Divider()
                    Button("Forget \(mac.name)", systemImage: "trash", role: .destructive) { remove = mac }
                } label: { topIcon("ellipsis") }.accessibilityLabel("Mac options")
            } else {
                Button { sheet = .help } label: { topIcon("questionmark") }.accessibilityLabel("Setup guide")
            }
        }
        .padding(.horizontal, 22).padding(.top, 8)
        .opacity(busy ? 0 : 1).disabled(busy).accessibilityHidden(busy)
    }

    private func topIcon(_ name: String) -> some View {
        Image(systemName: name).font(.system(size: 17, weight: .semibold))
            .foregroundStyle(.white).frame(width: 43, height: 43)
            .background(Color.white.opacity(0.065), in: .circle)
            .overlay { Circle().strokeBorder(.line) }.contentShape(.circle)
    }

    private func heading(compact: Bool) -> some View {
        let connecting = model.phase == .connecting || model.phase == .live
        return VStack(spacing: 0) {
            if connecting {
                Text(model.name)
            } else if let mac, model.saved.count > 1 {
                Menu {
                    ForEach(model.saved) { item in
                        Button { model.select(item) } label: {
                            Label(item.name, systemImage: mac.id == item.id ? "checkmark" : "laptopcomputer")
                        }
                    }
                } label: {
                    HStack(spacing: 10) {
                        Text(mac.name)
                        Image(systemName: "chevron.down").font(.system(size: 17, weight: .bold)).foregroundStyle(.muted)
                    }.foregroundStyle(.white)
                }
                .accessibilityHint("Choose a saved Mac")
            } else {
                Text(mac?.name ?? "Your Mac")
            }
            Group {
                if connecting {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Connecting…")
                    }
                } else {
                    Button { Task { await model.checkTunnel() } } label: {
                        HStack(spacing: 8) {
                            if model.tunnelAvailable {
                                Circle().fill(Color.signal).frame(width: 7, height: 7)
                                    .shadow(color: .signal, radius: 5)
                            } else {
                                Image(systemName: "arrow.clockwise").font(.caption.weight(.semibold))
                            }
                            Text(model.tunnelAvailable ? "Tailnet detected" : "Check Tailscale connection")
                        }
                    }.accessibilityHint("Refresh the Tailscale check")
                }
            }
            .tracking(0).font(.subheadline.weight(.medium)).foregroundStyle(.muted).frame(minHeight: 40)
        }
        .font(.system(size: compact ? 29 : 36, weight: .bold, design: .rounded)).tracking(-1)
        .lineLimit(1).minimumScaleFactor(0.57).padding(.horizontal, 18)
        .animation(reduced ? nil : .easeOut(duration: 0.22)) { content in
            content.opacity(model.phase == .home || model.phase == .connecting ? 1 : 0)
        }
        .allowsHitTesting(!busy)
        .accessibilityHidden(busy)
    }

    private var laptop: some View {
        Color.clear
            .anchorPreference(key: LaptopAnchor.self, value: .bounds) { $0 }
            .background {
                GeometryReader { geo in
                    let span = min(geo.size.width * 1.42, geo.size.height * 1.57)
                    RadialGradient(colors: [finish.swatch.opacity(0.19), finish.swatch.opacity(0.065), .clear],
                                   center: .center, startRadius: 0, endRadius: span / 2)
                        .frame(width: span, height: span)
                        .position(x: geo.size.width / 2, y: geo.size.height / 2)
                }
                .allowsHitTesting(false)
            }
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 5)
                .updating($drag) { value, offset, _ in offset = value.translation }
                .onEnded { spin.turn($0, reduceMotion: reduced) }
                .exclusively(before: TapGesture().onEnded { connect() }))
            .accessibilityElement()
            .accessibilityLabel(mac == nil ? "Pair a Mac" : "Connect to \(mac?.name ?? "Mac")")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { connect() }
            .allowsHitTesting(!busy).accessibilityHidden(busy)
    }

    private var actions: some View {
        VStack(spacing: 14) {
            HStack(spacing: 0) {
                ForEach(Finish.allCases, id: \.self) { choice in
                    Button { finish = choice } label: {
                        Circle().fill(LinearGradient(colors: [choice.swatch, choice.swatch.opacity(0.68)],
                                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                            .frame(width: 21, height: 21)
                            .overlay { Circle().strokeBorder(Color.white.opacity(0.3)) }
                            .padding(4)
                            .overlay { if choice == finish { Circle().stroke(.white.opacity(0.95), lineWidth: 1.6) } }
                            .frame(width: 44, height: 44).contentShape(.rect)
                    }
                    .accessibilityLabel(choice.rawValue)
                    .accessibilityAddTraits(finish == choice ? .isSelected : [])
                }
            }.accessibilityElement(children: .contain).accessibilityLabel("Laptop finish")
            Button(action: connect) {
                HStack(spacing: 9) {
                    if mac == nil { Image(systemName: "qrcode.viewfinder") }
                    Text(mac == nil ? "Scan pairing code" : "Connect")
                }
                .font(.headline).foregroundStyle(Color.night)
                .frame(maxWidth: .infinity, minHeight: 56)
                .background(LinearGradient(colors: [Color(red: 0.56, green: 0.99, blue: 0.88), .signal],
                                           startPoint: .topLeading, endPoint: .bottomTrailing), in: .capsule)
                .contentShape(.capsule)
            }
            Group {
                if mac != nil {
                    Button { sheet = .activity } label: {
                        Label("System activity", systemImage: "chart.xyaxis.line").frame(minHeight: 44)
                    }
                } else {
                    let row = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 2)) : AnyLayout(HStackLayout(spacing: 16))
                    row {
                        Button("Use Screen Sharing") { sheet = .sharing }.frame(minHeight: 44)
                        if !typeSize.isAccessibilitySize { Circle().fill(.muted).frame(width: 3, height: 3) }
                        Button("Try the controls") { model.practice() }.frame(minHeight: 44)
                            .accessibilityIdentifier("practice")
                    }
                }
            }.font(.subheadline.weight(.medium)).foregroundStyle(.muted).lineLimit(1).minimumScaleFactor(0.78)
        }
        .padding(.horizontal, 23)
        .opacity(busy ? 0 : 1).disabled(busy).accessibilityHidden(busy)
        .overlay {
            if model.phase == .connecting {
                Button("Cancel") { model.disconnect() }
                    .font(.headline).foregroundStyle(.white).padding(.horizontal, 35).frame(height: 50)
                    .background(Color.white.opacity(0.09), in: .capsule)
            }
        }
    }

    private func connect() {
        guard !model.sessionActive else { return }
        if let mac { model.connect(.saved(mac), name: mac.name) }
        else { sheet = .setup }
    }
}

private struct LaptopAnchor: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = nextValue() ?? value
    }
}
