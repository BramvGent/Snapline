# Snapline

Snapline is a macOS menu bar app for capturing screenshots, marking them up and sharing them as PNGs. Freeze a moving screen, draw attention to a detail, or add numbered notes without covering the image.

Built with SwiftUI and AppKit for macOS 13 and later. Snapline has no third-party dependencies and makes no network requests.

![Snapline editor showing an arrow, a rectangle and numbered notes alongside an example capture](shots/editor.png)

## Download for macOS

**[Download Snapline 0.1.0 for Mac](https://github.com/BramvGent/Snapline/releases/download/v0.1.0/Snapline-0.1.0-macOS-universal.dmg)** · [ZIP and checksums](https://github.com/BramvGent/Snapline/releases/tag/v0.1.0)

The Universal build runs on Apple silicon and Intel Macs with macOS 13 or later. Open the disk image, drag Snapline to Applications and launch it. Look for the viewfinder in the menu bar. Press **⇧⌘2** to capture an area.

This first preview uses an ad-hoc signature and has not been notarized by Apple. macOS may block it on first launch. Read [Apple’s guidance](https://support.apple.com/guide/mac-help/open-a-mac-app-from-an-unknown-developer-mh40616/mac) and the [release notes](RELEASE_NOTES.md) before installing.

## Run from source

On a Mac with Xcode 15 or newer, or equivalent Command Line Tools with Swift 5.9 and the macOS 14 SDK or newer, run the following in Terminal.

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
| Window | ⌥⇧⌘3 | Pick a window to open it in Quick Markup. |
| Screen | ⌥⇧⌘4 | Capture the main display and show a floating thumbnail. |

These defaults apply to fresh installations. Existing saved capture and stack shortcuts are preserved. If a shortcut is unavailable, choose another in **Settings → Shortcuts**. Each mode has its own timer, pointer, clipboard and destination settings.

On macOS 14 and later, Area freezes all displays and snaps to window edges. Hold Command for free placement, Space to move the selection, Shift for a square or Option to draw from the center. Escape cancels the selection.

New captures and imports start with **Numbered Note**. Choose another tool in **Settings → General → Default Tool**. Private Area always starts with Redact. The editor starts with the All Captures sidebar hidden. Click the sidebar button in the toolbar to show it.

With **Quick Markup**, release the mouse to start editing immediately. Drag a grip just outside any edge or corner to resize the crop. Expanding reveals more of the frozen screen, and marks stay anchored to the same pixels. Undo and redo also step through crop changes while Quick Markup is open. The surrounding screen is available only during that session.

Other Area destinations let you adjust the box before capture. Click inside or press Return to confirm, or hold Control on release to skip adjustment.

Snapline falls back to the system crosshair on macOS 13 or if it can't freeze the display.

## Mark up and share

- In Quick Markup, press Return to copy and close. Escape clears a selection first, then finishes according to the automatic copy setting. The More menu offers Save, Open in Editor and Keep in History Without Copying.
- The chevrons in the dock reveal related tools. Select an existing shape, line or blur effect to change its style without drawing it again.
- In the editor, pinch to zoom and scroll to pan. Use ⌘0 to fit, ⌘1 for 100% and the diagonal arrows to hide both side panels. Escape exits Focus after transient selections are cleared.
- Press **V** to select a mark. Drag it to move it, drag a handle to resize it, or press Delete to remove it. Nudge with the arrow keys, hold Shift for larger steps and use ⌘D to duplicate. Click selected text again to edit it. Click a numbered marker once to edit its note.
- Use **N** for numbered notes. Type directly in the column beside the image. Tab and Shift-Tab move between notes. Shift-Return adds a line, Return finishes and Escape cancels the edit. The exported PNG includes only filled notes and keeps all numbered markers. Hover over a note or its marker to see the pair. All Captures groups images by day and searches names and numbered notes.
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

Choose **Outline (R)**, **Note (N)**, **Magnify (M)**, **Spotlight (S)** or **Redact (X)**. Escape clears a locked selection. Magnify links a close-up to the selected region. Use Select to drag the close-up independently or resize its source. Adjust magnification and reset its position in the style controls. Large regions may need a smaller selection. Press G on a locked target to magnify and add a note. You can also adjust the selected corners, copy that region with C or recognize its text with Y. Redact covers the detail in the close-up too. Ordinary capture retains the original in history. Choose Private Area before capturing sensitive material.

## Find and compare captures

Search names, numbered notes and the app that was active when capture started. The app filter describes the active app, which can differ from the window you picked. Older captures may have no app metadata. Click the star to favorite a capture or filter by Annotated. Favorites expire on the usual history schedule.

With All Captures visible, type two or more characters to search screenshot text. Snapline recognizes one image at a time on this Mac, starting with recent captures. Matches appear as recognition finishes. Open a match to briefly highlight the text. Recognition results stay in memory and are invalidated when an image changes or leaves history. Search treats blur and pixelation as solid masks. Private drafts are excluded.

Select two captures in All Captures and choose **Compare**. The older image starts on the left. Swap sides if needed and zoom each image independently. Review numbered notes and instructions as Open, Needs work or Resolved. **Copy Outstanding** includes only unfinished requests. Review status belongs to each mark in the original capture and resets when that mark changes.

## Align marks and suggest changes

Edges and centers snap together when you draw or adjust supported marks. Hold Command for free placement. Guides stay out of exports. Masks, filled rectangles, blur, pixelation, freehand strokes, magnifier sources and private captures retain precise manual placement.

1. Select an arrow or outline and choose **Suggest Change** in the inspector or Quick Markup’s More menu. You can also lock a region with E and choose **More → Suggest Change**.
2. Write an instruction or let an arrow describe movement from its tail to its tip in logical points. Ordinary arrows have no instruction until you opt in. Saving a suggestion on a new region adds an outline. Cancelling leaves the image untouched.
3. Choose **Preview Agent Feedback** to add the current image to the stack and inspect the text and attachments together. Existing stack entries stay in order. Optional close-ups follow the main images and use their flattened, marked pixels. Each handoff supports up to 24 close-ups.
4. Copy the images, paste them, then use **Copy Stack Instructions** from the menu bar. The preview also lets you copy the text separately. Instructions are saved with the mark in ordinary history and omitted from a regular PNG. Snapline never sends messages automatically.

## Suggest and check a visual change on macOS

Lock a target with **E** or select a rectangle, then choose **Suggest Change**. Choose Move and drag in the preview or enter horizontal and vertical offsets in points. Resize, Remove and Replace Text also offer approximate previews. Select the whole control with a little plain background around it. Uneven backgrounds get an outline. Text uses a fitted system font and resizing scales the selected pixels.

Use After, Slider, Pair or Changes to inspect the proposal. Hold Space outside a text field to peek at the original. **Copy Comparison** copies a labeled PNG with your instruction once preparation finishes. **Save Instruction** separately keeps the operation on the rectangle for later editing and Agent Feedback. Regular PNG export still shows the annotated capture. A comparison covers one change and includes privacy effects, without unrelated annotations. Review both panels before sharing.

Select two captures in All Captures and choose Compare Captures. The older capture owns the requests. For Move requests, Snapline looks for a unique, pixel-identical patch at the same scale and reports its displacement in points. Check the result yourself, especially if the entire window moved. A changed appearance or ambiguous match needs manual review. Decisions are saved per revision. Copy Outstanding includes remaining requests and any measured movement.

## Paste several captures on macOS

In Quick Markup, press **⇧Return** to add the current capture to the stack and close. You can also select images in All Captures and choose **Add to Stack**.

1. Focus a chat composer or another destination.
2. Choose **Paste Capture Stack** or **Choose Recent Captures** from the menu bar. Global shortcuts for these actions are opt-in under **Settings → Shortcuts**.
3. In the picker, click thumbnails in the order you want. Switch to **Stack** to drag thumbnails into order or remove images. **Preview** shows the chosen output. Press Return to use the selection.

**Separate Images** puts each flattened PNG on its own clipboard item. Some apps accept only the first image. Choose **Combined Image** to paste one numbered contact sheet instead. **Agent Feedback** adds instructions for each image, including numbered notes, in a second paste when the same field stays focused. Snapline never presses Send.

Automatic paste requires Accessibility access in **Settings → General**. Without it, Snapline copies the images for you to paste with ⌘V. For the text, use **Copy Stack Instructions** from the menu bar after pasting the images.

After requesting a paste, Snapline clears the current selection and keeps the format. If the destination accepts only part of it, choose **Restore Last Stack** within ten minutes while the stack is empty. Recovery keeps references and instructions in memory. Clearing the stack, quitting or deleting a referenced capture removes recovery. Copying alone leaves the selection available for manual paste. It uses the latest edits, and deleting a capture also removes it from the stack. Clearing the stack leaves history intact. Change either global shortcut under **Settings → Shortcuts**, or click its shortcut and press Delete to release it for other apps.

## Privacy and history

For sensitive screenshots, choose **Capture Private Area** from the menu bar before taking the shot. On macOS 14 or later this opens an isolated draft with Redact selected. Review the flattened image and confirm Copy Image, or discard the draft. There is no automatic copy, history entry, stack delivery or temporary file export. If the in-memory picker is unavailable, the private capture stops. Review masks yourself. Blur and pixelation can leave information readable.

**Automatic copy is on by default for ordinary captures.** Quick Markup waits until you finish, including when you resize a crop. Copy Region and Copy Text use the flattened result and suppress an automatic replacement on dismissal. Other destinations can copy the original immediately. Later edits cannot recall previous copies.

PNG exports flatten the annotations. Snapline keeps the **original** and editable marks separately in `~/Library/Application Support/Snapline/History` for seven days by default. In **Settings → General → Capture History**, check the capture count and disk space used by originals, thumbnails and annotations. Choose 24 Hours, 3 Days, 7 Days, 30 Days, Forever or Until Quit. Shortening retention removes expired captures, including favorites, after confirmation. Until Quit clears existing history and keeps new captures in memory. Clearing history leaves exported files and clipboard contents alone.

Automatic stack pasting uses Accessibility access. Stack pasting creates temporary flattened PNG files for apps that accept file URLs. Keep Snapline open until the destination reads them.

## Development

Run the built-in checks from a logged-in macOS desktop. They use synthetic captures and isolated pasteboards without showing an editor window or registering global shortcuts.

```sh
.build/debug/Snapline --self-test
.build/debug/Snapline --self-test --check-ocr
.build/debug/Snapline --render-check "$(mktemp -d)"
```

The checks cover annotation edits, rendering, redaction, clipboard ordering, history recovery and drag exports. Preview the stack with `--demo --stack --screenshot /tmp/stack.png`. Use `--bench` to measure rendering on a synthetic 5120 × 2880 capture or `--bench --preview-only` for just the initial preview preparation. See the [interface notes](DESIGN.md) for demo screenshots and layout details.

To build a local app bundle, run `bash scripts/release.sh`. It tests the optimized app and writes a ZIP, DMG and SHA-256 checksums for the build machine's architecture to `dist/`. Run `bash scripts/release.sh --universal` to include both arm64 and x86_64 in one app. The script runs the self-tests on the host architecture and verifies the disk image and checksums. The app is ad-hoc signed and has not been notarized.

Optionally, `bash scripts/install.sh` quits and replaces `/Applications/Snapline.app`, signs it with a local Apple Development identity if available, and launches it. Save any pending work first.

## Windows development

A native Windows preview is in development. See [Windows release notes](windows/RELEASE_NOTES.md) for capture behavior, settings and platform differences.

To package Windows builds on Windows with the .NET 10 SDK, run `.\scripts\release-windows.ps1` from PowerShell. It creates self-contained x64 and Arm64 ZIPs with SHA-256 checksums in `dist/`. Use `-Architecture x64` or `-Architecture arm64` to package one architecture. The script packages the app without launching it or running tests.

To check the Windows interface without opening any windows, render a view to a PNG: `Snapline.exe --screenshot shots\editor.png --view editor`. Views are `editor`, `history`, `empty`, `settings` (add `--tab general|capture|shortcuts`), `markup`, `thumbnail`, `overlay`, `overlay-drag`, `overlay-window` and `icons` (the app and tray icons at each size). Add `--dark` or `--light` to choose a theme. Screenshots use demo captures and never read or change your history or settings. `Snapline.exe --make-icon <path>` regenerates `Snapline.ico`.

## License

Snapline is licensed under the [MIT License](LICENSE).
