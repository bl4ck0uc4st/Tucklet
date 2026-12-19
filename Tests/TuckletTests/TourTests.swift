import Testing
@testable import Tucklet

@Suite("Practice menu bar")
struct TourTests {
    @Test func normalAndOptionClick() {
        var demo = TourDemo()
        #expect(demo.active == nil)
        demo.click(secondary: false, option: false, rightReveals: false)
        #expect(demo.bar == .expanded)
        demo.click(secondary: false, option: true, rightReveals: false)
        #expect(demo.active == .all)
        demo.perform(.toggle)
        #expect(demo.bar == .collapsed)
    }

    @Test func secondaryClickPreservesPreview() {
        var demo = TourDemo()
        demo.perform(.all)
        demo.click(secondary: true, option: false, rightReveals: false)
        #expect(demo.active == .menu)
        #expect(demo.bar == .all)
        demo.perform(.menu)
        #expect(demo.active == .all)
        demo.perform(.all)
        #expect(demo.active == nil)
    }

    @Test func customSecondaryClick() {
        var demo = TourDemo()
        demo.click(secondary: true, option: false, rightReveals: true)
        #expect(demo.active == .all)
        demo.click(secondary: true, option: true, rightReveals: true)
        #expect(demo.active == .menu)
        demo.perform(.toggle)
        #expect(!demo.showsMenu)
        #expect(demo.bar == .collapsed)
    }
}
