import AppKit
import ClipboardCore
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    enum Tab { case general, privacy, shortcuts, sync, ai }
    @State var tab = Tab.general

    var body: some View {
        TabView(selection: $tab) {
            GeneralSettings().tabItem { Label("General", systemImage: "gearshape") }.tag(Tab.general)
            PrivacySettings().tabItem { Label("Privacy", systemImage: "hand.raised") }.tag(Tab.privacy)
            ShortcutSettings().tabItem { Label("Shortcuts", systemImage: "keyboard") }.tag(Tab.shortcuts)
            SyncSettings().tabItem { Label("Sync", systemImage: "arrow.triangle.2.circlepath") }.tag(Tab.sync)
            AISettings().tabItem { Label("AI Access", systemImage: "cable.connector") }.tag(Tab.ai)
        }
        .formStyle(.grouped).padding(.top, 8)
    }
}

private struct GeneralSettings: View {
    @Environment(AppModel.self) private var model
    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        @Bindable var preferences = model.preferences
        Form {
            Section("History") {
                Picker("Keep history for", selection: Binding(get: { preferences.retention }, set: { setRetention($0) })) {
                    ForEach([Retention.day, .week, .month, .year, .forever], id: \.self) { Text($0.label) }
                }
                Button("Erase History…", role: .destructive) {
                    guard model.ask("Erase all history?", "\(model.sync.isOn ? "This erases it on all your Macs. " : "")Clips on boards stay. This can't be undone.", ["Erase", "Cancel"], destructive: true) == 0 else { return }
                    model.eraseHistory()
                }
            }
            Section("Pasting") {
                Toggle("Paste straight into the active app", isOn: $preferences.pastesToActiveApp)
                if preferences.pastesToActiveApp, !DirectPaste.isAllowed {
                    Button("Allow direct paste…") { model.windows?.openWelcome() }
                }
                Toggle("Always paste as plain text", isOn: $preferences.alwaysPlainText)
            }
            Section("App") {
                Toggle("Open at login", isOn: Binding(get: { opensAtLogin }, set: { setLogin($0) }))
                Toggle("Show in menu bar", isOn: $preferences.showsMenuBarIcon)
                if !preferences.showsMenuBarIcon {
                    Text("Open the app again from Finder or press \(preferences.openShelf.label) to get back.").font(.callout).foregroundStyle(.secondary)
                }
                Toggle("Show the Suggested list", isOn: $preferences.showsSuggestions)
                LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
            }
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

private struct PrivacySettings: View {
    @Environment(AppModel.self) private var model
    @State private var selection: String?

    var body: some View {
        @Bindable var preferences = model.preferences
        Form {
            Section {
                Toggle("Skip confidential content", isOn: $preferences.ignoresConfidential)
                Toggle("Skip temporary content", isOn: $preferences.ignoresTransient)
            } footer: { Text("These rely on the app you copy from marking its content, as most password managers do.") }
            Section {
                Toggle("Load previews for copied links", isOn: $preferences.fetchesLinkPreviews)
            } footer: { Text("Off by default. When enabled, the app contacts copied websites. It attempts to skip sign-in and one-time links, but cannot identify every sensitive URL.") }
            Section { Toggle("Visible in screen sharing and recordings", isOn: $preferences.showsInScreenSharing) }
            Section {
                List(preferences.ignoredApps, selection: $selection) { app in
                    HStack {
                        if let icon = AppIcons.icon(for: app.id) { Image(nsImage: icon).resizable().frame(width: 18, height: 18) }
                        Text(app.name)
                    }
                }
                .frame(minHeight: 90)
                HStack {
                    Button("Add App…", action: addApp)
                    Button("Remove") { preferences.ignoredApps.removeAll { $0.id == selection } }.disabled(selection == nil)
                }
            } header: { Text("Never save copies from") }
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
        Form {
            Section {
                ShortcutRow(title: "Open Clipboard Plus", shortcut: $preferences.openShelf)
                ShortcutRow(title: "Start or close the queue", shortcut: $preferences.openQueue)
                if preferences.openShelf == preferences.openQueue {
                    Text("Both use the same keys. Pick different ones.").foregroundStyle(.orange)
                } else if let taken = model.windows?.unavailableShortcuts, !taken.isEmpty {
                    Text("Another app already uses \(taken.joined(separator: " and ")).").foregroundStyle(.orange)
                }
            } header: { Text("In any app") }
            if Trackpad.isAvailable { TrackpadSettings() }
            Section("In the shelf") {
                ShortcutRow(title: "Next list", shortcut: $preferences.nextList)
                ShortcutRow(title: "Previous list", shortcut: $preferences.previousList)
                modifier("Quick paste: hold with 1 to 9", $preferences.quickPasteModifier, not: preferences.plainTextModifier)
                modifier("Plain text: hold with Return or a quick paste", $preferences.plainTextModifier, not: preferences.quickPasteModifier)
            }
            Button("Reset All Shortcuts") { preferences.resetShortcuts() }
        }
    }

    private func modifier(_ title: String, _ value: Binding<UInt>, not other: UInt) -> some View {
        let all: [NSEvent.ModifierFlags] = [.command, .shift, .option, .control]
        return Picker(title, selection: value) {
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
        Section("Trackpad") {
            Picker("Open or close with a gesture", selection: $preferences.trackpadGesture) {
                ForEach(TrackpadGesture.allCases, id: \.self) { Text($0.label) }
            }
            if gesture == .threeFingerClick, !isAllowed {
                Text("To use the click, allow Clipboard Plus under Accessibility. This keeps the click from also pressing what is under the pointer.")
                    .font(.callout).foregroundStyle(.secondary)
                HStack {
                    Button("Ask macOS for Permission") { DirectPaste.requestPermission() }
                    Button("Open System Settings") { DirectPaste.openPermissionSettings() }
                }
            }
            if let conflict = Trackpad.conflict(with: gesture) {
                Text(conflict).font(.callout).foregroundStyle(.orange)
                Button("Open Trackpad Settings") { Trackpad.openSystemSettings() }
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
        LabeledContent(title) {
            Button(isRecording ? "Press keys…" : shortcut.label) { isRecording ? stop() : start() }.monospacedDigit()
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
        Form {
            Section {
                Toggle("Let AI tools on this Mac use your clips", isOn: $preferences.mcpEnabled)
            } footer: {
                Text("Any tool you connect can read your whole history and boards, and add clips and boards. Locked boards stay hidden. The tool may send what it reads to its own service.")
            }
            if preferences.mcpEnabled {
                Section("Add this to your tool's MCP configuration") {
                    Text(configuration).font(.system(size: 11.5).monospaced()).textSelection(.enabled)
                    Button("Copy Configuration") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(configuration, forType: .string)
                    }
                }
            }
        }
    }
}
