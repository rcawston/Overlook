import AppKit
import Carbon

/// Actions that send keys to the remote computer from a local shortcut while keyboard
/// capture is active, for keys a Mac keyboard cannot produce or that macOS intercepts.
enum RemoteKeyboardAction: String, CaseIterable, Identifiable {
    case insert
    case ctrlAltDelete
    case paste
    case copyScreenText

    var id: String { rawValue }

    var title: String {
        switch self {
        case .insert: return "Insert"
        case .ctrlAltDelete: return "Ctrl+Alt+Delete"
        case .paste: return "Type Mac Clipboard on Remote"
        case .copyScreenText: return "Copy Screen Text to Mac…"
        }
    }

    /// Only paste is enabled by default. Insert and Ctrl+Alt+Delete have no default, so no
    /// combination that already reaches the remote (such as ⌘= for zoom) is taken away.
    var defaultShortcut: RemoteKeyboardShortcut? {
        switch self {
        case .insert, .ctrlAltDelete, .copyScreenText:
            return nil
        case .paste:
            return RemoteKeyboardShortcut(keyCode: UInt16(kVK_ANSI_V), modifiers: [.command, .shift])
        }
    }

    var isClipboardAction: Bool { self == .paste || self == .copyScreenText }

    /// HID key names pressed in this order and released in reverse. Empty for paste, which
    /// types the clipboard through the device's text API instead.
    var remoteKeys: [String] {
        switch self {
        case .insert: return ["Insert"]
        case .ctrlAltDelete: return ["ControlLeft", "AltLeft", "Delete"]
        case .paste, .copyScreenText: return []
        }
    }
}

/// A local shortcut: a physical key (layout independent) plus the exact modifiers.
struct RemoteKeyboardShortcut: Codable, Hashable {
    static let relevantModifiers: NSEvent.ModifierFlags = [.control, .option, .shift, .command]

    let keyCode: UInt16
    private let modifierFlags: UInt

    init(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) {
        self.keyCode = keyCode
        self.modifierFlags = modifiers.intersection(Self.relevantModifiers).rawValue
    }

    var modifiers: NSEvent.ModifierFlags {
        NSEvent.ModifierFlags(rawValue: modifierFlags).intersection(Self.relevantModifiers)
    }

