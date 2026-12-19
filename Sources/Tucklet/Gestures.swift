import AppKit
import ApplicationServices

// Gesture thresholds and Accessibility hit testing are based on Hidden Bar's
// Reveal feature. Copyright 2019 Dwarves Foundation, 2026 Console Labs (MIT).

@MainActor
final class Gestures {
    var show: (() -> Void)?
    var hide: (() -> Void)?
    var didCommandDrag: (() -> Void)?

    private struct Options: Equatable {
        var hover = false, delay = 0.3, scroll = false, shake = false
        var emptyClick = false, leave = false, outside = false, watchDrags = false

        var mask: NSEvent.EventTypeMask {
            var events: NSEvent.EventTypeMask = []
            if hover || leave || shake { events.insert(.mouseMoved) }
            if scroll { events.insert(.scrollWheel) }
            if emptyClick || watchDrags || hover || leave || outside || shake {
                events.formUnion([.leftMouseDown, .rightMouseDown])
            }
            if watchDrags { events.insert(.leftMouseUp) }
            return events
        }
    }

    private var options = Options()
    private var monitors: [Any] = []
    private var displayChange: NSObjectProtocol?
    private var spaceChange: NSObjectProtocol?
    private var bars: [CGRect] = []
    private var notches: [CGRect] = []
    private var primaryTop: CGFloat = 0
    private var inBar = false
    private var shakeDetector = BarShake()
    private var scrollDetector = BarScroll()
    private var dragStart: CGPoint?
    private var dragFinished: DispatchWorkItem?
    private var pending: DispatchWorkItem?
    private var revision = 0
    private let hitTests = DispatchQueue(label: "Tucklet.GestureHitTests", qos: .userInitiated)

    init() {}

    func update(hover: Bool, delay: Double, scroll: Bool, shake: Bool, emptyClick: Bool,
                leave: Bool, outside: Bool, watchDrags: Bool) {
        let next = Options(hover: hover, delay: max(0, min(delay, 5)), scroll: scroll, shake: shake,
                           emptyClick: emptyClick, leave: leave, outside: outside, watchDrags: watchDrags)
        guard next != options else { return }
        let oldMask = options.mask
        options = next
        cancelPending()
        if !shake { shakeDetector = BarShake() }
        if !scroll { scrollDetector = BarScroll() }
        if !watchDrags { cancelDrag() }
        let mask = next.mask
        if mask.isEmpty { stop(); return }
        if !oldMask.contains(.mouseMoved), mask.contains(.mouseMoved) {
            inBar = contains(NSEvent.mouseLocation)
        }
        guard mask != oldMask else { return }
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        if displayChange == nil {
            refreshDisplays()
            displayChange = NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
            ) { [weak self] _ in MainActor.assumeIsolated { self?.refreshDisplays() } }
            spaceChange = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
            ) { [weak self] _ in MainActor.assumeIsolated { self?.refreshDisplays() } }
        }
        // Global monitors miss events delivered to this app. Neither monitor
        // consumes events, so other apps keep their normal mouse behavior.
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] event in
            self?.receive(event)
        }) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            self?.receive(event)
            return event
        }) { monitors.append(local) }
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        if let displayChange { NotificationCenter.default.removeObserver(displayChange) }
        if let spaceChange { NSWorkspace.shared.notificationCenter.removeObserver(spaceChange) }
        displayChange = nil
        spaceChange = nil
        options = Options()
        shakeDetector = BarShake()
        scrollDetector = BarScroll()
        cancelPending()
        cancelDrag()
    }

    deinit {
        monitors.forEach(NSEvent.removeMonitor)
        if let displayChange { NotificationCenter.default.removeObserver(displayChange) }
        if let spaceChange { NSWorkspace.shared.notificationCenter.removeObserver(spaceChange) }
        pending?.cancel()
        dragFinished?.cancel()
    }

    // Cache screen geometry. Moving the pointer never enumerates windows or apps.
    private func refreshDisplays() {
        cancelPending()
        let screens = NSScreen.screens
        primaryTop = screens.first?.frame.maxY ?? 0
        bars.removeAll()
        notches.removeAll()
        for screen in screens {
            let frame = screen.frame
            let gap = frame.maxY - screen.visibleFrame.maxY
            if gap < 1 && NSApp.currentSystemPresentationOptions.contains(.fullScreen) { continue }
            let height = max(gap, screen.safeAreaInsets.top, NSStatusBar.system.thickness)
            let bar = CGRect(x: frame.minX, y: frame.maxY - height, width: frame.width, height: height)
            bars.append(bar)
            if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea,
               left.maxX < right.minX {
                notches.append(CGRect(x: left.maxX, y: bar.minY, width: right.minX - left.maxX, height: height))
            }
        }
        inBar = contains(NSEvent.mouseLocation)
        shakeDetector = BarShake()
        scrollDetector = BarScroll()
    }

    private func contains(_ p: CGPoint) -> Bool {
        bars.contains { $0.minX <= p.x && p.x < $0.maxX && $0.minY <= p.y && p.y <= $0.maxY }
    }

    private func receive(_ event: NSEvent) {
        let point = NSEvent.mouseLocation
        let onBar = contains(point)
        switch event.type {
        case .mouseMoved:
            if inBar != onBar {
                inBar = onBar
                cancelPending()
                if onBar && options.hover {
                    schedule(showing: true, after: options.delay)
                } else if !onBar {
                    shakeDetector = BarShake()
                    scrollDetector = BarScroll()
                    if options.leave { schedule(showing: false, after: 0.38) }
                }
            }
            if onBar && options.shake && shakeDetector.moved(x: point.x, time: event.timestamp) {
                cancelPending()
                show?()
            }
        case .scrollWheel:
            guard onBar else { scrollDetector = BarScroll(); return }
            guard event.momentumPhase.isEmpty,
                  abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX) else { return }
            let points = event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : 10)
            if let reveal = scrollDetector.scroll(points, time: event.timestamp, began: event.phase.contains(.began)) {
                inBar = true
                cancelPending()
                checkTarget(at: point, emptyOnly: false, showing: reveal)
            }
        case .leftMouseDown, .rightMouseDown:
            cancelPending()
            inBar = onBar
            shakeDetector = BarShake()
            dragStart = nil
            if !onBar {
                if options.outside { schedule(showing: false, after: 0.22) }
                return
            }
            guard event.type == .leftMouseDown else { return }
            if event.modifierFlags.contains(.command), options.watchDrags {
                dragStart = point
            } else if options.emptyClick, event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
                      !notches.contains(where: { $0.contains(point) }) {
                checkTarget(at: point, emptyOnly: true, showing: true)
            }
        case .leftMouseUp:
            guard let start = dragStart else { return }
            dragStart = nil
            guard hypot(point.x - start.x, point.y - start.y) >= 4 else { return }
            // Command can be released before the mouse. Wait for macOS to
            // settle the new icon positions before asking the host to read them.
            dragFinished?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.didCommandDrag?() }
            dragFinished = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
        default: break
        }
    }

    private func cancelDrag() {
        dragFinished?.cancel()
        dragFinished = nil
        dragStart = nil
    }

    private func cancelPending() {
        revision &+= 1
        pending?.cancel()
        pending = nil
    }

    private func schedule(showing: Bool, after delay: Double) {
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pending = nil
            guard self.contains(NSEvent.mouseLocation) == showing, NSEvent.pressedMouseButtons == 0 else { return }
            (showing ? self.show : self.hide)?()
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    // One read per recognized gesture. Never request access or inspect titles.
    // A delayed answer must not override a newer interaction.
    private func checkTarget(at point: CGPoint, emptyOnly: Bool, showing: Bool) {
        let position = CGPoint(x: point.x, y: primaryTop - point.y)
        let owner = NSWorkspace.shared.menuBarOwningApplication?.processIdentifier
        let ticket = revision
        let deadline = DispatchTime.now() + 0.5
        hitTests.async { [weak self] in
            guard DispatchTime.now() < deadline,
                  allowsGesture(at: position, emptyOnly: emptyOnly, menuOwner: owner) else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, ticket == self.revision, DispatchTime.now() < deadline else { return }
                (showing ? self.show : self.hide)?()
            }
        }
    }
}

