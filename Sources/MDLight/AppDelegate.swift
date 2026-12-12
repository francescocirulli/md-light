import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = MainMenuBuilder.build()

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            guard NSApp.windows.isEmpty, NSDocumentController.shared.documents.isEmpty else { return }
            NSDocumentController.shared.newDocument(nil)
        }
    }

    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool {
        true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme == "mdlight" {
            handleDeepLink(url)
        }
    }

    // mdlight://open?file=/path/to/doc.md&heading=Section%20Name
    private func handleDeepLink(_ url: URL) {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let filePath = components.queryItems?.first(where: { $0.name == "file" })?.value, !filePath.isEmpty else {
            return
        }
        let heading = components.queryItems?.first(where: { $0.name == "heading" })?.value
        let fileURL = URL(fileURLWithPath: (filePath as NSString).expandingTildeInPath)

        NSDocumentController.shared.openDocument(withContentsOf: fileURL, display: true) { document, _, error in
            if let error {
                NSAlert(error: error).runModal()
                return
            }
            NSApp.activate(ignoringOtherApps: true)
            document?.windowControllers.first?.window?.makeKeyAndOrderFront(nil)
            if let heading, !heading.isEmpty,
               let controller = document?.windowControllers.first as? MarkdownWindowController {
                controller.jumpToHeading(named: heading)
            }
        }
    }

    func application(_ sender: NSApplication, openFile filename: String) -> Bool {
        let url = URL(fileURLWithPath: filename)
        NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { document, _, error in
            if let error {
                NSAlert(error: error).runModal()
                return
            }
            document?.showWindows()
            document?.windowControllers.first?.window?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
        return true
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if flag {
            NSApp.windows.first?.makeKeyAndOrderFront(nil)
        } else if let document = NSDocumentController.shared.documents.first {
            document.showWindows()
            document.windowControllers.first?.window?.makeKeyAndOrderFront(nil)
        } else {
            NSDocumentController.shared.newDocument(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
        return true
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        true
    }

    @objc func toggleOutline(_ sender: Any?) {
        activeMarkdownWindowController()?.toggleOutline()
    }

    @objc func toggleHighlighterMode(_ sender: Any?) {
        activeMarkdownWindowController()?.toggleHighlighterMode()
    }

    @objc func toggleStats(_ sender: Any?) {
        activeMarkdownWindowController()?.toggleStats()
    }

    @objc func selectReaderMode(_ sender: Any?) {
        activeMarkdownWindowController()?.selectReaderMode(sender)
    }

    @objc func selectEditorMode(_ sender: Any?) {
        activeMarkdownWindowController()?.selectEditorMode(sender)
    }

    @objc func selectSplitMode(_ sender: Any?) {
        activeMarkdownWindowController()?.selectSplitMode(sender)
    }

    @objc func selectSansFont(_ sender: Any?) {
        activeMarkdownWindowController()?.setReaderFont(.sans)
    }

    @objc func selectSerifFont(_ sender: Any?) {
        activeMarkdownWindowController()?.setReaderFont(.serif)
    }

    @objc func selectMonoFont(_ sender: Any?) {
        activeMarkdownWindowController()?.setReaderFont(.mono)
    }

    @objc func largerText(_ sender: Any?) {
        activeMarkdownWindowController()?.stepTextSize(by: 1)
    }

    @objc func smallerText(_ sender: Any?) {
        activeMarkdownWindowController()?.stepTextSize(by: -1)
    }

    @objc func selectSmallFontSize(_ sender: Any?) {
        activeMarkdownWindowController()?.setReaderFontSize(15)
    }

    @objc func selectDefaultFontSize(_ sender: Any?) {
        activeMarkdownWindowController()?.setReaderFontSize(17)
    }

    @objc func selectLargeFontSize(_ sender: Any?) {
        activeMarkdownWindowController()?.setReaderFontSize(21)
    }

    @objc func selectNarrowWidth(_ sender: Any?) {
        activeMarkdownWindowController()?.setReaderLineWidth(620)
    }

    @objc func selectComfortWidth(_ sender: Any?) {
        activeMarkdownWindowController()?.setReaderLineWidth(760)
    }

    @objc func selectWideWidth(_ sender: Any?) {
        activeMarkdownWindowController()?.setReaderLineWidth(920)
    }

    @objc func selectFullWidth(_ sender: Any?) {
        activeMarkdownWindowController()?.setReaderLineWidth(1400)
    }

    @objc func selectSystemTheme(_ sender: Any?) {
        activeMarkdownWindowController()?.setReaderTheme(.system)
    }

    @objc func selectLightTheme(_ sender: Any?) {
        activeMarkdownWindowController()?.setReaderTheme(.light)
    }

    @objc func selectSepiaTheme(_ sender: Any?) {
        activeMarkdownWindowController()?.setReaderTheme(.sepia)
    }

    @objc func selectDarkTheme(_ sender: Any?) {
        activeMarkdownWindowController()?.setReaderTheme(.dark)
    }

    private func activeMarkdownWindowController() -> MarkdownWindowController? {
        if let controller = NSApp.keyWindow?.windowController as? MarkdownWindowController {
            return controller
        }
        if let controller = NSApp.mainWindow?.windowController as? MarkdownWindowController {
            return controller
        }
        return NSDocumentController.shared.documents
            .flatMap(\.windowControllers)
            .compactMap { $0 as? MarkdownWindowController }
            .first
    }
}

enum RecentDocumentsStore {
    private static let key = "recentDocumentPaths"
    private static let limit = 10

    static func note(_ url: URL) {
        var paths = UserDefaults.standard.stringArray(forKey: key) ?? []
        paths.removeAll { $0 == url.path }
        paths.insert(url.path, at: 0)
        UserDefaults.standard.set(Array(paths.prefix(limit)), forKey: key)
    }

    static func urls() -> [URL] {
        let paths = UserDefaults.standard.stringArray(forKey: key) ?? []
        return paths.filter { FileManager.default.fileExists(atPath: $0) }.map { URL(fileURLWithPath: $0) }
    }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: key)
    }
}

