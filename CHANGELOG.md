# Changelog

## 1.6.2

- **Virtual Desktop on Macs that drive one external display (MacBook Neo, MacBook Air):** its screens no longer start
  at a huge default size, which made macOS drop the glasses. Each screen is made only as big as the size you chose
  (and made again if you pick a bigger one). If the glasses still drop, it removes one screen at a time until
  they're back, and tells you.
- **Closing the Virtual Desktop puts your display arrangement back** (Mirror mode included).

## 1.6.1

- **Fix: the smaller 2D screen froze the Mac in Extend mode** on Macs that drive only one external display (like
  MacBook Neo). The extra screen it makes started too big, macOS disconnected the glasses, LensDeck took that as
  unplugged and started over — every few seconds. The screen now starts at the glasses' own size, and if the
  glasses ever drop right after it starts, LensDeck stops and explains instead of trying again.
- **Virtual Desktop follows the glasses:** if they aren't connected (or disconnect while it starts), it shows as a
  preview in LensDeck's window instead of nothing at all; unplug them and it falls back to the preview, plug them
  back in and it moves to them again (switching them to 3D). Before, it could stay invisible until you restarted it.

## 1.6.0

- **Your Windows PC in the Virtual Desktop:** File › Windows PC… (or Windows PC on the home screen). On the PC, open
  the address it shows in Edge or Chrome and click Share screen — nothing to install, Windows 11 Home too. The PC's
  screen floats next to your Mac's screens on the glasses, sent as hardware-encoded H.264 over your network
  (up to 4K, 60 fps). It shows the picture; use the PC's own keyboard and mouse.
- **Control Windows from the Mac:** the same window walks you through Remote Desktop with Microsoft's free Windows
  App (Windows 11 Pro), and puts the Windows App window on a Virtual Desktop screen with one click.
- **Three-finger gestures on the phone touchpad work on real phones.** Phones' browsers stop reporting fingers
  once a third one lands (they keep three-finger swipes for undo or screenshots), so the gestures never reached
  the Mac. LensDeck now reads all three fingers directly, and a swipe still counts when the phone cancels it
  halfway. Swipe up and down open Mission Control and the app's windows directly, so they work even with their
  keyboard shortcuts turned off.

## 1.5.0

- **Phone as touchpad and keyboard:** a second tab on the phone controller turns it into the Mac's touchpad
  (slide, tap to click, two fingers to scroll or right-click, hold to drag, holdable Left and Right buttons,
  three-finger swipes for spaces, Mission Control and app windows like the Mac trackpad, three-finger tap for
  the next window)
  and keyboard — type in any language with the phone's own keyboard, plus ⌘ ⌥ ⌃ ⇧, ⌘⇥ app switching,
  Spotlight, Mission Control, arrows, copy/paste, full screen, play/pause and volume.
- **Keep the Mac awake:** no sleep, screen saver or lock while the glasses or the phone are connected
  (Settings › General: off, while connected, or always). Plugged in with the glasses connected you can close
  the lid — the Mac keeps running on the glasses and the phone is its mouse and keyboard. Settings shows
  whether the lid can be closed right now. On battery macOS sleeps when the lid closes; **Closed lid on battery**
  turns that off (asks for your password), and LensDeck then puts a closed Mac to sleep itself when the glasses
  are unplugged or the battery is low.
- **Smaller 2D screen on the glasses:** using the glasses as a plain display (Extend or Mirror), with nothing playing,
  Settings › Glasses › 2D screen size (or the home screen's 2D Size button) shrinks the picture to 50–95% with
  black around it — the glasses' blurry edges and corners stay empty. ⌃⌥, and ⌃⌥. change the size from any app,
  ⌃⌥ arrows move the screen, ⌃⌥0 centers it. Movies, VR websites and the Virtual Desktop still use the full view.
  Needs Screen Recording permission; with Accessibility, the windows already on the glasses come along.
- **Open LensDeck at login** (Settings › General), so the phone controller is ready after a restart.

## 1.4.0

- **Automatic updates:** LensDeck checks GitHub once a day and, when there's a new version, shows what's new
  and installs it with one click — it downloads, checks the download, swaps itself and restarts, keeping your
  settings and permissions. It never interrupts a movie, VR or the Virtual Desktop. LensDeck › Check for
  Updates… checks right away; Settings › General turns the daily check off.
- **Install with Homebrew:** `brew tap mr70da/lensdeck https://github.com/Mr70da/LensDeck`, then
  `brew install --cask lensdeck`. The cask follows every release by itself.
- **Phone controller: hold trigger and grip.** They stay pressed for as long as your finger is on them — on the
  Mac they're the left and right mouse buttons (drag, hold to aim or fire in games, double-click), in VR websites
  the controller's trigger and grip (hold to grab). Long presses are no longer cancelled by the phone's own
  text-selection or context menu, and held buttons are let go if the phone disconnects or its screen turns off.
  Mouse-look games that hide the pointer now get the phone's movement.
- **Phone controller: center the pointer.** As an air mouse, ◎ Recenter or a thumbstick click puts the pointer in
  the middle of its screen and makes the phone's current direction the middle.
- Fixed: opening the Phone Controller asked for your login keychain password. LensDeck's controller
  certificate is now kept in memory only (macOS 15 and newer) and never added to your keychain.

## 1.3.0

- **Phone controller:** scan a QR code and your phone becomes a Meta Quest–style controller — the gyroscope
  aims, with trigger, grip, A, B, thumbstick, menu and recenter. It's the hand controller in VR websites (with
  vibration on Android), the pointer for YouTube in VR's control bar, a remote for movies, and an air mouse for
  the Virtual Desktop and menus. Runs in the phone's browser over a secure local connection; no app to install.

