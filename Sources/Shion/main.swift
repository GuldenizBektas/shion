import Cocoa
import ApplicationServices
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let store = SessionStore()
    private var mascot: MascotController!
    private var hookServer: HookServer!
    private var watcher: ClaudeAppWatcher!
    private let notifications = NotificationWatcher()
    private var statusItem: NSStatusItem!

    func applicationDidFinishLaunching(_ notification: Notification) {
        watcher = ClaudeAppWatcher { [weak self] snap in
            DispatchQueue.main.async { self?.store.ingestDesktop(snap) }
        }
        mascot = MascotController(store: store) { [weak self] s in self?.open(s) }

        store.onChange = { [weak self] in self?.mascot.refresh() }
        store.onAlert = { [weak self] state, session in self?.mascot.handleAlert(state, session) }

        hookServer = HookServer(path: Paths.socket) { [weak self] data in
            DispatchQueue.main.async { self?.store.ingestHook(data) }
        }
        do { try hookServer.start() } catch { NSLog("Shion: hook socket failed: \(error)") }

        watcher.start()
        notifications.onBanner = { [weak self] texts in
            DispatchQueue.main.async { self?.store.ingestBanner(texts) }
        }
        notifications.start()
        buildStatusItem()

        if !AXIsProcessTrusted() {
            AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        unlink(Paths.socket)
    }

    // MARK: Opening a session

    private static let terminalBundles = [
        "ghostty": "com.mitchellh.ghostty",
        "iTerm.app": "com.googlecode.iterm2",
        "Apple_Terminal": "com.apple.Terminal",
        "vscode": "com.microsoft.VSCode",
        "WarpTerminal": "dev.warp.Warp-Stable",
        "WezTerm": "com.github.wez.wezterm",
    ]

    private func open(_ s: Session) {
        switch s.source {
        case .desktop:
            watcher.open(title: s.title)
        case .code:
            // No TERM_PROGRAM means the Code tab of the Claude desktop app.
            guard let term = s.terminal, !term.isEmpty,
                  let bid = Self.terminalBundles[term] ?? (term.contains(".") ? term : nil),
                  let app = NSRunningApplication.runningApplications(withBundleIdentifier: bid).first else {
                ClaudeAppWatcher.activateClaude()
                return
            }
            app.activate(options: [.activateAllWindows])
            raiseWindow(of: app, matching: s.title)
        }
    }

    /// Best effort: raise the terminal window whose title mentions the project folder.
    private func raiseWindow(of app: NSRunningApplication, matching needle: String) {
        guard AXIsProcessTrusted() else { return }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        var value: AnyObject?
        guard AXUIElementCopyAttributeValue(root, kAXWindowsAttribute as CFString, &value) == .success,
              let windows = value as? [AXUIElement] else { return }
        for w in windows {
            var t: AnyObject?
            AXUIElementCopyAttributeValue(w, kAXTitleAttribute as CFString, &t)
            if let title = t as? String, title.localizedCaseInsensitiveContains(needle) {
                AXUIElementPerformAction(w, kAXRaiseAction as CFString)
                return
            }
        }
    }

    // MARK: Menu bar

    private func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "sparkle", accessibilityDescription: "Shion")
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let working = store.sessions.values.filter { $0.state == .working }.count
        let header = NSMenuItem(title: working > 0 ? "Shion · \(working) oturum çalışıyor" : "Shion", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())

        menu.addItem(item(mascot.hiddenByUser ? "Shion'u göster" : "Shion'u gizle", #selector(toggleVisible)))
        menu.addItem(.separator())

        let sound = item("Ses efektleri", #selector(toggleSound))
        sound.state = Prefs.sound ? .on : .off
        menu.addItem(sound)

        let sizeItem = NSMenuItem(title: "Boyut", action: nil, keyEquivalent: "")
        let sizeMenu = NSMenu()
        for (name, value) in [("Küçük", 80.0), ("Normal", 120.0), ("Büyük", 160.0)] {
            let i = item(name, #selector(setSize(_:)))
            i.tag = Int(value)
            i.state = Int(Prefs.size) == Int(value) ? .on : .off
            sizeMenu.addItem(i)
        }
        sizeItem.submenu = sizeMenu
        menu.addItem(sizeItem)

        menu.addItem(item("Konumu sıfırla", #selector(resetPosition)))

        let login = item("Girişte başlat", #selector(toggleLogin))
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)

        if !AXIsProcessTrusted() {
            menu.addItem(.separator())
            menu.addItem(item("Erişilebilirlik izni ver…", #selector(openAXSettings)))
        }

        menu.addItem(.separator())
        menu.addItem(item("Çıkış", #selector(quit), key: "q"))
    }

    private func item(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.target = self
        return i
    }

    @objc private func toggleSound() { Prefs.sound.toggle() }
    @objc private func toggleVisible() {
        if mascot.hiddenByUser { mascot.showMascot() } else { mascot.hideMascot() }
    }
    @objc private func setSize(_ sender: NSMenuItem) { mascot.setSize(CGFloat(sender.tag)) }
    @objc private func resetPosition() { mascot.resetPosition() }
    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            let a = NSAlert()
            a.messageText = "Girişte başlatma ayarlanamadı"
            a.informativeText = error.localizedDescription
            a.runModal()
        }
    }

    @objc private func openAXSettings() {
        AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
