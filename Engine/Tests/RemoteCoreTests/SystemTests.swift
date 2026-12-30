import Foundation
import Testing
@testable import HostKit
@testable import RemoteCore

@Test func legacySystemCapabilityAndResponses() throws {
    let old = Data(#"{"width":900,"height":600,"quality":"balanced","refresh":60}"#.utf8)
    var stream = try JSONDecoder().decode(StreamRequest.self, from: old)
    #expect(stream.wantsSystemActivity == nil)
    stream.wantsSystemActivity = true
    let request = Request.start(version: Packet.version, stream: stream)
    let packet = try Packet(request: request)
    #expect(try JSONDecoder().decode(Request.self, from: packet.payload) == request)
    let sample = SystemSample(cpuPercent: 63.5, memoryUsed: 20, memoryTotal: 40, thermal: .fair,
                              batteryCelsius: 34.3, watts: 12.6, batteryPercent: 93, externalPower: false)
    let response = try Packet(response: .system(sample))
    #expect(sample.valid)
    #expect(try JSONDecoder().decode(Response.self, from: response.payload) == .system(sample))
    #expect(!SystemSample(cpuPercent: .nan, memoryUsed: nil, memoryTotal: 10, thermal: .unknown,
                          batteryCelsius: nil, watts: nil, batteryPercent: nil, externalPower: nil).valid)
    #expect(!SystemSample(cpuPercent: nil, memoryUsed: 12, memoryTotal: 10, thermal: .unknown,
                          batteryCelsius: nil, watts: nil, batteryPercent: nil, externalPower: nil).valid)
}

@Test func wrappingCPUTicks() {
    let first = CPUTicks(user: .max, system: 1, idle: 5, nice: 0)
    #expect(first.load(since: first) == nil)
    let second = CPUTicks(user: 0, system: 2, idle: 11, nice: 0)
    #expect(second.load(since: first) == 25)
}

@Test func localSystemSamplerIsBounded() async throws {
    var stream = StreamRequest(width: 900, height: 600, refresh: 60, quality: .balanced)
    stream.wantsSystemActivity = true
    let sampler = try #require(SystemSampler(enabled: true, stream: stream))
    try await Task.sleep(for: .milliseconds(160))
    let sample = try #require(await sampler.sample())
    #expect(sample.valid)
    #expect(sample.memoryTotal == ProcessInfo.processInfo.physicalMemory)
    #expect(sample.memoryUsed != nil)
    #expect(sample.cpuPercent != nil)
    #expect(await sampler.sample() == nil)
    print("Sensor availability · battery temperature \(sample.batteryCelsius != nil), watts \(sample.watts != nil), charge \(sample.batteryPercent != nil)")
}

@Test func pairedSystemReadingRequiresBothPeers() async throws {
    let key = try PairingKey()
    let (viewer, host) = try await socketPair(clientKey: key, serverKey: key)
    defer { viewer.close(); host.close() }

    var stream = StreamRequest(width: 900, height: 600, refresh: 60, quality: .balanced)
    #expect(SystemSampler(enabled: true, stream: stream) == nil)
    stream.wantsSystemActivity = false
    #expect(SystemSampler(enabled: true, stream: stream) == nil)
    stream.wantsSystemActivity = true
    try await viewer.send(Packet(request: .start(version: Packet.version, stream: stream)))
    let request = try await host.readPacket(accepting: [.request])
    guard case .start(_, let received) = try JSONDecoder().decode(Request.self, from: request.payload) else {
        Issue.record("Missing stream start")
        return
    }
    #expect(SystemSampler(enabled: false, stream: received) == nil)
    let sampler = try #require(SystemSampler(enabled: true, stream: received))
    let local = try #require(await sampler.sample())
    try await host.send(Packet(response: .system(local)))
    let response = try await viewer.readPacket(accepting: [.response])
    #expect(try JSONDecoder().decode(Response.self, from: response.payload) == .system(local))
}
