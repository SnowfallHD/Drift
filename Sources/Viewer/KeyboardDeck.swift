import SwiftUI
import RemoteCore

struct KeyboardDeck: View {
    @Bindable var model: ViewerModel
    let keyboard: Bool
    var showKeyboard: () -> Void
    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let height = geo.size.height
            let large = width >= 540
            let showKeys = keyboard && height >= 246
            let compactPad = width < 210 && !showKeys
            let side = large ? max(12, width * 0.052) : 7
            let keyboardHeight = max(156, min(large ? 278 : 255, height * 0.62))
            VStack(spacing: large ? 10 : 8) {
                if showKeys {
                    MacKeys(model: model, large: large)
                        .frame(height: keyboardHeight)
                        .padding(.horizontal, side)
                        .background {
                            if large {
                                HStack { Grille(); Spacer(); Grille() }.padding(.horizontal, 9)
                            }
                        }
                } else if height > 156 {
                    let columns: CGFloat = width >= 156 ? 3 : 2
                    let keyWidth = (width - 12 - (columns - 1) * 6) / columns
                    Shortcuts(model: model, keyboard: compactPad ? nil : showKeyboard,
                              keyWidth: compactPad ? keyWidth : 44)
                        .padding(.horizontal, compactPad ? 6 : 12)
                }
                HStack(spacing: 12) {
                    if large && showKeys {
                        ShortcutWing(model: model, left: true)
                        Spacer(minLength: 0)
                    }
                    Trackpad(model: model, legend: !showKeys, compact: compactPad)
                        .frame(maxWidth: large && showKeys ? width * 0.5 : .infinity)
                    if large && showKeys {
                        Spacer(minLength: 0)
                        ShortcutWing(model: model, left: false)
                    }
                }
                .padding(.horizontal, compactPad ? 6 : large ? 22 : 14)
            }
            .padding(.vertical, compactPad ? 6 : 12)
            .frame(width: width, height: height)
            .background {
                if compactPad {
                    Color.night
                } else {
                    LinearGradient(colors: [Color(white: 0.225), Color(white: 0.16), Color(white: 0.22)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                        .overlay(alignment: .top) { Rectangle().fill(.white.opacity(0.18)).frame(height: 1) }
                }
            }
        }
        .disabled(!model.actualControl)
        .opacity(model.controlAvailable || model.phase == .connecting ? 1 : 0.45)
    }
}

private struct Grille: View {
    var body: some View {
        Canvas { context, size in
            for x in stride(from: 2.0, to: size.width, by: 3.4) {
                for y in stride(from: 8.0, to: size.height - 8, by: 3.4) {
                    context.fill(Path(ellipseIn: .init(x: x, y: y, width: 1.5, height: 1.5)), with: .color(.black.opacity(0.72)))
                }
            }
        }.frame(width: 14).accessibilityHidden(true)
    }
}

private struct Slot {
    var text: String
    var key: Key?
    var modifier: Modifiers?
    var units: CGFloat
    var access: String
    init(_ text: String, _ key: Key? = nil, _ units: CGFloat = 1, _ access: String? = nil, mod: Modifiers? = nil) {
        self.text = text
        self.key = key
        self.modifier = mod
        self.units = units
        self.access = access ?? text
    }
}

private struct MacKeys: View {
    let model: ViewerModel
    let large: Bool
    private func chars(_ row: String) -> [Slot] { row.map { Slot(String($0).uppercased(), .character(String($0))) } }
    private var rows: [[Slot]] {
        let shift = Slot("⇧", nil, 1.55, "Shift", mod: .shift)
        let command = Slot("⌘", nil, 1.25, "Command", mod: .command)
        let option = Slot("⌥", nil, 1, "Option", mod: .option)
        let ctrl = Slot("⌃", nil, 1, "Control", mod: .control)
        let delete = Slot("⌫", .backspace, 1.45, "Delete")
        let tab = Slot("⇥", .tab, 1.3, "Tab")
        let enter = Slot("⏎", .enter, 1.7, "Return")
        let escape = Slot("esc", .escape, 1.25, "Escape")
        let arrows = [Slot("←", .left, 1, "Left"), Slot("↑", .up, 1, "Up"), Slot("↓", .down, 1, "Down"), Slot("→", .right, 1, "Right")]
        if large {
            return [
                [escape] + chars("1234567890-=") + [delete],
                [tab] + chars("qwertyuiop[]\\"),
                [Slot("`", .character("`"), 1.2)] + chars("asdfghjkl;'") + [enter],
                [shift] + chars("zxcvbnm,./") + [Slot("⇧", nil, 2.55, "Shift", mod: .shift)],
                [ctrl, option, command, Slot("space", .space, 5.45), command, option] + arrows
            ]
        }
        return [
            chars("1234567890"),
            chars("qwertyuiop"),
            chars("asdfghjkl"),
            [shift] + chars("zxcvbnm") + [delete],
            [ctrl, option, command, Slot("space", .space, 3.9), Slot(".", .character(".")), enter]
        ]
    }

