import AppKit
import ClipboardCore
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    enum Tab: SettingsPage {
        case general, appearance, privacy, shortcuts, sync, ai, support

        var title: String {
            switch self {
            case .general: "General"
            case .appearance: "Appearance"
            case .privacy: "Privacy"
            case .shortcuts: "Shortcuts"
            case .sync: "Sync"
            case .ai: "AI Access"
            case .support: "Support"
            }
        }

        var symbol: String {
            switch self {
            case .general: "gearshape.fill"
            case .appearance: "paintbrush.fill"
            case .privacy: "hand.raised.fill"
            case .shortcuts: "keyboard.fill"
            case .sync: "arrow.triangle.2.circlepath"
            case .ai: "cable.connector"
            case .support: "heart.fill"
            }
        }

        var tint: Color {
            switch self {
            case .general: SettingsStyle.accent
            case .appearance: SettingsStyle.pink
            case .privacy: SettingsStyle.green
            case .shortcuts: SettingsStyle.orange
            case .sync: SettingsStyle.blue
            case .ai: SettingsStyle.teal
            case .support: SettingsStyle.red
            }
        }
    }
    @State var tab = Tab.general
    @Environment(AppModel.self) private var model

    var body: some View {
        SettingsShell(appName: "Clipboard Plus", subtitle: "Settings", icon: model.preferences.appIcon.image(px: 128) ?? NSApp.applicationIconImage, selection: $tab) { tab in
            switch tab {
            case .general: GeneralSettings()
            case .appearance: AppearanceSettings()
            case .privacy: PrivacySettings()
            case .shortcuts: ShortcutSettings()
            case .sync: SyncSettings()
            case .ai: AISettings()
            case .support: SupportSettings()
            }
        }
        .modifier(SettingsWindowStyle())
    }
}

private struct GeneralSettings: View {
    @Environment(AppModel.self) private var model
    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        @Bindable var preferences = model.preferences
        SettingsCard("History") {
            SettingsPicker("Keep history for", subtitle: "Older clips are deleted. Clips on boards stay.", selection: Binding(get: { preferences.retention }, set: { setRetention($0) })) {
                ForEach([Retention.day, .week, .month, .year, .forever], id: \.self) { Text($0.label) }
            }
            SettingsRow("Erase history", subtitle: "Deletes every clip that isn’t on a board") {
                SettingsButton("Erase…", role: .destructive) {
                    guard model.ask("Erase all history?", "\(model.sync.isOn ? "This erases it on all your Macs. " : "")Clips on boards stay. This can't be undone.", ["Erase", "Cancel"], destructive: true) == 0 else { return }
                    model.eraseHistory()
                }
            }
        }
        SettingsCard("Pasting") {
            SettingsToggle("Paste straight into the active app", subtitle: "When off, clips are only copied", isOn: $preferences.pastesToActiveApp)
            if preferences.pastesToActiveApp, !DirectPaste.isAllowed {
                SettingsRow("Permission needed", subtitle: "macOS has to allow Clipboard Plus to paste for you", subtitleColor: SettingsStyle.orangeText) {
                    SettingsButton("Allow Direct Paste…") { model.windows?.openWelcome() }
                }
            }
            SettingsToggle("Always paste as plain text", subtitle: "Leaves out fonts, colors and links", isOn: $preferences.alwaysPlainText)
        }
        SettingsCard("App") {
            SettingsToggle("Open at login", isOn: Binding(get: { opensAtLogin }, set: { setLogin($0) }))
            SettingsToggle("Show in menu bar", subtitle: preferences.showsMenuBarIcon ? nil : "Open the app again from Finder or press \(preferences.openShelf.label) to get back.",
                           isOn: $preferences.showsMenuBarIcon)
            SettingsToggle("Show the Suggested list", isOn: $preferences.showsSuggestions)
        }
    }

    private func setRetention(_ retention: Retention) {
        let count = (try? model.store.countExpiring(retention)) ?? 0
        if count > 0 {
            let title = count == 1 ? "Delete 1 older clip?" : "Delete \(count) older clips?"
            guard model.ask(title, "They are older than \(retention.label). \(model.sync.isOn ? "This applies to all your Macs. " : "")Clips on boards stay. This can't be undone.", ["Delete", "Cancel"], destructive: true) == 0 else { return }
        }
        model.setRetention(retention)
    }

    private func setLogin(_ isOn: Bool) {
        do {
            if isOn { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch { NSAlert(error: error).runModal() }
        opensAtLogin = SMAppService.mainApp.status == .enabled
    }
}

private struct AppearanceSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var preferences = model.preferences
        SettingsCard("Color") {
            SettingsAccentPicker(title: "Accent color", subtitle: preferences.accentColor == nil ? "Follows the accent color of macOS" : "Highlights selected clips, filters and buttons",
                                 systemName: "System color", selection: $preferences.accentColor)
        }
        SettingsCard("App icon") { SettingsIconPicker(selection: $preferences.appIcon) }
    }
}

