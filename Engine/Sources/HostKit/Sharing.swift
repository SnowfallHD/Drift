import Network
import RemoteCore
import Foundation

/// Explicit, foreground-user-controlled sharing. No local-network discovery,
/// wildcard bind, automatic startup, or concurrent controllers.
@MainActor
public final class Sharing {
    public enum Status: Equatable, Sendable {
        case starting, ready, connected, stopped, failed(LinkError)
    }
    private var listener: NWListener?
    private var ingress: TunnelListener?
    private var pending: [UUID: Connection] = [:]
    private var active: Connection?
    private var session: Task<Void, Error>?
    private var watch: Task<Void, Never>?
    private let tunnel: Tunnel
    private let key: PairingKey
    private let status: (Status) -> Void
    private let serve: (Connection) async throws -> Void
    private var running = false

    public init(tunnel: Tunnel, key: PairingKey, status: @escaping (Status) -> Void,
                serve: @escaping (Connection) async throws -> Void) {
        self.tunnel = tunnel
        self.key = key
        self.status = status
        self.serve = serve
    }

    public func start() throws {
        guard listener == nil else { return }
        let parameters = try Connection.parameters(key: key)
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        self.listener = listener
        status(.starting)
        listener.stateUpdateHandler = { [weak self, weak listener] state in
            Task { @MainActor in
                guard let self, let listener, self.listener === listener else { return }
                switch state {
                case .ready:
                    guard !self.running, let port = listener.port else { return }
                    do {
                        self.ingress = try TunnelListener(tunnel: self.tunnel, tlsPort: port.rawValue)
                        self.running = true
                        self.status(.ready)
                    } catch { self.stop(reason: .connection) }
                case .failed, .waiting:
                    self.stop(reason: .connection)
                default: break
                }
            }
        }
        listener.newConnectionHandler = { [weak self, weak listener] raw in
            Task { @MainActor in
                guard let self, let listener, self.listener === listener else { raw.cancel(); return }
                await self.accept(raw)
            }
        }
        listener.start(queue: .main)
        watch = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                guard let self, !Task.isCancelled else { return }
                let current = try? await Tunnel.detect()
                guard !Task.isCancelled else { return }
                if current?.address != self.tunnel.address || current?.interface.index != self.tunnel.interface.index {
                    self.stop(reason: .noTunnel)
                    return
                }
            }
        }
    }

    private func accept(_ raw: NWConnection) async {
        guard running, ingress?.owns(raw) == true, pending.count < 4 else { raw.cancel(); return }
        let link = Connection(accepted: raw)
        let id = UUID()
        pending[id] = link
        defer {
            link.close()
            pending[id] = nil
            if active === link {
                active = nil
                session = nil
                if running { status(.ready) }
            }
        }
        do {
            try await link.open()
            guard running, pending.removeValue(forKey: id) != nil else { return }
            guard active == nil else {
                try await link.send(Packet(response: .busy))
                return
            }
            active = link
            status(.connected)
            let task = Task { [serve] in
                try Task.checkCancellation()
                try await serve(link)
            }
            session = task
            try await task.value
        } catch {
            // Authentication and transport failures affect only this peer.
        }
    }

    public func disconnect() {
        session?.cancel()
        active?.close()
    }
    public func stop(reason: LinkError? = nil) {
        running = false
        watch?.cancel()
        watch = nil
        ingress?.stop()
        ingress = nil
        listener?.cancel()
        listener = nil
        for link in pending.values { link.close() }
        pending.removeAll()
        disconnect()
        status(reason.map(Status.failed) ?? .stopped)
    }
}
