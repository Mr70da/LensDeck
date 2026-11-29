# Contributing to LensDeck

Thanks for helping! Bug reports, ideas and pull requests are all welcome.

## Build and run

```bash
xcode-select --install     # once
./build.sh                 # builds "LensDeck.app"
open "LensDeck.app"
```

Run from Terminal to see its log: `"./LensDeck.app/Contents/MacOS/LensDeck"`.

`swift build` alone is enough to check that it compiles. To make a release zip: `./release.sh`
(or push a `v1.2.3` tag and GitHub Actions attaches the zip to a release).

## Tests

```bash
swift test                          # with Xcode installed
scripts/test-without-xcode.sh       # with only the Command Line Tools
```

The tests cover the parts that don't need hardware: 3D/360° format guessing, YouTube links, the
head-tracking filter and capture sizes. CI runs them on every push.

## Working without glasses

Most of the app works without glasses: movies play in the window (left eye only), the browser and
WebXR pages run, and the Virtual Desktop shows a preview in the main window. Head tracking, the
2D/3D switch and 3D full screen need RayNeo glasses on USB.

## Project layout

| File | What it does |
|---|---|
| `AppDelegate.swift` | The app: window, menus, keyboard, playback, glasses, browser and Virtual Desktop wiring |
| `HomeView.swift` | Home screen |
| `Settings.swift` | Settings storage, the Settings window and app info |
| `SetupGuide.swift`, `ShortcutsWindow.swift` | First-run guide, shortcuts window |
| `StereoView.swift`, `StereoMode.swift` | Side-by-side / top-bottom movie display, format guessing |
| `VRView.swift`, `VRGeometry.swift`, `SphericalInfo.swift` | 180°/360° rendering, sphere/cubemap meshes, reading 360° metadata |
| `Glasses.swift`, `HeadTracker.swift` | RayNeo USB: 2D/3D command, motion sensor and head orientation |
| `BrowserView.swift`, `WebXRPolyfill.swift`, `WebVolume.swift` | Browser, WebXR for web pages, web audio boost |
| `YouTubeFetcher.swift`, `Remuxer.swift`, `Tools.swift` | yt-dlp downloads, ffmpeg conversion, finding the tools |
| `AudioRouting.swift`, `AudioBoost.swift` | Sound on the glasses, volume above 100% |
| `VirtualDisplay.swift`, `DisplayCapture.swift`, `WorkspaceView.swift`, `Workspace.swift` | Virtual Desktop |
| `Sources/CVirtualDisplay` | Declarations of macOS's virtual display classes |
| `scripts/make-icon.swift` | Draws the app icon (`swift scripts/make-icon.swift .`) |

## Guidelines

- Keep it a plain AppKit app without third-party Swift packages.
- Messages to users are short and plain: say what happened and what to do.
- Hardware facts (USB report layouts, axes) go in a comment where they're used.
- Add a line to `CHANGELOG.md` under "Unreleased" for anything users will notice.
- Supporting other glasses? Put each model's protocol next to `Glasses.swift` / `HeadTracker.swift`
  and keep the rest of the app unaware of which glasses are connected.
