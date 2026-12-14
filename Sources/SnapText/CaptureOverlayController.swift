import AppKit
import Foundation
import SnapTextCore

enum CaptureSelectionResult {
    case captured(globalRect: CGRect, preferredScreen: NSScreen?)
    case cancelled
}

@MainActor
final class CaptureOverlayController {
    private final class DragState {
        var isDragging = false
        var startGlobalPoint: CGPoint = .zero
        var currentGlobalPoint: CGPoint = .zero

        var globalSelectionRect: CGRect {
            guard isDragging else { return .zero }
            return ScreenGeometry.normalizedRect(from: startGlobalPoint, to: currentGlobalPoint)
        }
    }

    private var windows: [CaptureOverlayWindow] = []
    private var localKeyMonitor: Any?
    private var globalKeyMonitor: Any?
    private var completion: ((CaptureSelectionResult) -> Void)?
    private var dragState = DragState()
    private var isActive = false
    private var didPushCursor = false

    func beginSelection(completion: @escaping (CaptureSelectionResult) -> Void) {
        guard !isActive else { return }

        let screens = NSScreen.screens
        guard !screens.isEmpty else {
            completion(.cancelled)
            return
        }

        self.isActive = true
        self.completion = completion
        self.dragState = DragState()

        let primaryHintScreen = screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? screens.first

        var createdWindows: [CaptureOverlayWindow] = []
        for screen in screens {
            let window = CaptureOverlayWindow(
                screen: screen,
                dragState: dragState,
                showInitialHint: screen == primaryHintScreen,
                onMouseDown: { [weak self] globalPoint in
                    self?.handleMouseDown(at: globalPoint)
                },
                onMouseDragged: { [weak self] globalPoint in
                    self?.handleMouseDragged(to: globalPoint)
                },
                onMouseUp: { [weak self] globalPoint in
                    self?.handleMouseUp(at: globalPoint)
                },
                onCancel: { [weak self] in
                    self?.cancel()
                }
            )
            createdWindows.append(window)
        }

        self.windows = createdWindows
        installEscapeMonitors()

        NSCursor.crosshair.push()
        didPushCursor = true

        for window in createdWindows {
            window.orderFrontRegardless()
            window.invalidateCursorRects(for: window.overlayView)
        }

        if let hoveredWindow = createdWindows.first(where: { $0.screenRef?.frame.contains(NSEvent.mouseLocation) == true }) ?? createdWindows.first {
            hoveredWindow.makeKeyAndOrderFront(nil)
            hoveredWindow.makeFirstResponder(hoveredWindow.overlayView)
        }
        NSCursor.crosshair.set()
    }

    func cancel() {
        guard isActive else { return }
        let callback = completion
        tearDownSession()
        callback?(.cancelled)
    }

    private func handleMouseDown(at globalPoint: CGPoint) {
        guard isActive else { return }
        dragState.isDragging = true
        dragState.startGlobalPoint = globalPoint
        dragState.currentGlobalPoint = globalPoint
        redrawAllOverlays()
    }

    private func handleMouseDragged(to globalPoint: CGPoint) {
        guard isActive, dragState.isDragging else { return }
        dragState.currentGlobalPoint = globalPoint
        redrawAllOverlays()
    }

    private func handleMouseUp(at globalPoint: CGPoint) {
        guard isActive else { return }

        let wasDragging = dragState.isDragging
        dragState.currentGlobalPoint = globalPoint
        let finalRect = wasDragging
            ? ScreenGeometry.normalizedRect(from: dragState.startGlobalPoint, to: globalPoint)
            : .zero

        let preferredScreen = NSScreen.screens.first { screen in
            let overlap = screen.frame.intersection(finalRect)
            return !overlap.isNull && overlap.width > 0 && overlap.height > 0
        } ?? NSScreen.screens.first { $0.frame.contains(globalPoint) }

        let callback = completion
        tearDownSession()

        if finalRect.width >= ScreenGeometry.minimumSelectionSize,
           finalRect.height >= ScreenGeometry.minimumSelectionSize {
            callback?(.captured(globalRect: finalRect, preferredScreen: preferredScreen))
        } else {
            callback?(.cancelled)
        }
    }

    private func redrawAllOverlays() {
        for window in windows {
            window.overlayView.needsDisplay = true
        }
    }

    private func installEscapeMonitors() {
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 {
                Task { @MainActor in
                    self?.cancel()
                }
                return nil
            }
            return event
        }

        globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 {
                Task { @MainActor in
                    self?.cancel()
                }
            }
        }
    }

    private func tearDownSession() {
        isActive = false
        completion = nil

        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
            self.localKeyMonitor = nil
        }

        if let globalKeyMonitor {
            NSEvent.removeMonitor(globalKeyMonitor)
            self.globalKeyMonitor = nil
        }

        if didPushCursor {
            NSCursor.pop()
            didPushCursor = false
        }

        for window in windows {
            window.alphaValue = 0
            window.orderOut(nil)
            window.close()
        }
        windows.removeAll()
    }

    // MARK: - Overlay Panel & View

    private final class CaptureOverlayWindow: NSPanel {
        weak var screenRef: NSScreen?
        let overlayView: CaptureOverlayView

        init(
            screen: NSScreen,
            dragState: DragState,
            showInitialHint: Bool,
            onMouseDown: @escaping (CGPoint) -> Void,
            onMouseDragged: @escaping (CGPoint) -> Void,
            onMouseUp: @escaping (CGPoint) -> Void,
            onCancel: @escaping () -> Void
        ) {
            self.screenRef = screen
            self.overlayView = CaptureOverlayView(
                frame: NSRect(origin: .zero, size: screen.frame.size),
                screen: screen,
                dragState: dragState,
                showInitialHint: showInitialHint,
                onMouseDown: onMouseDown,
                onMouseDragged: onMouseDragged,
                onMouseUp: onMouseUp,
                onCancel: onCancel
            )

            super.init(
                contentRect: screen.frame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )

            self.level = .screenSaver
            self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            self.isOpaque = false
            self.backgroundColor = .clear
            self.hasShadow = false
            self.acceptsMouseMovedEvents = true
            self.ignoresMouseEvents = false
            self.isReleasedWhenClosed = false
            self.hidesOnDeactivate = false
            self.contentView = overlayView
        }

        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { true }

        override func keyDown(with event: NSEvent) {
            if event.keyCode == 53 {
                overlayView.triggerCancel()
                return
            }
            super.keyDown(with: event)
        }

        override func cancelOperation(_ sender: Any?) {
            overlayView.triggerCancel()
        }
    }

    private final class CaptureOverlayView: NSView {
        private weak var screenRef: NSScreen?
        private let dragState: DragState
        private let showInitialHint: Bool
        private let onMouseDownCallback: (CGPoint) -> Void
        private let onMouseDraggedCallback: (CGPoint) -> Void
        private let onMouseUpCallback: (CGPoint) -> Void
        private let onCancelCallback: () -> Void
        private var trackingAreaRef: NSTrackingArea?

        init(
            frame: NSRect,
            screen: NSScreen,
            dragState: DragState,
            showInitialHint: Bool,
            onMouseDown: @escaping (CGPoint) -> Void,
            onMouseDragged: @escaping (CGPoint) -> Void,
            onMouseUp: @escaping (CGPoint) -> Void,
            onCancel: @escaping () -> Void
        ) {
            self.screenRef = screen
            self.dragState = dragState
            self.showInitialHint = showInitialHint
            self.onMouseDownCallback = onMouseDown
            self.onMouseDraggedCallback = onMouseDragged
            self.onMouseUpCallback = onMouseUp
            self.onCancelCallback = onCancel
            super.init(frame: frame)
            self.wantsLayer = true
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override var acceptsFirstResponder: Bool { true }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
            true
        }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .crosshair)
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let trackingAreaRef {
                removeTrackingArea(trackingAreaRef)
            }
            let area = NSTrackingArea(
                rect: bounds,
                options: [.mouseEnteredAndExited, .mouseMoved, .cursorUpdate, .activeAlways, .inVisibleRect],
                owner: self,
                userInfo: nil
            )
            addTrackingArea(area)
            trackingAreaRef = area
        }

        override func cursorUpdate(with event: NSEvent) {
            NSCursor.crosshair.set()
        }

        override func mouseEntered(with event: NSEvent) {
            NSCursor.crosshair.set()
        }

        override func mouseDown(with event: NSEvent) {
            NSCursor.crosshair.set()
            onMouseDownCallback(NSEvent.mouseLocation)
        }

        override func mouseDragged(with event: NSEvent) {
            NSCursor.crosshair.set()
            onMouseDraggedCallback(NSEvent.mouseLocation)
        }

        override func mouseUp(with event: NSEvent) {
            onMouseUpCallback(NSEvent.mouseLocation)
        }

        override func rightMouseDown(with event: NSEvent) {
            onCancelCallback()
        }

        override func keyDown(with event: NSEvent) {
            if event.keyCode == 53 {
                onCancelCallback()
                return
            }
            super.keyDown(with: event)
        }

        override func cancelOperation(_ sender: Any?) {
            onCancelCallback()
        }

        func triggerCancel() {
            onCancelCallback()
        }

        override func draw(_ dirtyRect: NSRect) {
            super.draw(dirtyRect)
            guard let screen = screenRef else { return }

            let dimColor = NSColor.black.withAlphaComponent(0.35)
            let globalSelection = dragState.globalSelectionRect

            let localSelection = CGRect(
                x: globalSelection.minX - screen.frame.minX,
                y: globalSelection.minY - screen.frame.minY,
                width: globalSelection.width,
                height: globalSelection.height
            )
            let visibleSelection = localSelection.intersection(bounds)

            let dimPath = NSBezierPath(rect: bounds)
            if dragState.isDragging,
               !visibleSelection.isNull,
               visibleSelection.width > 0,
               visibleSelection.height > 0 {
                dimPath.appendRect(visibleSelection)
                dimPath.windingRule = .evenOdd
            }
            dimColor.setFill()
            dimPath.fill()

            if !dragState.isDragging && showInitialHint {
                drawHintPill(in: bounds)
            }

            guard dragState.isDragging,
                  !visibleSelection.isNull,
                  visibleSelection.width > 0,
                  visibleSelection.height > 0 else {
                return
            }

            // Outer dark halo for contrast on bright backgrounds.
            let outerStrokeRect = visibleSelection.insetBy(dx: -0.75, dy: -0.75)
            let outerPath = NSBezierPath(rect: outerStrokeRect)
            outerPath.lineWidth = 1.0
            NSColor.black.withAlphaComponent(0.45).setStroke()
            outerPath.stroke()

            // Crisp white selection frame.
            let borderPath = NSBezierPath(rect: visibleSelection)
            borderPath.lineWidth = 1.5
            NSColor.white.withAlphaComponent(0.95).setStroke()
            borderPath.stroke()

            let cursorInsideThisScreen = screen.frame.contains(dragState.currentGlobalPoint)
            let showBadgeOnFallback = !NSScreen.screens.contains { $0.frame.contains(dragState.currentGlobalPoint) }
                && (screen == NSScreen.screens.first)

            if cursorInsideThisScreen || showBadgeOnFallback {
                let dims = ScreenGeometry.pixelDimensions(
                    for: globalSelection,
                    scaleFactor: screen.backingScaleFactor
                )
                drawDimensionBadge(
                    text: "\(dims.width) × \(dims.height)",
                    near: visibleSelection,
                    bounds: bounds
                )
            }
        }

        private func drawHintPill(in bounds: CGRect) {
            let hint = "Drag to capture text  •  Esc to cancel"
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 13, weight: .medium),
                .foregroundColor: NSColor.white
            ]
            let textSize = (hint as NSString).size(withAttributes: attributes)
            let pillSize = CGSize(width: textSize.width + 28, height: textSize.height + 14)
            let pillOrigin = CGPoint(
                x: (bounds.width - pillSize.width) / 2,
                y: bounds.height - pillSize.height - 54
            )
            let pillRect = CGRect(origin: pillOrigin, size: pillSize)
            let pillPath = NSBezierPath(roundedRect: pillRect, xRadius: pillSize.height / 2, yRadius: pillSize.height / 2)

            NSColor.black.withAlphaComponent(0.72).setFill()
            pillPath.fill()

            pillPath.lineWidth = 1
            NSColor.white.withAlphaComponent(0.22).setStroke()
            pillPath.stroke()

            let textPoint = CGPoint(
                x: pillRect.minX + 14,
                y: pillRect.minY + (pillSize.height - textSize.height) / 2
            )
            (hint as NSString).draw(at: textPoint, withAttributes: attributes)
        }

        private func drawDimensionBadge(text: String, near selection: CGRect, bounds: CGRect) {
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold),
                .foregroundColor: NSColor.white
            ]
            let textSize = (text as NSString).size(withAttributes: attributes)
            let paddingX: CGFloat = 10
            let paddingY: CGFloat = 5
            let badgeSize = CGSize(
                width: ceil(textSize.width + paddingX * 2),
                height: ceil(textSize.height + paddingY * 2)
            )
            let margin: CGFloat = 8

            var originX = selection.maxX - badgeSize.width
            if originX < margin {
                originX = selection.minX
            }
            originX = min(max(margin, originX), bounds.maxX - badgeSize.width - margin)

            var originY = selection.minY - badgeSize.height - margin
            if originY < margin {
                originY = selection.maxY + margin
            }
            if originY + badgeSize.height > bounds.maxY - margin {
                originY = max(margin, selection.minY + margin)
            }

            let badgeRect = CGRect(origin: CGPoint(x: originX, y: originY), size: badgeSize)
            let badgePath = NSBezierPath(roundedRect: badgeRect, xRadius: 6, yRadius: 6)

            NSColor.black.withAlphaComponent(0.78).setFill()
            badgePath.fill()

            badgePath.lineWidth = 1
            NSColor.white.withAlphaComponent(0.2).setStroke()
            badgePath.stroke()

            let textOrigin = CGPoint(
                x: badgeRect.minX + paddingX,
                y: badgeRect.minY + (badgeSize.height - textSize.height) / 2
            )
            (text as NSString).draw(at: textOrigin, withAttributes: attributes)
        }
    }
}
