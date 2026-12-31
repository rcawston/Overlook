import AppKit
import Carbon

/// AppKit's local monitor sees keys from every window, including Sparkle and its dialogs.
@MainActor
final class ViewerKeyboardFocus {
    private let viewers = NSHashTable<NSWindow>.weakObjects()

    func register(_ window: NSWindow) {
        viewers.add(window)
    }

    func accepts(eventWindow: NSWindow?, keyWindow: NSWindow?) -> Bool {
        guard let keyWindow, viewers.contains(keyWindow) else { return false }
        // Modifier events can lack a window. An explicit target must match the focused viewer.
        return eventWindow == nil || eventWindow === keyWindow
    }
}

/// Only active between a click on the live video and release. Ordinary typing stays
/// in AppKit's local monitor. Modified shortcuts have to arrive before macOS hotkeys.
@MainActor
final class ExclusiveKeyboard {
    private weak var window: NSWindow?
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private let receive: (NSEvent) -> Void
    private let release: () -> Void

    init(window: NSWindow, receive: @escaping (NSEvent) -> Void, release: @escaping () -> Void) {
        self.window = window
        self.receive = receive
        self.release = release
    }

    nonisolated static func canControl(connected: Bool, connecting: Bool, stalled: Bool,
                                       viewOnly: Bool, inputReady: Bool) -> Bool {
        connected && !connecting && !stalled && !viewOnly && inputReady
    }

    var hasFocus: Bool {
        Self.hasFocus(in: window)
    }

    static func hasFocus(in window: NSWindow?) -> Bool {
        guard let window else { return false }
        return NSApp.isActive && NSApp.keyWindow === window && window.isKeyWindow && window.isVisible &&
            window.attachedSheet == nil && NSApp.modalWindow == nil
    }

    func start() -> Bool {
        guard hasFocus, AXIsProcessTrusted() else { return false }
        let mask: CGEventMask = (1 << CGEventType.keyDown.rawValue) |
            (1 << CGEventType.keyUp.rawValue) | (1 << CGEventType.flagsChanged.rawValue)
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: mask, callback: { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                // The only source for this port is on the main run loop.
                return MainActor.assumeIsolated {
                    let owner = Unmanaged<ExclusiveKeyboard>.fromOpaque(context).takeUnretainedValue()
                    return owner.consume(type, event) ? nil : Unmanaged.passUnretained(event)
                }
            }, userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return false }
        guard let source = CFMachPortCreateRunLoopSource(nil, port, 0) else {
            CFMachPortInvalidate(port)
            return false
        }
        tap = port
        self.source = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        return true
    }

    private func consume(_ type: CGEventType, _ event: CGEvent) -> Bool {
        guard type != .tapDisabledByTimeout, type != .tapDisabledByUserInput, hasFocus else {
            release()
            return false
        }
        // Capture modifiers in the same stream as their shortcuts, in press order.
        // Unmodified key releases pass through the local monitor even if the user
        // has already released Command before letting go of the other key.
        guard Self.needsEarlyDelivery(type, flags: event.flags),
              let key = NSEvent(cgEvent: event) else { return false }
        receive(key)
        return true
    }

    nonisolated static func needsEarlyDelivery(_ type: CGEventType, flags: CGEventFlags) -> Bool {
        type == .flagsChanged || !flags.intersection([.maskCommand, .maskControl, .maskAlternate]).isEmpty
    }

    func stop() {
        if let tap { CFMachPortInvalidate(tap) }
        if let source { CFRunLoopSourceInvalidate(source) }
        source = nil
        tap = nil
    }

    deinit {
        if let tap { CFMachPortInvalidate(tap) }
        if let source { CFRunLoopSourceInvalidate(source) }
    }
}

/// Keep the key-down, repeats, and key-up of an explicitly local action together.
struct ClipboardShortcutCapture {
    private var consumedKeys: Set<UInt16> = []
    private var suspendedModifiers: [UInt16] = []

    enum Action: Equatable {
        case forward
        case consume
        case paste(release: [UInt16])
        case cancelPaste
        case selectText
    }

    static func modifier(for code: UInt16) -> NSEvent.ModifierFlags? {
        switch Int(code) {
        case kVK_Command, kVK_RightCommand: return .command
        case kVK_Shift, kVK_RightShift: return .shift
        case kVK_Option, kVK_RightOption: return .option
        case kVK_Control, kVK_RightControl: return .control
        default: return nil
        }
    }

