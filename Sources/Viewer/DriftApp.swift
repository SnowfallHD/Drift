import SwiftUI
import RemoteCore

@main
struct DriftApp: App {
    @State private var model = ViewerModel()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            ZStack {
                Color.night.ignoresSafeArea()
                if model.sessionActive {
                    SessionView(model: model)
                        .allowsHitTesting(!model.entering)
                        .accessibilityHidden(model.entering)
                }
            }
            .overlayPreferenceValue(DesktopAnchor.self) { anchor in
                if !model.sessionActive || model.entering {
                    GeometryReader { geo in
                        HomeView(model: model, destination: anchor.map { geo[$0] })
                    }
                }
            }
            .overlay {
                if phase != .active {
                    ZStack {
                        Color.night.ignoresSafeArea()
                        DriftLogo().frame(width: 74)
                    }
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
