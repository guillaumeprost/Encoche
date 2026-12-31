import Testing

@testable import Encoche

@MainActor
struct TabsTests {
    @Test func disabledTabsLeaveTheBar() {
        let tabs = NotchTab.shown(disabled: [.shelf, .clipboard], current: .home) { _ in true }
        #expect(tabs == NotchTab.allCases.filter { $0 != .shelf && $0 != .clipboard })
    }

    @Test func aDisabledTabShowsWhileItIsOpen() {
        let tabs = NotchTab.shown(disabled: [.shelf], current: .shelf) { _ in true }
        #expect(tabs.contains(.shelf))
    }

    @Test func anEnabledTabStillNeedsItsApp() {
        let tabs = NotchTab.shown(disabled: [], current: .home) { $0 != .music }
        #expect(!tabs.contains(.music))
    }

    @Test func homeCannotBeDisabled() {
        #expect(!NotchTab.optional.contains(.home))
        #expect(NotchTab.disabled(from: ["home", "shelf", "ancien-onglet"]) == [.shelf])
    }
}
