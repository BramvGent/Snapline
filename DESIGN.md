# Snapline interface

Snapline is a tool people open dozens of times a day to capture, mark up and send a screenshot. The interface is meant to feel like part of macOS: it is assembled from the system's own window, toolbar, sidebar and controls, and it adds as little of its own drawing as it can. Nothing on screen is there to sell the app.

## Principles

- Standard parts first. The window is a split view with a system sidebar and a unified toolbar. Buttons, pickers, switches, sliders, the search field and the settings form are the stock controls, unstyled.
- The system decides the look. Colors are semantic (label, secondary label, separator, window background), so the app follows light and dark mode, increased contrast and the accent color chosen in System Settings. There is no brand color.
- The capture is the only thing with weight. It sits on a recessed stage with a hairline edge and a soft shadow. Everything else is flat.
- Accent means one of two things: "this is the default action" (Capture Area on the empty stage, Copy in quick markup) or "this is the current selection" (active tool, selected capture, selected mark, a shortcut being recorded).

## Layout

    sidebar (220 to 320)  | toolbar: name, size and saved state | capture, open, copy, save, search, inspector
    All Captures          |-------------------------------------+------------------------------------------
    History          | stage with the floating tool bar    | inspector (250)
    Settings              | status line: result, tool hint      |

- Sidebar: All Captures at the top, then capture history with a thumbnail and the time it was taken. Right-click a capture to rename or delete it. Settings sits at the bottom left, where Notes and Reminders keep their own secondary button.
- Toolbar: the window title is the capture name and the subtitle its pixel size and saved state. The three capture buttons carry their current shortcut in the tooltip. Typing in the search field switches to All Captures and filters by name, numbered notes, active app and locally recognized text.
- Stage: the capture, with the tool bar floating over the bottom edge on the system material. With nothing open the stage shows the standard empty state: a symbol, a title, one line of explanation and the two ways to start.
- Inspector: appearance and actions for the current tool or mark, followed by Copy Text and Pin Above Windows. The capture timer lives in Capture settings. After a save it also shows where the file went. The toolbar button on the far right hides it.
- Status line: the last result on the left, a one-line hint for the active tool on the right.
- All Captures: a grid of annotated thumbnails grouped by date, with editable names, favorites, app filters and a comparison action for two selected images.
- Settings opens from the sidebar, the menu bar or Command-comma and stays open beside the editor. Its toolbar has General, Capture, Shortcuts and Sharing tabs. The window fits the grouped form in the open tab.

The menu bar offers capture, private area review, stack actions, the editor and settings. The unrelated icon organizer remains in the source as an inactive experiment.

The dock groups related tools under eight primary buttons. The edit action stays within reach via Select. Redact has its own button. Locked element selections expose Outline, Note, Magnify and More. The full editor adds zoom and Focus above the canvas. In Private Area, Review and Discard replace normal sharing actions.

Quick markup and the floating thumbnail are always dark, like the system's own screenshot controls, because they sit on top of whatever is on screen rather than inside a window.

Connecting a personal Supabase project in Sharing reveals Upload to Link in Quick Markup’s More menu and the editor inspector. The confirmation sheet previews the encoded PNG, its size, the destination and who can open the link. Private drafts never show this action.

On macOS 14 and later, Snapline provides its own area selection overlay when ScreenCaptureKit is available. When it starts, every display is photographed and shown frozen behind the overlay, lightly shaded, so nothing on screen changes while you frame it and the capture is a crop of that picture. The crosshair is two white hairlines with a soft dark edge that run the full width and height of the display (the snap lines, drawn out from the pointer when the overlay opens), with short heavier ticks around a small gap at the pointer. Corners land on whole points. Near a visible window edge or the bottom of the menu bar, the crosshair snaps to it: that line and the visible run of the edge turn the accent color. Command turns snapping off. Dragging darkens everything outside the selection, which gets a hairline outline and viewfinder brackets just outside its corners. Beside the pointer, on the side away from the selection, sits the loupe: 16 by 16 points at 9 points each, unsmoothed, on a point grid, with the crosshair through the middle; under it the position (or the size while dragging) in tabular digits, and the color under the pointer as a swatch and sRGB hex code. A strip of key hints (Space, Shift, Option, Command, arrows, Escape) shows near the bottom for three seconds. On release, Quick Markup opens immediately. Its crop grips sit just outside the image so dragging inside stays available to the drawing tools. Other destinations keep the movable selection until a click inside or Return confirms it. Check it with `--demo --selection --screenshot shots/selection.png`, and `--hover` for the moment before the drag. macOS 13 keeps the system crosshair.

Alignment guides appear only during a drag. Command bypasses snapping. Search highlights and alignment guides are editor overlays and never become part of the PNG.

Suggest Change attaches a requested change to a mark. A plain arrow stays visual until the author opts into movement instructions. Agent Feedback previews the exact text beside the attachment order. Compare uses the older capture for the initial review checklist, with independent zoom for each side.

## Tokens

| Token | Source | Use |
| --- | --- | --- |
| Text | `Color.primary`, `.secondary`, `.tertiary` | Labels, supporting text, shortcut glyphs |
| Accent | `Color.accentColor` | Default actions and current selection |
| hairline | `NSColor.separatorColor` | Dividers and outlines |
| windowBackground | `NSColor.windowBackgroundColor` | Inspector and status line |
| fieldBackground | `NSColor.textBackgroundColor` | All Captures, the text field on the canvas |
| stageColor | 90% white in light mode, 11.5% white in dark mode | The stage, one step below the window background |
| Materials | `.regularMaterial`, the sidebar and HUD materials | Tool bar, sidebar, quick markup backdrop, floating thumbnail |

Annotation colors are the nine swatches in the inspector: red, orange, yellow, green, blue, purple, pink, black and white, plus a custom color. They are fixed values rather than dynamic system colors, so an exported image looks the same whichever appearance it was made in. Red is the default.

## Type

San Francisco throughout, at the sizes the system text styles give. Buttons, menu items and section titles use title case; explanations and status messages are sentences. Numbers that change (dimensions, shortcuts, widths) use tabular digits.

## Checking changes

    .build/debug/Snapline --render-check "$(mktemp -d)"
    .build/debug/Snapline --screenshot shots/now.png
    .build/debug/Snapline --demo --screenshot shots/editor.png
    .build/debug/Snapline --demo --history --screenshot shots/history.png
    .build/debug/Snapline --demo --settings --tab capture --screenshot shots/settings.png
    .build/debug/Snapline --demo --markup --screenshot shots/markup.png
    .build/debug/Snapline --demo --thumbnail --screenshot shots/thumbnail.png
    .build/debug/Snapline --demo --selection --screenshot shots/selection.png
    .build/debug/Snapline --demo --selection --hover --screenshot shots/selection-hover.png

Add `--dark` to any of these to check the dark appearance without changing the system setting. The picture is drawn from the view tree, so materials come out flat (the sidebar and tool bar are translucent on screen), and controls show their accent color only while the window is frontmost.
