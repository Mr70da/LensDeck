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

## v1.1 — next

- Signed and notarized build (needs an Apple Developer account) so it opens without the
  right-click → Open step, plus a `.dmg`
- Homebrew cask (`brew install --cask sbs-player`)
- Subtitles drawn in both eyes
- Playlist / folder view for movies
- Other glasses: XREAL, VITURE, Rokid (display works today; head tracking needs each one's protocol)

## Later

- iPhone / Vision Pro spatial video (MV-HEVC)
- Virtual Desktop: curved screens, per-screen distance, saved layouts
- Hand-off: open a YouTube link from the phone in the app
- Translations
