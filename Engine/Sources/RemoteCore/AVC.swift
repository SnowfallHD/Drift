import Foundation
import CoreMedia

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
        sample.sampleAttachments[0][.displayImmediately] = true
        return sample
    }
}