private func allowsGesture(at point: CGPoint, emptyOnly: Bool, menuOwner: pid_t?) -> Bool {
    guard AXIsProcessTrusted() else { return !emptyOnly }
    var hit: AXUIElement?
    guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(point.x), Float(point.y),
                                            &hit) == .success, let hit else { return !emptyOnly }
    AXUIElementSetMessagingTimeout(hit, 0.15)
    var role: CFTypeRef?
    guard AXUIElementCopyAttributeValue(hit, kAXRoleAttribute as CFString, &role) == .success,
          let name = role as? String else { return !emptyOnly }
    if name == kAXMenuBarRole { return true }
    guard !emptyOnly else { return false }
    // Let status items such as volume controls handle their own scroll events.
    var pid: pid_t = 0
    return AXUIElementGetPid(hit, &pid) == .success && (pid == menuOwner || pid == getpid())
}

private struct BarScroll {
    var last: TimeInterval = -.infinity
    var travel: CGFloat = 0
    var fired = false

    mutating func scroll(_ points: CGFloat, time: TimeInterval, began: Bool) -> Bool? {
        if began || time - last > 0.3 { self = Self() }
        last = time
        guard !fired else { return nil }
        if travel * points < 0 { travel = 0 }
        travel += points
        guard abs(travel) >= 8 else { return nil }
        fired = true
        return travel < 0
    }
}

private struct BarShake {
    var edge: CGFloat?
    var heading: CGFloat = 0
    var turns: [TimeInterval] = []
    var restUntil: TimeInterval = 0

    mutating func moved(x: CGFloat, time: TimeInterval) -> Bool {
        guard time >= restUntil else { return false }
        guard let start = edge else { edge = x; return false }
        let distance = x - start
        if distance * heading > 0 { edge = x; return false }
        guard abs(distance) >= 12 else { return false }
        let first = heading == 0
        heading = distance > 0 ? 1 : -1
        edge = x
        guard !first else { return false }
        turns.removeAll { time - $0 > 0.6 }
        turns.append(time)
        guard turns.count == 3 else { return false }
        self = Self(restUntil: time + 1)
        return true
    }
}
