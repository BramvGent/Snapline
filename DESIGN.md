# Snapline interface

Snapline is a tool people open dozens of times a day to capture, mark up and send a screenshot. The interface is built around that loop: capture on the left, the image in the middle, style and export on the right. Nothing on screen is there to sell the app.

## The stage

The stage (the area behind the image) is near white, with a barely-there wash of the accent violet and a fine grain over it. Captures sit on it with a hairline outline and a soft shadow so light screenshots still have an edge. All other chrome is flat white or pale lavender so the stage and the capture stay the focus.

The empty stage is drawn as a selection marquee with corner handles, a size tag and guide lines running to the edges. It is the first thing you do in the app, and it is where the name comes from.

## Tokens

| Token | Hex | Use |
| --- | --- | --- |
| ink | #17123A | Text, selected segments |
| muted | #6B6788 | Secondary text, idle icons |
| surface | #F5F3FC | Sidebar, fields, settings background |
| rule | #E2DEF1 | Hairlines and control outlines |
| violet | #736BEB | The one accent: primary actions, active tool, selection, tint |
| accentTint | #E6E3FA | Near-white partner of the accent: logo tile, marquee outline, thumbnail outline |
| markPink | #FF2E93 | Default annotation color; marks stay vivid so they read on any capture |
| amber | #F59938 | "Not saved" marker |
| mint | #12C99B | Ready and saved markers |
| stageLight | #FBFAFE | Stage base |
| tile | #EDEBF7 | Behind thumbnails |
| stage | #1C1833 | Floating preview only |

There are no gradients in the chrome. Solid violet means one of two things: "this is the primary action" (Capture area, Save PNG, Done, Edit on the thumbnail) or "this is the current selection" (active tool, open capture ring, selected mark handle, shortcut recorder while it listens).

## Type

SF Pro Expanded, bold, for the wordmark, the capture name and section titles. Standard SF Pro for every control and all body text. Numbers that change (dimensions, shortcuts, widths) use tabular digits. Labels are sentence case.

## Layout

    sidebar (252)        | top bar: name, size, saved state | Open, Copy, Save PNG
    capture buttons      |----------------------------------+---------------------
    this session's list  | stage with floating tool dock    | inspector (236)
    settings             | status bar: status, tool hint    |

- Sidebar: three capture buttons with their live shortcuts, then every capture from this session as a one-click list. The grid button opens All captures for search, rename and delete.
- Top bar: the capture name is editable in place. An orange dot means the capture only exists in memory; mint means it was saved.
- Dock: tools, undo and redo, floating over the stage.
- Inspector: color swatches, width, text, apply or delete for the selected mark, capture delay per mode, then Copy text from image and Pin above windows.
- Status bar: the last result on the left, a one-line hint for the active tool on the right.

Controls in the top bar sit below the first 30 points of the window so the transparent title bar never swallows a click.

## Checking changes

    .build/debug/Snapline --screenshot shots/now.png
    .build/debug/Snapline --demo --screenshot shots/editor.png
    .build/debug/Snapline --demo --history --screenshot shots/history.png
    .build/debug/Snapline --demo --settings --screenshot shots/settings.png
