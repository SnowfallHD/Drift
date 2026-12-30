import Foundation
import CryptoKit
import RemoteCore

/// Only the opt-in hook writes here. Drift never opens transcripts or process arguments.
public enum ActivityStore {
    private struct Event: Decodable {
        let session_id: String
        let hook_event_name: String
    }

    static var directory: URL {
        URL.applicationSupportDirectory.appending(path: "Drift/Activity", directoryHint: .isDirectory)
    }

    public static func record(_ bytes: Data, from tool: AgentStatus.Tool) throws {
        try record(bytes, from: tool, in: directory, now: .now)
    }

    static func record(_ bytes: Data, from tool: AgentStatus.Tool, in folder: URL, now: Date) throws {
        guard bytes.count <= 2_097_152 else { return }
        let event = try JSONDecoder().decode(Event.self, from: bytes)
        guard (1...256).contains(event.session_id.utf8.count) else { return }
        let phase: AgentStatus.Phase
        switch event.hook_event_name {
        case "SessionStart": phase = .started
        case "UserPromptSubmit", "PreToolUse", "PostToolUse": phase = .working
        case "PermissionRequest": phase = .waiting
        case "Stop": phase = .finished
        case "SessionEnd": phase = .ended
        default: return
        }
        let bytes = Data((tool.rawValue + ":" + event.session_id).utf8)
        let id = SHA256.hash(data: bytes).prefix(8).map { String(format: "%02x", $0) }.joined()
        let status = AgentStatus(id: id, tool: tool, phase: phase, updated: now)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let info = try folder.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
        guard info.isSymbolicLink == false, info.isDirectory == true else { return }
        let file = folder.appending(path: id + ".json")
        try JSONEncoder().encode(status).write(to: file, options: .atomic)
        if phase == .started {
            for (entry, url) in entries(in: folder) where now.timeIntervalSince(entry.updated) > 86_400 {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    static func entries(in folder: URL) -> [(AgentStatus, URL)] {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey]
        guard let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys),
                                                                       options: .skipsHiddenFiles) else { return [] }
        return files.compactMap { url in
            guard url.pathExtension == "json", let info = try? url.resourceValues(forKeys: keys),
                  info.isRegularFile == true, info.isSymbolicLink == false, let size = info.fileSize, size <= 512,
                  let data = try? Data(contentsOf: url), let status = try? JSONDecoder().decode(AgentStatus.self, from: data),
                  status.id.count == 16, status.id.allSatisfy(\.isHexDigit), url.lastPathComponent == status.id + ".json"
            else { return nil }
            return (status, url)
        }
    }

    static func latest(in folder: URL = directory, now: Date = .now) async -> [AgentStatus] {
        let recent = entries(in: folder).map(\.0).filter { (0...43_200).contains(now.timeIntervalSince($0.updated)) }
        return Array(recent.sorted { $0.updated > $1.updated }.prefix(16))
    }
}
