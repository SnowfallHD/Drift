import SwiftUI
import RemoteCore

struct SessionView: View {
    @Bindable var model: ViewerModel
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.layoutDirection) private var layoutDirection
    @State private var orientation: UIInterfaceOrientation = .unknown
    @State private var zoom: CGFloat = 1
    @State private var systemKeyboard = false
    @State private var full = false
    @State private var lid = false
    @State private var panel: Panel?
    enum Panel: String, Identifiable {
        case activity, system, help
        var id: String { rawValue }
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if lid {
                    Cover(model: model) { lid = false }
                } else {
                    workspace(geo)
                        .allowsHitTesting(model.phase != .connecting)
                        .accessibilityHidden(model.phase == .connecting)
                        .background { TextInput(model: model, visible: $systemKeyboard).frame(width: 1, height: 1) }
                }
                if !lid && model.phase == .connecting {
                    VStack(spacing: 15) {
                        SignalArt(pairing: true).frame(maxWidth: 335, maxHeight: 205)
                        Text("Connecting to \(model.name)").font(.headline).lineLimit(2)
                        Button("Cancel") { model.disconnect() }.padding(10)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(DriftBackground())
                }
            }
            .onChange(of: geo.size, initial: true) { _, _ in readOrientation() }
            .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in
                readOrientation()
            }
        }
        .background(Color.black.ignoresSafeArea())
        .statusBarHidden()
        .modifier(LidBehavior(isClosed: $lid))
        .onChange(of: lid) { _, closed in
            if closed {
                panel = nil
                model.note = nil
                systemKeyboard = false
                model.coverDesktop()
            }
        }
        .onChange(of: model.control) { _, allowed in if !allowed { systemKeyboard = false } }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            systemKeyboard = false
        }
        .sheet(item: $panel) { item in
            if lid || scenePhase != .active {
                Color.night.ignoresSafeArea()
            } else {
                switch item {
                case .system: SystemActivityView(model: model)
                case .activity: ActivityView(model: model)
                case .help: Instructions()
                }
            }
        }
        .alert("Drift", isPresented: .init(get: { model.note != nil }, set: { if !$0 { model.note = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(model.note ?? "") }
    }

    @ViewBuilder private func workspace(_ geo: GeometryProxy) -> some View {
        let size = geo.size
        let split = geo.division
        let horizontalFold = split.map { $0.width > $0.height } ?? false
        let mode: LayoutChoice = {
            if systemKeyboard || (split == nil && (model.viewOnly || !model.control)) { return .desktop }
            if model.layout != .automatic { return model.layout }
            if split != nil { return .laptop }
            if size.width < 560 && size.height > size.width * 1.28 && model.control { return .pad }
            return .desktop
        }()
        if split == nil && verticalSizeClass == .compact && size.width > size.height {
            landscape(mode, in: geo)
        } else if mode == .desktop {
            display()
        } else if let split, !horizontalFold {
            HStack(spacing: split.width) {
                display().frame(width: max(0, split.minX))
                keyboard(mode == .laptop)
            }
        } else {
            let height = split?.minY ?? (mode == .pad ? min(size.height * 0.62, size.width * 0.79 + 60) : size.height * 0.5)
            VStack(spacing: split?.height ?? 4) {
                display().frame(height: max(0, height))
                keyboard(mode == .laptop)
            }
        }
    }

    private func readOrientation() {
        if let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }) {
            orientation = scene.effectiveGeometry.interfaceOrientation
        }
    }

    private func landscape(_ mode: LayoutChoice, in geo: GeometryProxy) -> some View {
        // Only reclaim the outer strip opposite the camera. The desktop stays
        // inside both horizontal safe edges, even when the rail is hidden.
        let showRail = !full || systemKeyboard
        let leading = (orientation == .landscapeLeft) == (layoutDirection == .leftToRight)
        let margin = leading ? geo.safeAreaInsets.leading : geo.safeAreaInsets.trailing
        let useMargin = showRail && orientation.isLandscape && !systemKeyboard && margin > 0
        let width = showRail ? max(56, useMargin ? margin : 0) : 0
        let edges: Edge.Set = useMargin ? [leading ? .leading : .trailing, .bottom] : .bottom
        return GeometryReader { field in
            let space = max(0, field.size.width - width)
            let inset: CGFloat = useMargin ? 20 : 0
            let strip = rail(height: field.size.height - 2 * inset)
                .padding(.vertical, inset)
                .frame(width: width)
                .background(.night, ignoresSafeAreaEdges: [])
            HStack(spacing: 0) {
                if showRail && leading { strip }
                display(sideRail: true)
                if mode == .pad {
                    // Use spare width beside a full-height 16:10 Mac. Don't
                    // resize in response to the host renegotiating its stream.
                    let spare = (space - field.size.height * 1.6).rounded(.down)
                    keyboard(false).frame(width: min(152, max(106, spare)))
                } else if mode == .laptop {
                    keyboard(true).frame(width: space * 0.5)
                }
                if showRail && !leading { strip }
            }
        }
        .ignoresSafeArea(.container, edges: edges)
        .persistentSystemOverlays(.hidden)
    }

    private func keyboard(_ showKeys: Bool) -> some View {
        KeyboardDeck(model: model, keyboard: showKeys) { systemKeyboard = true }
    }

    private func display(sideRail: Bool = false) -> some View {
        VStack(spacing: 0) {
            DesktopView(model: model, zoom: $zoom, showFit: !sideRail || full)
                .overlay(alignment: .topTrailing) {
                    if full && !systemKeyboard {
                        Button { full = false } label: {
                            Image(systemName: "chevron.down").font(.system(size: 15, weight: .bold))
                                .frame(width: 44, height: 36).background(.ultraThinMaterial, in: .capsule)
                        }.padding(8).accessibilityLabel("Show controls")
                    }
                }
            if !sideRail && (!full || systemKeyboard) { toolbar }
            if systemKeyboard { Shortcuts(model: model).padding(.horizontal, 9).padding(.bottom, 5).background(.night) }
        }
    }

    private var needsAttention: Bool {
        model.activities?.contains { $0.phase == .waiting } == true
    }

    private var indicator: some View {
        Circle().fill(model.phase == .practice ? Color.amber : .signal).frame(width: 7, height: 7)
    }

    @ViewBuilder private var detail: some View {
        if model.waitingForDisplay { Text("Updating…").foregroundStyle(.muted) }
        else if !model.actualControl { Text("View only").foregroundStyle(.amber) }
        else if let latency = model.latency {
            Text("\(latency) ms").monospacedDigit().foregroundStyle(.muted)
        }
    }

    private var toolbar: some View {
        HStack(spacing: 1) {
            HStack(spacing: 7) {
                indicator
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    detail.font(.caption2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 12)
            attentionButton
            keyboardButton
            sessionMenus
            endButton
        }.padding(.trailing, 4).frame(height: 50).background(.night).tint(.white)
    }

    private func rail(height: CGFloat) -> some View {
        VStack(spacing: 0) {
            if height >= 256 + (needsAttention ? 44 : 0) + (zoom > 1 ? 44 : 0) {
                VStack(spacing: 4) {
                    indicator
                    Text(model.name).font(.system(size: 12, weight: .semibold))
                        .lineLimit(2).minimumScaleFactor(0.85)
                    detail.font(.system(size: 11)).lineLimit(1).minimumScaleFactor(0.8)
                }
                .multilineTextAlignment(.center).padding(.horizontal, 4).padding(.top, 10)
                .accessibilityElement(children: .combine)
                Spacer(minLength: 0)
                fitButton
                attentionButton
                keyboardButton
                sessionMenus
                Spacer(minLength: 0)
                endButton
            } else {
                // The system keyboard can leave less than four buttons of height.
                keyboardButton
                ScrollView(.vertical) {
                    VStack(spacing: 0) {
                        fitButton
                        attentionButton
                        sessionMenus
                        endButton
                    }.frame(maxWidth: .infinity)
                }.scrollBounceBehavior(.basedOnSize)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .tint(.white)
    }

    @ViewBuilder private var fitButton: some View {
        if zoom > 1 {
            Button { zoom = 1 } label: {
                glyph("arrow.down.right.and.arrow.up.left").foregroundStyle(Color.signal)
            }.accessibilityLabel("Fit desktop")
        }
    }

    @ViewBuilder private var attentionButton: some View {
        if needsAttention {
            Button { show(.activity) } label: { glyph("terminal.fill").foregroundStyle(Color.amber) }
                .accessibilityLabel("Coding session needs attention")
        }
    }

    private var keyboardButton: some View {
        Button { systemKeyboard.toggle() } label: { glyph(systemKeyboard ? "keyboard.chevron.compact.down" : "keyboard") }
            .accessibilityLabel(systemKeyboard ? "Dismiss keyboard" : "Show keyboard")
            .disabled(!model.actualControl)
    }

    @ViewBuilder private var sessionMenus: some View {
        Menu {
            if model.control && !model.viewOnly {
                Picker("Layout", selection: $model.layout) {
                    ForEach(LayoutChoice.allCases, id: \.self) { item in Label(item.rawValue, systemImage: item.icon).tag(item) }
                }
            }
            Button("Full screen", systemImage: "arrow.up.left.and.arrow.down.right") {
                model.layout = .desktop
                full = true
                systemKeyboard = false
            }
            Button("Close lid", systemImage: "laptopcomputer") { lid = true }
        } label: { glyph("rectangle.split.2x1") }.accessibilityLabel("Layout")
        Menu {
            if verticalSizeClass == .compact { Text(model.name) }
            if !model.sharing {
                Button("System activity", systemImage: "chart.xyaxis.line") { show(.system) }
            }
            if model.info != nil {
                Menu("Picture quality", systemImage: "speedometer") {
                    Picker("Quality", selection: Binding(get: { model.quality }, set: { model.setQuality($0) })) {
                        ForEach(Quality.allCases) { choice in
                            Text("\(choice.title) · up to \(choice.fps) fps").tag(choice)
                        }
                    }
                }
                if let info = model.info, info.displays.count > 1 {
                    Menu("Display", systemImage: "display.2") {
                        ForEach(info.displays) { display in
                            Button { model.selectDisplay(display.id) } label: {
                                Label(display.name, systemImage: display.id == info.selected ? "checkmark" : "display")
                            }
                        }
                    }
                }
                Button("Coding activity", systemImage: "terminal") { show(.activity) }
            }
            if model.phase == .live {
                Button(model.sharing ? "Screen Sharing" : "Stream details", systemImage: "waveform.path.ecg") {
                    let fps = model.measuredFPS.map { "\($0) updates in the last second" } ?? "Measuring…"
                    let size = "\(Int(model.screenSize.width)) × \(Int(model.screenSize.height))"
                    let codec = model.sharing ? "RFB" : "H.264"
                    model.note = "\(codec) · \(size)\n\(fps)\nStatic desktops update only when they change."
                }
            }
            if model.control {
                Toggle("View only", systemImage: "eye", isOn: .init(get: { model.viewOnly }, set: { next in
                    model.releasePointer()
                    model.viewOnly = next
                    model.modifiers = []
                    if next { systemKeyboard = false }
                }))
            }
            Button("Gestures and help", systemImage: "questionmark.circle") { show(.help) }
        } label: { glyph("ellipsis.circle") }.accessibilityLabel("Session options")
    }

    private var endButton: some View {
        Button { model.disconnect() } label: { glyph("xmark").foregroundStyle(Color.amber) }
            .accessibilityLabel(model.phase == .practice ? "End practice" : "Disconnect")
    }

    private func show(_ item: Panel) {
        systemKeyboard = false
        panel = item
    }
    private func glyph(_ name: String) -> some View {
        Image(systemName: name).font(.system(size: 18, weight: .medium)).frame(width: 44, height: 44).contentShape(.rect)
    }
}

private struct LidBehavior: ViewModifier {
    @Binding var isClosed: Bool
    @ViewBuilder func body(content: Content) -> some View {
        #if compiler(>=6.4)
        if #available(iOS 27.1, *) {
            content.onHingeChange { old, new in
                // Angle changes can keep arriving after the status becomes
                // closed. They must not reopen the cover on the outer screen.
                guard let from = old.hinge?.status, let to = new.hinge?.status, from != to else { return }
                if to == .closed { isClosed = true }
                else if from == .closed { isClosed = false }
            }
        } else { content }
        #else
        content
        #endif
    }
}

private struct Cover: View {
    let model: ViewerModel
    let resume: () -> Void
    var body: some View {
        VStack(spacing: 10) {
            Spacer()
            DriftLogo().frame(width: 108).shadow(color: .signal.opacity(0.34), radius: 24)
            Text("Drift").font(.headline).padding(.top, 14)
            Text(model.phase == .practice ? "Local practice" : model.phase == .connecting ? "Connecting…" : "Session connected").foregroundStyle(.muted).font(.subheadline)
            Spacer()
            Button("Open desktop", action: resume).buttonStyle(DriftButton(quiet: true)).frame(maxWidth: 260)
            Button("Disconnect") { model.disconnect() }.frame(height: 44).accessibilityIdentifier("cover.disconnect")
        }
        .padding(18).frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LinearGradient(colors: [Color(white: 0.22), Color(white: 0.10), Color(white: 0.18)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing).ignoresSafeArea())
    }
}

private struct ActivityView: View {
    let model: ViewerModel
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Group {
                if let statuses = model.activities, !statuses.isEmpty {
                    List(statuses) { item in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(item.tool.rawValue).font(.headline)
                                Text(String(item.id.prefix(5))).font(.system(.caption, design: .monospaced)).foregroundStyle(.muted)
                                Spacer()
                                Text(item.phase.rawValue.capitalized).foregroundStyle(item.phase == .waiting ? Color.amber : .signal)
                            }
                            Text(item.updated, style: .relative).font(.caption).foregroundStyle(.muted)
                        }.padding(.vertical, 4)
                    }
                } else {
                    ContentUnavailableView("No recent activity", systemImage: "terminal",
                        description: Text("Enable coding activity on Drift Host and configure Codex or Claude Code hooks. Only status events from the last 12 hours appear."))
                }
            }.navigationTitle("Coding activity").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
