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
            for entry in shownEntries {
                let indicator = entry.isFavorite ? "★ " : ""
                let item = NSMenuItem(
                    title: "\(indicator)\(entry.name)  —  \(entry.path)",
                    action: #selector(openFavorite(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = entry.path
                // While searching, show the description: it is often what matched.
                if !query.isEmpty, let note = entry.note {
                    if #available(macOS 14.4, *) { item.subtitle = note } else { item.toolTip = note }
                }
                menu.addItem(item)

                // Shown in place of the item above while ⌥ is held.
                let finderItem = NSMenuItem(
                    title: "\(indicator)\(entry.name)  —  open in Finder",
                    action: #selector(openInFinder(_:)),
                    keyEquivalent: ""
                )
                finderItem.target = self
                finderItem.representedObject = entry.path
                finderItem.keyEquivalentModifierMask = .option
                finderItem.isAlternate = true
                menu.addItem(finderItem)
            }
        }
        menu.addItem(.separator())
        let dedupeItem = NSMenuItem(title: "Close Duplicate Finder Windows", action: #selector(closeDuplicateFinderWindows), keyEquivalent: "")
        dedupeItem.target = self
        menu.addItem(dedupeItem)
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
        do {
            try Finder.closeDuplicateWindows()
        } catch {
            NSLog("winduz: close duplicate Finder windows: \(error)")
            let alert = NSAlert()
            alert.messageText = "Couldn't close duplicate Finder windows"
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
