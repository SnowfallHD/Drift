import Darwin
import Foundation
import Network
import RemoteCore

/// On macOS a Network.framework listener on a packet tunnel may try to
/// connect back to a new peer, colliding with its own bound port (EADDRINUSE).
/// Accept TCP on the exact tunnel with BSD sockets. Hand only the original
/// encrypted byte stream to Network.framework on a private loopback endpoint.
/// There is no plaintext hop. Each local source port stays reserved throughout
/// the handoff and only those connections can reach the TLS handshake.
@MainActor
final class TunnelListener {
    private let source: DispatchSourceRead
    private let tunnel: Tunnel
    private let tlsPort: UInt16
    private var streams: [UInt16: PipePair] = [:]

    init(tunnel: Tunnel, tlsPort: UInt16) throws {
        self.tunnel = tunnel
        self.tlsPort = tlsPort
        let server = socket(AF_INET, SOCK_STREAM, 0)
        guard server >= 0 else { throw LinkError.connection }
        do {
            try setOption(server, IPPROTO_IP, IP_BOUND_IF, Int32(tunnel.interface.index))
            try setOption(server, SOL_SOCKET, SO_REUSEADDR, 1)
            try bindIPv4(server, address: tunnel.address.value, port: Connection.port.rawValue)
            guard fcntl(server, F_SETFL, O_NONBLOCK) != -1, listen(server, 8) == 0 else { throw LinkError.connection }
        } catch {
            Darwin.close(server)
            throw error
        }
        source = DispatchSource.makeReadSource(fileDescriptor: server, queue: .main)
        source.setCancelHandler { Darwin.close(server) }
        source.setEventHandler { [weak self] in self?.acceptPending(on: server) }
        source.resume()
    }

    private func acceptPending(on server: Int32) {
        for _ in 0..<8 {
            var peer = sockaddr_in()
            var length = socklen_t(MemoryLayout<sockaddr_in>.size)
            let client = withSockaddr(&peer) { Darwin.accept(server, $0, &length) }
            guard client >= 0 else { return }
            guard streams.count < 4, peer.sin_family == AF_INET,
                  let ip = IPv4Address(withUnsafeBytes(of: peer.sin_addr) { Data($0) }),
                  (try? TailAddress(ip.rawValue.map { String($0) }.joined(separator: "."))) != nil,
                  if_nametoindex(tunnel.interface.name) == tunnel.interface.index else {
                Darwin.close(client)
                continue
            }
            do {
                let pair = try PipePair(remote: client)
                let port = pair.sourcePort
                streams[port] = pair
                pair.start(tlsPort: tlsPort) { [weak self, weak pair] in
                    if let self, self.streams[port] === pair { self.streams[port] = nil }
                }
            } catch { Darwin.close(client) }
        }
    }

    func owns(_ raw: NWConnection) -> Bool {
        guard case let .hostPort(.ipv4(local), port) = raw.endpoint, local.rawValue == IPv4Address.loopback.rawValue else { return false }
        return streams[port.rawValue] != nil
    }

    func stop() {
        source.cancel()
        for stream in streams.values { stream.stop() }
        streams.removeAll()
    }
}

/// Immutable descriptor ownership. shutdown interrupts both directions.
/// Descriptors close only after both workers and the listener release the pair.
private final class PipePair: Sendable {
    let sourcePort: UInt16
    private let remote, local: Int32

    init(remote: Int32) throws {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw LinkError.connection }
        do {
            for socket in [fd, remote] {
                try setOption(socket, SOL_SOCKET, SO_NOSIGPIPE, 1)
                try setOption(socket, IPPROTO_TCP, TCP_NODELAY, 1)
                var timeout = timeval(tv_sec: 25, tv_usec: 0)
                for option in [SO_RCVTIMEO, SO_SNDTIMEO] {
                    guard setsockopt(socket, SOL_SOCKET, option, &timeout, socklen_t(MemoryLayout<timeval>.size)) == 0 else {
                        throw LinkError.connection
                    }
                }
                guard fcntl(socket, F_SETFL, 0) != -1 else { throw LinkError.connection }
            }
            try bindIPv4(fd, address: "127.0.0.1", port: 0)
            var address = sockaddr_in()
            var size = socklen_t(MemoryLayout<sockaddr_in>.size)
            guard withSockaddr(&address, { getsockname(fd, $0, &size) }) == 0 else { throw LinkError.connection }
            sourcePort = UInt16(bigEndian: address.sin_port)
            local = fd
            self.remote = remote
        } catch {
            Darwin.close(fd)
            throw error
        }
    }

    deinit { Darwin.close(remote); Darwin.close(local) }
    func stop() {
        shutdown(remote, SHUT_RDWR)
        shutdown(local, SHUT_RDWR)
    }

    func start(tlsPort: UInt16, finished: @MainActor @Sendable @escaping () -> Void) {
        let workers = DispatchQueue.global(qos: .userInitiated)
        workers.async { [self] in
            var address = ipv4("127.0.0.1", port: tlsPort)
            let size = socklen_t(MemoryLayout<sockaddr_in>.size)
            if withSockaddr(&address, { Darwin.connect(local, $0, size) }) == 0 {
                workers.async { [self] in
                    Self.copy(from: remote, to: local)
                    stop()
                }
                Self.copy(from: local, to: remote)
            }
            stop()
            Task { @MainActor in finished() }
        }
    }

    private static func copy(from input: Int32, to output: Int32) {
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: 65_536, alignment: 16)
        defer { buffer.deallocate() }
        while true {
            let count = recv(input, buffer, 65_536, 0)
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { return }
            var offset = 0
            while offset < count {
                let sent = Darwin.send(output, buffer + offset, count - offset, 0)
                if sent < 0 && errno == EINTR { continue }
                guard sent > 0 else { return }
                offset += sent
            }
        }
    }
}

private func withSockaddr<T>(_ address: inout sockaddr_in, _ work: (UnsafeMutablePointer<sockaddr>) -> T) -> T {
    withUnsafeMutablePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1, work) }
}

private func ipv4(_ string: String, port: UInt16) -> sockaddr_in {
    var address = sockaddr_in()
    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET)
    address.sin_port = port.bigEndian
    address.sin_addr.s_addr = inet_addr(string)
    return address
}

private func bindIPv4(_ socket: Int32, address: String, port: UInt16) throws {
    var endpoint = ipv4(address, port: port)
    let size = socklen_t(MemoryLayout<sockaddr_in>.size)
    guard withSockaddr(&endpoint, { Darwin.bind(socket, $0, size) }) == 0 else { throw LinkError.connection }
}

private func setOption(_ socket: Int32, _ level: Int32, _ name: Int32, _ value: Int32) throws {
    var option = value
    guard setsockopt(socket, level, name, &option, socklen_t(MemoryLayout<Int32>.size)) == 0 else { throw LinkError.connection }
}
