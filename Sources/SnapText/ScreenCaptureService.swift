import AppKit
import CoreGraphics
import Foundation
import ScreenCaptureKit
import SnapTextCore

enum ScreenCaptureError: LocalizedError {
    case permissionDenied
    case invalidSelection
    case noDisplayFound
    case captureFailed(String)

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "Screen Recording permission is required to capture screen text."
        case .invalidSelection:
            return "Selected region is too small."
        case .noDisplayFound:
            return "Could not find a display matching the selected region."
        case .captureFailed(let message):
            return message
        }
    }
}

enum ScreenCaptureService {
    static func hasScreenRecordingPermission() -> Bool {
        CGPreflightScreenCaptureAccess()
    }

    static func canCaptureLive() async -> Bool {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(
                false,
                onScreenWindowsOnly: true
            )
            return !content.displays.isEmpty
        } catch {
            return false
        }
    }

    @discardableResult
    static func requestScreenRecordingPermission() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    @MainActor
    static func openScreenRecordingSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    @MainActor
    static func relaunchApp() {
        let bundleURL = Bundle.main.bundleURL
        let targetPath: String
        if bundleURL.pathExtension == "app" {
            targetPath = bundleURL.path
        } else {
            targetPath = Bundle.main.executableURL?.path ?? ProcessInfo.processInfo.arguments[0]
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "sleep 0.4; /usr/bin/open \"$1\"", "_", targetPath]
        try? process.run()

        NSApp.terminate(nil)
    }

    @MainActor
    static func capture(globalAppKitRect: CGRect, screens: [NSScreen]) async throws -> CGImage {
        let descriptors: [DisplayDescriptor] = screens.compactMap { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
                return nil
            }
            return DisplayDescriptor(
                id: number.uint32Value,
                frame: screen.frame,
                backingScaleFactor: screen.backingScaleFactor
            )
        }

        guard let plan = ScreenGeometry.makeCapturePlan(
            globalAppKitRect: globalAppKitRect,
            displays: descriptors
        ) else {
            throw ScreenCaptureError.invalidSelection
        }

        do {
            switch plan {
            case .singleDisplay(let singlePlan):
                let shareableContent = try await SCShareableContent.excludingDesktopWindows(
                    false,
                    onScreenWindowsOnly: true
                )

                guard let scDisplay = shareableContent.displays.first(where: {
                    $0.displayID == singlePlan.displayID
                }) else {
                    throw ScreenCaptureError.noDisplayFound
                }

                let ownPID = ProcessInfo.processInfo.processIdentifier
                let excludedApps = shareableContent.applications.filter { $0.processID == ownPID }

                let filter = SCContentFilter(
                    display: scDisplay,
                    excludingApplications: excludedApps,
                    exceptingWindows: []
                )

                let configuration = SCStreamConfiguration()
                configuration.sourceRect = singlePlan.sourceRect
                configuration.width = singlePlan.pixelWidth
                configuration.height = singlePlan.pixelHeight
                configuration.showsCursor = false
                configuration.captureResolution = .best
                configuration.scalesToFit = true

                return try await SCScreenshotManager.captureImage(
                    contentFilter: filter,
                    configuration: configuration
                )

            case .multiDisplay(let quartzGlobalRect):
                return try await SCScreenshotManager.captureImage(in: quartzGlobalRect)
            }
        } catch let captureError as ScreenCaptureError {
            throw captureError
        } catch {
            if isPermissionError(error) {
                throw ScreenCaptureError.permissionDenied
            }
            throw ScreenCaptureError.captureFailed(error.localizedDescription)
        }
    }

    private static func isPermissionError(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == SCStreamErrorDomain,
           nsError.code == SCStreamError.userDeclined.rawValue {
            return true
        }
        let message = nsError.localizedDescription.lowercased()
        return message.contains("declined") ||
               message.contains("permission") ||
               message.contains("not authorized") ||
               message.contains("tcc")
    }
}
