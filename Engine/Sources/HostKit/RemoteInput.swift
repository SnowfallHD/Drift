import AppKit
import ApplicationServices
import RemoteCore

@MainActor
final class RemoteInput {
    private let source = CGEventSource(stateID: .privateState)
    private var held: CGMouseButton?
    private var location = CGPoint.zero
    private var lastClick: (CGPoint, CGMouseButton, TimeInterval)?
    private var clickCount: Int64 = 1

    static func point(x: Double, y: Double, bounds: CGRect) -> CGPoint {
        CGPoint(x: bounds.minX + (bounds.width - 1) * x, y: bounds.minY + (bounds.height - 1) * y)
    }

    func apply(_ input: Input, in bounds: CGRect) {
        guard input.valid, !bounds.isEmpty, AXIsProcessTrusted() else { return }
        switch input {
        case .pointer(let x, let y, let buttons, let intent):
            let point = Self.point(x: x, y: y, bounds: bounds)
            let next: CGMouseButton? = buttons == 1 ? .left : (buttons == 4 ? .right : nil)
            location = point
            if next != held {
                release()
                if let next {
                    let now = ProcessInfo.processInfo.systemUptime
                    if let intent {
                        clickCount = Int64(intent)
                    } else if let (last, button, time) = lastClick, button == next, now - time < NSEvent.doubleClickInterval,
                       hypot(last.x - point.x, last.y - point.y) <= 5 {
                        clickCount = min(3, clickCount + 1)
                    } else { clickCount = 1 }
                    lastClick = (point, next, now)
                    held = next
                    mouse(next == .left ? .leftMouseDown : .rightMouseDown, button: next)
                }
            } else if let held {
                mouse(held == .left ? .leftMouseDragged : .rightMouseDragged, button: held)
            } else {
                mouse(.mouseMoved, button: .left)
            }
        case .scroll(let x, let y):
            CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2,
                    wheel1: Int32(y), wheel2: Int32(x), wheel3: 0)?.post(tap: .cghidEventTap)
        case .key(let key, let modifiers):
            if case .character(let text) = key, modifiers.isEmpty { type(text); return }
            if let code = Self.code(key) { press(code: code, modifiers: modifiers) }
        case .text(let text): type(text)
        }
    }

    func release() {
        guard let held else { return }
        mouse(held == .left ? .leftMouseUp : .rightMouseUp, button: held)
        self.held = nil
    }

    private func mouse(_ type: CGEventType, button: CGMouseButton) {
        let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: location, mouseButton: button)
        if type != .mouseMoved { event?.setIntegerValueField(.mouseEventClickState, value: clickCount) }
        event?.post(tap: .cghidEventTap)
    }

    private func type(_ text: String) {
        for character in text {
            switch character {
            case "\n", "\r", "\r\n": press(code: 36, modifiers: [])
            case "\t": press(code: 48, modifiers: [])
            default:
                let units = Array(character.utf16)
                if units.count <= 20 { press(code: 0, modifiers: [], units: units) }
            }
        }
    }

    private func press(code: CGKeyCode, modifiers: Modifiers, units: [UInt16] = []) {
        var flags: CGEventFlags = []
        if modifiers.contains(.command) { flags.insert(.maskCommand) }
        if modifiers.contains(.control) { flags.insert(.maskControl) }
        if modifiers.contains(.option) { flags.insert(.maskAlternate) }
        if modifiers.contains(.shift) { flags.insert(.maskShift) }
        for isDown in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: isDown)
            event?.flags = flags
            if !units.isEmpty { event?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units) }
            event?.post(tap: .cghidEventTap)
        }
    }

    // Physical ANSI key positions for shortcuts. Ordinary text uses Unicode.
    private static let letters: [String: CGKeyCode] = [
        "a":0, "s":1, "d":2, "f":3, "h":4, "g":5, "z":6, "x":7, "c":8, "v":9, "b":11, "q":12,
        "w":13, "e":14, "r":15, "y":16, "t":17, "1":18, "2":19, "3":20, "4":21, "6":22, "5":23,
        "=":24, "9":25, "7":26, "-":27, "8":28, "0":29, "]":30, "o":31, "u":32, "[":33, "i":34,
        "p":35, "l":37, "j":38, "'":39, "k":40, ";":41, "\\":42, ",":43, "/":44, "n":45, "m":46,
        ".":47, "`":50, " ":49
    ]

    static func code(_ key: Key) -> CGKeyCode? {
        switch key {
        case .character(let s): letters[s.lowercased()]
        case .enter: 36
        case .tab: 48
        case .space: 49
        case .backspace: 51
        case .escape: 53
        case .home: 115
        case .pageUp: 116
        case .forwardDelete: 117
        case .end: 119
        case .pageDown: 121
        case .left: 123
        case .right: 124
        case .down: 125
        case .up: 126
        }
    }
}
