import Foundation

/// The entire widget payload. No connection material, frames, activity logs or machine addresses.
public struct WidgetMac: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let name: String
    public var last: SystemReading?

    public init(id: UUID, name: String, last: SystemReading? = nil) {
        self.id = id
        self.name = name
        self.last = last
    }

    /// A widget pinned to a deleted pairing must never silently target another Mac.
    public static func select(id: UUID?, in macs: [WidgetMac]) -> WidgetMac? {
        guard let id else { return macs.first }
        return macs.first { $0.id == id }
    }
}

/// Accept only the exact local profile links that Drift generates. Keys stay behind device unlock.
public enum WidgetLink: String, Sendable, CaseIterable {
    case connect, activity

    public func url(for id: UUID) -> URL {
        URL(string: "drift://\(rawValue)/\(id.uuidString)")!
    }

    public static func parse(_ url: URL) -> (action: WidgetLink, id: UUID)? {
        guard let host = url.host, let action = Self(rawValue: host),
              let id = UUID(uuidString: url.lastPathComponent),
              url.absoluteString == action.url(for: id).absoluteString else { return nil }
        return (action, id)
    }
}
