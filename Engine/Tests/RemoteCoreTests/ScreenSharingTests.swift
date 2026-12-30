import Testing
import Foundation
import CoreGraphics
@testable import RemoteCore

@Test func vncInteroperability() async throws {
    let (client, server) = try await socketPair(clientKey: nil, serverKey: nil)
    let vnc = try ScreenSharing(link: client)
    let timer = Task { try await Task.sleep(for: .seconds(4)); client.close(); server.close() }
    defer { timer.cancel(); server.close(); client.close() }
    let viewer = Task {
        do {
            try await vnc.run(password: "test123") { image in
                #expect(image.width == 2 && image.height == 2)
                try? await vnc.send(.pointer(x: 1, y: 0, buttons: 1))
            }
        } catch LinkError.closed { return }
    }
    try await server.send(Data("RFB 003.889\n".utf8))
    #expect(try await server.receive(12) == Data("RFB 003.008\n".utf8))
    try await server.send(Data([3,1,30,2]))
    #expect(try await server.receive(1) == Data([2]))
    let challenge = Data(0...15)
    try await server.send(challenge)
    #expect(try await server.receive(16) == VNCPassword.response(password: "test123", challenge: challenge))
    try await server.send(Data([0,0,0,0]))
    #expect(try await server.receive(1) == Data([1]))
    try await server.send(Data([0,2,0,2]) + Data(count: 20))
    let setup = try await server.receive(44)
    #expect(setup.first == 0 && setup[20] == 2)
    #expect(try await server.receive(10) == Data([3,0,0,0,0,0,0,2,0,2]))
    // Two compressed rectangles in one persistent stream, then a click.
    var pixels = Data([0,0,0,2])
    pixels.append(contentsOf: [0,0,0,0,0,2,0,1,0,0,0,16,0,0,0,12, 120,156,98,20,84,50,6,0,0,0,255,255])
    pixels.append(contentsOf: [0,0,0,1,0,2,0,1,0,0,0,16,0,0,0,10, 98,116,9,77,3,0,0,0,255,255])
    try await server.send(pixels)
    #expect(try await server.receive(6) == Data([5,1,0,1,0,0]))
    #expect(try await server.receive(10) == Data([3,1,0,0,0,0,0,2,0,2]))
    server.close()
    try await viewer.value
}

@Test func refusesAnonymousRFB() async throws {
    let (client, server) = try await socketPair(clientKey: nil, serverKey: nil)
    defer { server.close(); client.close() }
    let vnc = try ScreenSharing(link: client)
    try await server.send(Data("RFB 003.008\n".utf8) + Data([1,1]))
    await #expect(throws: LinkError.vncDisabled) {
        try await vnc.run(password: "test") { _ in Issue.record("Anonymous screen received") }
    }
    #expect(!VNCPassword.valid(""))
    #expect(!VNCPassword.valid("longer than eight"))
    #expect(!VNCPassword.valid("unicode☺︎"))
}

@Test func rectangleDecoder() throws {
    var frame = try Framebuffer(width: 4, height: 3)
    let rect = Rect(x: 1, y: 0, width: 2, height: 2)
    try frame.writeZRLE(rect, tiles: Data([2,1,2,3,4,5,6,0b01000000,0b10000000]))
    let first = Data([1,2,3,0,4,5,6,0])
    #expect(frame.bytes[4..<12] == first)
    try frame.move(Rect(x: 0, y: 1, width: 2, height: 2), fromX: 1, fromY: 0)
    #expect(frame.bytes[16..<24] == first)
    #expect(frame.bytes[32..<40] == Data([4,5,6,0,1,2,3,0]))
    try frame.writeZRLE(rect, tiles: Data([128,1,2,3,3]))
    #expect(frame.bytes[4..<12] == Data([1,2,3,0,1,2,3,0]))
    try frame.writeZRLE(rect, tiles: Data([130,1,2,3,4,5,6,128,1,129,1]))
    #expect(frame.bytes[20..<28] == Data([4,5,6,0,4,5,6,0]))
    try frame.writeZRLE(rect, tiles: Data([0,1,2,3,3,2,1,0,0,0,9,9,9]))
    #expect(frame.bytes[20..<28] == Data([0,0,0,0,9,9,9,0]))
    for bad: [UInt8] in [[1], [1,1,2,3,4], [128,0,0,0,4], [130,1,2,3,1,2,3,127], [17], [129]] {
        #expect(throws: LinkError.invalidMessage) { try frame.writeZRLE(rect, tiles: Data(bad)) }
    }
    #expect(throws: LinkError.invalidMessage) { try frame.move(rect, fromX: 4, fromY: 0) }
    #expect(throws: LinkError.oversized) { try Framebuffer(width: 8192, height: 8192) }
    #expect(throws: LinkError.oversized) {
        try Inflater().expand(Data([120,156,98,20,84,50,6,0,0,0,255,255]), limit: 3)
    }
}

@Test func shortcutReleasesModifiers() throws {
    var sender = VNCInput()
    let data = sender.encode(.key(.character("c"), .command), width: 1280, height: 800)
    #expect(data.count == 32)
    #expect(data[1] == 1 && data[25] == 0)
    #expect(try data.integer(at: 4, as: UInt32.self) == 0xffeb)
    #expect(try data.integer(at: 28, as: UInt32.self) == 0xffeb)
}
