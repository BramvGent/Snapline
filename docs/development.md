# Developing Snapline

## macOS checks

[Build the debug app](../README.md#run-from-source), then run these commands from the repository root on a logged-in Mac.

```sh
.build/debug/Snapline --self-test
.build/debug/Snapline --self-test --check-ocr
shots=$(mktemp -d)
.build/debug/Snapline --render-check "$shots"
open "$shots"
```

The checks use synthetic captures and isolated pasteboards. They run without showing the editor or registering global shortcuts. They cover annotation edits, rendering, redaction, clipboard ordering, history recovery and drag exports. The second command also tests local text recognition. The last two commands render the interface and open the results in Finder.

For a demo of the capture stack, run the following command. See the [interface notes](../DESIGN.md#checking-changes) for other views and layout details.

```sh
.build/debug/Snapline --demo --stack --screenshot /tmp/stack.png
```

Use `--bench` to measure rendering on a synthetic 5120 × 2880 capture. Add `--preview-only` to measure just the initial preview preparation.

### Test optional link sharing

The Mac self-test checks the disconnected state, private draft isolation, PNG flattening, clipboard ordering and signed link validation without reading Keychain or contacting Supabase. The interface check renders setup, connected settings and the upload preview.

Run the Storage tests with Deno. They use a mock client and need no Supabase credentials.

```sh
deno test --no-lock supabase/functions/snapline-upload/handler_test.ts
```

For a live check, [connect a dedicated test project](user-guide.md#upload-to-link) and upload a synthetic image. Open the copied URL in a private browser window. Check that removing its query string denies access. Delete the test object in Storage and disconnect.

The app bundles [the function source](../Sources/Snapline/Resources/snapline-upload.ts) and appends the upload key’s hash when you copy the code. The optional CLI entry point uses the same handler with `SNAPLINE_UPLOAD_HASH` set to the 64-character hash from the generated code. Keep project IDs, keys and signed URLs out of source control.

## Package the Mac app

From the repository root, run `bash scripts/release.sh` to build for the current Mac’s architecture. Use `bash scripts/release.sh --universal` to include both Apple silicon and Intel in one app.

The script tests the optimized app on the host architecture, writes a ZIP, DMG and SHA-256 checksums to `dist/`, then verifies the disk image and checksums. The app has an ad-hoc signature and no Apple notarization.

To install the local build, save any pending work first. Running `bash scripts/install.sh` quits and replaces `/Applications/Snapline.app`, signs it with a local Apple Development identity if available and launches it.

## Windows development

The native Windows preview is in development. See the [Windows release notes](../windows/RELEASE_NOTES.md) for capture behavior, settings and platform differences.

On Windows with the .NET 10 SDK, run the packaging script from PowerShell.

```powershell
.\scripts\release-windows.ps1
```

It creates self-contained x64 and Arm64 ZIPs with SHA-256 checksums in `dist/`. Use `-Architecture x64` or `-Architecture arm64` to package one architecture. Packaging does not launch the app or run tests.

### Render the Windows interface

Run the executable with a screenshot path and a view. For example, from a folder containing the unpacked app, run the following command.

```powershell
.\Snapline.exe --screenshot editor.png --view editor
```

- Choose `editor`, `history`, `empty`, `settings`, `markup`, `thumbnail`, `overlay`, `overlay-drag`, `overlay-window` or `icons` for the app and tray icons at each size.
- For `settings`, pass `--tab general`, `--tab capture` or `--tab shortcuts`.
- Choose a theme with `--dark` or `--light`.

Screenshots use demo captures without opening windows or reading or changing your history or settings. Use `.\Snapline.exe --make-icon <path>` to regenerate `Snapline.ico`.
