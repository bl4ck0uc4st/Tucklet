// Clock and panel identification adapted from Hidden Bar's MenuBarClock.swift.
// Copyright 2019 Dwarves Foundation, 2026 Console Labs (MIT).
import AppKit
import ApplicationServices

/// On macOS 27 the visibility filter also prevents the clock from opening
/// Notification Center. Temporarily release it for one verified clock click.
@MainActor
final class ClockSupport {
    var onLift: (() -> Bool)?
    var onRestore: (() -> Void)?

    private struct Click {
        let point: CGPoint
        let bar: CGRect
        let minimumHeight: CGFloat
        let started: TimeInterval
        let hit: Task<Bool, Never>
    }

    private var monitor: Any?
    private var click: Click?
    private var validation: Task<Void, Never>?
    private var session: Task<Void, Never>?
    private var enabled = false

    init() {}

    /// Turning off the monitor when the filter lifts must leave restoration armed.
    func watch(_ enabled: Bool) {
        self.enabled = enabled && ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27
            && AXIsProcessTrusted()
        if self.enabled && session == nil {
            guard monitor == nil else { return }
            monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { [weak self] event in
                self?.receive(event)
            }
        } else {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            resetClick()
        }
    }

    /// The user changed the bar or quit. Their choice supersedes our temporary lift.
    func cancel() {
        watch(false)
        session?.cancel()
        session = nil
    }

    deinit {
        if let monitor { NSEvent.removeMonitor(monitor) }
        click?.hit.cancel()
        validation?.cancel()
        session?.cancel()
    }

    private func resetClick() {
        click?.hit.cancel()
        click = nil
        validation?.cancel()
        validation = nil
    }

    private func receive(_ event: NSEvent) {
        guard enabled, session == nil else { return }
        if event.type == .leftMouseDown {
            resetClick()
            guard event.modifierFlags.isDisjoint(with: [.command, .control, .option, .shift]),
                  let point = event.cgEvent?.location else { return }
            let displays = AutoCollapsePopupGuard.screenDisplays()
            let rtl = NSApp.userInterfaceLayoutDirection == .rightToLeft
            guard let bar = displays.map(\.menuBarBand).first(where: {
                $0.contains(point) && (rtl ? point.x - $0.minX : $0.maxX - point.x) <= 300
            }) else { return }
            guard AXIsProcessTrusted() else { watch(false); return }
            let height = (displays.map(\.height).min() ?? 0) / 2
            let hit = Task.detached(priority: .userInitiated) {
                // A press on an already open panel means close. Do not reopen it.
                !Task.isCancelled && !ClockAX.panelOpen(minimumHeight: height, whenUnreadable: true)
                    && ClockAX.clock(at: point, in: bar) != nil
            }
            click = Click(point: point, bar: bar, minimumHeight: height,
                          started: ProcessInfo.processInfo.systemUptime, hit: hit)
        } else if let click {
            guard let up = event.cgEvent?.location, click.bar.contains(up),
                  hypot(click.point.x - up.x, click.point.y - up.y) <= 5 else { resetClick(); return }
            validation = Task { [weak self] in
                guard await click.hit.value, !Task.isCancelled,
                      ProcessInfo.processInfo.systemUptime - click.started < 1.5,
                      let self, self.enabled, self.session == nil else { return }
                self.beginSession(click)
            }
        }
    }

    private func beginSession(_ click: Click) {
        session = Task { [weak self] in
            guard !Task.isCancelled else { return }
            let lifted = self?.onLift?() == true
            if lifted && !Task.isCancelled {
                // Give MenuBarAgent time to update its layout after the lift.
                try? await Task.sleep(nanoseconds: 120_000_000)
                if !Task.isCancelled {
                    await ClockAX.pressAndWait(at: click.point, in: click.bar, minimumHeight: click.minimumHeight)
                }
            }
            guard !Task.isCancelled, let self else { return }
            self.session = nil
            if lifted { self.onRestore?() }
            self.watch(self.enabled)
        }
        watch(enabled)
    }

    nonisolated static func isNotificationCenterOpen(whenUnreadable: Bool) -> Bool {
        let height = (AutoCollapsePopupGuard.screenDisplays().map(\.height).min() ?? 0) / 2
        return ClockAX.panelOpen(minimumHeight: height, whenUnreadable: whenUnreadable)
    }
}

