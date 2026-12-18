# Edit a screenshot, share the change, check the result

Proposed macOS implementation plan. The [roadmap](../PLAN.md) tracks delivery. The [product spec](../SPEC.md) describes the broader capture experience.

## The first complete example

Capture a settings panel at 2×. Select Save, choose Suggest Change, drag it 24 pt left and type “Align with the field above.” Hold Space to check the original. Copy one image showing both states and the request. The recipient can act on it without installing Snapline.

Later, capture the updated panel. Snapline finds Save 16 pt left of its original location. The reviewer sees “Moved 16 pt left. Requested 24 pt. Still 8 pt to go.” They choose Needs work and copy that one follow-up. A second revision lands correctly. The reviewer resolves it.

Build this loop with a solid background and a single control before tackling arbitrary image reconstruction. Use the same example as a regression fixture across the editor, clipboard and reviewer.

## What we can reuse

| Working-tree implementation | Next change |
| --- | --- |
| [Element picker](../Sources/Snapline/ElementPicker.swift) and [detection](../Sources/Snapline/ElementDetection.swift) | Keep the locked bounds as a correctable source for an edit. |
| [Feedback editor](../Sources/Snapline/FeedbackEditor.swift) and [instructions](../Sources/Snapline/AgentFeedback.swift) | Extend free text and opt-in arrow suggestions with typed operations. Keep existing comments readable. |
| [Alignment](../Sources/Snapline/Alignment.swift) and [viewport](../Sources/Snapline/EditorViewport.swift) | Reuse snapping and zoom transforms for moving a selection and inspecting both states. |
| [Stack output](../Sources/Snapline/StackOutput.swift) and [paste](../Sources/Snapline/StackPaste.swift) | Produce all formats from one reviewed revision of the edits. |
| [Gallery review](../Sources/Snapline/GalleryReview.swift) | Extend two-image review, per-mark decisions and Copy Outstanding with linked views and revision-specific evidence. |

These are code observations. Cross-app behavior and timings need live validation.

## 1. Preserve intent and source geometry

- [ ] Add a versioned optional proposal to a history entry. Store an ordered list of changes. Each has a stable UUID, source shot ID, associated mark ID if any, operation, original bounds, destination or reference, authored note and rendering choices. Display numbers follow visible order. Duplicating creates new IDs. Reordering preserves IDs.
- [ ] Keep source pixels immutable. Use normalized top-left bounds relative to the captured image, excluding notes, added margins and compositor padding. Record pixel dimensions and logical size. Convert edges to pixels once at render time, rounding outwards for masks. For a 2× image, 24 pt equals 48 source pixels. Omit points when scale is unknown.
- [ ] Keep placement relative to the original target when editing a move. A second drag updates its destination. Group multiple operations on the same target in order. Flag overlapping source selections for correction before committing a destructive-looking preview. Never sample a previous preview as the original.
- [ ] Commit one undo step per drag, text replacement or grouped action. Undo restores the previous render and instructions together. Cancel abandons only the current draft. Reopen reconstructs the proposal without rerunning recognition. Preserve the last confirmed appearance if a local font or model becomes unavailable, subject to history retention.
- [ ] Decode older shots without proposals as normal captures. Preserve existing free-text instructions and review decisions. Offer explicit conversion of a numbered note into a request. Do not turn ordinary arrows into moves. Show unsupported future operations as read-only and avoid overwriting them.

**Proof.** Round-trip an old history fixture, a new one and a memory-only session. Drag, undo, redo, duplicate, reorder and reopen at 1× and 2×. Check source bytes, IDs, destination bounds and copied wording at every step.

## 2. Make editing feel direct

Start in the full editor. In Quick Markup, offer Open in Editor with the locked target intact. Keep the existing capture and copy shortcuts. All edits affect the screenshot only.

| Action | Interaction | Preview and fallback |
| --- | --- | --- |
| Select and inspect | Point at a button, label, icon or parent container. Tab cycles nested candidates. Drag to correct bounds. Hold Option in the editor or choose Inspect. | Show dimensions, sampled color, distances to a second target and inferred type size. Label estimates and units. Allow a manual region with recognition off. |
| Move | Drag a lifted selection with a faint source outline. Arrow keys move one logical unit, Shift moves ten. Offer numeric offsets and alignment guides. | Rebuild the old location, preserve the control at native resolution and show the delta. Warn when the destination clips the crop. |
| Resize | Drag handles or enter width and height. Offer an aspect lock. | For simple controls, preserve corner radii and re-center the label. For complex content, offer a dimensioned outline instead of stretching text. |
| Replace text | Double-click a detected label inside Suggest Change. Confirm recognized text and edit inline. | Estimate font, weight, color and baseline locally. Allow correction. Flag overflow and missing glyphs. Offer wrap, expand or a text-only request. |
| Remove | Select Remove and inspect the exposed area at 100%. | Fill only when the result is credible. Otherwise show a removal outline and written request. |
| Match reference | Choose a second region, including one in another capture. Pick a property such as gap, color or radius. | Show both measurements and the proposed value. Ask for units if scales differ. If the reference disappears, require replacement or conversion to an explicit value. |
| Explain | Add a note or magnifier to the selected target. | Try placements around the edges, avoiding targets, masks and earlier notes. Extend the margin when crowded. Preserve manual placements and link hover in both directions. |

