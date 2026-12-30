import SwiftUI
import RemoteCore

@main
struct DriftApp: App {
    @State private var model = ViewerModel()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            ZStack {
                if model.sessionActive {
                    SessionView(model: model)
                } else {
                    HomeView(model: model)
                }
                if phase != .active {
                    Color.night.ignoresSafeArea()
                    DriftLogo().frame(width: 74)
                }
            }
            .preferredColorScheme(.dark)
            .tint(.signal)
            .alert("Connection issue", isPresented: Binding(
                get: { model.problem != nil }, set: { if !$0 { model.problem = nil } }
            )) { Button("OK", role: .cancel) {} }
            message: { Text(model.problem ?? "") }
            .onChange(of: phase) { _, next in
                if next == .background && model.sessionActive { model.disconnect() }
                if next == .active { Task { await model.checkTunnel() } }
            }
        }
    }
}

extension GeometryProxy {
    var division: CGRect? {
        #if compiler(>=6.4)
        if #available(iOS 27.1, *) {
            return reservedRegions(kind: .division).first(where: { $0.isActive })?.frame
        }
        #endif
        return nil
    }
}

struct HomeView: View {
    @Bindable var model: ViewerModel
    @State private var sheet: Sheet?
    @State private var remove: SavedMac?
    private enum Sheet: String, Identifiable {
        case setup, sharing, help
        var id: String { rawValue }
    }

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width > 630 && geo.size.width > geo.size.height * 0.93
            let compactHeight = geo.size.height < 470
            let split = geo.division
            let verticalFold = split.map { $0.height > $0.width } ?? false
            let sideBySide = split == nil ? wide : verticalFold
            if sideBySide {
                let mid = split?.midX ?? geo.size.width * 0.5
                HStack(spacing: 0) {
                    VStack(spacing: 0) {
                        header
                        Spacer()
                        SignalArt().frame(maxHeight: compactHeight ? 135 : 246)
                        Spacer()
                        tunnelStatus
                    }
                    .padding(.horizontal, 23).padding(.vertical, 16)
                    .frame(width: mid)
                    ScrollView {
                        VStack(spacing: compactHeight ? 14 : 24) {
                            if !model.saved.isEmpty { savedList }
                            connectOptions(compact: compactHeight)
                        }
                        .frame(maxWidth: 410)
                        .padding(.horizontal, 24).padding(.vertical, 16)
                        .frame(minHeight: geo.size.height)
                        .frame(maxWidth: .infinity)
                    }.scrollBounceBehavior(.basedOnSize)
                }
            } else if let split {
                VStack(spacing: 0) {
                    VStack(spacing: 8) {
                        header
                        SignalArt()
                        tunnelStatus
                    }
                    .padding(20)
                    .frame(height: max(0, split.minY))
                    Color.clear.frame(height: split.height)
                    ScrollView {
                        VStack(spacing: 16) {
                            if !model.saved.isEmpty { savedList }
                            connectOptions(compact: true)
                        }.padding(18).frame(maxWidth: 480).frame(maxWidth: .infinity)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                }
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        header.padding(.top, 8)
                        if model.saved.isEmpty {
                            Spacer(minLength: 18)
                            SignalArt()
                                .frame(height: min(275, max(140, geo.size.height * 0.335)))
                            Spacer(minLength: 16)
                        } else {
                            savedList.padding(.top, 32)
                            Spacer(minLength: 28)
                        }
                        connectOptions(compact: false)
                        Spacer(minLength: 16)
                        tunnelStatus.padding(.bottom, 14)
                    }
                    .frame(maxWidth: 460, minHeight: geo.size.height)
                    .padding(.horizontal, 24).frame(maxWidth: .infinity)
                }.scrollBounceBehavior(.basedOnSize)
            }
        }
        .background(DriftBackground())
        .task { await model.checkTunnel() }
        .sheet(item: $sheet) { route in
            switch route {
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
        } message: { _ in Text("This removes its pairing key from this iPhone.") }
    }

    private var header: some View {
        HStack(spacing: 9) {
            DriftLogo().frame(width: 42)
            Text("Drift").font(.system(size: 32, weight: .bold, design: .rounded)).tracking(-1.2)
            Spacer()
            Button { sheet = .help } label: {
                Image(systemName: "questionmark.circle").font(.system(size: 22, weight: .medium))
                    .foregroundStyle(.muted).frame(width: 44, height: 44).contentShape(.circle)
            }.accessibilityLabel("Setup guide")
        }
    }

    private var tunnelStatus: some View {
        Button { Task { await model.checkTunnel() } } label: {
            HStack(spacing: 8) {
                Image(systemName: model.tunnelAvailable ? "lock.shield.fill" : "arrow.clockwise")
                Text(model.tunnelAvailable ? "Tailnet interface found" : "Check Tailscale connection")
            }
            .font(.footnote.weight(.medium))
            .foregroundStyle(model.tunnelAvailable ? .signal : Color.muted)
            .frame(minHeight: 44)
        }
    }

    private var savedList: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("YOUR MACS").overline()
            ForEach(model.saved) { mac in
                HStack(spacing: 0) {
                    Button { model.connect(.saved(mac), name: mac.name) } label: {
                        HStack(spacing: 14) {
                            Image(systemName: "desktopcomputer").font(.title2).foregroundStyle(.signal)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(mac.name).lineLimit(1).font(.headline).foregroundStyle(.white)
                                Text(mac.address).font(.system(.caption, design: .monospaced)).foregroundStyle(.muted)
                            }
                            Spacer()
                        }.contentShape(.rect).padding(.leading, 18).frame(minHeight: 83)
                    }.accessibilityHint("Connect to this Mac")
                    Menu {
                        Button("Forget Mac", systemImage: "trash", role: .destructive) { remove = mac }
                    } label: { Image(systemName: "ellipsis").frame(width: 56, height: 52) }
                    .accessibilityLabel("Manage \(mac.name)")
                }.instrumentPanel()
            }
        }
    }

    @ViewBuilder
    private func connectOptions(compact: Bool) -> some View {
        VStack(spacing: compact ? 12 : 24) {
            if model.saved.isEmpty {
                VStack(spacing: 9) {
                    Text("Connect to your Mac")
                        .font(.system(size: compact ? 24 : 31, weight: .bold, design: .rounded)).tracking(-0.8)
                        .minimumScaleFactor(0.74).lineLimit(1)
                    Text("Scan the code in Drift Host or use your Mac’s built-in Screen Sharing.")
                        .font(compact ? .subheadline : .body).lineSpacing(2)
                        .foregroundStyle(.muted).fixedSize(horizontal: false, vertical: true)
                }
                .multilineTextAlignment(.center)
            }
            VStack(spacing: 12) {
                Button { sheet = .setup } label: {
                    Label(model.saved.isEmpty ? "Scan pairing code" : "Pair another Mac", systemImage: "qrcode.viewfinder")
                }.buttonStyle(DriftButton())
                Button { sheet = .sharing } label: {
                    Label("Use Screen Sharing", systemImage: "rectangle.on.rectangle")
                }.buttonStyle(DriftButton(quiet: true))
                Button { model.practice() } label: {
                    Label("Try the controls", systemImage: "hand.tap").font(.subheadline.weight(.semibold))
                        .frame(minHeight: 44).frame(maxWidth: .infinity).contentShape(.rect)
                }.accessibilityIdentifier("practice")
            }
        }
    }
}
