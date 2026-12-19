import Foundation
import Testing
@testable import Tucklet

// Never touch the user's preferences, including when tests run in parallel.
private final class MemoryDefaults: UserDefaults {
    private var values: [String: Data] = [:]
    override func set(_ value: Any?, forKey key: String) { values[key] = value as? Data }
    override func data(forKey key: String) -> Data? { values[key] }
}

@Suite("Settings and icon placement")
struct RulesTests {
    @Test func restoresIndependentLayoutsAndDisabledShortcut() {
        let store = MemoryDefaults()
        var prefs = Preferences()
        prefs.shortcut = nil
        prefs.place("calendar", in: .visible)
        prefs.layout = .work
        prefs.place("calendar", in: .always)
        prefs.locked = ["calendar"]
        prefs.sensitive = ["chat"]
        prefs.save(store)

        var restored = Preferences.load(store)
        #expect(restored == prefs)
        #expect(restored.rule(for: "calendar") == .always)
        restored.layout = .everyday
        #expect(restored.rule(for: "calendar") == .visible)
        restored.layout = .personal
        #expect(restored.rules.isEmpty)
    }

    @Test func missingOrCorruptSettingsUseDefaults() {
        let store = MemoryDefaults()
        #expect(Preferences.load(store) == Preferences())
        store.set(Data("broken".utf8), forKey: Preferences.key)
        #expect(Preferences.load(store) == Preferences())
        #expect(Preferences.load(store).shortcut == .standard)
    }

    @Test func clampsSavedDelays() {
        let store = MemoryDefaults()
        var prefs = Preferences()
        prefs.delay = -9
        prefs.hoverDelay = 30
        prefs.save(store)
        #expect(Preferences.load(store).delay == 0)
        #expect(Preferences.load(store).hoverDelay == 3)
        prefs.delay = 9_999
        prefs.hoverDelay = -0.02
        prefs.save(store)
        #expect(Preferences.load(store).delay == 3_600)
        #expect(Preferences.load(store).hoverDelay == 0.1)
    }

    @Test(arguments: NewApp.allCases)
    func unknownAppsFollowTheSelectedPolicy(policy: NewApp) {
        var prefs = Preferences()
        prefs.newApp = policy
        #expect(prefs.rule(for: "unknown") == (policy == .hide ? .hidden : .visible))
        prefs.place("unknown", in: .always)
        #expect(prefs.rule(for: "unknown") == .always)
    }

    @Test func ignoresLockedAppsAndHonorsManualMode() {
        var prefs = Preferences()
        prefs.locked = ["pinned"]
        prefs.place("pinned", in: .visible)
        prefs.applyDrag(["pinned": .hidden, "other": .visible])
        #expect(prefs.rules == ["pinned": .visible, "other": .visible])
        prefs.followDrag = false
        prefs.applyDrag(["other": .hidden, "new": .visible])
        #expect(prefs.rules == ["pinned": .visible, "other": .visible])
    }

    @Test func initialPlacementHandlesBothDirectionsAndMultipleIcons() {
        let positions: [String: [CGFloat]] = [
            "left": [92], "boundary": [100], "right": [109], "two": [84, 122], "missing": []
        ]
        let ltr = DragRules.placements(positions: positions, boundary: 100,
                                      leftToRight: true, previous: [:], initial: true)
        let rtl = DragRules.placements(positions: positions, boundary: 100,
                                      leftToRight: false, previous: [:], initial: true)
        #expect(ltr == ["left": .hidden, "boundary": .visible, "right": .visible, "two": .visible])
        #expect(rtl == ["left": .visible, "boundary": .visible, "right": .hidden, "two": .visible])
    }

    @Test func partialSnapshotsOnlyMoveKnownAppsAcrossBoundary() {
        let previous: [String: SectionRule] = ["moving": .hidden, "same": .visible, "missing": .hidden]
        let delta = DragRules.placements(positions: ["moving": [108], "same": [130], "unknown": [66]],
                                         boundary: 100, leftToRight: true, previous: previous, initial: false)
        #expect(delta == ["moving": .visible])
    }
}

@Suite("Visibility plans")
struct VisibilityPlanTests {
    private let own = "test.tucklet"
    private let system = "com.apple.example"
    private var prefs: Preferences {
        var value = Preferences()
        value.rules = ["keep": .visible, "hide": .hidden, "private": .always, "chat": .visible]
        value.sensitive = ["chat"]
        return value
    }

    private func plan(_ state: BarState, settings: Preferences? = nil,
                      presenting: Bool = false, paused: Bool = false) -> VisibilityPlan? {
        VisibilityPlan.resolve(own: own, running: ["keep", "hide", "private", "chat", system, "new"],
                               prefs: settings ?? prefs, state: state, presenting: presenting, paused: paused)
    }

    @Test func collapsedKeepsTheAppSystemItemsAndVisibleApps() throws {
        let allowed = try #require(plan(.collapsed)?.allowed)
        #expect(VisibilityPlan.protectedIDs.isSubset(of: allowed))
        #expect(allowed.isSuperset(of: [own, system, "keep", "chat"]))
        #expect(allowed.isDisjoint(with: ["hide", "private", "new"]))
    }

    @Test func expandingKeepsTheAlwaysHiddenSectionPrivate() throws {
        let allowed = try #require(plan(.expanded)?.allowed)
        #expect(allowed.isSuperset(of: [own, system, "keep", "chat", "hide", "new"]))
        #expect(!allowed.contains("private"))
        #expect(plan(.all) == nil)
        #expect(plan(.collapsed, paused: true) == nil)
    }

    @Test func noRestrictionWhenNothingNeedsHiding() {
        var settings = Preferences()
        settings.place("offline", in: .always)
        #expect(plan(.expanded, settings: settings) == nil)
        settings.newApp = .keep
        #expect(plan(.collapsed, settings: settings) == nil)
        settings.newApp = .ask
        #expect(plan(.collapsed, settings: settings) == nil)
    }

    @Test func presentingKeepsSensitiveAppsOutOfReveals() throws {
        let collapsed = try #require(plan(.collapsed, presenting: true)?.allowed)
        #expect(collapsed.isSuperset(of: [own, system]))
        #expect(collapsed.isDisjoint(with: ["keep", "chat", "hide", "new", "private"]))
        for state in [BarState.expanded, .all] {
            let allowed = try #require(plan(state, presenting: true)?.allowed)
            #expect(allowed.isSuperset(of: [own, system, "keep", "hide", "new"]))
            #expect(allowed.isDisjoint(with: ["chat", "private"]))
        }
    }
}
