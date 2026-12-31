import AVFoundation
import VisionKit
import SwiftUI
import RemoteCore

struct PairingSheet: View {
    let legacy: Bool
    let connect: (ViewerModel.Login, String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var join: PairingCode?
    @State private var address = ""
    @State private var password = ""
    @State private var alias = ""
    @State private var remember = true
    @State private var scanning = false
    @State private var failure: String?
    @State private var manual = false
    @FocusState private var focus: Field?
    private enum Field { case address, secret, name }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if legacy {
                        Text("Use a Mac that already allows VNC access in Screen Sharing. Both devices must be connected to Tailscale.")
                            .foregroundStyle(.muted).fixedSize(horizontal: false, vertical: true)
                        addressField
                        VStack(alignment: .leading, spacing: 8) {
                            Text("VNC password").font(.headline)
                            SecureField("1–8 characters", text: $password)
                                .textContentType(.password).keyboardType(.asciiCapable)
                                .focused($focus, equals: .secret).submitLabel(.go).onSubmit(submit)
                                .padding(16).instrumentPanel(radius: 15)
                                .privacySensitive()
                        }
                        Label("This legacy connection relies on your tailnet for encryption. Use a separate VNC password. Drift won’t save it.", systemImage: "lock.shield")
                            .foregroundStyle(.muted).font(.footnote).fixedSize(horizontal: false, vertical: true)
                        Button("Connect", action: submit).buttonStyle(DriftButton()).disabled(!canSubmit)
                    } else if let join {
                        Label(join.address.value, systemImage: "checkmark.circle.fill").foregroundStyle(.signal).monospacedDigit()
                        Text("Only connect if this address matches the one shown by Drift Host on your Mac.")
                            .foregroundStyle(.muted)
                        TextField("Mac name", text: $alias)
                            .focused($focus, equals: .name).submitLabel(.go).onSubmit(submit)
                            .padding(16).instrumentPanel(radius: 15)
                        Toggle("Remember this Mac", isOn: $remember)
                        Text("Reconnecting requires Face ID or your device passcode. Drift widgets can show a saved Mac’s name and last shared system readings.").font(.footnote).foregroundStyle(.muted)
                        Button("Connect", action: submit).buttonStyle(DriftButton())
                    } else {
                        Text("Open Drift Host on your Mac. Select **Start sharing**, then **Show pairing code**.")
                            .foregroundStyle(.muted).fixedSize(horizontal: false, vertical: true)
                        if manual {
                            addressField
                            SecureField("Pairing key", text: $password).textInputAutocapitalization(.never).autocorrectionDisabled()
                                .keyboardType(.asciiCapable).focused($focus, equals: .secret).submitLabel(.continue).onSubmit(submit)
                                .privacySensitive().padding(16).instrumentPanel(radius: 15)
                            Button("Continue", action: submit).buttonStyle(DriftButton()).disabled(!canSubmit)
                        } else {
                            Group {
                                if scanning {
                                    Scanner { result in
                                        switch result {
                                        case .success(let code): accept(code)
                                        case .failure(let error): scanning = false; failure = error.localizedDescription
                                        }
                                    }
                                } else {
                                    Image(systemName: "qrcode.viewfinder").font(.system(size: 60, weight: .ultraLight))
                                        .foregroundStyle(.signal).frame(maxWidth: .infinity, maxHeight: .infinity)
                                }
                            }
                            .frame(height: 280).background(.deck).clipShape(.rect(cornerRadius: 24))
                            .task { await camera() }
                            if !scanning { Button("Try camera again") { Task { await camera() } }.buttonStyle(DriftButton(quiet: true)) }
                        }
                        Button(manual ? "Scan with camera" : "Enter key manually") {
                            manual.toggle()
                            scanning = false
                            failure = nil
                            password = ""
                        }.frame(maxWidth: .infinity, minHeight: 44)
                    }
                    if let failure { Text(failure).foregroundStyle(.amber).font(.subheadline) }
                }
                .frame(maxWidth: 440).padding(24).frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(DriftBackground())
            .navigationTitle(legacy ? "Screen Sharing" : "Pair your Mac")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                if focus != nil {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(legacy || join != nil ? "Connect" : "Continue", action: submit)
                            .accessibilityIdentifier("pair.submit")
                            .disabled(!canSubmit)
                    }
                }
            }
        }
    }

    private var addressField: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Tailscale address").font(.headline)
            TextField(legacy ? "100.x.y.z or full .ts.net name" : "100.x.y.z", text: $address)
                .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.asciiCapable)
                .focused($focus, equals: .address).submitLabel(.next).onSubmit { focus = .secret }
                .padding(16).instrumentPanel(radius: 15)
        }
    }

    private var trimmedAddress: String { address.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSubmit: Bool {
        join != nil || (!trimmedAddress.isEmpty && (legacy ? VNCPassword.valid(password) : !password.isEmpty))
    }

    private func submit() {
        guard canSubmit else {
            focus = trimmedAddress.isEmpty ? .address : .secret
            if legacy && !trimmedAddress.isEmpty { failure = LinkError.vncPassword.localizedDescription }
            return
        }
        focus = nil
        if let join {
            let name = alias.trimmingCharacters(in: .whitespacesAndNewlines)
            connect(.host(join, remember: remember), name.isEmpty ? "My Mac" : String(name.prefix(48)))
        } else if legacy {
            connect(.sharing(address: trimmedAddress, password: password), "Screen Sharing")
            password = ""
        } else {
            accept("DRIFT1|\(trimmedAddress)|\(password)")
        }
    }

    private func camera() async {
        guard DataScannerViewController.isSupported, await AVCaptureDevice.requestAccess(for: .video),
              DataScannerViewController.isAvailable else {
            failure = "Camera unavailable. Allow camera access in Settings, or enter the key manually."
            return
        }
        guard !Task.isCancelled else { return }
        failure = nil
        scanning = true
    }

    private func accept(_ text: String) {
        do {
            join = try PairingCode(text: text)
            failure = nil
            scanning = false
            password = ""
        } catch { failure = "That isn’t a valid Drift pairing code. Check the address and key." }
    }
}

