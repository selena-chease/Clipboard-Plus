import ClipboardCore
import SwiftUI

struct ShelfView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        GeometryReader { proxy in
            let isCompact = proxy.size.height < 230
            HStack(spacing: 0) {
                BoardRail(isCompact: isCompact)
                VStack(spacing: 0) {
                    ShelfHeader()
                    if model.showsFilters { FilterBar() }
                    ClipRow(isCompact: isCompact)
                }
            }
            .background(Theme.shelf)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.line))
            .overlay(alignment: .top) { ResizeHandle() }
            .overlay(alignment: .bottom) {
                if let notice = model.notice {
                    Text(notice).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.shelf)
                        .padding(.horizontal, 14).padding(.vertical, 7)
                        .background(Theme.ink, in: RoundedRectangle(cornerRadius: 8)).padding(.bottom, 14)
                }
            }
        }
    }
}

private struct ResizeHandle: View {
    @Environment(AppModel.self) private var model
    @State private var start: (mouse: CGFloat, height: Double)?

    var body: some View {
        Color.clear.frame(height: 8).contentShape(Rectangle())
            .onHover { $0 ? NSCursor.resizeUpDown.push() : NSCursor.pop() }
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global).onChanged { _ in
                let mouse = NSEvent.mouseLocation.y
                let start = start ?? (mouse, model.preferences.shelfHeight)
                self.start = start
                model.preferences.shelfHeight = min(max(start.height + mouse - start.mouse, 170), 560)
                model.windows?.layoutShelf()
            }.onEnded { _ in start = nil })
    }
}

private struct ShelfHeader: View {
    @Environment(AppModel.self) private var model
    @FocusState private var isFocused: Bool

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 10) {
            Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.ink).lineLimit(1)
            if model.preferences.pastesToActiveApp, !DirectPaste.isAllowed {
                Button("Turn on direct paste") { model.closeShelf(); model.windows?.openWelcome() }
                    .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(Theme.accent)
            }
            Spacer(minLength: 12)
            ForEach(suggestions, id: \.label) { suggestion in
                Button(suggestion.label) { suggestion.apply() }.buttonStyle(ChipStyle(isOn: false))
            }
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.faded)
                ForEach(activeFilters, id: \.label) { filter in
                    Button { filter.apply() } label: {
                        HStack(spacing: 4) { Text(filter.label); Image(systemName: "xmark").font(.system(size: 8, weight: .bold)) }
                    }
                    .buttonStyle(ChipStyle(isOn: true)).accessibilityLabel("Remove filter \(filter.label)")
                }
                TextField("Search clips", text: $model.words).textFieldStyle(.plain).focused($isFocused).frame(minWidth: 90)
                if model.isSearching {
                    Button { model.clearSearch() } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(Theme.faded).accessibilityLabel("Clear search")
                }
            }
            .font(.system(size: 13)).padding(.horizontal, 9).frame(height: 28).frame(maxWidth: 380)
            .background(Theme.slip, in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(isFocused ? Theme.accent : Theme.line, lineWidth: isFocused ? 2 : 1))
            Button { model.showsFilters.toggle() } label: {
                Image(systemName: "line.3.horizontal.decrease").frame(width: 28, height: 28)
                    .background(model.showsFilters ? Theme.slip : .clear, in: RoundedRectangle(cornerRadius: 7))
            }
            .buttonStyle(.plain).foregroundStyle(Theme.ink).help("Filters").accessibilityLabel("Filters")
            Menu {
                Button("New Text Clip") { model.windows?.openEditor(for: nil) }
                Button("Start Queue") { model.closeShelf(); model.startQueue() }
                Button("Import Board…") { model.importBoard() }
                Button("Join Shared Board…") { SyncDialogs.join() }
                Divider()
                Button("Settings…") { model.windows?.openSettings() }
            } label: { Image(systemName: "ellipsis") }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().frame(width: 28, height: 28)
                .foregroundStyle(Theme.ink).accessibilityLabel("More")
        }
        .padding(.horizontal, 16).frame(height: 50)
        .onChange(of: model.isSearchFocused) { _, focused in isFocused = focused }
        .onChange(of: isFocused) { _, focused in
            if focused { model.windows?.moveCaretToEnd() }
            if focused != model.isSearchFocused { model.isSearchFocused = focused }
        }
    }

    private var title: String {
        if model.isSearching { return model.clips.count == 1 ? "1 result" : "\(model.clips.count) results" }
        switch model.list {
        case .history: return "History"
        case .suggested: return "Suggested\(model.targetApp?.localizedName.map { " for \($0)" } ?? "")"
        case .board: return model.currentBoard?.name ?? "Board"
        }
    }

    private struct Chip { let label: String; let apply: () -> Void }

    private var activeFilters: [Chip] {
        model.kinds.sorted { $0.rawValue < $1.rawValue }.map { kind in Chip(label: kind.label) { model.kinds.remove(kind) } }
            + model.allSources.filter { model.sources.contains($0.id) }.map { app in Chip(label: app.name) { model.sources.remove(app.id) } }
            + model.boards.filter { model.boardFilter.contains($0.id) }.map { board in Chip(label: board.name) { model.boardFilter.remove(board.id) } }
            + model.devices.sorted().map { device in Chip(label: device) { model.devices.remove(device) } }
            + (model.date.map { [Chip(label: $0.label) { model.date = nil }] } ?? [])
    }

    /// Filters whose name starts with the word being typed.
    private var suggestions: [Chip] {
        guard let last = model.words.split(separator: " ").last.map({ String($0).foldedForSearch }), last.count >= 2, !model.words.hasSuffix(" ") else { return [] }
        func matches(_ name: String) -> Bool { name.foldedForSearch.hasPrefix(last) }
        func chip(_ label: String, _ apply: @escaping () -> Void) -> Chip {
            Chip(label: label) {
                model.words = String(model.words.dropLast(last.count))
                apply()
            }
        }
        let kinds = ClipKind.allCases.filter { matches($0.label) && !model.kinds.contains($0) }.map { kind in chip(kind.label) { model.kinds.insert(kind) } }
        let apps = model.allSources.filter { matches($0.name) && !model.sources.contains($0.id) }.map { app in chip(app.name) { model.sources.insert(app.id) } }
        let boards = model.boards.filter { matches($0.name) && !$0.isLocked && !model.boardFilter.contains($0.id) }.map { board in chip(board.name) { model.boardFilter.insert(board.id) } }
        let dates = DateFilter.allCases.filter { matches($0.label) && model.date != $0 }.map { date in chip(date.label) { model.date = date } }
        let devices = model.allDevices.filter { model.allDevices.count > 1 && matches($0) && !model.devices.contains($0) }.map { device in chip(device) { model.devices.insert(device) } }
        return Array((kinds + apps + boards + devices + dates).prefix(3))
    }
}

