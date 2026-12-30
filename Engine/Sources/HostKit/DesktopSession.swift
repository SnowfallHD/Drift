import ApplicationServices
import Foundation
import RemoteCore

@MainActor
public final class DesktopSession {
    private let allowControl: Bool
    private let reportActivity: Bool
    private let reportSystem: Bool
    private let screen = ScreenStream()
    private let fit: DisplayFit?
    private let restoreFailed: () -> Void
    private let input = RemoteInput()
    private var lastSeen = ContinuousClock.now

    public init(allowControl: Bool, reportActivity: Bool, reportSystem: Bool = false,
                fitDisplay: Bool, restoreFailed: @escaping () -> Void) {
        self.fit = fitDisplay ? DisplayFit() : nil
        self.restoreFailed = restoreFailed
        self.allowControl = allowControl
        self.reportActivity = reportActivity
        self.reportSystem = reportSystem
    }

    public func run(_ link: Connection) async throws {
        let watcher = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard let self, !Task.isCancelled else { return }
                if self.lastSeen.duration(to: .now) > .seconds(20) { link.close(); return }
            }
        }
        let failure: Error?
        do { try await exchange(link); failure = nil }
        catch { failure = error }
        watcher.cancel()
        input.release()
        await screen.stop()
        if fit?.restore() == false { restoreFailed() }
        if let failure { throw failure }
    }

    private func exchange(_ link: Connection) async throws {
        var started = false
        var sampler: SystemSampler?
        var lastStatuses: [AgentStatus]?
        while !Task.isCancelled {
            let packet = try await link.readPacket(accepting: [.request])
            let request = try JSONDecoder().decode(Request.self, from: packet.payload)
            try Task.checkCancellation()
            lastSeen = .now
            switch request {
            case .start(let version, let stream):
                guard !started, version == Packet.version else {
                    try await link.send(Packet(response: .incompatible))
                    throw LinkError.incompatible
                }
                try await configure(stream, link: link)
                if reportSystem && stream.wantsSystemActivity == true { sampler = SystemSampler() }
                started = true
            case .resize(let stream) where started:
                input.release()
                try await configure(stream, link: link)
            case .input(let event) where started:
                guard event.valid else { throw LinkError.invalidMessage }
                if allowControl, let bounds = screen.bounds { input.apply(event, in: bounds) }
            case .ping(let stamp) where started:
                try await link.send(Packet(response: .pong(stamp)))
                if let sample = await sampler?.sample() {
                    try await link.send(Packet(response: .system(sample)))
                }
                if reportActivity {
                    let statuses = await ActivityStore.latest()
                    if statuses != lastStatuses {
                        try await link.send(Packet(response: .activity(statuses)))
                        lastStatuses = statuses
                    }
                }
            default: throw LinkError.invalidMessage
            }
        }
    }

    private func configure(_ request: StreamRequest, link: Connection) async throws {
        do {
            guard CGPreflightScreenCaptureAccess() else { throw LinkError.unavailable }
            try await fit?.adjust(request) { await screen.stop() }
            try Task.checkCancellation()
            try await screen.configure(request, control: allowControl && AXIsProcessTrusted(), link: link)
        } catch {
            try? await link.send(Packet(response: .unavailable))
            throw error
        }
    }
}
