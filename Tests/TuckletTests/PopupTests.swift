import AppKit
import Testing
@testable import Tucklet

private final class FakeWindows: OnScreenWindowListing {
    var items = [OnScreenWindow]()
    func onScreenWindows() -> [OnScreenWindow] { items }
}

@Suite("Auto-hide")
struct PopupTests {
    let screen = PopupGuardDisplay(menuBarBand: CGRect(x: 0, y: 0, width: 1500, height: 28), height: 900)
    let popup = OnScreenWindow(ownerPID: 44, layer: AutoCollapsePopupGuard.popUpMenuLayer,
                               frame: CGRect(x: 1020, y: 25, width: 220, height: 167), number: 42)

    @Test func existingSystemOverlayDoesNotDelayHide() {
        let windows = FakeWindows()
        windows.items = [popup]
        let guarder = AutoCollapsePopupGuard(windows: windows, displays: { [screen] in [screen] },
                                             bundleIdentifier: { _ in "com.apple.system" }, ownPID: 1)
        guarder.reset()
        #expect(!guarder.defersCollapse())
    }

    @Test func menuHoldsUntilDismissed() {
        let windows = FakeWindows()
        let guarder = AutoCollapsePopupGuard(windows: windows, displays: { [screen] in [screen] },
                                             bundleIdentifier: { _ in "example.menu" }, ownPID: 1)
        guarder.reset()
        windows.items = [popup]
        #expect(guarder.defersCollapse())
        windows.items = []
        #expect(!guarder.defersCollapse())
    }

    @Test func unreadableNotificationBannerDoesNotHold() {
        let windows = FakeWindows()
        let guarder = AutoCollapsePopupGuard(windows: windows, displays: { [screen] in [screen] },
                                             bundleIdentifier: { _ in AutoCollapsePopupGuard.notificationCenterBundleIdentifier },
                                             notificationCenterPanelIsOpen: { false }, ownPID: 1)
        guarder.reset()
        windows.items = [OnScreenWindow(ownerPID: 65, layer: 15, frame: CGRect(x: 0, y: 0, width: 1500, height: 900))]
        #expect(!guarder.defersCollapse())
    }
}
