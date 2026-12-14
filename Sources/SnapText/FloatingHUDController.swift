import AppKit
import SwiftUI

enum HUDStatus {
    case copied(preview: String, actionURL: URL? = nil, isBarcode: Bool = false)
    case empty
    case error(message: String)
}

@MainActor
final class FloatingHUDController {
    private var panel: HUDPanel?
    private var hideWorkItem: DispatchWorkItem?
    private var displayGeneration = 0
    private var isHovering = false
    private var activeActionURL: URL?

    func show(status: HUDStatus, on screen: NSScreen? = nil) {
        hideWorkItem?.cancel()
        hideWorkItem = nil
        displayGeneration &+= 1
        isHovering = false

        let targetScreen = screen ?? NSScreen.main ?? NSScreen.screens.first
        guard let targetScreen else { return }

        let actionURL: URL?
        if case .copied(_, let url, _) = status {
            actionURL = url
        } else {
            actionURL = nil
        }
        activeActionURL = actionURL

        let hostingView = FirstMouseHostingView(
            rootView: HUDContentView(
                status: status,
                onOpenURL: { [weak self] url in
                    self?.handleOpenURL(url)
                },
                onHoverChanged: { [weak self] hovering in
                    self?.handleHoverChanged(hovering)
                }
            )
        )
        let fittingSize = hostingView.fittingSize
        let panelSize = CGSize(
            width: max(220, fittingSize.width),
            height: max(60, fittingSize.height)
        )

        let visibleFrame = targetScreen.visibleFrame
        let origin = CGPoint(
            x: visibleFrame.midX - panelSize.width / 2,
            y: visibleFrame.maxY - panelSize.height - 14
        )
        let frame = CGRect(origin: origin, size: panelSize)

        let activePanel = ensurePanel(frame: frame)
        activePanel.ignoresMouseEvents = (actionURL == nil)
        activePanel.contentView = hostingView
        activePanel.setFrame(frame, display: true)
        activePanel.alphaValue = 0
        activePanel.orderFrontRegardless()

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15
            activePanel.animator().alphaValue = 1
        }

        let displayDuration: TimeInterval = actionURL != nil ? 3.5 : 1.5
        scheduleHide(after: displayDuration)
    }

    private func scheduleHide(after duration: TimeInterval) {
        hideWorkItem?.cancel()
        let generation = displayGeneration
        let workItem = DispatchWorkItem { [weak self] in
            guard let self, self.displayGeneration == generation, !self.isHovering else { return }
            self.fadeOutAndHide(expectedGeneration: generation)
        }
        hideWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: workItem)
    }

    private func handleHoverChanged(_ hovering: Bool) {
        guard activeActionURL != nil else { return }
        isHovering = hovering
        if hovering {
            hideWorkItem?.cancel()
            hideWorkItem = nil
            panel?.animator().alphaValue = 1
        } else {
            scheduleHide(after: 1.5)
        }
    }

    private func handleOpenURL(_ url: URL) {
        NSWorkspace.shared.open(url)
        dismissImmediately()
    }

    private func dismissImmediately() {
        hideWorkItem?.cancel()
        hideWorkItem = nil
        displayGeneration &+= 1
        isHovering = false
        activeActionURL = nil
        panel?.alphaValue = 0
        panel?.orderOut(nil)
    }

    private func fadeOutAndHide(expectedGeneration: Int) {
        guard let activePanel = panel, displayGeneration == expectedGeneration else { return }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.25
            activePanel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.displayGeneration == expectedGeneration else { return }
                if activePanel.alphaValue == 0 {
                    activePanel.orderOut(nil)
                    self.activeActionURL = nil
                }
            }
        })
    }

    private func ensurePanel(frame: CGRect) -> HUDPanel {
        if let panel {
            return panel
        }
        let newPanel = HUDPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        newPanel.level = .statusBar
        newPanel.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle]
        newPanel.ignoresMouseEvents = true
        newPanel.isOpaque = false
        newPanel.backgroundColor = .clear
        newPanel.hasShadow = false
        newPanel.hidesOnDeactivate = false
        newPanel.isReleasedWhenClosed = false
        self.panel = newPanel
        return newPanel
    }

    private final class HUDPanel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }

    private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
            true
        }
    }
}

private struct HUDContentView: View {
    let status: HUDStatus
    let onOpenURL: (URL) -> Void
    let onHoverChanged: (Bool) -> Void

    var body: some View {
        HStack(spacing: 12) {
            iconView
                .font(.system(size: 20, weight: .semibold))

            VStack(alignment: .leading, spacing: 2) {
                Text(titleText)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)

                if let subtitle = subtitleText, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .truncationMode(.tail)
                }
            }

            if let url = actionURL {
                Spacer(minLength: 6)
                Button {
                    onOpenURL(url)
                } label: {
                    Label("Open Link", systemImage: "arrow.up.right.square")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .fixedSize()
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .frame(minWidth: 220, maxWidth: actionURL != nil ? 480 : 380, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.75)
                }
        }
        .shadow(color: .black.opacity(0.2), radius: 12, x: 0, y: 6)
        .onHover { hovering in
            if actionURL != nil {
                onHoverChanged(hovering)
            }
        }
        .padding(14)
    }

    private var actionURL: URL? {
        if case .copied(_, let url, _) = status {
            return url
        }
        return nil
    }

    @ViewBuilder
    private var iconView: some View {
        switch status {
        case .copied(_, _, let isBarcode):
            if isBarcode {
                Image(systemName: "qrcode.viewfinder")
                    .foregroundStyle(.blue)
            } else {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            }
        case .empty:
            Image(systemName: "text.magnifyingglass")
                .foregroundStyle(.orange)
        case .error:
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
        }
    }

    private var titleText: String {
        switch status {
        case .copied:
            return "Copied to Clipboard"
        case .empty:
            return "No Text Detected"
        case .error:
            return "Capture Failed"
        }
    }

    private var subtitleText: String? {
        switch status {
        case .copied(let preview, _, _):
            return preview.replacingOccurrences(of: "\n", with: " ")
        case .empty:
            return "Select a clearer or larger region containing text."
        case .error(let message):
            return message
        }
    }
}
