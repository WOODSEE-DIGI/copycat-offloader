<p align="center">
  <img src="DJI-Camera-Offloader-Icon%20square.png" alt="DJI Camera Offloader app icon" width="200">
</p>

<h1 align="center">DJI Camera Offloader</h1>

**It works with any camera, any card, and any media — not just DJI.** The name is simply what the app was first built for. Point it at any folder and it will copy every file inside, whatever the brand or format: video, photos, audio, sidecars, or anything else. Every copy is verified with a checksum — choose from MD5, the much faster xxHash64, or cryptographic SHA-256.

A native macOS app for securely offloading media from a card or folder into a dated destination, with verification and resumable copies.

## Why "DJI"?

It started as a tool for offloading DJI camera footage, and the name stuck. The app itself is deliberately format-agnostic — it does not parse camera-specific metadata or restrict file types. If it's a file in a folder, it can be offloaded and verified. DJI footage (`.MP4`, `.WAV`, `.LRF`, subtitles, and other companion files) is simply the common case.

## Features

- Select a source folder — **every** file inside is copied, regardless of camera, container, or extension. Camera sidecar files (`.SRT` subtitles, `.WAV` audio, thumbnails, flight logs, etc.) come along automatically, and subfolder structure is preserved.
- Or pick individual files; companion files sharing a file's basename are picked up automatically.
- Choose a destination folder, with the last five destinations remembered.
- Files are copied into a `YYYY-MM-DD` subfolder of the destination.
- Source and destination hashes are compared with the selected algorithm (**MD5**, **xxHash64**, or **SHA-256**); mismatches are reported.
- **Resumable offloads:** files whose name and byte size already exist anywhere in the destination are reported as skipped instead of being copied again. Re-selecting the same folder therefore only copies files that failed or are missing. Use the "Skip files already offloaded" checkbox to turn this off.
- **Optional checksum duplicate checking:** choose between "Name + size" (fastest) and "Stored hash". Every successfully copied file gets a plain-text sidecar next to it recording its verified checksum — `<filename>.md5`, `<filename>.xxh64` or `<filename>.sha256`, matching the selected algorithm. On later runs, a matching file with a stored hash is **verified, not blindly trusted**. Choose **Source vs stored** — hash the card file and compare it with the stored hash without re-reading the destination archive — or **Full re-verify**, which also hashes the copy and requires all three values to agree. A hash from any algorithm counts, so switching algorithms never breaks deduplication; results show which algorithm's hash was used. Files with no sidecar at all are hashed on both sides once with the selected algorithm, verified, and then given one.
- **Check without copying:** the **Check Files (no copying)** button runs the full duplicate/verification pass and reports which files are already offloaded and which would still need copying. Nothing is written to disk, and no hash sidecars are created during a check.
- Folder scanning, destination indexing, hashing and chunked copying all run off the main thread. An in-app "Getting everything ready" graphic and per-phase explanations are shown instead of the macOS spinning beachball.
- Chunked copy with live per-file progress, transfer speed, and average speed.
- Pause, resume, and cancel controls.
- Results list with file size, hash (and which algorithm produced it), and any errors.

## Screenshots

<table>
  <tr>
    <td align="center">
      <a href="Screenshots/01.Start%20Screen.png"><img src="Screenshots/01.Start%20Screen.png" width="260" alt="Start screen"></a><br>
      <b>Start screen</b>
    </td>
    <td align="center">
      <a href="Screenshots/02.Start%20Screen%20source%20selected.png"><img src="Screenshots/02.Start%20Screen%20source%20selected.png" width="260" alt="Source folder selected"></a><br>
      <b>Source folder selected</b>
    </td>
    <td align="center">
      <a href="Screenshots/03.Offloading%20Files.png"><img src="Screenshots/03.Offloading%20Files.png" width="260" alt="Offloading files"></a><br>
      <b>Offloading files</b>
    </td>
  </tr>
  <tr>
    <td align="center">
      <a href="Screenshots/04.Hashing%20files.png"><img src="Screenshots/04.Hashing%20files.png" width="260" alt="Hashing source"></a><br>
      <b>Hashing source</b>
    </td>
    <td align="center">
      <a href="Screenshots/05.Verification.png"><img src="Screenshots/05.Verification.png" width="260" alt="Verification"></a><br>
      <b>Verification</b>
    </td>
    <td align="center">
      <a href="Screenshots/06.Complete.png"><img src="Screenshots/06.Complete.png" width="260" alt="Complete"></a><br>
      <b>Complete</b>
    </td>
  </tr>
  <tr>
    <td align="center" colspan="3">
      <a href="Screenshots/02b.%20Duplicates%20check%20MD5.png"><img src="Screenshots/02b.%20Duplicates%20check%20MD5.png" width="260" alt="Stored MD5 duplicate check"></a><br>
      <b>Stored MD5 duplicate check — files verified now and hash saved</b>
    </td>
  </tr>
  <tr>
    <td align="center" colspan="3">
      <a href="Screenshots/07.Secondary%20Offload%20Complete%20after%20duplication%20check.png"><img src="Screenshots/07.Secondary%20Offload%20Complete%20after%20duplication%20check.png" width="260" alt="Secondary offload complete after duplicate check"></a><br>
      <b>Second offload after duplicate check — 58 skipped, 3 copied, all verified</b>
    </td>
  </tr>
</table>

Click any screenshot to open the full-size image.

## Requirements

- macOS 14.0 or later
- Xcode 16 or later and [xcodegen](https://github.com/yonaskolb/XcodeGen) (only needed to regenerate the project)

## Build

The Xcode project is generated from `project.yml`. If you change the project structure, regenerate it first:

```bash
xcodegen generate
```

Then build a Release build:

```bash
xcodebuild -project DJIOffloader.xcodeproj \
  -scheme DJIOffloader \
  -configuration Release \
  -destination 'platform=macOS' \
  build
```

The built app is written to `Build/Products/Release/DJIOffloader.app` under the derived data path you choose. Copy it to `/Applications` to install it:

```bash
cp -R /path/to/DJIOffloader.app /Applications/
```

Signing uses Automatic code signing with team `3BMZ2ULZ54` and the Hardened Runtime enabled. To build locally without a team, override the signing settings on the `xcodebuild` command line.

## App icon

The bundled icon is `DJIOffloader/AppIcon.icns`, built with `iconutil` from the ten PNGs in `IconSource/` (all sizes, 16px through 1024px). If you replace the source artwork, regenerate the PNGs and then run:

```bash
./scripts/build-appicon.sh
xcodegen generate
```

Xcode's asset catalog compiler only emitted four icon sizes for this project, so the app references the complete `.icns` directly via `CFBundleIconFile` rather than an asset catalog app icon. This is what the Dock, Finder and the About panel display.

## License

Licensed under the [PolyForm Noncommercial License 1.0.0](LICENSE). Non-commercial use only.
