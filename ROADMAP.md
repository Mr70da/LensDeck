# Roadmap

What LensDeck needs to be a project anyone can download and use, in the order it gets done.

## v1.0 — public launch (this release)

Launch blockers: without these a stranger can't install, understand or trust the app.

**Repository**
- [x] MIT license, with credit for the RayNeo USB protocol (rayneo-pin, MIT)
- [x] `.gitignore` (build output, the built app, `.DS_Store`)
- [x] GitHub Actions: build and test on every push and pull request
- [x] Release script: one command builds a versioned, zipped app for GitHub Releases
- [x] Version number in one place (`VERSION`), shown in the app's About window
- [x] README for newcomers: what it does, requirements, install, first steps, every feature, FAQ
- [x] CONTRIBUTING (how to build, project layout, how to test without glasses), CHANGELOG
- [x] Issue templates (bug report asks for macOS version, glasses model, logs)

**First-run experience**
- [x] Setup guide on first launch with live checks: glasses on USB, glasses as an extended display,
      Screen Recording permission, yt-dlp and ffmpeg installed (with copyable install command)
- [x] App icon
- [x] About window (version, credits, links)

**Settings window (⌘,)** — every option that was only reachable by a shortcut
- [x] General: volume, show home at launch, setup guide
- [x] Movies: depth, swap eyes
- [x] VR & WebXR: field of view, eye distance (IPD), recenter delay
- [x] Virtual Desktop: number of screens, distance, size, head speed, steadiness, stop at edges, head
      tracking mode, mouse follows eyes
- [x] Tools: where yt-dlp / ffmpeg were found, how to install them

**Home screen and help**
- [x] Grouped home screen: Watch / Explore / Work, status chips (glasses, 2D/3D, head tracking,
      volume), recent movies with thumbnails, drop-a-movie hint
- [x] Keyboard shortcuts window (searchable, grouped) instead of an alert
- [x] Clear messages when something is missing (no glasses, no yt-dlp, no permission)

**Quality**
- [x] Unit tests: stereo format guessing, 360/180 guessing, head-filter steadiness, YouTube link parsing
- [x] Find yt-dlp / ffmpeg anywhere on PATH (not only Homebrew's folders)

## v1.1 — done

- [x] Subtitles drawn in both eyes (.srt, MKV, MP4)
- [x] Continue where you stopped, next episode, playlist of the folder
- [x] Theater mode: a cinema room for movies and YouTube's cinema screen
- [x] Virtual Desktop: curved screens and saved layouts
- [x] Head gestures: nod to pause, double head-turn to switch screens
- [x] Other glasses (experimental): XREAL Air family, VITURE Pro 2, Rokid — needs testing on real hardware

## v1.2 — done

- [x] iPhone spatial video (MV-HEVC) in 3D

## v1.3 — done

- [x] Phone as a Quest-style controller (gyro aiming, buttons, thumbstick)

## v1.4 — done

- [x] Automatic updates from GitHub releases (checked, installed and restarted from inside the app)
- [x] Homebrew cask (`brew install --cask lensdeck`), updated by the release workflow
- [x] Phone controller: hold trigger and grip, center the pointer

## v1.5 — done

- [x] Phone as touchpad and keyboard (typing in any language, shortcuts, media keys)
- [x] Keep the Mac awake; closed-lid use with only the glasses and the phone; open at login
- [x] Smaller 2D glasses screen in Extend and Mirror mode

## v1.6 — done

- [x] Windows PC screen in the Virtual Desktop (browser share, no install) and Remote Desktop helper
- [x] Three-finger gestures that work on real phones

## v1.7 — next

- Spatial photos and a 3D photo viewer (MPO, side-by-side, 360° photos)
- Signed and notarized build (needs an Apple Developer account) so it opens without the
  right-click → Open step, plus a `.dmg`
- VITURE One / Pro (older models) once their protocol is documented

## Later

- 2D → 3D conversion with an on-device depth model
- Virtual Desktop: per-screen distance
- Hand-off: open a YouTube link from the phone in the app
- Translations
