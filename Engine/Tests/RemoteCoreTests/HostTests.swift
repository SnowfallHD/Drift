import Foundation
import Testing
@testable import HostKit
import RemoteCore

@Test func redactsHookPayload() async throws {
    let base = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: base) }
    let now = Date()
    let event = Data(#"{"session_id":"private-id","hook_event_name":"PermissionRequest","cwd":"private-folder","prompt":"private-text","tool_input":{"command":"private-command"}}"#.utf8)
    try ActivityStore.record(event, from: .codex, in: base, now: now)
    let rows = await ActivityStore.latest(in: base, now: now)
    try #require(rows.count == 1)
    #expect(rows[0].tool == .codex && rows[0].phase == .waiting)
    let url = base.appending(path: rows[0].id + ".json")
    #expect(try !String(contentsOf: url, encoding: .utf8).contains("private"))
    let done = Data(#"{"session_id":"private-id","hook_event_name":"Stop"}"#.utf8)
    try ActivityStore.record(done, from: .codex, in: base, now: now)
    #expect(await ActivityStore.latest(in: base, now: now).map(\.phase) == [.finished])
    #expect(await ActivityStore.latest(in: base, now: now.addingTimeInterval(43_201)).isEmpty)
    try ActivityStore.record(event, from: .claude, in: base, now: now)
    #expect(await ActivityStore.latest(in: base, now: now).count == 2)
}

@Test @MainActor func mapsSecondaryDisplay() {
    let bounds = CGRect(x: -1600, y: 100, width: 1600, height: 900)
    #expect(RemoteInput.point(x: 0, y: 0, bounds: bounds) == CGPoint(x: -1600, y: 100))
    #expect(RemoteInput.point(x: 1, y: 1, bounds: bounds) == CGPoint(x: -1, y: 999))
    #expect(RemoteInput.code(.character("C")) == 8)
    #expect(RemoteInput.code(.tab) == 48)
}

@Test @MainActor func fitsSingleMacDisplayWithoutChangingItForPinch() {
    typealias Mode = DisplayFit.Mode
    let original = Mode(width: 1920, height: 1200, retina: true, refresh: 120)
    let small = Mode(width: 1024, height: 640, retina: true, refresh: 120)
    let laptop = Mode(width: 1280, height: 800, retina: true, refresh: 120)
    let unsuitable = [
        Mode(width: 1024, height: 640, retina: false, refresh: 120),
        Mode(width: 1024, height: 640, retina: true, refresh: 60),
        Mode(width: 1024, height: 768, retina: true, refresh: 120),
        Mode(width: 896, height: 560, retina: true, refresh: 120)
    ]
    var request = StreamRequest(width: 1206, height: 820, refresh: 60, quality: .balanced)
    #expect(DisplayFit.preferred(for: request, original: original, available: unsuitable) == original)
    func choice() -> Mode {
        DisplayFit.preferred(for: request, original: original, available: unsuitable + [small, laptop, original])
    }
    #expect(choice() == small)
    request.zoom = 2
    #expect(choice() == small)
    #expect(request.configuration(sourceWidth: 2048, sourceHeight: 1280).width == 1920)
    request.width = 2007
    request.height = 1200
    #expect(choice() == laptop)
    request.width = 2853
    request.height = 2007
    #expect(choice() == original)
    request.zoom = 6
    #expect(!request.valid)
}
