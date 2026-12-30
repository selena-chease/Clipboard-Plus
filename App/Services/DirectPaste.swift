import AppKit
import Carbon.HIToolbox

/// Presses ⌘V in the app in front. Needs the user's permission under Accessibility.
@MainActor
enum DirectPaste {
    /// Tags our key presses so the queue does not mistake them for the user's.
    static let marker: Int64 = 0x43504C53

    static var isAllowed: Bool { AXIsProcessTrusted() }

    static func requestPermission() {
        // The value of kAXTrustedCheckOptionPrompt, which Swift 6 sees as a shared variable.
        AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    static func openPermissionSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    /// The key that types V together with ⌘. It is elsewhere on layouts such as Dvorak.
    static func pasteKey(on source: TISInputSource? = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue()) -> CGKeyCode {
        let standard = CGKeyCode(kVK_ANSI_V)
        guard let source, let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData),
              let bytes = CFDataGetBytePtr(Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue()) else { return standard }
        return bytes.withMemoryRebound(to: UCKeyboardLayout.self, capacity: 1) { layout in
            func types(_ key: CGKeyCode) -> Bool {
                var dead: UInt32 = 0, length = 0, characters = [UniChar](repeating: 0, count: 4)
                let status = UCKeyTranslate(layout, key, UInt16(kUCKeyActionDown), UInt32(cmdKey >> 8), UInt32(LMGetKbdType()),
                                            OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, characters.count, &length, &characters)
                return status == noErr && String(utf16CodeUnits: characters, count: length).lowercased() == "v"
            }
            return types(standard) ? standard : (0..<128).first(where: types) ?? standard
        }
    }

    static func pressPaste() {
        let source = CGEventSource(stateID: .combinedSessionState), key = pasteKey()
        for isDown in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: isDown)
            event?.flags = .maskCommand
            event?.setIntegerValueField(.eventSourceUserData, value: marker)
            event?.post(tap: .cghidEventTap)
        }
    }
}
