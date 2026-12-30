import CoreGraphics
import RemoteCore

/// Keep window movement opt-in. Only adjust a single unmirrored desktop,
/// never increase its logical size, and leave the user's own changes alone.
@MainActor
final class DisplayFit {
    struct Mode: Equatable {
        let width, height: Int
        let retina: Bool
        let refresh: Double
        var aspect: Double { Double(width) / Double(max(1, height)) }

        init(width: Int, height: Int, retina: Bool, refresh: Double) {
            self.width = width
            self.height = height
            self.retina = retina
            self.refresh = refresh
        }

        init(_ mode: CGDisplayMode) {
            self.init(width: mode.width, height: mode.height, retina: mode.pixelWidth > mode.width, refresh: mode.refreshRate)
        }
    }

    private struct Selection {
        let id: CGDirectDisplayID
        let original: CGDisplayMode
        let applied: CGDisplayMode
    }

    private var selection: Selection?
    private var disabled = false

    /// Aim for 1.5 phone pixels per logical Mac point. Preserve proportions,
    /// Retina scaling, refresh rate and at least a 1024 × 600 workspace.
    static func preferred(for request: StreamRequest, original: Mode, available: [Mode]) -> Mode {
        let panel = min(Double(request.width), Double(request.height) * original.aspect)
        let target = min(original.width, max(1024, Int(panel / 1.5)))
        return available.reduce(original) { best, candidate in
            guard candidate.width >= 1024, candidate.height >= 600, candidate.width <= original.width,
                  candidate.retina == original.retina, abs(candidate.refresh - original.refresh) < 1,
                  abs(candidate.aspect / original.aspect - 1) < 0.02 else { return best }
            let distance = abs(candidate.width - target), previous = abs(best.width - target)
            return distance < previous || (distance == previous && candidate.width > best.width) ? candidate : best
        }
    }

    func adjust(_ request: StreamRequest, beforeChange: () async -> Void) async throws {
        guard !disabled, request.valid else { return }
        let id = request.display ?? CGMainDisplayID()
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count == 1, id == CGMainDisplayID(),
              CGDisplayIsInMirrorSet(id) == 0, CGDisplayRotation(id) == 0,
              let current = CGDisplayCopyDisplayMode(id), current.width > current.height,
              let modes = CGDisplayCopyAllDisplayModes(id, nil) as? [CGDisplayMode] else {
            disabled = true
            return
        }
        if let selection, selection.id != id || current.ioDisplayModeID != selection.applied.ioDisplayModeID {
            // Someone changed the mode locally. Never override that decision.
            self.selection = nil
            disabled = true
            return
        }
        let original = selection?.original ?? current
        let choices = modes.filter { $0.isUsableForDesktopGUI() }
        let best = Self.preferred(for: request, original: Mode(original), available: choices.map(Mode.init))
        guard best != Mode(current) else { return }
        let target = best == Mode(original) ? original : choices.first { Mode($0) == best }
        guard let target else { return }

        await beforeChange()
        try Task.checkCancellation()
        guard CGDisplayCopyDisplayMode(id)?.ioDisplayModeID == current.ioDisplayModeID,
              Self.apply(target, to: id) else {
            disabled = true
            return
        }
        selection = target.ioDisplayModeID == original.ioDisplayModeID ? nil :
            Selection(id: id, original: original, applied: target)
    }

    func restore() -> Bool {
        guard let selection else { return true }
        self.selection = nil
        guard let current = CGDisplayCopyDisplayMode(selection.id),
              current.ioDisplayModeID == selection.applied.ioDisplayModeID else { return true }
        return Self.apply(selection.original, to: selection.id)
    }

    private static func apply(_ mode: CGDisplayMode, to id: CGDirectDisplayID) -> Bool {
        var token: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&token) == .success, let token else { return false }
        guard CGConfigureDisplayWithDisplayMode(token, id, mode, nil) == .success else {
            CGCancelDisplayConfiguration(token)
            return false
        }
        // kCGConfigureForAppOnly (zero) also reverts on host termination.
        return CGCompleteDisplayConfiguration(token, CGConfigureOption(rawValue: 0)) == .success
    }
}
