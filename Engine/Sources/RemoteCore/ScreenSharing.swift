import CommonCrypto
import CoreGraphics
import Foundation

public enum VNCPassword {
    public static func valid(_ password: String) -> Bool {
        (1...8).contains(password.utf8.count) && password.utf8.allSatisfy { (32...126).contains($0) }
    }

    // The legacy RFB challenge is only for interoperability with an explicitly
    // enabled VNC password. Its transport protection comes from the tailnet.
    static func response(password: String, challenge: Data) throws -> Data {
        guard valid(password) else { throw LinkError.vncPassword }
        guard challenge.count == 16 else { throw LinkError.invalidMessage }
        var key = [UInt8](repeating: 0, count: 8)
        for (i, value) in password.utf8.enumerated() {
            for bit in 0..<8 { key[i] |= ((value >> bit) & 1) << (7 - bit) }
        }
        var output = Data(count: 16)
        var written = 0
        let result = output.withUnsafeMutableBytes { out in
            challenge.withUnsafeBytes { input in
                key.withUnsafeBytes { secret in
                    CCCrypt(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmDES), CCOptions(kCCOptionECBMode),
                            secret.baseAddress, secret.count, nil, input.baseAddress, input.count,
                            out.baseAddress, out.count, &written)
                }
            }
        }
        guard result == kCCSuccess, written == 16 else { throw LinkError.vncRejected }
        return output
    }
}

public actor ScreenSharing {
    private let link: Connection
    private var pointer = VNCInput()
    private var frame: Framebuffer?
    private let inflater: Inflater

    public init(link: Connection) throws {
        self.link = link
        self.inflater = try Inflater()
    }

    private func negotiate(_ password: String) async throws {
        let banner = try await link.receive(12)
        guard banner.prefix(8) == Data("RFB 003.".utf8), banner.last == 10,
              banner.dropFirst(8).prefix(3).allSatisfy({ (48...57).contains($0) }),
              let minor = Int(String(decoding: banner.dropFirst(8).prefix(3), as: UTF8.self)), minor >= 3
        else { throw LinkError.incompatible }
        let version = minor >= 8 ? "008" : (minor >= 7 ? "007" : "003")
        try await link.send(Data("RFB 003.\(version)\n".utf8))
        if minor >= 7 {
            let count = Int(try await link.receive(1).first!)
            guard count > 0, try await link.receive(count).contains(2) else { throw LinkError.vncDisabled }
            try await link.send(Data([2]))
        } else {
            guard try await link.receive(4).integer(at: 0, as: UInt32.self) == 2 else { throw LinkError.vncDisabled }
        }
        let challenge = try await link.receive(16)
        try await link.send(VNCPassword.response(password: password, challenge: challenge))
        guard try await link.receive(4).integer(at: 0, as: UInt32.self) == 0 else { throw LinkError.vncRejected }
        try await link.send(Data([1])) // Shared session. Do not evict an existing viewer.
        let initial = try await link.receive(24)
        let width = Int(try initial.integer(at: 0, as: UInt16.self))
        let height = Int(try initial.integer(at: 2, as: UInt16.self))
        frame = try Framebuffer(width: width, height: height)
        let nameLength = try initial.integer(at: 20, as: UInt32.self)
        guard nameLength <= 4096 else { throw LinkError.oversized }
        _ = try await link.receive(Int(nameLength))

        // Little-endian true color, B G R X. ZRLE omits the padding byte.
        var setup = Data([0,0,0,0, 32,24,0,1, 0,255,0,255,0,255, 16,8,0,0,0,0])
        let encodings: [Int32] = [1, 16, 0, -223, -224]
        setup.append(contentsOf: [2, 0, 0, UInt8(encodings.count)])
        for encoding in encodings { setup.appendInteger(encoding) }
        try await link.send(setup)
    }

    public func run(password: String, display: @Sendable (CGImage) async -> Void) async throws {
        guard VNCPassword.valid(password) else { throw LinkError.vncPassword }
        try await negotiate(password)
        var incremental = false
        while !Task.isCancelled {
            guard let width = frame?.width, let height = frame?.height else { throw LinkError.closed }
            var request = Data([3, incremental ? 1 : 0, 0,0,0,0])
            request.appendInteger(UInt16(width))
            request.appendInteger(UInt16(height))
            try await link.send(request)
            message: while true {
                let type = try await link.receive(1).first!
                switch type {
                case 0:
                    incremental = try await update()
                    if incremental, let image = try frame?.snapshot() { await display(image) }
                    break message
                case 2: continue // Bell
                case 3:
                    // Deliberately discard remote clipboard content.
                    let size = try await link.receive(7).integer(at: 3, as: UInt32.self)
                    guard size <= 1_048_576 else { throw LinkError.oversized }
                    _ = try await link.receive(Int(size))
                default: throw LinkError.invalidMessage
                }
            }
        }
    }

    private func update() async throws -> Bool {
        let count = Int(try await link.receive(3).integer(at: 1, as: UInt16.self))
        var resized = false
        var area = 0
        for index in 0..<count {
            guard index < 8192 else { throw LinkError.oversized }
            let header = try await link.receive(12)
            let rect = Rect(x: Int(try header.integer(at: 0, as: UInt16.self)), y: Int(try header.integer(at: 2, as: UInt16.self)),
                            width: Int(try header.integer(at: 4, as: UInt16.self)), height: Int(try header.integer(at: 6, as: UInt16.self)))
            let type = try header.integer(at: 8, as: Int32.self)
            if type == -224 { break }
            if type == -223 {
                guard !resized else { throw LinkError.invalidMessage }
                frame = try Framebuffer(width: rect.width, height: rect.height)
                resized = true
                continue
            }
            guard rect.fits(width: frame?.width ?? 0, height: frame?.height ?? 0) else { throw LinkError.invalidMessage }
            area += rect.area
            guard area <= 33_554_432 else { throw LinkError.oversized }
            switch type {
            case 0:
                let rowLimit = max(1, 1_048_576 / (rect.width * 4))
                for offset in stride(from: 0, to: rect.height, by: rowLimit) {
                    let band = Rect(x: rect.x, y: rect.y + offset, width: rect.width, height: min(rect.height - offset, rowLimit))
                    let pixels = try await link.receive(band.area * 4)
                    try frame?.write(band, pixels: pixels)
                }
            case 1:
                let source = try await link.receive(4)
                try frame?.move(rect, fromX: Int(source.integer(at: 0, as: UInt16.self)),
                                fromY: Int(source.integer(at: 2, as: UInt16.self)))
            case 16:
                let length = Int(try await link.receive(4).integer(at: 0, as: UInt32.self))
                let block = try await link.receive(length)
                let tileCount = ((rect.width + 63) / 64) * ((rect.height + 63) / 64)
                let tiles = try inflater.expand(block, limit: rect.area * 4 + tileCount * 384)
                try frame?.writeZRLE(rect, tiles: tiles)
            default: throw LinkError.invalidMessage
            }
        }
        return !resized && area > 0
    }

    public func send(_ input: Input) async throws {
        guard input.valid, let width = frame?.width, let height = frame?.height else { return }
        let bytes = pointer.encode(input, width: width, height: height)
        if !bytes.isEmpty { try await link.send(bytes) }
    }
}

