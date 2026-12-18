# Snapline 0.1.0 for macOS

Capture a screenshot, point to the details that matter and share one PNG. This is Snapline’s first public macOS preview.

## Install

Choose the **Universal DMG** for Apple silicon and Intel Macs running macOS 13 or later. The ZIP contains the same app. The SHA-256 file covers both downloads.

1. Open the DMG and drag Snapline to Applications. If you chose the ZIP, unzip it and move Snapline to Applications.
2. Launch Snapline and look for the viewfinder in the menu bar. Closing the editor leaves Snapline running.
3. Press **Shift–Command–2** and drag to capture an area. Allow Screen Recording when prompted, then quit and reopen Snapline if macOS asks.

**Signing notice** — This build is ad-hoc signed. It has no Developer ID signature or Apple notarization. macOS may block it on first launch. Review [Apple’s guidance on unverified apps](https://support.apple.com/guide/mac-help/open-a-mac-app-from-an-unknown-developer-mh40616/mac) before deciding whether to open it.

## Try it out

- **Quick Markup** opens as you release an area selection. On macOS 14 or later, the screen freezes while you select and you can adjust the crop afterward.
- **Numbered notes** let you click a detail and type beside the screenshot. Press Tab to switch notes, Shift–Return to add a line and Return to finish the note.
- **Find Element** lets you outline, magnify or redact a control. You can also draw, highlight, add text and spotlight regions.
- **All Captures** groups screenshots by day and searches names, notes and screenshot text locally. Select two captures to compare revisions, or combine a stack of captures for sharing.

## Privacy and limitations

- Ordinary captures keep the original and editable annotations locally for seven days by default. Change retention and view disk usage in Settings → General. Automatic copying is enabled by default.
- For sensitive material, use **Capture Private Area** on macOS 14 or later. Review solid redactions before copying. Blur and pixelation can leave information readable.
- On macOS 13, area capture uses the system crosshair. Automatic updates are unavailable.
