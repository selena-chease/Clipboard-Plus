import AppKit
import ClipboardCore

if CommandLine.arguments.contains("--mcp") {
    // Started by an AI tool: serve the clip database over stdio, without any interface.
    do {
        let store = try ClipStore(directory: AppEnvironment.dataDirectory)
        MCPServer(store: store) {
            AppEnvironment.defaults.synchronize()
            return AppEnvironment.defaults.bool(forKey: Preferences.mcpKey)
        }.runOverStdio()
        exit(0)
    } catch {
        FileHandle.standardError.write(Data("Clipboard Plus: \(error)\n".utf8))
        exit(1)
    }
}

let application = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppDelegate() }
application.delegate = delegate
application.run()
