import AppKit
import ServiceManagement
import SwiftUI

@MainActor
final class AppModel: NSObject, ObservableObject {
    static var native: Bool { ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27 }
    static let repo = "https://github.com/bl4ck0uc4st/Tucklet"

    @Published var prefs = Preferences.load() {
        didSet {
            guard oldValue != prefs else { return }
            prefs.save()
            if active {
                if oldValue.monitorCapture != prefs.monitorCapture { configureCapture() }
                if oldValue.deskSwitch != prefs.deskSwitch || oldValue.automaticPresentation != prefs.automaticPresentation {
                    updateDisplays()
                }
                if prefs.delay != oldValue.delay { autoHold = nil; armTimer() }
                if oldValue.newApp != prefs.newApp { pendingApps.removeAll() }
                if prefs.checkUpdates && !oldValue.checkUpdates { checkForUpdates() }
                apply()
            }
        }
    }
    @Published private(set) var state: BarState = .expanded
    @Published private(set) var presenting = false
    @Published private(set) var capturePaused = false
    @Published private(set) var clockLifted = false
    @Published private(set) var pauseUntil: Date?
    @Published var accessible = Catalog.granted
    @Published var login = SMAppService.mainApp.status
    @Published var message: String?
    @Published var shortcutError: String?
    @Published var appIssue: String?
    @Published var updateStatus = ""
    @Published var updateAvailable = false
    @Published var items = [Candidate]()
    @Published var verified = Set<String>()
    @Published var pendingApps = Set<String>()
    @Published private var autoHold: String?
    @Published var tab: Pane = .general
    @Published var tourPresented = false

    let status = StatusBarController()
    let engine = Visibility()
    let gestures = Gestures()
    let clock = ClockSupport()
    private var capture: CaptureActivityMonitor?
    private var capturing = false
    private var active = false
    private var restoreAfterMirror = false
    private var mirrorActive = false
    private var suppressMirror = false
    private var priorDisplayLayout: Layout?
    private var priorSide = [String: SectionRule]()
    private var running = Set<String>()
    private var hasExtras = false
    private var previousState = BarState.collapsed
    private var previousApp: NSRunningApplication?
    private var workspaceObservation: NSKeyValueObservation?
    private var scanCount = 0
    private var synced = false
    private var hoverWork: DispatchWorkItem?
    private var inventoryWork: DispatchWorkItem?
    private var timer: Timer?
    private var pauseTimer: Timer?
    private var finderReturn: Timer?
    @Published private var finderAllowed: String?

    private var lastShortcut = -Double.infinity
    private lazy var shortcut = ShortcutManager { [weak self] in
        guard let self else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if self.prefs.doubleReveal && now - self.lastShortcut < NSEvent.doubleClickInterval {
            self.revealOverflow()
            self.lastShortcut = -.infinity
        } else {
            self.lastShortcut = now
            self.toggle()
        }
    }
    private lazy var finderKey = ShortcutManager { [weak self] in self?.openFinder() }
    private lazy var presentationKey = ShortcutManager { [weak self] in
        guard let self else { return }
        self.setPresentation(!self.presenting)
    }
    private lazy var guardPopup = AutoCollapsePopupGuard(menuBarItemOwners: { [weak self] in
        guard let self else { return [] }
        return self.accessible ? self.verified : self.running
    })
    var settings: NSWindow?
    var finder: NSPanel?
    var onMenu = false

    var collapsed: Bool { state == .collapsed && !capturePaused && !clockLifted && pauseUntil == nil }
    var statusText: String {
        if appIssue != nil || !status.isOrdered { return "Needs attention" }
        if capturePaused { return "Capture active" }
        if clockLifted { return "Clock open" }
        if pauseUntil != nil { return "Hiding paused" }
        if presenting { return "Presenting" }
        if let autoHold { return autoHold }
        if finderAllowed != nil { return "One app revealed" }
        if state == .all { return "All icons shown" }
        return collapsed ? "Icons hidden" : "Icons shown"
    }

