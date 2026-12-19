import Foundation
import Testing
@testable import Tucklet

private final class FakeHandle: NativeVisibilityAssertion {
    private(set) var invalidations = 0
    func invalidate() { invalidations += 1 }
}

// Reply explicitly so each race has a deterministic order. No real restriction
// is installed, and no Accessibility permission is required to run these tests.
private final class FakeProvider: NativeVisibilityProviding {
    struct Request {
        let system: [Int]
        let bundles: [String]
        let reply: (Result<NativeVisibilityAssertion, Error>) -> Void
    }
    var isAvailable = true
    private(set) var requests: [Request] = []

    func activate(allowedSystemItems: [Int], allowedBundleIdentifiers: [String],
                  completion: @escaping (Result<NativeVisibilityAssertion, Error>) -> Void) {
        requests.append(Request(system: allowedSystemItems, bundles: allowedBundleIdentifiers, reply: completion))
    }

    func succeed(_ index: Int) throws -> FakeHandle {
        try #require(requests.indices.contains(index))
        let handle = FakeHandle()
        requests[index].reply(.success(handle))
        return handle
    }

    func fail(_ index: Int, with error: Error) throws {
        try #require(requests.indices.contains(index))
        requests[index].reply(.failure(error))
    }
}

@Suite("Native visibility lifecycle")
@MainActor
struct VisibilityTests {
    private let provider = FakeProvider()
    private let first = VisibilityPlan(allowed: ["z", "a"])
    private let second = VisibilityPlan(allowed: ["b"])
    private let denied = NSError(domain: "MenuBarClientCore.VisibilityRestrictionError", code: 1)

    @Test func skipsRepeatedRequestsUnlessForced() throws {
        let engine = Visibility(provider: provider, installed: { true })
        engine.apply(first)
        engine.apply(first)
        let request = try #require(provider.requests.first)
        #expect(request.bundles == ["a", "z"])
        #expect(!request.system.isEmpty)
        let initial = try provider.succeed(0)
        engine.apply(first)
        #expect(provider.requests.count == 1)

        engine.apply(first, force: true)
        #expect(initial.invalidations == 0)
        let replacement = try provider.succeed(1)
        #expect(initial.invalidations == 1)
        #expect(engine.active)
        engine.release()
        engine.release()
        #expect(replacement.invalidations == 1)
        #expect(!engine.active)
    }

    @Test func revealDropsLiveAndLateRestrictions() throws {
        let engine = Visibility(provider: provider, installed: { true })
        var results: [String?] = []
        engine.onResult = { results.append($0) }
        engine.apply(first)
        let live = try provider.succeed(0)
        engine.apply(second)
        engine.apply(nil)
        #expect(live.invalidations == 1)
        let late = try provider.succeed(1)
        #expect(late.invalidations == 1)
        #expect(!engine.active)
        #expect(results == [nil, nil])
    }

    @Test func newestRequestWinsEvenWhenResponsesAreReversed() throws {
        let engine = Visibility(provider: provider, installed: { true })
        engine.apply(first)
        engine.apply(second)
        engine.apply(first)
        let current = try provider.succeed(2)
        try provider.fail(1, with: denied)
        let obsolete = try provider.succeed(0)
        #expect(obsolete.invalidations == 1)
        #expect(current.invalidations == 0)
        #expect(!engine.blocked)
        #expect(engine.active)
        engine.release()
        #expect(current.invalidations == 1)
    }

    @Test func transientFailureReleasesOldHandleAndAllowsRetry() throws {
        let engine = Visibility(provider: provider, installed: { true })
        var message: String?
        engine.onResult = { message = $0 }
        engine.apply(first)
        let old = try provider.succeed(0)
        engine.apply(second)
        try provider.fail(1, with: NSError(domain: "Temporary", code: 1))
        #expect(message != nil)
        #expect(!engine.blocked)
        #expect(!engine.active)
        #expect(old.invalidations == 1)
        engine.apply(second)
        let retry = try provider.succeed(2)
        #expect(engine.active)
        #expect(message == nil)
        engine.release()
        #expect(retry.invalidations == 1)
    }

    @Test func wrappedSystemRefusalStopsFurtherRequests() throws {
        let engine = Visibility(provider: provider, installed: { true })
        engine.apply(first)
        let nested = NSError(domain: "Wrapper", code: 8, userInfo: [NSUnderlyingErrorKey: denied])
        try provider.fail(0, with: nested)
        #expect(engine.blocked)
        #expect(!engine.active)
        engine.apply(second, force: true)
        #expect(provider.requests.count == 1)
        #expect(!engine.active)
    }

    @Test func installationAndAvailabilityFailuresLeaveIconsVisible() {
        var installed = false
        let engine = Visibility(provider: provider, installed: { installed })
        var failures = 0
        engine.onResult = { if $0 != nil { failures += 1 } }
        engine.apply(first)
        installed = true
        provider.isAvailable = false
        engine.apply(second)
        #expect(failures == 2)
        #expect(provider.requests.isEmpty)
        #expect(!engine.active)
        #expect(!engine.blocked)
    }

    @Test func timeoutRestoresIconsAndRejectsLateReply() async throws {
        let engine = Visibility(provider: provider, installed: { true })
        var message: String?
        engine.onResult = { message = $0 }
        engine.apply(first)
        let old = try provider.succeed(0)
        engine.apply(second)
        // Let the real main-queue watchdog run, with a bounded wait if it fails.
        let deadline = ContinuousClock.now + .seconds(6)
        while message == nil && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(message != nil)
        #expect(old.invalidations == 1)
        let late = try provider.succeed(1)
        #expect(late.invalidations == 1)
        #expect(!engine.active)
        #expect(!engine.blocked)
        engine.apply(second)
        let retry = try provider.succeed(2)
        #expect(engine.active)
        engine.release()
        #expect(retry.invalidations == 1)
    }
}
