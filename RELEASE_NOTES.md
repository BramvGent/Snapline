# Snapline 0.1.0

First preview release for macOS 13 or later. The packaging script builds for the architecture of the Mac running it.

Capture areas, windows, or the screen from a menu bar app with customizable global shortcuts. Annotate captures with arrows, shapes, text, drawing, highlighters, spotlights, numbered notes, blur, pixelation, and solid redaction. Copy or save flattened PNGs, pin images, extract text with OCR, and browse capture history.

## Install

To build the disk image from source, run `bash scripts/release.sh` in the project directory. Open the disk image and drag Snapline to Applications, then launch Snapline. The viewfinder icon in the menu bar provides capture actions, settings, the editor, and Quit. Closing the editor keeps the app running.

Allow Screen Recording in System Settings > Privacy & Security when macOS requests it. Snapline also links to this panel from Settings.

This preview is ad-hoc signed, not Developer ID signed or notarized. Downloaded copies may require approval in System Settings > Privacy & Security before opening.

## Before capturing sensitive information

Automatic copying is on by default. Turn it off in the relevant capture mode before taking a sensitive screenshot. Use solid Redact for private details, then export a flattened PNG. Blur and pixelation can leave details readable.

Snapline keeps original images and editable annotations locally for seven days by default. Change retention or clear history in Settings → General. Until Quit keeps new captures in memory. Clearing history leaves exported PNGs and clipboard contents alone.

## Known limitations

- The default Window and Screen shortcuts may conflict with macOS. Change them in Settings → Shortcuts.
- Area uses the system crosshair on macOS 13 and when ScreenCaptureKit is unavailable.
- Menu bar icon hiding is disabled. Scrolling capture and automatic updates are unavailable.
