import AppKit
import SwiftUI
import ServiceManagement

enum Pane: String, CaseIterable {
    case general = "General", apps = "Apps", gestures = "Gestures", presenting = "Presenting", about = "About"
    var symbol: String {
        switch self {
        case .general: return "slider.horizontal.3"
        case .apps: return "square.grid.2x2"
        case .gestures: return "hand.point.up.left"
        case .presenting: return "rectangle.on.rectangle"
        case .about: return "info.circle"
        }
    }
}

private final class FinderPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

@MainActor
private final class CommandItem: NSMenuItem {
    private let run: () -> Void
    init(_ title: String, icon: String?, key: String, run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(invoke), keyEquivalent: key)
        target = self
        if let icon { image = NSImage(systemSymbolName: icon, accessibilityDescription: nil) }
    }
    required init(coder: NSCoder) { fatalError("No storyboards") }
    @objc private func invoke() { run() }
}

extension AppModel: NSMenuDelegate, NSWindowDelegate {
    // Both menus must agree on ⌘Q, including during status menu tracking.
    func addAppCommands(to menu: NSMenu) {
        let dismiss = menu.addItem(withTitle: "Return to Menu Bar",
                                   action: #selector(returnToMenuBar(_:)), keyEquivalent: "q")
        dismiss.target = self
        dismiss.keyEquivalentModifierMask = .command
        let quit = menu.addItem(withTitle: "Quit Tucklet",
                                action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        quit.target = NSApp
    }

    @objc private func returnToMenuBar(_ sender: NSMenuItem) {
        // Leave icon rules, timers and the status item owned by the running app.
        closeFinder()
        tourPresented = false
        settings?.close()
    }

    func menuWillOpen(_ menu: NSMenu) { onMenu = true }
    func menuDidClose(_ menu: NSMenu) { onMenu = false }
    func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.delegate = self
        func add(_ name: String, _ icon: String? = nil, key: String = "", _ action: @escaping () -> Void) {
            menu.addItem(CommandItem(name, icon: icon, key: key, run: action))
        }
        let header = NSMenuItem(title: "Tucklet  ·  \(statusText)", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        add(collapsed ? "Show hidden icons" : "Hide icons", collapsed ? "chevron.left" : "chevron.right") { self.toggle() }
        add(presenting ? "Stop presenting and show all" : "Show all icons", "eye") { self.change(.all) }
        if !presenting {
            let pause = NSMenuItem(title: "Show all for…", action: nil, keyEquivalent: "")
            pause.image = NSImage(systemSymbolName: "timer", accessibilityDescription: nil)
            let submenu = NSMenu()
            for minutes in [1, 5, 15, 30, 60] {
                submenu.addItem(CommandItem(minutes == 1 ? "1 minute" : "\(minutes) minutes", icon: nil, key: "") {
                    self.showFor(minutes)
                })
            }
            pause.submenu = submenu
            menu.addItem(pause)
        }
        add("Find an icon…", "magnifyingglass", key: "f") { self.openFinder() }
        if !pendingApps.isEmpty && prefs.newApp == .ask {
            add("Review new apps (\(pendingApps.count))", "bell.badge") { self.openSettings(.apps) }
        }
        menu.addItem(.separator())
        if Self.native {
            let layout = NSMenuItem(title: "Layout  ·  \(prefs.layout.rawValue)", action: nil, keyEquivalent: "")
            layout.image = NSImage(systemSymbolName: prefs.layout.symbol, accessibilityDescription: nil)
            let layouts = NSMenu()
            for choice in Layout.allCases {
                let item = CommandItem(choice.rawValue, icon: choice.symbol, key: "") { self.selectLayout(choice) }
                item.state = choice == prefs.layout ? .on : .off
                layouts.addItem(item)
            }
            layout.submenu = layouts
            menu.addItem(layout)
            add(presenting ? "Stop presenting" : "Start presenting", "rectangle.on.rectangle") {
                self.setPresentation(!self.presenting)
            }
        }
        add(prefs.delay == 0 ? "Enable auto-hide" : "Disable auto-hide", "clock") {
            if self.prefs.delay > 0 {
                UserDefaults.standard.set(self.prefs.delay, forKey: "lastDelay")
                self.prefs.delay = 0
            } else {
                let saved = UserDefaults.standard.integer(forKey: "lastDelay")
                self.prefs.delay = saved > 0 ? saved : 15
            }
        }
        menu.addItem(.separator())
        add("Settings…", "gearshape", key: ",") { self.openSettings(.general) }
        addAppCommands(to: menu)
        return menu
    }

    func openSettings(_ pane: Pane? = nil) {
        closeFinder()
        if let pane { tab = pane }
        if settings == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 540),
                styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView], backing: .buffered, defer: false)
            window.title = "Tucklet"
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.isMovableByWindowBackground = true
            window.isReleasedWhenClosed = false
            window.delegate = self
            let host = NSHostingView(rootView: SettingsView(model: self))
            host.sizingOptions = []
            if #available(macOS 13.3, *) { host.safeAreaRegions = [] }
            window.contentView = host
            window.setContentSize(NSSize(width: 760, height: 540))
            window.center()
            window.setFrameAutosaveName("Tucklet.Settings")
            settings = window
        }
        foreground()
        reloadApps()
        NSApp.activate(ignoringOtherApps: true)
        settings?.makeKeyAndOrderFront(nil)
    }
    func windowWillClose(_ notification: Notification) {
        if let window = notification.object as? NSWindow, window === settings {
            tourPresented = false
            window.contentView = nil
            settings = nil
        }
    }
    func windowDidResignKey(_ notification: Notification) {
        if let window = notification.object as? NSWindow, window === finder { closeFinder() }
    }

    func openFinder() {
        reloadApps()
        let choices = items.filter {
            $0.pid != nil && (!presenting || !prefs.sensitive.contains($0.id)) &&
                (!accessible || verified.isEmpty || verified.contains($0.id) || prefs.rules[$0.id] != nil)
        }.map { item in
            FinderEntry(id: item.id, name: item.name, icon: item.icon,
                        section: self.accessible ? self.prefs.rule(for: item.id).rawValue : "Reveal")
        }
        let panel = FinderPanel(contentRect: NSRect(x: 0, y: 0, width: 465, height: 365),
                                styleMask: [.borderless], backing: .buffered, defer: false)
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.backgroundColor = .clear
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.delegate = self
        panel.contentView = NSHostingView(rootView: IconFinder(entries: choices, launch: { [weak self] id in
            self?.launchIcon(id)
        }, dismiss: { [weak self] in self?.closeFinder() },
        setRule: Self.native ? { [weak self] id, rule in
            self?.closeFinder()
            self?.place(id, rule)
        } : nil))
        if let frame = status.buttonFrame,
           let screen = NSScreen.screens.first(where: { $0.frame.intersects(frame) }) {
            let visible = screen.visibleFrame
            let left = max(visible.minX + 12, min(visible.maxX - 477, frame.midX - 232.5))
            panel.setFrameTopLeftPoint(NSPoint(x: left, y: min(frame.minY, visible.maxY) - 10))
        } else { panel.center() }
        finder = panel
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }
    func closeFinder() {
        let old = finder
        finder = nil
        old?.orderOut(nil)
        old?.contentView = nil
    }

    func openURL(_ suffix: String = "") {
        if let url = URL(string: Self.repo + suffix) { NSWorkspace.shared.open(url) }
    }

    func checkForUpdates() {
        guard updateStatus != "Checking…" else { return }
        updateStatus = "Checking…"
        updateAvailable = false
        let url = URL(string: "https://api.github.com/repos/bl4ck0uc4st/Tucklet/releases/latest")!
        Task {
            do {
                var request = URLRequest(url: url, timeoutInterval: 12)
                request.setValue("Tucklet/1.0", forHTTPHeaderField: "User-Agent")
                let (data, response) = try await URLSession.shared.data(for: request)
                let code = (response as? HTTPURLResponse)?.statusCode
                if code == 404 { updateStatus = "No published releases yet." }
                else if code == 200, let body = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                        let tag = body["tag_name"] as? String {
                    let installed = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
                    let version = String(tag.drop(while: { $0 == "v" }))
                    updateAvailable = version.compare(installed, options: .numeric) == .orderedDescending
                    updateStatus = updateAvailable ? "Version \(version) is available." : "You’re up to date."
                } else { updateStatus = "Couldn’t check for updates." }
                UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "lastUpdateCheck")
            } catch { updateStatus = "Couldn’t reach GitHub." }
        }
    }
}
