# SnapText

Lightweight native macOS menu bar utility built with SwiftUI, AppKit, ScreenCaptureKit, and Apple Vision for instant on-device screen text (OCR) and QR/barcode capture on Apple Silicon.

## Features

- **Menu Bar Utility (`⇧⌘2` Global Hotkey)**: Runs quietly in the macOS menu bar (`text.viewfinder`) with a customizable Carbon global shortcut, optional **Show in Dock** toggle, and **Launch at Login** support via `SMAppService`.
- **Multi-Monitor Retina Selection Overlay**: Drag a region across any connected display with a crosshair cursor, dimmed backdrop, live pixel dimension readout, and `Escape` cancellation.
- **Accurate On-Device Vision OCR**:
  - Uses `VNRecognizeTextRequest` (`.accurate` recognition level) with language correction and automatic multilingual detection (`en-US`, `fr-FR`, `ms-MY`, `zh-Hans`).
  - **Pre-OCR Image Conditioning**: Adds 40 px neutral padding around tight crops, applies Lanczos upscaling and contrast/sharpening adjustments for small or blurry regions, preserves multi-paragraph blank-line spacing via visual row clustering and vertical tiling, and includes boxed-form grid suppression with a digit-friendly secondary pass for segmented numeric fields.
  - **Capture & Keep Line Breaks** toggle (ON by default; join lines into a single string when OFF).
- **QR Code & Barcode Scanning**:
  - Runs `VNDetectBarcodesRequest` (`qr`, `microQR`, `code128`, `code39`, `ean13`, `ean8`, `upce`, `pdf417`, `aztec`, `dataMatrix`) alongside OCR and deduplicates payloads.
  - Displays a non-activating floating HUD (`1.5 s` for text; `3.5 s` hover-pausing banner with a clickable **Open Link** button for `http`/`https` URLs), plus an optional **Auto-Open QR Links in Browser** toggle.
- **Clipboard & Capture History**: Immediately copies recognized text or barcode payloads to `NSPasteboard.general`, optionally plays a subtle sound, provides the last 10 captures in the **Recent Captures** menu bar submenu, and includes a Settings window with searchable capture history.
- **100% Local Processing**: Screen capture and recognition stay strictly on-device with no external network requests or API keys.

## Requirements

- macOS 27 (Apple Silicon / `arm64`)
- Swift 6.4 toolchain (`swift` CLI)

## Build & Test

Run the unit test suite:

```bash
swift test
```

> If running inside a restricted environment without default cache/temp directories:
>
> ```bash
> TMPDIR=/tmp CLANG_MODULE_CACHE_PATH=/tmp/swift-module-cache swift test --disable-sandbox --cache-path /tmp/swiftpm-cache
> ```

Build and codesign `SnapText.app` (creates or reuses a local self-signed `"SnapText Local Dev"` certificate in `~/Library/Keychains/login.keychain-db` with hardened runtime `--options runtime` so macOS preserves Screen Recording permissions across rebuilds):

```bash
./scripts/build_app.sh
```

To also install the built app bundle into `/Applications/SnapText.app`:

```bash
./scripts/build_app.sh --install
```

## Screen Recording Permission Setup

1. Launch `SnapText.app` and trigger a capture (`⇧⌘2` or **Capture Text** from the menu bar).
2. When prompted, open **System Settings → Privacy & Security → Screen Recording** and enable **SnapText**.
3. If macOS has not yet applied the updated TCC permission, use **Quit & Relaunch SnapText** or **Try Capture Now** directly from the permission window.
4. Keep only one active copy of `SnapText.app` (e.g., `/Applications/SnapText.app`) to avoid duplicate macOS Screen Recording entries.

## Project Structure

- `Package.swift` — Swift Package manifest defining `SnapTextCore`, `SnapText`, and `SnapTextTests`
- `Sources/SnapTextCore/` — Core geometry, image conditioning, OCR text layout/tiling, barcode URL helpers, shortcut models, and capture history store
- `Sources/SnapText/` — AppKit/SwiftUI menu bar app, overlay, HUD, hotkeys, ScreenCaptureKit wrapper, Vision service, and Settings UI
- `Tests/SnapTextTests/` — Unit tests for layout clustering, image conditioning, barcode parsing, shortcuts, geometry, and history store
- `Resources/` — App icon (`AppIcon.icns`), `Info.plist`, and entitlements (`SnapText.entitlements`)
- `scripts/` — Build/codesign script (`build_app.sh`) and icon generator (`generate_icon.swift`)
