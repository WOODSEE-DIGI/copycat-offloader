# DJI Camera Offloader

A native macOS app for securely offloading DJI camera footage. It copies video files to a dated destination folder and verifies every copy with an MD5 checksum, so you know your footage survived the transfer intact.

## Features

- Select a source folder — **every** file inside is copied, including camera sidecar files such as `.SRT` subtitles, `.WAV` audio, thumbnails, and flight logs. Subfolder structure is preserved.
- Or pick individual videos; companion files that share a video's basename are picked up automatically
- Choose a destination folder, with the last five destinations remembered
- Files are copied into a `YYYY-MM-DD` subfolder of the destination
- MD5 hash of the source and of the copy are compared; mismatches are reported
- **Resumable offloads:** files whose name and byte size already exist anywhere in the destination are reported as skipped instead of being copied again. Re-selecting the same folder therefore only copies the files that failed or are missing. Use the "Skip files already offloaded" checkbox to turn this off.
- Folder scanning, destination indexing, MD5 hashing and chunked copying all run off the main thread. An in-app "Getting everything ready" graphic and per-phase explanations are shown instead of the macOS spinning beachball.
- Chunked copy with live per-file progress, transfer speed, and average speed
- Pause, resume, and cancel controls
- Results list with file size, MD5 hash, and any errors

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

The app icon is generated from `DJI-Camera-Offloader-Icon square.png` into `DJIOffloader/Assets.xcassets/AppIcon.appiconset/`. If you replace the source artwork, regenerate the icon sizes (for example with `sips`) and run `xcodegen generate` again.

## License

Licensed under the [PolyForm Noncommercial License 1.0.0](LICENSE). Non-commercial use only.
