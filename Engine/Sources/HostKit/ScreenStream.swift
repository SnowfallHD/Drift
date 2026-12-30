import Foundation
import CoreGraphics
import RemoteCore
import ScreenCaptureKit

private final class ScreenOutput: NSObject, SCStreamOutput, SCStreamDelegate, Sendable {
    let frames: AsyncStream<CaptureFrame>
    private let sink: AsyncStream<CaptureFrame>.Continuation
    init(frames: (stream: AsyncStream<CaptureFrame>, continuation: AsyncStream<CaptureFrame>.Continuation)
         = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))) {
        self.frames = frames.stream
        self.sink = frames.continuation
    }
    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sample.isValid,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let value = attachments.first?[.status] as? Int,
              let status = SCFrameStatus(rawValue: value) else { return }
        switch status {
        case .complete, .started:
            guard let buffer = sample.imageBuffer else { return }
            sink.yield(CaptureFrame(image: buffer, timestamp: sample.presentationTimeStamp))
        case .blank, .suspended, .stopped: sink.finish()
        default: break
        }
    }
    func stream(_ stream: SCStream, didStopWithError error: Error) { sink.finish() }
    func finish() { sink.finish() }
}

@MainActor
final class ScreenStream {
    private var capture: SCStream?
    private var output: ScreenOutput?
    private var sender: Task<Void, Never>?
    private var info: SessionInfo?
    var bounds: CGRect? { info.map { CGDisplayBounds($0.selected) } }

    func configure(_ request: StreamRequest, control: Bool, link: Connection) async throws {
        guard request.valid else { throw LinkError.invalidMessage }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        try Task.checkCancellation()
        let id = request.display ?? CGMainDisplayID()
        guard let source = content.displays.first(where: { $0.displayID == id }) else { throw LinkError.unavailable }
        let screens = content.displays.enumerated().map { i, display in
            let name = CGDisplayIsBuiltin(display.displayID) != 0 ? "Built-in display" : "Display \(i + 1)"
            return Display(id: display.displayID, name: name)
        }
        let localApp = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        let filter = SCContentFilter(display: source, excludingApplications: localApp, exceptingWindows: [])
        let w = Int(filter.contentRect.width * CGFloat(filter.pointPixelScale))
        let h = Int(filter.contentRect.height * CGFloat(filter.pointPixelScale))
        guard w >= 2, h >= 2 else { throw LinkError.unavailable }
        let size = request.configuration(sourceWidth: w, sourceHeight: h)
        let next = SessionInfo(size: size, displays: screens, selected: id, canControl: control)
        guard info != next else { return }
        await stop()
        try Task.checkCancellation()
        let config = SCStreamConfiguration()
        config.width = size.width
        config.height = size.height
        config.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(size.fps))
        config.queueDepth = 3
        config.showsCursor = true
        config.capturesAudio = false
        let output = ScreenOutput()
        let capture = SCStream(filter: filter, configuration: config, delegate: output)
        try capture.addStreamOutput(output, type: .screen, sampleHandlerQueue: .init(label: "Drift.capture", qos: .userInteractive))
        self.capture = capture
        self.output = output
        try await capture.startCapture()
        info = next
        try await link.send(Packet(response: .ready(next)))
        // Keep at most one waiting source frame. Drop before compression so
        // interdependent H.264 frames always reach the viewer in order.
        sender = Task.detached(priority: .userInitiated) {
            do {
                let encoder = try VideoEncoder(size)
                for await frame in output.frames {
                    try Task.checkCancellation()
                    for packet in try await encoder.encode(frame) {
                        try Task.checkCancellation()
                        try await link.send(packet)
                    }
                }
            } catch {}
            if !Task.isCancelled { link.close() }
        }
    }

    func stop() async {
        info = nil
        let current = sender
        sender = nil
        current?.cancel()
        output?.finish()
        output = nil
        let old = capture
        capture = nil
        try? await old?.stopCapture()
        await current?.value
    }
}
