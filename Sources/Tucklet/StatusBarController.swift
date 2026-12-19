import AppKit

/// Owns Tucklet's menu bar controls. On macOS 27 and later MenuBarAgent
/// discards oversized items. The app's visibility service handles hiding on
/// those systems and the toggle itself marks the boundary.
@MainActor
final class StatusBarController: NSObject {
    var onToggle: (() -> Void)?
    var rightReveal = false
    var doubleReveal = false
    var onOptionClick: (() -> Void)?
    var onDoubleClick: (() -> Void)?
    var onShiftClick: (() -> Void)?
    var onHover: ((Bool) -> Void)?
    var onLayoutChange: (() -> Void)?
    var makeMenu: (() -> NSMenu)?

    private(set) var isOrdered = true
    private var toggle: NSStatusItem?
    private var divider: NSStatusItem?
    private var alwaysDivider: NSStatusItem?
    private var checkingInitialOrder = false
    private var menuOpen = false

    private struct Display: Equatable {
        var collapsed = false
        var alwaysHidden = false
        var editing = false
        var hideDivider = true
        var icon = "fold"
        var singleIcon = false
        var faded = false
    }

    private var display = Display()
    private static let positionKey = "Tucklet.statusPositionGeneration"

    var button: NSStatusBarButton? {
        toggle?.isVisible == true ? toggle?.button : divider?.button
    }

    /// Global AppKit points, origin at the lower left of the primary screen.
    /// Discard placeholder frames during login and display transitions.
    var buttonFrame: NSRect? {
        guard let button else { return nil }
        func onBar(_ frame: NSRect) -> Bool {
            guard frame.width > 0, frame.height > 0 else { return false }
            return NSScreen.screens.contains { screen in
                let band = max(NSStatusBar.system.thickness, screen.safeAreaInsets.top, 32)
                let inset = screen.frame.maxY - frame.midY
                return screen.frame.intersects(frame) && (0...band).contains(inset)
            }
        }
        let accessible = button.accessibilityFrame()
        if onBar(accessible) { return accessible }
        guard let window = button.window else { return nil }
        let frame = window.convertToScreen(button.convert(button.bounds, to: nil))
        return onBar(frame) ? frame : nil
    }

    func apply(
        collapsed: Bool, alwaysHidden: Bool, editing: Bool, hideDivider: Bool,
        icon: String = "fold", singleIcon: Bool = false, faded: Bool = false
    ) {
        let next = Display(collapsed: collapsed, alwaysHidden: alwaysHidden, editing: editing,
                           hideDivider: hideDivider, icon: icon, singleIcon: singleIcon, faded: faded)
        guard next != display || toggle == nil else { return }
        let changedSections = next.alwaysHidden != display.alwaysHidden
        display = next
        if toggle == nil { install() }
        if divider != nil {
            if next.alwaysHidden && alwaysDivider == nil {
                alwaysDivider = makeItem("AlwaysHidden", width: 18)
            }
            if changedSections { checkingInitialOrder = true }
            if checkingInitialOrder { scheduleOrderCheck() }
        }
        render()
    }

    private func install() {
        // AppKit inserts each new item at the left edge of existing extras.
        toggle = makeItem("Toggle", width: NSStatusItem.variableLength)
        if #available(macOS 27, *) { return }
        divider = makeItem("Divider", width: 18)
        checkingInitialOrder = true
        NotificationCenter.default.addObserver(self, selector: #selector(itemMoved(_:)),
            name: NSWindow.didMoveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(screenChanged(_:)),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(screenChanged(_:)),
            name: NSWorkspace.didWakeNotification, object: nil)
    }

