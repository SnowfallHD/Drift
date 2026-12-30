import VideoToolbox
import Foundation
import RemoteCore

/// The encoder consumes each buffer read-only. ScreenCaptureKit doesn't reuse
/// the IOSurface until all references have gone away.
struct CaptureFrame: @unchecked Sendable {
    let image: CVPixelBuffer
    let timestamp: CMTime
}

final class VideoEncoder {
    private let session: VTCompressionSession

    init(_ size: VideoSize) throws {
        guard size.valid else { throw LinkError.oversized }
        let specification = [kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder: true,
                             kVTVideoEncoderSpecification_EnableLowLatencyRateControl: true] as CFDictionary
        var result: VTCompressionSession?
        let status = VTCompressionSessionCreate(
            allocator: nil, width: Int32(size.width), height: Int32(size.height),
            codecType: kCMVideoCodecType_H264, encoderSpecification: specification,
            imageBufferAttributes: nil, compressedDataAllocator: nil, outputCallback: nil,
            refcon: nil, compressionSessionOut: &result)
        guard status == noErr, let encoder = result else { throw LinkError.video }
        session = encoder
        let settings: [CFString: Any] = [
            kVTCompressionPropertyKey_RealTime: true,
            kVTCompressionPropertyKey_AllowFrameReordering: false,
            kVTCompressionPropertyKey_ProfileLevel: kVTProfileLevel_H264_High_AutoLevel,
            kVTCompressionPropertyKey_ExpectedFrameRate: size.fps,
            kVTCompressionPropertyKey_MaxKeyFrameInterval: size.fps * 2,
            kVTCompressionPropertyKey_AverageBitRate: size.bitrate
        ]
        guard VTSessionSetProperties(encoder, propertyDictionary: settings as CFDictionary) == noErr,
              VTCompressionSessionPrepareToEncodeFrames(encoder) == noErr else { throw LinkError.video }
    }

    deinit { VTCompressionSessionInvalidate(session) }

    func encode(_ frame: CaptureFrame) async throws -> [Packet] {
        try await withCheckedThrowingContinuation { result in
            let status = VTCompressionSessionEncodeFrame(
                session, imageBuffer: frame.image, presentationTimeStamp: frame.timestamp,
                duration: .invalid, frameProperties: nil, infoFlagsOut: nil
            ) { status, flags, sample in
                guard status == noErr else { result.resume(throwing: LinkError.video); return }
                if flags.contains(.frameDropped) { result.resume(returning: []); return }
                guard let sample else { result.resume(throwing: LinkError.video); return }
                result.resume(with: Result { try AVC.packets(for: sample) })
            }
            if status != noErr { result.resume(throwing: LinkError.video) }
        }
    }
}