private struct PrivacySettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var preferences = model.preferences
        SettingsCard("Sensitive content") {
            SettingsToggle("Skip confidential content", subtitle: "Such as passwords copied from most password managers", isOn: $preferences.ignoresConfidential)
            SettingsToggle("Skip temporary content", subtitle: "Content that an app puts on the clipboard only for a moment", isOn: $preferences.ignoresTransient)
        }
        SettingsFootnote("These rely on the app you copy from marking its content, as most password managers do.")
        SettingsCard("Links and screen sharing") {
            SettingsToggle("Load previews for copied links", subtitle: "Off by default. When enabled, the app contacts copied websites. It attempts to skip sign-in and one-time links, but cannot identify every sensitive URL.",
                           isOn: $preferences.fetchesLinkPreviews)
            SettingsToggle("Visible in screen sharing and recordings", isOn: $preferences.showsInScreenSharing)
        }
        SettingsCard("Never save copies from") {
            ForEach(preferences.ignoredApps) { app in
                HStack(spacing: 9) {
                    if let icon = AppIcons.icon(for: app.id) { Image(nsImage: icon).resizable().frame(width: 20, height: 20) }
                    Text(app.name).font(.system(size: 13, weight: .medium)).foregroundStyle(SettingsStyle.text)
                    Spacer()
                    SettingsIconButton("Remove \(app.name)", symbol: "minus.circle.fill") { preferences.ignoredApps.removeAll { $0.id == app.id } }
                }
            }
            SettingsRow("Add an app", subtitle: "Nothing you copy in it is saved") { SettingsButton("Add App…", action: addApp) }
        }
    }

    private func addApp() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            guard let id = Bundle(url: url)?.bundleIdentifier, !model.preferences.ignoredApps.contains(where: { $0.id == id }) else { continue }
            model.preferences.ignoredApps.append(IgnoredApp(id: id, name: FileManager.default.displayName(atPath: url.path)))
        }
    }
}

private struct ShortcutSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var preferences = model.preferences
        SettingsCard("In any app") {
            ShortcutRow(title: "Open Clipboard Plus", shortcut: $preferences.openShelf)
            ShortcutRow(title: "Start or close the queue", shortcut: $preferences.openQueue)
            if preferences.openShelf == preferences.openQueue {
                warning("Both use the same keys. Pick different ones.")
            } else if let taken = model.windows?.unavailableShortcuts, !taken.isEmpty {
                warning("Another app already uses \(taken.joined(separator: " and ")).")
            }
        }
        if Trackpad.isAvailable { TrackpadSettings() }
        SettingsCard("In the shelf") {
            ShortcutRow(title: "Next list", shortcut: $preferences.nextList)
            ShortcutRow(title: "Previous list", shortcut: $preferences.previousList)
            modifier("Quick paste", "Hold with 1 to 9", $preferences.quickPasteModifier, not: preferences.plainTextModifier)
            modifier("Plain text", "Hold with Return or a quick paste", $preferences.plainTextModifier, not: preferences.quickPasteModifier)
        }
        SettingsCard("Reset") {
            SettingsRow("Reset all shortcuts", subtitle: "Restores the original keys") { SettingsButton("Reset") { preferences.resetShortcuts() } }
        }
    }

    private func warning(_ text: String) -> some View {
        Text(text).font(.system(size: 11)).foregroundStyle(SettingsStyle.orangeText)
    }

    private func modifier(_ title: String, _ subtitle: String, _ value: Binding<UInt>, not other: UInt) -> some View {
        let all: [NSEvent.ModifierFlags] = [.command, .shift, .option, .control]
        return SettingsPicker(title, subtitle: subtitle, selection: value) {
            ForEach(all.map(\.rawValue).filter { $0 != other }, id: \.self) { Text(NSEvent.ModifierFlags(rawValue: $0).symbols) }
        }
    }
}

private struct TrackpadSettings: View {
    @Environment(AppModel.self) private var model
    @State private var isAllowed = DirectPaste.isAllowed

