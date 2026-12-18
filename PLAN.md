# Snapline product plan

Help someone capture a screen, point to a detail and share a clear explanation without losing their place. Keep ordinary capture fast. Let the screenshot carry the visual weight.

Checked items are implemented in the macOS working tree. Live desktop validation is tracked separately below.

## First release · simplify and protect

- [x] Group related tools, preserve keyboard access, and show controls relevant to the selection. Give solid redaction its own action.
- [x] Defer Quick Markup clipboard writes until finish. Protect newer clipboard contents and use flattened output for OCR.
- [x] Add a private area capture with isolated draft, visible review, explicit copy and discard. Keep original pixels out of normal history and sharing paths.
- [x] Make history show edited thumbnails, group by day, search notes and remove unexported warnings.
- [x] Simplify the empty state, shortcut defaults and settings. Retire unrelated menu bar management from normal use.
- [x] Keep an expiring recovery option for a paste request. Allow direct reordering and preview the output.

## Second release · precise explanations

- [x] Make element actions readable and correctable, including region copy and local text recognition.
- [x] Add editor zoom, pan and focus controls.
- [x] Support independent magnifier positioning, zoom and a linked numbered note.
- [ ] Extend the margin for crowded images and evaluate captions directly attached to callouts.
- [ ] Test intelligent targeting within Select against explicit Find Element before changing the default.
- [x] Link hover between anchors and rows. Add crop undo, mark duplication and nudging.
- [x] Snap eligible marks to edges and centers with temporary guides and Command bypass. Keep masking and private capture precise.
- [ ] Test long-note layouts and guide behavior with a trackpad on mixed-density displays.
- [ ] Test optional sensitive-text suggestions only after validating the private path.

## Roadmap · from a screenshot to a verified change

The first milestone is a complete handoff. Move Save 24 pt left, copy the before/after comparison, and inspect a revision that moved it only 16 pt. A recipient should understand the missing 8 pt without opening Snapline. Keep a plain screenshot as quick as it is today.

| Order | Deliverable | Ready when |
| --- | --- | --- |
| 1 | Editable proposal and before/after | Move one control on a plain panel, undo, reopen and export a labeled comparison with masks intact. |
| 2 | Feedback package | Copy the same change to a person or agent with consistent images, units, details and wording. Measure warm and cold latency. |
| 3 | Revision review | Recapture the panel, show the measured shortfall and copy only outstanding requests. Prove ambiguous matches remain reviewable. |
| 4 | Richer editing | Add text replacement, resize, removal, reference matching and improved reconstruction one at a time. Each operation must survive the full handoff and review loop. |

The order reflects dependencies, with no calendar estimates. The detailed plans define proposed targets, test workloads and reasons to hold a feature back.

- [Editable screenshots, before/after, fast feedback and revision review](docs/visual-feedback.md)
- [Workflow guides and live pins](docs/guides.md)

### First macOS implementation

The working tree includes editable rectangle proposals, a masked single-change comparison PNG, pre-encoding after edits, exact-patch Move evidence and per-revision decisions. Synthetic tests cover an 8 pt shortfall at both scales, ambiguity, undo, persistence and mask conflicts. The current comparison uses a fitted font and simple background sampling. Cross-app latency, real revision alignment and multi-change comparisons remain open.

### First implementation checklist

- [ ] Create Original, Proposed and Revision fixtures at 1× and 2× with Save, a duplicate label, a masked email and a known 8 pt shortfall.
- [ ] Extend the existing feedback mark with a typed Move and stable source and destination geometry. Test old history, undo and reopening.
- [ ] Render the masked comparison, add hold-to-peek and copy a single labeled PNG. Reuse this renderer for the divider and changes-only view.
- [ ] Generate the matching instructions and close-ups from the same version. Test immediate copy after a drag, cancellation and stale results.
- [ ] Connect the existing two-capture reviewer to the shared version. Measure the fixture delta and save a manual decision per revision.
- [ ] Run the example with real senders and recipients before expanding the tool palette. Record completion time, clarification requests and incorrect matches.

### Supporting work

- [ ] Validate the working-tree OCR search, source filters, favorites and alignment on real captures. Verify redaction, expiry and deletion invalidation. Test manual review and close-ups against the [feedback prototype](prototypes/agent-feedback.html).
- [ ] Bring validated workflows to Windows with native controls. Share geometry, numbering, privacy and expected-output fixtures. Test mixed DPI, missing OCR, keyboard-only use and clipboard compatibility.
- [ ] Keep direct agent access and the freeform multi-image canvas deferred until manual packages work reliably. Their scope and safeguards remain in the [product spec](SPEC.md).

## Release checks

- Compare area capture and one-arrow copy timing with the prior build. Investigate p95 regressions over 10%.
- Have ten first-time users explain a tiny toggle. Target eight unaided completions and a faster median than manual drawing.
- Check keyboard focus, VoiceOver, reduced motion, narrow windows and mixed-density displays.
- Exercise private capture with a unique secret under a magnifier. Check discard, quit, OCR, clipboard, history, temporary exports and stack delivery.
- Paste four captures into destinations accepting one or multiple images. Confirm recovery after partial delivery and purge after deletion.
- [x] Run the built-in checks and render the workspace, gallery, element picker, private markup, stack, instruction editor, feedback preview and revision comparison with synthetic images. Use the offscreen check in the README.
- [ ] Validate the above live desktop and cross-app scenarios in a dedicated session.