### Reconstruction sequence

1. Sample a narrow border outside the selection. Start with uniform fills on opaque panels. Preserve a small alpha edge for rounded controls. Offer manual bounds and a background color picker.
2. Add smooth gradients, repeated separators and shadows. Test nested controls, selected rows, translucent panels and dark mode. Reject fills that break visible edges or overwrite a neighbor.
3. Evaluate on-device segmentation and inpainting against the simple renderer on held-out screenshots. Keep generated content inside the approved region. Mark uncertain results as approximations and offer an outline. Never invent actionable text behind a removed control.
4. Test short and long replacements, proportional and monospaced fonts, right-to-left labels, emoji and missing fonts. Keep original and replacement strings separately reviewable. The user can correct OCR before it becomes part of a request.

**Proof.** On a fixture with known empty backgrounds, compare the reconstructed patch against the clean panel. Check that pixels outside approved change regions remain identical before drawing annotations. Have ten new users move a button and change a label. Aim for eight unaided completions. Separately time the stretch demo of rearranging navigation and replacing three labels in 15 seconds.

## 3. Make before and after the default for proposals

Use three explicit roles. **Original** is the captured state with privacy masks applied. **Proposed** is the rendered edit. **Revision** is a separately captured implementation. Default to Original ↔ Proposed while editing and Proposed ↔ Revision while checking work. Allow Original ↔ Revision to explain the actual change.

- [ ] **Hold Space** reveals the masked original at identical zoom and pan. Restore on key-up, focus loss or cancellation. Ignore while typing, dragging a crop or using an existing Space gesture. Include a persistent toggle for keyboard and assistive access.
- [ ] **Divider** reveals either aligned image under a draggable split. Support arrow keys, a percentage value and reset to center. Hide it when alignment is unreliable.
- [ ] **Side by side** links zoom and pan. Selecting a request frames both old and new bounds with context. Allow independent views when layouts diverge. Swapping sides must preserve the identity of the request owner.
- [ ] **Changes only** uses the recorded source and destination for proposals. Dim unrelated content, draw outlines and label each delta. For real revisions, distinguish measured differences from authored requests. Provide shapes and text alongside color.
- [ ] **Copy Comparison** produces a single flattened PNG with labeled panels, matching scale, numbered anchors and one shared notes margin. Stack vertically when a horizontal pair makes labels unreadable. Offer a tight context crop for tiny edits, show output dimensions and preview exactly what will be copied. Preserve ordinary Copy Image for a single capture.

**Proof.** Export one change, twelve crowded changes and a long localized note at narrow and wide sizes. Check legibility in a chat preview and at full size. Ask recipients to identify the intended change without verbal guidance. Target nine correct interpretations in ten trials.

## 4. Prepare the handoff while the user edits

Build a single immutable export snapshot from ordered capture IDs, content versions, mask versions, included requests, reference versions, scale and output settings. Derive image numbering, crops and wording together. A change to any input invalidates affected outputs. Discard stale asynchronous results even if they finish last.

| Delivery | Contents |
| --- | --- |
| Chat | One comparison PNG and optional plain text. No external viewer required. |
| Agent Feedback | Reviewed Original and Proposed panels, numbered requests, source dimensions, units, target rectangles, deltas and optional contextual crops. Keep primary images first and append details in request order. |
| Manual | Copy Image, Copy Instructions and Save PNG independently. Show the same numbering in every representation. |
| Structured export, later | Optional versioned JSON with IDs, roles, units, geometry, requested values, approved notes and relative image names. Exclude local paths, private metadata and hidden OCR. |

A generated request might read “Image 1, request 2. Move Save 24 pt left (48 px at 2×). Keep its size and vertical position. Align with the field above. See detail 3.” Keep user notes distinct from measured values. Warn when an edited instruction conflicts with a measured delta. Treat screen text as quoted data. Optional local rewriting requires review and never blocks copying.

### Latency contract

Proposed p95 targets for one warm 2× capture up to 3840 × 2160 with three changes and three details. These are unmeasured. Measure stages independently and the full interaction separately.

| Measurement | Target |
| --- | ---: |
| Record geometry after input | <1 ms |
| Update deterministic instructions | <10 ms |
| Crop details from a ready composite | <30 ms |
| Compose comparison from ready layers | <100 ms |
| Copy command to complete, readable clipboard payload | <200 ms |

