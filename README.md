# Snapline

Snapline is a macOS menu bar app for capturing screenshots, marking them up and sharing them as PNGs. Freeze a moving screen, draw attention to a detail, or add numbered notes without covering the image.

Built with SwiftUI and AppKit for macOS 13 and later. Snapline has no third-party dependencies and makes no network requests.

![Snapline editor showing an arrow, a rectangle and numbered notes alongside an example capture](shots/editor.png)

A native Windows preview is in development. See [Windows release notes](windows/RELEASE_NOTES.md) for capture behavior, settings and platform differences.

To package Windows builds on Windows with the .NET 10 SDK, run `.\scripts\release-windows.ps1` from PowerShell. It creates self-contained x64 and Arm64 ZIPs with SHA-256 checksums in `dist/`. Use `-Architecture x64` or `-Architecture arm64` to package one architecture. The script packages the app without launching it or running tests.

To check the Windows interface without opening any windows, render a view to a PNG: `Snapline.exe --screenshot shots\editor.png --view editor`. Views are `editor`, `history`, `empty`, `settings` (add `--tab general|capture|shortcuts`), `markup`, `thumbnail`, `overlay`, `overlay-drag`, `overlay-window` and `icons` (the app and tray icons at each size). Add `--dark` or `--light` to choose a theme. Screenshots use demo captures and never read or change your history or settings. `Snapline.exe --make-icon <path>` regenerates `Snapline.ico`.

## Run from source

The [0.1.0 preview](RELEASE_NOTES.md) is available as source. On a Mac with Xcode 15 or newer, or equivalent Command Line Tools with Swift 5.9 and the macOS 14 SDK or newer, run the following in Terminal.

```sh
git clone https://github.com/BramvGent/Snapline.git
cd Snapline
swift build
.build/debug/Snapline
```

Look for the viewfinder in the menu bar. Allow **Screen Recording** in System Settings → Privacy & Security when prompted. Closing the editor leaves Snapline running. Choose **Quit Snapline** from the menu bar to exit.

## Take a screenshot

| Capture | Default shortcut | What happens next |
| --- | --- | --- |
| Area | ⇧⌘2 | Drag to select a region, press Return, then annotate it in Quick Markup. |
| Window | ⇧⌘3 | Pick a window to open it in Quick Markup. |
| Screen | ⇧⌘4 | Capture the main display and show a floating thumbnail. |

macOS also uses ⇧⌘3 and ⇧⌘4. If a shortcut is unavailable, choose another in **Settings → Shortcuts**. Each mode has its own timer, pointer, clipboard and destination settings.

On macOS 14 and later, Area freezes all displays and snaps to window edges. Hold Command for free placement, Space to move the selection, Shift for a square or Option to draw from the center. Release to adjust the box. Drag an edge or corner to resize, drag inside to move, or drag outside to start over. Click inside or press Return to capture. To skip adjustment, hold Control as you release the drag. Escape cancels.

Snapline falls back to the system crosshair on macOS 13 or if it can't freeze the display.

## Mark up and share

- In Quick Markup, press Return to copy and close, or open the editor to keep working.
- Press **V** to select a mark. Drag it to move it, drag a handle to resize it, or press Delete to remove it. Click selected text or a counter again to edit its contents.
- Use **N** for numbered notes. Notes appear in a column beside the image and travel with the exported PNG.
- Drag a thumbnail into another app, save a PNG, or select multiple images in All Captures to export them together. You can also pin a capture above other windows or use Copy Text for on-device OCR.

<details>
<summary>All markup shortcuts</summary>

| Keys | Tools |
| --- | --- |
| V, A, L | Select, arrow, line |
| R, O, F | Rectangle, ellipse, filled rectangle |
| D, H, S | Draw, highlighter, spotlight |
| T, N | Text, numbered note |
| B, P, X | Blur, pixelate, redact |
| ⌘Z, ⇧⌘Z | Undo, redo |

</details>

## Privacy and history

**Automatic copy is on by default.** The original can reach the clipboard before you add a redaction. For sensitive captures, turn off automatic copying in the capture mode first. Use **Redact** for a solid cover, then copy or export the finished image. Blur and pixelation can leave information readable.

PNG exports flatten the annotations. Snapline keeps the **original** and editable marks separately in `~/Library/Application Support/Snapline/History` for seven days by default. In **Settings → General**, choose Until Quit for in-memory history, change retention, or clear stored captures. Clearing history leaves exported files and clipboard contents alone.

The optional **Find a Menu Bar Item** command needs Accessibility access. Menu bar spacing changes apply across apps. Hiding menu bar icons is currently disabled.

## Development

Run the built-in checks from a logged-in macOS desktop.

```sh
.build/debug/Snapline --self-test
```

The checks cover annotation edits, rendering, redaction, clipboard ordering, history recovery and drag exports. Use `--bench` to measure rendering on a synthetic 5120 × 2880 capture. See the [interface notes](DESIGN.md) for demo screenshots and layout details.

To build a local app bundle, run `bash scripts/release.sh`. It tests the optimized app and writes a ZIP, DMG and SHA-256 checksums for the build machine's architecture to `dist/`. The app is ad-hoc signed and has not been notarized.

Optionally, `bash scripts/install.sh` quits and replaces `/Applications/Snapline.app`, signs it with a local Apple Development identity if available, and launches it. Save any pending work first.

## License

Snapline is licensed under the [MIT License](LICENSE).
