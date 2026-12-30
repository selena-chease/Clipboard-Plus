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

    static func pressPaste() {
        let source = CGEventSource(stateID: .combinedSessionState)
        for isDown in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: isDown)
            event?.flags = .maskCommand
            event?.setIntegerValueField(.eventSourceUserData, value: marker)
            event?.post(tap: .cghidEventTap)
        }
    }
}