- [ ] Update geometry synchronously. Coalesce expensive work during a drag. Render dirty regions from immutable pixel buffers off the main thread. Precompute final crops and encode on commit. Keep a bounded memory cache and discard it under pressure.
- [ ] At copy time, validate the snapshot and clipboard ownership again. If cold, show Preparing with Cancel and leave the clipboard intact until ready. Never paste an earlier version. If focus changes between image and text, stop and offer manual copy. Never press Send.
- [ ] Keep the existing 24-detail ceiling initially. When exceeded or a crop fails, offer a preview without details and regenerate all references. Provide a combined image for single-image destinations. Keep recovery subject to deletion, expiry and mask changes.
- [ ] Run 100 copies per workload in release builds on a baseline and a recent Mac. Report p50, p95, peak memory and failure counts for warm, cold, immediate-after-drag, four 5K captures and the detail limit. Include PNG encoding and pasteboard readback. Measure destination paste separately. Test Codex, a chat app and a plain-text field with automatic paste enabled and disabled.

**Decision.** Only describe copy as instant for workloads meeting the measured target. If a heavy package misses, keep the full option and offer a smaller comparison explicitly. Never silently omit a request.

## 5. Check the implementation

- [ ] On handoff, retain the approved request values and proposal version within the source's retention policy. Later edits create a new version. Review the version actually shared. For memory-only history, explain that closing Snapline ends the review session.
- [ ] Offer Capture Revision and Compare With from history. Suggest related captures using session, source window and layout similarity. Require confirmation, allow split or dismissal and keep manual selection. Never group by title alone.
- [ ] Align using stable landmarks outside edited areas. Normalize display scale, then estimate translation and scale. Show two corresponding landmarks for manual correction. If the layout reflows or anchors disagree, switch to independent views and manual review.
- [ ] Match targets using surrounding labels, parent bounds, repeated neighbors and appearance. Search near the expected destination and check the old location too. A missing target alone cannot prove removal. Repeated Save buttons, hidden controls or clipped regions require review.
- [ ] Compare position and dimensions in consistent units. Start with a tolerance of one logical point for exact geometry when scale is known, or one pixel otherwise. Show the actual difference. For text, compare confirmed content with OCR and surface uncertainty. Leave subjective requests to the reviewer.
- [ ] Group residual differences outside requested regions. Allow exclusions for clocks, cursors or animated content, with a way to reveal ignored areas. Never count unexplained motion as completed work.

Keep evidence separate from decisions. The machine may suggest **Matched**, **Partial**, **Unchanged** or **Uncertain**. Only the reviewer chooses **Open**, **Needs work** or **Resolved**. Persist evidence and decisions by request ID, proposal version and revision ID. Show prior decisions when a new revision arrives. A changed request reopens for review. Preserve legacy decisions as prior context without attributing them to an unknown revision.

| Request | Observed | Suggested evidence |
| --- | --- | --- |
| Move Save 24 pt left | 24 pt left, same size | Matched |
| Increase padding from 8 to 16 pt | 12 pt | Partial, 4 pt short |
| Remove heading | Same heading still visible | Unchanged |
| Make this feel calmer | Different spacing | Uncertain, inspect manually |

Copy Outstanding includes only unresolved requests, with approved observations and optional paired crops. Disable it when none remain. Deleting a revision removes its evidence. Deleting a source removes dependent snapshots and marks unavailable references. Never extend retention implicitly.

**Proof.** Build labeled pairs for exact, partial, unchanged, wrong-target, rescaled, reflowed and obscured changes. Include multiple revisions and swapped sides. Record precision and coverage separately. Target at least 98% precision for Matched across 200 held-out examples, report how often the system abstains and block automatic suggestions for unreliable operation types. Manual review remains available.

## Privacy and release checks across every step

1. Apply solid masks before sampling, reconstruction, magnification, OCR, diffing and export. Carry masks through moves and scaling. Suppress affected text and derived instructions. Require review of both panels if the same sensitive detail may occur elsewhere. A separate revision needs its own masks.
2. Offer local suggestions for emails, phone numbers and recognizable token formats. Let the user correct, reject or cover all suggestions. A failed scan still requires visual review. Never promise comprehensive detection.
3. Keep Private Capture isolated, with explicit flattened copy or discard. Do not retain a private original for comparison. A later proposal can start from an explicitly imported sanitized image. Explain that ordinary history retains originals and that copies already shared cannot be recalled.
4. Seed unique secrets in text, title, source and destination. Mask during rendering, undo, expire and delete. Inspect every clipboard flavor, temporary PNG, thumbnail, snippet, comparison, detail and recovery path. Invalidate cached work immediately. Verify that private drafts leave no history or temporary exports.
5. Exercise keyboard-only navigation, VoiceOver, increased contrast, reduced motion and a narrow editor. Compare plain capture and one-arrow copy against the previous release. Investigate p95 regressions above 10% before rollout.
