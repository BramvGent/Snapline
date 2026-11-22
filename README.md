# Snapline
A local macOS screenshot workspace built in SwiftUI and AppKit. No dependencies or network calls.

First preview release: **0.1.0**, macOS 13+, Apple silicon. See [release notes](RELEASE_NOTES.md) for installation and limitations.

Package a release: `bash scripts/release.sh`. Install it locally with `bash scripts/install.sh`, which signs the installed copy with your Apple Development certificate (if you have one) so the Screen Recording permission survives rebuilds. This builds and tests the optimized executable, creates an ad-hoc signed `Snapline.app`, and writes a ZIP, drag-to-Applications DMG, and SHA-256 checksums to `dist/`. A Developer ID certificate and notarization are required for a trusted public distribution; this local preview does not include them.

Build: `CLANG_MODULE_CACHE_PATH="$PWD/.cache/clang" SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.cache/swift" swift build --disable-sandbox`
Run: `.build/debug/Snapline`
State checks: `.build/debug/Snapline --self-test`
Image check: `.build/debug/Snapline --screenshot shots/now.png`

Working: native area/window/fullscreen capture through the macOS screenshot utility, timer, image opening and file drop, arrows/rectangles/text/solid redaction, undo/redo, flattened PNG saving, clipboard, floating pins, Vision OCR and session capture list. Capture shortcuts can be recorded in Settings, checked for duplicate/standard conflicts, restored to defaults, and saved between launches. Capture shortcuts work system-wide; unavailable combinations are reported in Settings. History supports search, inline rename and right-click deletion, with annotations and undo/redo preserved per capture. Command-O/V/S/Z, Shift-Command-Z and Command-comma support everyday actions.

In Settings, capture shortcuts can use punctuation keys with Command, Control, or Option. Try Option-comma, Option-period, or Option-slash. Command-comma opens Settings.

Early release limitations: capture adapter currently uses screencapture rather than ScreenCaptureKit. No thumbnail drag export, document persistence, background export, scrolling, QR, custom actions, URL scheme, App Intents, updater, signing or notarization. History is session-only. Full roadmap remains in the supplied project specification. The inspector and export use solid redaction for safe irreversible removal.

All interface artwork uses system symbols and original layout. License decision remains open; no third-party assets or dependencies included.

Capture flow: Area uses drag selection, Window uses window selection, and Fullscreen captures the main display. Escape cancels interactive selection. Each mode remembers its own delay, pointer inclusion, automatic original-image clipboard copy and destination (floating thumbnail, editor, or keep working). Window shadows are optional. The thumbnail offers Edit, Copy, Save and dismiss, with configurable corner, size and timeout (including until dismissed). Edit focuses the workspace for arrows, shapes, text, redaction and freehand drawing; copy/save flatten annotations. Optional capture sound and all capture preferences persist across launches. History remains session-only.

Annotation update: live previews for arrows, rectangles, ellipses, lines, filled rectangles, highlighters, counters, text, pencil and solid redaction. Select and drag to move annotations; Apply style changes color, width and text; delete removes the selected object. Undo/redo tracks drawing, moves, styles and deletion per capture. Canvas and export share the same renderer, producing a flattened bitmap at the source pixel dimensions. New installations show a small four-second thumbnail and copy automatically. Clicking the image opens the editor. Existing saved capture settings are respected.

Validation: `--demo --screenshot shots/editor.png` renders an original example image; `--self-test` checks per-capture undo, style/deletion undo, flattened solid redaction and capture defaults.

Storage visibility: the export panel explains that unsaved captures live only in memory until quit. After PNG export it shows the full last saved path and Show in Finder for the selected capture, with a reminder to save again after edits.

Editor update: the Counter tool places a number and opens a note field beside it; notes are listed in a white column to the right of the capture and are part of Copy, Save PNG and Pin. Click a number or its note to edit or delete it; remaining numbers renumber. The Text tool types directly on the capture. Color and width changes apply to the selected mark immediately (one undo step per burst). Tool keys: V select, A arrow, R rectangle, O ellipse, L line, F fill, H highlight, N counter, D draw, T text, B blur, P pixelate, X redact; Delete removes the selected mark and Escape deselects.

Blur and Pixelate: drag over an area to blur or pixelate it. Line width sets the strength (blur radius or block size). The effect uses the capture's own pixels, clamped at the area's edges so nothing outside leaks in, and it is flattened into Copy, Save and Pin like any other mark. For passwords and personal details Redact is still the safer choice, since a light blur can sometimes be reversed.

Menu bar: Snapline runs as a menu bar app with no Dock icon. The viewfinder icon in the menu bar offers Capture Area, Capture Window, Capture Screen, Open Snapline, Open Image, Settings and Quit. Closing the window leaves it running; Command-Q or Quit Snapline ends it.

Quick markup: after an Area or Window capture, the screen pauses behind a dimmed, blurred backdrop with the capture in front and the full tool dock beneath it (all tools, undo/redo, color and width, Save, Open in editor). Return or Copy copies the annotated image and closes; Escape or Done closes and keeps the capture in the session (with automatic copy on, the annotated version replaces the original on the clipboard). Tool keys, Delete, Command-Z and Shift-Command-Z work as in the editor. It is the new default "Then" choice for Area and Window; preferences still on the old thumbnail default move over once, while an explicit Open editor or Keep working choice is kept. Preview it with `--demo --markup --screenshot shots/markup.png`.

Interface: the window is built from the system's own parts and follows the look of macOS: a split view with a translucent sidebar, a unified toolbar (capture, open, copy, save, search and an inspector toggle), stock controls, the accent color from System Settings, and light and dark mode. The sidebar lists All Captures and this session's captures; right-click a capture to rename or delete it. Search in the toolbar filters All Captures by name. Settings is a grouped form. Annotation colors are the standard red, orange, yellow, green, blue, purple and pink, with red as the default. Design notes are in [DESIGN.md](DESIGN.md). Add `--dark` to a `--screenshot` run to check the dark appearance, and `--demo --thumbnail` to check the floating thumbnail.
