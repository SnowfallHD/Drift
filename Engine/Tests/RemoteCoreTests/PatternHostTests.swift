import Foundation
import CoreGraphics
import CoreText
import Testing
import VideoToolbox
import RemoteCore
@testable import HostKit

/// Optional, bounded phone-in-the-loop check. No capture or remote event APIs.
/// The key is unique to this invocation. It is never printed to test logs.
@Test(.enabled(if: ProcessInfo.processInfo.environment["DRIFT_TEST_PATTERN"] == "1"))
@MainActor func patternHost() async throws {
    let folder = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appending(path: ".build-artifacts/pattern")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    let pairing = folder.appending(path: "pairing")
    let report = folder.appending(path: "result")
    let tunnel = try await Tunnel.detect()
    let key = try PairingKey()
    let (states, updates) = AsyncStream.makeStream(of: Sharing.Status.self)
    let display = Pattern()
    let service = Sharing(tunnel: tunnel, key: key, status: { updates.yield($0) }) { link in
        do { try await display.serve(link, report: report) }
        catch LinkError.closed { return }
        catch { Issue.record("Pattern host failed to stream") }
    }
    try service.start()
    let deadline = Task { try await Task.sleep(for: .seconds(240)); updates.finish(); service.stop() }
    defer {
        service.stop()
        deadline.cancel()
        try? FileManager.default.removeItem(at: pairing)
    }
    for await state in states {
        if case .failed(let error) = state { throw error }
        guard state == .ready else { continue }
        if display.frames > 0 {
            #expect(display.clicks > 0 && display.keystrokes > 0 && display.pings > 0)
            return
        }
        try Data("ready".utf8).write(to: report, options: .atomic)
        try Data(PairingCode(address: tunnel.address, key: key).text.utf8).write(to: pairing, options: .atomic)
    }
    throw LinkError.timeout
}

@MainActor
private final class Pattern {
    var clicks = 0, keystrokes = 0, frames = 0, pings = 0, starts = 0
    var rightClicks = 0, scrolls = 0
    var down = false
    var source: VideoSize?
    var cursor = CGPoint(x: 0.5, y: 0.5)

    func serve(_ link: Connection, report: URL) async throws {
        var encoder: VideoEncoder?
        while true {
            let packet = try await link.readPacket(accepting: [.request])
            let request = try JSONDecoder().decode(Request.self, from: packet.payload)
            switch request {
            case .start(_, let viewport), .resize(let viewport):
                guard viewport.valid else { throw LinkError.invalidMessage }
                let size = viewport.configuration(sourceWidth: 1920, sourceHeight: 1200)
                source = size
                encoder = try VideoEncoder(size)
                starts += 1
                let info = SessionInfo(size: size, displays: [.init(id: 1, name: "Test pattern")], selected: 1, canControl: true)
                try await link.send(Packet(response: .ready(info)))
                if starts == 1 {
                    let activity = AgentStatus(id: "0000000000000001", tool: .codex, phase: .waiting, updated: .now)
                    try await link.send(Packet(response: .activity([activity])))
                }
            case .input(let event):
                switch event {
                case .pointer(let x, let y, let buttons, _):
                    cursor = CGPoint(x: x, y: y)
                    if !down && buttons != 0 {
                        clicks += 1
                        if buttons == 4 { rightClicks += 1 }
                    }
                    down = buttons != 0
                case .key, .text: keystrokes += 1
                case .scroll: scrolls += 1
                }
            case .ping(let seq):
                pings += 1
                try await link.send(Packet(response: .pong(seq)))
            }
            guard let encoder, let size = source else { throw LinkError.video }
            let frame = try image(size)
            let packets = try await encoder.encode(frame)
            for packet in packets { try await link.send(packet) }
            frames += 1
            let text = "frames=\(frames) clicks=\(clicks) keys=\(keystrokes) pings=\(pings) configurations=\(starts) pixels=\(size.width)x\(size.height) cap=\(size.fps) secondary=\(rightClicks) scrolls=\(scrolls) held=\(down)"
            try Data(text.utf8).write(to: report, options: .atomic)
        }
    }

    private func image(_ size: VideoSize) throws -> CaptureFrame {
        var pixels: CVPixelBuffer?
        let attrs = [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary
        let status = CVPixelBufferCreate(nil, size.width, size.height, kCVPixelFormatType_32BGRA, attrs, &pixels)
        guard status == kCVReturnSuccess, let pixels else { throw LinkError.video }
        CVPixelBufferLockBaseAddress(pixels, [])
        defer { CVPixelBufferUnlockBaseAddress(pixels, []) }
        guard let ctx = CGContext(data: CVPixelBufferGetBaseAddress(pixels), width: size.width, height: size.height,
                                  bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pixels),
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { throw LinkError.video }
        ctx.scaleBy(x: CGFloat(size.width)/1280, y: CGFloat(size.height)/800)
        ctx.setFillColor(red: 0.03, green: 0.09, blue: 0.13, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 1280, height: 800))
        for i in 0..<8 {
            let colors: [CGFloat] = [0xf8f8ff,0xfccb68,0x42ebce,0x56c68b,0xa689f5,0xe46a5b,0x417ed6,0x102435]
            let rgb = Int(colors[i])
            ctx.setFillColor(red: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255, blue: CGFloat(rgb & 255) / 255, alpha: 1)
            ctx.fill(CGRect(x: i * 160, y: 450, width: 160, height: 350))
        }
        func title(_ text: String, _ y: CGFloat, _ size: CGFloat) {
            let font = CTFontCreateWithName("HelveticaNeue-Medium" as CFString, size, nil)
            let attributes = [kCTFontAttributeName as NSAttributedString.Key: font,
                              kCTForegroundColorAttributeName as NSAttributedString.Key: CGColor(gray: 1, alpha: 1)] as [NSAttributedString.Key: Any]
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
            ctx.textPosition = CGPoint(x: 60, y: y)
            CTLineDraw(line, ctx)
        }
        title("Drift   /   Video test", 320, 62)
        title("\(clicks) clicks     ·     \(keystrokes) keys     ·     \(pings) round trips", 190, 42)
        title("\(size.width) × \(size.height)     /     H.264     /     No desktop access", 88, 31)
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fillEllipse(in: .init(x: cursor.x * 1280 - 16, y: (1 - cursor.y) * 800 - 16, width: 32, height: 32))
        return CaptureFrame(image: pixels, timestamp: CMTime(value: Int64(frames + 1), timescale: 60))
    }
}
