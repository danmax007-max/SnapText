import AppKit
import SnapTextCore
import XCTest

final class HotKeyShortcutTests: XCTestCase {
    func testDefaultShortcutDisplayAndValidity() {
        let shortcut = HotKeyShortcut.defaultShortcut
        XCTAssertEqual(shortcut.keyCode, 19)
        XCTAssertTrue(shortcut.isValid)
        XCTAssertEqual(shortcut.displayString, "⇧⌘2")
    }

    func testDisplayOrderingWithAllModifiers() {
        let shortcut = HotKeyShortcut(
            keyCode: 0x00, // A
            carbonModifiers: HotKeyShortcut.carbonControlKey
                | HotKeyShortcut.carbonOptionKey
                | HotKeyShortcut.carbonShiftKey
                | HotKeyShortcut.carbonCmdKey
        )
        XCTAssertEqual(shortcut.displayString, "⌃⌥⇧⌘A")
        XCTAssertTrue(shortcut.isValid)
    }

    func testValidationRequiresPrimaryModifierAndNonModifierKey() {
        let shiftOnly = HotKeyShortcut(keyCode: 0x00, carbonModifiers: HotKeyShortcut.carbonShiftKey)
        XCTAssertFalse(shiftOnly.isValid)

        let bareCommandKey = HotKeyShortcut(keyCode: 0x37, carbonModifiers: HotKeyShortcut.carbonCmdKey)
        XCTAssertFalse(bareCommandKey.isValid)

        let optionSpace = HotKeyShortcut(keyCode: 0x31, carbonModifiers: HotKeyShortcut.carbonOptionKey)
        XCTAssertTrue(optionSpace.isValid)
        XCTAssertEqual(optionSpace.displayString, "⌥Space")
    }

    func testAppKitFlagsConversionAndCodableRoundTrip() throws {
        let flags: NSEvent.ModifierFlags = [.command, .shift]
        let carbonMods = HotKeyShortcut.carbonModifiers(from: flags)
        let original = HotKeyShortcut(keyCode: 19, carbonModifiers: carbonMods)

        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(HotKeyShortcut.self, from: data)
        XCTAssertEqual(decoded, original)
    }
}