## 1.2.0

- **iPhone spatial videos in 3D:** MV-HEVC videos from iPhone 15 Pro and later (and Apple Vision Pro) are
  recognised when opened and shown in true 3D — each eye gets its own picture — on a big window floating in
  the dark, or in the cinema room (C). Needs macOS 14.2 or newer.
- Fixed: in theater mode the right eye didn't show the cinema room around the screen.

## 1.1.0

- **Continue watching:** movies start where you stopped; the home screen shows how far you got.
- **Next episode and playlist:** the next file in the folder plays at the end (Esc to stay); N / P
  next / previous; L shows the folder's playlist on the glasses.
- **Subtitles in both eyes:** .srt files next to the movie, text subtitles inside MKV (taken out while
  converting) and MP4. Drawn a little in front of the picture; T track, Z / X timing, size in Settings.
  Arabic and other legacy encodings (Windows-1256) are read correctly.
- **Theater mode (C):** movies — and YouTube's cinema screen in Watch in VR — on a big screen inside a dark
  cinema room with seats, lit by the picture's colors. 3D movies stay 3D.
- **Curved screens** for the Virtual Desktop (⌃⌥C), and **layouts**: Coding, Movie night, Ultrawide focus,
  Laptop + 2, or save your own.
- **Head gestures:** nod to play / pause; a quick double head-turn (or ⌃⌥← / ⌃⌥→) brings the next screen in front.
- **More glasses (experimental):** head tracking for XREAL Air / Air 2 / Air 2 Pro / Air 2 Ultra (plus the
  automatic 3D switch), VITURE Pro 2 and Rokid. Settings › Glasses has Reverse left/right and up/down.
- New Settings tab: Glasses. Watch in VR's quality menu moved from C to Q.

## 1.0.0 — first public release (as LensDeck)

- YouTube: **Watch in VR** plays YouTube's own stream on the glasses right away — 360° around you,
  VR180 in front of you, other videos on a cinema screen (3D SBS/TB in 3D); V switches the layout.
  The old button is now **Download** (⌥⌘Return).
- Watch in VR: a control bar in front of you when you move the mouse — seek, quality, speed,
  layout, zoom, recenter, exit. Drag to look around 360° videos. Zoom out goes to ¼× (was ½×).
- Watch in VR is sharp and smooth: the player asks for the video's best quality (4K instead of
  480p–1080p) and YouTube sends VP9 instead of 10-bit AV1, which WebKit copied 5–10× slower.
  Measured on a 4K 60 fps video: 3840×2160 at 60 fps, under 1 ms per frame.
- Watch in VR: VR180 videos show as a half sphere in front of you instead of a stretched 360°
  (detected from YouTube's `partialSpherical` flag). New layouts 180°, 180° flat map, 180° 3D
  side-by-side and top-bottom. 360° videos in YouTube's 16:9 cubemap are no longer broken.
- Leaving VR puts the window back exactly where it was (it could end up under the menu bar or on
  the glasses below the Mac's screen). New: Window › Bring Window Back to the Mac (⌘1), and clicking
  the app in the Dock always shows the window.

- 3D movies: Half/Full Side-by-Side, Half/Full Top-Bottom, 2D; format guessed from the name; depth,
  swap eyes, move and zoom the picture; progress bar; MKV/WebM/AVI/TS via ffmpeg
- Glasses switch to 3D by themselves when a 3D movie starts, back to 2D on quit
- 180° and 360° video with head tracking, including YouTube's cubemap format and VR180 up to 8K
- YouTube browsing and "Watch in 3D / 360"
- Web browser with favorites, find, zoom; WebXR (VR websites) with mouse and keyboard controllers,
  zoom and eye-distance setting
- Virtual Desktop: 1–3 virtual screens floating in front of you, recenter, distance, size, head
  speed, steadiness, stop at edges, pin to view, head-tracking modes, mouse follows your eyes,
  any screen shape; works with Mission Control and Space swipes
- Volume boost up to 200%, sound kept on the glasses in 3D
- Home screen, Settings window, first-run Setup Guide, Keyboard Shortcuts window, app icon
