import RemoteCore
import SwiftUI
import WidgetKit

struct SavedMac: Codable, Identifiable, Equatable {
    let id: UUID
    let name: String
    let address: String
}

enum LayoutChoice: String, CaseIterable {
    case automatic = "Automatic", desktop = "Desktop", laptop = "Laptop", pad = "Trackpad"
    var icon: String {
        switch self {
        case .automatic: "rectangle.2.swap"
        case .desktop: "display"
        case .laptop: "laptopcomputer"
        case .pad: "rectangle.and.hand.point.up.left"
        }
    }
}

@MainActor
@Observable
final class ViewerModel {
    enum Phase: Equatable { case home, connecting, live, practice }
    enum Login {
        case host(PairingCode, remember: Bool)
        case saved(SavedMac)
        case sharing(address: String, password: String)
    }
    var phase: Phase = .home
    var entering = false
    var name = ""
    var problem: String?
    var tunnelAvailable = false
    private(set) var saved: [SavedMac] = []
    private(set) var selectedID: UUID?
    var selectedMac: SavedMac? { saved.first { $0.id == selectedID } ?? saved.first }
    private(set) var widgetMacs: [WidgetMac] = []
    var lastReading: SystemReading? { widgetMacs.first { $0.id == selectedMac?.id }?.last }
    var info: SessionInfo?
    var activities: [AgentStatus]?
    private(set) var readings: [SystemReading] = []
    var latency: Int?
    var measuredFPS: Int?
    var quality: Quality = .balanced
    var layout: LayoutChoice = .automatic
    var control = false
    var viewOnly = false
    var sharing = false
    var screenSize = CGSize(width: 16, height: 10)
    var pointer = CGPoint(x: 0.5, y: 0.5)
    var modifiers: Modifiers = []
    var note: String?
    var practiceText = ""
    var clicks = 0
    var practiceAction = ""
    var leftButtonDown: Bool { button == 1 }
    var practiceScroll = 0
    var actualControl: Bool { !entering && controlAvailable }
    var controlAvailable: Bool {
        control && !viewOnly && ((phase == .live && waitingSince == nil) || phase == .practice)
    }
    var waitingForDisplay: Bool { waitingSince != nil }
    var sessionActive: Bool { phase != .home }

    private(set) var frame: CGImage?
    private var waitingSince: ContinuousClock.Instant?
    @ObservationIgnored private var epoch = 0
    @ObservationIgnored private var socket: Connection?
    @ObservationIgnored private var session: Task<Void, Never>?
    @ObservationIgnored private var writer: Task<Void, Never>?
    @ObservationIgnored private var resize: Task<Void, Never>?
    @ObservationIgnored private var monitor: Task<Void, Never>?
    @ObservationIgnored private var queue: AsyncStream<Request>.Continuation?
    @ObservationIgnored private var viewport = StreamRequest(width: 1920, height: 1080, refresh: 60, quality: .balanced)
    @ObservationIgnored private var lastResponse = ContinuousClock.now
    @ObservationIgnored private var pendingPing: (id: UInt64, sent: ContinuousClock.Instant)?
    @ObservationIgnored private var framesInSecond = 0
    @ObservationIgnored private var sampleWindow = ContinuousClock.now
    @ObservationIgnored private var button: UInt8 = 0
    @ObservationIgnored private var newPairing: PairingCode?
    @ObservationIgnored private var advertised: StreamRequest?
    @ObservationIgnored private var sessionMac: UUID?
    @ObservationIgnored private var lastWrite: ContinuousClock.Instant?

    init() {
        if let data = UserDefaults.standard.data(forKey: "pairedMacs"),
           let saved = try? JSONDecoder().decode([SavedMac].self, from: data) { self.saved = saved }
        selectedID = UserDefaults.standard.string(forKey: "selectedMac").flatMap(UUID.init(uuidString:))
        widgetMacs = WidgetStore.read()
        syncWidgets()
        if let value = UserDefaults.standard.string(forKey: "quality"), let preference = Quality(rawValue: value) {
            quality = preference
        }
    }

    func checkTunnel() async {
        tunnelAvailable = (try? await Tunnel.detect()) != nil
    }

    func select(_ mac: SavedMac) {
        selectedID = mac.id
        UserDefaults.standard.set(mac.id.uuidString, forKey: "selectedMac")
        syncWidgets()
    }

