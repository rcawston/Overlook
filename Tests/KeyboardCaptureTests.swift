import AppKit
import Carbon

/// Uses synthetic key codes only. No event tap, permissions or connected KVM required.
@main
struct KeyboardCaptureTests {
    static func testClipboard() {
        let suite = "Overlook.ClipboardTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = "Demo-PC:443", second = "demo-pc:8443"
        var bindings = RemoteKeyboardShortcuts.load(for: first, from: defaults)
        var capture = ClipboardShortcutCapture()
        let c = UInt16(kVK_ANSI_C), v = UInt16(kVK_ANSI_V), o = UInt16(kVK_ANSI_O)
        let chord: NSEvent.ModifierFlags = [.shift, .command]
        func route(_ type: NSEvent.EventType, _ flags: NSEvent.ModifierFlags,
                   key: UInt16 = UInt16(kVK_ANSI_V), repeated: Bool = false,
                   held: [UInt16] = []) -> ClipboardShortcutCapture.Action {
            capture.action(type: type, keyCode: key, flags: flags, isRepeat: repeated, held: held, shortcuts: bindings)
        }
        let escape = UInt16(kVK_Escape)
        func escapeAction(_ type: NSEvent.EventType, _ flags: NSEvent.ModifierFlags = [],
                          pasting: Bool, repeated: Bool = false) -> ClipboardShortcutCapture.Action {
            capture.action(type: type, keyCode: escape, flags: flags, isRepeat: repeated,
                           held: [], shortcuts: bindings, isPasting: pasting)
        }
        precondition(escapeAction(.keyDown, pasting: false) == .forward)
        precondition(escapeAction(.keyDown, [.control, .shift], pasting: true) == .forward)
        precondition(escapeAction(.keyDown, pasting: true) == .cancelPaste)
        precondition(escapeAction(.keyDown, pasting: false, repeated: true) == .consume)
        precondition(escapeAction(.keyUp, pasting: false) == .consume)
        precondition(escapeAction(.keyDown, pasting: false) == .forward)
        for key in [c, v] {
            for flags: NSEvent.ModifierFlags in [.command, .control, [.control, .shift], [.control, .command]] {
                precondition(bindings.action(forKeyCode: key, modifiers: flags) == nil)
                precondition(route(.keyDown, flags, key: key) == .forward)
                precondition(route(.keyDown, flags, key: key, repeated: true, held: [key]) == .forward)
                precondition(route(.keyUp, [], key: key) == .forward)
            }
        }
        for flags: NSEvent.ModifierFlags in [[.command, .shift, .function], [.command, .control, .shift],
                                              [.command, .option, .shift], [], .shift] {
            precondition(route(.keyDown, flags) == .forward)
        }
        precondition(route(.keyDown, chord, key: c) == .forward)
        precondition(route(.keyDown, chord, key: o) == .forward)
        precondition(route(.keyDown, chord, held: [v]) == .forward)
        for command in [UInt16(kVK_Command), UInt16(kVK_RightCommand)] {
            for shift in [UInt16(kVK_Shift), UInt16(kVK_RightShift)] {
                precondition(route(.keyDown, chord.union(.capsLock), held: [command, shift]) == .paste(release: [shift, command]))
                precondition(route(.keyDown, chord, repeated: true) == .consume)
                precondition(route(.flagsChanged, .shift, key: command) == .consume)
                precondition(route(.flagsChanged, [], key: shift) == .consume)
                precondition(route(.keyUp, []) == .consume)
                precondition(capture.resumeModifiers(flags: []) == [])
                precondition(route(.keyDown, chord, held: [shift, command]) == .paste(release: [command, shift]))
                precondition(route(.keyUp, chord) == .consume)
                precondition(route(.keyDown, chord) == .paste(release: []))
                precondition(route(.keyUp, chord) == .consume)
                precondition(route(.flagsChanged, .command, key: shift) == .consume)
                precondition(route(.keyDown, .command) == .forward)
                precondition(capture.resumeModifiers(flags: .command) == [command])
            }
        }
        func save(_ shortcut: RemoteKeyboardShortcut?, _ action: RemoteKeyboardAction, _ connection: String?) -> String? {
            RemoteKeyboardShortcuts.save(shortcut, for: action, connection: connection, in: defaults)
        }
        let custom = RemoteKeyboardShortcut(keyCode: o, modifiers: [.control, .option])
        let drop = RemoteKeyboardShortcut(keyCode: v, modifiers: .command)
        let otherOCR = RemoteKeyboardShortcut(keyCode: o, modifiers: [.command, .option])
        precondition(save(custom, .paste, nil) != nil)
        precondition(save(drop, .paste, first) != nil)
        precondition(save(KeyboardRelease.controlShiftEscape.shortcut, .paste, first) != nil)
        precondition(save(custom, .paste, first) == nil)
        precondition(save(custom, .copyScreenText, first) != nil)
        precondition(save(custom, .insert, second) != nil)
        precondition(save(otherOCR, .copyScreenText, first) == nil)
        bindings = .load(for: "DEMO-PC:443", from: defaults)
        precondition(bindings[.paste] == custom && bindings[.copyScreenText] == otherOCR)
        precondition(route(.keyDown, chord) == .forward)
        for control in [UInt16(kVK_Control), UInt16(kVK_RightControl)] {
            for option in [UInt16(kVK_Option), UInt16(kVK_RightOption)] {
                precondition(route(.keyDown, [.control, .option], key: o, held: [control, option]) == .paste(release: [option, control]))
                precondition(route(.keyUp, [], key: o) == .consume)
                precondition(capture.resumeModifiers(flags: [.option, .control]) == [control, option])
            }
        }
        precondition(route(.keyDown, [.command, .option], key: o) == .selectText)
        precondition(route(.keyDown, [.command, .option], key: o, repeated: true) == .consume)
        precondition(route(.keyUp, [], key: o) == .consume)
        precondition(save(nil, .paste, first) == nil && save(nil, .copyScreenText, first) == nil)
        bindings = .load(for: first, from: defaults)
        precondition(bindings[.paste] == nil && bindings[.copyScreenText] == nil)
        precondition(route(.keyDown, chord) == .forward)
        let defaultPaste = RemoteKeyboardAction.paste.defaultShortcut!
        precondition(save(defaultPaste, .insert, first) != nil)
        let insert = RemoteKeyboardShortcut(keyCode: UInt16(kVK_ANSI_I), modifiers: [.control, .option])
        precondition(save(insert, .insert, first) == nil)
        precondition(RemoteKeyboardShortcuts.load(for: second, from: defaults)[.insert] == insert)
        precondition(RemoteKeyboardShortcuts.load(for: second, from: defaults)[.paste] == defaultPaste)

        // Old preferences include an explicit null as well as an absent entry.
        for legacy: RemoteKeyboardShortcut? in [drop, custom, nil] {
            let old: [String: RemoteKeyboardShortcut?] = ["paste": legacy]
            defaults.set(try! JSONEncoder().encode(old), forKey: "overlook.remoteKeyboardShortcuts")
            precondition(RemoteKeyboardShortcuts.load(for: second, from: defaults)[.paste] == (legacy == drop ? defaultPaste : legacy))
            precondition(RemoteKeyboardShortcuts.load(for: first, from: defaults)[.paste] == nil)
        }
        precondition(save(defaultPaste, .paste, second) == nil)
        precondition(RemoteKeyboardShortcuts.load(for: second, from: defaults)[.paste] == defaultPaste)
    }

