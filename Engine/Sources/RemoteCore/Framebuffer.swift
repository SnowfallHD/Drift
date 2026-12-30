import Foundation
import CoreGraphics
import zlib

struct Rect {
    let x, y, width, height: Int
    var area: Int { width * height }
    func fits(width w: Int, height h: Int) -> Bool {
        x >= 0 && y >= 0 && width > 0 && height > 0 && x <= w && y <= h && width <= w - x && height <= h - y
    }
}

/// RFC 6143 uses a single zlib stream for the entire RFB connection, even
/// across screen size changes. Stop as soon as the rectangle's budget is hit.
final class Inflater {
    private let stream = UnsafeMutablePointer<z_stream>.allocate(capacity: 1)
    private var initialized = false
    init() throws {
        stream.initialize(to: z_stream())
        initialized = inflateInit_(stream, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK
        guard initialized else { throw LinkError.invalidMessage }
    }
    deinit {
        if initialized { inflateEnd(stream) }
        stream.deinitialize(count: 1)
        stream.deallocate()
    }

    func expand(_ input: Data, limit: Int) throws -> Data {
        guard !input.isEmpty && input.count <= 16_777_216 else { throw LinkError.oversized }
        var result = Data()
        let chunkSize = 65_536
        var chunk = [UInt8](repeating: 0, count: chunkSize)
        try input.withUnsafeBytes { bytes in
            stream.pointee.next_in = UnsafeMutablePointer(mutating: bytes.bindMemory(to: UInt8.self).baseAddress)
            stream.pointee.avail_in = UInt32(input.count)
            defer { stream.pointee.next_in = nil; stream.pointee.next_out = nil }
            repeat {
                let status = chunk.withUnsafeMutableBufferPointer { buffer -> Int32 in
                    stream.pointee.next_out = buffer.baseAddress
                    stream.pointee.avail_out = UInt32(chunkSize)
                    return inflate(stream, Z_SYNC_FLUSH)
                }
                let count = chunkSize - Int(stream.pointee.avail_out)
                if status == Z_BUF_ERROR && count == 0 && stream.pointee.avail_in == 0 { break }
                guard status == Z_OK || status == Z_STREAM_END else { throw LinkError.invalidMessage }
                guard result.count + count <= limit else { throw LinkError.oversized }
                result.append(contentsOf: chunk.prefix(count))
                if status == Z_STREAM_END {
                    guard stream.pointee.avail_in == 0 else { throw LinkError.invalidMessage }
                    break
                }
            } while stream.pointee.avail_in > 0 || stream.pointee.avail_out == 0
        }
        return result
    }
}

struct Framebuffer {
    let width, height: Int
    private(set) var bytes: Data

    init(width: Int, height: Int) throws {
        guard (1...8192).contains(width), (1...8192).contains(height), width * height <= 16_777_216 else {
            throw LinkError.oversized
        }
        self.width = width
        self.height = height
        self.bytes = Data(count: width * height * 4)
    }

