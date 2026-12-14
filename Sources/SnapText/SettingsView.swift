import AppKit
import SnapTextCore
import SwiftUI

struct SettingsView: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var hotKeyManager: HotKeyManager
    @ObservedObject var historyStore: CaptureHistoryStore
    let onCopyHistoryItem: (String) -> Void

    var body: some View {
        TabView {
            GeneralSettingsTab(
                settings: settings,
                hotKeyManager: hotKeyManager
            )
            .tabItem {
                Label("General", systemImage: "gearshape")
            }

            HistorySettingsTab(
                historyStore: historyStore,
                onCopyItem: onCopyHistoryItem
            )
            .tabItem {
                Label("History", systemImage: "clock.arrow.circlepath")
            }
        }
        .frame(minWidth: 520, minHeight: 400)
    }
}

private struct GeneralSettingsTab: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var hotKeyManager: HotKeyManager

    @State private var hasScreenPermission = ScreenCaptureService.hasScreenRecordingPermission()
    @State private var validationMessage: String?

    var body: some View {
        Form {
            Section("Global Shortcut") {
                HStack {
                    Text("Capture Screen Text")
                    Spacer()
                    HotKeyRecorderControl(
                        shortcut: settings.shortcut,
                        hotKeyManager: hotKeyManager,
                        onShortcutCaptured: { newShortcut in
                            validationMessage = nil
                            settings.shortcut = newShortcut
                            _ = hotKeyManager.register(newShortcut)
                        },
                        onValidationError: { message in
                            validationMessage = message
                        }
                    )

                    if settings.shortcut != .defaultShortcut {
                        Button("Reset") {
                            validationMessage = nil
                            settings.shortcut = .defaultShortcut
                            _ = hotKeyManager.register(.defaultShortcut)
                        }
                        .buttonStyle(.bordered)
                    }
                }

                if let error = validationMessage ?? hotKeyManager.registrationError {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                } else {
                    Text("Press this shortcut from Chrome or any app to start region OCR capture.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Text & Feedback") {
                Toggle("Capture & Keep Line Breaks", isOn: $settings.keepLineBreaks)
                Text("When disabled, multi-line text is joined into a single clean paragraph.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Toggle("Play Sound on Copy", isOn: $settings.playSoundOnCopy)
            }

            Section("QR & Barcodes") {
                Toggle("Scan QR Codes & Barcodes", isOn: $settings.scanBarcodes)
                Toggle("Auto-Open QR Links in Browser", isOn: $settings.autoOpenQRLinks)
                    .disabled(!settings.scanBarcodes)
                Text("Automatically opens scanned http/https QR links in your default browser instead of showing an Open Link button.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Application") {
                Toggle("Show in Dock", isOn: $settings.showInDock)

                Toggle(
                    "Launch at Login",
                    isOn: Binding(
                        get: { settings.launchAtLogin },
                        set: { settings.setLaunchAtLogin($0) }
                    )
                )

                if let loginError = settings.launchAtLoginError {
                    Text(loginError)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }

            Section("Permissions") {
                HStack {
                    Label(
                        hasScreenPermission ? "Screen Recording Granted" : "Screen Recording Required",
                        systemImage: hasScreenPermission ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
                    )
                    .foregroundStyle(hasScreenPermission ? .green : .orange)

                    Spacer()

                    if !hasScreenPermission {
                        Button("Quit & Relaunch") {
                            ScreenCaptureService.relaunchApp()
                        }
                    }

                    Button("Open System Settings") {
                        ScreenCaptureService.openScreenRecordingSettings()
                    }
                }
            }
        }
        .formStyle(.grouped)
        .task {
            await refreshStatus()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { @MainActor in
                await refreshStatus()
            }
        }
    }

    @MainActor
    private func refreshStatus() async {
        settings.refreshLaunchAtLoginStatus()
        let preflight = ScreenCaptureService.hasScreenRecordingPermission()
        let live = await ScreenCaptureService.canCaptureLive()
        hasScreenPermission = preflight || live
    }
}

private struct HistorySettingsTab: View {
    @ObservedObject var historyStore: CaptureHistoryStore
    let onCopyItem: (String) -> Void

    @State private var searchQuery = ""

    private var filteredItems: [CaptureHistoryItem] {
        historyStore.filtered(by: searchQuery)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("Search recent captures…", text: $searchQuery)
                        .textFieldStyle(.plain)
                    if !searchQuery.isEmpty {
                        Button {
                            searchQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                Text("\(filteredItems.count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)

                Button("Clear All") {
                    historyStore.clear()
                }
                .disabled(historyStore.items.isEmpty)
            }
            .padding(14)

            Divider()

            if filteredItems.isEmpty {
                VStack(spacing: 10) {
                    Spacer()
                    Image(systemName: historyStore.items.isEmpty ? "text.viewfinder" : "magnifyingglass")
                        .font(.system(size: 30))
                        .foregroundStyle(.tertiary)
                    Text(historyStore.items.isEmpty ? "No Captures Yet" : "No Matching Captures")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                    Text(historyStore.items.isEmpty
                         ? "Captured text from your screen will appear here for quick re-copying."
                         : "Try a different search term.")
                        .font(.subheadline)
                        .foregroundStyle(.tertiary)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(filteredItems) { item in
                        HStack(alignment: .top, spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.text)
                                    .font(.system(size: 12.5))
                                    .lineLimit(3)
                                    .textSelection(.enabled)

                                HStack(spacing: 8) {
                                    Text(item.capturedAt, style: .relative)
                                    Text("•")
                                    Text("\(item.characterCount) chars")
                                    if item.lineCount > 1 {
                                        Text("•")
                                        Text("\(item.lineCount) lines")
                                    }
                                }
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            }

                            Spacer(minLength: 8)

                            HStack(spacing: 6) {
                                Button("Copy") {
                                    onCopyItem(item.text)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)

                                Button {
                                    historyStore.delete(id: item.id)
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.borderless)
                                .foregroundStyle(.secondary)
                                .help("Delete capture")
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
                .listStyle(.inset)
            }
        }
    }
}

private struct HotKeyRecorderControl: View {
    let shortcut: HotKeyShortcut
    let hotKeyManager: HotKeyManager
    let onShortcutCaptured: (HotKeyShortcut) -> Void
    let onValidationError: (String) -> Void

    @State private var isRecording = false
    @State private var monitor: Any?

    var body: some View {
        Button {
            if isRecording {
                stopRecording()
            } else {
                startRecording()
            }
        } label: {
            Text(isRecording ? "Type Shortcut…" : shortcut.displayString)
                .font(.system(size: 12.5, weight: .medium, design: .rounded))
                .frame(minWidth: 112)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
        }
        .buttonStyle(.bordered)
        .tint(isRecording ? .accentColor : .secondary)
        .onDisappear {
            stopRecording()
        }
    }

    private func startRecording() {
        guard !isRecording else { return }
        isRecording = true
        hotKeyManager.suspend()

        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 && event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty {
                stopRecording()
                return nil
            }

            let modifiers = HotKeyShortcut.carbonModifiers(from: event.modifierFlags)
            let candidate = HotKeyShortcut(keyCode: UInt32(event.keyCode), carbonModifiers: modifiers)

            if candidate.isValid {
                stopRecording()
                onShortcutCaptured(candidate)
            } else {
                onValidationError("Include Command (⌘), Option (⌥), or Control (⌃) with a key.")
            }
            return nil
        }
    }

    private func stopRecording() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        if isRecording {
            isRecording = false
            hotKeyManager.resume()
        }
    }
}
