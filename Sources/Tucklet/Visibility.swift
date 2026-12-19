import AppKit

/// Owns a single live menu-bar filter. Releasing the handle restores normal
/// macOS behavior. A late reply must never hide icons after a user reveal.
@MainActor
final class Visibility {
    private let provider: NativeVisibilityProviding
    private let installed: () -> Bool
    private var live: NativeVisibilityAssertion?
    private var current: VisibilityPlan?
    private var pending: VisibilityPlan?
    private var timeout: DispatchWorkItem?
    private var generation = 0
    var onResult: ((String?) -> Void)?
    private(set) var blocked = false
    var active: Bool { live != nil }

    init(provider: NativeVisibilityProviding = NativeVisibilityBridge(),
         installed: @escaping () -> Bool = {
             Bundle.main.bundleURL.resolvingSymlinksInPath().path.hasPrefix("/Applications/")
         }) {
        self.provider = provider
        self.installed = installed
    }

    func apply(_ plan: VisibilityPlan?, force: Bool = false) {
        guard let plan else {
            release()
            onResult?(nil)
            return
        }
        if !force {
            if pending == plan { return }
            if current == plan && pending == nil { onResult?(nil); return }
        }
        guard installed() else { fail("Move Tucklet to /Applications and open it there to hide icons."); return }
        guard !blocked, provider.isAvailable else {
            fail("This macOS build does not support menu bar filtering. All icons are visible.")
            return
        }
        generation &+= 1
        let token = generation
        pending = plan
        timeout?.cancel()
        let check = DispatchWorkItem { [weak self] in
            guard let self, token == self.generation, self.pending != nil else { return }
            self.fail("macOS took too long to respond. Show All restored your icons. Try again.")
        }
        timeout = check
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: check)
        provider.activate(allowedSystemItems: Array(0..<64), allowedBundleIdentifiers: plan.allowed.sorted()) {
            [weak self] result in
            guard let self, self.generation == token else {
                if case let .success(stale) = result { stale.invalidate() }
                return
            }
            self.timeout?.cancel()
            self.pending = nil
            switch result {
            case let .success(handle):
                let previous = self.live
                self.current = plan
                self.live = handle
                previous?.invalidate()
                self.onResult?(nil)
            case let .failure(error):
                self.blocked = VisibilityRestrictionRefusal.matches(error)
                self.fail(self.blocked ? "This version of macOS blocks menu bar filtering. Your icons are visible."
                          : "macOS couldn’t hide icons. \(error.localizedDescription)")
            }
        }
    }

    private func fail(_ message: String) {
        release()
        onResult?(message)
    }

    func release() {
        generation &+= 1
        timeout?.cancel()
        timeout = nil
        pending = nil
        current = nil
        live?.invalidate()
        live = nil
    }
}
