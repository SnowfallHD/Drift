import Foundation
import Network
import Testing
@testable import RemoteCore

@Test func limitsDestinations() throws {
    for address in ["100.64.0.1", "100.127.255.254", "100.90.1.12"] {
        #expect(try TailAddress(address).value == address)
    }
    for address in ["100.63.255.255", "100.128.0.0", "127.0.0.1", "100.100.100.100", "100.100.0.1",
                    "10.0.0.1", "100.80.1", "100.080.1.1", "100.73.1.9%en0", "192.168.1.1", "100.65.2.1:5900", "example.com"] {
        #expect(throws: LinkError.badAddress) { try TailAddress(address) }
    }
    #expect(TailAddress.isMagicDNS("my-mac.sample.ts.net"))
    for bad in ["a.ts.net", "a.b.ts.net.evil.com", "-bad.a.ts.net", "a..ts.net", "a/b.c.ts.net"] {
        #expect(!TailAddress.isMagicDNS(bad))
    }
}

@Test func pairingKeyValidation() throws {
    let random = try PairingKey()
    #expect(try random == PairingKey(encoded: random.encoded))
    #expect(try random != PairingKey())
    #expect(throws: LinkError.notPaired) { try PairingKey(encoded: "123456") }
}

func socketPair(clientKey: PairingKey?, serverKey: PairingKey?) async throws -> (Connection, Connection) {
    let params = try Connection.parameters(key: serverKey)
    params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
    let listener = try NWListener(using: params)
    defer { listener.cancel() }
    let (states, changes) = AsyncStream.makeStream(of: NWListener.State.self)
    let (incoming, accepted) = AsyncStream.makeStream(of: NWConnection.self)
    listener.stateUpdateHandler = { changes.yield($0) }
    listener.newConnectionHandler = { accepted.yield($0) }
    listener.start(queue: .global())
    for await state in states {
        if case .failed(let error) = state { throw error }
        if case .ready = state { break }
    }
    let port = try #require(listener.port)
    let client = Connection(socket: NWConnection(host: "127.0.0.1", port: port, using: try Connection.parameters(key: clientKey)),
                            tunnel: nil, paired: clientKey != nil)
    async let connected: Void = client.open()
    let timer = Task { try await Task.sleep(for: .seconds(12)); accepted.finish() }
    defer { timer.cancel() }
    for await connection in incoming {
        let host = Connection(socket: connection, tunnel: nil, paired: serverKey != nil)
        try await host.open()
        try await connected
        return (client, host)
    }
    throw LinkError.timeout
}

@Test func secureSocket() async throws {
    let key = try PairingKey()
    let (client, host) = try await socketPair(clientKey: key, serverKey: key)
    defer { client.close(); host.close() }
    let payload = Data(repeating: 42, count: 510_000)
    async let send: Void = host.send(payload)
    #expect(try await client.receive(payload.count) == payload)
    try await send
}

@Test func differentKeysRejected() async throws {
    do {
        _ = try await socketPair(clientKey: PairingKey(), serverKey: PairingKey())
        Issue.record("Wrong pairing key accepted")
    } catch let error as LinkError {
        #expect(error == .notPaired || error == .closed)
    }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["REMOTE_CHECK_TUNNEL"] == "1"))
func liveTunnelBinding() async throws {
    let tunnel = try await Tunnel.detect()
    let params = try Connection.parameters(key: PairingKey())
    tunnel.require(params)
    let listener = try NWListener(using: params)
    defer { listener.cancel() }
    let (states, changes) = AsyncStream.makeStream(of: NWListener.State.self)
    listener.stateUpdateHandler = { changes.yield($0) }
    listener.newConnectionHandler = { $0.cancel() }
    listener.start(queue: .global())
    let timer = Task { try await Task.sleep(for: .seconds(6)); changes.finish() }
    defer { timer.cancel() }
    for await state in states {
        if case .failed(let error) = state { throw error }
        if case .ready = state { #expect(listener.port != nil); return }
    }
    throw LinkError.timeout
}

@Test func pairingCodeBindsOnlyTailAddresses() throws {
    let key = try PairingKey()
    let code = try PairingCode(address: TailAddress("100.73.1.9"), key: key)
    #expect(try PairingCode(text: code.text) == code)
    #expect(throws: LinkError.notPaired) { try PairingCode(text: code.text + "|extra") }
    #expect(throws: LinkError.badAddress) { try PairingCode(text: "DRIFT1|10.1.0.1|" + key.encoded) }
}
