import Foundation
import Network
import Testing
import RemoteCore
import HostKit

/// Opt-in integration test. Never captures a display or injects input.
/// Some packet tunnel variants do not route a node back to its own IP.
@Test(.enabled(if: ProcessInfo.processInfo.environment["REMOTE_CHECK_TUNNEL"] == "1"))
@MainActor func localTailnetRoute() async throws {
    let tunnel = try await Tunnel.detect()
    let key = try PairingKey()
    let (states, continuation) = AsyncStream.makeStream(of: Sharing.Status.self)
    let service = Sharing(tunnel: tunnel, key: key, status: { continuation.yield($0) }) { link in
        let data = try await link.readPacket(accepting: [.request])
        let request = try JSONDecoder().decode(Request.self, from: data.payload)
        guard case let .ping(stamp) = request else { throw LinkError.invalidMessage }
        try await link.send(Packet(response: .pong(stamp)))
        _ = try await link.readPacket(accepting: [.request])
    }
    try service.start()
    let deadline = Task { try await Task.sleep(for: .seconds(20)); continuation.finish(); service.stop() }
    defer { deadline.cancel(); service.stop() }
    for await state in states {
        if case .failed(let error) = state { throw error }
        guard state == .ready else { continue }
        let unpaired = try Connection(mac: tunnel.address, tunnel: tunnel, key: PairingKey())
        defer { unpaired.close() }
        do {
            try await unpaired.open()
            Issue.record("Unpaired phone connected")
        } catch let error as LinkError {
            #expect(error == .notPaired || error == .closed)
        }
        let link = try Connection(mac: tunnel.address, tunnel: tunnel, key: key)
        defer { link.close() }
        try await link.open()
        try await link.send(Packet(request: .ping(123)))
        let reply = try await link.readPacket(accepting: [.response])
        #expect(try JSONDecoder().decode(Response.self, from: reply.payload) == .pong(123))
        let second = try Connection(mac: tunnel.address, tunnel: tunnel, key: key)
        defer { second.close() }
        try await second.open()
        let busy = try await second.readPacket(accepting: [.response])
        #expect(try JSONDecoder().decode(Response.self, from: busy.payload) == .busy)
        service.stop()
        await #expect(throws: LinkError.closed) { try await link.receive(1) }
        return
    }
    throw LinkError.timeout
}
