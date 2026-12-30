import AppIntents
import ClipboardCore

private struct IntentFailure: LocalizedError {
    let errorDescription: String?
}

struct ShowShelfIntent: AppIntent {
    static let title: LocalizedStringResource = "Show Clipboard Plus"
    static let description = IntentDescription("Opens the shelf with your clips.")

    @MainActor func perform() async throws -> some IntentResult {
        AppModel.shared.openShelf()
        return .result()
    }
}

struct FindClipsIntent: AppIntent {
    static let title: LocalizedStringResource = "Find Clips"
    static let description = IntentDescription("Returns the text of matching clips, newest first.")

    @Parameter(title: "Words", default: "") var words: String
    @Parameter(title: "Limit", default: 10, inclusiveRange: (1, 100)) var limit: Int

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<[String]> {
        var query = ClipQuery(scope: .everywhere, words: words)
        query.limit = limit
        return .result(value: try AppModel.shared.store.fetch(query).map { $0.text.isEmpty ? $0.recognizedText ?? "" : $0.text })
    }
}

struct SaveTextIntent: AppIntent {
    static let title: LocalizedStringResource = "Save Text as Clip"
    static let description = IntentDescription("Adds text to history and, if you name one, to a board.")

    @Parameter(title: "Text") var text: String
    @Parameter(title: "Board name") var board: String?

    @MainActor func perform() async throws -> some IntentResult {
        guard let record = PasteboardIO.textRecord(text) else { throw IntentFailure(errorDescription: "The text is empty.") }
        let model = AppModel.shared
        var target: Board?
        if let board, !board.isEmpty {
            target = model.boards.first { !$0.isLocked && $0.name.localizedCaseInsensitiveCompare(board) == .orderedSame }
            if target == nil { throw IntentFailure(errorDescription: "There is no board named \(board).") }
        }
        if let target, !model.sync.canChange(target) { throw IntentFailure(errorDescription: "You can only view the board \(target.name).") }
        if let target { try model.store.add(record, to: target.id) } else { try model.store.add(record) }
        model.reload()
        return .result()
    }
}

struct PauseIntent: AppIntent {
    static let title: LocalizedStringResource = "Pause Clipboard Plus"
    static let description = IntentDescription("Stops saving copies for a while.")

    @Parameter(title: "Minutes", default: 15, inclusiveRange: (1, 1440)) var minutes: Int

    @MainActor func perform() async throws -> some IntentResult {
        AppModel.shared.pause(for: Double(minutes) * 60)
        return .result()
    }
}
