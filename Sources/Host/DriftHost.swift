import SwiftUI
import AppKit
import ApplicationServices
import CoreImage.CIFilterBuiltins
import HostKit
import RemoteCore

@MainActor
@Observable
final class HostModel {
    var status: Sharing.Status = .stopped
    var ip: String?
    var hasScreenAccess = false
    var hasAccessibility = false
    var control = false
    var activity = false
    var systemActivity = false
    var fitDisplay = false
    var showPairing = false
    var warning: String?
    private var service: Sharing?
    private let store = KeyStore(account: "host")
    private var code: PairingCode?
    private var generation = 0
    var running: Bool { status == .starting || status == .ready || status == .connected }
    var payload: String? { status == .ready && showPairing ? code?.text : nil }
    var title: String {
        switch status {
        case .starting: "Starting…"
        case .ready: "Waiting for iPhone"
        case .connected: "iPhone connected"
        case .stopped, .failed: "Sharing is off"
        }
    }

    func refresh() async {
        hasScreenAccess = CGPreflightScreenCaptureAccess()
        hasAccessibility = AXIsProcessTrusted()
        if !hasAccessibility { control = false }
        let tunnel = try? await Tunnel.detect()
        ip = tunnel?.address.value
    }

    func start() async {
        guard !running else { return }
        status = .starting
        warning = nil
        generation += 1
        let attempt = generation
        do {
            guard CGPreflightScreenCaptureAccess() else { throw LinkError.unavailable }
            let tunnel = try await Tunnel.detect()
            guard generation == attempt else { return }
            ip = tunnel.address.value
            let key: PairingKey
            if let existing = try store.load() { key = existing }
            else {
                key = try PairingKey()
                try store.save(key)
            }
            code = PairingCode(address: tunnel.address, key: key)
            let allowControl = control && AXIsProcessTrusted()
            let shareActivity = activity
            let shareSystem = systemActivity
            let shouldFit = fitDisplay
            let service = Sharing(tunnel: tunnel, key: key) { [weak self] next in
                guard let self, self.generation == attempt else { return }
                self.status = next
                if next != .ready { self.showPairing = false }
                if case .failed(let error) = next {
                    self.code = nil
                    self.warning = error.localizedDescription
                }
            } serve: { [weak self] link in
                let session = DesktopSession(allowControl: allowControl, reportActivity: shareActivity,
                                             reportSystem: shareSystem, fitDisplay: shouldFit) {
                    self?.warning = "The display couldn’t be restored. Quit Drift Host to reset the temporary resolution."
                }
                try await session.run(link)
            }
            self.service = service
            try service.start()
        } catch {
            guard generation == attempt else { return }
            stop()
            warning = error.localizedDescription
        }
    }

    func stop() {
        generation += 1
        service?.stop()
        service = nil
        code = nil
        showPairing = false
        status = .stopped
    }

    func revoke() {
        stop()
        do {
            try store.delete()
            warning = "Pairing revoked. Start sharing to generate a new code."
        } catch { warning = error.localizedDescription }
    }

    func permissions(screen: Bool) {
        if screen { _ = CGRequestScreenCaptureAccess() }
        let pane = screen ? "ScreenCapture" : "Accessibility"
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_" + pane) {
            NSWorkspace.shared.open(url)
        }
    }
}

// The listener and user-session observer must outlive the settings window.
@MainActor
final class HostDelegate: NSObject, NSApplicationDelegate {
    let host = HostModel()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(sessionResigned(_:)),
            name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
    }

    @objc private func sessionResigned(_ notification: Notification) { host.stop() }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) { host.stop() }
}

@main
struct DriftHostApp: App {
    @NSApplicationDelegateAdaptor(HostDelegate.self) private var delegate

