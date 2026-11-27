import Cocoa
import ServiceManagement

class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    static weak var shared: AppDelegate?
    private var hotkeyManager: HotkeyManager?
    private var statusItem: NSStatusItem?
    private var launchAtLoginItem: NSMenuItem?
    private var mcpMenuItems: [MCPClient: NSMenuItem] = [:]
    var openSearchScene: (() -> Void)?
    private var presentingReopenedWindow = false
    private var rebuildWhenSearchWindowOpens = false

    private var mainSearchWindow: NSWindow? {
        NSApp.windows.first { $0.title == "MacEverything" }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Self.shared = self
        MacSearchBridge.initializeLogger()
        NotificationCenter.default.addObserver(
            self, selector: #selector(searchWindowDidBecomeKey(_:)),
            name: NSWindow.didBecomeKeyNotification, object: nil
        )

        let shouldMinimize = Self.shouldStartMinimized()

        // Delay by one frame to let SwiftUI create the window
        DispatchQueue.main.async { [weak self] in
            if shouldMinimize {
                self?.hideSearchWindow()
            } else {
                self?.showSearchWindow()
            }
        }
        hotkeyManager = HotkeyManager()
        hotkeyManager?.register()
        setupStatusBar()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        DispatchQueue.global(qos: .userInitiated).async {
            MacSearchBridge.shared().prepareForTermination()
            DispatchQueue.main.async {
                NSApp.reply(toApplicationShouldTerminate: true)
            }
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Safety net: shutdown is idempotent (compare_exchange_strong guard)
        MacSearchBridge.shared().prepareForTermination()
    }

    // MARK: - Status Bar

    private func setupStatusBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem?.button {
            button.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "MacEverything")
        }

        let menu = NSMenu()
        menu.delegate = self
        menu.addItem(NSMenuItem(title: "Show MacEverything", action: #selector(toggleWindow), keyEquivalent: ""))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Rebuild Index", action: #selector(rebuildIndex), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Shortcut Settings...", action: #selector(openShortcutSettings), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Content Settings...", action: #selector(openContentSettings), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Search Syntax Help...", action: #selector(openSearchSyntaxHelp), keyEquivalent: ""))

        let mcpSubmenu = NSMenu(title: "MCP Integration")
        for client in MCPClient.allCases {
            let item = NSMenuItem(title: client.displayName, action: #selector(toggleMCPClient(_:)), keyEquivalent: "")
            item.representedObject = client
            mcpMenuItems[client] = item
            mcpSubmenu.addItem(item)
        }
        let mcpItem = NSMenuItem(title: "MCP Integration", action: nil, keyEquivalent: "")
        mcpItem.submenu = mcpSubmenu
        menu.addItem(mcpItem)

        menu.addItem(.separator())
        let loginItem = NSMenuItem(title: "Launch at Login", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        launchAtLoginItem = loginItem
        menu.addItem(loginItem)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit MacEverything", action: #selector(quitApp), keyEquivalent: "q"))
        statusItem?.menu = menu
    }

    // MARK: - NSMenuDelegate

    func menuWillOpen(_ menu: NSMenu) {
        if let item = menu.items.first {
            let isVisible = mainSearchWindow?.isVisible ?? false
            item.title = isVisible ? "Hide MacEverything" : "Show MacEverything"
        }
        launchAtLoginItem?.state = SMAppService.mainApp.status == .enabled ? .on : .off
        for (client, item) in mcpMenuItems {
            item.state = MCPConfigManager.isEnabled(for: client) ? .on : .off
        }
    }

    // MARK: - Menu Actions

    @objc func toggleWindow() {
        if mainSearchWindow?.isVisible == true && NSApp.isActive {
            hideSearchWindow()
        } else {
            showSearchWindow()
        }
    }

    func hideSearchWindow() {
        // Do not hide independent settings/help windows along with the popup.
        mainSearchWindow?.orderOut(nil)
    }

    func applicationDidResignActive(_ notification: Notification) {
        hideSearchWindow()
    }

    func showSearchWindow() {
        if let window = mainSearchWindow {
            presentSearchWindow(window)
            return
        }
        guard let openSearchScene else {
            AppLogger.warn("App", "Search scene unavailable when asked to show it")
            return
        }
        presentingReopenedWindow = true
        NSApp.activate(ignoringOtherApps: true)
        openSearchScene()
    }

    @objc private func searchWindowDidBecomeKey(_ notification: Notification) {
        guard presentingReopenedWindow,
              let window = notification.object as? NSWindow,
              window === mainSearchWindow else { return }
        presentSearchWindow(window)
    }

    private func presentSearchWindow(_ window: NSWindow) {
        presentingReopenedWindow = false
        // NSEvent.mouseLocation and NSScreen frames both use AppKit coordinates.
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) }
            ?? window.screen ?? NSScreen.main
        if let frame = screen?.visibleFrame {
            let size = NSSize(width: min(800, frame.width), height: min(520, frame.height))
            window.minSize = NSSize(width: min(600, size.width), height: min(400, size.height))
            window.setFrame(NSRect(x: frame.midX - size.width / 2,
                                   y: frame.midY - size.height / 2,
                                   width: size.width, height: size.height), display: true)
        }
        window.level = .floating
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .fullScreenDisallowsTiling]
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        NotificationCenter.default.post(name: .searchPopupShown, object: window)
        if rebuildWhenSearchWindowOpens {
            rebuildWhenSearchWindowOpens = false
            NotificationCenter.default.post(name: .rebuildIndex, object: nil)
        }
    }

    @objc private func rebuildIndex() {
        rebuildWhenSearchWindowOpens = true
        showSearchWindow()
    }

    @objc private func openShortcutSettings() {
        NSApp.activate(ignoringOtherApps: true)
        ShortcutSettingsWindowController.shared.showWindow()
    }

    @objc private func openContentSettings() {
        NSApp.activate(ignoringOtherApps: true)
        ContentSettingsWindowController.shared.showWindow()
    }

    @objc private func openSearchSyntaxHelp() {
        NSApp.activate(ignoringOtherApps: true)
        SearchSyntaxHelpWindowController.shared.showWindow()
    }

    @objc private func toggleMCPClient(_ sender: NSMenuItem) {
        guard let client = sender.representedObject as? MCPClient else { return }
        let currentlyEnabled = MCPConfigManager.isEnabled(for: client)
        MCPConfigManager.setEnabled(!currentlyEnabled, for: client)
        sender.state = !currentlyEnabled ? .on : .off
    }

    @objc private func toggleLaunchAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            AppLogger.error("App", "Failed to toggle launch at login: \(error)")
        }
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    // MARK: - Launch Mode Detection

    private static func shouldStartMinimized() -> Bool {
        if CommandLine.arguments.contains("--minimized") {
            return true
        }
        if let event = NSAppleEventManager.shared().currentAppleEvent,
           event.eventID == kAEOpenApplication,
           event.paramDescriptor(forKeyword: keyAEPropData)?.stringValue == "com.apple.loginwindow" {
            return true
        }
        return false
    }
}
