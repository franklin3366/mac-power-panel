import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let model = PanelModel()
    private var window: NSWindow?
    private var eventMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMenus()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 920, height: 710),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false
        )
        window.title = "Mac 电源面板"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(red: 0.051, green: 0.077, blue: 0.075, alpha: 1)
        window.contentView = NSHostingView(rootView: PanelView(model: model))
        window.contentMinSize = NSSize(width: 850, height: 700)
        window.isReleasedWhenClosed = false
        window.setFrameAutosaveName("MacPowerPanel")
        window.center()
        self.window = window

        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else { return event }
            let code = event.keyCode
            let key = event.charactersIgnoringModifiers?.lowercased()
            let repeated = event.isARepeat
            let handled = MainActor.assumeIsolated {
                self?.handleKey(key, code: code, repeated: repeated) ?? false
            }
            return handled ? nil : event
        }
        showPanel()
        model.start()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showPanel()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let eventMonitor { NSEvent.removeMonitor(eventMonitor) }
        model.shutdown()
    }

    @objc private func showPanel() {
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    private func handleKey(_ key: String?, code: UInt16, repeated: Bool) -> Bool {
        guard let window, window.isKeyWindow, window.attachedSheet == nil,
              !model.editingSleepPlan, !model.editingIdleTimers else { return false }
        if code == 123 || code == 124 {
            model.changeDuration(code == 123 ? -1 : 1)
            return true
        }
        guard let key else { return false }
        if key == "r" {
            if !repeated { model.refresh() }
            return true
        }
        if let action = PanelAction(rawValue: key) {
            if !repeated { model.perform(action) }
            return true
        }
        return false
    }

    private func buildMenus() {
        let menu = NSMenu()
        let applicationItem = NSMenuItem()
        menu.addItem(applicationItem)
        let application = NSMenu()
        applicationItem.submenu = application
        application.addItem(withTitle: "关于 Mac 电源面板", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        application.addItem(.separator())
        application.addItem(withTitle: "隐藏 Mac 电源面板", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        application.addItem(withTitle: "退出 Mac 电源面板", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let windowItem = NSMenuItem()
        menu.addItem(windowItem)
        let windows = NSMenu(title: "窗口")
        windowItem.submenu = windows
        let show = NSMenuItem(title: "打开电源面板", action: #selector(showPanel), keyEquivalent: "o")
        show.target = self
        windows.addItem(show)
        windows.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windows.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        NSApp.windowsMenu = windows
        NSApp.mainMenu = menu
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.setActivationPolicy(.regular)
app.delegate = delegate
app.run()