    mutating func action(type: NSEvent.EventType, keyCode: UInt16, flags: NSEvent.ModifierFlags,
                         isRepeat: Bool, held: [UInt16], shortcuts: RemoteKeyboardShortcuts,
                         isPasting: Bool = false) -> Action {
        if type == .flagsChanged, let index = suspendedModifiers.firstIndex(of: keyCode) {
            suspendedModifiers.remove(at: index)
            return .consume
        }
        if type == .keyUp { return consumedKeys.remove(keyCode) != nil ? .consume : .forward }
        guard type == .keyDown else { return .forward }
        if isRepeat { return consumedKeys.contains(keyCode) ? .consume : .forward }
        consumedKeys.remove(keyCode)
        if isPasting, keyCode == UInt16(kVK_Escape),
           flags.intersection([.command, .shift, .option, .control, .function]).isEmpty {
            // Swallow repeats and the matching release even after the task has stopped.
            if !held.contains(keyCode) { consumedKeys.insert(keyCode) }
            return .cancelPaste
        }
        guard !held.contains(keyCode), let action = shortcuts.action(forKeyCode: keyCode, modifiers: flags),
              action.isClipboardAction else { return .forward }
        consumedKeys.insert(keyCode)
        if action == .copyScreenText { return .selectText }
        let modifiers = held.filter { Self.modifier(for: $0) != nil }
        suspendedModifiers.append(contentsOf: modifiers)
        return .paste(release: Array(modifiers.reversed()))
    }

    /// Reassert modifiers still physically pressed when another key or click goes remote.
    mutating func resumeModifiers(flags: NSEvent.ModifierFlags) -> [UInt16] {
        defer { suspendedModifiers.removeAll() }
        return suspendedModifiers.filter { code in
            guard let flag = Self.modifier(for: code) else { return false }
            return flags.contains(flag)
        }
    }
}

/// A physical shortcut, independent of the current keyboard layout.
enum KeyboardRelease: String, CaseIterable, Identifiable {
    case controlShiftEscape
    case controlOptionEscape
    case commandShiftEscape

    static let preferenceKey = "overlook.releaseKey"

    static func selected(in defaults: UserDefaults) -> Self {
        defaults.string(forKey: preferenceKey).flatMap(Self.init(rawValue:)) ?? .controlShiftEscape
    }

    var id: String { rawValue }
    var shortcut: RemoteKeyboardShortcut {
        let flags: NSEvent.ModifierFlags
        switch self {
        case .controlOptionEscape: flags = [.control, .option]
        case .controlShiftEscape: flags = [.control, .shift]
        case .commandShiftEscape: flags = [.command, .shift]
        }
        return RemoteKeyboardShortcut(keyCode: UInt16(kVK_Escape), modifiers: flags)
    }

    var label: String { shortcut.displayString.replacingOccurrences(of: "⎋", with: "Esc") }

    var keyNames: String {
        let names: [(NSEvent.ModifierFlags, String)] = [(.control, "Control"), (.option, "Option"),
                                                        (.shift, "Shift"), (.command, "Command")]
        return (names.compactMap { shortcut.modifiers.contains($0.0) ? $0.1 : nil } + ["Escape"])
            .joined(separator: " + ")
    }

    enum Action: Equatable {
        case release
        case send(Bool)
        case ignore
    }

    func action(type: NSEvent.EventType, keyCode: UInt16, flags: NSEvent.ModifierFlags,
                wasHeld: Bool) -> Action {
        switch type {
        case .keyDown:
            return shortcut.matches(keyCode: keyCode, modifiers: flags) ? .release : .send(true)
        case .keyUp:
            return .send(false)
        case .flagsChanged:
            // Each physical side has its own transition even if both share a flag.
            let flag: NSEvent.ModifierFlags
            switch Int(keyCode) {
            case kVK_Command, kVK_RightCommand: flag = .command
            case kVK_Shift, kVK_RightShift: flag = .shift
            case kVK_Option, kVK_RightOption: flag = .option
            case kVK_Control, kVK_RightControl: flag = .control
            case kVK_CapsLock: return .send(flags.contains(.capsLock))
            default: return .ignore
            }
            return .send(flags.contains(flag) && !wasHeld)
        default:
            return .ignore
        }
    }
}
