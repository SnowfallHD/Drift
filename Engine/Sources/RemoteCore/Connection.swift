import Foundation
import Network
import Security

public struct PairingKey: Sendable, Equatable {
    public let bytes: Data

    public init() throws {
        var bytes = Data(count: 32)
        let result = bytes.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 32, $0.baseAddress!) }
        guard result == errSecSuccess else { throw LinkError.keychain }
        self.bytes = bytes
    }

    public init(_ bytes: Data) throws {
        guard bytes.count == 32 else { throw LinkError.notPaired }
        self.bytes = bytes
    }

    public init(encoded: String) throws {
        let clean = encoded.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.utf8.count == 44, let bytes = Data(base64Encoded: clean) else { throw LinkError.notPaired }
        try self.init(bytes)
    }

    public var encoded: String { bytes.base64EncodedString() }
}

// Network.framework serializes sends in call order. Exactly one task reads a
// connection. Each framed receive is bounded before allocating the body.
public final class Connection: Sendable {
    public static let port: NWEndpoint.Port = 58443
    private let socket: NWConnection
    private let tunnel: Tunnel?
    private let paired: Bool
    private static let queue = DispatchQueue(label: "Remote.transport", qos: .userInitiated)
    // RFC 7905, ECDHE_PSK_WITH_CHACHA20_POLY1305_SHA256. Require PSK on both peers.
    private static let suite: UInt16 = 0xCCAC

    package static func parameters(key: PairingKey?) throws -> NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 12
        tcp.keepaliveInterval = 4
        tcp.keepaliveCount = 3
        guard let key else { return NWParameters(tls: nil, tcp: tcp) }
        let tls = NWProtocolTLS.Options()
        let options = tls.securityProtocolOptions
        guard let cipher = tls_ciphersuite_t(rawValue: suite) else { throw LinkError.incompatible }
        sec_protocol_options_set_min_tls_protocol_version(options, .TLSv12)
        sec_protocol_options_set_max_tls_protocol_version(options, .TLSv12)
        sec_protocol_options_append_tls_ciphersuite(options, cipher)
        let secret = key.bytes.withUnsafeBytes { DispatchData(bytes: $0) }
        let id = Data("remote-v1".utf8).withUnsafeBytes { DispatchData(bytes: $0) }
        sec_protocol_options_add_pre_shared_key(options, secret as __DispatchData, id as __DispatchData)
        return NWParameters(tls: tls, tcp: tcp)
    }

    public convenience init(mac: TailAddress, tunnel: Tunnel, key: PairingKey?) throws {
        let p = try Self.parameters(key: key)
        tunnel.require(p)
        let socket = NWConnection(host: .init(mac.value), port: key == nil ? 5900 : Self.port, using: p)
        self.init(socket: socket, tunnel: tunnel, paired: key != nil)
    }

    // Only the Mac listener can supply a verified connection. It checks the
    // remote tunnel socket before passing bytes to the system TLS listener.
    package convenience init(accepted: NWConnection) {
        self.init(socket: accepted, tunnel: nil, paired: true)
    }

    init(socket: NWConnection, tunnel: Tunnel?, paired: Bool) {
        self.socket = socket
        self.tunnel = tunnel
        self.paired = paired
    }

    public func open() async throws {
        let socket = socket
        let (events, sender) = AsyncStream.makeStream(of: NWConnection.State.self)
        socket.stateUpdateHandler = { state in
            sender.yield(state)
            switch state {
            case .ready, .failed, .cancelled: sender.finish()
            default: break
            }
        }
        socket.start(queue: Self.queue)
        let timeout = Task {
            try await Task.sleep(for: .seconds(12))
            sender.finish()
        }
        defer { timeout.cancel() }
        do {
            for await state in events {
                try Task.checkCancellation()
                switch state {
                case .ready:
                    if let tunnel {
                        guard tunnel.allows(socket.currentPath) else { throw LinkError.wrongPath }
                        socket.pathUpdateHandler = { [weak socket] path in
                            if !tunnel.allows(path) { socket?.cancel() }
                        }
                    }
                    if paired {
                        guard let info = socket.metadata(definition: NWProtocolTLS.definition) as? NWProtocolTLS.Metadata,
                              sec_protocol_metadata_get_negotiated_tls_ciphersuite(info.securityProtocolMetadata).rawValue == Self.suite
                        else { throw LinkError.notPaired }
                    }
                    return
                case .failed(let error), .waiting(let error):
                    if case .tls = error { throw LinkError.notPaired }
                    if case .failed = state { throw LinkError.connection }
                case .cancelled: throw LinkError.closed
                default: break
                }
            }
            try Task.checkCancellation()
            throw LinkError.timeout
        } catch {
            close()
            throw error
        }
    }

    public func close() { socket.cancel() }
    deinit { socket.cancel() }

    public func send(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            socket.send(content: data, completion: .contentProcessed { error in
                if error != nil { continuation.resume(throwing: LinkError.closed) }
                else { continuation.resume() }
            })
        }
    }

    public func receive(_ count: Int) async throws -> Data {
        guard (0...16_777_216).contains(count) else { throw LinkError.oversized }
        if count == 0 { return Data() }
        var data = Data()
        while data.count < count {
            try Task.checkCancellation()
            let size = min(count - data.count, 256 * 1024)
            let next: Data = try await withCheckedThrowingContinuation { continuation in
                socket.receive(minimumIncompleteLength: size, maximumLength: size) { bytes, _, _, _ in
                    guard let bytes, !bytes.isEmpty else {
                        continuation.resume(throwing: LinkError.closed)
                        return
                    }
                    continuation.resume(returning: bytes)
                }
            }
            if next.count == count { return next }
            data.append(next)
        }
        return data
    }
}
