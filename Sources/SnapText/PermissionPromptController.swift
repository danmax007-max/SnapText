import AppKit
import SwiftUI

@MainActor
final class PermissionPromptController: NSObject, NSWindowDelegate {
    private var window: NSWindow?

    func show(
        onTryCaptureNow: (() -> Void)? = nil,
        onRelaunch: (() -> Void)? = nil
    ) {
        let contentView = PermissionPromptView(
            onOpenSettings: {
                ScreenCaptureService.openScreenRecordingSettings()
            },
            onRequestSystemPrompt: {
                ScreenCaptureService.requestScreenRecordingPermission()
            },
            onTryCaptureNow: { [weak self] in
                self?.window?.close()
                onTryCaptureNow?()
            },
            onRelaunch: {
                if let onRelaunch {
                    onRelaunch()
                } else {
                    ScreenCaptureService.relaunchApp()
                }
            },
            onClose: { [weak self] in
                self?.window?.close()
            }
        )

        let hosting = NSHostingController(rootView: contentView)

        if let window {
            window.contentViewController = hosting
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            return
        }

        let newWindow = NSWindow(contentViewController: hosting)
        newWindow.title = "Screen Recording Permission"
        newWindow.styleMask = [.titled, .closable]
        newWindow.setContentSize(NSSize(width: 530, height: 300))
        newWindow.center()
        newWindow.isReleasedWhenClosed = false
        newWindow.delegate = self

        self.window = newWindow
        NSApp.activate(ignoringOtherApps: true)
        newWindow.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
    }
}

private struct PermissionPromptView: View {
    let onOpenSettings: () -> Void
    let onRequestSystemPrompt: () -> Void
    let onTryCaptureNow: () -> Void
    let onRelaunch: () -> Void
    let onClose: () -> Void

    @State private var hasPermission = ScreenCaptureService.hasScreenRecordingPermission()

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "text.viewfinder")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(.blue)
                    .frame(width: 44, height: 44)
                    .background(Color.blue.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                VStack(alignment: .leading, spacing: 4) {
                    Text("Screen Recording Access Needed")
                        .font(.headline)
                    Text("SnapText captures only the region you select and runs Apple Vision OCR locally on your Mac.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            HStack(alignment: .top, spacing: 8) {
                Image(systemName: hasPermission ? "checkmark.shield.fill" : "exclamationmark.shield.fill")
                    .foregroundStyle(hasPermission ? .green : .orange)
                    .padding(.top, 2)
                Text(hasPermission
                     ? "Screen Recording appears active! Click Try Capture Now or close this window."
                     : "Enable SnapText in System Settings → Privacy & Security → Screen Recording. If you already toggled it ON, click Quit & Relaunch SnapText so macOS applies the permission, or click Try Capture Now.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            Spacer()

            HStack(spacing: 8) {
                Button("Try Capture Now") {
                    onTryCaptureNow()
                }
                .buttonStyle(.bordered)

                Button("Quit & Relaunch SnapText") {
                    onRelaunch()
                }
                .buttonStyle(.bordered)

                Spacer()

                Button("Close") {
                    onClose()
                }
                .keyboardShortcut(.cancelAction)

                Button("Open Screen Recording Settings") {
                    onRequestSystemPrompt()
                    onOpenSettings()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .task {
            await refreshLivePermission()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { @MainActor in
                await refreshLivePermission()
            }
        }
    }

    @MainActor
    private func refreshLivePermission() async {
        let preflight = ScreenCaptureService.hasScreenRecordingPermission()
        let live = await ScreenCaptureService.canCaptureLive()
        hasPermission = preflight || live
    }
}
