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
| Area | ⇧⌘2 | Drag to select a region. Release to start drawing in Quick Markup. |
| Window | ⇧⌘3 | Pick a window to open it in Quick Markup. |
| Screen | ⇧⌘4 | Capture the main display and show a floating thumbnail. |

macOS also uses ⇧⌘3 and ⇧⌘4. If a shortcut is unavailable, choose another in **Settings → Shortcuts**. Each mode has its own timer, pointer, clipboard and destination settings.

On macOS 14 and later, Area freezes all displays and snaps to window edges. Hold Command for free placement, Space to move the selection, Shift for a square or Option to draw from the center. Escape cancels the selection.

With **Quick Markup**, release the mouse to start editing immediately. Drag a grip just outside any edge or corner to resize the crop. Expanding reveals more of the frozen screen, and marks stay anchored to the same pixels. The surrounding screen is available only while Quick Markup is open.

Other Area destinations let you adjust the box before capture. Click inside or press Return to confirm, or hold Control on release to skip adjustment.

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

## Find an element on macOS

In Quick Markup or the editor, press **E** and point at a control or text. Snapline looks for visible edges and text locally. Click to lock the highlighted region. Use Tab or Shift-Tab to cycle nested targets, or drag a box if recognition misses. Arrow keys move between targets and Return locks the preview.

Choose **Outline (R)**, **Note (N)**, **Magnify (M)**, **Spotlight (S)** or **Redact (X)**. Escape clears a locked selection. Magnify links a close-up to the selected region. Use Select to move or resize its source. Large regions may need a smaller selection. Redact covers the detail in the close-up too. The original may already be in history or on the clipboard.

## Paste several captures on macOS

In Quick Markup, press **⇧Return** to add the current capture to the stack and close. You can also select images in All Captures and choose **Add to Stack**.

1. Focus a chat composer or another destination.
2. Press **⌥⌘V** to paste the stack. If it’s empty, the picker opens. Use **⇧⌘V** to open the picker directly.
3. In the picker, click thumbnails in the order you want. Switch to **Stack** to reorder or remove images. Press Return to use the selection.

**Separate Images** puts each flattened PNG on its own clipboard item. Some apps accept only the first image. Choose **Combined Image** to paste one numbered contact sheet instead. **Agent Feedback** adds instructions for each image, including numbered notes, in a second paste when the same field stays focused. Snapline never presses Send.

Automatic paste requires Accessibility access in **Settings → General**. Without it, Snapline copies the images for you to paste with ⌘V. For the text, use **Copy Stack Instructions** from the menu bar after pasting the images.

Automatic paste clears the pasted captures from the stack and keeps your format. Copying alone leaves the selection available for manual paste. It uses the latest edits, and deleting a capture also removes it from the stack. Clearing the stack leaves history intact. Change either global shortcut under **Settings → Shortcuts**, or click its shortcut and press Delete to release it for other apps.

## Privacy and history

**Automatic copy is on by default.** The original can reach the clipboard before you add a redaction. For sensitive captures, turn off automatic copying in the capture mode first. Use **Redact** for a solid cover, then copy or export the finished image. Blur and pixelation can leave information readable.

PNG exports flatten the annotations. Snapline keeps the **original** and editable marks separately in `~/Library/Application Support/Snapline/History` for seven days by default. In **Settings → General**, choose Until Quit for in-memory history, change retention, or clear stored captures. Clearing history leaves exported files and clipboard contents alone.

Automatic stack pasting and **Find a Menu Bar Item** use Accessibility access. Stack pasting creates temporary flattened PNG files for apps that accept file URLs. Keep Snapline open until the destination reads them. Menu bar spacing changes apply across apps. Hiding menu bar icons is currently disabled.

## Development

Run the built-in checks from a logged-in macOS desktop.

```sh
.build/debug/Snapline --self-test
```

The checks cover annotation edits, rendering, redaction, clipboard ordering, history recovery and drag exports. Preview the stack with `--demo --stack --screenshot /tmp/stack.png`. Use `--bench` to measure rendering on a synthetic 5120 × 2880 capture. See the [interface notes](DESIGN.md) for demo screenshots and layout details.

To build a local app bundle, run `bash scripts/release.sh`. It tests the optimized app and writes a ZIP, DMG and SHA-256 checksums for the build machine's architecture to `dist/`. The app is ad-hoc signed and has not been notarized.

Optionally, `bash scripts/install.sh` quits and replaces `/Applications/Snapline.app`, signs it with a local Apple Development identity if available, and launches it. Save any pending work first.

## License

Snapline is licensed under the [MIT License](LICENSE).
