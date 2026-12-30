import Foundation
import Network
import Darwin

public enum LinkError: Error, LocalizedError, Equatable {
    case badAddress, noTunnel, wrongPath, connection, timeout, notPaired, closed, invalidMessage
    case incompatible, vncDisabled, vncPassword, vncRejected, oversized, unavailable, video, keychain
    public var errorDescription: String? {
        switch self {
        case .badAddress: "Use the Mac’s Tailscale IPv4 address or full MagicDNS name ending in .ts.net."
        case .noTunnel: "Connect Tailscale on this device, then try again."
        case .wrongPath: "The connection did not use the selected tailnet interface. It was closed."
        case .connection: "Couldn’t reach the Mac. Check Tailscale, the sharing switch on your Mac, and your tailnet access rules."
        case .timeout: "The Mac stopped responding. Make sure it’s awake and connected to Tailscale."
        case .notPaired: "Couldn’t verify the Mac. Check the pairing key or scan the Mac’s code again."
        case .closed: "The Mac closed this session."
        case .invalidMessage: "The Mac sent an invalid response. The connection was closed."
        case .incompatible: "These versions can’t connect. Update both apps."
        case .vncDisabled: "This Mac doesn’t offer VNC password access. Check Screen Sharing or use the Mac companion."
        case .vncPassword: "Enter a VNC password with 1–8 printable ASCII characters."
        case .vncRejected: "The Mac rejected that VNC password. Check the password in Screen Sharing."
        case .oversized: "That desktop is too large. Try a smaller resolution on the Mac."
        case .unavailable: "The display is unavailable. Check Screen Recording access on the Mac."
        case .video: "The video stream couldn’t start. Try a lower quality setting."
        case .keychain: "Couldn’t access the device Keychain. Unlock this device and try again."
        }
    }
}

public struct TailAddress: Equatable, Sendable, Hashable {
    public let value: String
    public init(_ string: String) throws {
        guard let address = IPv4Address(string), address.debugDescription == string else {
            throw LinkError.badAddress
        }
        let octets = Array(address.rawValue)
        guard octets[0] == 100, (64...127).contains(octets[1]),
              !(octets[1] == 100 && [0, 100].contains(octets[2])) else {
            throw LinkError.badAddress
        }
        value = string
    }

    public static func isMagicDNS(_ string: String) -> Bool {
        let parts = string.split(separator: ".", omittingEmptySubsequences: false)
        return string.utf8.count <= 253 && string.hasSuffix(".ts.net") && parts.count >= 4 &&
            parts.allSatisfy { part in
                (1...63).contains(part.utf8.count) && part.first != "-" && part.last != "-" &&
                part.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }
            }
    }

    public static func resolve(_ input: String) async throws -> Self {
        let host = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let address = try? TailAddress(host) { return address }
        guard isMagicDNS(host) else { throw LinkError.badAddress }
        // Resolve once and use only this numeric endpoint, including on reconnect.
        return try await Task.detached {
            var hints = addrinfo()
            hints.ai_family = AF_INET
            hints.ai_socktype = SOCK_STREAM
            var list: UnsafeMutablePointer<addrinfo>?
            guard getaddrinfo(host + ".", nil, &hints, &list) == 0, let list else { throw LinkError.connection }
            defer { freeaddrinfo(list) }
            var node: UnsafeMutablePointer<addrinfo>? = list
            var candidates = Set<TailAddress>()
            while let current = node {
                let result = current.pointee
                guard let address = result.ai_addr, let number = numericAddress(address) else { throw LinkError.badAddress }
                candidates.insert(try TailAddress(number))
                node = result.ai_next
            }
            guard candidates.count == 1, let address = candidates.first else { throw LinkError.badAddress }
            return address
        }.value
    }
}

private func numericAddress(_ addr: UnsafePointer<sockaddr>) -> String? {
    var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
    guard getnameinfo(addr, socklen_t(addr.pointee.sa_len), &buffer, socklen_t(buffer.count), nil, 0, NI_NUMERICHOST) == 0 else { return nil }
    return String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
}

public struct Tunnel: Sendable {
    public let address: TailAddress
    public let interface: NWInterface

    public static func detect() async throws -> Tunnel {
        let monitor = NWPathMonitor()
        let stream = AsyncStream<NWPath> { continuation in
            monitor.pathUpdateHandler = { path in continuation.yield(path) }
            monitor.start(queue: DispatchQueue(label: "Tunnel.discovery"))
        }
        defer { monitor.cancel() }
        for await path in stream {
            try Task.checkCancellation()
            let interfaces = tunnelAddresses()
            let candidates = path.availableInterfaces.compactMap { interface -> Tunnel? in
                guard let ip = interfaces[interface.name] else { return nil }
                return Tunnel(address: ip, interface: interface)
            }
            guard candidates.count == 1, let tunnel = candidates.first else { throw LinkError.noTunnel }
            return tunnel
        }
        throw LinkError.noTunnel
    }

    // A CGNAT address alone is not evidence of a tailnet. Require both Tailscale
    // address families on one up, point-to-point packet tunnel. Pin the socket to it.
    static func tunnelAddresses() -> [String: TailAddress] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let list else { return [:] }
        defer { freeifaddrs(list) }
        var v4: [String: TailAddress] = [:]
        var v6 = Set<String>()
        var node: UnsafeMutablePointer<ifaddrs>? = list
        while let current = node {
            let i = current.pointee
            node = i.ifa_next
            let name = String(cString: i.ifa_name)
            guard name.hasPrefix("utun"), i.ifa_flags & UInt32(IFF_UP) != 0,
                  i.ifa_flags & UInt32(IFF_POINTOPOINT) != 0, let addr = i.ifa_addr,
                  let number = numericAddress(addr) else { continue }
            if let address = try? TailAddress(number) { v4[name] = address }
            if number.hasPrefix("fd7a:115c:a1e0:") { v6.insert(name) }
        }
        return v4.filter { v6.contains($0.key) }
    }

    public func require(_ parameters: NWParameters, port: NWEndpoint.Port = .any) {
        parameters.requiredInterface = interface
        parameters.requiredLocalEndpoint = .hostPort(host: .init(address.value), port: port)
    }

    public func allows(_ path: NWPath?) -> Bool {
        guard let path, path.status == .satisfied,
              case let .hostPort(.ipv4(local), _) = path.localEndpoint,
              case let .hostPort(.ipv4(remote), _) = path.remoteEndpoint,
              local.rawValue == IPv4Address(address.value)?.rawValue,
              (try? TailAddress(IPv4Address(remote.rawValue)?.debugDescription ?? "")) != nil,
              Self.tunnelAddresses()[interface.name] == address else { return false }
        return path.availableInterfaces.contains { $0.index == interface.index }
    }
}
