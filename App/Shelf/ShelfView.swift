import ClipboardCore
import SwiftUI

struct ShelfView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        GeometryReader { proxy in
            let isCompact = proxy.size.height < 230
            VStack(spacing: 0) {
                TopBar(isCompact: isCompact)
                if model.showsFilters { FilterBar() }
                ClipRow(isCompact: isCompact)
            }
            .glassPanel(radius: Theme.shelfRadius)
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

private struct TopBar: View {
    let isCompact: Bool
    @Environment(AppModel.self) private var model
    @FocusState private var isFocused: Bool

    private var showsField: Bool { model.isSearchFocused || model.isSearching || model.showsFilters }
    private var needsPermission: Bool { model.preferences.pastesToActiveApp && !DirectPaste.isAllowed }

    var body: some View {
        // The lists sit in the middle and scroll once they no longer fit.
        GeometryReader { proxy in
            ScrollViewReader { scroller in
                ScrollView(.horizontal) {
                    lists.frame(minWidth: proxy.size.width, minHeight: proxy.size.height)
                }
                .scrollIndicators(.never).scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                .onChange(of: model.list) { _, list in
                    if case .board(let id) = list { scroller.scrollTo(id) }
                }
            }
        }
        .padding(.horizontal, 60)
        .overlay(alignment: .trailing) { trailing.padding(.trailing, 18) }
        .frame(height: isCompact ? 44 : 60)
        .onChange(of: model.isSearchFocused) { _, focused in isFocused = focused }
        .onChange(of: isFocused) { _, focused in
            if focused { model.windows?.moveCaretToEnd() }
            if focused != model.isSearchFocused { model.isSearchFocused = focused }
        }
    }

    private var lists: some View {
        HStack(spacing: 8) {
            if showsField {
                searchField
                ForEach(suggestions, id: \.label) { suggestion in
                    Button(suggestion.label) { suggestion.apply() }.buttonStyle(ChipStyle(isOn: false))
                }
            } else {
                Button { model.isSearchFocused = true } label: {
                    Image(systemName: "magnifyingglass").font(.system(size: 15, weight: .medium)).frame(width: 28, height: 28).contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(Theme.ink).help("Search (⌘F)").accessibilityLabel("Search")
            }
            ListBar()
        }
    }

    private var searchField: some View {
        @Bindable var model = model
        return HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.faded)
            ForEach(activeFilters, id: \.label) { filter in
                Button { filter.apply() } label: {
                    HStack(spacing: 4) { Text(filter.label); Image(systemName: "xmark").font(.system(size: 8, weight: .bold)) }
                }
                .buttonStyle(ChipStyle(isOn: true)).accessibilityLabel("Remove filter \(filter.label)")
            }
            TextField("Search clips", text: $model.words).textFieldStyle(.plain).focused($isFocused).frame(width: 150)
                .onAppear { if model.isSearchFocused { isFocused = true } }
            if model.isSearching {
                Text(model.clips.count.formatted() + (model.hasMore ? "+" : "")).foregroundStyle(Theme.faded).monospacedDigit().accessibilityLabel("\(model.clips.count)\(model.hasMore ? " or more" : "") results")
            }
            Button { model.showsFilters.toggle() } label: {
                Image(systemName: "line.3.horizontal.decrease").foregroundStyle(model.showsFilters ? Theme.accent : Theme.ink)
            }
            .buttonStyle(.plain).help("Filters").accessibilityLabel("Filters")
            Button { model.clearSearch() } label: { Image(systemName: "xmark.circle.fill") }
                .buttonStyle(.plain).foregroundStyle(Theme.faded).accessibilityLabel("Clear search")
        }
        .font(.system(size: 13)).padding(.horizontal, 10).frame(height: 28).fixedSize()
        .background(Theme.card.opacity(0.75), in: Capsule())
        .overlay(Capsule().strokeBorder(isFocused ? Theme.accent : Theme.line, lineWidth: isFocused ? 2 : 1))
    }

    private var trailing: some View {
        HStack(spacing: 6) {
            if model.pausedUntil != nil {
                Button { model.resume() } label: { Image(systemName: "pause.circle.fill").font(.system(size: 15)) }
                    .buttonStyle(.plain).foregroundStyle(.orange).help("Paused. Click to resume saving copies.").accessibilityLabel("Resume")
            }
            Menu {
                if needsPermission {
                    Button("Turn On Direct Paste…") { model.closeShelf(); model.windows?.openWelcome() }
                    Divider()
                }
                Button("New Text Clip") { model.windows?.openEditor(for: nil) }
                Button("Start Queue") { model.closeShelf(); model.startQueue() }
                if model.preferences.showsSuggestions {
                    Button("Suggested\(model.targetApp?.localizedName.map { " for \($0)" } ?? "")") { model.clearSearch(); model.list = .suggested }
                }
                Divider()
                Button("Import Board…") { model.importBoard() }
                Button("Join Shared Board…") { SyncDialogs.join() }
                Divider()
                Button("Settings…") { model.windows?.openSettings() }
            } label: { Image(systemName: "ellipsis").font(.system(size: 15, weight: .semibold)) }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().frame(width: 28, height: 28)
                .foregroundStyle(Theme.ink).accessibilityLabel("More")
                .overlay(alignment: .topTrailing) {
                    if needsPermission { Circle().fill(.orange).frame(width: 6, height: 6).offset(x: -1, y: 5).allowsHitTesting(false) }
                }
                .help(needsPermission ? "Direct paste is off" : "More")
        }
    }

    private struct Chip { let label: String; let apply: () -> Void }

    private var activeFilters: [Chip] {
        var chips: [Chip] = []
        chips.append(contentsOf: model.kinds.sorted { $0.rawValue < $1.rawValue }.map { kind in
            Chip(label: kind.label) { model.kinds.remove(kind) }
        })
        chips.append(contentsOf: model.allSources.filter { model.sources.contains($0.id) }.map { app in
            Chip(label: app.name) { model.sources.remove(app.id) }
        })
        chips.append(contentsOf: model.boards.filter { model.boardFilter.contains($0.id) }.map { board in
            Chip(label: board.name) { model.boardFilter.remove(board.id) }
        })
        chips.append(contentsOf: model.devices.sorted().map { device in
            Chip(label: device) { model.devices.remove(device) }
        })
        if let date = model.date {
            chips.append(Chip(label: date.label) { model.date = nil })
        }
        return chips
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
            .foregroundStyle(isOn ? SettingsStyle.onAccent : Theme.ink)
            .padding(.horizontal, 8).frame(height: 21)
            .background(isOn ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Theme.pill), in: Capsule())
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
            .padding(.horizontal, 23)
        }
        .scrollIndicators(.never).frame(height: 24).padding(.bottom, 8)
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
                let bottom: CGFloat = isCompact ? 14 : 23
                let height = max(proxy.size.height - bottom - 6, 60)
                let width = isCompact ? 170 : min(max(height, 190), 340)
                ScrollViewReader { scroller in
                    ScrollView(.horizontal) {
                        LazyHStack(spacing: isCompact ? 14 : 24) {
                            ForEach(Array(model.clips.enumerated()), id: \.element.id) { index, clip in
                                ClipCard(clip: clip, index: index, size: CGSize(width: width, height: height), isCompact: isCompact)
                                    .id(clip.id)
                                    .onAppear { model.loadMore(after: clip) }
                            }
                        }
                        .padding(EdgeInsets(top: 6, leading: 0, bottom: bottom, trailing: 0))
                    }
                    // A margin, not padding: scrolling to a card then leaves room beside it.
                    .contentMargins(.horizontal, 23, for: .scrollContent)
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
