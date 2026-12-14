import CoreGraphics
import Foundation

/// Describes a connected macOS display in AppKit global screen coordinates.
public struct DisplayDescriptor: Sendable, Equatable {
    public let id: UInt32
    public let frame: CGRect
    public let backingScaleFactor: CGFloat

    public init(id: UInt32, frame: CGRect, backingScaleFactor: CGFloat) {
        self.id = id
        self.frame = frame
        self.backingScaleFactor = backingScaleFactor
    }
}

/// Capture geometry for a selection contained on a single display.
public struct SingleDisplayCapturePlan: Sendable, Equatable {
    public let displayID: UInt32
    /// Display-local source rectangle in points (origin at display top-left).
    public let sourceRect: CGRect
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let scaleFactor: CGFloat

    public init(
        displayID: UInt32,
        sourceRect: CGRect,
        pixelWidth: Int,
        pixelHeight: Int,
        scaleFactor: CGFloat
    ) {
        self.displayID = displayID
        self.sourceRect = sourceRect
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.scaleFactor = scaleFactor
    }
}

/// ScreenCaptureKit capture strategy derived from an AppKit global selection rectangle.
public enum CapturePlan: Sendable, Equatable {
    case singleDisplay(SingleDisplayCapturePlan)
    /// Quartz global display space rectangle (origin at primary display top-left).
    case multiDisplay(quartzGlobalRect: CGRect)
}

/// Pure coordinate-space conversions between AppKit global coordinates,
/// display-local top-left coordinates, and Quartz global coordinates.
public enum ScreenGeometry {
    public static let minimumSelectionSize: CGFloat = 4

    public static func normalizedRect(from start: CGPoint, to end: CGPoint) -> CGRect {
        let minX = min(start.x, end.x)
        let minY = min(start.y, end.y)
        let width = abs(end.x - start.x)
        let height = abs(end.y - start.y)
        return CGRect(x: minX, y: minY, width: width, height: height)
    }

    public static func pixelDimensions(for globalRect: CGRect, scaleFactor: CGFloat) -> (width: Int, height: Int) {
        let scale = max(1, scaleFactor)
        let width = max(0, Int((globalRect.width * scale).rounded()))
        let height = max(0, Int((globalRect.height * scale).rounded()))
        return (width, height)
    }

    public static func makeCapturePlan(
        globalAppKitRect: CGRect,
        displays: [DisplayDescriptor]
    ) -> CapturePlan? {
        guard !displays.isEmpty,
              globalAppKitRect.width >= minimumSelectionSize,
              globalAppKitRect.height >= minimumSelectionSize else {
            return nil
        }

        let intersecting = displays.filter { display in
            let overlap = display.frame.intersection(globalAppKitRect)
            return !overlap.isNull && !overlap.isEmpty && overlap.width > 0 && overlap.height > 0
        }

        guard !intersecting.isEmpty else {
            return nil
        }

        if intersecting.count == 1, let display = intersecting.first {
            let clamped = globalAppKitRect.intersection(display.frame)
            guard !clamped.isNull,
                  clamped.width >= minimumSelectionSize,
                  clamped.height >= minimumSelectionSize else {
                return nil
            }

            let localX = clamped.minX - display.frame.minX
            let localY = display.frame.maxY - clamped.maxY
            let sourceRect = CGRect(
                x: localX,
                y: localY,
                width: clamped.width,
                height: clamped.height
            )

            let scale = max(1, display.backingScaleFactor)
            let pixelWidth = max(1, Int((clamped.width * scale).rounded()))
            let pixelHeight = max(1, Int((clamped.height * scale).rounded()))

            return .singleDisplay(
                SingleDisplayCapturePlan(
                    displayID: display.id,
                    sourceRect: sourceRect,
                    pixelWidth: pixelWidth,
                    pixelHeight: pixelHeight,
                    scaleFactor: scale
                )
            )
        }

        let primary = displays.first(where: { $0.frame.origin == .zero }) ?? displays[0]
        let quartzY = primary.frame.height - globalAppKitRect.maxY
        let quartzRect = CGRect(
            x: globalAppKitRect.minX,
            y: quartzY,
            width: globalAppKitRect.width,
            height: globalAppKitRect.height
        )
        return .multiDisplay(quartzGlobalRect: quartzRect)
    }
}
