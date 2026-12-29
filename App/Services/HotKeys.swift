import AppKit
import Carbon.HIToolbox

/// System-wide shortcuts. Carbon hot keys need no special permission.
@MainActor
final class HotKeys {
    private var actions: [UInt32: () -> Void] = [:]
    private var references: [EventHotKeyRef] = []
    private var handler: EventHandlerRef?

    init() {
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            let keys = Unmanaged<HotKeys>.fromOpaque(context!).takeUnretainedValue()
            MainActor.assumeIsolated { keys.actions[id.id]?() }
            return noErr
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    /// Replaces every registered shortcut. Returns the labels that another app already owns.
    @discardableResult
    func register(_ shortcuts: [(Shortcut, () -> Void)]) -> [String] {
        references.forEach { UnregisterEventHotKey($0) }
        references = []
        actions = [:]
        var failed: [String] = []
        for (index, (shortcut, action)) in shortcuts.enumerated() {
            var modifiers = 0
            if shortcut.flags.contains(.command) { modifiers |= cmdKey }
            if shortcut.flags.contains(.shift) { modifiers |= shiftKey }
            if shortcut.flags.contains(.option) { modifiers |= optionKey }
            if shortcut.flags.contains(.control) { modifiers |= controlKey }
            var reference: EventHotKeyRef?
            let id = EventHotKeyID(signature: 0x43_50_4C_53, id: UInt32(index + 1))
            let status = RegisterEventHotKey(UInt32(shortcut.keyCode), UInt32(modifiers), id,
                                             GetApplicationEventTarget(), 0, &reference)
            if status == noErr, let reference {
                references.append(reference)
                actions[id.id] = action
            } else {
                failed.append(shortcut.label)
            }
        }
        return failed
    }
}
