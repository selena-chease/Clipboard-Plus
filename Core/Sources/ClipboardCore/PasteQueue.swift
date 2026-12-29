import Foundation

/// Clips waiting to be pasted one after another, front first.
public struct PasteQueue: Equatable, Sendable {
    public private(set) var clips: [Clip] = []
    /// Newest first: new clips join the front.
    public private(set) var isReversed = false
    public var pastesPlainText = false
    private var undoStack: [[Clip]] = []

    public init() {}

    public var next: Clip? { clips.first }
    public var canUndo: Bool { !undoStack.isEmpty }

    private mutating func remember() {
        undoStack.append(clips)
        if undoStack.count > 50 { undoStack.removeFirst() }
    }

    public mutating func add(_ new: [Clip]) {
        let fresh = new.filter { clip in !clips.contains { $0.id == clip.id } }
        if isReversed { clips.insert(contentsOf: fresh.reversed(), at: 0) } else { clips += fresh }
    }

    @discardableResult
    public mutating func take(_ id: UUID? = nil) -> Clip? {
        guard let index = id.map({ id in clips.firstIndex { $0.id == id } }) ?? clips.indices.first else { return nil }
        remember()
        return clips.remove(at: index)
    }

    public mutating func takeAll() -> [Clip] {
        guard !clips.isEmpty else { return [] }
        remember()
        defer { clips = [] }
        return clips
    }

    public mutating func move(_ id: UUID, before target: UUID) {
        guard id != target, let from = clips.firstIndex(where: { $0.id == id }),
              let to = clips.firstIndex(where: { $0.id == target }) else { return }
        remember()
        let clip = clips.remove(at: from)
        clips.insert(clip, at: to)
    }

    public mutating func reverse() {
        remember()
        isReversed.toggle()
        clips.reverse()
    }

    /// Restores the list as it was before the last change. Clips added since then stay.
    public mutating func undo() {
        guard let previous = undoStack.popLast() else { return }
        let added = clips.filter { clip in !previous.contains { $0.id == clip.id } }
        clips = previous + added
    }
}
