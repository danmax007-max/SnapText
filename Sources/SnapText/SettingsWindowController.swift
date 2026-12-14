import AppKit
import SnapTextCore
import SwiftUI

@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let settings: SettingsStore
    private let hotKeyManager: HotKeyManager
    private let historyStore: CaptureHistoryStore
    private let onCopyHistoryItem: (String) -> Void
    private var window: NSWindow?

    init(
        settings: SettingsStore,
        hotKeyManager: HotKeyManager,
        historyStore: CaptureHistoryStore,
        onCopyHistoryItem: @escaping (String) -> Void
    ) {
        self.settings = settings
        self.hotKeyManager = hotKeyManager
        self.historyStore = historyStore
        self.onCopyHistoryItem = onCopyHistoryItem
    }

    func show() {
        if let window {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            return
        }

        let rootView = SettingsView(
            settings: settings,
            hotKeyManager: hotKeyManager,
            historyStore: historyStore,
            onCopyHistoryItem: onCopyHistoryItem
        )

        let hostingController = NSHostingController(rootView: rootView)
        let newWindow = NSWindow(contentViewController: hostingController)
        newWindow.title = "SnapText Settings"
        newWindow.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        newWindow.setContentSize(NSSize(width: 560, height: 440))
        newWindow.minSize = NSSize(width: 500, height: 380)
        newWindow.center()
        newWindow.isReleasedWhenClosed = false
        newWindow.delegate = self

        self.window = newWindow
        NSApp.activate(ignoringOtherApps: true)
        newWindow.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        hotKeyManager.resume()
        window = nil
    }
}
