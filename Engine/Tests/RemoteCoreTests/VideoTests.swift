import Foundation
import Testing
import VideoToolbox
@testable import RemoteCore
@testable import HostKit

func testPattern(size: VideoSize, time: Int64 = 0) throws -> CaptureFrame {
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
        for x in 0..<size.width { row[x] = x < size.width / 2 ? 0xff00ff00 : 0xffff0000 }
    }
    return CaptureFrame(image: image, timestamp: CMTime(value: time, timescale: 120))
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
    let sample = try AVC.sample(video.payload, format: format, time: .zero)
    #expect(sample.sampleAttachments.first?[.displayImmediately] as? Bool == true)
    var session: VTDecompressionSession?
    let attrs = [kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA] as CFDictionary
    try #require(VTDecompressionSessionCreate(allocator: nil, formatDescription: format, decoderSpecification: nil,
                                             imageBufferAttributes: attrs, outputCallback: nil, decompressionSessionOut: &session) == noErr)
    let decoder = try #require(session)
    defer { VTDecompressionSessionInvalidate(decoder) }
    let matches: Bool = await withCheckedContinuation { done in
        let status = VTDecompressionSessionDecodeFrame(decoder, sampleBuffer: sample, flags: [], infoFlagsOut: nil) { status, _, image, _, _ in
            guard status == noErr, let image,
                  CVPixelBufferGetWidth(image) == 1280, CVPixelBufferGetHeight(image) == 720 else { done.resume(returning: false); return }
            CVPixelBufferLockBaseAddress(image, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
            let p = CVPixelBufferGetBaseAddress(image)!.assumingMemoryBound(to: UInt8.self)
            done.resume(returning: p[101] > 200 && p[102] < 40 && p[4001] < 40 && p[4002] > 200)
        }
        if status != noErr { done.resume(returning: false) }
    }
    #expect(matches)
    #expect(throws: LinkError.video) { try AVC.sample(Data([0,1,0,0,9]), format: format, time: .zero) }
    #expect(throws: LinkError.video) { try AVC.parseFormat(formatPacket.payload, expected: .init(width: 1280, height: 800, fps: 60)) }
}
