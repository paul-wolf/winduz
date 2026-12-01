import SwiftUI
import WinduzCore

struct FavoritesView: View {
    @ObservedObject var state: WindowState
    @State private var helpSections: [HelpSection] = []
    @State private var query: String = ""
    @State private var entries: [ScoredEntry] = []
    @State private var top: [ScoredEntry] = []
    @State private var selectedIndex: Int = 0
    @State private var pinned: Bool = true
    @FocusState private var fieldFocused: Bool

    let onOpen: (_ path: String, _ inFinder: Bool) -> Void
    let onPinToggle: (Bool) -> Void
    let onEscape: () -> Void

    var filtered: [ScoredEntry] {
        if query.isEmpty { return top }
        return Ranker.search(query, in: entries)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                TextField("Filter", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .focused($fieldFocused)
                    .onSubmit { openSelected() }
                    .onChange(of: query) { _, _ in selectedIndex = 0 }
                Button(action: { openSelected(inFinder: true) }) {
                    Image(systemName: "folder")
                }
                .buttonStyle(.borderless)
                .keyboardShortcut(.return, modifiers: .option)
                .help("Open selected in Finder (⌥↩, or ⌥-click a row)")
                Button(action: { state.showHelp.toggle() }) {
                    Image(systemName: state.showHelp ? "questionmark.circle.fill" : "questionmark.circle")
                }
                .buttonStyle(.borderless)
                .keyboardShortcut("/", modifiers: .command)
                .help("Help (⌘/)")
                Button(action: {
                    pinned.toggle()
                    onPinToggle(pinned)
                }) {
                    Image(systemName: pinned ? "pin.fill" : "pin.slash")
                }
                .buttonStyle(.borderless)
                .help(pinned ? "Unpin" : "Pin on top")
            }
            .padding(8)
            Divider()
            if state.showHelp {
                helpPane
            } else {
                ScrollViewReader { proxy in
                    List {
                        ForEach(Array(filtered.enumerated()), id: \.element.path) { idx, entry in
                            row(entry, selected: idx == selectedIndex)
                                .id(idx)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    selectedIndex = idx
                                    onOpen(entry.path, NSEvent.modifierFlags.contains(.option))
                                }
                        }
                    }
                    .listStyle(.plain)
                    .onChange(of: selectedIndex) { _, new in
                        withAnimation(nil) { proxy.scrollTo(new, anchor: .center) }
                    }
                }
            }
        }
        .frame(minWidth: 280, minHeight: 260)
        .onKeyPress(.downArrow) { arrow(1) }
        .onKeyPress(.upArrow)   { arrow(-1) }
        .onKeyPress(.return)    { openSelected(); return .handled }
        .onKeyPress(.escape) {
            if state.showHelp {
                state.showHelp = false
            } else if query.isEmpty {
                onEscape()
            } else {
                query = ""
            }
            return .handled
        }
        .onAppear {
            reload()
            fieldFocused = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .winduzFavoritesChanged)) { _ in
            reload()
        }
        // The panel is built once and only hidden, so pick up new visits each time it comes forward.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            reload()
        }
    }

    private var helpPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(helpSections, id: \.title) { section in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(section.title.uppercased())
                                .font(.caption2.bold())
                            if let detail = section.detail {
                                Text(detail).font(.caption2)
                            }
                        }
                        .foregroundColor(.secondary)
                        ForEach(section.items, id: \.key) { item in
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.key)
                                    .font(.system(.body, design: .monospaced))
                                    .textSelection(.enabled)
                                Text(item.desc)
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        // Re-scan each time so edits to .zshrc show up without a restart.
        .onAppear { helpSections = Help.sections() }
    }

    @ViewBuilder
    private func row(_ entry: ScoredEntry, selected: Bool) -> some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(entry.name)
                    if let note = entry.note {
                        Text(note)
                            .font(.caption)
                            .foregroundColor(selected ? .white.opacity(0.8) : .secondary)
                            .lineLimit(1)
                    }
                }
                Text(entry.path)
                    .font(.caption)
                    .foregroundColor(selected ? .white.opacity(0.8) : .secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            if entry.isFavorite {
                Image(systemName: "star.fill")
                    .font(.caption2)
                    .foregroundColor(selected ? .white.opacity(0.6) : .secondary)
            }
        }
        .padding(.vertical, 2)
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(selected ? Color.accentColor : Color.clear)
        .foregroundColor(selected ? .white : .primary)
        .cornerRadius(4)
    }

    /// Arrows scroll the help pane when it is showing, so leave them unhandled there.
    private func arrow(_ delta: Int) -> KeyPress.Result {
        guard !state.showHelp else { return .ignored }
        move(delta)
        return .handled
    }

    private func move(_ delta: Int) {
        let count = filtered.count
        guard count > 0 else { selectedIndex = 0; return }
        selectedIndex = max(0, min(count - 1, selectedIndex + delta))
    }

    private func openSelected(inFinder: Bool = false) {
        guard !state.showHelp, filtered.indices.contains(selectedIndex) else { return }
        onOpen(filtered[selectedIndex].path, inFinder)
    }

    private func reload() {
        entries = Ranker.allEntries()
        top = Ranker.unifiedList()
        if selectedIndex >= filtered.count { selectedIndex = 0 }
    }
}
