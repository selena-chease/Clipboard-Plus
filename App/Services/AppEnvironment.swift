import AppKit

/// Where the app keeps its data. The environment variables let a test run use its own
/// database, settings and pasteboard, away from the user's real clipboard.
enum AppEnvironment {
    private static let variables = ProcessInfo.processInfo.environment

    static let dataDirectory: URL = variables["CLIPBOARDPLUS_DATA_DIR"].map { URL(fileURLWithPath: $0) }
        ?? URL.applicationSupportDirectory.appendingPathComponent("Clipboard Plus")

    static let defaults: UserDefaults = variables["CLIPBOARDPLUS_DEFAULTS"].flatMap(UserDefaults.init(suiteName:)) ?? .standard

    static let pasteboard: NSPasteboard = variables["CLIPBOARDPLUS_PASTEBOARD"].map { NSPasteboard(name: .init($0)) } ?? .general

    static let isTestRun = variables["CLIPBOARDPLUS_DATA_DIR"] != nil
}
