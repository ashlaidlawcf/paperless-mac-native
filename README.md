# Paperless for Mac

A native SwiftUI app for managing the photos on a [paperlesspaper](https://paperlesspaper.de) e-ink frame. It talks to the official API at `api.paperlesspaper.de/v1`.

## Features
- Sidebar with All Photos, Slideshows, and each of your frames
- Drag photos in from Finder or Photos, or import from files (⇧⌘I) or your Photos library
  - New photos don't replace the picture on the frame; choose one with Show on Frame
  - Images are cropped to fill the frame without stretching, then the server dithers them for the panel
- Pinch to resize the photos
- Edit a photo (⌘E): crop, rotate, fit, auto-crop to fill, or adjust light and color. Full originals are kept in Application Support so edits can be redone
- A green "On Display" badge on whatever each frame is currently showing
- Show on Frame, Rename, Delete (⌫), and Quick Look (Space or double-click), with an "On Frame" (dithered) / "Original" toggle
- Create and edit slideshows, including one from every photo on a frame, with optional shuffle
- An inspector for each frame: what it's showing, model and resolution, and estimated battery level, last check-in, next update, how often it checks, a night sleep schedule, and recent wake-up/update activity
- The API key is stored in the Keychain; images are cached on disk to stay under the 300 requests/minute limit

## Requirements
macOS 27 or later, and Xcode 27 to build.

## Build
```sh
./build-app.sh            # -> build/Paperless.app
./build-app.sh --install  # also copies it to /Applications
```
For development, run `open Package.swift` (Xcode) or `swift run`.

## Setup
Create an API key at https://web.paperlesspaper.de/account and paste it into the app. You can change it later under Paperless → Settings (⌘,).

Note: the frame sleeps between update windows, so changes show up at its next wake-up. Press the frame's button or shake it to check right away.