    private func makeItem(_ name: String, width: CGFloat) -> NSStatusItem {
        let item = NSStatusBar.system.statusItem(withLength: width)
        let suffix = UserDefaults.standard.string(forKey: Self.positionKey) ?? ""
        let identifier = "Tucklet." + name
        item.autosaveName = identifier + suffix
        item.behavior = []
        item.isVisible = true
        if let button = item.button {
            button.target = self
            button.action = #selector(clicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.setAccessibilityIdentifier(identifier)
            button.addTrackingArea(NSTrackingArea(rect: .zero,
                options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited],
                owner: self, userInfo: nil))
        }
        return item
    }

    private func render() {
        guard let toggle else { return }
        let arranging = display.editing || checkingInitialOrder || !isOrdered
        let closed = display.collapsed && !arranging
        let combined = display.singleIcon && divider != nil && !closed && !arranging
        toggle.isVisible = !combined

        if let divider {
            // Only one oversized item is necessary at a time. Size it for
            // the widest attached display and refresh after hot-plug or wake.
            let widest = NSScreen.screens.map { $0.frame.width }.max() ?? 4096
            let span = min(10_000, widest + 256)
            if let alwaysDivider {
                alwaysDivider.isVisible = display.alwaysHidden
                let covering = display.alwaysHidden && !closed && !arranging
                setDivider(alwaysDivider, width: covering ? span : 18, double: true)
            }
            if combined {
                divider.length = NSStatusItem.variableLength
            } else {
                setDivider(divider, width: closed ? span : 18, double: false)
            }
        }

        guard let button else { return }
        let marker = closed && divider != nil && !display.hideDivider && !display.singleIcon
        button.isEnabled = true
        button.image = Self.glyph(style: display.icon, closed: closed, marker: marker)
        button.appearsDisabled = closed && display.faded
        button.setAccessibilityLabel("Tucklet")
        let action = closed ? "Show hidden icons" : "Hide icons"
        button.setAccessibilityHelp(action + ". Right-click for more options.")
        let menuHint = rightReveal ? "Option-right-click for settings" : "Right-click for settings"
        button.toolTip = "Tucklet • " + action + "\n" + menuHint
    }

    private func setDivider(_ item: NSStatusItem, width: CGFloat, double: Bool) {
        let covering = width > 18
        item.length = width
        guard let button = item.button else { return }
        button.image = covering ? nil : Self.line(double: double)
        button.isEnabled = !covering
        button.appearsDisabled = false
        let title = double ? "Always hidden" : "Hidden"
        button.setAccessibilityLabel(title + " divider")
        button.toolTip = covering ? nil : title + " • Command-drag icons to the left of this divider"
    }

    @objc private func clicked(_ sender: NSStatusBarButton) {
        guard !menuOpen else { return }
        let event = NSApp.currentEvent
        let flags = event?.modifierFlags ?? []
        if event?.type == .rightMouseUp || event?.type == .rightMouseDown || flags.contains(.control) {
            if rightReveal && !flags.contains(.option) { onOptionClick?() }
            else { showMenu(from: sender) }
        } else if flags.contains(.command) {
            return // Let AppKit arrange the item.
        } else if doubleReveal && event?.clickCount == 2, let onDoubleClick {
            onDoubleClick()
        } else if flags.contains(.option), let onOptionClick {
            onOptionClick()
        } else if flags.contains(.shift), let onShiftClick {
            onShiftClick()
        } else {
            onToggle?()
        }
    }

    func showMenu() {
        if let button { showMenu(from: button) }
    }

    private func showMenu(from sender: NSStatusBarButton) {
        guard !menuOpen, let menu = makeMenu?() else { return }
        menuOpen = true
        sender.highlight(true)
        defer {
            sender.highlight(false)
            menuOpen = false
        }
        let y = sender.isFlipped ? sender.bounds.maxY + 2 : sender.bounds.minY - 2
        menu.popUp(positioning: nil, at: NSPoint(x: sender.bounds.minX, y: y), in: sender)
    }

    @objc(mouseEntered:) private func mouseEntered(with event: NSEvent) {
        guard event.window === button?.window, !menuOpen else { return }
        onHover?(true)
    }

    @objc(mouseExited:) private func mouseExited(with event: NSEvent) {
        if event.window === button?.window { onHover?(false) }
    }

    @objc private func screenChanged(_ event: Notification) {
        render()
        scheduleOrderCheck()
    }

    @objc private func itemMoved(_ event: Notification) {
        guard let window = event.object as? NSWindow,
              window === toggle?.button?.window || window === divider?.button?.window ||
              window === alwaysDivider?.button?.window else { return }
        scheduleOrderCheck()
    }

    private func scheduleOrderCheck() {
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(checkOrder), object: nil)
        perform(#selector(checkOrder), with: nil, afterDelay: 0.15)
    }

    @objc private func checkOrder() {
        // Ignore the artificial off-screen geometry while an item is wide.
        // A bad drag leaves both markers visible until the user repairs it.
        let items = [alwaysDivider, divider, toggle].compactMap { $0 }
            .filter { $0.isVisible && $0.length <= 100 }
        let centers = items.compactMap { $0.button?.window?.frame.midX }
        let ltr = NSApp.userInterfaceLayoutDirection == .leftToRight
        let ordered = zip(centers, centers.dropFirst()).allSatisfy { ltr ? $0 <= $1 : $0 >= $1 }
        let changed = ordered != isOrdered
        guard changed || checkingInitialOrder else { return }
        checkingInitialOrder = false
        isOrdered = ordered
        render()
        if changed { onLayoutChange?() }
    }

    /// Use new identities so the system forgets only Tucklet's placements.
    func resetPositions() {
        let repaired = !isOrdered
        stop()
        UserDefaults.standard.set("." + UUID().uuidString, forKey: Self.positionKey)
        apply(collapsed: display.collapsed, alwaysHidden: display.alwaysHidden,
              editing: display.editing, hideDivider: display.hideDivider,
              icon: display.icon, singleIcon: display.singleIcon, faded: display.faded)
        if repaired { onLayoutChange?() }
    }

    func stop() {
        NSObject.cancelPreviousPerformRequests(withTarget: self)
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        for item in [alwaysDivider, divider, toggle].compactMap({ $0 }) {
            // Older AppKit releases clear the saved position on explicit removal.
            let key = "NSStatusItem Preferred Position " + (item.autosaveName ?? "")
            let position = UserDefaults.standard.object(forKey: key)
            NSStatusBar.system.removeStatusItem(item)
            if let position { UserDefaults.standard.set(position, forKey: key) }
        }
        toggle = nil
        divider = nil
        alwaysDivider = nil
        isOrdered = true
        checkingInitialOrder = false
    }
}