private struct Scanner: UIViewControllerRepresentable {
    let result: (Result<String, Error>) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(result) }
    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])],
                                                qualityLevel: .balanced, recognizesMultipleItems: false,
                                                isHighFrameRateTrackingEnabled: false, isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        Task { @MainActor in
            do { try scanner.startScanning() }
            catch { result(.failure(error)) }
        }
        return scanner
    }
    func updateUIViewController(_ controller: DataScannerViewController, context: Context) {}
    static func dismantleUIViewController(_ uiViewController: DataScannerViewController, coordinator: Coordinator) {
        uiViewController.stopScanning()
    }
    @MainActor
    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let result: (Result<String, Error>) -> Void
        init(_ result: @escaping (Result<String, Error>) -> Void) { self.result = result }
        func dataScanner(_ scanner: DataScannerViewController, didAdd added: [RecognizedItem], allItems: [RecognizedItem]) {
            for item in added {
                if case .barcode(let barcode) = item, let value = barcode.payloadStringValue {
                    result(.success(value))
                    return
                }
            }
        }
        func dataScanner(_ scanner: DataScannerViewController, becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
            result(.failure(error))
        }
    }
}

struct Instructions: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                Section("Use Drift Host") {
                    Label("Join the same tailnet on your phone and Mac.", systemImage: "network")
                    Label("Open Drift Host on your Mac. Allow Screen Recording and, for control, Accessibility.", systemImage: "desktopcomputer")
                    Label("Enable the controls you want. Click Start sharing, then Show pairing code.", systemImage: "switch.2")
                    Label("Scan the code in Drift. Keep the Mac awake and Drift Host open.", systemImage: "qrcode.viewfinder")
                    Link("Get Drift Host and setup instructions", destination: URL(string: "https://github.com/SnowfallHD/Drift#setup")!)
                }
                Section("Use Screen Sharing") {
                    Text("If your Mac already accepts VNC passwords, enter its Tailscale address and the separate VNC password. This mode mirrors the existing display.")
                    Text("macOS may also expose Screen Sharing to other networks. Use Drift Host for a listener restricted to your tailnet.")
                }
                Section("Controls") {
                    Text("Swipe on the desktop or trackpad to move the pointer. Tap anywhere to click at the pointer. Hold or tap with two fingers to right-click.")
                    Text("After a right-click, keep sliding to move the pointer. To drag, tap once, touch down again nearby and move right away. Lift to release.")
                    Text("Swipe with two fingers to scroll. Pinch the desktop to zoom. The view follows the pointer. In View only, swipe to pan.")
                    Text("Fold iPhone Duo halfway for the keyboard and trackpad. Open flat for the full desktop. Use Layout to switch manually.")
                    Text("Tap a modifier such as ⌘ before a key. For example, ⌘ then Space opens Spotlight.")
                }
                Section("Privacy") {
                    Text("Leaving Drift for another app disconnects the session. Your Mac’s physical display remains visible while sharing. Revoke pairing in Drift Host to invalidate all saved keys.")
                }
            }
            .navigationTitle("Using Drift").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
