import XCTest
@testable import IherkTerminal

@MainActor
final class AccessibilityStoreTests: XCTestCase {

    private var directory: URL!

    override func setUpWithError() throws {
        directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("iherk-a11y-tests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testNothingIsGrantedByDefault() {
        let store = AccessibilityStore(directory: directory)
        XCTAssertTrue(store.grants.isEmpty)
        XCTAssertFalse(store.isEnabled(UUID()))
    }

    func testGrantingAndRevokingOnePane() {
        let store = AccessibilityStore(directory: directory)
        let pane = UUID()

        store.setEnabled(true, for: pane, label: "Local Shell")
        XCTAssertTrue(store.isEnabled(pane))
        XCTAssertEqual(store.grants.count, 1)

        store.revoke(pane)
        XCTAssertFalse(store.isEnabled(pane))
        XCTAssertTrue(store.grants.isEmpty)
    }

    func testGrantingTwiceUpdatesTheLabelWithoutDuplicating() {
        let store = AccessibilityStore(directory: directory)
        let pane = UUID()
        store.setEnabled(true, for: pane, label: "old")
        store.setEnabled(true, for: pane, label: "new")
        XCTAssertEqual(store.grants.count, 1)
        XCTAssertEqual(store.grants.first?.label, "new")
    }

    /// Pane session ids survive in `layout.json`, so a grant has to land back
    /// on the same pane after a relaunch rather than on a stranger.
    func testGrantsSurviveAReload() {
        let pane = UUID()
        AccessibilityStore(directory: directory).setEnabled(true, for: pane, label: "Local Shell")

        let reloaded = AccessibilityStore(directory: directory)
        XCTAssertTrue(reloaded.isEnabled(pane))
        XCTAssertFalse(reloaded.isEnabled(UUID()))
    }

    func testRevokeAllClearsEverything() {
        let store = AccessibilityStore(directory: directory)
        store.setEnabled(true, for: UUID(), label: "a")
        store.setEnabled(true, for: UUID(), label: "b")
        store.revokeAll()
        XCTAssertTrue(store.grants.isEmpty)
        XCTAssertTrue(AccessibilityStore(directory: directory).grants.isEmpty)
    }

    func testPruneDropsGrantsForPanesThatAreGone() {
        let store = AccessibilityStore(directory: directory)
        let live = UUID()
        let closed = UUID()
        store.setEnabled(true, for: live, label: "live")
        store.setEnabled(true, for: closed, label: "closed")

        store.prune(keeping: [live])

        XCTAssertTrue(store.isEnabled(live))
        XCTAssertFalse(store.isEnabled(closed))
    }
}
