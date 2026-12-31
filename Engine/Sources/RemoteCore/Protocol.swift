import Foundation

public struct Modifiers: OptionSet, Codable, Sendable, Equatable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }
    public static let shift = Self(rawValue: 1)
    public static let control = Self(rawValue: 2)
    public static let option = Self(rawValue: 4)
    public static let command = Self(rawValue: 8)
}

public enum Key: Sendable, Equatable, Codable {
    case character(String)
    case escape, tab, space, enter, backspace, forwardDelete
    case left, right, up, down, home, end, pageUp, pageDown
}

public enum Input: Sendable, Equatable, Codable {
    // Older peers infer click count from arrival times. New viewers supply it on button down.
    case pointer(x: Double, y: Double, buttons: UInt8, clickCount: UInt8? = nil)
    case scroll(dx: Int, dy: Int)
    case key(Key, Modifiers)
    case text(String)

    public var valid: Bool {
        switch self {
        case let .pointer(x, y, buttons, count):
            (0...1).contains(x) && (0...1).contains(y) && [0, 1, 4].contains(buttons)
                && (count.map { buttons == 1 && (1...3).contains($0) } ?? true)
        case let .scroll(x, y): (-2048...2048).contains(x) && (-2048...2048).contains(y)
        case .key(.character(let s), let m): s.count == 1 && s.utf8.count <= 32 && m.rawValue < 16
        case .key(_, let m): m.rawValue < 16
        case .text(let text): !text.isEmpty && text.utf8.count <= 4096
        }
    }
}

public enum Quality: String, Codable, Sendable, CaseIterable, Identifiable {
    case economy, balanced, fluid
    public var id: Self { self }
    public var fps: Int { switch self { case .economy: 30; case .balanced: 60; case .fluid: 120 } }
    public var maxWidth: Int { switch self { case .economy: 1280; case .balanced: 1920; case .fluid: 2560 } }
    public var title: String { rawValue.capitalized }
}

public struct StreamRequest: Sendable, Equatable, Codable {
    public var width, height, refresh: Int
    public var quality: Quality
    public var display: UInt32?
    /// The unzoomed viewport determines desktop layout. Zoom changes video detail only.
    public var zoom: Double?
    /// Only send the new response to viewers that can decode it. Absent in version 1 builds.
    public var wantsSystemActivity: Bool?
    public init(width: Int, height: Int, refresh: Int, quality: Quality, display: UInt32? = nil) {
        self.width = width
        self.height = height
        self.refresh = refresh
        self.quality = quality
        self.display = display
    }
    public var valid: Bool {
        (1...16384).contains(width) && (1...16384).contains(height) && (1...240).contains(refresh) && (1...5).contains(zoom ?? 1)
    }

    public func configuration(sourceWidth: Int, sourceHeight: Int) -> VideoSize {
        let scale = min(Double(width) / Double(sourceWidth), Double(height) / Double(sourceHeight)) * (zoom ?? 1)
        let cap = Double(quality.maxWidth) / Double(max(sourceWidth, sourceHeight))
        let factor = min(1, cap, max(0.25, scale))
        let w = max(2, Int(Double(sourceWidth) * factor) / 2 * 2)
        let h = max(2, Int(Double(sourceHeight) * factor) / 2 * 2)
        return VideoSize(width: w, height: h, fps: min(refresh, quality.fps))
    }
}

public struct VideoSize: Sendable, Equatable, Codable {
    public let width, height, fps: Int
    public init(width: Int, height: Int, fps: Int) {
        self.width = width
        self.height = height
        self.fps = fps
    }
    public var valid: Bool {
        (2...4096).contains(width) && (2...4096).contains(height) &&
        width * height <= 8_388_608 && (1...120).contains(fps)
    }
    public var bitrate: Int { min(28_000_000, max(1_000_000, width * height * fps / 11)) }
}

public struct Display: Codable, Equatable, Identifiable, Sendable {
    public let id: UInt32
    public let name: String
    public init(id: UInt32, name: String) { self.id = id; self.name = name }
}

public struct SessionInfo: Codable, Equatable, Sendable {
    public let size: VideoSize
    public let displays: [Display]
    public let selected: UInt32
    public let canControl: Bool
    public init(size: VideoSize, displays: [Display], selected: UInt32, canControl: Bool) {
        self.size = size
        self.displays = displays
        self.selected = selected
        self.canControl = canControl
    }
}

public struct AgentStatus: Codable, Equatable, Identifiable, Sendable {
    public enum Tool: String, Codable, Sendable { case codex = "Codex", claude = "Claude Code" }
    public enum Phase: String, Codable, Sendable { case started, working, waiting, finished, ended }
    public let id: String
    public let tool: Tool
    public let phase: Phase
    public let updated: Date
    public init(id: String, tool: Tool, phase: Phase, updated: Date) {
        self.id = id
        self.tool = tool
        self.phase = phase
        self.updated = updated
    }
}

public enum Request: Codable, Equatable, Sendable {
    case start(version: Int, stream: StreamRequest)
    case resize(StreamRequest)
    case input(Input)
    case ping(UInt64)
}

public enum Response: Codable, Equatable, Sendable {
    case ready(SessionInfo)
    case activity([AgentStatus])
    case system(SystemSample)
    case pong(UInt64)
    case unavailable
    case busy
    case incompatible
}

public struct Packet: Sendable, Equatable {
    public enum Kind: UInt8, Sendable {
        case request = 1, response = 2, format = 3, video = 4
        var limit: Int { self == .video ? 8_388_608 : 32_768 }
    }
    public static let version = 1
    public let kind: Kind
    public let payload: Data
    public init(_ kind: Kind, _ payload: Data) throws {
        guard (1...kind.limit).contains(payload.count) else { throw LinkError.oversized }
        self.kind = kind
        self.payload = payload
    }
    public init(request: Request) throws { try self.init(.request, JSONEncoder().encode(request)) }
    public init(response: Response) throws { try self.init(.response, JSONEncoder().encode(response)) }
    public var bytes: Data {
        var bytes = Data([kind.rawValue])
        bytes.appendInteger(UInt32(payload.count))
        bytes.append(payload)
        return bytes
    }

    static func parseHeader(_ header: Data, accepting: Set<Kind>) throws -> (Kind, Int) {
        guard header.count == 5, let kind = Kind(rawValue: header[header.startIndex]),
              accepting.contains(kind) else { throw LinkError.invalidMessage }
        let count = Int(try header.integer(at: 1, as: UInt32.self))
        guard (1...kind.limit).contains(count) else { throw LinkError.oversized }
        return (kind, count)
    }
}

extension Connection {
    public func readPacket(accepting kinds: Set<Packet.Kind>) async throws -> Packet {
        let (kind, count) = try Packet.parseHeader(await receive(5), accepting: kinds)
        return try await Packet(kind, receive(count))
    }
    public func send(_ packet: Packet) async throws { try await send(packet.bytes) }
}

extension Data {
    mutating func appendInteger<T: FixedWidthInteger>(_ value: T) {
        Swift.withUnsafeBytes(of: value.bigEndian) { append(contentsOf: $0) }
    }
    func integer<T: FixedWidthInteger>(at offset: Int, as: T.Type) throws -> T {
        guard offset >= 0, offset <= count - MemoryLayout<T>.size else { throw LinkError.invalidMessage }
        return withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: T.self).bigEndian }
    }
}
