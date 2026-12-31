import Testing
import Foundation
@testable import RemoteCore

@Test func validatesMessagesBeforeAllocation() throws {
    for bad: [UInt8] in [[0,0,0,0,1], [1,0,0,0,0], [1,255,255,255,255], [1,0,1,0,0], [3,0,0,0,2], [1]] {
        #expect(throws: LinkError.self) { try Packet.parseHeader(Data(bad), accepting: [.request]) }
    }
    let packet = try Packet(request: .input(.key(.character("k"), .command)))
    let (kind, size) = try Packet.parseHeader(packet.bytes.prefix(5), accepting: [.request])
    #expect(kind == .request && size == packet.payload.count)
    #expect(try JSONDecoder().decode(Request.self, from: packet.payload) == .input(.key(.character("k"), .command)))
    #expect(!Input.text(String(repeating: "a", count: 4097)).valid)
    #expect(!Input.pointer(x: .nan, y: 0, buttons: 0).valid)
    #expect(!Input.scroll(dx: .min, dy: 1).valid)
}

@Test func respectsPanelAndQualityLimits() {
    var request = StreamRequest(width: 2853, height: 2007, refresh: 120, quality: .fluid)
    #expect(request.configuration(sourceWidth: 3840, sourceHeight: 2160) == VideoSize(width: 2560, height: 1440, fps: 120))
    request.refresh = 60
    request.width = 1200
    #expect(request.configuration(sourceWidth: 3840, sourceHeight: 2160) == VideoSize(width: 1200, height: 674, fps: 60))
    request.quality = .economy
    #expect(request.configuration(sourceWidth: 1440, sourceHeight: 900).fps == 30)
}

@Test func pointerClickCountsRemainCompatible() throws {
    enum LegacyInput: Codable, Equatable {
        case pointer(x: Double, y: Double, buttons: UInt8)
    }
    let old = LegacyInput.pointer(x: 0.5, y: 0.5, buttons: 1)
    let encoder = JSONEncoder()
    let decoder = JSONDecoder()
    #expect(try decoder.decode(Input.self, from: encoder.encode(old)) == .pointer(x: 0.5, y: 0.5, buttons: 1))
    for count: UInt8 in [1, 2, 3] {
        let down = Input.pointer(x: 0.5, y: 0.5, buttons: 1, clickCount: count)
        #expect(down.valid)
        #expect(try decoder.decode(LegacyInput.self, from: encoder.encode(down)) == old)
        let packet = try Packet(request: .input(down))
        #expect(try decoder.decode(Request.self, from: packet.payload) == .input(down))
    }
    #expect(!Input.pointer(x: 0, y: 0, buttons: 0, clickCount: 1).valid)
    #expect(!Input.pointer(x: 0, y: 0, buttons: 1, clickCount: 0).valid)
    #expect(!Input.pointer(x: 0, y: 0, buttons: 1, clickCount: 4).valid)
}
