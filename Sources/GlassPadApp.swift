import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    private var window: NSWindow?
    private var statusItem: NSStatusItem?
    private let viewModel = AppViewModel()

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Stay silently in the menu bar tray (no Dock icon, no window popup) unless explicitly opened
        // or permissions still need initial first-run setup.
        NSApp.setActivationPolicy(.accessory)

        setupApplicationMenu()
        setupMenuBar()

        viewModel.onModeChanged = { [weak self] _ in
            self?.rebuildStatusMenu()
        }
        viewModel.start()
        rebuildStatusMenu()

        // Only auto-open the control panel on first run if macOS permissions aren't granted yet
        if !viewModel.permissions.canControlCursor {
            showMainWindow()
        }
    }

    private func setupApplicationMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu(title: "GlassPad")
        appMenu.addItem(withTitle: "隐藏控制面板", action: #selector(hideMainWindow), keyEquivalent: "h")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "退出 GlassPad（释放触控板）", action: #selector(quitApp), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: "窗口")
        windowMenu.addItem(withTitle: "隐藏控制面板（后台继续运行）", action: #selector(hideMainWindow), keyEquivalent: "w")
        windowMenu.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        NSApp.mainMenu = mainMenu
    }

    func applicationWillTerminate(_ notification: Notification) {
        viewModel.shutdown()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Keep running silently in menu bar tray when control panel is hidden!
        return false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showMainWindow()
        return true
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        hideMainWindow()
        return false
    }

    func windowDidMiniaturize(_ notification: Notification) {
        viewModel.setPanelVisible(false)
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        viewModel.setPanelVisible(true)
    }

    private func ensureMainWindow() -> NSWindow {
        if let existing = window {
            return existing
        }
        let rootView = ContentView(vm: viewModel)
        let hosting = NSHostingView(rootView: rootView)

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 920, height: 680),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = "GlassPad — DIY 电容妙控板"
        win.contentView = hosting
        win.isReleasedWhenClosed = false
        win.delegate = self
        win.center()
        self.window = win
        return win
    }

    private func setupMenuBar() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.statusItem = item
        rebuildStatusMenu()
    }

    func menuWillOpen(_ menu: NSMenu) {
        // Refresh live device/visibility state whenever the user opens the tray menu
        updateMenuItems(menu)
    }

    private func rebuildStatusMenu() {
        guard let item = statusItem else { return }
        if let btn = item.button {
            let img = NSImage(systemSymbolName: viewModel.mode.symbolName, accessibilityDescription: "GlassPad")
            img?.isTemplate = true
            btn.image = img
            btn.title = " " + viewModel.mode.shortTitle
        }

        let menu = NSMenu()
        menu.delegate = self
        updateMenuItems(menu)
        item.menu = menu
    }

    private func updateMenuItems(_ menu: NSMenu) {
        menu.removeAllItems()

        let snap = viewModel.hidController.snapshot()
        let devStatus = snap.seized ? "已连接" : (snap.deviceConnected ? "未接管" : "未检测到设备")
        let titleItem = NSMenuItem(title: "GlassPad · \(viewModel.mode.shortTitle)（\(devStatus)）", action: nil, keyEquivalent: "")
        titleItem.isEnabled = false
        menu.addItem(titleItem)
        menu.addItem(.separator())

        for m in OperatingMode.allCases {
            let mi = NSMenuItem(title: m.title, action: #selector(selectMode(_:)), keyEquivalent: "")
            mi.target = self
            mi.representedObject = m.rawValue
            mi.state = (viewModel.mode == m) ? .on : .off
            menu.addItem(mi)
        }

        menu.addItem(.separator())

        let isVisible = window?.isVisible == true && window?.isMiniaturized == false
        let panelItem = NSMenuItem(
            title: isVisible ? "隐藏控制面板" : "显示控制面板",
            action: #selector(toggleMainWindow),
            keyEquivalent: ","
        )
        panelItem.target = self
        menu.addItem(panelItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出 GlassPad（释放触控板）", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    @objc private func selectMode(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let m = OperatingMode(rawValue: raw) {
            viewModel.setMode(m)
        }
    }

    @objc private func toggleMainWindow() {
        if let win = window, win.isVisible && !win.isMiniaturized {
            hideMainWindow()
        } else {
            showMainWindow()
        }
    }

    @objc private func showMainWindow() {
        let win = ensureMainWindow()
        viewModel.setPanelVisible(true)
        if win.isMiniaturized {
            win.deminiaturize(nil)
        }
        win.orderFrontRegardless()
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func hideMainWindow() {
        window?.orderOut(nil)
        viewModel.setPanelVisible(false)
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}

@main
enum GlassPadMain {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}