    func matches(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> Bool {
        self.keyCode == keyCode && self.modifiers == modifiers.intersection(Self.relevantModifiers)
    }

    var displayString: String {
        var result = ""
        if modifiers.contains(.control) { result += "⌃" }
        if modifiers.contains(.option) { result += "⌥" }
        if modifiers.contains(.shift) { result += "⇧" }
        if modifiers.contains(.command) { result += "⌘" }
        return result + Self.keyName(for: keyCode)
    }

    static func isModifierKey(_ keyCode: UInt16) -> Bool {
        switch Int(keyCode) {
        case kVK_Command, kVK_RightCommand, kVK_Shift, kVK_RightShift, kVK_Option, kVK_RightOption,
             kVK_Control, kVK_RightControl, kVK_CapsLock, kVK_Function:
            return true
        default:
            return false
        }
    }

    /// The key's label on the current keyboard layout, e.g. `´` or `=` for the same key.
    static func keyName(for keyCode: UInt16) -> String {
        switch Int(keyCode) {
        case kVK_Delete: return "⌫"
        case kVK_ForwardDelete: return "⌦"
        case kVK_Return: return "↩"
        case kVK_ANSI_KeypadEnter: return "⌤"
        case kVK_Tab: return "⇥"
        case kVK_Space: return "Space"
        case kVK_Escape: return "⎋"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        case kVK_DownArrow: return "↓"
        case kVK_UpArrow: return "↑"
        case kVK_Home: return "↖"
        case kVK_End: return "↘"
        case kVK_PageUp: return "⇞"
        case kVK_PageDown: return "⇟"
        case kVK_Help: return "Help"
        case kVK_F1: return "F1"
        case kVK_F2: return "F2"
        case kVK_F3: return "F3"
        case kVK_F4: return "F4"
        case kVK_F5: return "F5"
        case kVK_F6: return "F6"
        case kVK_F7: return "F7"
        case kVK_F8: return "F8"
        case kVK_F9: return "F9"
        case kVK_F10: return "F10"
        case kVK_F11: return "F11"
        case kVK_F12: return "F12"
        case kVK_F13: return "F13"
        case kVK_F14: return "F14"
        case kVK_F15: return "F15"
        case kVK_F16: return "F16"
        case kVK_F17: return "F17"
        case kVK_F18: return "F18"
        case kVK_F19: return "F19"
        case kVK_F20: return "F20"
        default:
            break
        }
        if let character = layoutCharacter(for: keyCode), !character.isEmpty {
            return character.uppercased()
        }
        return "Key \(keyCode)"
    }

    private static func layoutCharacter(for keyCode: UInt16) -> String? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue()
                ?? TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let layoutPointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else {
            return nil
        }
        let layoutData = Unmanaged<CFData>.fromOpaque(layoutPointer).takeUnretainedValue() as Data
        return layoutData.withUnsafeBytes { buffer -> String? in
            guard let layout = buffer.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return nil }
            var deadKeyState: UInt32 = 0
            let maxLength = 4
            var length = 0
            var characters = [UniChar](repeating: 0, count: maxLength)
            let status = UCKeyTranslate(
                layout,
                keyCode,
                UInt16(kUCKeyActionDisplay),
                0,
                UInt32(LMGetKbdType()),
                OptionBits(kUCKeyTranslateNoDeadKeysMask),
                &deadKeyState,
                maxLength,
                &length,
                &characters
            )
            guard status == noErr, length > 0 else { return nil }
            let string = String(utf16CodeUnits: characters, count: length)
            return string.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
        }
    }
}

/// Standard key actions are shared. Clipboard actions belong to a saved host and port.
struct RemoteKeyboardShortcuts: Equatable {
    private static let globalKey = "overlook.remoteKeyboardShortcuts"
    private static let connectionPrefix = "overlook.clipboard.connection.v1."
    private typealias Stored = [String: RemoteKeyboardShortcut?]
    private var overrides: [RemoteKeyboardAction: RemoteKeyboardShortcut?] = [:]

    static func connectionKey(_ address: String) -> String { connectionPrefix + address.lowercased() }

    subscript(action: RemoteKeyboardAction) -> RemoteKeyboardShortcut? {
        if let override = overrides[action] { return override }
        return action.defaultShortcut
    }

