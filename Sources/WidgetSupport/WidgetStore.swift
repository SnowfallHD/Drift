import Foundation
import RemoteCore

/// Only the phone app writes. WidgetKit gets one atomic, device-protected file outside backups.
enum WidgetStore {
    static let kind = "DriftMac"

    private static var directory: URL? {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "DriftWidgetGroup") as? String,
              let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) else { return nil }
        return container.appending(path: "Library/Caches/Drift", directoryHint: .isDirectory)
    }

    static func read() -> [WidgetMac] {
        guard let url = directory?.appending(path: "profiles.json"),
              let data = try? Data(contentsOf: url),
              let macs = try? JSONDecoder().decode([WidgetMac].self, from: data) else { return [] }
        return macs.filter { $0.last?.sample.valid != false }
    }

    #if !WIDGET_EXTENSION
    static func write(_ macs: [WidgetMac]) throws {
        guard let directory else { throw CocoaError(.fileWriteNoPermission) }
        let url = directory.appending(path: "profiles.json")
        if macs.isEmpty {
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            return
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(macs).write(to: url, options: [.atomic, .completeFileProtection])
    }
    #endif
}
