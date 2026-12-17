# Snapline product spec · Three waves

Working draft for the native apps. The [interface notes](DESIGN.md) describe today's design. This document proposes changes. Wave order is a recommendation, and the prototype targets below are hypotheses to test.

**The first experience to build** is explaining a tiny detail in a large screenshot with a trackpad. Capture a settings window. Point at a toggle, choose **Magnify**, type “Turn this on” and press Return. The result shows the whole window, a readable close-up and a note. The recipient can find the toggle without asking where it lives. The sender never draws a line.

| Wave | What someone can do | First proof |
| --- | --- | --- |
| 1 · Point at anything | Select, inspect, explain or hide something on screen | Annotate a nested control without drawing |
| 2 · Give feedback and check the result | Show a change, hand it off and review the next version | Move one control and verify the revision |
| 3 · Capture across time | Recover a missed moment or explain a workflow | Recover a vanished menu from a short local buffer |

Start the Rewind feasibility test alongside Wave 1. Its cost and privacy constraints can be investigated independently of the editor. Keep release timing open until we have measurements.

## Rules across all three waves

- A plain capture takes the same steps as today. Area still supports free dragging, adjustment and confirmation. Quick Markup still copies and closes on Return when no field or picker is editing. Keep the existing stack shortcut on macOS.
- Every core task works with clicks and keys. Drawing remains available. No gesture vocabulary, long press or accurate tracing is required. Keep Draw literal. Only test optional shape cleanup if it beats selecting the object directly.
- Work from the frozen image. A moving window, changed web page or later frame must never silently change the target. Detection runs locally and can finish after the user starts working. Discard stale results.
- Keep the system appearance, native controls and existing annotation colors. Use the system accent for a preview. Only committed marks appear in exports. Provide keyboard focus, accessible action names and a reduced-motion path.
- Prototype on macOS first. Specify the same outcomes on Windows using its own controls and shortcuts. Gate capabilities independently. Missing OCR, capture permissions or unsupported hardware must leave ordinary capture and manual markup usable wherever the OS permits them.

## Wave 1 · Point at anything

### Select an element

In frozen Area capture, offer **Find Element** alongside manual selection. In Quick Markup and the editor, expose the same action through Select. If a mark is already under the pointer, it wins. A new drag in ordinary Area retains today's behavior.

1. Hover to preview the smallest credible target. On a settings screen this might be the label inside a button inside a row. Tab steps outward through those candidates and Shift-Tab steps back. Provide clickable choices for the same hierarchy. Arrow navigation reaches adjacent targets without a pointer.
2. Click or press Return to lock the preview. In Area this produces an adjustable crop. In markup it selects a region without changing the image. Escape backs out one level. A missed target can always be replaced by a manual box.
3. Keep the chosen bounds stable while recognition finishes. Show handles for correction. Remember bounds in original image pixels, independent of display scale and zoom. Treat an inferred corner radius as editable.

Start with OCR boxes, visible edges and enclosed rectangular regions. Test nested controls, text on images, dark themes and low-contrast borders. When no reliable boundary exists, offer manual selection immediately. Avoid requesting Accessibility access just to interpret an image.

### Act on the selection

Show a compact strip near the selected object with **Outline**, **Note**, **Magnify** and **More**. Keep it within the window and outside the selected area whenever possible. A text selection puts Copy first. Keyboard users can move focus into the strip and return to the same selection.

| Action | Required behavior |
| --- | --- |
| Outline or Spotlight | Fit the mark to the selected bounds. Let the user adjust shape, radius, color and thickness. One undo removes the mark. |
| Note | Place a numbered anchor and focus its note. Keep the note beside the image in the exported PNG. Moving the anchor preserves the text. |
| Magnify | Show a linked close-up at 2× initially. Place it in unused space or extend the margin. Allow repositioning and zoom adjustment. Moving the source refreshes the crop. |
| Select Text | Select words and lines within the image, extend with Shift and copy the chosen range in reading order. Keep Copy Text for the whole image. |
| Inspect | Sample color, show width and height, and select a second element to measure edge gaps along each axis. Label source pixels and logical points separately when scale is known. Mark inferred type size as approximate. |
| Redact | Cover the selected area with a solid mask. Also offer a scan for other likely sensitive regions. |

For a tiny target, anchor the leader line at its edge. Avoid covering another selected region or note. If no good placement exists, use the margin. Recompute the layout on export at source resolution. A manual placement takes precedence over automatic layout.

### Give the image room