    var body: some View {
        @Bindable var preferences = model.preferences
        let gesture = preferences.trackpadGesture
        SettingsCard("Trackpad") {
            SettingsPicker("Open or close with a gesture", selection: $preferences.trackpadGesture) {
                ForEach(TrackpadGesture.allCases, id: \.self) { Text($0.label) }
            }
            if gesture == .threeFingerClick, !isAllowed {
                SettingsRow("Permission needed", subtitle: "To use the click, allow Clipboard Plus under Accessibility. This keeps the click from also pressing what is under the pointer.") {
                    VStack(alignment: .trailing, spacing: 6) {
                        SettingsButton("Ask macOS for Permission") { DirectPaste.requestPermission() }
                        SettingsButton("Open System Settings") { DirectPaste.openPermissionSettings() }
                    }
                }
            }
            if let conflict = Trackpad.conflict(with: gesture) {
                SettingsRow("Also used by macOS", subtitle: conflict, subtitleColor: SettingsStyle.orangeText) {
                    SettingsButton("Open Trackpad Settings") { Trackpad.openSystemSettings() }
                }
            }
        }
        .task {
            while !Task.isCancelled {
                isAllowed = DirectPaste.isAllowed
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
}

extension TrackpadGesture {
    var label: String {
        switch self {
        case .off: "Disabled"
        case .threeFingerClick: "3-finger click"
        case .threeFingerPullDown: "3-finger pull down"
        case .fourFingerPullDown: "4-finger pull down"
        }
    }
}

private struct ShortcutRow: View {
    let title: String
    @Binding var shortcut: Shortcut
    @Environment(AppModel.self) private var model
    @State private var monitor: Any?

    var body: some View {
        SettingsRow(title) {
            SettingsButton(isRecording ? "Press keys…" : shortcut.label) { isRecording ? stop() : start() }
                .monospacedDigit()
                .accessibilityLabel("\(title): \(isRecording ? "press keys" : shortcut.label)")
        }
        .onDisappear(perform: stop)
        .onChange(of: isRecording) { _, isRecording in if !isRecording { stop() } }
    }

    private var isRecording: Bool { model.preferences.recordingShortcut == title }

    private func start() {
        model.preferences.recordingShortcut = title
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let isOurs = MainActor.assumeIsolated {
                guard isRecording else { return false }
                if event.keyCode == 53 { stop() } else if let new = Shortcut(event: event) { shortcut = new; stop() } else { NSSound.beep() }
                return true
            }
            return isOurs ? nil : event
        }
    }

    private func stop() {
        monitor.map(NSEvent.removeMonitor)
        monitor = nil
        if isRecording { model.preferences.recordingShortcut = nil }
    }
}

private struct AISettings: View {
    @Environment(AppModel.self) private var model

    private var command: String { Bundle.main.executablePath ?? "" }

    private var configuration: String {
        """
        {
          "mcpServers": {
            "clipboard-plus": {
              "command": "\(command)",
              "args": ["--mcp"]
            }
          }
        }
        """
    }

    var body: some View {
        @Bindable var preferences = model.preferences
        SettingsCard("AI tools") {
            SettingsToggle("Let AI tools on this Mac use your clips", subtitle: "Any tool you connect can read your whole history and boards, and add clips and boards. Locked boards stay hidden.",
                           isOn: $preferences.mcpEnabled)
        }
        SettingsFootnote("The tool may send what it reads to its own service.")
        if preferences.mcpEnabled {
            SettingsCard("MCP configuration") {
                SettingsRow("Configuration", subtitle: "Add this to your tool’s MCP configuration") {
                    SettingsButton("Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(configuration, forType: .string)
                    }
                }
                Text(configuration)
                    .font(.system(size: 11.5).monospaced())
                    .foregroundStyle(SettingsStyle.text)
                    .textSelection(.enabled)
            }
        }
    }
}

private struct SupportSettings: View {
    var body: some View {
        SettingsCard("Clipboard Plus") {
            link("GitHub", "Source code, new versions and issue reports", "https://github.com/selena-chease/Clipboard-Plus")
            link("Buy Me a Coffee", "Support the development of Clipboard Plus", "https://buymeacoffee.com/waikiki.com")
        }
    }

    private func link(_ title: String, _ subtitle: String, _ url: String) -> some View {
        SettingsRow(title, subtitle: subtitle) {
            SettingsButton("Open") { if let url = URL(string: url) { NSWorkspace.shared.open(url) } }
                .help(url)
                .accessibilityLabel("Open: \(title)")
        }
    }
}
