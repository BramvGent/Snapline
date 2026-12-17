# Snapline for Windows preview

Extract the ZIP for your Windows 11 PC (x64 or Arm64) into a permanent folder and open `Snapline.exe`. Leave the files from the ZIP together. The .NET runtime is included. This preview is unsigned. Closing the editor keeps Snapline in the notification area, where its viewfinder icon matches the macOS menu bar item. Turn on Settings → General → Open Snapline at sign-in to start it in the notification area when you sign in. Task Manager's Startup apps list can switch it off too. If you extract a newer version into a new folder, Snapline updates the sign-in entry to the new copy the next time you open it. Right-click the tray icon for capture actions, Settings and Quit.

The default global shortcuts are Ctrl+Shift+4 for Area, Ctrl+Shift+5 for Window and Ctrl+Shift+3 for the primary screen. Settings shows whether each shortcut is available and lets you replace it. Each capture mode has its own timer, pointer and clipboard options and can open Quick Markup, show a thumbnail, open the editor, or leave you working.

Area freezes the desktop across monitors and shows a crosshair and a pixel loupe with coordinates, dimensions, and the color under the pointer. A key guide appears for the first three seconds. Drag within one monitor to make an area capture. Ctrl bypasses snapping, Shift makes a square, Alt grows the selection from its center, Space moves it, and the arrow keys move the cursor. Escape cancels. Window highlights the window under the pointer in your accent color and captures the visible desktop pixels within the selected window bounds, including any overlapping content. Protected windows, exclusive fullscreen apps and secure desktops can be unavailable to desktop capture.

Quick Markup and the editor support arrows, rectangles, ellipses, lines, fills, highlights, spotlights, counters with notes, freehand drawing, text, blur, pixelation, and solid redaction. Select a mark to move, restyle, edit, or delete it. Ctrl+Z and Ctrl+Shift+Z undo and redo changes. Use solid redaction to conceal sensitive details in a flattened export. The editable original stays in capture history.

Copy, Save PNG, Pin and drag-export flatten the annotations and notes. All Captures supports search, multi-select drag and saving selected PNGs into a folder. Successful drag exports stage temporary PNGs that Snapline cleans up on a later launch once they are a day old. History is editable across launches and lives under `%LOCALAPPDATA%\Snapline\History` with seven-day retention by default. Change retention or clear history in Settings.

For local text recognition, select your installed `tesseract.exe` in Settings → General and enter the installed language codes, such as `eng`. Tesseract is supplied separately. Snapline sends it the flattened image through a local process pipe.

Snapline follows the Windows light or dark theme and your accent color. The main window uses Mica with a sidebar for history, a floating tool dock, and an inspector for color, line width, the capture timer, text recognition and pinning. Quick Markup opens over a blurred copy of your desktop. The floating thumbnail stays dark in both themes, like the macOS version. History thumbnails include your annotations.

Windows uses the notification area for Snapline itself. The macOS menu bar organizer and the window shadow option are macOS features.
