import Foundation

public enum ClipKind: String, CaseIterable, Codable, Sendable {
    case text, link, image, file, color

    public var label: String { rawValue.capitalized }
}

/// One pasteboard representation. `item` is the index of the pasteboard item it came from.
public struct Blob: Codable, Equatable, Sendable {
    public var item: Int
    public var type: String
    public var data: Data

    public init(item: Int = 0, type: String, data: Data) {
        self.item = item
        self.type = type
        self.data = data
    }
}

public struct Clip: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var kind: ClipKind
    /// Name given by the user.
    public var title: String?
    /// Plain text, URL, hex color or newline-separated file paths.
    public var text: String
    /// Text recognized inside an image.
    public var recognizedText: String?
    public var linkTitle: String?
    public var sourceID: String?
    public var sourceName: String?
    /// The Mac the clip was copied on.
    public var deviceName: String?
    public var createdAt: Date
    public var boardID: UUID?
    public var position: Double
    public var inHistory: Bool
    public var fingerprint: String

    public init(id: UUID = UUID(), kind: ClipKind, title: String? = nil, text: String,
                recognizedText: String? = nil, linkTitle: String? = nil,
                sourceID: String? = nil, sourceName: String? = nil, deviceName: String? = nil, createdAt: Date = Date(),
                boardID: UUID? = nil, position: Double = 0, inHistory: Bool = true,
                fingerprint: String = UUID().uuidString) {
        self.id = id
        self.kind = kind
        self.title = title
        self.text = text
        self.recognizedText = recognizedText
        self.linkTitle = linkTitle
        self.sourceID = sourceID
        self.sourceName = sourceName
        self.deviceName = deviceName
        self.createdAt = createdAt
        self.boardID = boardID
        self.position = position
        self.inHistory = inHistory
        self.fingerprint = fingerprint
    }

    public var fileURLs: [URL] {
        kind == .file ? text.split(separator: "\n").map { URL(fileURLWithPath: String($0)) } : []
    }

    public var displayTitle: String? {
        if let title, !title.isEmpty { return title }
        if let linkTitle, !linkTitle.isEmpty { return linkTitle }
        return nil
    }

    var searchText: String {
        [title, linkTitle, text, recognizedText, sourceName].compactMap { $0 }
            .joined(separator: "\n").foldedForSearch
    }
}

public struct Board: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    /// Index into the app's board palette.
    public var color: Int
    public var position: Double
    public var isLocked: Bool
    /// The shared folder this board syncs through, or nil for a private board.
    public var sharedVault: String?

    public var isShared: Bool { sharedVault != nil }

    public init(id: UUID = UUID(), name: String, color: Int = 0, position: Double = 0, isLocked: Bool = false, sharedVault: String? = nil) {
        self.id = id
        self.name = name
        self.color = color
        self.position = position
        self.isLocked = isLocked
        self.sharedVault = sharedVault
    }
}

public enum DateFilter: String, CaseIterable, Sendable {
    case today, yesterday, last7Days, last30Days

    public var label: String {
        switch self {
        case .today: "Today"
        case .yesterday: "Yesterday"
        case .last7Days: "Last 7 days"
        case .last30Days: "Last 30 days"
        }
    }

    public func range(now: Date = Date(), calendar: Calendar = .current) -> ClosedRange<Date> {
        let today = calendar.startOfDay(for: now)
        func back(_ days: Int) -> Date { calendar.date(byAdding: .day, value: -days, to: today)! }
        switch self {
        case .today: return today...Date.distantFuture
        case .yesterday: return back(1)...today.addingTimeInterval(-0.001)
        case .last7Days: return back(6)...Date.distantFuture
        case .last30Days: return back(29)...Date.distantFuture
        }
    }
}

public struct ClipQuery: Equatable, Sendable {
    public enum Scope: Equatable, Sendable {
        case history
        case board(UUID)
        /// History and every board that is not locked.
        case everywhere
    }

    public var scope: Scope = .history
    public var words = ""
    public var kinds: Set<ClipKind> = []
    public var sources: Set<String> = []
    public var boards: Set<UUID> = []
    public var devices: Set<String> = []
    public var date: DateFilter?
    public var limit = 300

    public init(scope: Scope = .history, words: String = "") {
        self.scope = scope
        self.words = words
    }

    public var hasFilters: Bool { !kinds.isEmpty || !sources.isEmpty || !boards.isEmpty || !devices.isEmpty || date != nil }
    public var isSearching: Bool { hasFilters || !words.trimmingCharacters(in: .whitespaces).isEmpty }
}

public enum Retention: Int, CaseIterable, Sendable {
    case day = 1, week = 7, month = 30, year = 365, forever = 0

    public var label: String {
        switch self {
        case .day: "1 day"
        case .week: "1 week"
        case .month: "1 month"
        case .year: "1 year"
        case .forever: "Forever"
        }
    }

    public func cutoff(now: Date = Date()) -> Date? {
        self == .forever ? nil : now.addingTimeInterval(-Double(rawValue) * 86_400)
    }
}

extension String {
    public var foldedForSearch: String {
        folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }
}
