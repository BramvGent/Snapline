<h1 align="center">
  <img src="shots/snapline.png" width="48" align="absmiddle" alt="Viewfinder icon">
  Snapline
</h1>

<p align="center">
  Take a screenshot, add numbered notes in the margin and share one PNG.
</p>

<p align="center">
  <a href="https://github.com/BramvGent/Snapline/releases/download/v0.1.0/Snapline-0.1.0-macOS-universal.dmg"><img src="shots/download-macos.svg" alt="Download for macOS (Universal DMG)"></a>
  <br>
  <sub>macOS 13 or later on Apple silicon and Intel &nbsp; <a href="https://github.com/BramvGent/Snapline/releases/tag/v0.1.0">ZIP&nbsp;and&nbsp;checksums</a></sub>
</p>

![Quick Markup shows a hiking app with three numbered notes. An arrow points to a cabin and a red outline marks the Start button.](shots/quick-markup.png)

<p align="center">
  <a href="shots/pine-lake.png">Exported&nbsp;PNG</a> &nbsp;
  <a href="docs/user-guide.md">User&nbsp;guide</a> &nbsp;
  <a href="docs/user-guide.md#keyboard-shortcuts">Shortcuts</a> &nbsp;
  <a href="#bring-your-own-supabase-project">Share&nbsp;by&nbsp;link</a>
</p>

## Your first screenshot

The 0.1.0 preview has an ad-hoc signature and no Apple notarization. macOS may block the first launch. Read the [installation notes](RELEASE_NOTES.md#install) before opening it.

1. Drag Snapline from the disk image to Applications. Open it and look for the viewfinder in the menu bar.
2. Press <kbd>⇧</kbd> <kbd>⌘</kbd> <kbd>2</kbd>. If macOS asks for **Screen Recording** access, allow it, quit and reopen Snapline, then try again.
3. Drag over an area and release to open Quick Markup. Click a detail and type your note in the margin.
4. Press <kbd>Return</kbd> to finish the note, then <kbd>Return</kbd> again to copy. Paste the PNG into a chat, issue or pull request.

## Give feedback on a design

- **[Adjust the crop](docs/user-guide.md#take-a-screenshot)** after you start drawing. On macOS 14 or later, drag an edge to reveal more of the frozen screen. Your marks stay in place.
- **[Magnify a detail](docs/user-guide.md#find-an-element)** in Quick Markup. Press <kbd>E</kbd>, click a control, then press <kbd>M</kbd> to add a close-up.
- **[Preview a change](docs/user-guide.md#preview-a-change)** before you ask for it. See how “Start hike” fits on the button in the example above.
- **[Compare revisions](docs/user-guide.md#compare-revisions)** side by side. Mark fixes as resolved and copy the remaining requests.
- **[Share a sequence](docs/user-guide.md#paste-several-captures)** as separate images, a numbered contact sheet or screenshots with instructions for a coding agent.

## Bring your own Supabase project

**Upload to Link** shares a screenshot for 24 hours using your own Supabase storage. It’s off by default. To try it, [build Snapline for macOS from source](#run-from-source). The 0.1.0 download predates this feature.

1. In **Settings → Sharing**, click **Open Supabase**. Create a dedicated project on the [Free plan](https://supabase.com/pricing). Copy the project’s dashboard URL from your browser and paste it into Snapline.
2. Click **Copy Function Code**, then **Open Edge Functions**. In Supabase, choose **Deploy a new function → Via Editor**. Replace the sample code, name the function `snapline-upload` and deploy it.
3. In that function’s settings, turn off **Verify JWT** and save. Only change this setting for `snapline-upload`. The function checks an upload key that Snapline stores in macOS Keychain.
4. Back in Snapline, click **Connect**. This checks the key without sending an image.

In Quick Markup, choose **More (…) → Upload to Link**. Review the PNG and click **Upload & Copy Link**. Anyone with the link can view or save the image for 24 hours.

PNGs can be up to 6 MB. Later uploads remove files over 25 hours old. If you stop uploading, files stay in private storage until you [delete them in Supabase](docs/user-guide.md#manage-uploads).

## Privacy and history

Snapline works offline by default. [Text search](docs/user-guide.md#find-a-capture) runs on your Mac. Even with sharing connected, only a PNG you explicitly approve gets uploaded. Snapline copies ordinary captures to the clipboard and keeps **originals and editable marks for seven days** by default, even if you redact the PNG.

For sensitive material on macOS 14 or later, choose **[Capture Private Area](docs/user-guide.md#privacy-and-history)** from the menu bar before taking the shot. Use Redact and review the result before copying. Private drafts stay out of history.

## Run from source

The Mac app uses SwiftUI and AppKit with no third-party dependencies. Use Xcode 15 or newer, or Command Line Tools with Swift 5.9 and the macOS 14 SDK or newer.

```sh
git clone https://github.com/BramvGent/Snapline.git
cd Snapline
swift build
.build/debug/Snapline
```

The native [Windows preview](windows/RELEASE_NOTES.md) is in development. See [Windows packaging](docs/development.md#windows-development) to build it locally.

[Development](docs/development.md) &nbsp; [Design](DESIGN.md) &nbsp; [MIT License](LICENSE)
