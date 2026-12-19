import AppKit
import ApplicationServices

struct Candidate: Identifiable {
    let id: String
    let name: String
    let url: URL?
    let pid: pid_t?
    var outsideApplications: Bool { url.map { !$0.path.hasPrefix("/Applications/") } ?? false }
    var icon: NSImage {
        if let url { return NSWorkspace.shared.icon(forFile: url.path) }
        return NSImage(systemSymbolName: "app.dashed", accessibilityDescription: nil) ?? NSImage()
    }
}

struct BarRead {
    var centers = [String: [CGFloat]]()
    var hasSystemExtras = false
}

enum Catalog {
    static let own = "io.github.bl4ck0uc4st.Tucklet"
    static var granted: Bool { AXIsProcessTrusted() }

    static func ask() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        if !AXIsProcessTrustedWithOptions([key: true] as CFDictionary) {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                NSWorkspace.shared.open(url)
            }
        }
    }

    /// Without Accessibility, offer running applications as potential menu
    /// owners. Their presence alone does not imply they provide a status item.
    static func running(saved: Set<String>, verified: Set<String>) -> [Candidate] {
        var items = [String: Candidate]()
        for app in NSWorkspace.shared.runningApplications {
            guard let id = app.bundleIdentifier, id != own, !id.hasPrefix("com.apple."),
                  !app.isTerminated, let url = app.bundleURL, url.pathExtension == "app" else { continue }
            let path = url.path
            if !verified.contains(id), !saved.contains(id) {
                guard !path.contains("/Contents/Frameworks/"), !path.contains("/Contents/XPCServices/"),
                      !path.hasPrefix("/System/"), app.activationPolicy != .prohibited else { continue }
            }
            items[id] = Candidate(id: id, name: app.localizedName ?? url.deletingPathExtension().lastPathComponent,
                                  url: url, pid: app.processIdentifier)
        }
        for id in saved where items[id] == nil {
            let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
            items[id] = Candidate(id: id, name: url?.deletingPathExtension().lastPathComponent ?? id,
                                  url: url, pid: nil)
        }
        return items.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static func attribute(_ item: AXUIElement, _ name: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(item, name as CFString, &result) == .success else { return nil }
        return result
    }

    private static func children(_ element: AXUIElement) -> [AXUIElement] {
        attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
    }

    private static func center(_ element: AXUIElement) -> CGFloat? {
        guard let rawPoint = attribute(element, kAXPositionAttribute),
              let rawSize = attribute(element, kAXSizeAttribute),
              CFGetTypeID(rawPoint) == AXValueGetTypeID(), CFGetTypeID(rawSize) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(rawPoint as! AXValue, .cgPoint, &point),
              AXValueGetValue(rawSize as! AXValue, .cgSize, &size),
              size.width > 0, size.height > 0 else { return nil }
        return point.x + size.width / 2
    }

    /// Read only AXExtrasMenuBar elements. No screen pixels or document data.
    static func scan(completion: @escaping (BarRead) -> Void) {
        guard granted else { return }
        let owners: [(String, pid_t)] = NSWorkspace.shared.runningApplications.compactMap { app in
            guard let id = app.bundleIdentifier, id != own, !app.isTerminated else { return nil }
            if id.hasPrefix("com.apple.") {
                guard id == "com.apple.MenuBarAgent" || id == "com.apple.controlcenter" else { return nil }
            } else if app.bundleURL?.pathExtension != "app" { return nil }
            return (id, app.processIdentifier)
        }
        let extras = Set(["focus", "nowplaying", "now-playing", "siri", "user", "stageManager", "camera", "liveactivity"])
        DispatchQueue.global(qos: .userInitiated).async {
            var result = BarRead()
            let lock = NSLock()
            DispatchQueue.concurrentPerform(iterations: owners.count) { index in
                let (id, pid) = owners[index]
                let app = AXUIElementCreateApplication(pid)
                AXUIElementSetMessagingTimeout(app, 0.16)
                guard let bar = attribute(app, "AXExtrasMenuBar"),
                      CFGetTypeID(bar) == AXUIElementGetTypeID() else { return }
                let icons = children(bar as! AXUIElement)
                if id.hasPrefix("com.apple.") {
                    for group in icons {
                        for item in [group] + children(group) {
                            if let name = attribute(item, kAXIdentifierAttribute) as? String,
                               extras.contains(where: { name.localizedCaseInsensitiveContains($0) }) {
                                lock.lock(); result.hasSystemExtras = true; lock.unlock()
                                return
                            }
                        }
                    }
                } else if !icons.isEmpty {
                    let xs = icons.compactMap(center)
                    lock.lock()
                    result.centers[id, default: []].append(contentsOf: xs)
                    lock.unlock()
                }
            }
            let snapshot = result
            DispatchQueue.main.async { completion(snapshot) }
        }
    }
}

// The overflow indicator's AX identifier was documented by Hidden Bar.
// Look only under the active extras bar and never close an open indicator.
extension Catalog {
    @MainActor
    static func openOverflow(if stillRequested: @escaping () -> Bool) {
        guard granted,
              let owner = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.MenuBarAgent").first else { return }
        let pid = owner.processIdentifier
        let request = DispatchQueue(label: "Tucklet.Overflow", qos: .userInitiated)
        request.asyncAfter(deadline: .now() + 0.32) {
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.18)
            guard let bar = attribute(app, kAXExtrasMenuBarAttribute),
                  CFGetTypeID(bar) == AXUIElementGetTypeID() else { return }
            var nodes = [bar as! AXUIElement]
            let deadline = DispatchTime.now() + 0.7
            for _ in 0...5 {
                var next = [AXUIElement]()
                for element in nodes.prefix(128) {
                    guard DispatchTime.now() < deadline else { return }
                    AXUIElementSetMessagingTimeout(element, 0.1)
                    let id = attribute(element, kAXIdentifierAttribute) as? String
                    if id == "menu-bar-overflow-indicator-expanded" { return }
                    if id == "menu-bar-overflow-indicator" {
                        DispatchQueue.main.async {
                            guard stillRequested(), granted else { return }
                            _ = AXUIElementPerformAction(element, kAXPressAction as CFString)
                        }
                        return
                    }
                    next.append(contentsOf: children(element))
                }
                if next.isEmpty { break }
                nodes = next
            }
        }
    }
}
