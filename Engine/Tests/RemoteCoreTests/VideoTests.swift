import Foundation
import Testing
import VideoToolbox
@testable import RemoteCore
@testable import HostKit

func testPattern(size: VideoSize, divider: Int? = nil) throws -> CaptureFrame {
    var image: CVPixelBuffer?
    let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary
    guard CVPixelBufferCreate(nil, size.width, size.height, kCVPixelFormatType_32BGRA, attributes, &image) == kCVReturnSuccess,
          let image else { throw LinkError.video }
    CVPixelBufferLockBaseAddress(image, [])
    defer { CVPixelBufferUnlockBaseAddress(image, []) }
    let stride = CVPixelBufferGetBytesPerRow(image)
    let base = CVPixelBufferGetBaseAddress(image)!
    for y in 0..<size.height {
        let row = (base + y * stride).assumingMemoryBound(to: UInt32.self)
        for x in 0..<size.width { row[x] = x < (divider ?? size.width / 2) ? 0xff00ff00 : 0xffff0000 }
    }
    return CaptureFrame(image: image, timestamp: .zero)
}

@Test func videoOverPairedLink() async throws {
    let key = try PairingKey()
    let (viewer, host) = try await socketPair(clientKey: key, serverKey: key)
    defer { viewer.close(); host.close() }
    let size = VideoSize(width: 1280, height: 720, fps: 120)
    let encoder = try VideoEncoder(size)
    let packets = try await encoder.encode(testPattern(size: size))
    try #require(packets.map(\.kind) == [.format, .video])
    for packet in packets { try await host.send(packet) }
    let formatPacket = try await viewer.readPacket(accepting: [.format])
    let video = try await viewer.readPacket(accepting: [.video])
    let format = try AVC.parseFormat(formatPacket.payload, expected: size)
    let decoder = VideoDecoder()
    await #expect(throws: LinkError.video) { try await decoder.decode(video.payload) }
    try await decoder.configure(formatPacket.payload, expected: size)
    let frame = try await decoder.decode(video.payload)
    #expect(frame.width == size.width && frame.height == size.height)
    // Use the same CGImage as the phone renderer. Sample both color bars.
    let ctx = try #require(CGContext(data: nil, width: 8, height: 1, bitsPerComponent: 8, bytesPerRow: 32,
                                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    ctx.draw(frame, in: CGRect(x: 0, y: 0, width: 8, height: 1))
    let p = try #require(ctx.data).assumingMemoryBound(to: UInt8.self)
    #expect(p[4] < 40 && p[5] > 200 && p[24] > 200 && p[25] < 40)
    #expect(throws: LinkError.video) { try AVC.sample(Data([0,1,0,0,9]), format: format, time: .zero) }
    #expect(throws: LinkError.video) { try AVC.parseFormat(formatPacket.payload, expected: .init(width: 1280, height: 800, fps: 60)) }
}

/// Exercise a sustained stream and inter-frame decoding, without capturing a
/// desktop. This measures local codec + paired socket throughput, not screen
/// refresh, over-the-air performance or glass-to-glass latency.
@Test(.enabled(if: ProcessInfo.processInfo.environment["DRIFT_VIDEO_BURST"] == "1"))
func videoBurst() async throws {
    let size = VideoSize(width: 1920, height: 1080, fps: 120)
    let count = 240
    let patterns = try (0..<8).map { try testPattern(size: size, divider: 360 + 140 * $0) }
    let key = try PairingKey()
    let (viewer, host) = try await socketPair(clientKey: key, serverKey: key)
    let deadline = Task { try await Task.sleep(for: .seconds(30)); host.close(); viewer.close() }
    defer { deadline.cancel(); viewer.close(); host.close() }
    let decoder = VideoDecoder()
    let start = ContinuousClock.now
    let sender = Task {
        do {
            let encoder = try VideoEncoder(size)
            for number in 0..<count {
                let frame = CaptureFrame(image: patterns[number % patterns.count].image,
                                         timestamp: CMTime(value: Int64(number), timescale: 120))
                let packets = try await encoder.encode(frame)
                for packet in packets { try await host.send(packet) }
            }
            try await host.send(Packet(response: .pong(UInt64(count))))
        } catch { host.close(); throw error }
    }
    defer { sender.cancel() }
    var decoded = 0
    receive: while true {
        let packet = try await viewer.readPacket(accepting: [.response, .video, .format])
        switch packet.kind {
        case .response: break receive
        case .format:
            try await decoder.configure(packet.payload, expected: size)
        case .video:
            let frame = try await decoder.decode(packet.payload)
            guard frame.width == size.width && frame.height == size.height else { throw LinkError.video }
            decoded += 1
        case .request: throw LinkError.invalidMessage
        }
    }
    try await sender.value
    let elapsed = start.duration(to: .now)
    #expect(decoded == count)
    print("Decoded \(decoded) changing 1080p frames over local paired sockets in \(elapsed)")
}