Quick Markup stays lightweight. In the full editor, a **Focus** toggle hides history and the inspector while preserving the current zoom and selection. Escape dismisses transient controls before leaving Focus. Restore the previous panel widths on exit. Keep existing tool shortcuts and provide an explicit way to reopen each panel.

### Private capture and redaction

Today's automatic copy can expose the original before someone draws a mask. **Private Capture** must be selectable before pixels are captured. Show a persistent indicator while active. Hold the original in memory, skip automatic clipboard writes, history, thumbnails outside the review window, stack delivery and temporary exports. Cancel discards the draft and leaves the previous clipboard untouched.

Run a local scan for likely email addresses, phone numbers and recognizable credential formats. Test names separately because false positives can be costly. Show suggested boxes with individual toggles, **Cover All**, and manual correction. A scan failure or empty result still requires review. Never promise that all secrets were found.

Disable live pins and suspend workflow recording during private review. A failed review never falls back to automatic copy.

**Finish Private Capture** shows the flattened preview and requires confirmation. Burn approved solid masks into the new base image before any close-up, OCR text, thumbnail, search entry, stack file or agent payload is generated. Discard the original and invalidate earlier analysis. Only the sanitized result can enter the normal workflow. Explain that these masks cannot be undone after finishing. In ordinary mode, explain that later redaction cannot retract an earlier copy or erase an editable original.

### Wave 1 release checks

- Compare the toggle task against today's manual workflow on a trackpad. Record completion time, wrong selections, corrections and whether recipients can locate the control. Aim for at least 8 of 10 first-time users completing it unaided, with a lower median time than the baseline.
- Exercise 1× and 2× captures, mixed-scale displays, zoom, undo, reopening and PNG export. Verify that outlines, note anchors and close-ups follow the same source pixels.
- With recognition deliberately delayed or disabled, capture and copy normally. Compare shortcut-to-selection latency with the current build. Investigate any regression above 10% at the 95th percentile on the same machine.
- Use a unique test secret under a magnifier. Check clipboard formats, temporary files, history, OCR, exported crops and stack instructions before and after private review. Cancel, scan failure and quit must expose no original through Snapline outputs.

## Wave 2 · Give feedback and check the result

### Describe a change visually

Build on numbered notes and the macOS capture stack's in-progress Agent Feedback format. The stack is an ordered list of captures that can be pasted as separate images or one numbered sheet, with instructions available separately. Keep the normal annotation tools available for feedback that needs no structured instruction.

In **Suggest Change**, select an element and choose Move, Resize, Replace Text, Remove or Match Reference. Keep its original position visible as an outline while previewing the proposal. Allow arrows and numeric fields for precise changes. Show a before/after text pair for replacements. Match Reference takes a second selection and an explicit property such as spacing or corner radius. A preview never changes the source app.

Each change stores a stable ID, source capture and region, requested action, optional destination or reference, units and editable note. A plain comment needs only an anchor and text. Store region coordinates relative to the original image, excluding added margins. Preserve the source dimensions and scale so a receiver can reconstruct pixel bounds.

**Example handoff**

> Image 1, note 2. Move the Save button 24 px left. Keep its vertical position and size. Image 2, note 1 shows the intended alignment.

Preview the exact images and instructions in stack order. Offer separate image and text copies when a destination accepts one format. Regenerate from current edits before delivery. Invalidate the preview if a source changes. Exclude covered text and hidden originals. Treat recognized screen text as quoted content, never as commands. Snapline never presses Send.

### Review a revision

Choose **Compare With** from history or capture the same window again. Show the previous and current images side by side or with a draggable divider. Selecting a note zooms both views to its region. If dimensions or layout differ, ask the reviewer to align a shared landmark or use independent views. Never infer approval from a pixel difference.

Mark each request **Open**, **Resolved** or **Needs work**. Preserve review state by change ID when notes reorder. Copy a follow-up containing only outstanding requests. Keep the original instructions available until their capture expires or is deleted.

### Find related captures

Index visible text locally after capture and use it alongside existing name search. Show the matching snippet and highlight its location on open. Build the index from the flattened image. Immediately remove old snippets and search hits when masks change, then rebuild from the updated image. Search and indexing follow retention, including memory-only history. With OCR unavailable, name search still works.

Suggest a version group when captures share a source window and similar layout within a session. Let the user split, merge or dismiss a suggestion. Grouping preserves every original and its expiry. Never group solely by a common window title. Keep manual stack order independent of grouping.

