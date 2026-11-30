<p align="center">
  <img src="docs/banner.png" alt="LensDeck — your Mac, on your glasses" width="100%">
</p>

<p align="center">
  <a href="https://github.com/Mr70da/LensDeck/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/Mr70da/LensDeck?style=for-the-badge&color=7c4dff&label=download"></a>
  <img alt="macOS 13+" src="https://img.shields.io/badge/macOS-13%2B-1f2937?style=for-the-badge&logo=apple&logoColor=white">
  <img alt="Swift" src="https://img.shields.io/badge/Swift-native-f05138?style=for-the-badge&logo=swift&logoColor=white">
  <a href="LICENSE"><img alt="MIT license" src="https://img.shields.io/badge/license-MIT-22c55e?style=for-the-badge"></a>
  <a href="https://github.com/Mr70da/LensDeck/actions/workflows/build.yml"><img alt="Build" src="https://img.shields.io/github/actions/workflow/status/Mr70da/LensDeck/build.yml?style=for-the-badge&label=build"></a>
</p>

<p align="center">
  <b>LensDeck turns your RayNeo AR glasses into a 3D cinema, a VR headset and a multi‑monitor desk — powered by your Mac.</b><br>
  Free and open source · native macOS app · no account, no tracking
</p>

<p align="center">
  <a href="https://github.com/Mr70da/LensDeck/releases/latest"><b>⬇️ Download for Mac</b></a> ·
  <a href="#-quick-start">Quick start</a> ·
  <a href="#using-it">Guide</a> ·
  <a href="#troubleshooting">Help</a> ·
  <a href="ROADMAP.md">Roadmap</a>
</p>

---

## ✨ Why LensDeck?

Display glasses like the RayNeo Air are a giant screen you can wear — but on a Mac they're just "another
monitor". LensDeck makes them shine:

<table>
<tr>
<td width="50%" valign="top">

### 🎬 A 3D cinema in your pocket
Side‑by‑side and top‑bottom 3D movies and **iPhone spatial videos** in **true 3D**, full screen,
1920×1080 per eye — or in
**theater mode**, on a big screen inside a dark cinema room lit by the movie. The glasses switch to 3D by
themselves. MP4, MKV, MOV, WebM, AVI, TS.

</td>
<td width="50%" valign="top">

### ▶️ YouTube in VR — like a headset
Press **Watch in VR** on any YouTube video: **360°** all around you, **VR180** in front of you, any other
video on a **giant cinema screen**. Streams in **4K at 60 fps**, with YouTube‑style controls and
quality picker floating in front of you.

</td>
</tr>
<tr>
<td valign="top">

### 🌐 180° and 360° video
VR180, 360° 2D/3D and YouTube's cubemap format. Turn your head to look around — LensDeck reads the
glasses' motion sensor. Or drag with the mouse.

</td>
<td valign="top">

### 🖥 Floating work screens
Up to **3 virtual monitors** that macOS treats as real displays, **curved** around you. Turn your
head to switch screens, pin one to your view, make them ultrawide, save **layouts** like "Coding" or
"Movie night" — and work in any app.

</td>
</tr>
<tr>
<td valign="top">

### 🥽 VR websites (WebXR)
Sites built for VR headsets (three.js, A‑Frame, Babylon.js…) think your glasses **are** a headset.
Mouse and keyboard become the hand controllers.

</td>
<td valign="top">

### 🔊 Loud, clear sound
Volume up to **200%** like VLC, softly limited instead of crackling — and the sound stays on the
glasses when they switch to 3D.

</td>
</tr>
<tr>
<td valign="top">

### 🍿 Made for binge‑watching
Movies **continue where you stopped**, the **next episode** starts by itself, a **playlist** of the
folder is one key away, and **subtitles** (.srt or inside MKV, Arabic too) float in both eyes at the
right 3D depth.

</td>
<td valign="top">

### 📱 Your phone is the controller
Scan a QR code and your phone becomes a **Meta Quest–style controller**: point it like a remote — the
gyroscope aims — with trigger, grip, A, B and a thumbstick. For VR websites, YouTube in VR, movies and as an
air mouse for the Virtual Desktop. No app to install.

