import AppKit
import ClipboardCore
import SwiftUI

/// The questions sync and sharing ask. `SyncManager` does the work.
@MainActor
enum SyncDialogs {
    private static var model: AppModel { .shared }

    private static func pickFolder(_ message: String, _ button: String) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.message = message
        panel.prompt = button
        let drive = URL.homeDirectory.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs")
        if FileManager.default.fileExists(atPath: drive.path) { panel.directoryURL = drive }
        model.closeShelf()
        NSApp.activate()
        return panel.runModal() == .OK ? panel.url : nil
    }

    private static func askCode(_ title: String, _ detail: String) -> SyncKey? {
        var detail = detail
        while true {
            let alert = NSAlert()
            alert.messageText = title
            alert.informativeText = detail
            alert.addButton(withTitle: "Continue")
            alert.addButton(withTitle: "Cancel")
            let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
            field.placeholderString = "XXXXXXXXX-XXXXXXXXX-XXXXXXXXX"
            alert.accessoryView = field
            alert.window.initialFirstResponder = field
            guard alert.runModal() == .alertFirstButtonReturn else { return nil }
            if let key = SyncKey(code: field.stringValue) { return key }
            detail = "That isn't a complete code. Check it for typing mistakes."
        }
    }

    private static func attempt(_ body: () throws -> Void) {
        do { try body() } catch {
            let alert = NSAlert()
            alert.messageText = "That didn't work"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }

    static func turnOnSync() {
        guard let place = pickFolder("Choose where to keep the sync folder, such as iCloud Drive. On your other Macs, choose the same place.", "Choose") else { return }
        let root = model.sync.root(in: place)
        let isJoining = SyncFolder.exists(at: root)
        var key = SyncKey()
        if isJoining {
            guard let entered = askCode("Enter your sync code", "This place already has a Clipboard Plus sync folder. Find the code on your other Mac under Settings, Sync.") else { return }
            key = entered
        }
        attempt {
            try model.sync.turnOn(at: root, key: key)
            if !isJoining { model.windows?.openCode(for: "", title: "Sync is on") }
        }
    }

    static func share(_ board: Board) {
        guard let place = pickFolder("Choose where to keep the shared folder for “\(board.name)”.", "Share Here") else { return }
        guard model.ask("Share “\(board.name)”?", "Everyone you invite can read every clip on this board, including the name of the app each came from. Your history stays private." + (model.sync.isOn ? " Your other Macs drop the board until you join it there with the same code." : ""),
                        ["Share", "Cancel"]) == 0 else { return }
        let name = board.name.map { "/:\\".contains($0) ? "-" : String($0) }.joined()
        var root = place.appendingPathComponent("\(name) (Clipboard Plus)")
        var number = 2
        while FileManager.default.fileExists(atPath: root.path) {
            root = place.appendingPathComponent("\(name) \(number) (Clipboard Plus)")
            number += 1
        }
        attempt {
            let shared = try model.sync.share(board, at: root)
            model.reload()
            model.list = .board(shared.id)
            model.windows?.openCode(for: shared.sharedVault ?? "", title: "Invite people to “\(board.name)”")
        }
    }

    static func join() {
        guard let folder = pickFolder("Choose the shared board folder you were invited to.", "Join") else { return }
        guard SyncFolder.exists(at: folder) else {
            return attempt { throw SyncFolderError.notFound }
        }
        guard let key = askCode("Enter the board's code", "The person who shared the board has it.") else { return }
        attempt {
            let id = try model.sync.join(at: folder, key: key)
            model.openWhenAvailable(id)
        }
    }

    static func leave(_ board: Board) {
        guard model.ask("Leave “\(board.name)”?", "The board disappears from this Mac. Nothing changes for the others.", ["Leave", "Cancel"]) == 0 else { return }
        attempt { try model.sync.leave(board) }
        model.reload()
    }

    static func stopSharing(_ board: Board) {
        guard model.ask("Stop sharing “\(board.name)”?", "It disappears for everyone else the next time their Mac syncs. You keep a private copy. People may already have copied its clips.",
                        ["Stop Sharing", "Cancel"], destructive: true) == 0 else { return }
        Task {
            do { try await model.sync.stopSharing(board, keepsCopy: true) } catch { attempt { throw error } }
            model.reload()
        }
    }
}

/// Shows the code that opens a sync folder and what to do with it.
struct SyncCodeView: View {
    let vault: String
    let close: () -> Void
    @Environment(AppModel.self) private var model
    @State private var isCopied = false