final class RecentDocumentsMenuDelegate: NSObject, NSMenuDelegate {
    // NSMenu.delegate is weak; the shared instance keeps it alive.
    static let shared = RecentDocumentsMenuDelegate()

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        // NSDocumentController only hydrates persisted recents through its own
        // nib-wired menu, so its list starts empty each launch. Merge the live
        // session list with our own persisted store.
        var urls = NSDocumentController.shared.recentDocumentURLs
        for stored in RecentDocumentsStore.urls() where !urls.contains(stored) {
            urls.append(stored)
        }
        urls = Array(urls.prefix(10))

        for url in urls {
            let item = NSMenuItem(title: url.lastPathComponent, action: #selector(openRecentDocument(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = url
            let icon = NSWorkspace.shared.icon(forFile: url.path)
            icon.size = NSSize(width: 16, height: 16)
            item.image = icon
            item.toolTip = url.path
            menu.addItem(item)
        }

        if urls.isEmpty {
            let empty = NSMenuItem(title: "No Recent Documents", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        }

        menu.addItem(.separator())
        let clear = NSMenuItem(title: "Clear Menu", action: #selector(clearRecentDocuments(_:)), keyEquivalent: "")
        clear.target = self
        clear.isEnabled = !urls.isEmpty
        menu.addItem(clear)
    }

    @objc private func openRecentDocument(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, error in
            if let error {
                NSAlert(error: error).runModal()
                return
            }
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    @objc private func clearRecentDocuments(_ sender: Any?) {
        NSDocumentController.shared.clearRecentDocuments(sender)
        RecentDocumentsStore.clear()
    }
}

private enum MainMenuBuilder {
    static func build() -> NSMenu {
        let mainMenu = NSMenu()
        mainMenu.addItem(appMenuItem())
        mainMenu.addItem(fileMenuItem())
        mainMenu.addItem(editMenuItem())
        mainMenu.addItem(viewMenuItem())
        mainMenu.addItem(windowMenuItem())
        return mainMenu
    }

    private static func appMenuItem() -> NSMenuItem {
        let appName = ProcessInfo.processInfo.processName
        let item = NSMenuItem()
        let menu = NSMenu(title: appName)

        menu.addItem(NSMenuItem(title: "About \(appName)", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: ""))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Hide \(appName)", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h"))

        let hideOthers = NSMenuItem(title: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        menu.addItem(hideOthers)

        menu.addItem(NSMenuItem(title: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: ""))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit \(appName)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))

        item.submenu = menu
        return item
    }