private enum ClockAX {
    // Keep AX work off the main thread during the session. One press at most:
    // macOS can report a timeout even when the action succeeded.
    static func pressAndWait(at point: CGPoint, in bar: CGRect, minimumHeight: CGFloat) async {
        guard !Task.isCancelled, AXIsProcessTrusted() else { return }
        let start = ProcessInfo.processInfo.systemUptime
        if !panelOpen(minimumHeight: minimumHeight, whenUnreadable: true) {
            guard let control = clock(at: point, in: bar),
                  ProcessInfo.processInfo.systemUptime - start < 1,
                  !Task.isCancelled, AXIsProcessTrusted() else { return }
            AXUIElementSetMessagingTimeout(control, 0.25)
            AXUIElementPerformAction(control, kAXPressAction as CFString)
        }
        // Only check while this temporary lift is active. Bound the wait for a
        // failed open and for a panel that stays present indefinitely.
        var sawPanel = false
        while !Task.isCancelled {
            do { try await Task.sleep(nanoseconds: sawPanel ? 450_000_000 : 120_000_000) }
            catch { return }
            let elapsed = ProcessInfo.processInfo.systemUptime - start
            guard elapsed < 600, AXIsProcessTrusted() else { return }
            if panelOpen(minimumHeight: minimumHeight, whenUnreadable: true) {
                sawPanel = true
            } else if sawPanel || elapsed > 1.4 {
                return
            }
        }
    }

    // Only the clock control owned by MenuBarAgent is eligible for AXPress.
    // The control is vertically inset in the bar. Hit-test at its midline to
    // include clicks against the top edge without expanding the horizontal hit area.
    static func clock(at point: CGPoint, in bar: CGRect) -> AXUIElement? {
        guard AXIsProcessTrusted(), bar.contains(point),
              let owner = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.MenuBarAgent").first
        else { return nil }
        let pid = owner.processIdentifier
        let target = CGPoint(x: point.x, y: bar.midY)
        var hit: AXUIElement?
        if AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(target.x), Float(target.y),
                                            &hit) == .success, var item = hit {
            var actual: pid_t = 0
            guard AXUIElementGetPid(item, &actual) == .success, actual == pid else { return nil }
            for _ in 0..<3 {
                if isClock(item) { return item }
                guard let parent = element(item, attribute: kAXParentAttribute) else { break }
                item = parent
            }
        }
        // Some releases expose a container at that point. Confirm the precise
        // location of its clock using the same display's AXExtrasMenuBar.
        let app = AXUIElementCreateApplication(pid)
        guard let extras = element(app, attribute: "AXExtrasMenuBar") else { return nil }
        for group in children(extras) {
            guard !Task.isCancelled else { return nil }
            for item in [group] + children(group) where isClock(item) {
                if let bounds = frame(item), bounds.contains(target) { return item }
            }
        }
        return nil
    }

    private static func isClock(_ item: AXUIElement) -> Bool {
        value(item, kAXIdentifierAttribute) as? String == "com.apple.menuextra.clock"
    }

    static func panelOpen(minimumHeight: CGFloat, whenUnreadable: Bool) -> Bool {
        let owners = NSRunningApplication.runningApplications(
            withBundleIdentifier: AutoCollapsePopupGuard.notificationCenterBundleIdentifier
        ).map(\.processIdentifier)
        guard !owners.isEmpty, minimumHeight > 0 else { return false }
        let candidates = Set(CGOnScreenWindowList().onScreenWindows().compactMap { window -> pid_t? in
            guard window.layer >= 0, window.frame.height >= minimumHeight,
                  owners.contains(window.ownerPID) else { return nil }
            return window.ownerPID
        })
        guard !candidates.isEmpty else { return false }
        guard AXIsProcessTrusted() else { return whenUnreadable }
        // A banner can use a panel-sized transparent window. Look only for
        // the widget editor's identifier. No notification text is requested.
        let deadline = DispatchTime.now() + 0.10
        for pid in candidates {
            let app = AXUIElementCreateApplication(pid)
            guard var level = value(app, kAXWindowsAttribute) as? [AXUIElement] else { return whenUnreadable }
            for depth in 0...5 {
                var next: [AXUIElement] = []
                for item in level {
                    guard DispatchTime.now() < deadline else { return whenUnreadable }
                    if value(item, kAXIdentifierAttribute) as? String == "widget-editor-button" { return true }
                    if depth < 5 { next.append(contentsOf: children(item)) }
                }
                if next.isEmpty { break }
                level = next
            }
        }
        return false
    }

    private static func value(_ item: AXUIElement, _ attribute: String) -> CFTypeRef? {
        AXUIElementSetMessagingTimeout(item, 0.08)
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(item, attribute as CFString, &raw) == .success else { return nil }
        return raw
    }

    private static func element(_ item: AXUIElement, attribute: String) -> AXUIElement? {
        guard let raw = value(item, attribute), CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        return (raw as! AXUIElement)
    }

    private static func children(_ item: AXUIElement) -> [AXUIElement] {
        value(item, kAXChildrenAttribute) as? [AXUIElement] ?? []
    }

    private static func frame(_ item: AXUIElement) -> CGRect? {
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard let p = value(item, kAXPositionAttribute), CFGetTypeID(p) == AXValueGetTypeID(),
              let s = value(item, kAXSizeAttribute), CFGetTypeID(s) == AXValueGetTypeID(),
              AXValueGetValue(p as! AXValue, .cgPoint, &origin), AXValueGetValue(s as! AXValue, .cgSize, &size)
        else { return nil }
        return CGRect(origin: origin, size: size)
    }
}