    private func syncWidgets(removing: Bool = false) {
        let previous = widgetMacs
        let selected = selectedMac?.id
        let profiles = saved.filter { $0.id == selected } + saved.filter { $0.id != selected }
        let next = profiles.map { mac in
            let alias = mac.name.contains(mac.address) ? "My Mac" : mac.name
            let prior = previous.first { $0.id == mac.id }?.last
            let latest = (sessionMac == mac.id && phase == .live) ? readings.last : nil
            return WidgetMac(id: mac.id, name: alias, last: latest ?? prior)
        }
        guard next != previous else { return }
        do {
            try WidgetStore.write(next)
            widgetMacs = next
            lastWrite = .now
        } catch {
            // An obsolete widget can never authorize a connection. Also discard its cached label.
            if removing {
                widgetMacs = next
                try? WidgetStore.write([])
                problem = "Pairing removed. Open Drift again to refresh the widgets."
            }
        }
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetStore.kind)
    }

    func forget(_ mac: SavedMac) {
        do {
            try KeyStore(account: mac.id.uuidString).delete()
            saved.removeAll { $0.id == mac.id }
            if selectedID == mac.id {
                selectedID = nil
                UserDefaults.standard.removeObject(forKey: "selectedMac")
            }
            storeProfiles()
            syncWidgets(removing: true)
        } catch { problem = error.localizedDescription }
    }

    private func save(_ code: PairingCode) {
        let existing = saved.first { $0.address == code.address.value }
        let entry = SavedMac(id: existing?.id ?? UUID(), name: name, address: code.address.value)
        do {
            try KeyStore(account: entry.id.uuidString).save(code.key)
            saved.removeAll { $0.id == entry.id }
            saved.insert(entry, at: 0)
            sessionMac = entry.id
            storeProfiles()
            select(entry)
        } catch { note = "Connected for this session. Set a device passcode to save this Mac." }
    }

    private func storeProfiles() {
        if let data = try? JSONEncoder().encode(saved) { UserDefaults.standard.set(data, forKey: "pairedMacs") }
    }

    func practice() {
        disconnect()
        name = "Practice"
        entering = true
        phase = .practice
        control = true
        practiceText = ""
        clicks = 0
        practiceAction = ""
        practiceScroll = 0
    }

    func connect(_ login: Login, name: String) {
        disconnect()
        self.name = name
        entering = true
        phase = .connecting
        if case .sharing = login { sharing = true }
        if case .saved(let mac) = login {
            sessionMac = mac.id
            select(mac)
        }
        let token = epoch
        session = Task { [weak self] in
            guard let self else { return }
            do {
                let tunnel = try await Tunnel.detect()
                guard self.epoch == token else { return }
                let host: TailAddress
                var password: String?
                var key: PairingKey?
                switch login {
                case .host(let code, let remember):
                    host = code.address
                    key = code.key
                    if remember { self.newPairing = code }
                case .saved(let mac):
                    host = try TailAddress(mac.address)
                    let saved = try await Task.detached { try KeyStore(account: mac.id.uuidString).load() }.value
                    guard let saved else { throw LinkError.notPaired }
                    key = saved
                case .sharing(let address, let secret):
                    host = try await TailAddress.resolve(address)
                    guard VNCPassword.valid(secret) else { throw LinkError.vncPassword }
                    password = secret
                }
                guard self.epoch == token else { return }
                let connection = try Connection(mac: host, tunnel: tunnel, key: key)
                self.socket = connection
                try await connection.open()
                try Task.checkCancellation()
                try await self.run(connection, password: password, token: token)
            } catch {
                self.finish(token, error)
            }
        }
    }

    private func run(_ link: Connection, password: String?, token: Int) async throws {
        guard epoch == token else { return }
        let screen = try password.map { _ in try ScreenSharing(link: link) }
        let (commands, continuation) = AsyncStream.makeStream(of: Request.self, bufferingPolicy: .bufferingOldest(256))
        queue = continuation
        if screen == nil {
            viewport.quality = quality
            viewport.wantsSystemActivity = true
            advertised = viewport
            continuation.yield(.start(version: Packet.version, stream: viewport))
        }
        writer = Task { [weak self] in
            do {
                for await request in commands {
                    try Task.checkCancellation()
                    if let screen {
                        if case .input(let event) = request { try await screen.send(event) }
                    } else { try await link.send(Packet(request: request)) }
                }
            } catch { self?.finish(token, error) }
        }
        startWatchdog(token: token)
        if let screen, let password {
            control = true
            try await screen.run(password: password) { [weak self] image in
                await self?.present(image, token: token)
            }
        } else {
            try await receiveVideo(link, token: token)
        }
    }

    private func receiveVideo(_ link: Connection, token: Int) async throws {
        var decoder: VideoDecoder?
        while !Task.isCancelled {
            let packet = try await link.readPacket(accepting: [.response, .format, .video])
            guard epoch == token else { return }
            lastResponse = .now
            switch packet.kind {
            case .response:
                let response = try JSONDecoder().decode(Response.self, from: packet.payload)
                switch response {
                case .ready(let next):
                    guard next.size.valid, next.displays.count <= 32,
                          next.displays.contains(where: { $0.id == next.selected }) else { throw LinkError.invalidMessage }
                    releasePointer()
                    waitingSince = waitingSince ?? .now
                    if info?.selected != next.selected { frame = nil }
                    info = next
                    control = next.canControl
                    decoder = VideoDecoder()
                case .activity(let updates): activities = Array(updates.prefix(16))
                case .system(let sample):
                    guard sample.valid else { throw LinkError.invalidMessage }
                    readings.append(SystemReading(date: .now, sample: sample))
                    if readings.count > 30 { readings.removeFirst() }
                    if sessionMac != nil, phase == .live,
                       readings.count == 1 || (lastWrite?.duration(to: .now) ?? .seconds(60)) >= .seconds(60) {
                        syncWidgets()
                    }
                case .pong(let id):
                    guard let ping = pendingPing, id == ping.id else { continue }
                    pendingPing = nil
                    let elapsed = ping.sent.duration(to: .now).components
                    latency = Int(elapsed.seconds * 1_000 + elapsed.attoseconds / 1_000_000_000_000_000)
                case .busy: throw ViewerError.busy
                case .unavailable: throw LinkError.unavailable
                case .incompatible: throw LinkError.incompatible
                }
            case .format:
                guard let decoder, let size = info?.size else { throw LinkError.invalidMessage }
                try await decoder.configure(packet.payload, expected: size)
            case .video:
                guard let decoder else { throw LinkError.video }
                let image = try await decoder.decode(packet.payload)
                present(image, token: token)
            case .request: throw LinkError.invalidMessage
            }
        }
    }

    private func present(_ image: CGImage, token: Int) {
        guard epoch == token, viewport.display == nil || viewport.display == info?.selected else { return }
        let size = CGSize(width: image.width, height: image.height)
        if screenSize != size { screenSize = size }
        frame = image
        if waitingSince != nil { waitingSince = nil }
        if phase == .connecting {
            phase = .live
            UIApplication.shared.isIdleTimerDisabled = true
            if let code = newPairing { newPairing = nil; save(code) }
            if sessionMac != nil, !readings.isEmpty { syncWidgets() }
        }
        framesInSecond += 1
    }

    private func startWatchdog(token: Int) {
        lastResponse = .now
        waitingSince = .now
        sampleWindow = .now
        framesInSecond = 0
        monitor = Task { [weak self] in
            var tick = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, self.epoch == token, !Task.isCancelled else { return }
                if (self.waitingSince.map { $0.duration(to: .now) > .seconds(15) } ?? false) ||
                    (!self.sharing && self.lastResponse.duration(to: .now) > .seconds(15)) {
                    self.finish(token, LinkError.timeout)
                    return
                }
                let elapsed = self.sampleWindow.duration(to: .now).components
                let seconds = Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
                self.measuredFPS = Int((Double(self.framesInSecond) / max(seconds, 0.1)).rounded())
                self.sampleWindow = .now
                self.framesInSecond = 0
                if !self.sharing && tick.isMultiple(of: 2) {
                    // Only a sequence number crosses the wire. Keep the phone's clock local.
                    let id = UInt64(tick)
                    self.pendingPing = (id, .now)
                    self.emit(.ping(id))
                }
                tick += 1
            }
        }
    }

    func updateViewport(size: CGSize, scale: CGFloat, zoom: CGFloat, fps: Int) {
        guard size.width > 10, size.height > 10 else { return }
        viewport.width = min(16384, Int((size.width * scale).rounded()))
        viewport.height = min(16384, Int((size.height * scale).rounded()))
        viewport.zoom = zoom > 1 ? Double(zoom) : nil
        viewport.refresh = max(1, min(fps, 120))
        scheduleResize()
    }

    func selectDisplay(_ id: UInt32) {
        guard waitingSince == nil, let info, info.selected != id, info.displays.contains(where: { $0.id == id }) else { return }
        releasePointer()
        waitingSince = .now
        viewport.display = id
        scheduleResize()
    }

    func setQuality(_ value: Quality) {
        quality = value
        UserDefaults.standard.set(value.rawValue, forKey: "quality")
        viewport.quality = value
        scheduleResize()
    }

    private func scheduleResize() {
        resize?.cancel()
        guard let advertised, advertised != viewport, !sharing else { return }
        resize = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let self, self.queue != nil else { return }
            self.advertised = self.viewport
            self.emit(.resize(self.viewport))
        }
    }

    private func emit(_ request: Request) {
        if case .dropped = queue?.yield(request) {
            // Never drop a release event silently if the transport stalls.
            finish(epoch, LinkError.timeout)
        }
    }

    private func finish(_ token: Int, _ error: Error) {
        guard epoch == token else { return }
        disconnect()
        problem = (error as? LocalizedError)?.errorDescription ?? LinkError.connection.localizedDescription
    }

    func disconnect() {
        if phase == .live, sessionMac != nil { syncWidgets() }
        sessionMac = nil
        epoch += 1
        session?.cancel()
        session = nil
        writer?.cancel()
        writer = nil
        monitor?.cancel()
        monitor = nil
        resize?.cancel()
        resize = nil
        queue?.finish()
        queue = nil
        socket?.close()
        socket = nil
        newPairing = nil
        advertised = nil
        viewport.display = nil
        waitingSince = nil
        frame = nil
        entering = false
        phase = .home
        info = nil
        activities = nil
        readings.removeAll()
        problem = nil
        note = nil
        measuredFPS = nil
        pendingPing = nil
        latency = nil
        sharing = false
        control = false
        viewOnly = false
        modifiers = []
        layout = .automatic
        button = 0
        pointer = CGPoint(x: 0.5, y: 0.5)
        screenSize = CGSize(width: 16, height: 10)
        UIApplication.shared.isIdleTimerDisabled = false
    }

    func pointerTo(_ p: CGPoint, mask: UInt8 = 0, clickCount: UInt8? = nil) {
        guard actualControl else { return }
        let safe = CGPoint(x: min(1, max(0, p.x)), y: min(1, max(0, p.y)))
        pointer = safe
        if phase == .practice {
            if mask != 0 && button == 0 {
                clicks += 1
                practiceAction = mask == 4 ? "Right click" : "Holding"
            } else if mask == 0 && button == 1 {
                practiceAction = "Released"
            }
        }
        button = mask
        emit(.input(.pointer(x: safe.x, y: safe.y, buttons: mask, clickCount: clickCount)))
    }

    func coverDesktop() {
        releasePointer()
        modifiers = []
        // Reopening creates a fresh viewport. Never resize the Mac to match the lid.
        if viewport.display == nil || viewport.display == info?.selected {
            resize?.cancel()
            resize = nil
        }
    }

    func releasePointer() {
        if button != 0 { pointerTo(pointer) }
    }

    func click(right: Bool, count: UInt8 = 1) {
        guard actualControl, button == 0 else { return }
        pointerTo(pointer, mask: right ? 4 : 1, clickCount: right ? nil : count)
        releasePointer()
        if phase == .practice && !right {
            practiceAction = count == 3 ? "Triple click" : count == 2 ? "Double click" : "Left click"
        }
    }

    func scroll(dx: Int, dy: Int) {
        guard actualControl else { return }
        if phase == .practice { practiceScroll += dy }
        emit(.input(.scroll(dx: min(2048, max(-2048, dx)), dy: min(2048, max(-2048, dy)))))
    }

    func key(_ key: Key, flags: Modifiers = []) {
        guard actualControl else { return }
        let combination = modifiers.union(flags)
        modifiers = []
        if phase == .practice {
            switch key {
            case .character(let s) where combination.subtracting(.shift).isEmpty:
                practiceText.append(combination.contains(.shift) ? s.uppercased() : s)
            case .backspace: if !practiceText.isEmpty { practiceText.removeLast() }
            case .enter: practiceText += "\n"
            case .space: practiceText += " "
            case .tab: practiceText += "    "
            case .escape: practiceText = ""
            default: note = "Shortcut received"
            }
        }
        emit(.input(.key(key, combination)))
    }

    func type(_ string: String) {
        guard actualControl, !string.isEmpty else { return }
        if !modifiers.isEmpty, string.count == 1 { key(.character(string)); return }
        guard string.utf8.count <= 4096 else { note = "Send up to 4 KB of text at once."; return }
        if phase == .practice { practiceText += string }
        emit(.input(.text(string)))
    }
}

enum ViewerError: LocalizedError {
    case busy
    var errorDescription: String? { "Another iPhone is connected. End that session before connecting here." }
}
