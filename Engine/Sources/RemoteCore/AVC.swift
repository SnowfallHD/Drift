import Foundation
import VideoToolbox

/// AVCC packets stay length-prefixed end-to-end. Format packets precede
/// independent frames, including the first frame after a resolution change.
public enum AVC {
    public static func packets(for sample: CMSampleBuffer) throws -> [Packet] {
        guard let description = sample.formatDescription, let data = sample.dataBuffer,
              description.mediaSubType == .h264, description.nalUnitHeaderLength == 4 else { throw LinkError.video }
        var packets: [Packet] = []
        if sample.sampleAttachments.first?[.notSync] as? Bool != true {
            let sets = Array(description.parameterSets)
            packets.append(try Packet(.format, JSONEncoder().encode(sets)))
        }
        packets.append(try Packet(.video, data.dataBytes()))
        return packets
    }

    public static func parseFormat(_ data: Data, expected: VideoSize) throws -> CMFormatDescription {
        let sets = try JSONDecoder().decode([Data].self, from: data)
        guard expected.valid, (2...8).contains(sets.count),
              sets.allSatisfy({ !$0.isEmpty && $0.count < 4096 }) else { throw LinkError.video }
        let description = try CMFormatDescription(h264ParameterSets: sets)
        let dimensions = description.dimensions
        guard dimensions.width == expected.width && dimensions.height == expected.height else { throw LinkError.video }
        return description
    }

    public static func sample(_ data: Data, format: CMFormatDescription, time: CMTime) throws -> CMSampleBuffer {
        guard !data.isEmpty, data.count <= 8_388_608 else { throw LinkError.video }
        var offset = 0, count = 0
        while offset < data.count {
            let size = Int(try data.integer(at: offset, as: UInt32.self))
            guard size > 0, size <= data.count - offset - 4, count < 8192 else { throw LinkError.video }
            count += 1
            offset += 4 + size
        }
        let buffer = try CMBlockBuffer(length: data.count)
        try data.withUnsafeBytes { try buffer.replaceDataBytes(with: $0) }
        let timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: time, decodeTimeStamp: .invalid)
        let sample = try CMSampleBuffer(dataBuffer: buffer, formatDescription: format, numSamples: 1,
                                        sampleTimings: [timing], sampleSizes: [data.count])
        return sample
    }
}

/// Decode in stream order away from the UI thread. Keeping the latest image
/// lets a still desktop survive a view replacement or a hinge transition
/// without asking the sender for a fresh keyframe.
public actor VideoDecoder {
    private final class Session {
        let format: CMFormatDescription
        let decoder: VTDecompressionSession

        init(_ format: CMFormatDescription) throws {
            var session: VTDecompressionSession?
            let attrs: [CFString: Any] = [
                kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
                kCVPixelBufferIOSurfacePropertiesKey: [:]
            ]
            let status = VTDecompressionSessionCreate(
                allocator: nil, formatDescription: format, decoderSpecification: nil,
                imageBufferAttributes: attrs as CFDictionary, outputCallback: nil, decompressionSessionOut: &session)
            guard status == noErr, let session else { throw LinkError.video }
            self.format = format
            decoder = session
        }

        deinit { VTDecompressionSessionInvalidate(decoder) }
    }

    private var session: Session?

    public init() {}

    public func configure(_ data: Data, expected: VideoSize) throws {
        let format = try AVC.parseFormat(data, expected: expected)
        if session?.format != format { session = try Session(format) }
    }

    public func decode(_ data: Data) async throws -> CGImage {
        guard let session else { throw LinkError.video }
        let dimensions = session.format.dimensions
        let sample = try AVC.sample(data, format: session.format, time: CMClockGetTime(CMClockGetHostTimeClock()))
        return try await withCheckedThrowingContinuation { result in
            let status = VTDecompressionSessionDecodeFrame(
                session.decoder, sampleBuffer: sample, flags: [._EnableAsynchronousDecompression], infoFlagsOut: nil
            ) { status, _, buffer, _, _ in
                var image: CGImage?
                guard status == noErr, let buffer,
                      CVPixelBufferGetWidth(buffer) == dimensions.width, CVPixelBufferGetHeight(buffer) == dimensions.height,
                      VTCreateCGImageFromCVPixelBuffer(buffer, options: nil, imageOut: &image) == noErr, let image
                else { result.resume(throwing: LinkError.video); return }
                result.resume(returning: image)
            }
            if status != noErr { result.resume(throwing: LinkError.video) }
        }
    }
}