    func snapshot() throws -> CGImage {
        let info = CGBitmapInfo.byteOrder32Little.union(.init(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue))
        guard let provider = CGDataProvider(data: bytes as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info,
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { throw LinkError.video }
        return image
    }

    mutating func write(_ rect: Rect, pixels: Data) throws {
        guard rect.fits(width: width, height: height), pixels.count == rect.area * 4 else { throw LinkError.invalidMessage }
        let stride = width * 4, row = rect.width * 4
        bytes.withUnsafeMutableBytes { out in
            pixels.withUnsafeBytes { input in
                for y in 0..<rect.height {
                    memcpy(out.baseAddress! + (rect.y + y) * stride + rect.x * 4, input.baseAddress! + y * row, row)
                }
            }
        }
    }

    mutating func move(_ rect: Rect, fromX: Int, fromY: Int) throws {
        let source = Rect(x: fromX, y: fromY, width: rect.width, height: rect.height)
        guard rect.fits(width: width, height: height), source.fits(width: width, height: height) else {
            throw LinkError.invalidMessage
        }
        let stride = width * 4
        bytes.withUnsafeMutableBytes { out in
            for i in 0..<rect.height {
                let y = fromY < rect.y ? rect.height - i - 1 : i
                memmove(out.baseAddress! + (rect.y + y) * stride + rect.x * 4,
                        out.baseAddress! + (fromY + y) * stride + fromX * 4, rect.width * 4)
            }
        }
    }

    mutating func writeZRLE(_ rect: Rect, tiles: Data) throws {
        guard rect.fits(width: width, height: height) else { throw LinkError.invalidMessage }
        let stride = width
        try bytes.withUnsafeMutableBytes { buf in
            let output = buf.bindMemory(to: UInt32.self)
            try tiles.withUnsafeBytes { buffer in
                var cursor = TileReader(bytes: buffer.bindMemory(to: UInt8.self))
                for y in Swift.stride(from: 0, to: rect.height, by: 64) {
                    for x in Swift.stride(from: 0, to: rect.width, by: 64) {
                        let start = (rect.y + y) * stride + rect.x + x
                        try cursor.decode(width: min(64, rect.width - x), height: min(64, rect.height - y),
                                          start: start, stride: stride, into: output)
                    }
                }
                guard cursor.index == buffer.count else { throw LinkError.invalidMessage }
            }
        }
    }
}

private struct TileReader {
    let bytes: UnsafeBufferPointer<UInt8>
    var index = 0

    mutating func byte() throws -> Int {
        guard index < bytes.count else { throw LinkError.invalidMessage }
        defer { index += 1 }
        return Int(bytes[index])
    }
    mutating func color() throws -> UInt32 {
        let b = try byte(), g = try byte(), r = try byte()
        return UInt32(b | (g << 8) | (r << 16))
    }

    mutating func decode(width: Int, height: Int, start: Int, stride: Int, into output: UnsafeMutableBufferPointer<UInt32>) throws {
        let tag = try byte()
        guard tag <= 16 || tag == 128 || tag >= 130 else { throw LinkError.invalidMessage }
        let paletteCount = tag & 127
        var palette: [UInt32] = []
        for _ in 0..<paletteCount { palette.append(try color()) }
        if tag == 0 {
            for y in 0..<height {
                for x in 0..<width { output[start + y * stride + x] = try color() }
            }
        } else if tag == 1 {
            for y in 0..<height {
                for x in 0..<width { output[start + y * stride + x] = palette[0] }
            }
        } else if tag <= 16 {
            let bits = tag == 2 ? 1 : (tag <= 4 ? 2 : 4)
            let mask = (1 << bits) - 1
            for y in 0..<height {
                var packed = 0
                for x in 0..<width {
                    let offset = (x * bits) % 8
                    if offset == 0 { packed = try byte() }
                    let index = (packed >> (8 - bits - offset)) & mask
                    guard index < palette.count else { throw LinkError.invalidMessage }
                    output[start + y * stride + x] = palette[index]
                }
            }
        } else {
            var pixel = 0
            let area = width * height
            while pixel < area {
                let value: UInt32
                let hasRun: Bool
                if tag == 128 {
                    value = try color()
                    hasRun = true
                } else {
                    let encoded = try byte()
                    guard encoded & 127 < palette.count else { throw LinkError.invalidMessage }
                    value = palette[encoded & 127]
                    hasRun = encoded >= 128
                }
                var run = 1
                if hasRun {
                    while true {
                        let n = try byte()
                        run += n
                        guard run <= area - pixel else { throw LinkError.invalidMessage }
                        if n != 255 { break }
                    }
                }
                for _ in 0..<run {
                    output[start + (pixel / width) * stride + pixel % width] = value
                    pixel += 1
                }
            }
        }
    }
}