    private var path: String? { model.sync.folders.first { $0.vault == vault }?.path }

    var body: some View {
        let code = model.sync.code(for: vault) ?? ""
        VStack(alignment: .leading, spacing: 16) {
            Text(vault.isEmpty ? "On each of your other Macs, open Settings, Sync, choose the same place and enter this code."
                 : "Two steps let someone in. They need both the folder and the code.")
            if !vault.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("1. Share the folder").font(.headline)
                    Text("In Finder, share it with the person, and choose there whether they can make changes or only view.").foregroundStyle(.secondary)
                    Button("Show Folder in Finder") { path.map { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: $0)]) } }
                    Text("2. Send them the code").font(.headline).padding(.top, 8)
                    Text("They choose Join Shared Board in the shelf's ••• menu, pick the folder and enter it.").foregroundStyle(.secondary)
                }
            }
            HStack {
                Text(code).font(.system(size: 14, weight: .medium).monospaced()).textSelection(.enabled)
                Spacer()
                Button(isCopied ? "Copied" : "Copy") {
                    // Marked confidential, so clipboard managers do not keep it.
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(code, forType: .string)
                    NSPasteboard.general.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
                    isCopied = true
                }
            }
            .padding(12).background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
            Text(vault.isEmpty ? "Your clips are encrypted with it. Without the code nobody can read the folder, and it can't be recovered if every Mac loses it."
                 : "Anyone with the folder and the code can read the board, so send the code separately.")
                .font(.callout).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            HStack { Spacer(); Button("Done", action: close).keyboardShortcut(.defaultAction) }
        }
        .fixedSize(horizontal: false, vertical: false).padding(24)
    }
}

struct SyncSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let main = model.sync.main {
            SettingsCard("Your Macs") {
                SettingsRow("Status") { StatusText(status: model.sync.status[""]) }
                SettingsRow("Folder") {
                    Text((main.path as NSString).abbreviatingWithTildeInPath)
                        .font(.system(size: 12)).foregroundStyle(SettingsStyle.secondary)
                        .lineLimit(1).truncationMode(.middle).help(main.path)
                }
                HStack {
                    SettingsButton("Sync Now") { model.sync.retry() }.disabled(model.sync.isSyncing)
                    SettingsButton("Show Code…") { model.windows?.openCode(for: "", title: "Your sync code") }
                    Spacer()
                    SettingsButton("Turn Off…") {
                        guard model.ask("Turn off sync on this Mac?", "Clips stay on this Mac and in the sync folder. Your other Macs keep syncing.", ["Turn Off", "Cancel"]) == 0 else { return }
                        try? model.sync.turnOff()
                    }
                }
            }
            SettingsFootnote("Your history, boards and how long to keep history are the same on every Mac. Copied files sync only as their location, not their contents.")
        } else {
            SettingsCard("Your Macs") {
                SettingsRow("Sync", subtitle: "Keeps your history and boards the same on all your Macs through a folder in iCloud Drive or a similar service") {
                    SettingsButton("Turn On Sync…") { SyncDialogs.turnOnSync() }
                }
            }
            SettingsFootnote("Everything is encrypted before it leaves this Mac.")
        }
        SettingsCard("Shared boards") {
            ForEach(model.boards.filter(\.isShared)) { board in
                SettingsRow(board.name) { StatusText(status: model.sync.status[board.sharedVault ?? ""]) }
            }
            SettingsRow("Join a shared board", subtitle: "You need its folder and its code") {
                SettingsButton("Join Shared Board…") { SyncDialogs.join() }
            }
        }
        SettingsFootnote("To share a board, right-click its name in the shelf.")
    }
}

private struct StatusText: View {
    let status: SyncManager.Status?

    var body: some View {
        if let error = status?.error {
            Text(error).font(.system(size: 12)).foregroundStyle(SettingsStyle.redText)
        } else if let status, let date = status.lastSync {
            let time = date.formatted(date: .omitted, time: .shortened)
            Text(status.summary.waiting > 0 ? "Waiting for \(status.summary.waiting) to arrive"
                 : status.summary.tooLarge > 0 ? "\(status.summary.tooLarge) too large to sync" : "Up to date, \(time)").font(.system(size: 12)).foregroundStyle(SettingsStyle.secondary)
        } else {
            Text("Starting…").font(.system(size: 12)).foregroundStyle(SettingsStyle.secondary)
        }
    }
}
