import AppKit
import Testing
@testable import Tucklet

// Dispatch only inside the test process. Never start the status item, register
// a login service or send keyboard events to other applications.
@Suite("Return to the menu bar", .serialized)
@MainActor
struct MenuCommandTests {
    private func commandQ() throws -> NSEvent {
        try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
            timestamp: 0, windowNumber: 0, context: nil, characters: "q",
            charactersIgnoringModifiers: "q", isARepeat: false, keyCode: 12))
    }

    private func checkCommands(_ menu: NSMenu) throws {
        let quit = try #require(menu.item(withTitle: "Quit Tucklet"))
        #expect(quit.keyEquivalent.isEmpty)
        #expect(quit.action == #selector(NSApplication.terminate(_:)))
        let bindings = menu.items.filter { $0.keyEquivalent == "q" }
        #expect(bindings.count == 1)
        let command = try #require(bindings.first)
        #expect(command.keyEquivalentModifierMask == .command)
        #expect(command.title == "Return to Menu Bar")
        #expect(command.action != quit.action)
    }

    @Test func bothMenusKeepQuitExplicit() throws {
        _ = NSApplication.shared
        let delegate = Delegate()
        let main = delegate.makeMainMenu()
        try checkCommands(#require(main.items.first?.submenu))
        try checkCommands(delegate.model.makeMenu())
        #expect(!delegate.applicationShouldTerminateAfterLastWindowClosed(NSApplication.shared))
    }

    @Test func commandQClosesSettingsAndFinderWithoutChangingVisibility() throws {
        _ = NSApplication.shared
        let delegate = Delegate()
        let model = delegate.model
        let main = delegate.makeMainMenu()
        let settings = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: true)
        settings.isReleasedWhenClosed = false
        settings.delegate = model
        model.settings = settings
        model.tourPresented = true
        let panel = NSPanel(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)
        panel.isReleasedWhenClosed = false
        panel.contentView = NSView()
        model.finder = panel
        let before = model.prefs
        let state = model.state
        let event = try commandQ()
        #expect(main.performKeyEquivalent(with: event))
        #expect(model.settings == nil)
        #expect(model.finder == nil)
        #expect(panel.contentView == nil)
        #expect(!model.tourPresented)
        #expect(model.prefs == before)
        #expect(model.state == state)
    }

    @Test func quickActionsAndRepeatedCommandQLeaveControlsUsable() throws {
        _ = NSApplication.shared
        let model = AppModel()
        model.setPresentation(true)
        let menu = model.makeMenu()
        let event = try commandQ()
        #expect(menu.performKeyEquivalent(with: event))
        #expect(menu.performKeyEquivalent(with: event))
        #expect(model.presenting)
        #expect(model.collapsed)
        let control = try #require(menu.items.firstIndex { $0.title == "Show hidden icons" })
        menu.performActionForItem(at: control)
        #expect(!model.collapsed)
        model.toggle()
        #expect(model.collapsed)
        model.stop()
    }
}
