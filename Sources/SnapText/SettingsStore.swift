import AppKit
import Combine
import Foundation
import ServiceManagement
import SnapTextCore

@MainActor
final class SettingsStore: ObservableObject {
    private enum Keys {
        static let keepLineBreaks = "SnapText.keepLineBreaks"
        static let scanBarcodes = "SnapText.scanBarcodes"
        static let autoOpenQRLinks = "SnapText.autoOpenQRLinks"
        static let playSoundOnCopy = "SnapText.playSoundOnCopy"
        static let showInDock = "SnapText.showInDock"
        static let shortcut = "SnapText.shortcut"
    }

    @Published var keepLineBreaks: Bool {
        didSet {
            userDefaults.set(keepLineBreaks, forKey: Keys.keepLineBreaks)
        }
    }

    @Published var scanBarcodes: Bool {
        didSet {
            userDefaults.set(scanBarcodes, forKey: Keys.scanBarcodes)
        }
    }

    @Published var autoOpenQRLinks: Bool {
        didSet {
            userDefaults.set(autoOpenQRLinks, forKey: Keys.autoOpenQRLinks)
        }
    }

    @Published var playSoundOnCopy: Bool {
        didSet {
            userDefaults.set(playSoundOnCopy, forKey: Keys.playSoundOnCopy)
        }
    }

    @Published var showInDock: Bool {
        didSet {
            userDefaults.set(showInDock, forKey: Keys.showInDock)
            applyDockVisibility()
        }
    }

    @Published var shortcut: HotKeyShortcut {
        didSet {
            saveShortcut(shortcut)
        }
    }

    @Published private(set) var launchAtLogin: Bool = false
    @Published var launchAtLoginError: String?

    private let userDefaults: UserDefaults

    init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults

        if userDefaults.object(forKey: Keys.keepLineBreaks) != nil {
            self.keepLineBreaks = userDefaults.bool(forKey: Keys.keepLineBreaks)
        } else {
            self.keepLineBreaks = true
        }

        if userDefaults.object(forKey: Keys.scanBarcodes) != nil {
            self.scanBarcodes = userDefaults.bool(forKey: Keys.scanBarcodes)
        } else {
            self.scanBarcodes = true
        }

        if userDefaults.object(forKey: Keys.autoOpenQRLinks) != nil {
            self.autoOpenQRLinks = userDefaults.bool(forKey: Keys.autoOpenQRLinks)
        } else {
            self.autoOpenQRLinks = false
        }

        if userDefaults.object(forKey: Keys.playSoundOnCopy) != nil {
            self.playSoundOnCopy = userDefaults.bool(forKey: Keys.playSoundOnCopy)
        } else {
            self.playSoundOnCopy = true
        }

        if userDefaults.object(forKey: Keys.showInDock) != nil {
            self.showInDock = userDefaults.bool(forKey: Keys.showInDock)
        } else {
            self.showInDock = false
        }

        if let data = userDefaults.data(forKey: Keys.shortcut),
           let decoded = try? JSONDecoder().decode(HotKeyShortcut.self, from: data),
           decoded.isValid {
            self.shortcut = decoded
        } else {
            self.shortcut = .defaultShortcut
        }

        refreshLaunchAtLoginStatus()
    }

    func applyDockVisibility() {
        guard let app = NSApp else { return }
        let policy: NSApplication.ActivationPolicy = showInDock ? .regular : .accessory
        if app.activationPolicy() != policy {
            app.setActivationPolicy(policy)
            if showInDock {
                app.activate(ignoringOtherApps: true)
            }
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        launchAtLoginError = nil
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            launchAtLoginError = error.localizedDescription
        }
        refreshLaunchAtLoginStatus()
    }

    func refreshLaunchAtLoginStatus() {
        let status = SMAppService.mainApp.status
        launchAtLogin = (status == .enabled)
    }

    private func saveShortcut(_ shortcut: HotKeyShortcut) {
        guard let data = try? JSONEncoder().encode(shortcut) else { return }
        userDefaults.set(data, forKey: Keys.shortcut)
    }
}