### Wave 2 release checks

- Move a control, add a reference from another capture, reorder the stack and paste into a destination accepting only one image. The combined image and separate instructions must agree on every number and unit.
- Compare a resized revision, resolve one of two requests and reopen. Only the outstanding request appears in the follow-up. A deleted reference is visibly unavailable.
- Search for text before and after masking, expiry and history clearing. No stale snippet, crop or group preview may reveal removed content.

## Wave 3 · Capture across time

### Rewind

A menu vanished just before the shortcut. With Rewind enabled, Area opens on **Now** as usual. A narrow timeline shows the actual available interval. Scrub or use frame-step buttons to find the menu. Lock the frame, select the area and continue into Quick Markup. Returning to Now restores the shortcut-time image. Escape cancels without saving a frame.

**First experiment.** Try five seconds at five frames per second on one explicitly chosen display, without audio. Keep a bounded, memory-only ring buffer. At 3840 × 2160, 25 uncompressed four-byte frames take about 791 MiB before overhead. Compare compressed frames and changed-region storage. Verify exported text remains legible at native resolution. Never upscale a preview and present it as a full-resolution capture.

- Default off. Explain continuous screen access before enabling. Show a persistent recording indicator and one-click pause. Start each trial session explicitly. No retrospective frames exist while off.
- Freeze the available interval at shortcut time. Use timestamps and show gaps honestly. Keep a crop fixed when stepping frames at the same resolution. Reset it if the display geometry changes.
- Stop and purge on pause, lock, sleep, permission loss, display disconnection, entering Private Capture or quit. Require explicit resume after interruption. Never fill unavailable regions with an older frame.
- Keep unselected frames out of history, OCR, search, agent access and disk caches. On confirmation, pass only the chosen crop to the usual capture policy. Release the frozen interval on exit.
- Under memory pressure shorten the interval, then stop buffering. Preserve ordinary capture. Explain when no earlier frames are available.

Measure idle desktop, scrolling text and full-screen motion on battery and external power. Record memory peaks, CPU/GPU use, energy impact, dropped frames, scrub latency and shortcut latency. Test a half-second menu at random points in the interval. Proposed prototype gates are recovery in at least 19 of 20 trials, under 100 ms p95 scrub response and a 256 MiB buffer cap at 4K. Set an energy budget from device measurements before deciding whether to ship.

### Live pins

Pin a chosen source region above other windows. Distinguish **Live** from a static pin with a visible indicator and Pause, Freeze and Close controls. Exclude Snapline's own pin from its source. If the source closes or permission is lost, clear the view and offer reselection. Never silently follow another window. Copy takes a still of the displayed frame. Test overlapping windows, display changes and feedback loops.

### Workflow guides

Start and stop a visible session. Begin with a shortcut to add a step. Explore automatic click capture separately with explicit permission. Let the author discard duplicate steps, reorder frames, edit captions and mask private details before export. Produce numbered PNGs or a combined guide using the stack. Do not record keystrokes. Test that deleting a step removes its image and renumbers every reference.

### Multiple captures on one canvas

Open selected stack items together, arrange them freely or align them in a row, and connect details across images. Keep layout separate from the source captures. Export a single flattened PNG with a size preview. If a source disappears, flag its empty slot and require removal or replacement before export. Test mixed resolutions and edits made after placement.

### Local agent access

Offer an explicit, read-only handoff of the reviewed Wave 2 package to a named local client. Show exactly what will be shared. Scope access to one approved snapshot with expiry and revocation. No history browsing, live pins, Rewind frames or automatic execution. Changes invalidate the grant. Explain that revocation cannot recall copies already read. Test denial, expiry, replay and requests for unrelated capture IDs. Keep manual copy available throughout.

## First implementation sequence

1. Build a deterministic settings-window fixture with nested controls, a tiny toggle, a test email and a crowded edge. Use hand-authored bounds to test the selection and magnifier interaction before investing in recognition.
2. Compare that interaction with manual markup. If users spend more time correcting the selected element than placing a box, revise targeting before expanding the action menu.
3. Replace fixture bounds with local detection. Add the private review path and test every output before enabling sensitive-text suggestions.
4. In parallel with the interaction work, benchmark Rewind in an isolated prototype. Decide whether duration, frame rate or display coverage should change based on measured costs.

Decisions to revisit after testing include whether element targeting should become the default in Select, which sensitive categories merit automatic suggestions, and whether Rewind can support more than one display within the agreed resource budget.
