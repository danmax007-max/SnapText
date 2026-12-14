import AppKit
import Foundation
import SnapTextCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let settings = SettingsStore()
    private let historyStore = CaptureHistoryStore()
    private let hotKeyManager = HotKeyManager()
    private let overlayController = CaptureOverlayController()
    private let hudController = FloatingHUDController()
    private let permissionPromptController = PermissionPromptController()

    private lazy var settingsWindowController = SettingsWindowController(
        settings: settings,
        hotKeyManager: hotKeyManager,
        historyStore: historyStore,
        onCopyHistoryItem: { [weak self] text in
            self?.copyTextToClipboardAndNotify(text, recordInHistory: false)
        }
    )

    private var statusItem: NSStatusItem?
    private let statusMenu = NSMenu()
    private var isCapturing = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        settings.applyDockVisibility()
        setupStatusItem()
        setupHotKey()
    }

    func applicationWillTerminate(_ notification: Notification) {
        hotKeyManager.tearDown()
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            let image = NSImage(
                systemSymbolName: "text.viewfinder",
                accessibilityDescription: "SnapText"
            )
            image?.isTemplate = true
            button.image = image
            button.toolTip = "SnapText — Capture Screen Text"
        }

        statusMenu.delegate = self
        statusMenu.autoenablesItems = false
        item.menu = statusMenu
        self.statusItem = item
        rebuildStatusMenu()
    }

    private func setupHotKey() {
        hotKeyManager.onTrigger = { [weak self] in
            self?.startCaptureFlow()
        }
        _ = hotKeyManager.register(settings.shortcut)
    }

    // MARK: - NSMenuDelegate

    func menuNeedsUpdate(_ menu: NSMenu) {
        settings.refreshLaunchAtLoginStatus()
        rebuildStatusMenu()
    }

    private func rebuildStatusMenu() {
        statusMenu.removeAllItems()

        let captureItem = NSMenuItem(
            title: "Capture Text (\(settings.shortcut.displayString))",
            action: #selector(handleCaptureAction),
            keyEquivalent: ""
        )
        captureItem.target = self
        captureItem.isEnabled = !isCapturing
        statusMenu.addItem(captureItem)

        statusMenu.addItem(.separator())

        let lineBreakItem = NSMenuItem(
            title: "Capture & Keep Line Breaks",
            action: #selector(handleToggleLineBreaks),
            keyEquivalent: ""
        )
        lineBreakItem.target = self
        lineBreakItem.state = settings.keepLineBreaks ? .on : .off
        statusMenu.addItem(lineBreakItem)

        let scanBarcodesItem = NSMenuItem(
            title: "Scan QR Codes & Barcodes",
            action: #selector(handleToggleScanBarcodes),
            keyEquivalent: ""
        )
        scanBarcodesItem.target = self
        scanBarcodesItem.state = settings.scanBarcodes ? .on : .off
        statusMenu.addItem(scanBarcodesItem)

        let autoOpenQRItem = NSMenuItem(
            title: "Auto-Open QR Links in Browser",
            action: #selector(handleToggleAutoOpenQRLinks),
            keyEquivalent: ""
        )
        autoOpenQRItem.target = self
        autoOpenQRItem.state = settings.autoOpenQRLinks ? .on : .off
        autoOpenQRItem.isEnabled = settings.scanBarcodes
        statusMenu.addItem(autoOpenQRItem)

        let recentMenuItem = NSMenuItem(title: "Recent Captures", action: nil, keyEquivalent: "")
        let recentSubmenu = NSMenu(title: "Recent Captures")
        let recentItems = historyStore.menuBarItems

        if recentItems.isEmpty {
            let emptyItem = NSMenuItem(title: "No Recent Captures", action: nil, keyEquivalent: "")
            emptyItem.isEnabled = false
            recentSubmenu.addItem(emptyItem)
        } else {
            for entry in recentItems {
                let title = CaptureHistoryStore.menuPreview(for: entry.text)
                let entryItem = NSMenuItem(
                    title: title,
                    action: #selector(handleSelectRecentCapture(_:)),
                    keyEquivalent: ""
                )
                entryItem.target = self
                entryItem.representedObject = entry.text
                recentSubmenu.addItem(entryItem)
            }

            recentSubmenu.addItem(.separator())
            let clearItem = NSMenuItem(
                title: "Clear Recent Captures",
                action: #selector(handleClearHistory),
                keyEquivalent: ""
            )
            clearItem.target = self
            recentSubmenu.addItem(clearItem)
        }

        recentMenuItem.submenu = recentSubmenu
        statusMenu.addItem(recentMenuItem)

        statusMenu.addItem(.separator())

        let dockItem = NSMenuItem(
            title: "Show in Dock",
            action: #selector(handleToggleShowInDock),
            keyEquivalent: ""
        )
        dockItem.target = self
        dockItem.state = settings.showInDock ? .on : .off
        statusMenu.addItem(dockItem)

        let loginItem = NSMenuItem(
            title: "Launch at Login",
            action: #selector(handleToggleLaunchAtLogin),
            keyEquivalent: ""
        )
        loginItem.target = self
        loginItem.state = settings.launchAtLogin ? .on : .off
        statusMenu.addItem(loginItem)

        let settingsItem = NSMenuItem(
            title: "Settings…",
            action: #selector(handleOpenSettings),
            keyEquivalent: ","
        )
        settingsItem.target = self
        statusMenu.addItem(settingsItem)

        statusMenu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: "Quit",
            action: #selector(handleQuit),
            keyEquivalent: "q"
        )
        quitItem.target = self
        statusMenu.addItem(quitItem)
    }

    // MARK: - Actions

    @objc private func handleCaptureAction() {
        startCaptureFlow()
    }

    @objc private func handleToggleLineBreaks() {
        settings.keepLineBreaks.toggle()
    }

    @objc private func handleToggleScanBarcodes() {
        settings.scanBarcodes.toggle()
    }

    @objc private func handleToggleAutoOpenQRLinks() {
        settings.autoOpenQRLinks.toggle()
    }

    @objc private func handleSelectRecentCapture(_ sender: NSMenuItem) {
        guard let text = sender.representedObject as? String else { return }
        copyTextToClipboardAndNotify(text, recordInHistory: false)
    }

    @objc private func handleClearHistory() {
        historyStore.clear()
    }

    @objc private func handleToggleShowInDock() {
        settings.showInDock.toggle()
    }

    @objc private func handleToggleLaunchAtLogin() {
        settings.setLaunchAtLogin(!settings.launchAtLogin)
    }

    @objc private func handleOpenSettings() {
        settingsWindowController.show()
    }

    @objc private func handleQuit() {
        NSApp.terminate(nil)
    }

    // MARK: - Capture Pipeline

    private func startCaptureFlow() {
        guard !isCapturing else { return }

        isCapturing = true
        overlayController.beginSelection { [weak self] result in
            guard let self else { return }
            switch result {
            case .cancelled:
                self.isCapturing = false
            case .captured(let globalRect, let preferredScreen):
                let keepLineBreaks = self.settings.keepLineBreaks
                let scanBarcodes = self.settings.scanBarcodes
                let autoOpenQRLinks = self.settings.autoOpenQRLinks
                Task { @MainActor in
                    await self.processCapturedRegion(
                        globalRect: globalRect,
                        preferredScreen: preferredScreen,
                        keepLineBreaks: keepLineBreaks,
                        scanBarcodes: scanBarcodes,
                        autoOpenQRLinks: autoOpenQRLinks
                    )
                }
            }
        }
    }

    private func processCapturedRegion(
        globalRect: CGRect,
        preferredScreen: NSScreen?,
        keepLineBreaks: Bool,
        scanBarcodes: Bool,
        autoOpenQRLinks: Bool
    ) async {
        defer { isCapturing = false }

        // Allow WindowServer one frame cycle to finish removing the dim overlay.
        try? await Task.sleep(for: .milliseconds(60))

        do {
            let image = try await ScreenCaptureService.capture(
                globalAppKitRect: globalRect,
                screens: NSScreen.screens
            )
            let recognition = try await TextRecognitionService.recognize(
                in: image,
                keepLineBreaks: keepLineBreaks,
                scanBarcodes: scanBarcodes
            )

            if recognition.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                hudController.show(status: .empty, on: preferredScreen)
            } else {
                var actionURL = recognition.detectedURL
                if recognition.isFromBarcode && autoOpenQRLinks, let url = recognition.detectedURL {
                    NSWorkspace.shared.open(url)
                    actionURL = nil
                }

                copyTextToClipboardAndNotify(
                    recognition.text,
                    recordInHistory: true,
                    screen: preferredScreen,
                    actionURL: actionURL,
                    isBarcode: recognition.isFromBarcode
                )
            }
        } catch ScreenCaptureError.permissionDenied {
            _ = ScreenCaptureService.requestScreenRecordingPermission()
            permissionPromptController.show(
                onTryCaptureNow: { [weak self] in
                    self?.startCaptureFlow()
                },
                onRelaunch: {
                    ScreenCaptureService.relaunchApp()
                }
            )
        } catch {
            hudController.show(
                status: .error(message: error.localizedDescription),
                on: preferredScreen
            )
        }
    }

    private func copyTextToClipboardAndNotify(
        _ text: String,
        recordInHistory: Bool,
        screen: NSScreen? = nil,
        actionURL: URL? = nil,
        isBarcode: Bool = false
    ) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)

        if recordInHistory {
            historyStore.add(text)
        }

        if settings.playSoundOnCopy, let sound = NSSound(named: NSSound.Name("Pop")) {
            sound.volume = 0.55
            sound.play()
        }

        let resolvedURL = actionURL ?? (isBarcode ? nil : BarcodePayloadHelper.extractFirstHTTPURL(from: text))
        hudController.show(
            status: .copied(preview: text, actionURL: resolvedURL, isBarcode: isBarcode),
            on: screen
        )
    }
}