</td>
</tr>
<tr>
<td valign="top">

### 🕶 Head gestures & more glasses
**Nod** to pause, **turn your head twice** to bring the next screen in front. Head tracking for
**XREAL Air**, **VITURE Pro 2** and **Rokid** too (experimental).

</td>
<td valign="top">

### 🔒 Private by design
No account, no analytics, nothing about you sent anywhere. The phone controller talks to your Mac over your own Wi-Fi
with a certificate made on your Mac. Free and open source (MIT).

</td>
</tr>
</table>

<p align="center">
  <img src="docs/home.png" width="760" alt="LensDeck home screen"><br>
  <sub>The home screen: everything one click away, with live glasses status.</sub>
</p>

<p align="center">
  <img src="docs/virtual-desktop.png" width="480" alt="A virtual screen floating in front of you"><br>
  <img src="docs/controls.png" width="640" alt="Virtual Desktop control bar"><br>
  <sub>Floating work screens (one eye shown) and their control bar.</sub>
</p>

## 🚀 Quick start

1. **[Download LensDeck](https://github.com/Mr70da/LensDeck/releases/latest)**, unzip it and drag it to Applications
   — or install it with [Homebrew](#homebrew). The first time, **right‑click → Open → Open** (free app, no paid
   Apple signature). After that it keeps itself up to date.
2. **Plug in your glasses** and make sure they're an *extended* display (System Settings › Displays).
3. Open LensDeck — the **Setup Guide** checks everything for you. Then pick a movie, open YouTube and
   press **Watch in VR**, or start the **Virtual Desktop**.

Optional, for YouTube downloads and MKV files: `brew install yt-dlp ffmpeg`.

## Requirements

- A Mac with macOS 13 Ventura or newer (Apple silicon or Intel); iPhone spatial videos need macOS 14.2+
- **RayNeo Air** glasses (made for the Air 4 Pro; other Air models should work).
  **XREAL Air / Air 2 / Air 2 Pro / Air 2 Ultra**, **VITURE Pro 2** and **Rokid** get head tracking too
  (experimental — see [Other glasses](#other-glasses-and-head-gestures)). Any other USB-C glasses work as a
  3D screen, without head tracking.
- A USB-C port or cable that carries video (Thunderbolt/USB4 ports on Macs do)
- Optional: [Homebrew](https://brew.sh) with `yt-dlp` (YouTube) and `ffmpeg` (MKV and other formats)

## Install

### Download (easiest)
1. Download `LensDeck-x.y.z.zip` from the [**Releases**](https://github.com/Mr70da/LensDeck/releases/latest) page and double-click it.
2. Drag **LensDeck** to your Applications folder.
3. The first time, **right-click the app → Open → Open**. (It's a free app without a paid Apple
   developer signature, so macOS asks once.) If macOS says the app "is damaged", run
   `xattr -dr com.apple.quarantine "/Applications/LensDeck.app"` in Terminal.

### Homebrew
```bash
brew tap mr70da/lensdeck https://github.com/Mr70da/LensDeck
brew trust --tap mr70da/lensdeck      # Homebrew 7 and newer: allow this tap, once
brew install --cask lensdeck
```
The first time you open it, macOS may say it can't check the app: open System Settings › Privacy & Security
and click **Open Anyway** next to LensDeck (only once). To remove it: `brew uninstall --cask lensdeck`
(add `--zap` to also delete its settings and caches).

### Updates
LensDeck checks GitHub for a new version once a day. When there is one it shows what's new, and **Install and
Restart** downloads it, checks it (checksum, app id, version and code signature), replaces itself and restarts,
in a few seconds. Your settings and permissions stay. It waits while you're watching something, in VR or in
the Virtual Desktop. **LensDeck › Check for Updates…** checks right away; Settings › General turns the daily
check off. Homebrew installs update the same way (`brew upgrade --cask lensdeck` works too). Updating from
inside the app needs LensDeck in a folder you can write to, such as Applications.

### Build it yourself
```bash
xcode-select --install          # Apple's command line tools, once
git clone https://github.com/Mr70da/LensDeck.git && cd LensDeck
./build.sh                      # makes "LensDeck.app" in this folder
```

### Optional tools
```bash
brew install yt-dlp ffmpeg
```
YouTube needs `yt-dlp`. `ffmpeg` is only needed for MKV, AVI, WebM and similar files — MP4 and
MOV play without it. The app finds them wherever Homebrew put them.

## First steps

1. **Plug the glasses into the Mac** with their USB-C cable.
2. In **System Settings › Displays**, make sure the glasses are an *extended* display, not a mirror.
3. Open LensDeck. The **Setup Guide** checks each of these for you (and shows up again from Help › Setup Guide).
4. Click **Open Movie**, or drop a movie on the window. A 3D movie switches the glasses to 3D and
   goes full screen on them.

That's it. Everything else is on the home screen, in **Settings (⌘,)** and in **Help › Keyboard Shortcuts (⌘/)**.

## Using it

### Movies
The 3D format is guessed from the file name (`HSBS`, `SBS`, `OU`, `TAB`…) and the picture size.
If it looks wrong, press **M** to try the next format.

| Key | |
|---|---|
| Space or click | Play / pause |
| ← → / ↓ ↑ | 10 seconds / 1 minute |
| M | Format: Half SBS → Full SBS → Half TB → Full TB → 2D |
| [ ] \ | 3D depth closer / farther / normal |
| S | Swap eyes (if the depth looks inside-out) |
| N · P · L | Next · previous movie in the folder · playlist |
| T · Z / X | Subtitles on/next/off · earlier / later |
| C | Theater mode (cinema room) |
| ⌫ | Start from the beginning (right after continuing) |
| Drag · scroll · 0 | Move · zoom · reset the picture |
| 3 · F · D | Glasses 2D/3D · full screen · next screen |
| Esc ×3 or Q ×3 | Quit (three presses, so a stray key doesn't end your movie) |

**Continue watching:** movies start again where you stopped (the home screen shows how far you got),
and at the end the next file in the same folder starts after 5 seconds (Esc to stay). Both can be
turned off in Settings › Movies.

**Subtitles:** put an `.srt` file next to the movie with the same name (`Movie.srt`, `Movie.en.srt`,
`Movie.ar.srt`…), or use subtitles inside MKV and MP4 files. They are drawn in both eyes, a little in
front of the picture so they're easy to read in 3D. **T** switches track, **Z / X** fix timing, and
Settings › Movies changes their size.

**iPhone spatial videos:** videos recorded in *Spatial* mode on an iPhone 15 Pro or later (or Apple
Vision Pro) open in 3D by themselves: both eyes' pictures are read from the file and shown on a big
window floating in the dark — like on Vision Pro, for the price of glasses. Press **C** to watch them in
the cinema room instead. Copy them to the Mac as originals (AirDrop, Image Capture, or Photos › *File ›
Export › Export Unmodified Original*) so both eyes are kept. Needs macOS 14.2 or newer.

**Theater mode (C):** the movie plays on a big screen in a dark cinema room, with seats in front of you
and walls lit by the picture. 3D movies stay 3D on the screen. Turn your head to look around the room.

MKV, WebM, AVI and TS files are repackaged to MP4 the first time you open them (no quality loss
for H.264/HEVC; DTS/TrueHD/FLAC/Opus audio becomes AAC). The last 3 are kept in
`~/Library/Caches/LensDeck` so they open instantly next time.

### 180° and 360° video
Files with 180°/360° metadata (VR cameras, YouTube downloads) are recognised automatically, and
so are names containing `360`, `VR180`, `180` or `EAC`. Press **V** to pick the layout yourself,
**R** to recenter, **− / =** to zoom.

### YouTube
**YouTube** on the home screen (or ⌘B) opens YouTube in the app's browser. On a video page you get two buttons:

- **Watch in VR** (⌘Return) — starts right away, like the YouTube app on a VR headset. YouTube's own
  stream is drawn around you on the glasses: 360° videos all around, VR180 as a half sphere in front
  of you, and every other video on a big cinema screen (3D side-by-side and top-bottom videos in real
  3D). The layout is detected automatically from YouTube's own video data; **V** or the Layout button
  switches it. Note: YouTube sends VR180 to browsers as one picture, so it's 180° but not 3D here — for
  VR180 in 3D use **Download**, which gets both eyes.
- **Download** (⌥⌘Return) — fetches the best version your Mac can play (up to 8K for VR180) and plays
  it in the app's player: sharper, and works offline. The last 5 are kept in
  `~/Library/Caches/LensDeck/YouTube`. Only download videos you have the right to watch offline.

While in VR the video streams at the best quality it has (4K for a 4K video, 8K where YouTube offers
it in VP9). Move the mouse and a control bar like YouTube's appears in front of you: seek bar, play/pause,
**quality** (up to 8K when YouTube offers it), **speed**, layout, zoom, recenter and Exit VR. Point
with the mouse and click. It hides itself after 3 seconds while the video plays.

| In "Watch in VR" | |
|---|---|
| Move the mouse · click | Show the control bar · press a button |
| Drag | Look around (360°/180°) without turning your head · double-click resets |
| Q · C | Quality menu · theater mode (cinema room around the screen) |
| Nod | Play / pause |
| Space / K or click | Play / pause |
| ← → (J L) · ↓ ↑ | 10 seconds · 1 minute |
| V | Layout: 360° (flat map, cubemap, 2D/3D), 180° (2D, 3D side-by-side, 3D top-bottom), cinema screen 2D / 3D |
| N | Next video |
| Scroll or = / − | Zoom (in to 4×, out to ¼× for a much wider view) |
| R · Esc | Recenter · back to the page |

### Web browser and VR websites
A full browser with a favorites bar, smart address bar (an address, or words to search), find in
page (⌘F), page zoom and more. Sites built for VR headsets show their **Enter VR** button; try
the *WebXR Samples* favorite.

| In VR | |
|---|---|
| Mouse | Aim the hand controller · click = trigger · right-click = grip · Tab = other hand |
| W A S D · arrows | Thumbsticks (walk · turn) |
| Space / Shift | A / B buttons |
| Scroll or = / − | Zoom |
| [ / ] | Eye distance (IPD) |
| R · Esc | Recenter · leave VR |

### Virtual Desktop
**Virtual Desktop** on the home screen (⇧⌘D) adds 1–3 screens that macOS treats as real
monitors: screen 1 in front of you, screen 2 on the right, screen 3 on the left. Move the pointer
up from your Mac's screen onto screen 1 and drag windows there. Swipes, Mission Control and ⌘Tab
work as usual.

The first time, macOS asks for **Screen Recording** permission (System Settings › Privacy &
Security › Screen & System Audio Recording) — the app needs it to show those screens on the glasses.
Turn on LensDeck, then reopen it.

A control bar at the top of screen 1 has everything, and these shortcuts work in any app:

| Shortcut | |
|---|---|
| ⌃⌥R | Recenter |
| ⌃⌥= / ⌃⌥− | Screens closer / farther |
| ⌃⌥. / ⌃⌥, | Screens bigger / smaller |
| ⌃⌥] / ⌃⌥[ | Head speed: small head turns switch screens / calmer |
| ⌃⌥S | Steadiness: responsive → steady → very steady |
| ⌃⌥T | Head tracking: look around → left/right only → up/down only → fixed |
| ⌃⌥P | Pin the screen you look at to your view |
| ⌃⌥M · ⌃⌥G | Mouse to the screen you look at · mouse follows your eyes on/off |
| ⌃⌥← / ⌃⌥→ | Bring the next screen in front (or turn your head quickly twice to that side) |
| ⌃⌥C | Curved / flat screens |
| ⌃⌥Q | Leave |

**Layouts:** the control bar's *Layouts* menu sets everything at once — *Coding* (3 curved screens, the
middle one 1440p, left/right head tracking), *Movie night* (one huge screen far away), *Ultrawide
focus* (one 3440×1440 screen), *Laptop + 2* — and *Save Current Layout…* keeps your own.

**Tip for work:** choose *Left/right only* and *Steady*. Screens stay at eye level, don't shake,
and looking down at the keyboard doesn't move them. The settings (⚙︎) also let you give each
screen any shape — ultrawide 21:9, super-wide 32:9, portrait or your own size.

### Smaller 2D screen
Using the glasses as an ordinary display — Extend or Mirror, no movie, nothing in LensDeck — the picture fills the
glasses' whole view, corners included. **Settings › Glasses › 2D screen size** (or **2D Size** on the home
screen) makes it smaller, with black around it. LensDeck has to be open, but nothing has to play.

| Shortcut (any app) | |
|---|---|
| ⌃⌥, / ⌃⌥. | Smaller / bigger (100% = the glasses' normal screen) |
| ⌃⌥← ⌃⌥→ ⌃⌥↑ ⌃⌥↓ | Move the screen |
| ⌃⌥0 | Center it |

How it works: LensDeck puts a stand-in screen where the glasses are in your display arrangement and draws it on
the glasses at the size you chose, so it needs **Screen Recording** permission. With **Accessibility** allowed,
windows that were on the glasses move to the stand-in and back. Movies, VR websites and the Virtual Desktop
use the full view and turn it off while they run. In Mirror mode the Mac's own screen keeps mirroring what the glasses show,
and Mirror comes back as before at 100%.

### Windows PC next to your Mac
**File › Windows PC…** (or **Windows PC** on the home screen) puts a Windows computer in the Virtual Desktop,
floating beside your Mac's screens.

**See its screen — nothing to install** (Windows 11 Home or Pro):
1. The PC on the same Wi-Fi or network as the Mac.
2. On the PC, open the address the window shows (`https://<your Mac>:8765/pc`) in Edge or Chrome.
3. The browser warns the connection isn't private — the certificate is LensDeck's own. *Advanced → Continue*, once.
4. Click **Share screen** and pick a screen. It appears as one more screen in the Virtual Desktop.

The PC encodes its screen with its own graphics chip (H.264, up to 4K and 60 fps) and the Mac decodes it with its
own; nothing leaves your network. It shows the picture only — use the PC's own keyboard and mouse.

**Control it from the Mac — Remote Desktop** (Windows 11 Pro): turn on *Settings › System › Remote Desktop* on the
PC, add the PC in Microsoft's free **Windows App** on the Mac, start the Virtual Desktop, then click **Put Windows App
on a Virtual Desktop Screen** — the Mac's keyboard and mouse now drive Windows.

### Phone controller
**Phone Controller** on the home screen (or File › Phone Controller…, ⇧⌘P) shows a QR code. Scan it with
your phone (same Wi-Fi), and the phone's browser opens LensDeck's controller page — no app needed. The first
time, the browser says the connection isn't private: the certificate is LensDeck's own, made on your Mac
(phones only let secure pages use the gyroscope). Tap *Advanced → Proceed* (Android) or *Show Details → visit
this website* (iPhone), then **Start**. Hold the phone like a remote, point the top edge at the screen and tap
**◎ Recenter**. It reconnects by itself next time.

| | VR websites | YouTube in VR | Movies | Virtual Desktop, menus |
|---|---|---|---|---|
| Point | Aims the hand controller | Pointer on the control bar | — | Moves the Mac's pointer |
| Trigger | Select (hold = held) | Click | Play / pause | Left button — hold to drag, aim or fire |
| Grip | Squeeze (hold = grab) | Recenter | Recenter | Right button — hold for right-drag |
| A · B | A · B buttons | Play/pause · layout | Play/pause · subtitles | Click · — |
| Thumbstick | Thumbstick | ← → 10 s · ↑ ↓ zoom | ← → 10 s · ↑ ↓ volume · click = playlist | Scroll · click = pointer to the middle |
| ☰ Menu | — | Leave VR | Home screen | Leave the desktop / home |
| ◎ Recenter | Straight ahead | Straight ahead | Straight ahead | Pointer to the middle of its screen |

The **🖱 Touchpad · ⌨** tab makes the phone a touchpad and keyboard for the whole Mac — see
[Lid closed](#lid-closed-just-the-glasses-and-your-phone).

Trigger and grip stay pressed for as long as you hold them, in VR and on the Mac, so you can drag, hold to
aim or fire in games, and grab things in VR. Mouse-look games that hide the pointer get the movement too. If the
pointer and the phone drift apart, tap ◎ or click the thumbstick: the pointer jumps to the middle of the screen
and wherever the phone points now becomes the middle. VR websites that vibrate their controllers make an Android phone vibrate too. Clicking *other* apps with the
phone needs LensDeck turned on in System Settings › Privacy & Security › Accessibility (it asks once); LensDeck's
own windows work without it. Nothing leaves your network.

### Lid closed: just the glasses and your phone
Use the Mac like a pocket computer — lid closed (in a bag or a sleeve), the glasses as its screen and the
phone as its mouse and keyboard:

1. **Once, with the lid open:** allow LensDeck in System Settings › Privacy & Security › **Accessibility**
   (the phone can't control other apps without it), pair the phone, and turn on **Open LensDeck at login**
   (Settings › General).
2. **Plug the Mac into power** (a USB-C power bank works) and connect the glasses. On battery, macOS always puts
   the Mac to sleep when the lid closes — unless you turn on **Closed lid on battery** (Settings › General, asks
   for your password once). LensDeck then puts a closed Mac to sleep itself when you unplug the glasses or the
   battery drops to 8%. Settings › General › *Closed lid* says ✅ when the lid can be closed.
3. **Close the lid.** macOS keeps running on the glasses alone ("closed-display mode"), and LensDeck keeps the
   Mac awake — no sleep, screen saver or lock — while the glasses or the phone are connected.
4. On the phone, switch to **🖱 Touchpad · ⌨**:

| | |
|---|---|
| Slide one finger | Move the pointer |
| Tap · two-finger tap | Click · right-click |
| Two fingers slide | Scroll |
| Three fingers ← → | Next / previous space or full-screen app (like the Mac trackpad) |
| Three fingers ↑ · ↓ | Mission Control · all windows of the current app |
| Three-finger tap | Next window of the current app (⌘\`) |
| Hold still, then slide | Drag (or hold **Left** / **Right**) |
| ⌨ Type | The phone's keyboard, any language |
| ⌘ ⌥ ⌃ ⇧ then a key | Shortcuts (one shot), e.g. ⌘ then *w* |
| Shortcut row | ⌘⇥ apps (tap again to go further), ⌘␣ Spotlight, Mission Control, arrows, ⌘C ⌘V ⌘Z ⌘A ⌘W ⌘T, full screen, ⏯, volume |

Things to know: password fields and the login window ignore typing from other apps (a macOS safeguard), so
after a restart you log in with the lid open, unless you use automatic login. A closed Mac working hard gets
warm: don't zip it into an insulated bag while it's busy.

### Other glasses and head gestures
**Head gestures** (Settings › Glasses): a quick **nod** — down and back up — pauses or plays a movie or
YouTube in VR; a quick **double head-turn** to one side brings the next screen in front in the Virtual
Desktop. Normal looking around is far too slow to trigger them.

**Other glasses (experimental):** LensDeck also reads the motion sensor of **XREAL Air, Air 2, Air 2 Pro
and Air 2 Ultra** (and switches them to 3D by itself), **VITURE Pro 2** and **Rokid Air / Max**. This
is built from the glasses' public protocol documentation and hasn't been tested on every model yet —
if turning your head moves the picture the wrong way, use **Reverse left / right** or **Reverse up /
down** in Settings › Glasses, and please [open an issue](https://github.com/Mr70da/LensDeck/issues)
with your model. Older VITURE models (One, Pro) aren't supported yet.

### Volume
⌘↑ / ⌘↓ change the volume up to **200%** (⌥⌘↓ mutes). Boosted sound is softly limited instead of
crackling. It applies to movies, YouTube and web pages. In 3D mode macOS moves the Mac's sound to its
own speakers; LensDeck keeps its sound on the glasses (headphones and AirPods are left alone).

## Troubleshooting

<details>
<summary><b>The glasses show the same picture as my Mac</b></summary>
They're mirrored. System Settings › Displays › select the glasses › "Use as: Extended display".
</details>

<details>
<summary><b>The movie is squeezed or shows two pictures side by side</b></summary>
The glasses are in 2D, or the format guess is wrong. Press <b>3</b> to switch the glasses to 3D and
<b>M</b> to cycle formats. If the depth looks inside-out, press <b>S</b>.
</details>

<details>
<summary><b>"Glasses not connected" although the picture works</b></summary>
Head tracking and the 2D/3D switch go over USB. Some hubs and adapters pass only video; plug the
glasses straight into the Mac.
</details>

<details>
<summary><b>The view slowly turns by itself</b></summary>
Leave the glasses still on a table for a few seconds after plugging them in: the app measures the
motion sensor's tiny error and remembers it. Press <b>R</b> (or ⌃⌥R) to recenter.
</details>

<details>
<summary><b>Virtual Desktop screens are black</b></summary>
Screen Recording isn't allowed yet: turn on LensDeck in System Settings › Privacy & Security ›
Screen & System Audio Recording and reopen the app.
</details>

<details>
<summary><b>YouTube says "needs yt-dlp", or MKV files don't open</b></summary>
Run <code>brew install yt-dlp ffmpeg</code>. Settings › Tools shows what the app found.
</details>

<details>
<summary><b>I can't find the app's window</b></summary>
Click LensDeck in the Dock, or press <b>⌘1</b> (Window › Bring Window Back to the Mac). The window
comes to the front on the Mac's screen, fully visible.
</details>

<details>
<summary><b>No sound in 3D</b></summary>
macOS switches the Mac's output when the glasses enter 3D. LensDeck routes its own sound to the
glasses; for other apps pick the glasses in Control Center › Sound.
</details>

## How it works

- **3D switch and head tracking:** the RayNeo glasses take simple USB HID commands (3D 3840×1080 on/off)
  and send their motion sensor at 500 Hz. A complementary filter turns that into head orientation and
  learns the gyro's drift while you're still.
- **Movies:** AVFoundation plays the file once; two layers show each eye's half, cropped and scaled.
- **180°/360°:** SceneKit renders a sphere (or YouTube's cubemap, or VR180's half sphere) once per eye
  from the decoded video frames, turned by your head.
- **WebXR:** a small script gives web pages `navigator.xr` with a stereo headset, head pose and two
  emulated controllers; the page draws both eyes side by side.
- **Virtual Desktop:** macOS's virtual display support creates the extra screens, ScreenCaptureKit
  streams them, and SceneKit draws them as panels in 3D with a one-euro filter for steady text.

Code tour and how to contribute: [CONTRIBUTING.md](CONTRIBUTING.md). What's next: [ROADMAP.md](ROADMAP.md).

## Privacy

LensDeck has no accounts, no analytics and sends nothing about you anywhere. Web pages you open in its
browser are loaded like in Safari, and YouTube videos are downloaded by yt-dlp straight from YouTube.
Screen Recording is used only to show your virtual screens on the glasses; nothing is saved.
The once-a-day update check only reads LensDeck's latest release from GitHub (turn it off in Settings › General);
it sends nothing about you or your Mac beyond what any web request does.

## 💜 Support the project

If LensDeck makes your glasses more fun, **⭐ star the repo** — it helps other glasses owners find it.
Bugs and ideas are welcome in [Issues](https://github.com/Mr70da/LensDeck/issues); pull requests too
(see [CONTRIBUTING.md](CONTRIBUTING.md)).

## Credits and license

MIT License — see [LICENSE](LICENSE).

- RayNeo USB protocol: [rayneo-pin](https://github.com/Fuut4/rayneo-pin) by Fuut4 (MIT)
- YouTube downloads: [yt-dlp](https://github.com/yt-dlp/yt-dlp) · format conversion: [FFmpeg](https://ffmpeg.org)

LensDeck is an independent project, not affiliated with or endorsed by RayNeo, TCL, YouTube or
Apple. The Virtual Desktop uses a macOS interface Apple doesn't document; a future macOS update
could change it.
