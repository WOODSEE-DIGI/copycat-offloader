<p align="center">
  <img src="IconSource/CopyCat-Offloader-Icon.png" alt="CopyCat Offloader app icon" width="200">
</p>

<h1 align="center">CopyCat Offloader</h1>

**Copies anything, from any camera, any card, any media.** CopyCat Offloader is a native macOS app for offloading files from a card or folder into a dated destination, verifying every copy with a checksum, and resuming safely when a previous run was interrupted.

The name is a nod to Sudo and Echo — the two cats who appear on the app icon — and to the app's job: copying stuff. It is not tied to any camera brand or file format.

## Features

- Select a source folder — **every** file inside is copied, regardless of camera, container or extension. Camera sidecar files (`.SRT` subtitles, `.WAV` audio, thumbnails, flight logs, etc.) come along automatically, and subfolder structure is preserved.
- Or pick individual files; companion files sharing a file's basename are picked up automatically.
- Choose a destination folder, with the last five destinations remembered.
- Files are copied into a `YYYY-MM-DD` subfolder of the destination.
- Choose between **MD5**, **xxHash64** and **SHA-256** checksums. Source and destination hashes are compared; mismatches are reported.
- **Resumable offloads:** files already present at the destination are skipped instead of re-copied. With "Name + size" this is instant; with "Stored hash" the source is hashed and compared with the hash recorded at the original offload, or fully re-verified against the copy for the strictest workflow. A stored hash from any algorithm counts, so switching algorithms does not break deduplication.
- **Check Files (no copying):** a separate button runs the full duplicate/verification pass and reports which files are already offloaded and which would still need copying. Nothing is written to disk.
- Folder scanning, destination indexing, hashing and chunked copying all run off the main thread, with an in-app progress panel instead of the macOS spinning beachball.
- Chunked copy with live per-file progress, transfer speed, and average speed.
- Pause, resume, and cancel controls.
- Results list with file size, hash, the algorithm used, and any errors.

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
xcodebuild -project CopyCatOffloader.xcodeproj \
  -scheme CopyCatOffloader \
  -configuration Release \
  -destination 'platform=macOS' \
  build
```

Copy the resulting `CopyCatOffloader.app` to `/Applications` to install it.

Signing uses Automatic code signing with team `3BMZ2ULZ54` and the Hardened Runtime enabled. To build locally without a team, override the signing settings on the `xcodebuild` command line.

## App icon

The icon features Sudo and Echo. The master artwork is `IconSource/CopyCat-Offloader-Icon.png`, and a transparent cutout of both cats is kept in `Artwork/Sudo-and-Echo-cutout.png` for future use. The app header uses the single-cat cutout in `CopyCatOffloader/HeaderCat.png`. The bundled icon is `CopyCatOffloader/AppIcon.icns`, built with `iconutil` from the ten size-specific PNGs in `IconSource/` (16px through 1024px). After changing the artwork, regenerate the size PNGs and then run:

```bash
./scripts/build-appicon.sh
xcodegen generate
```

The app references the complete `.icns` directly via `CFBundleIconFile`, so Finder, the Dock and the About panel all show the full icon at every size.

## License

Licensed under the [PolyForm Noncommercial License 1.0.0](LICENSE). Non-commercial use only.