struct ChipStyle: ButtonStyle {
    let isOn: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 12)).lineLimit(1).fixedSize()
            .foregroundStyle(isOn ? Theme.shelf : Theme.ink)
            .padding(.horizontal, 8).frame(height: 21)
            .background(isOn ? Theme.ink : Theme.slip, in: RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.line, lineWidth: isOn ? 0 : 1))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

private struct FilterBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                ForEach(ClipKind.allCases, id: \.self) { kind in
                    chip(kind.label, model.kinds.contains(kind)) { model.kinds.formSymmetricDifference([kind]) }
                }
                divider
                ForEach(DateFilter.allCases, id: \.self) { date in
                    chip(date.label, model.date == date) { model.date = model.date == date ? nil : date }
                }
                if model.boards.contains(where: { !$0.isLocked }) { divider }
                ForEach(model.boards.filter { !$0.isLocked }) { board in
                    chip(board.name, model.boardFilter.contains(board.id)) { model.boardFilter.formSymmetricDifference([board.id]) }
                }
                if model.allDevices.count > 1 {
                    divider
                    ForEach(model.allDevices, id: \.self) { device in
                        chip(device, model.devices.contains(device)) { model.devices.formSymmetricDifference([device]) }
                    }
                }
                if !model.allSources.isEmpty { divider }
                ForEach(model.allSources.prefix(20), id: \.id) { app in
                    chip(app.name, model.sources.contains(app.id)) { model.sources.formSymmetricDifference([app.id]) }
                }
            }
            .padding(.horizontal, 16)
        }
        .scrollIndicators(.never).frame(height: 30).padding(.bottom, 6)
    }

    private var divider: some View { Theme.line.frame(width: 1, height: 16).padding(.horizontal, 4) }

    private func chip(_ label: String, _ isOn: Bool, _ toggle: @escaping () -> Void) -> some View {
        Button(label, action: toggle).buttonStyle(ChipStyle(isOn: isOn)).accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

private struct ClipRow: View {
    let isCompact: Bool
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { proxy in
            if model.clips.isEmpty {
                EmptyState().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let height = max(proxy.size.height - 18, 60)
                let width = isCompact ? 170 : min(max(height * 0.98, 190), 300)
                ScrollViewReader { scroller in
                    ScrollView(.horizontal) {
                        LazyHStack(spacing: 12) {
                            ForEach(Array(model.clips.enumerated()), id: \.element.id) { index, clip in
                                ClipCard(clip: clip, index: index, size: CGSize(width: width, height: height), isCompact: isCompact)
                                    .id(clip.id)
                                    .onAppear { model.loadMore(after: clip) }
                            }
                        }
                        .padding(EdgeInsets(top: 2, leading: 16, bottom: 16, trailing: 16))
                    }
                    .scrollIndicators(.never)
                    .onChange(of: model.cursor) { _, id in
                        guard let id else { return }
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) { scroller.scrollTo(id) }
                    }
                }
            }
        }
    }
}

private struct EmptyState: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 8) {
            if model.needsUnlock {
                Text("This board is locked").font(.system(size: 14, weight: .semibold))
                Button("Unlock") { model.unlock() }
            } else {
                Text(title).font(.system(size: 14, weight: .semibold))
                Text(detail).font(.system(size: 12.5)).foregroundStyle(Theme.faded)
            }
        }
        .foregroundStyle(Theme.ink).multilineTextAlignment(.center).padding()
    }

    private var title: String {
        if model.isSearching { return "No clips match" }
        return model.currentBoard == nil ? "Nothing copied yet" : "This board is empty"
    }

    private var detail: String {
        if model.isSearching { return "Try fewer words or remove a filter." }
        return model.currentBoard == nil ? "Copy something in any app and it appears here." : "Drag a clip onto the board's name to keep it here."
    }
}