    var body: some View {
        GeometryReader { geo in
            let gap: CGFloat = large ? 5 : 4
            let rows = rows
            let height = max(22, (geo.size.height - CGFloat(rows.count - 1) * gap) / CGFloat(rows.count))
            VStack(spacing: gap) {
                ForEach(rows.indices, id: \.self) { index in
                    let row = rows[index]
                    let inset: CGFloat = !large && index == 2 ? 15 : 0
                    let units = row.reduce(0) { $0 + $1.units }
                    let unit = (geo.size.width - inset * 2 - gap * CGFloat(row.count - 1)) / units
                    HStack(spacing: gap) {
                        ForEach(row.indices, id: \.self) { i in
                            let slot = row[i]
                            let selected = slot.modifier.map { model.modifiers.contains($0) } ?? false
                            Button {
                                if let flag = slot.modifier { model.modifiers.formSymmetricDifference(flag) }
                                if let key = slot.key { model.key(key) }
                            } label: {
                                Text(slot.text).minimumScaleFactor(0.72)
                                    .font(.system(size: slot.text.count > 1 ? 12 : min(18, height * 0.45), weight: .medium))
                                    .frame(width: max(1, unit * slot.units), height: height).contentShape(.rect)
                            }
                            .accessibilityLabel(slot.access).accessibilityAddTraits(selected ? .isSelected : [])
                            .buttonStyle(Keycap(active: selected))
                        }
                    }.frame(width: geo.size.width)
                }
            }
        }
        .sensoryFeedback(.selection, trigger: model.modifiers)
    }
}

private struct Keycap: ButtonStyle {
    var active = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(active ? Color.night : .white)
            .background {
                RoundedRectangle(cornerRadius: 6)
                    .fill(active ? Color.signal : configuration.isPressed ? Color(white: 0.29) : Color(white: 0.072))
                    .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.white.opacity(0.115)) }
                    .shadow(color: .black.opacity(0.84), radius: 0.6, y: configuration.isPressed ? 0 : 1.7)
            }.offset(y: configuration.isPressed ? 1.3 : 0)
    }
}

private struct Trackpad: View {
    let model: ViewerModel
    let legend: Bool
    let compact: Bool
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 13)
                .fill(LinearGradient(colors: compact ? [.white.opacity(0.11), .white.opacity(0.055)]
                                                    : [Color(white: 0.225), Color(white: 0.255)],
                                     startPoint: .top, endPoint: .bottom))
                .overlay {
                    RoundedRectangle(cornerRadius: 13)
                        .strokeBorder(compact ? .white.opacity(0.15) : .black.opacity(0.58), lineWidth: 1)
                }
                .shadow(color: .white.opacity(0.15), radius: 0, y: 1)
            if legend {
                ViewThatFits(in: .vertical) {
                    VStack(spacing: 10) {
                        Image(systemName: "hand.draw").font(.system(size: compact ? 23 : 28, weight: .light))
                        Text("Trackpad").font(compact ? .subheadline.weight(.medium) : .headline)
                        if !compact { Text("Tap to click  ·  Two fingers to scroll").font(.caption) }
                    }.foregroundStyle(.white.opacity(0.65))
                    Text("Trackpad").font(.caption).foregroundStyle(.white.opacity(0.65))
                    Color.clear
                }
            }
            PointerSurface(model: model).clipShape(.rect(cornerRadius: 13))
        }
    }
}

private struct ShortcutWing: View {
    let model: ViewerModel
    let left: Bool
    var body: some View {
        VStack(spacing: 6) {
            wing(left ? "⌘ C" : "⌘ ⇥", label: left ? "Copy" : "Switch app", key: left ? .character("c") : .tab)
            wing(left ? "⌘ V" : "⌘ ␣", label: left ? "Paste" : "Spotlight", key: left ? .character("v") : .space)
        }
        .frame(maxWidth: 105)
    }
    private func wing(_ text: String, label: String, key: Key) -> some View {
        Button { model.key(key, flags: .command) } label: {
            Text(text).font(.system(size: 14, weight: .medium)).frame(maxWidth: .infinity, maxHeight: 42).contentShape(.rect)
        }.buttonStyle(Keycap()).accessibilityLabel(label)
    }
}

struct Shortcuts: View {
    let model: ViewerModel
    var keyboard: (() -> Void)?
    var keyWidth: CGFloat = 44
    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                if let keyboard {
                    Button(action: keyboard) { Image(systemName: "keyboard").frame(width: 50, height: 39) }
                        .buttonStyle(Keycap()).accessibilityLabel("Show keyboard")
                }
                special("esc", .escape, "Escape")
                special("⇥", .tab, "Tab")
                modifier("⌘", .command, "Command")
                modifier("⌥", .option, "Option")
                modifier("⌃", .control, "Control")
                modifier("⇧", .shift, "Shift")
                special("←", .left, "Left")
                special("↑", .up, "Up")
                special("↓", .down, "Down")
                special("→", .right, "Right")
                special("⌫", .backspace, "Delete")
                special("⏎", .enter, "Return")
            }.padding(.vertical, 2)
        }.scrollIndicators(.hidden).fixedSize(horizontal: false, vertical: true)
    }
    private func special(_ text: String, _ key: Key, _ label: String) -> some View {
        Button { model.key(key) } label: { Text(text).font(.body).frame(width: keyWidth, height: 39) }
            .buttonStyle(Keycap()).accessibilityLabel(label)
    }
    private func modifier(_ text: String, _ flag: Modifiers, _ label: String) -> some View {
        Button { model.modifiers.formSymmetricDifference(flag) } label: { Text(text).font(.body).frame(width: keyWidth, height: 39) }
            .buttonStyle(Keycap(active: model.modifiers.contains(flag))).accessibilityLabel(label)
            .accessibilityAddTraits(model.modifiers.contains(flag) ? .isSelected : [])
    }
}