    func start() {
        let firstRun = !UserDefaults.standard.bool(forKey: "Tucklet.didStart")
        if firstRun && Bundle.main.bundleURL.path.hasPrefix("/Applications/") {
            UserDefaults.standard.set(true, forKey: "Tucklet.didStart")
            if login == .notRegistered || login == .notFound { setLogin(true) }
        }
        do { try shortcut.register(prefs.shortcut) } catch { shortcutError = error.localizedDescription }
        do { try finderKey.register(prefs.finderShortcut) } catch { message = "Finder shortcut unavailable. Choose another in Gestures." }
        if Self.native {
            do { try presentationKey.register(prefs.presentationShortcut) } catch { message = "Presentation shortcut unavailable. Choose another in Gestures." }
        }
        status.makeMenu = { [weak self] in self?.makeMenu() ?? NSMenu() }
        status.onToggle = { [weak self] in
            guard let self else { return }
            if !self.presenting && self.prefs.newApp == .ask && !self.pendingApps.isEmpty {
                self.openSettings(.apps)
            } else { self.toggle() }
        }
        status.onDoubleClick = { [weak self] in self?.revealOverflow() }
        status.onShiftClick = { [weak self] in self?.change(.expanded, wide: true) }
        status.onOptionClick = { [weak self] in
            guard let self else { return }
            if self.presenting { self.change(self.collapsed ? .expanded : .collapsed) }
            else { self.change(self.state == .all ? .collapsed : .all) }
        }
        status.onLayoutChange = { [weak self] in self?.objectWillChange.send() }
        status.onHover = { [weak self] inside in
            guard let self else { return }
            self.hoverWork?.cancel()
            guard inside && self.prefs.hoverIcon else { return }
            let work = DispatchWorkItem { [weak self] in self?.gestureShow() }
            self.hoverWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + self.prefs.hoverDelay, execute: work)
        }
        gestures.show = { [weak self] in self?.gestureShow() }
        gestures.hide = { [weak self] in self?.gestureHide() }
        gestures.didCommandDrag = { [weak self] in self?.scan(afterDrag: true) }
        clock.onLift = { [weak self] in
            guard let self, !self.presenting, self.engine.active, self.finderAllowed == nil else { return false }
            self.clockLifted = true
            self.apply()
            return true
        }
        clock.onRestore = { [weak self] in
            guard let self else { return }
            self.clockLifted = false
            self.apply()
        }
        engine.onResult = { [weak self] error in
            guard let self else { return }
            if let error {
                self.appIssue = error
                self.autoHold = nil
                self.state = .all
                self.presenting = false
                self.timer?.invalidate()
                self.renderStatus()
            } else if self.appIssue != nil { self.appIssue = nil }
            self.clock.watch(self.engine.active && !self.presenting && self.accessible)
        }
        active = true
        renderStatus()
        reloadApps()
        configureCapture()
        setUpEvents()
        updateDisplays()
        if prefs.checkUpdates && Date().timeIntervalSince1970 - UserDefaults.standard.double(forKey: "lastUpdateCheck") > 86400 {
            checkForUpdates()
        }
        if firstRun || prefs.showSettingsAtLaunch == true { openSettings() }
        if firstRun { tourPresented = true }
        // MenuBarAgent publishes positions asynchronously after login.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            guard let self, self.active else { return }
            if self.accessible { self.scan() }
            guard self.state == .expanded, self.pauseUntil == nil, !self.interacted else { return }
            if self.prefs.filterAtLaunch { self.state = .collapsed }
            self.apply()
        }
    }

    private var interacted = false
    func stop() {
        active = false
        clock.cancel()
        engine.release()
        gestures.stop()
        timer?.invalidate()
        pauseTimer?.invalidate()
        finderReturn?.invalidate()
        hoverWork?.cancel()
        inventoryWork?.cancel()
        capture = nil
        workspaceObservation?.invalidate()
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        shortcut.unregister()
        finderKey.unregister()
        presentationKey.unregister()
        status.stop()
    }

    func setLogin(_ enabled: Bool) {
        let service = SMAppService.mainApp
        do {
            if enabled {
                if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
                else if service.status != .enabled { try service.register() }
            } else { try service.unregister() }
        } catch {
            message = "Couldn’t change login settings. \(error.localizedDescription)"
        }
        login = service.status
    }

    func record(_ value: Shortcut?) throws {
        try shortcut.register(value)
        prefs.shortcut = value
        shortcutError = nil
    }

    func recordFinder(_ value: Shortcut?) throws {
        try finderKey.register(value)
        prefs.finderShortcut = value
    }

    func recordPresenting(_ value: Shortcut?) throws {
        try presentationKey.register(value)
        prefs.presentationShortcut = value
    }

    func selectLayout(_ value: Layout) {
        prefs.layout = value
        reloadApps()
    }

    func place(_ id: String, _ rule: SectionRule) {
        pendingApps.remove(id)
        prefs.place(id, in: rule)
        renderStatus()
    }

    func reloadApps() {
        let before = running
        items = Catalog.running(saved: Set(prefs.rules.keys).union(prefs.sensitive), verified: verified)
        running = Set(items.filter { $0.pid != nil }.map(\.id))
        if prefs.newApp == .ask && !before.isEmpty {
            pendingApps.formUnion(running.subtracting(before).subtracting(prefs.rules.keys))
        }
        pendingApps.formIntersection(running)
        if prefs.newApp != .ask { pendingApps = [] }
    }

    func scan(afterDrag: Bool = false, importAll: Bool = false) {
        guard Self.native, accessible else { return }
        scanCount &+= 1
        let serial = scanCount
        let layout = prefs.layout
        let wasFree = !engine.active
        Catalog.scan { [weak self] read in
            guard let self, self.active, serial == self.scanCount, self.prefs.layout == layout else { return }
            self.verified.formUnion(read.centers.keys)
            if wasFree { self.hasExtras = read.hasSystemExtras }
            self.reloadApps()
            guard let boundary = self.status.buttonFrame,
                  let screen = NSScreen.screens.first(where: { $0.frame.intersects(boundary) }) else {
                self.apply()
                return
            }
            let centers = read.centers.mapValues { points in points.filter { $0 >= screen.frame.minX && $0 < screen.frame.maxX } }
            let all = DragRules.placements(positions: centers, boundary: boundary.midX,
                                        leftToRight: NSApp.userInterfaceLayoutDirection == .leftToRight,
                                        previous: self.priorSide, initial: true)
            var changes = [String: SectionRule]()
            if importAll || (!self.synced && wasFree && !self.engine.active) {
                changes = all.filter { importAll || self.prefs.rules[$0.key] == nil }
                self.synced = true
            } else if afterDrag {
                changes = all.filter { self.priorSide[$0.key] != $0.value }
            }
            self.priorSide.merge(all) { _, new in new }
            if !changes.isEmpty { self.prefs.applyDrag(changes) }
            self.apply()
        }
    }

    func toggle() {
        change(collapsed ? .expanded : .collapsed)
    }

    func revealOverflow() {
        change(presenting ? .expanded : .all)
        guard accessible && Self.native && !presenting else { return }
        Catalog.openOverflow { [weak self] in
            guard let self else { return false }
            return self.active && self.state == .all && !self.presenting
        }
    }

    func change(_ requested: BarState, wide: Bool = false) {
        interacted = true
        cancelTemporary()
        autoHold = nil
        if requested == .all && presenting {
            if mirrorActive { suppressMirror = true }
            presenting = false
            restoreAfterMirror = false
        }
        state = requested
        if state != .collapsed {
            guardPopup.reset()
            if (wide || prefs.openWide) && NSWorkspace.shared.frontmostApplication?.bundleIdentifier != Catalog.own {
                previousApp = NSWorkspace.shared.frontmostApplication
                NSApp.activate(ignoringOtherApps: true)
            }
        } else {
            if NSApp.isActive, settings?.isVisible != true { previousApp?.activate(options: []) }
            previousApp = nil
        }
        apply()
        if state != .collapsed && accessible && !engine.active {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                guard let self, !self.engine.active else { return }
                self.scan()
            }
        }
        armTimer()
    }

    private func cancelTemporary() {
        clock.cancel()
        clockLifted = false
        capturePaused = false
        timer?.invalidate()
        pauseTimer?.invalidate()
        pauseUntil = nil
        hoverWork?.cancel()
        finderReturn?.invalidate()
        finderAllowed = nil
    }

    func showFor(_ minutes: Int) {
        change(.all)
        timer?.invalidate()
        pauseUntil = Date().addingTimeInterval(60 * Double(minutes))
        pauseTimer = Timer.scheduledTimer(withTimeInterval: Double(minutes * 60), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.change(.collapsed) }
        }
        apply()
    }

    func setPresentation(_ enabled: Bool, automatic: Bool = false) {
        if !automatic {
            restoreAfterMirror = false
            if !enabled && mirrorActive { suppressMirror = true }
        }
        if enabled == presenting { return }
        if enabled {
            previousState = state
            presenting = true
            change(.collapsed)
        } else {
            presenting = false
            change(previousState)
        }
    }

    private func gestureShow() {
        if collapsed, !onMenu, !presenting && !capturePaused { change(.expanded) }
    }
    private func gestureHide() {
        if state != .collapsed && !onMenu && finder?.isVisible != true && pauseUntil == nil && !capturePaused &&
            !clockLifted && finderAllowed == nil && !guardPopup.defersCollapse() { change(.collapsed) }
    }
    private func armTimer(after delay: Double? = nil) {
        timer?.invalidate()
        guard state != .collapsed, prefs.delay > 0, pauseUntil == nil, !capturePaused else { return }
        timer = Timer.scheduledTimer(withTimeInterval: delay ?? Double(prefs.delay), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.capturePaused else { return }
                let cursor = NSEvent.mouseLocation
                let overBar = NSScreen.screens.contains { screen in
                    screen.frame.contains(cursor) && screen.frame.maxY - cursor.y <= max(NSStatusBar.system.thickness, screen.safeAreaInsets.top)
                }
                let hold: String?
                if self.onMenu || self.finder?.isVisible == true || self.clockLifted { hold = "Menu open" }
                else if overBar { hold = "Pointer on bar" }
                else if NSEvent.pressedMouseButtons != 0 { hold = "Mouse in use" }
                else if self.guardPopup.defersCollapse() { hold = "Popup open" }
                else { hold = nil }
                if let hold {
                    if self.autoHold != hold { self.autoHold = hold }
                    self.armTimer(after: 1.2)
                } else { self.change(.collapsed) }
            }
        }
        timer?.tolerance = 0.25
    }

    private func renderStatus() {
        status.rightReveal = prefs.rightReveal
        status.doubleReveal = prefs.doubleReveal
        status.apply(collapsed: collapsed, alwaysHidden: prefs.legacyAlways,
                     editing: state == .all || capturePaused, hideDivider: prefs.legacyHideDivider,
                     icon: prefs.glyph.rawValue, singleIcon: prefs.legacySingle, faded: prefs.fade)
        status.button?.title = !pendingApps.isEmpty && prefs.newApp == .ask ? "•" : (presenting ? " On" : "")
        status.button?.imagePosition = status.button?.title.isEmpty == true ? .imageOnly : .imageLeading
        if let appIssue { status.button?.toolTip = appIssue }
    }

    func apply(force: Bool = false) {
        guard active else { return }
        renderStatus()
        gestures.update(hover: prefs.hover, delay: prefs.hoverDelay, scroll: prefs.scroll,
                        shake: prefs.shake, emptyClick: prefs.emptyClick && accessible,
                        leave: !collapsed && prefs.leave, outside: !collapsed && prefs.outside,
                        watchDrags: accessible && prefs.followDrag && Self.native)
        guard Self.native else { return }
        var plan = VisibilityPlan.resolve(own: Catalog.own, running: running, prefs: prefs, state: state,
                                          presenting: presenting, paused: capturePaused || clockLifted || pauseUntil != nil)
        if let finderAllowed, !capturePaused, !clockLifted, pauseUntil == nil {
            let base = plan?.allowed ?? VisibilityPlan.protectedIDs.union([Catalog.own])
            plan = VisibilityPlan(allowed: base.union([finderAllowed]))
        }
        if prefs.pauseForExtras && !presenting && accessible && hasExtras && plan != nil {
            state = .all
            plan = nil
            message = "A macOS extra needs the full bar. Hiding is paused."
            renderStatus()
        }
        engine.apply(plan, force: force)
    }

    private func setUpEvents() {
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(woke), name: NSWorkspace.didWakeNotification, object: nil)
        center.addObserver(self, selector: #selector(woke), name: NSWorkspace.screensDidWakeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(displaysChanged),
                     name: NSApplication.didChangeScreenParametersNotification, object: nil)
        workspaceObservation = NSWorkspace.shared.observe(\.runningApplications, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async { self?.queueRefresh() }
        }
    }

    private func queueRefresh() {
        inventoryWork?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.active else { return }
            let old = self.running
            self.reloadApps()
            if self.running != old {
                self.apply()
                if self.accessible { self.scan() }
            }
        }
        inventoryWork = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: item)
    }

    @objc private func woke() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.25) { [weak self] in
            guard let self else { return }
            self.reloadApps()
            if let end = self.pauseUntil, Date() >= end { self.change(.collapsed) }
            else { self.apply(force: true) }
        }
    }
    @objc private func displaysChanged() {
        updateDisplays()
        apply(force: true)
    }
    private func updateDisplays() {
        guard Self.native else { return }
        let docked = NSScreen.screens.count > 1 && prefs.deskSwitch
        if docked && priorDisplayLayout == nil {
            priorDisplayLayout = prefs.layout
            if prefs.layout != .work { selectLayout(.work) }
        } else if !docked, let old = priorDisplayLayout {
            priorDisplayLayout = nil
            if prefs.layout != old { selectLayout(old) }
        }
        var count: UInt32 = 0
        var displays = [CGDirectDisplayID](repeating: 0, count: 32)
        guard CGGetOnlineDisplayList(32, &displays, &count) == .success else { return }
        let mirror = displays.prefix(Int(count)).contains { CGDisplayIsInMirrorSet($0) != 0 }
        mirrorActive = mirror
        if !mirror || !prefs.automaticPresentation { suppressMirror = false }
        if prefs.automaticPresentation && mirror && !presenting && !suppressMirror {
            restoreAfterMirror = true
            setPresentation(true, automatic: true)
        } else if restoreAfterMirror && (!mirror || !prefs.automaticPresentation) {
            restoreAfterMirror = false
            setPresentation(false, automatic: true)
        }
    }

    private func configureCapture() {
        guard Self.native && prefs.monitorCapture else {
            capture = nil
            capturePaused = false
            return
        }
        capture = CaptureActivityMonitor()
        capturing = capture?.isActive == true
        capturePaused = capturing
        capture?.onChange = { [weak self] in
            guard let self, let capture = self.capture else { return }
            let current = capture.isActive
            guard self.capturing != current else { return }
            self.capturing = current
            self.capturePaused = current
            self.apply()
            self.armTimer()
        }
    }

    func foreground() {
        login = SMAppService.mainApp.status
        if accessible != Catalog.granted {
            accessible = Catalog.granted
            if accessible { scan() }
            apply()
        }
        if let other = NSRunningApplication.runningApplications(withBundleIdentifier: "com.dwarvesv.minimalbar").first,
           !other.isTerminated {
            message = "Hidden Bar is also running. Quit it to avoid conflicts."
        } else if message?.hasPrefix("Hidden Bar is also") == true { message = nil }
    }

    func launchIcon(_ id: String) {
        closeFinder()
        guard !presenting || !prefs.sensitive.contains(id) else { return }
        guard items.contains(where: { $0.id == id }) else { return }
        if !Self.native {
            change(.all)
            if accessible { press(id) }
            return
        }
        finderReturn?.invalidate()
        timer?.invalidate()
        guardPopup.reset()
        finderAllowed = id
        apply()
        if accessible { press(id) }
        restoreFinder(after: accessible ? 5 : 12)
    }

    private func press(_ id: String) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self, !self.presenting || !self.prefs.sensitive.contains(id) else { return }
            ExtraMenu.press(bundleID: id) { [weak self] success in
                guard !success, let self else { return }
                if !self.presenting { self.change(.all) }
                self.message = "Couldn’t open this app’s menu. Click its icon in the menu bar."
                self.openSettings(.apps)
            }
        }
    }
    private func restoreFinder(after delay: TimeInterval) {
        finderReturn = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.guardPopup.defersCollapse() { self.restoreFinder(after: 1); return }
                self.finderAllowed = nil
                self.apply()
                self.armTimer()
            }
        }
    }
}
