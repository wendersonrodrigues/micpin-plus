import AppKit
import Carbon.HIToolbox

// The global quick-switch shortcut. Carbon's hot keys are the one way to get
// one without asking for any permission.

struct HotKey: Codable, Equatable {
    var keyCode: Int
    /// Carbon modifier mask.
    var modifiers: Int
    /// What the key is called on the keyboard it was recorded with.
    var key: String

    static let standard = HotKey(keyCode: kVK_ANSI_M, modifiers: controlKey | optionKey, key: "M")

    var display: String {
        let symbols = [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")]
        let held = symbols.filter { modifiers & $0.0 != 0 }.map(\.1).joined()

        return held + (keyCode == kVK_Space ? L10n.spaceKey : key)
    }

    init(keyCode: Int, modifiers: Int, key: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.key = key
    }

    /// nil for a combination too easy to press while typing.
    init?(event: NSEvent) {
        let flags = event.modifierFlags
        var modifiers = 0

        if flags.contains(.control) { modifiers |= controlKey }
        if flags.contains(.option) { modifiers |= optionKey }
        if flags.contains(.shift) { modifiers |= shiftKey }
        if flags.contains(.command) { modifiers |= cmdKey }

        let keyCode = Int(event.keyCode)
        let functionKey = Self.functionKeys[keyCode]

        guard functionKey != nil || modifiers & (controlKey | optionKey | cmdKey) != 0 else {
            return nil
        }

        let named = functionKey ?? Self.namedKeys[keyCode]
        let typed = event.characters(byApplyingModifiers: [])?.uppercased()

        guard let key = named ?? typed, !key.isEmpty else {
            return nil
        }

        self.init(keyCode: keyCode, modifiers: modifiers, key: key)
    }

    private static let namedKeys = [
        kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦", kVK_Space: "␣",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
    ]

    private static let functionKeys = [
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
        kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17",
        kVK_F18: "F18", kVK_F19: "F19", kVK_F20: "F20",
    ]

    // Registering does not fail for a shortcut macOS itself uses, so the system
    // list has to be asked separately.
    var isUsedBySystem: Bool {
        var list: Unmanaged<CFArray>?

        guard CopySymbolicHotKeys(&list) == noErr,
              let entries = list?.takeRetainedValue() as? [[String: Any]] else {
            return false
        }

        return entries.contains {
            $0[kHISymbolicHotKeyEnabled] as? Bool == true
                && $0[kHISymbolicHotKeyCode] as? Int == keyCode
                && $0[kHISymbolicHotKeyModifiers] as? Int == modifiers
        }
    }
}

/// Holds the one registered shortcut.
final class HotKeyCenter {
    private let action: () -> Void
    private var registered: EventHotKeyRef?
    private var handler: EventHandlerRef?

    init(action: @escaping () -> Void) {
        self.action = action

        var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))

        InstallEventHandler(GetApplicationEventTarget(), { _, _, context in
            guard let context else {
                return OSStatus(eventNotHandledErr)
            }

            Unmanaged<HotKeyCenter>.fromOpaque(context).takeUnretainedValue().action()

            return noErr
        }, 1, &pressed, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    /// Replaces the registered shortcut; nil only removes it. False means
    /// someone else has the combination.
    func register(_ hotKey: HotKey?) -> Bool {
        unregister()

        guard let hotKey else {
            return true
        }

        guard !hotKey.isUsedBySystem else {
            return false
        }

        // 'MicP'
        let id = EventHotKeyID(signature: 0x4D69_6350, id: 1)
        let status = RegisterEventHotKey(UInt32(hotKey.keyCode), UInt32(hotKey.modifiers), id,
                                         GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive),
                                         &registered)

        return status == noErr
    }

    func unregister() {
        if let registered {
            UnregisterEventHotKey(registered)
        }

        registered = nil
    }
}
