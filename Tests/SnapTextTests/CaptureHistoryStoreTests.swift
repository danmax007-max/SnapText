import Foundation
import SnapTextCore
import XCTest

final class CaptureHistoryStoreTests: XCTestCase {
    @MainActor
    func testAddDeduplicatesAndLimitsMenuBarItemsToTen() {
        let suiteName = "SnapTextTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = CaptureHistoryStore(userDefaults: defaults, maxStoredItems: 25)

        for idx in 1...12 {
            store.add("Capture \(idx)")
        }

        XCTAssertEqual(store.items.count, 12)
        XCTAssertEqual(store.menuBarItems.count, 10)
        XCTAssertEqual(store.menuBarItems.first?.text, "Capture 12")
        XCTAssertEqual(store.menuBarItems.last?.text, "Capture 3")

        // Re-adding existing item moves it to the top without duplicating.
        store.add("Capture 5")
        XCTAssertEqual(store.items.count, 12)
        XCTAssertEqual(store.items.first?.text, "Capture 5")
    }

    @MainActor
    func testSearchDeleteClearAndPersistenceRoundTrip() {
        let suiteName = "SnapTextTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = CaptureHistoryStore(userDefaults: defaults, maxStoredItems: 10)
        store.add("Invoice INV-101")
        store.add("Shipping Address")
        store.add("Invoice INV-202")

        let filtered = store.filtered(by: "invoice")
        XCTAssertEqual(filtered.map(\.text), ["Invoice INV-202", "Invoice INV-101"])

        let reloaded = CaptureHistoryStore(userDefaults: defaults, maxStoredItems: 10)
        XCTAssertEqual(reloaded.items.map(\.text), ["Invoice INV-202", "Shipping Address", "Invoice INV-101"])

        if let idToDelete = reloaded.items.first?.id {
            reloaded.delete(id: idToDelete)
        }
        XCTAssertEqual(reloaded.items.count, 2)

        reloaded.clear()
        XCTAssertTrue(reloaded.items.isEmpty)
    }

    @MainActor
    func testMenuPreviewFlattensNewlinesAndTruncates() {
        let preview = CaptureHistoryStore.menuPreview(for: "Line 1\nLine 2\nLine 3", maxLength: 14)
        XCTAssertEqual(preview, "Line 1 ⏎ Line…")
    }
}
