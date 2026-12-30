import SwiftUI
import RemoteCore

struct TextInput: UIViewRepresentable {
    let model: ViewerModel
    @Binding var visible: Bool

    func makeUIView(context: Context) -> KeyResponder {
        let view = KeyResponder()
        view.model = model
        return view
    }
    func updateUIView(_ view: KeyResponder, context: Context) {
        view.requested = visible
        if !visible && view.isFirstResponder { view.resignFirstResponder() }
        else if visible && !view.isFirstResponder && view.window != nil { view.becomeFirstResponder() }
    }

    final class KeyResponder: UIView, UIKeyInput {
        weak var model: ViewerModel?
        var requested = false
        override var canBecomeFirstResponder: Bool { true }
        var hasText: Bool { true }
        // Keystrokes can be destined for a password field on the Mac.
        var isSecureTextEntry = true
        var autocorrectionType: UITextAutocorrectionType = .no
        var autocapitalizationType: UITextAutocapitalizationType = .none
        var smartQuotesType: UITextSmartQuotesType = .no
        var smartDashesType: UITextSmartDashesType = .no
        var smartInsertDeleteType: UITextSmartInsertDeleteType = .no
        var spellCheckingType: UITextSpellCheckingType = .no
        var keyboardAppearance: UIKeyboardAppearance = .dark
        func insertText(_ text: String) {
            guard requested else { return }
            if text == "\n" { model?.key(.enter) } else { model?.type(text) }
        }
        func deleteBackward() { if requested { model?.key(.backspace) } }
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if requested && window != nil { becomeFirstResponder() }
        }
        override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            guard requested else { return }
            var remaining = presses
            for press in presses {
                guard let key = press.key else { continue }
                var flags: Modifiers = []
                if key.modifierFlags.contains(.command) { flags.insert(.command) }
                if key.modifierFlags.contains(.control) { flags.insert(.control) }
                if key.modifierFlags.contains(.alternate) { flags.insert(.option) }
                if key.modifierFlags.contains(.shift) { flags.insert(.shift) }
                let special: Key? = switch key.keyCode {
                case .keyboardEscape: .escape
                case .keyboardTab: .tab
                case .keyboardUpArrow: .up
                case .keyboardDownArrow: .down
                case .keyboardLeftArrow: .left
                case .keyboardRightArrow: .right
                case .keyboardDeleteOrBackspace: .backspace
                case .keyboardDeleteForward: .forwardDelete
                case .keyboardReturnOrEnter: .enter
                case .keyboardSpacebar: .space
                default: nil
                }
                if let special {
                    model?.key(special, flags: flags)
                    remaining.remove(press)
                } else if !flags.subtracting(.shift).isEmpty, key.charactersIgnoringModifiers.count == 1 {
                    model?.key(.character(key.charactersIgnoringModifiers), flags: flags)
                    remaining.remove(press)
                }
            }
            if !remaining.isEmpty { super.pressesBegan(remaining, with: event) }
        }
    }
}