    func action(forKeyCode keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> RemoteKeyboardAction? {
        RemoteKeyboardAction.allCases.first {
            // AppKit sets Function on arrows and function keys even when Fn is not pressed.
            (!$0.isClipboardAction || !modifiers.contains(.function) || Self.isFunctionKey(keyCode)) &&
                self[$0]?.matches(keyCode: keyCode, modifiers: modifiers) == true
        }
    }

    private static func isFunctionKey(_ code: UInt16) -> Bool {
        switch Int(code) {
        case kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9,
             kVK_F10, kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17,
             kVK_F18, kVK_F19, kVK_F20, kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow,
             kVK_Home, kVK_End, kVK_PageUp, kVK_PageDown, kVK_ForwardDelete, kVK_Help: return true
        default: return false
        }
    }

    func validationError(for shortcut: RemoteKeyboardShortcut, action: RemoteKeyboardAction) -> String? {
        let modifiers = shortcut.modifiers
        if modifiers.intersection([.command, .control, .option]).isEmpty {
            return "Use Command, Control or Option in the shortcut."
        }
        if !action.isClipboardAction, shortcut == RemoteKeyboardAction.paste.defaultShortcut {
            return "\(shortcut.displayString) is the default Mac clipboard shortcut for new connections."
        }
        if let reason = Self.reservedReason(for: shortcut) {
            return "\(shortcut.displayString) is reserved \(reason)."
        }
        if let other = RemoteKeyboardAction.allCases.first(where: { $0 != action && self[$0] == shortcut }) {
            return "\(shortcut.displayString) is already used for \(other.title)."
        }
        return nil
    }

    private static func reservedReason(for shortcut: RemoteKeyboardShortcut) -> String? {
        let keyCode = Int(shortcut.keyCode)
        let modifiers = shortcut.modifiers
        if [kVK_ANSI_C, kVK_ANSI_V, kVK_ANSI_X].contains(keyCode),
           modifiers == .command || modifiers == .control || modifiers == [.control, .shift] {
            return "for the remote clipboard"
        }
        if keyCode == kVK_ANSI_V, modifiers == [.control, .command] { return "for remote clipboard history" }
        if keyCode == kVK_Escape { return "for Escape or returning control to this Mac" }
        if modifiers == .command, [kVK_ANSI_Q, kVK_ANSI_W, kVK_ANSI_Comma, kVK_ANSI_H, kVK_ANSI_M].contains(keyCode) {
            return "by the app"
        }
        if modifiers == [.command, .control], keyCode == kVK_ANSI_C { return "for clean view" }
        if modifiers == [.command, .shift] {
            if keyCode == kVK_ANSI_M || RemoteKeyboardShortcut.keyName(for: shortcut.keyCode) == "M" {
                return "for view-only mode"
            }
            if keyCode == kVK_ANSI_R { return "for scanning devices" }
        }
        return nil
    }

    private static func stored(_ key: String, in defaults: UserDefaults) -> Stored {
        guard let data = defaults.data(forKey: key) else { return [:] }
        return (try? JSONDecoder().decode(Stored.self, from: data)) ?? [:]
    }

    static func load(for connection: String? = nil, from defaults: UserDefaults = .standard) -> Self {
        let global = stored(globalKey, in: defaults)
        let local = connection.map { stored(connectionKey($0), in: defaults) } ?? [:]
        var result = Self()
        for action in RemoteKeyboardAction.allCases {
            // Preserve explicit disabled or customized legacy paste bindings when compatible.
            // Legacy plain Command-V gives way to native remote paste in both capture modes.
            let entry = action.isClipboardAction ? local[action.rawValue] ?? global[action.rawValue] : global[action.rawValue]
            guard let shortcut = entry else { continue }
            if let shortcut, result.validationError(for: shortcut, action: action) != nil { continue }
            result.overrides[action] = .some(shortcut)
        }
        return result
    }

    static func save(_ shortcut: RemoteKeyboardShortcut?, for action: RemoteKeyboardAction, connection: String?,
                     in defaults: UserDefaults = .standard) -> String? {
        let current = load(for: connection, from: defaults)
        if let shortcut, let error = current.validationError(for: shortcut, action: action) { return error }
        let key: String
        if action.isClipboardAction {
            guard let connection else { return "Select a connection to set its clipboard shortcuts." }
            key = connectionKey(connection)
        } else {
            // Global key actions must also be distinct from transfers saved on other devices.
            if let shortcut {
                if let error = load(from: defaults).validationError(for: shortcut, action: action) { return error }
                for name in defaults.dictionaryRepresentation().keys where name.hasPrefix(connectionPrefix) {
                    let bindings = load(for: String(name.dropFirst(connectionPrefix.count)), from: defaults)
                    if let error = bindings.validationError(for: shortcut, action: action) { return error }
                }
            }
            key = globalKey
        }
        var values = stored(key, in: defaults)
        values[action.rawValue] = .some(shortcut)
        guard let data = try? JSONEncoder().encode(values) else { return "Could not save this shortcut." }
        defaults.set(data, forKey: key)
        return nil
    }
}
