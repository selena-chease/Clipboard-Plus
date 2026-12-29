import SwiftUI

struct WelcomeView: View {
    let finish: () -> Void
    @Environment(AppModel.self) private var model
    @State private var isAllowed = DirectPaste.isAllowed

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Everything you copy, kept").font(.title2.weight(.semibold))
                    Text("Press \(model.preferences.openShelf.label) in any app to see it.").foregroundStyle(.secondary)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Direct paste").font(.headline)
                Text("Clipboard Plus can press ⌘V for you when you pick a clip. macOS asks you to allow this under Privacy & Security, Accessibility. Without it, clips are copied and you press ⌘V yourself.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if isAllowed {
                    Label("Direct paste is on", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.boardColors[0])
                } else {
                    HStack {
                        Button("Ask macOS for permission") { DirectPaste.requestPermission() }
                        Button("Open System Settings") { DirectPaste.openPermissionSettings() }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Your clips stay on this Mac").font(.headline)
                Text("They leave it only if you turn on sync or share a board. Content that apps mark as confidential is skipped. Add other apps to skip in Settings, Privacy.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            HStack { Spacer(); Button("Done", action: finish).keyboardShortcut(.defaultAction) }
        }
        .padding(24)
        .task {
            while !Task.isCancelled {
                isAllowed = DirectPaste.isAllowed
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
}
