import Foundation

/// A Model Context Protocol server over stdio. Clips on locked boards are never exposed.
public final class MCPServer {
    private let store: ClipStore
    private let isEnabled: () -> Bool

    public init(store: ClipStore, isEnabled: @escaping () -> Bool) {
        self.store = store
        self.isEnabled = isEnabled
    }

    public func runOverStdio() {
        while let line = readLine() {
            guard let reply = handle(Data(line.utf8)) else { continue }
            FileHandle.standardOutput.write(reply + Data("\n".utf8))
        }
    }

    private struct ToolError: Error { let message: String }

    public func handle(_ data: Data) -> Data? {
        guard let request = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let method = request["method"] as? String else {
            return encode(["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32700, "message": "Parse error"]])
        }
        guard let id = request["id"] else { return nil }
        let params = request["params"] as? [String: Any] ?? [:]
        var reply: [String: Any] = ["jsonrpc": "2.0", "id": id]
        switch method {
        case "initialize":
            reply["result"] = [
                "protocolVersion": params["protocolVersion"] as? String ?? "2025-06-18",
                "capabilities": ["tools": [String: Any]()],
                "serverInfo": ["name": "clipboard-plus", "version": "1.0"],
            ]
        case "ping": reply["result"] = [String: Any]()
        case "tools/list": reply["result"] = ["tools": Self.tools]
        case "tools/call":
            do {
                guard isEnabled() else { throw ToolError(message: "AI access is turned off in Clipboard Plus settings.") }
                let output = try call(params["name"] as? String ?? "", params["arguments"] as? [String: Any] ?? [:])
                let json = try JSONSerialization.data(withJSONObject: output, options: [.sortedKeys, .fragmentsAllowed])
                reply["result"] = ["content": [["type": "text", "text": String(decoding: json, as: UTF8.self)]]]
            } catch {
                let message = (error as? ToolError)?.message ?? "\(error)"
                reply["result"] = ["isError": true, "content": [["type": "text", "text": message]]]
            }
        default: reply["error"] = ["code": -32601, "message": "Unknown method \(method)"]
        }
        return encode(reply)
    }

    private func encode(_ object: [String: Any]) -> Data? {
        try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
    }

    private static func tool(_ name: String, _ description: String, _ properties: [String: [String: Any]],
                             required: [String] = [], readOnly: Bool) -> [String: Any] {
        ["name": name, "description": description, "annotations": ["readOnlyHint": readOnly],
         "inputSchema": ["type": "object", "properties": properties, "required": required]]
    }

    private static let string = ["type": "string"]
    /// Plain JSON values that never change, so any thread may read them.
    nonisolated(unsafe) static let tools: [[String: Any]] = [
        tool("search_clips", "Search the clipboard history and boards, newest first. Omit query for the latest clips.", [
            "query": string, "kind": ["type": "string", "enum": ClipKind.allCases.map(\.rawValue)],
            "board_id": string, "limit": ["type": "integer", "minimum": 1, "maximum": 100]], readOnly: true),
        tool("get_clip", "Get the full text and details of one clip.", ["id": string], required: ["id"], readOnly: true),
        tool("list_boards", "List boards.", [:], readOnly: true),
        tool("create_board", "Create a board.", ["name": string], required: ["name"], readOnly: false),
        tool("add_to_board", "Put an existing clip on a board.", ["clip_id": string, "board_id": string],
             required: ["clip_id", "board_id"], readOnly: false),
        tool("create_clip", "Save new text as a clip, optionally on a board.", ["text": string, "title": string, "board_id": string],
             required: ["text"], readOnly: false),
    ]

    private func call(_ name: String, _ args: [String: Any]) throws -> Any {
        switch name {
        case "search_clips":
            var query = ClipQuery(scope: .everywhere, words: args["query"] as? String ?? "")
            query.limit = min(max(args["limit"] as? Int ?? 20, 1), 100)
            if let kind = args["kind"] as? String {
                guard let kind = ClipKind(rawValue: kind) else { throw ToolError(message: "Unknown kind.") }
                query.kinds = [kind]
            }
            if args["board_id"] != nil { query.boards = [try board(args["board_id"]).id] }
            return try store.fetch(query).map { describe($0, full: false) }
        case "get_clip": return describe(try clip(args["id"]), full: true)
        case "list_boards":
            return try store.boards().filter { !$0.isLocked }.map { ["id": $0.id.uuidString, "name": $0.name] }
        case "create_board":
            let title = (args["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { throw ToolError(message: "A board needs a name.") }
            let board = try store.createBoard(name: title, color: try store.boards().count)
            return ["id": board.id.uuidString, "name": board.name]
        case "add_to_board":
            let clip = try clip(args["clip_id"]), board = try privateBoard(args["board_id"])
            try store.pin([clip.id], to: board.id)
            return ["clip_id": clip.id.uuidString, "board_id": board.id.uuidString]
        case "create_clip":
            guard var record = PasteboardIO.textRecord(args["text"] as? String ?? "") else {
                throw ToolError(message: "The text is empty.")
            }
            let target = args["board_id"] == nil ? nil : try privateBoard(args["board_id"])
            let title = (args["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            record.clip.title = title
            record.clip.sourceName = "AI tool"
            var saved = try target.map { try store.add(record, to: $0.id) } ?? store.add(record)
            // Text that was already in history keeps its old title until told otherwise.
            if let title, !title.isEmpty, saved.title != title {
                saved.title = title
                try store.update(saved)
            }
            return describe(saved, full: false)
        default: throw ToolError(message: "Unknown tool \(name).")
        }
    }

    private func clip(_ value: Any?) throws -> Clip {
        guard let id = (value as? String).flatMap(UUID.init), let clip = try store.clip(id),
              try clip.boardID == nil || store.boards().contains(where: { $0.id == clip.boardID && !$0.isLocked })
        else { throw ToolError(message: "No clip with that id.") }
        return clip
    }

    private func board(_ value: Any?) throws -> Board {
        guard let id = (value as? String).flatMap(UUID.init),
              let board = try store.boards().first(where: { $0.id == id && !$0.isLocked })
        else { throw ToolError(message: "No board with that id.") }
        return board
    }

    /// Adding to a shared board sends content to other people, so that stays with the user.
    private func privateBoard(_ value: Any?) throws -> Board {
        let board = try board(value)
        guard !board.isShared else { throw ToolError(message: "That board is shared with other people. Add clips to it in Clipboard Plus.") }
        return board
    }

    private func describe(_ clip: Clip, full: Bool) -> [String: Any] {
        var result: [String: Any] = [
            "id": clip.id.uuidString, "kind": clip.kind.rawValue,
            "copied_at": ISO8601DateFormatter().string(from: clip.createdAt),
            "text": full ? clip.text : String(clip.text.prefix(300)),
        ]
        result["title"] = clip.displayTitle
        result["source_app"] = clip.sourceName
        result["text_in_image"] = clip.recognizedText.map { full ? $0 : String($0.prefix(300)) }
        result["board_id"] = clip.boardID?.uuidString
        return result
    }
}