    private static func fileMenuItem() -> NSMenuItem {
        let documentController = NSDocumentController.shared
        let item = NSMenuItem()
        let menu = NSMenu(title: "File")

        menu.addItem(menuItem("New", "n", #selector(NSDocumentController.newDocument(_:)), documentController))
        menu.addItem(menuItem("Open...", "o", #selector(NSDocumentController.openDocument(_:)), documentController))

        let recentItem = NSMenuItem(title: "Open Recent", action: nil, keyEquivalent: "")
        let recentMenu = NSMenu(title: "Open Recent")
        // AppKit only auto-populates recents for nib-based menus; programmatic
        // menus must rebuild from recentDocumentURLs on every open.
        recentMenu.autoenablesItems = false
        recentMenu.delegate = RecentDocumentsMenuDelegate.shared
        recentItem.submenu = recentMenu
        menu.addItem(recentItem)
        menu.addItem(.separator())

        menu.addItem(menuItem("Save", "s", #selector(NSDocument.save(_:)), nil))

        let saveAs = menuItem("Save As...", "S", #selector(NSDocument.saveAs(_:)), nil)
        saveAs.keyEquivalentModifierMask = [.command, .shift]
        menu.addItem(saveAs)

        menu.addItem(menuItem("Revert to Saved", "r", Selector(("revertToSaved:")), nil))
        menu.addItem(.separator())
        menu.addItem(menuItem("Export as PDF...", "", #selector(MarkdownDocument.exportAsPDF(_:)), nil))
        menu.addItem(menuItem("Print...", "p", #selector(NSDocument.printDocument(_:)), nil))
        menu.addItem(.separator())
        menu.addItem(menuItem("Close", "w", #selector(NSWindow.performClose(_:)), nil))

        item.submenu = menu
        return item
    }

    private static func editMenuItem() -> NSMenuItem {
        let item = NSMenuItem()
        let menu = NSMenu(title: "Edit")

        menu.addItem(menuItem("Undo", "z", Selector(("undo:")), nil))

        let redo = menuItem("Redo", "Z", Selector(("redo:")), nil)
        redo.keyEquivalentModifierMask = [.command, .shift]
        menu.addItem(redo)

        menu.addItem(.separator())
        menu.addItem(menuItem("Cut", "x", #selector(NSText.cut(_:)), nil))
        menu.addItem(menuItem("Copy", "c", #selector(NSText.copy(_:)), nil))
        menu.addItem(menuItem("Paste", "v", #selector(NSText.paste(_:)), nil))
        menu.addItem(menuItem("Select All", "a", #selector(NSText.selectAll(_:)), nil))
        menu.addItem(.separator())

        let highlight = menuItem("Highlight Selection", "h", #selector(MarkdownWindowController.highlightSelection(_:)), nil)
        highlight.keyEquivalentModifierMask = [.command, .shift]
        menu.addItem(highlight)
        menu.addItem(.separator())

        let findMenu = NSMenu(title: "Find")
        findMenu.addItem(findItem("Find...", "f", .showFindInterface))
        findMenu.addItem(findItem("Find and Replace...", "f", .showReplaceInterface, modifiers: [.command, .option]))
        findMenu.addItem(findItem("Find Next", "g", .nextMatch))
        findMenu.addItem(findItem("Find Previous", "G", .previousMatch, modifiers: [.command, .shift]))
        findMenu.addItem(findItem("Use Selection for Find", "e", .setSearchString))
        let findMenuItem = NSMenuItem(title: "Find", action: nil, keyEquivalent: "")
        findMenuItem.submenu = findMenu
        menu.addItem(findMenuItem)

        item.submenu = menu
        return item
    }

    private static func findItem(_ title: String, _ key: String, _ action: NSTextFinder.Action, modifiers: NSEvent.ModifierFlags = [.command]) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(NSResponder.performTextFinderAction(_:)), keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        item.tag = action.rawValue
        return item
    }

    private static func viewMenuItem() -> NSMenuItem {
        let item = NSMenuItem()
        let menu = NSMenu(title: "View")
        menu.autoenablesItems = false
        let target = NSApp.delegate as AnyObject?

        menu.addItem(menuItem("Reader Mode", "1", #selector(AppDelegate.selectReaderMode(_:)), target))
        menu.addItem(menuItem("Editor Mode", "2", #selector(AppDelegate.selectEditorMode(_:)), target))
        menu.addItem(menuItem("Split Mode", "3", #selector(AppDelegate.selectSplitMode(_:)), target))
        menu.addItem(.separator())
        menu.addItem(menuItem("Toggle Outline", "0", #selector(AppDelegate.toggleOutline(_:)), target))

        let highlighterMode = menuItem("Highlighter Mode", "h", #selector(AppDelegate.toggleHighlighterMode(_:)), target)
        highlighterMode.keyEquivalentModifierMask = [.command, .option]
        menu.addItem(highlighterMode)
        menu.addItem(menuItem("Toggle Statistics", "", #selector(AppDelegate.toggleStats(_:)), target))
        menu.addItem(.separator())

        menu.addItem(menuItem("Larger Text", "=", #selector(AppDelegate.largerText(_:)), target))
        menu.addItem(menuItem("Smaller Text", "-", #selector(AppDelegate.smallerText(_:)), target))
        menu.addItem(submenuItem("Font", [
            menuItem("Sans", "", #selector(AppDelegate.selectSansFont(_:)), target),
            menuItem("Serif", "", #selector(AppDelegate.selectSerifFont(_:)), target),
            menuItem("Mono", "", #selector(AppDelegate.selectMonoFont(_:)), target)
        ]))

        menu.addItem(submenuItem("Font Size", [
            menuItem("Small", "", #selector(AppDelegate.selectSmallFontSize(_:)), target),
            menuItem("Default", "", #selector(AppDelegate.selectDefaultFontSize(_:)), target),
            menuItem("Large", "", #selector(AppDelegate.selectLargeFontSize(_:)), target)
        ]))

        menu.addItem(submenuItem("Width", [
            menuItem("Narrow", "", #selector(AppDelegate.selectNarrowWidth(_:)), target),
            menuItem("Comfort", "", #selector(AppDelegate.selectComfortWidth(_:)), target),
            menuItem("Wide", "", #selector(AppDelegate.selectWideWidth(_:)), target),
            menuItem("Full", "", #selector(AppDelegate.selectFullWidth(_:)), target)
        ]))

        menu.addItem(submenuItem("Theme", [
            menuItem("System", "", #selector(AppDelegate.selectSystemTheme(_:)), target),
            menuItem("Light", "", #selector(AppDelegate.selectLightTheme(_:)), target),
            menuItem("Sepia", "", #selector(AppDelegate.selectSepiaTheme(_:)), target),
            menuItem("Dark", "", #selector(AppDelegate.selectDarkTheme(_:)), target)
        ]))

        item.submenu = menu
        return item
    }

    private static func windowMenuItem() -> NSMenuItem {
        let item = NSMenuItem()
        let menu = NSMenu(title: "Window")
        menu.addItem(menuItem("Minimize", "m", #selector(NSWindow.miniaturize(_:)), nil))
        menu.addItem(menuItem("Zoom", "", #selector(NSWindow.zoom(_:)), nil))
        item.submenu = menu
        NSApp.windowsMenu = menu
        return item
    }

    private static func menuItem(_ title: String, _ key: String, _ action: Selector?, _ target: AnyObject?) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = target
        return item
    }

    private static func submenuItem(_ title: String, _ children: [NSMenuItem]) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let menu = NSMenu(title: title)
        children.forEach(menu.addItem)
        item.submenu = menu
        return item
    }
}