    var body: some Scene {
        let host = delegate.host
        Window("Drift Host", id: "main") {
            HostView(host: host)
                .preferredColorScheme(.dark)
                .onDisappear { host.showPairing = false }
        }
        .windowResizability(.contentSize)
        .windowStyle(.hiddenTitleBar)

        MenuBarExtra {
            HostMenu(host: host)
        } label: {
            Image(nsImage: host.status == .connected ? Self.connected : Self.idle)
                .accessibilityLabel("Drift Host, " + host.title)
        }
    }

    private static let idle = icon(connected: false)
    private static let connected = icon(connected: true)

    private static func icon(connected: Bool) -> NSImage {
        let size = NSSize(width: connected ? 27 : 20, height: 20)
        let image = NSImage(size: size, flipped: true) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            DriftGlyph.draw(in: context, edge: 20)
            if connected {
                context.setFillColor(CGColor(gray: 0, alpha: 1))
                context.fillEllipse(in: CGRect(x: 21, y: 7.5, width: 5, height: 5))
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}

private struct HostMenu: View {
    let host: HostModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text(host.title)
        Divider()
        Button("Show Drift Host") {
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
        }
        if host.running {
            Button("Stop Sharing") { host.stop() }
        }
        Divider()
        Button("Quit Drift Host") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}

struct HostView: View {
    @Bindable var host: HostModel
    @Environment(\.scenePhase) private var phase
    @State private var revoking = false
    @State private var manual = false
    var body: some View {
        VStack(spacing: 22) {
            HStack(spacing: 10) {
                DriftLogo().frame(width: 39, height: 39)
                Text("Drift").font(.system(size: 27, weight: .bold, design: .rounded))
                Text("HOST").overline().padding(.horizontal, 8).padding(.vertical, 5).instrumentPanel(radius: 7)
                Spacer()
                HStack(spacing: 7) {
                    Circle().fill(host.running ? Color.signal : .muted).frame(width: 7, height: 7)
                    Text(host.title).font(.system(size: 13, weight: .medium))
                }
            }
            HStack(alignment: .top, spacing: 20) {
                VStack(alignment: .leading, spacing: 16) {
                    Text("THIS MAC").overline()
                    accessRow("network", "Tailscale", host.ip ?? "Connect Tailscale", ready: host.ip != nil) {
                        Task { await host.refresh() }
                    }
                    Divider()
                    accessRow("rectangle.on.rectangle", "Screen Recording", host.hasScreenAccess ? "Allowed" : "Required to share",
                              ready: host.hasScreenAccess) { host.permissions(screen: true) }
                    Divider()
                    accessRow("cursorarrow", "Accessibility", host.hasAccessibility ? "Allowed" : "Optional for control",
                              ready: host.hasAccessibility) { host.permissions(screen: false) }
                    Divider()
                    Toggle(isOn: $host.control) { Text("Allow keyboard and pointer").frame(maxWidth: .infinity, alignment: .leading) }
                        .disabled(!host.hasAccessibility || host.running)
                    Toggle(isOn: $host.fitDisplay) { Text("Fit Mac resolution").frame(maxWidth: .infinity, alignment: .leading) }
                        .disabled(host.running)
                        .help("Use a smaller resolution on a single Mac display during the session. Windows may move.")
                    if host.fitDisplay {
                        Text("Temporarily resizes a single display. Windows may move.").font(.caption).foregroundStyle(.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Toggle(isOn: $host.systemActivity) { Text("Show system activity").frame(maxWidth: .infinity, alignment: .leading) }
                        .disabled(host.running)
                        .help("Share CPU, memory, thermal and power readings during a session. Saved Macs can show the last reading in widgets.")
                    Toggle(isOn: $host.activity) { Text("Show coding activity").frame(maxWidth: .infinity, alignment: .leading) }.disabled(host.running)
                        .help("Share status from configured Codex and Claude Code hooks.")
                }
                .toggleStyle(.switch).controlSize(.small)
                .padding(20).frame(width: 307, alignment: .leading).instrumentPanel()
                VStack(spacing: 14) {
                    if let payload = host.payload, let image = qr(payload) {
                        if manual {
                            Text("Pairing key").font(.headline)
                            Text(String(payload.split(separator: "|").last ?? ""))
                                .font(.system(size: 15, design: .monospaced)).textSelection(.enabled)
                                .privacySensitive().padding(14).instrumentPanel(radius: 15)
                        } else {
                            Image(decorative: image, scale: 1)
                                .resizable().interpolation(.none).frame(width: 180, height: 180)
                                .padding(16).background(.white, in: .rect(cornerRadius: 18))
                        }
                        Text("Keep this code private.").foregroundStyle(.muted)
                        HStack {
                            Button(manual ? "QR code" : "Manual key") { manual.toggle() }
                            Button("Hide code") { host.showPairing = false }
                        }
                    } else {
                        Spacer()
                        Image(systemName: host.status == .connected ? "iphone.radiowaves.left.and.right" : "qrcode.viewfinder")
                            .font(.system(size: 43, weight: .light)).foregroundStyle(.signal).frame(height: 58)
                        Text(host.status == .connected ? (host.control ? "Remote control" : "View only") : "Pair your iPhone")
                            .font(.system(size: 20, weight: .semibold))
                        Text(host.status == .connected ? "Closing this window keeps sharing on. Stop sharing from the Drift menu bar icon." :
                              host.running ? "Scan the code to pair. Sharing stays on in the menu bar when you close this window." :
                              "Connect both devices to Tailscale. Start sharing, then scan the code in Drift.")
                            .foregroundStyle(.muted).multilineTextAlignment(.center).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                        if host.status != .connected {
                            Button("Show pairing code") { manual = false; host.showPairing = true }.disabled(host.status != .ready)
                                .buttonStyle(.bordered).controlSize(.large)
                        }
                        Spacer()
                    }
                }
                .frame(width: 230).frame(maxHeight: .infinity).padding(.horizontal, 14)
            }.fixedSize(horizontal: false, vertical: true)
            if let warning = host.warning {
                Text(warning).foregroundStyle(.amber).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 20) {
                Button("Revoke pairing…") { revoking = true }.buttonStyle(.plain).foregroundStyle(.muted)
                    .confirmationDialog("Stop sharing and revoke the pairing key?", isPresented: $revoking) {
                        Button("Revoke pairing", role: .destructive) { host.revoke() }
                    } message: { Text("Every phone using this key will need to pair again.") }
                Spacer()
                Button {
                    if host.running { host.stop() } else { Task { await host.start() } }
                } label: {
                    Label(host.running ? "Stop sharing" : "Start sharing", systemImage: host.running ? "stop.fill" : "play.fill")
                }
                .buttonStyle(DriftButton(destructive: host.running)).frame(width: 238)
                .disabled(!host.running && (host.ip == nil || !host.hasScreenAccess))
            }
        }
        .frame(width: 587)
        .padding(30).padding(.top, 12).background(DriftBackground()).tint(.signal)
        .task { await host.refresh() }
        .onChange(of: phase) { _, next in
            if next == .active { Task { await host.refresh() } }
            else { host.showPairing = false }
        }
    }

    func accessRow(_ icon: String, _ title: String, _ detail: String, ready: Bool, action: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 17)).frame(width: 21).foregroundStyle(.muted)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).fontWeight(.semibold)
                Text(detail).font(.caption).foregroundStyle(.muted)
            }
            Spacer()
            if ready { Image(systemName: "checkmark.circle.fill").foregroundStyle(.signal) }
            else { Button(title == "Tailscale" ? "Check" : "Settings", action: action) }
        }
    }

    func qr(_ value: String) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(value.utf8)
        filter.correctionLevel = "M"
        guard let image = filter.outputImage else { return nil }
        return CIContext().createCGImage(image, from: image.extent)
    }
}
