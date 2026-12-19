import Foundation

enum SectionRule: String, Codable, CaseIterable, Identifiable {
    case visible = "Keep"
    case hidden = "Hide"
    case always = "Always hide"
    var id: Self { self }
}

enum Layout: String, Codable, CaseIterable, Identifiable {
    case everyday = "Everyday", work = "Work", personal = "Personal"
    var id: Self { self }
    var symbol: String {
        switch self {
        case .everyday: return "sun.max"
        case .work: return "briefcase"
        case .personal: return "house"
        }
    }
}

enum NewApp: String, Codable, CaseIterable {
    case hide = "Hide", keep = "Keep", ask = "Ask me"
}

enum Glyph: String, Codable, CaseIterable {
    case fold, arrow, chevron, dots, line
}

struct Preferences: Codable, Equatable {
    var layout = Layout.everyday
    var layouts: [String: [String: SectionRule]] = [:]
    var sensitive: Set<String> = []
    var locked: Set<String> = []
    var followDrag = true
    var newApp = NewApp.hide
    var filterAtLaunch = true
    var delay = 15
    var hover = false
    var hoverDelay = 0.35
    var scroll = false
    var shake = false
    var emptyClick = false
    var leave = false
    var outside = false
    var hoverIcon = false
    var openWide = false
    var rightReveal = false
    var doubleReveal = false
    var showSettingsAtLaunch: Bool?
    var fade = false
    var glyph = Glyph.fold
    var legacyAlways = false
    var legacySingle = false
    var legacyHideDivider = true
    var automaticPresentation = false
    var monitorCapture = true
    var pauseForExtras = false
    var deskSwitch = false
    var shortcut: Shortcut? = .standard
    var finderShortcut: Shortcut?
    var presentationShortcut: Shortcut?
    var checkUpdates = false

    var rules: [String: SectionRule] {
        get { layouts[layout.rawValue] ?? [:] }
        set { layouts[layout.rawValue] = newValue }
    }

    func rule(for id: String) -> SectionRule {
        rules[id] ?? (newApp == .hide ? .hidden : .visible)
    }

    mutating func place(_ id: String, in section: SectionRule) {
        rules[id] = section
    }

    mutating func applyDrag(_ changes: [String: SectionRule]) {
        guard followDrag else { return }
        for (id, section) in changes where !locked.contains(id) {
            place(id, in: section)
        }
    }

    static let key = "Tucklet.preferences.v1"
    static func load(_ defaults: UserDefaults = .standard) -> Preferences {
        guard let data = defaults.data(forKey: key),
              var prefs = try? JSONDecoder().decode(Preferences.self, from: data) else { return Preferences() }
        prefs.delay = min(3600, max(0, prefs.delay))
        prefs.hoverDelay = min(3, max(0.1, prefs.hoverDelay))
        return prefs
    }
    func save(_ defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }
}

/// .all releases any held restriction, including the always-hidden section.
enum BarState: Equatable { case collapsed, expanded, all }

struct VisibilityPlan: Equatable {
    static let protectedIDs: Set<String> = [
        "com.apple.MenuBarAgent", "com.apple.controlcenter", "com.apple.systemuiserver",
        "com.apple.notificationcenterui"
    ]
    let allowed: Set<String>

    static func resolve(own: String, running: Set<String>, prefs: Preferences,
                        state: BarState, presenting: Bool, paused: Bool) -> VisibilityPlan? {
        guard !paused, state != .all || presenting else { return nil }
        var keep = protectedIDs.union([own])
        let candidates = running.union(prefs.rules.keys)
        for id in candidates {
            if id.hasPrefix("com.apple.") { keep.insert(id); continue }
            if presenting && (state == .collapsed || prefs.sensitive.contains(id)) { continue }
            switch prefs.rule(for: id) {
            case .visible: keep.insert(id)
            case .hidden: if state != .collapsed { keep.insert(id) }
            case .always: break
            }
        }
        // An unrestricted bar also restores the system extras macOS filters implicitly.
        if state != .collapsed && !presenting &&
            !prefs.rules.contains(where: { $0.value == .always && running.contains($0.key) }) {
            return nil
        }
        if !presenting && prefs.newApp != .hide && running.isSubset(of: keep) { return nil }
        return VisibilityPlan(allowed: keep)
    }
}

/// Compare a new AX snapshot to the previous fully shown layout. A partial
/// snapshot during a filter must never overwrite unrelated saved choices.
enum DragRules {
    static func placements(positions: [String: [CGFloat]], boundary: CGFloat,
                           leftToRight: Bool, previous: [String: SectionRule],
                           initial: Bool) -> [String: SectionRule] {
        var result = [String: SectionRule]()
        for (id, values) in positions where !values.isEmpty {
            let visible = values.contains { leftToRight ? $0 >= boundary : $0 <= boundary }
            let side: SectionRule = visible ? .visible : .hidden
            if initial || (previous[id] != nil && side != previous[id]) { result[id] = side }
        }
        return result
    }
}