    static func main() {
        testClipboard()
        let suite = "Overlook.ReleaseKeyTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        precondition(KeyboardRelease.selected(in: defaults) == .controlShiftEscape)
        defaults.set("unrecognized", forKey: KeyboardRelease.preferenceKey)
        precondition(KeyboardRelease.selected(in: defaults) == .controlShiftEscape)
        for choice in KeyboardRelease.allCases {
            defaults.set(choice.rawValue, forKey: KeyboardRelease.preferenceKey)
            precondition(KeyboardRelease.selected(in: defaults) == choice)
        }
        precondition(KeyboardRelease.controlShiftEscape.label == "⌃⇧Esc")
        precondition(KeyboardRelease.controlShiftEscape.keyNames == "Control + Shift + Escape")
        precondition(KeyboardRelease.controlOptionEscape.keyNames == "Control + Option + Escape")
        precondition(KeyboardRelease.commandShiftEscape.keyNames == "Shift + Command + Escape")
        let binding = KeyboardRelease.controlOptionEscape
        func check(_ type: NSEvent.EventType, _ code: Int, _ flags: NSEvent.ModifierFlags,
                   held: Bool = false, _ expected: KeyboardRelease.Action, line: UInt = #line) {
            let actual = binding.action(type: type, keyCode: UInt16(code), flags: flags, wasHeld: held)
            precondition(actual == expected, "Line \(line) expected \(expected), got \(actual)")
        }

        for key in [kVK_Command, kVK_RightCommand] {
            check(.flagsChanged, key, .command, .send(true))
            check(.keyDown, kVK_Space, .command, .send(true))
            check(.keyUp, kVK_Space, .command, held: true, .send(false))
            check(.flagsChanged, key, [], held: true, .send(false))
        }
        // Releasing one side while the other Command key remains down.
        check(.flagsChanged, kVK_RightCommand, .command, held: true, .send(false))
        for code in [kVK_Tab, kVK_ANSI_C, kVK_ANSI_V, kVK_ANSI_Q, kVK_ANSI_W] {
            check(.keyDown, code, .command, .send(true))
            check(.keyUp, code, [], held: true, .send(false))
        }
        check(.keyDown, kVK_ANSI_M, [.shift, .command], .send(true))
        check(.keyDown, kVK_ANSI_C, [.control, .command], .send(true))
        check(.keyDown, kVK_LeftArrow, [.control, .numericPad, .function], .send(true))
        check(.keyDown, kVK_RightArrow, .control, .send(true))
        check(.keyDown, kVK_Escape, [], .send(true))
        check(.keyDown, kVK_Escape, [.control, .option, .shift], .send(true))
        check(.keyDown, kVK_Escape, [.control, .option, .capsLock], .release)
        check(.keyDown, kVK_ANSI_A, [.control, .option], .send(true))
        check(.keyUp, kVK_Escape, [.control, .option], .send(false))
        check(.flagsChanged, kVK_Function, .function, .ignore)
        for choice in KeyboardRelease.allCases {
            for other in KeyboardRelease.allCases {
                let action = choice.action(type: .keyDown, keyCode: UInt16(kVK_Escape),
                                           flags: other.shortcut.modifiers, wasHeld: false)
                precondition(action == (choice == other ? .release : .send(true)))
            }
        }
        precondition(binding.label == "⌃⌥Esc")
        precondition(ExclusiveKeyboard.needsEarlyDelivery(.flagsChanged, flags: []))
        for modifier: CGEventFlags in [.maskCommand, .maskControl, .maskAlternate] {
            precondition(ExclusiveKeyboard.needsEarlyDelivery(.keyDown, flags: modifier))
            precondition(ExclusiveKeyboard.needsEarlyDelivery(.keyUp, flags: modifier))
        }
        precondition(!ExclusiveKeyboard.needsEarlyDelivery(.keyDown, flags: []))
        precondition(!ExclusiveKeyboard.needsEarlyDelivery(.keyDown, flags: .maskShift))
        precondition(!ExclusiveKeyboard.needsEarlyDelivery(.keyUp, flags: []))
        for bits in 0..<32 {
            let eligible = ExclusiveKeyboard.canControl(
                connected: bits & 1 != 0, connecting: bits & 2 != 0, stalled: bits & 4 != 0,
                viewOnly: bits & 8 != 0, inputReady: bits & 16 != 0
            )
            precondition(eligible == (bits == 17))
        }
        print("Native clipboard forwarding, scoped transfer shortcuts, legacy preferences, key releases and all 32 connection states passed.")
    }
}
