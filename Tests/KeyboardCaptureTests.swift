import AppKit
import Carbon

/// Uses synthetic key codes only. No event tap, permissions or connected KVM required.
@main
struct KeyboardCaptureTests {
    static func testExclusivePaste() {
        let v = UInt16(kVK_ANSI_V)
        let chord: NSEvent.ModifierFlags = [.command, .shift]
        var shortcut = ExclusivePasteShortcut()
        func route(_ type: NSEvent.EventType, _ flags: NSEvent.ModifierFlags, key: UInt16 = UInt16(kVK_ANSI_V),
                   repeated: Bool = false, held: [UInt16] = []) -> ExclusivePasteShortcut.Action {
            shortcut.action(type: type, keyCode: key, flags: flags, isRepeat: repeated, held: held)
        }

        for flags: NSEvent.ModifierFlags in [[], .command, .shift, [.command, .option, .shift],
                                            [.control, .command, .shift], [.command, .shift, .function]] {
            precondition(route(.keyDown, flags) == .forward)
        }
        precondition(route(.keyDown, chord, key: UInt16(kVK_ANSI_C)) == .forward)
        precondition(route(.keyDown, chord, key: UInt16(kVK_Escape)) == .forward)
        precondition(route(.keyDown, chord, repeated: true, held: [v]) == .forward)
        precondition(route(.keyUp, []) == .forward)
        for command in [UInt16(kVK_Command), UInt16(kVK_RightCommand)] {
            for shift in [UInt16(kVK_Shift), UInt16(kVK_RightShift)] {
                precondition(route(.keyDown, chord.union(.capsLock), held: [command, shift]) ==
                             .paste(release: [shift, command]))
                precondition(route(.keyDown, chord, repeated: true) == .consume)
                precondition(route(.flagsChanged, .shift, key: command) == .consume)
                precondition(route(.flagsChanged, [], key: shift) == .consume)
                precondition(route(.keyDown, [], repeated: true) == .consume)
                precondition(route(.keyUp, []) == .consume)
                precondition(shortcut.resumeModifiers(flags: []) == [])
                precondition(route(.keyDown, [], key: v) == .forward)

                // Two deliberate pastes with modifiers held, followed by ordinary ⌘V.
                precondition(route(.keyDown, chord, held: [shift, command]) == .paste(release: [command, shift]))
                precondition(route(.keyUp, chord) == .consume)
                precondition(route(.keyDown, chord) == .paste(release: []))
                precondition(route(.keyUp, chord) == .consume)
                precondition(route(.flagsChanged, .command, key: shift) == .consume)
                precondition(route(.keyDown, .command) == .forward)
                precondition(shortcut.resumeModifiers(flags: .command) == [command])
                precondition(shortcut.resumeModifiers(flags: .command) == [])
            }
        }
        // A new grab never inherits consumed keys or pending modifiers.
        precondition(route(.keyDown, chord, held: [UInt16(kVK_Command)]) == .paste(release: [UInt16(kVK_Command)]))
        shortcut = ExclusivePasteShortcut()
        precondition(route(.keyUp, []) == .forward)
        precondition(shortcut.resumeModifiers(flags: .command) == [])
        precondition(RemoteKeyboardAction.paste.defaultShortcut?.matches(keyCode: v, modifiers: .command) == true)
    }

    static func main() {
        testExclusivePaste()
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
        print("Keyboard routing, local and remote paste, release shortcuts and all 32 connection states passed.")
    }
}
