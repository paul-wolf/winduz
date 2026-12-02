import AppKit
import Carbon.HIToolbox
import Foundation
import WinduzCore

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSSearchFieldDelegate {
    var statusItem: NSStatusItem!
    let menu = NSMenu()
    let windowController = FloatingWindowController()
    var watcher: FileWatcher?
    var hotKey: GlobalHotKey?
    let saveWatcher = SaveWatcher()

    // Search box at the top of the menu. Kept as one item for the menu's
    // lifetime so it holds focus while the entries below are replaced.
    let searchField = NSSearchField(frame: NSRect(x: 12, y: 4, width: 336, height: 24))
    lazy var searchItem: NSMenuItem = {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 360, height: 32))
        container.autoresizingMask = [.width]
        searchField.autoresizingMask = [.width]
        searchField.placeholderString = "Search all directories"
        searchField.delegate = self
        container.addSubview(searchField)
        let item = NSMenuItem()
        item.view = container
        return item
    }()
    private var allEntries: [ScoredEntry] = []
    private var shownEntries: [ScoredEntry] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.title = "📁"

        menu.delegate = self
        statusItem.menu = menu
        rebuildMenu()

        watcher = FileWatcher(url: Store.shared.fileURL) {
            NotificationCenter.default.post(name: .winduzFavoritesChanged, object: nil)
        }
        watcher?.start()
        saveWatcher.start()

        // ⌘⌥W: kVK_ANSI_W = 13, cmdKey | optionKey
        hotKey = GlobalHotKey(keyCode: 13, modifiers: UInt32(cmdKey | optionKey)) { [weak self] in
            self?.windowController.toggle()
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        rebuildMenu()
    }

    func menuWillOpen(_ menu: NSMenu) {
        // The field only has a window once the menu is on screen, and the
        // menu runs its own event-tracking loop, so ask in the common modes.
        RunLoop.main.perform(inModes: [.common]) { [searchField] in
            searchField.window?.makeFirstResponder(searchField)
        }
    }

    private func rebuildMenu() {
        searchField.stringValue = ""
        allEntries = Ranker.allEntries()
        if menu.items.first !== searchItem {
            menu.removeAllItems()
            menu.addItem(searchItem)
        }
        fillMenu()
    }

    /// Replace everything below the search box for the current query.
    private func fillMenu() {
        while menu.items.count > 1 { menu.removeItem(at: 1) }

        let query = searchField.stringValue.trimmingCharacters(in: .whitespaces)
        shownEntries = query.isEmpty
            ? Ranker.unifiedList()
            : Ranker.search(query, in: allEntries, limit: 30)

        if shownEntries.isEmpty {
            let title = query.isEmpty ? "No favorites — add with `wz add`" : "No match"
            let empty = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        } else {
            menu.addItem(.sectionHeader(title: "Directories   ⌥ Finder · ⌘ copy path"))
            let tip = "Click: open in Ghostty+tmux\n⌥-click: open in Finder\n⌘-click: copy path"
            for entry in shownEntries {
                let indicator = entry.isFavorite ? "★ " : ""
                // While searching, show the description: it is often what matched.
                let note = query.isEmpty ? nil : entry.note
                addRow("\(indicator)\(entry.name)  —  \(entry.path)", #selector(openFavorite(_:)),
                       path: entry.path, subtitle: note, tip: tip)
                addRow("\(indicator)\(entry.name)  —  open in Finder", #selector(openInFinder(_:)),
                       path: entry.path, subtitle: note, tip: tip, alternate: .option)
                addRow("\(indicator)\(entry.name)  —  copy path", #selector(copyPath(_:)),
                       path: entry.path, subtitle: note, tip: tip, alternate: .command)
            }
        }
        if query.isEmpty { addRecentlySaved() }
        menu.addItem(.separator())
        let dedupeItem = NSMenuItem(title: "Close Duplicate Finder Windows", action: #selector(closeDuplicateFinderWindows), keyEquivalent: "")
        dedupeItem.target = self
        menu.addItem(dedupeItem)
        let closeAllItem = NSMenuItem(title: "Close All Finder Windows", action: #selector(closeAllFinderWindows), keyEquivalent: "")
        closeAllItem.target = self
        menu.addItem(closeAllItem)
        let showItem = NSMenuItem(title: "Show Window", action: #selector(toggleWindow), keyEquivalent: "w")
        showItem.target = self
        menu.addItem(showItem)
        let helpItem = NSMenuItem(title: "Help", action: #selector(showHelp), keyEquivalent: "/")
        helpItem.target = self
        menu.addItem(helpItem)
        menu.addItem(NSMenuItem(
            title: "Quit Winduz",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        ))
    }

    /// The last few files saved anywhere under ~; click reveals one in Finder,
    /// ⌥-click opens its folder in Ghostty+tmux, ⌘-click copies its path.
    private func addRecentlySaved() {
        let saves = SaveLog.shared.recent(limit: 6)
        guard !saves.isEmpty else { return }
        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title: "Recently Saved   ⌥ Ghostty · ⌘ copy path"))
        let tip = "Click: reveal in Finder\n⌥-click: open folder in Ghostty+tmux\n⌘-click: copy path"
        for save in saves {
            let name = (save.path as NSString).lastPathComponent
            let folder = ((save.path as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath
            addRow("\(name)  —  \(History.ago(save.ts))", #selector(revealSaved(_:)),
                   path: save.path, subtitle: folder, tip: tip)
            addRow("\(name)  —  open folder in Ghostty", #selector(openSavedFolder(_:)),
                   path: save.path, subtitle: folder, tip: tip, alternate: .option)
            addRow("\(name)  —  copy path", #selector(copyPath(_:)),
                   path: save.path, subtitle: folder, tip: tip, alternate: .command)
        }
    }

    /// One row acting on `path`. With `alternate`, it replaces the row before
    /// it while that modifier is held. `tip` (the row's click and modifier
    /// actions) shows on hover, so the modifiers can be discovered.
    private func addRow(
        _ title: String, _ action: Selector, path: String, subtitle: String?, tip: String,
        alternate modifier: NSEvent.ModifierFlags? = nil
    ) {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.representedObject = path
        var tip = tip
        if let subtitle {
            if #available(macOS 14.4, *) { item.subtitle = subtitle } else { tip = subtitle + "\n\n" + tip }
        }
        item.toolTip = tip
        if let modifier {
            item.keyEquivalentModifierMask = modifier
            item.isAlternate = true
        }
        menu.addItem(item)
    }

    @objc func revealSaved(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        Finder.reveal(path)
    }

    @objc func copyPath(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        Clipboard.copy(path)
    }

    @objc func openSavedFolder(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        Launcher.openPath((path as NSString).deletingLastPathComponent)
    }

    func controlTextDidChange(_ notification: Notification) {
        fillMenu()
    }

    /// Enter in the search box opens the top result; ⌥Enter opens it in Finder.
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        let inFinder = selector == #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:))
        guard inFinder || selector == #selector(NSResponder.insertNewline(_:)),
              let first = shownEntries.first else { return false }
        menu.cancelTracking()
        Launcher.openPath(first.path, inFinder: inFinder)
        return true
    }

    @objc func toggleWindow() {
        windowController.toggle()
    }

    @objc func showHelp() {
        windowController.showHelp()
    }

    @objc func openFavorite(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        Launcher.openPath(path)
    }

    @objc func openInFinder(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        Launcher.openPath(path, inFinder: true)
    }

    @objc func closeDuplicateFinderWindows() {
        runFinderScript("close duplicate Finder windows") { try Finder.closeDuplicateWindows() }
    }

    @objc func closeAllFinderWindows() {
        runFinderScript("close all Finder windows") { try Finder.closeAllWindows() }
    }

    private func runFinderScript(_ what: String, _ body: () throws -> Int) {
        do {
            _ = try body()
        } catch {
            NSLog("winduz: \(what): \(error)")
            let alert = NSAlert()
            alert.messageText = "Couldn't \(what)"
            alert.informativeText = "\(error)"
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