struct VNCInput {
    var x = 0.5, y = 0.5
    var buttons: UInt8 = 0

    mutating func encode(_ input: Input, width: Int, height: Int) -> Data {
        var data = Data()
        func point(_ mask: UInt8, _ x: Double, _ y: Double) {
            data.append(contentsOf: [5, mask])
            data.appendInteger(UInt16((x * Double(width - 1)).rounded()))
            data.appendInteger(UInt16((y * Double(height - 1)).rounded()))
        }
        func key(_ sym: UInt32, down: Bool) {
            data.append(contentsOf: [4, down ? 1 : 0, 0, 0])
            data.appendInteger(sym)
        }
        func type(_ sym: UInt32) { key(sym, down: true); key(sym, down: false) }
        switch input {
        case let .pointer(px, py, mask, _):
            (x, y, buttons) = (px, py, mask)
            point(mask, px, py)
        case let .scroll(dx, dy):
            for (amount, bit) in [(dy, dy > 0 ? 8 : 16), (dx, dx > 0 ? 32 : 64)] where amount != 0 {
                for _ in 0..<min(10, max(1, abs(amount) / 36)) {
                    point(buttons | UInt8(bit), x, y)
                    point(buttons, x, y)
                }
            }
        case .key(let value, let flags):
            let modifiers: [(Modifiers, UInt32)] = [(.control, 0xffe3), (.option, 0xffe9), (.shift, 0xffe1), (.command, 0xffeb)]
            for (flag, sym) in modifiers where flags.contains(flag) { key(sym, down: true) }
            if case .character(let s) = value {
                for scalar in s.unicodeScalars { type(Self.symbol(scalar)) }
            } else if let sym = Self.keySymbol(value) { type(sym) }
            for (flag, sym) in modifiers.reversed() where flags.contains(flag) { key(sym, down: false) }
        case .text(let text):
            for scalar in text.unicodeScalars { type(Self.symbol(scalar)) }
        }
        return data
    }

    static func symbol(_ scalar: Unicode.Scalar) -> UInt32 {
        switch scalar.value {
        case 9: 0xff09
        case 10, 13: 0xff0d
        case 8, 127: 0xff08
        case 0...255: scalar.value
        default: 0x01000000 | scalar.value
        }
    }
    static func keySymbol(_ key: Key) -> UInt32? {
        switch key {
        case .escape: 0xff1b
        case .tab: 0xff09
        case .space: 0x20
        case .enter: 0xff0d
        case .backspace: 0xff08
        case .forwardDelete: 0xffff
        case .left: 0xff51
        case .right: 0xff53
        case .up: 0xff52
        case .down: 0xff54
        case .home: 0xff50
        case .end: 0xff57
        case .pageUp: 0xff55
        case .pageDown: 0xff56
        case .character: nil
        }
    }
}
