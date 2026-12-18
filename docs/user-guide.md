# Snapline for Mac

[Shortcuts](#keyboard-shortcuts) &nbsp; [Capture](#take-a-screenshot) &nbsp; [Markup](#mark-up-and-share) &nbsp; [Share by link](#upload-to-link) &nbsp; [Search](#find-a-capture) &nbsp; [Suggestions](#suggest-a-change) &nbsp; [Compare](#compare-revisions) &nbsp; [Stacks](#paste-several-captures) &nbsp; [Privacy](#privacy-and-history)

[Install Snapline](../RELEASE_NOTES.md#install), open it and look for the viewfinder in the menu bar. Closing the editor leaves Snapline running. Choose **Open Snapline** to bring it back or **Quit Snapline** to exit.

If macOS asks for Screen Recording access, allow Snapline in **System Settings → Privacy & Security → Screen Recording**. Quit and reopen Snapline, then try the shortcut again.

## Keyboard shortcuts

| Capture | Default shortcut | Result |
| --- | --- | --- |
| Area | ⇧⌘2 | Drag to select a region. Release to open Quick Markup. |
| Window | ⌥⇧⌘3 | Pick a window to open it in Quick Markup. |
| Screen | ⌥⇧⌘4 | Capture the main display and show a floating thumbnail. |

These defaults apply to new installations. Updates keep your saved capture and stack shortcuts. Change a shortcut in **Settings → Shortcuts** if another app already uses it. You can also assign shortcuts for private capture and stack actions. Select an optional shortcut and press Delete to release it.

| Keys | Markup tools and actions |
| --- | --- |
| V, E | Select, find element |
| A, L | Arrow, line |
| R, O, F | Rectangle, ellipse, filled rectangle |
| D, H, S | Draw, highlighter, spotlight |
| T, N | Text, numbered note |
| B, P, X | Blur, pixelate, redact |
| ⌘Z, ⇧⌘Z | Undo, redo |
| ⌘D | Duplicate the selected mark |
| ⌘0, ⌘1 | Fit to the editor, zoom to 100% |
| Return | Finish a note. Outside a text field in Quick Markup, copy and close. |
| ⇧Return | Add a line in a note. Outside a text field in Quick Markup, add to the stack and close. |

## Take a screenshot

Each capture mode has its own timer, pointer, clipboard and destination settings. For sensitive material, choose [Capture Private Area](#privacy-and-history) before you start.

On macOS 14 and later, Area freezes all displays and snaps to window edges. Hold Command for free placement, Space to move the selection, Shift for a square or Option to draw from the center. Escape cancels. On macOS 13, or if Snapline can’t freeze the display, ordinary area capture uses the system crosshair.

With **Quick Markup**, release the mouse to start editing. Drag a grip outside an edge or corner to resize the crop. Expanding it reveals more of the frozen screen. Marks stay anchored to the same pixels. You can undo and redo crop changes while Quick Markup is open. The surrounding screen is available only during that session.

For other Area destinations, adjust the box before capture. Click inside or press Return to confirm. Hold Control as you release the mouse to skip adjustment.

## Mark up and share

### Numbered notes

To try the example yourself, save the [original Pine Lake screenshot](../shots/pine-lake-original.png?raw=1). Choose **Open Image** from Snapline’s menu bar and select the PNG.

New captures and imports start with **Numbered Note**. To switch back to it, press **N**. Click a detail and type in the column beside the image.

- Use Tab and Shift-Tab to move between notes. Shift-Return adds a line, Return finishes and Escape cancels the edit.
- Click a marker or its note to edit it. Hover over either to highlight the pair.
- Press Return after finishing the last note to copy and close Quick Markup. The PNG includes every marker and only the notes you filled in.

Here’s the PNG from the [Quick Markup example](../README.md). The recipient can read the feedback in any image viewer.

![Pine Lake with three requests in the margin. Add the difficulty below the trail name, mark the cabin as a water stop and rename Start to Start hike.](../shots/pine-lake.png)

Change the starting tool in **Settings → General → Default Tool**. Private Area always starts with Redact.

### Edit marks

The chevrons in the dock reveal related tools. Press **V** and select a mark to change its style. Drag it to move it, drag a handle to resize it or press Delete to remove it. Nudge with the arrow keys and hold Shift for larger steps. Click selected text again to edit it.

Edges and centers snap together as you draw or adjust supported marks. Hold Command for free placement. Guides stay out of exports. Masks, filled rectangles, blur, pixelation, freehand strokes, magnifier sources and private captures use manual placement.

In the editor, pinch to zoom and scroll to pan. Click the diagonal arrows to hide both side panels. Escape clears selections, then exits Focus. The sidebar starts hidden. Click the sidebar button in the toolbar to show it.

### Copy, save or keep editing

- In Quick Markup, press Return to copy and close. Escape clears a selection first, then finishes according to the automatic copy setting. The More menu offers **Save**, **Open in Editor** and **Keep in History Without Copying**.
- Drag a thumbnail into another app, save a PNG or select several images in **All Captures** to export together.
- Pin a capture above other windows to keep it in sight while you work. Choose **Copy Text** to recognize text on your Mac.

### Upload to Link

This experiment is available in the [macOS source build](../README.md#run-from-source). Snapline starts disconnected. Connecting adds **Upload to Link** to Quick Markup’s **More** menu and the editor’s **Image** inspector. Ordinary captures, Copy, Save and stacks stay local. Private drafts have no upload action.

#### Connect your own project

1. In **Settings → Sharing**, open Supabase and create a dedicated project in a **Free** organization. Check the [free plan limits](https://supabase.com/pricing) first. Use a fresh project so existing Storage policies can’t grant access to your screenshots.
2. Open the project dashboard and copy the URL from your browser’s address bar. In Snapline, click **Paste**. You can also enter the project URL (`https://<project-id>.supabase.co`) or the 20-character project ID. Snapline only needs the ID. Keep account tokens and API keys out of this field.
3. Click **Copy Function Code**, then **Open Edge Functions**. In the [Supabase editor](https://supabase.com/docs/guides/functions/quickstart-dashboard), choose **Deploy a new function → Via Editor**. Replace the sample code with the contents of your clipboard. Name the function `snapline-upload` and deploy it.
4. Open that function’s settings, turn off **Verify JWT** for this function only and save. The function checks a random upload key generated on this Mac. The key stays in macOS Keychain. The function code contains its SHA-256 hash.
5. In Snapline, click **Connect**. This sends a verification request without an image. When you see **Manage Files** and **Disconnect**, the project is connected. If verification fails, check the project ID, function name and JWT setting.

One project pairs with one Mac at a time. Deploying code copied from another Mac replaces the previous Mac’s upload access. To update the function, disconnect, copy the new code on the same Mac, redeploy it to the existing function and reconnect. Supabase Free may pause inactive projects. Restore a paused project in the dashboard before trying again.

#### Share a PNG

Choose **Upload to Link**, check the preview and destination, then click **Upload & Copy Link**. Snapline sends the flattened PNG shown in the preview, including visible notes and redactions. The editable original, history, file name and recognized text stay on your Mac. If you copy something else during the upload, Snapline offers **Copy Link** to let you decide when to replace the clipboard.

**Anyone with the signed link can view or save the PNG for 24 hours.** A recipient can keep downloaded copies. Later edits to your capture won’t change the shared PNG.

#### Manage uploads

The first upload creates a private `snapline-links` bucket. Keep it private. The experiment accepts PNGs up to 6 MB and checks for a limit of 150 files before each upload. Downloads count toward the project’s bandwidth allowance.

Link expiry and file deletion happen separately. Each upload removes Snapline PNGs older than 25 hours. If you stop uploading, files remain in Storage. To remove an image sooner, choose **Settings → Sharing → Manage Files**, then open **snapline-links → v1**. The filename matches the last part of the link before `?token=`.

**Disconnect** hides the upload actions and leaves the key in Keychain so you can reconnect by entering the same project ID. Disconnecting or clearing local history leaves remote files and existing links intact. To retire the experiment, delete the files and the `snapline-upload` function in your Supabase dashboard.

## Find an element

In Quick Markup or the editor, press **E** and point at a control or text. Snapline looks for visible edges and text locally. Click to lock the highlighted region. Drag a box if recognition misses.

Use Tab or Shift-Tab to cycle nested targets. The arrow keys move between targets and Return locks the preview. Drag the corners to refine the selection. Escape unlocks it.

| Key | Action on a locked region |
| --- | --- |
| R, N, S | Outline, add a note, spotlight |
| M, G | Magnify, magnify with a note |
| X | Redact |
| C, Y | Copy the region, copy recognized text |

**Magnify** links a close-up to the region. Use Select to move the close-up independently or resize its source. Adjust magnification and reset its position in the style controls. If the region is too large, select a smaller detail.

Redact covers the detail in the close-up too. Ordinary captures keep the original in history.

## Find a capture

Open **All Captures** to browse images by day. Search names and numbered notes, filter by Annotated or click the star to mark a favorite. The app filter uses the active app when capture started, which can differ from the window you picked. Older captures may have no app information.

Type two or more characters to search text inside screenshots. Snapline checks one image at a time on your Mac, starting with recent captures. Matches appear as recognition finishes. Open a match to briefly highlight the text.

Recognition results stay in memory until the image changes or leaves history. Search treats blur and pixelation as solid masks and skips private drafts.

## Suggest a change

Select an arrow or outline and choose **Suggest Change** in the inspector or Quick Markup’s More menu. You can also lock a region with **E** and choose **More → Suggest Change**.

Write an instruction or let an arrow describe movement from its tail to its tip in logical points. Ordinary arrows have no instruction until you opt in. Saving a suggestion on a new region adds an outline. Cancelling leaves the image untouched.

### Preview a change

To try the third note in the [Pine Lake example](#numbered-notes), press **E** and drag a box around **Start**. Leave room for a longer label inside the button. Choose **More → Suggest Change → Replace Text**, type “Start hike” and choose **Copy Comparison**.

![The original button says Start. Snapline previews Start hike on the same button and adds the instruction beneath the two screenshots.](../shots/pine-lake-comparison.png)

To move a control, select the whole control with a little plain background around it. Choose **Move**, then drag in the preview or enter horizontal and vertical offsets in points. **Resize** and **Remove** also offer previews.

Previews are approximate. Uneven backgrounds get an outline. Snapline fits replacement text in the system font and scales the selected pixels for resizing. Use After, Slider, Pair or Changes to inspect the proposal. Hold Space outside a text field to peek at the original.

- **Copy Comparison** copies a labeled PNG with your instruction once preparation finishes. It shows a single change with privacy effects applied and leaves out unrelated marks. Review both panels before sharing.
- **Save Instruction** keeps the request on the mark in ordinary history for later editing and Agent Feedback. A regular PNG shows the annotated capture and omits the attached instruction.

## Compare revisions

Select two images in **All Captures** and choose **Compare**. The older capture starts on the left and holds the requests. Swap sides if needed and zoom each image independently.

For Move requests, Snapline looks for a unique, pixel-identical patch at the same scale and reports its displacement in points. Check the result yourself, especially if the whole window moved. A changed appearance or ambiguous match needs manual review.

Mark numbered notes and instructions as **Open**, **Needs work** or **Resolved**. Snapline saves decisions per revision and resets them when the original mark changes. **Copy Outstanding** includes unfinished requests and any measured movement.

## Paste several captures

In Quick Markup, finish editing any note and press **⇧Return** to add the image to the stack and close. You can also select images in **All Captures** and choose **Add to Stack**.

1. Focus a chat composer or another destination.
2. Choose **Paste Capture Stack** from the menu bar to use the current stack, or **Choose Recent Captures** to open the picker.
3. In the picker, click thumbnails in the order you want. Switch to **Stack** to reorder or remove them. Check **Preview** and press Return to use the selection.

Choose a format that works with the destination.

- **Separate Images** puts each flattened PNG on its own clipboard item. Some apps accept only the first image.
- **Combined Image** creates one numbered contact sheet.
- **Agent Feedback** adds instructions for each image, including numbered notes, in a second paste if the same field stays focused. Snapline never presses Send.

Automatic paste requires Accessibility access. Check **Settings → General**. Without access, Snapline copies the images for you to paste with ⌘V. Stack pasting creates temporary flattened PNGs for apps that accept file URLs. Keep Snapline open until the destination reads them.

### Send instructions with screenshots

Choose **Preview Agent Feedback** to add the current image to the stack and inspect the text and attachment order together. Existing entries stay in order. Up to 24 optional close-ups follow the main images and use their flattened, marked pixels.

For manual pasting, copy and paste the images first. Then use **Copy Stack Instructions** from the menu bar or copy the text from the preview. If an automatic paste sent only the images and the stack is empty, choose **Copy Last Instructions**.

### Recover a partial paste

After requesting a paste, Snapline clears the selection and keeps the format. If the destination accepts only part of the stack, choose **Restore Last Stack** within ten minutes while the stack is empty.

Recovery keeps references and instructions in memory. Clearing the stack, quitting or deleting a referenced capture removes recovery. Clearing the stack leaves history intact. Copying alone leaves the selection available for manual paste. It uses the latest edits, and deleting a capture also removes it from the stack.

## Privacy and history

### Capture private material

On macOS 14 or later, choose **Capture Private Area** from the menu bar **before taking the shot**. This opens an isolated draft with Redact selected. Review the flattened image and confirm **Copy Image**, or discard the draft. Check the masks yourself. Blur and pixelation can leave information readable.

Private drafts have no automatic copy, history entry, stack delivery or temporary file export. If the in-memory picker is unavailable, the private capture stops.

### Ordinary captures

**Automatic copy is on by default.** Quick Markup waits until you finish, including when you resize a crop. Copy Region and Copy Text use the flattened result and suppress an automatic replacement on dismissal. Other destinations can copy the original immediately. Later edits cannot recall previous copies.

PNG exports flatten the annotations. Snapline keeps the **original** and editable marks separately in `~/Library/Application Support/Snapline/History` for seven days by default.

In **Settings → General → Capture History**, check the capture count and disk space used by originals, thumbnails and annotations. Choose 24 Hours, 3 Days, 7 Days, 30 Days, Forever or Until Quit.

- Shortening retention removes expired captures, including favorites, after confirmation.
- **Until Quit** clears existing history and keeps new captures in memory until you quit.
- Clearing history leaves exported files and clipboard contents alone.