extension StatusBarController {
    static func line(double: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 8, height: 16), flipped: false) { _ in
            NSColor.black.setFill()
            for x in double ? [1.0, 5.0] : [3.0] {
                NSBezierPath(roundedRect: NSRect(x: x, y: 1, width: 2, height: 14),
                             xRadius: 1, yRadius: 1).fill()
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    /// Vector templates adapt to menu-bar contrast, hover and Retina scaling.
    static func glyph(style: String, closed: Bool, marker: Bool) -> NSImage {
        let offset: CGFloat = marker ? 7 : 0
        let image = NSImage(size: NSSize(width: 18 + offset, height: 18), flipped: false) { _ in
            NSColor.black.set()
            if marker {
                NSBezierPath(roundedRect: NSRect(x: 0, y: 2, width: 2, height: 14),
                             xRadius: 1, yRadius: 1).fill()
            }
            func point(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
                NSPoint(x: offset + (closed ? x : 18 - x), y: y)
            }
            let path = NSBezierPath()
            path.lineWidth = 2
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            switch style {
            case "arrow", "chevron":
                let tip: CGFloat = style == "arrow" ? 2.5 : 6.5
                path.move(to: point(tip + 5.5, 14.5))
                path.line(to: point(tip, 9))
                path.line(to: point(tip + 5.5, 3.5))
                if style == "arrow" {
                    path.move(to: point(tip, 9))
                    path.line(to: point(15.5, 9))
                }
            case "line":
                path.move(to: point(5, 3))
                path.line(to: point(13, 15))
            case "dots":
                for x: CGFloat in [3, 9, 15] {
                    let center = point(x, 9)
                    let dot = NSRect(x: center.x - 1.75, y: center.y - 1.75, width: 3.5, height: 3.5)
                    if x == 3 {
                        path.lineWidth = 1.5
                        path.appendOval(in: dot.insetBy(dx: -0.5, dy: -0.5))
                    } else {
                        NSBezierPath(ovalIn: dot).fill()
                    }
                }
            default:
                path.move(to: point(8.5, 14))
                path.line(to: point(3.5, 9))
                path.line(to: point(8.5, 4))
                path.move(to: point(14.5, 3))
                path.line(to: point(14.5, 15))
            }
            path.stroke()
            return true
        }
        image.isTemplate = true
        return image
    }
}
