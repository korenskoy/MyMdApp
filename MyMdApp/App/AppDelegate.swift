import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSMenuItemValidation {
    private var settingsWindow: NSWindow?
    private var recentMenu: NSMenu?
    private var observers: [NSObjectProtocol] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.mainMenu = buildMainMenu()

        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: .languageDidChange, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            NSApp.mainMenu = self.buildMainMenu()
            self.settingsWindow?.title = L10n.t("settings.title")
        })

        WindowManager.shared.start()
        QuickLookManager.shared.activateIfNeeded()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        WindowManager.shared.handleOpenFromSystem(urls)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        WindowManager.shared.applicationShouldTerminate()
    }

    func applicationWillTerminate(_ notification: Notification) {
        WindowManager.shared.saveSessionNow()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            if WindowManager.shared.windows.isEmpty {
                WindowManager.shared.showStartWindow()
            } else if let controller = WindowManager.shared.activeController {
                controller.window?.makeKeyAndOrderFront(nil)
            }
        }
        return true
    }

    // MARK: - Menu

    private func makeItem(
        _ title: String,
        _ action: Selector?,
        key: String = "",
        modifiers: NSEvent.ModifierFlags = [.command],
        target: AnyObject? = nil,
        tag: Int = 0
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        if let target { item.target = target }
        item.tag = tag
        return item
    }

    private func buildMainMenu() -> NSMenu {
        let mainMenu = NSMenu()
        mainMenu.autoenablesItems = true

        // App menu
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenuItem.submenu = appMenu
        appMenu.addItem(makeItem(L10n.t("menu.about"), #selector(NSApplication.orderFrontStandardAboutPanel(_:)), target: NSApp))
        appMenu.addItem(.separator())
        appMenu.addItem(makeItem(L10n.t("menu.settings"), #selector(showSettings(_:)), key: ",", target: self))
        appMenu.addItem(.separator())
        let servicesItem = makeItem(L10n.t("menu.services"), nil)
        let servicesMenu = NSMenu(title: L10n.t("menu.services"))
        servicesItem.submenu = servicesMenu
        NSApp.servicesMenu = servicesMenu
        appMenu.addItem(servicesItem)
        appMenu.addItem(.separator())
        appMenu.addItem(makeItem(L10n.t("menu.hide"), #selector(NSApplication.hide(_:)), key: "h", target: NSApp))
        appMenu.addItem(makeItem(L10n.t("menu.hideOthers"), #selector(NSApplication.hideOtherApplications(_:)), key: "h", modifiers: [.command, .option], target: NSApp))
        appMenu.addItem(makeItem(L10n.t("menu.showAll"), #selector(NSApplication.unhideAllApplications(_:)), target: NSApp))
        appMenu.addItem(.separator())
        appMenu.addItem(makeItem(L10n.t("menu.quit"), #selector(NSApplication.terminate(_:)), key: "q", target: NSApp))

        // File menu
        let fileMenuItem = NSMenuItem()
        mainMenu.addItem(fileMenuItem)
        let fileMenu = NSMenu(title: L10n.t("menu.file"))
        fileMenuItem.submenu = fileMenu
        fileMenu.addItem(makeItem(L10n.t("menu.newWindow"), #selector(newWindowAction(_:)), key: "n", target: self))
        fileMenu.addItem(makeItem(L10n.t("menu.newTab"), #selector(newTabAction(_:)), key: "t", target: self))
        fileMenu.addItem(makeItem(L10n.t("menu.open"), #selector(openDocumentAction(_:)), key: "o", target: self))
        let recentItem = makeItem(L10n.t("menu.openRecent"), nil)
        let recent = NSMenu(title: L10n.t("menu.openRecent"))
        recent.delegate = self
        recentItem.submenu = recent
        recentMenu = recent
        fileMenu.addItem(recentItem)
        fileMenu.addItem(.separator())
        fileMenu.addItem(makeItem(L10n.t("menu.save"), #selector(saveDocumentAction(_:)), key: "s", target: self))
        fileMenu.addItem(makeItem(L10n.t("menu.saveAs"), #selector(saveDocumentAsAction(_:)), key: "s", modifiers: [.command, .shift], target: self))
        fileMenu.addItem(makeItem(L10n.t("menu.revert"), #selector(revertDocumentAction(_:)), target: self))
        fileMenu.addItem(.separator())
        fileMenu.addItem(makeItem(L10n.t("menu.closeTab"), #selector(closeTabAction(_:)), key: "w", target: self))
        fileMenu.addItem(makeItem(L10n.t("menu.closeWindow"), #selector(closeWindowAction(_:)), key: "w", modifiers: [.command, .shift], target: self))

        // Edit menu
        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: L10n.t("menu.edit"))
        editMenuItem.submenu = editMenu
        editMenu.addItem(makeItem(L10n.t("menu.undo"), #selector(undo(_:)), key: "z", target: self))
        editMenu.addItem(makeItem(L10n.t("menu.redo"), #selector(redo(_:)), key: "z", modifiers: [.command, .shift], target: self))
        editMenu.addItem(.separator())
        editMenu.addItem(makeItem(L10n.t("menu.cut"), #selector(NSText.cut(_:)), key: "x"))
        editMenu.addItem(makeItem(L10n.t("menu.copy"), #selector(NSText.copy(_:)), key: "c"))
        editMenu.addItem(makeItem(L10n.t("menu.paste"), #selector(NSText.paste(_:)), key: "v"))
        editMenu.addItem(makeItem(L10n.t("menu.delete"), #selector(NSText.delete(_:))))
        editMenu.addItem(makeItem(L10n.t("menu.selectAll"), #selector(NSText.selectAll(_:)), key: "a"))
        editMenu.addItem(.separator())
        let findItem = makeItem(L10n.t("menu.find"), nil)
        let findMenu = NSMenu(title: L10n.t("menu.find"))
        findItem.submenu = findMenu
        findMenu.addItem(makeItem(L10n.t("menu.findReplace"), #selector(findAction(_:)), key: "f", modifiers: [.command, .option], target: self, tag: NSTextFinder.Action.showReplaceInterface.rawValue))
        findMenu.addItem(makeItem(L10n.t("menu.findNext"), #selector(findAction(_:)), key: "g", target: self, tag: NSTextFinder.Action.nextMatch.rawValue))
        findMenu.addItem(makeItem(L10n.t("menu.findPrevious"), #selector(findAction(_:)), key: "g", modifiers: [.command, .shift], target: self, tag: NSTextFinder.Action.previousMatch.rawValue))
        findMenu.addItem(makeItem(L10n.t("menu.useSelectionForFind"), #selector(findAction(_:)), key: "e", target: self, tag: NSTextFinder.Action.setSearchString.rawValue))
        findMenu.addItem(.separator())
        findMenu.addItem(makeItem(L10n.t("menu.find"), #selector(findAction(_:)), key: "f", target: self, tag: NSTextFinder.Action.showFindInterface.rawValue))
        editMenu.addItem(findItem)

        // View menu
        let viewMenuItem = NSMenuItem()
        mainMenu.addItem(viewMenuItem)
        let viewMenu = NSMenu(title: L10n.t("menu.view"))
        viewMenuItem.submenu = viewMenu
        viewMenu.addItem(makeItem(L10n.t("menu.modeSource"), #selector(modeSourceAction(_:)), key: "1", modifiers: [.command, .option], target: self))
        viewMenu.addItem(makeItem(L10n.t("menu.modeSplit"), #selector(modeSplitAction(_:)), key: "2", modifiers: [.command, .option], target: self))
        viewMenu.addItem(makeItem(L10n.t("menu.modeWysiwyg"), #selector(modeWysiwygAction(_:)), key: "3", modifiers: [.command, .option], target: self))
        viewMenu.addItem(.separator())
        viewMenu.addItem(makeItem(L10n.t("menu.toggleWrap"), #selector(toggleWrapAction(_:)), key: "l", modifiers: [.command, .option], target: self))
        viewMenu.addItem(makeItem(L10n.t("menu.toggleLineNumbers"), #selector(toggleLineNumbersAction(_:)), key: "n", modifiers: [.command, .option], target: self))
        viewMenu.addItem(.separator())
        viewMenu.addItem(makeItem(L10n.t("menu.toggleTheme"), #selector(toggleThemeAction(_:)), key: "l", modifiers: [.command, .shift], target: self))

        // Format menu
        let formatMenuItem = NSMenuItem()
        mainMenu.addItem(formatMenuItem)
        let formatMenu = NSMenu(title: L10n.t("menu.format"))
        formatMenuItem.submenu = formatMenu
        formatMenu.addItem(makeItem(L10n.t("menu.bold"), #selector(formatBoldAction(_:)), key: "b", target: self))
        formatMenu.addItem(makeItem(L10n.t("menu.italic"), #selector(formatItalicAction(_:)), key: "i", target: self))
        formatMenu.addItem(makeItem(L10n.t("menu.strikethrough"), #selector(formatStrikethroughAction(_:)), key: "x", modifiers: [.command, .shift], target: self))
        formatMenu.addItem(.separator())
        formatMenu.addItem(makeItem(L10n.t("toolbar.normalText"), #selector(formatNormalAction(_:)), key: "0", target: self))
        for level in 1...6 {
            formatMenu.addItem(makeItem(L10n.t("toolbar.headingLevel", level), #selector(formatHeadingAction(_:)), key: "\(level)", target: self, tag: level))
        }
        formatMenu.addItem(.separator())
        formatMenu.addItem(makeItem(L10n.t("menu.bulletList"), #selector(formatBulletListAction(_:)), target: self))
        formatMenu.addItem(makeItem(L10n.t("menu.numberedList"), #selector(formatNumberedListAction(_:)), target: self))
        formatMenu.addItem(makeItem(L10n.t("menu.taskList"), #selector(formatTaskListAction(_:)), target: self))
        formatMenu.addItem(makeItem(L10n.t("menu.quote"), #selector(formatQuoteAction(_:)), target: self))
        formatMenu.addItem(.separator())
        formatMenu.addItem(makeItem(L10n.t("menu.link"), #selector(formatLinkAction(_:)), key: "k", target: self))
        formatMenu.addItem(makeItem(L10n.t("menu.image"), #selector(formatImageAction(_:)), target: self))
        formatMenu.addItem(makeItem(L10n.t("menu.inlineCode"), #selector(formatInlineCodeAction(_:)), key: "c", modifiers: [.command, .shift], target: self))
        formatMenu.addItem(makeItem(L10n.t("menu.codeBlock"), #selector(formatCodeBlockAction(_:)), key: "e", modifiers: [.command, .shift], target: self))
        formatMenu.addItem(.separator())
        formatMenu.addItem(makeItem(L10n.t("menu.table"), #selector(formatTableAction(_:)), target: self))
        formatMenu.addItem(makeItem(L10n.t("menu.horizontalRule"), #selector(formatHorizontalRuleAction(_:)), target: self))

        // Window menu
        let windowMenuItem = NSMenuItem()
        mainMenu.addItem(windowMenuItem)
        let windowMenu = NSMenu(title: L10n.t("menu.window"))
        windowMenuItem.submenu = windowMenu
        NSApp.windowsMenu = windowMenu
        windowMenu.addItem(makeItem(L10n.t("menu.minimize"), #selector(NSWindow.performMiniaturize(_:)), key: "m"))
        windowMenu.addItem(makeItem(L10n.t("menu.zoom"), #selector(NSWindow.performZoom(_:))))
        windowMenu.addItem(.separator())
        windowMenu.addItem(makeItem(L10n.t("menu.bringAllToFront"), #selector(NSApplication.arrangeInFront(_:))))
        windowMenu.addItem(.separator())

        return mainMenu
    }

    // MARK: - Recent files menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === recentMenu else { return }
        menu.removeAllItems()
        let recents = RecentFilesStore.shared.items
        if recents.isEmpty {
            let empty = NSMenuItem(title: L10n.t("menu.noRecent"), action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
            return
        }
        for entry in recents {
            let item = NSMenuItem(title: entry.name, action: #selector(openRecentFileAction(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = entry.path
            item.toolTip = entry.path
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let clear = NSMenuItem(title: L10n.t("menu.clearMenu"), action: #selector(clearRecentFilesAction(_:)), keyEquivalent: "")
        clear.target = self
        menu.addItem(clear)
    }

    @objc private func openRecentFileAction(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        let url = URL(fileURLWithPath: path)
        guard FileManager.default.fileExists(atPath: path) else {
            RecentFilesStore.shared.remove(url)
            return
        }
        WindowManager.shared.openFiles([url], preferredWindow: WindowManager.shared.activeController, newWindowIfNone: true)
    }

    @objc private func clearRecentFilesAction(_ sender: Any?) {
        RecentFilesStore.shared.clear()
    }

    // MARK: - Settings window

    @objc private func showSettings(_ sender: Any?) {
        if settingsWindow == nil {
            let root = SettingsView()
                .environmentObject(SettingsStore.shared)
                .environmentObject(ThemeManager.shared)
            let hosting = NSHostingController(rootView: root)
            let window = NSWindow(contentViewController: hosting)
            window.title = L10n.t("settings.title")
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.isReleasedWhenClosed = false
            window.tabbingMode = .disallowed
            window.center()
            settingsWindow = window
        }
        settingsWindow?.title = L10n.t("settings.title")
        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: - File actions

    @objc private func newWindowAction(_ sender: Any?) {
        WindowManager.shared.newWindow()
    }

    @objc private func newTabAction(_ sender: Any?) {
        WindowManager.shared.newDocument()
    }

    @objc private func openDocumentAction(_ sender: Any?) {
        WindowManager.shared.openFilePanel()
    }

    @objc private func saveDocumentAction(_ sender: Any?) {
        WindowManager.shared.saveActiveDocument()
    }

    @objc private func saveDocumentAsAction(_ sender: Any?) {
        WindowManager.shared.saveActiveDocumentAs()
    }

    @objc private func revertDocumentAction(_ sender: Any?) {
        WindowManager.shared.revertActiveDocument()
    }

    @objc private func undo(_ sender: Any?) {
        WindowManager.shared.performUndo()
    }

    @objc private func redo(_ sender: Any?) {
        WindowManager.shared.performRedo()
    }

    @objc private func closeTabAction(_ sender: Any?) {
        WindowManager.shared.closeActiveTab()
    }

    @objc private func closeWindowAction(_ sender: Any?) {
        WindowManager.shared.closeActiveWindow()
    }

    // MARK: - Find actions

    @objc private func findAction(_ sender: NSMenuItem) {
        if SettingsStore.shared.viewMode == .wysiwyg {
            guard let model = WindowManager.shared.activeDocument?.existingNativeWysiwygModel else { return }
            let action = NSTextFinder.Action(rawValue: sender.tag)
            if action == .showReplaceInterface {
                model.showFind(replacing: true)
            } else if action == .showFindInterface {
                model.showFind(replacing: false)
            } else {
                model.focus()
                NSApp.sendAction(NSSelectorFromString("performTextFinderAction:"), to: nil, from: sender)
            }
            return
        }
        guard let editor = WindowManager.shared.activeEditor else { return }
        editor.textView.window?.makeFirstResponder(editor.textView)
        editor.textView.performTextFinderAction(sender)
    }

    // MARK: - View actions

    @objc private func modeSourceAction(_ sender: Any?) {
        SettingsStore.shared.viewMode = .source
    }

    @objc private func modeSplitAction(_ sender: Any?) {
        SettingsStore.shared.viewMode = .split
    }

    @objc private func modeWysiwygAction(_ sender: Any?) {
        SettingsStore.shared.viewMode = .wysiwyg
    }

    @objc private func toggleWrapAction(_ sender: Any?) {
        WindowManager.shared.toggleWordWrap()
    }

    @objc private func toggleLineNumbersAction(_ sender: Any?) {
        WindowManager.shared.toggleLineNumbers()
    }

    @objc private func toggleThemeAction(_ sender: Any?) {
        ThemeManager.shared.toggleLightDark()
    }

    // MARK: - Format actions

    @objc private func formatBoldAction(_ sender: Any?) { WindowManager.shared.performFormat(.bold) }
    @objc private func formatItalicAction(_ sender: Any?) { WindowManager.shared.performFormat(.italic) }
    @objc private func formatStrikethroughAction(_ sender: Any?) { WindowManager.shared.performFormat(.strikethrough) }
    @objc private func formatNormalAction(_ sender: Any?) { WindowManager.shared.performFormat(.heading(0)) }
    @objc private func formatHeadingAction(_ sender: NSMenuItem) { WindowManager.shared.performFormat(.heading(max(1, min(6, sender.tag)))) }
    @objc private func formatBulletListAction(_ sender: Any?) { WindowManager.shared.performFormat(.bulletList) }
    @objc private func formatNumberedListAction(_ sender: Any?) { WindowManager.shared.performFormat(.numberedList) }
    @objc private func formatTaskListAction(_ sender: Any?) { WindowManager.shared.performFormat(.taskList) }
    @objc private func formatQuoteAction(_ sender: Any?) { WindowManager.shared.performFormat(.quote) }
    @objc private func formatLinkAction(_ sender: Any?) { WindowManager.shared.performFormat(.link) }
    @objc private func formatImageAction(_ sender: Any?) { WindowManager.shared.performFormat(.image) }
    @objc private func formatInlineCodeAction(_ sender: Any?) { WindowManager.shared.performFormat(.inlineCode) }
    @objc private func formatCodeBlockAction(_ sender: Any?) { WindowManager.shared.performFormat(.codeBlock) }
    @objc private func formatTableAction(_ sender: Any?) { WindowManager.shared.performFormat(.table) }
    @objc private func formatHorizontalRuleAction(_ sender: Any?) { WindowManager.shared.performFormat(.horizontalRule) }

    // MARK: - Menu validation

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        let action = menuItem.action
        switch action {
        case #selector(findAction(_:)):
            return WindowManager.shared.activeDocument != nil
        case #selector(undo(_:)), #selector(redo(_:)):
            return WindowManager.shared.activeDocument != nil
        case #selector(formatBoldAction(_:)), #selector(formatItalicAction(_:)), #selector(formatStrikethroughAction(_:)),
             #selector(formatNormalAction(_:)), #selector(formatHeadingAction(_:)), #selector(formatBulletListAction(_:)),
             #selector(formatNumberedListAction(_:)), #selector(formatTaskListAction(_:)), #selector(formatQuoteAction(_:)),
             #selector(formatLinkAction(_:)), #selector(formatImageAction(_:)), #selector(formatInlineCodeAction(_:)),
             #selector(formatCodeBlockAction(_:)), #selector(formatTableAction(_:)), #selector(formatHorizontalRuleAction(_:)),
             #selector(saveDocumentAction(_:)), #selector(saveDocumentAsAction(_:)), #selector(closeTabAction(_:)):
            return WindowManager.shared.activeDocument != nil
        case #selector(revertDocumentAction(_:)):
            return WindowManager.shared.activeDocument?.fileURL != nil
        case #selector(modeSourceAction(_:)):
            menuItem.state = SettingsStore.shared.viewMode == .source ? .on : .off
            return true
        case #selector(modeSplitAction(_:)):
            menuItem.state = SettingsStore.shared.viewMode == .split ? .on : .off
            return true
        case #selector(modeWysiwygAction(_:)):
            menuItem.state = SettingsStore.shared.viewMode == .wysiwyg ? .on : .off
            return true
        case #selector(toggleWrapAction(_:)):
            menuItem.state = SettingsStore.shared.wrapLines ? .on : .off
            return true
        case #selector(toggleLineNumbersAction(_:)):
            menuItem.state = SettingsStore.shared.showLineNumbers ? .on : .off
            return true
        case #selector(openRecentFileAction(_:)), #selector(clearRecentFilesAction(_:)):
            return true
        default:
            return true
        }
    }
}
