# Snapline
A local macOS screenshot workspace built in SwiftUI and AppKit. No dependencies or network calls.

Build: `CLANG_MODULE_CACHE_PATH="$PWD/.cache/clang" SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.cache/swift" swift build --disable-sandbox`
Run: `.build/debug/Snapline`
State checks: `.build/debug/Snapline --self-test`
Image check: `.build/debug/Snapline --screenshot shots/now.png`

Working: native area/window/fullscreen capture through the macOS screenshot utility, timer, image opening and file drop, arrows/rectangles/text/solid redaction, undo/redo, flattened PNG saving, clipboard, floating pins, Vision OCR and session capture list. Capture shortcuts can be recorded in Settings, checked for duplicate/standard conflicts, restored to defaults, and saved between launches. Capture shortcuts work system-wide; unavailable combinations are reported in Settings. History supports search, inline rename and right-click deletion, with annotations and undo/redo preserved per capture. Command-O/V/S/Z, Shift-Command-Z and Command-comma support everyday actions.

Early release limitations: capture adapter currently uses screencapture rather than ScreenCaptureKit. No thumbnail drag export, blur, document persistence, background export, scrolling, QR, custom actions, URL scheme, App Intents, updater, signing or notarization. History is session-only. Full roadmap remains in the supplied project specification. The inspector and export use solid redaction for safe irreversible removal.

All interface artwork uses system symbols and original layout. License decision remains open; no third-party assets or dependencies included.

Capture flow: Area uses drag selection, Window uses window selection, and Fullscreen captures the main display. Escape cancels interactive selection. Each mode remembers its own delay, pointer inclusion, automatic original-image clipboard copy and destination (floating thumbnail, editor, or keep working). Window shadows are optional. The thumbnail offers Edit, Copy, Save and dismiss, with configurable corner, size and timeout (including until dismissed). Edit focuses the workspace for arrows, shapes, text, redaction and freehand drawing; copy/save flatten annotations. Optional capture sound and all capture preferences persist across launches. History remains session-only.

Annotation update: live previews for arrows, rectangles, ellipses, lines, filled rectangles, highlighters, counters, text, pencil and solid redaction. Select and drag to move annotations; Apply style changes color, width and text; delete removes the selected object. Undo/redo tracks drawing, moves, styles and deletion per capture. Canvas and export share the same renderer, producing a flattened bitmap at the source pixel dimensions. New installations show a small four-second thumbnail and copy automatically. Clicking the image opens the editor. Existing saved capture settings are respected.

Validation: `--demo --screenshot shots/editor.png` renders an original example image; `--self-test` checks per-capture undo, style/deletion undo, flattened solid redaction and capture defaults.

Storage visibility: the export panel explains that unsaved captures live only in memory until quit. After PNG export it shows the full last saved path and Show in Finder for the selected capture, with a reminder to save again after edits.

Editor update: the Counter tool places a number and opens a note field beside it; notes are listed in a white column to the right of the capture and are part of Copy, Save PNG and Pin. Click a number or its note to edit or delete it; remaining numbers renumber. The Text tool types directly on the capture. Color and width changes apply to the selected mark immediately (one undo step per burst). Tool keys: V select, A arrow, R rectangle, O ellipse, L line, F fill, H highlight, N counter, D draw, T text, X redact; Delete removes the selected mark and Escape deselects.

Menu bar: Snapline runs as a menu bar app with no Dock icon. The viewfinder icon in the menu bar offers Capture Area, Capture Window, Capture Screen, Open Snapline, Open Image, Settings and Quit. Closing the window leaves it running; Command-Q or Quit Snapline ends it.
