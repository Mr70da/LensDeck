import AppKit
import simd
import AVFoundation
import UniformTypeIdentifiers

/// The player window: a normal macOS window (⌘Tab, move, resize, minimize, full screen).
final class PlayerWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let player = AVPlayer()
    var window: PlayerWindow!
    var stereoView: StereoView!
    var vrView: VRView!
    private var container: NSView!
    private var browser: BrowserView?
    private var home: HomeView!
    private var homeVisible: Bool { home?.superview != nil }
    private var browsing = false
    private let headTracker = HeadTracker()
    private var fetcher: YouTubeFetcher?
    /// Set when a YouTube video tells us its layout; overrides the file-name guess.
    private var forcedVR: VRMode?
    private var forcedStereo: StereoMode?
    private var displayName: String?
    /// 360/180 layout of the current video, nil for normal (flat or 3D) movies.
    private var vrMode: VRMode? { didSet { applyVR() } }

    private var currentURL: URL?
    /// Subtitles, remembered position and end-of-movie for the movie playing.
    private var movieSession: MovieSession!
    /// Where to continue the movie being opened (seconds), applied once it's ready.
    private var resumeAt: Double?
    private var resumedRecently = false
    // Phone controller
    private let phone = PhoneRemote()
    private var phoneWindow: PhoneControllerWindow?
    /// A Windows PC's screen, shared from its browser, shown in the Virtual Desktop.
    private let pcStream = PCStream()
    private var pcWindow: WindowsPCWindow?
    private var lastPhone = PhoneState()
    private var phoneAim: (yaw: Double, pitch: Double)?
    private var phoneRepeatAt = Date.distantPast
    private var askedAccessibility = false
    /// When the phone last sent anything, so a held button is let go if the phone goes quiet (screen off, Wi-Fi gone).
    private var lastPhoneAt = Date.distantPast
    private var phoneWatchdog: Timer?
    /// The Mac's pointer and keyboard, driven by the phone (air mouse, touchpad, keyboard).
    private let macInput = MacInput()
    /// No sleep while the glasses or the phone are in use (also lets the lid stay closed).
    private let keepAwake = KeepAwake()
    /// A smaller 2D glasses screen in plain Extend use (Settings › Glasses › 2D screen size).
    private let screenSize = GlassesScreenSize()
    /// The movie is an iPhone / Vision Pro spatial video (two pictures, one per eye).
    private var isSpatial = false
    /// Theater mode: normal and 3D movies on a screen inside a cinema room (C).
    private var theaterOn = Settings.theater
    /// The next episode about to start (Esc cancels).
    private var upNext: URL?
    /// Playlist panel (L): the folder's movies and the highlighted row; nil = closed.
    private var playlist: (items: [URL], selected: Int)?
    private var pendingURL: URL?
    private var didGuessMode = false
    /// Where the window should go once the current full-screen exit finishes.
    private var pendingMove: (screen: NSScreen, fullScreen: Bool)?
    /// A 3D/360 movie puts the window full screen on the glasses once; after that it stays where you put it.
    private var presentedCurrentMovie = false
    private var wantGlassesWhenReady = false
    // WebXR in the browser
    private var xrActive = false
    private var xrWasFullScreen = false
    /// Where the window was before VR (screen and frame), to put it back there afterwards.
    private var xrWindowBefore: (screenID: CGDirectDisplayID?, frame: NSRect)?
    private var xrAudioOnGlasses = false
    private var pointerLocked = false
    // Virtual desktop
    private var workspace: Workspace?
    /// The glasses' picture while the virtual desktop runs (not a full-screen Space: see GlassesOutputWindow).
    private var outputWindow: GlassesOutputWindow?
    private var mainWindowHidden = false
    /// 0…2 (1 = 100%); above 1 is boosted by AudioBoost. Remembered between launches.
    private var volume: Float = UserDefaults.standard.object(forKey: "volume") as? Float ?? 1
    private var volumeBeforeMute: Float = 1
    private var mouseMonitor: Any?
    private var sizeObs: NSKeyValueObservation?
    private var statusObs: NSKeyValueObservation?
    private var keyMonitor: Any?
    private var signalSources: [DispatchSourceSignal] = []
    private let glasses = Glasses()
    private var weSwitchedTo3D = false
    private var remuxer: Remuxer?
    private var quitPresses: [Date] = []

    /// Quit after three presses of Esc or Q within 2 seconds, so a stray key doesn't end the movie.
    private func quitKeyPressed(_ key: String) {
        let now = Date()
        quitPresses = quitPresses.filter { now.timeIntervalSince($0) < 2 } + [now]
        let left = 3 - quitPresses.count
        if left <= 0 {
            NSApp.terminate(nil)
        } else {
            stereoView.flash("Press \(key) \(left) more time\(left == 1 ? "" : "s") to quit", duration: 2)
        }
    }

    private let helpText = "Space play/pause · ←/→ 10s · ↑/↓ 1min · N/P next/previous · L playlist · T subtitles (Z/X timing) · C theater · M format · V 360/180 · R recenter · −/= zoom · S swap eyes · [ ] depth\n⌘↑/⌘↓ volume (to 200%) · ⌥⌘↓ mute · Drag move · scroll zoom · double-click/0 reset · F full screen · D next screen · B browse YouTube · 3 glasses 2D/3D · O open · Esc/Q ×3 quit"

    // MARK: Launch

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMenu()

        AudioBoost.apply(volume: volume, to: player)
        player.appliesMediaSelectionCriteriaAutomatically = false   // no burned-in subtitles across both eyes

        stereoView = StereoView(player: player)
        stereoView.onOpenURL = { [weak self] in self?.open($0) }
        stereoView.onClick = { [weak self] in
            guard let self, !self.browsing else { return }           // clicks belong to the web page
            if self.player.currentItem == nil {
                self.stereoView.flash("Press O to open a movie, or B to browse YouTube and VR websites", duration: 3)
            } else {
                self.togglePlay()
            }
        }
        stereoView.depthShift = CGFloat(UserDefaults.standard.double(forKey: "depthShift"))
        stereoView.swapEyes = Settings.swapEyes
        stereoView.onDrag = { [weak self] dx, dy in
            guard let self else { return }
            if self.vrMode != nil {
                self.vrView.dragYaw += Float(dx) * 0.004      // drag the world: right drag turns the view left
                self.vrView.dragPitch = max(-1.4, min(1.4, self.vrView.dragPitch - Float(dy) * 0.004))
            } else {
                // Move the movie picture; in a 3D window each eye is half the width, so follow the mouse 1:1.
                self.stereoView.panOffset.x += dx
                self.stereoView.panOffset.y += dy
            }
        }
        stereoView.onZoom = { [weak self] amount in
            guard let self else { return }
            if self.vrMode != nil {
                self.vrView.fieldOfView = min(max(self.vrView.fieldOfView * (1 - amount), 30), 100)
            } else {
                self.stereoView.zoom = min(max(self.stereoView.zoom * (1 + amount), 0.3), 4)
            }
        }
        stereoView.onDoubleClick = { [weak self] in self?.resetView() }

        movieSession = MovieSession(player: player, view: stereoView)
        movieSession.onFinished = { [weak self] in self?.movieFinished() }
        stereoView.subtitleScale = CGFloat(Settings.subtitleSize)
        headTracker.gestures.onNod = { [weak self] in self?.nodded() }
        phone.onState = { [weak self] in self?.phoneState($0) }
        // An update found in the background waits until you're not watching anything or in VR.
        Updater.shared.canInterrupt = { [weak self] in
            guard let self else { return true }
            return self.workspace == nil && !self.xrActive && (self.homeVisible || self.player.timeControlStatus != .playing)
        }
        Updater.shared.startAutomaticChecks()
        phone.onRecenter = { [weak self] in self?.phoneRecenter() }
        phone.onConnectionChange = { [weak self] name in
            guard let self else { return }
            if name == nil { self.releasePhoneButtons(); self.macInput.releaseAll() }
            self.updateKeepAwake()
            self.phoneWindow?.update(url: self.phone.url, phone: name, error: self.phone.error)
            if self.homeVisible { self.refreshHome() }
            if let name { self.flashAnywhere("📱 \(name) connected — point and press the trigger") }
        }
        phone.onPCFrame = { [weak self] in self?.pcStream.receive($0) }
        pcStream.requestKeyFrame = { [weak self] in self?.phone.requestPCKeyFrame() }
        phone.onPC = { [weak self] name in
            guard let self else { return }
            self.pcStream.reset()
            self.workspace?.setExtraScreen(name == nil ? nil : self.pcStream)
            if name != nil { self.phone.requestPCKeyFrame() }
            self.updatePCWindow()
            self.flashAnywhere(name == nil ? "Windows PC disconnected" : "🖥 Your PC is sharing its screen")
        }
        if Settings.phoneController { phone.start() }
        phone.onInput = { [weak self] in self?.phoneInput($0) }
        macInput.ownWindow = { [weak self] type, p, clicks in self?.postInOwnWindow(type, at: p, clicks: clicks) ?? false }
        macInput.needAccess = { [weak self] in self?.askForAccessibility() }
        updateKeepAwake()
        Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.updateKeepAwake(); self?.screenSize.sync() }
        screenSize.glassesScreen = { [weak self] in self?.glassesScreen() }
        // Movies, VR websites and the Virtual Desktop use the glasses themselves: the normal full screen then.
        screenSize.isBlocked = { [weak self] in
            guard let self else { return true }
            return self.workspace != nil || self.xrActive || self.player.currentItem != nil
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.screenSize.sync() }
        browserHaptics = { [weak self] ms in self?.phone.vibrate(milliseconds: ms) }
        headTracker.gestures.onDoubleTurn = { [weak self] side in self?.doubleTurned(side) }

        vrView = VRView(player: player)
        vrView.headTracker = headTracker
        vrView.fieldOfView = CGFloat(Settings.vrFieldOfView)
        vrView.swapEyes = Settings.swapEyes
        vrView.isHidden = true
        container = NSView()
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.black.cgColor
        for v in [vrView!, stereoView!] as [NSView] {
            v.autoresizingMask = [.width, .height]
            container.addSubview(v)
        }

        window = PlayerWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 720),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = "LensDeck"
        window.backgroundColor = .black
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.managed, .fullScreenPrimary]
        window.contentMinSize = NSSize(width: 480, height: 270)
        window.delegate = self
        home = HomeView(frame: .zero)
        home.autoresizingMask = [.width, .height]
        home.onAction = { [weak self] in self?.homeAction($0) }
        window.contentView = container
        vrView.frame = container.bounds
        stereoView.frame = container.bounds
        if !window.setFrameUsingName("PlayerWindow") { window.center() }   // last size and place
        window.setFrameAutosaveName("PlayerWindow")
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(stereoView)
        NSApp.activate(ignoringOtherApps: true)

        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)

        // Quit cleanly (glasses back to 2D) when stopped from Terminal, by logout, or by `kill`.
        for sig in [SIGTERM, SIGINT, SIGHUP] {
            signal(sig, SIG_IGN)
            let src = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            src.setEventHandler { NSApp.terminate(nil) }
            src.resume()
            signalSources.append(src)
        }

        window.acceptsMouseMovedEvents = true
        mouseMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged, .scrollWheel]
        ) { [weak self] event in
            guard let self, self.xrActive, let b = self.browser else { return event }
            if event.type == .scrollWheel {
                let dy = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * 10
                if dy != 0 { b.showXRMessage(String(format: "Zoom %.2f×", b.zoomXR(by: 1 + dy * 0.004))) }
                return nil
            }
            b.addAim(dx: event.deltaX, dy: event.deltaY)
            return event
        }
        AudioRouting.observeChanges { [weak self] in self?.routeAudio() }
        // Track the head from launch: while the glasses lie still the gyro's error gets measured,
        // so 360 video and VR don't drift sideways later.
        headTracker.start()
        routeAudio()

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return self.handleKey(event) ? nil : event
        }

        NotificationCenter.default.addObserver(self, selector: #selector(settingsChanged), name: Settings.changed, object: nil)
        // Home's status chips (glasses, head tracking) follow what's plugged in.
        let homeTimer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            guard let self, self.homeVisible, NSApp.isActive else { return }
            self.refreshHome()
        }
        RunLoop.main.add(homeTimer, forMode: .common)
        if !Settings.setupDone {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.showSetupGuide(nil) }
        }

        if let url = pendingURL {
            pendingURL = nil
            open(url)
        } else {
            showHome()
        }
        announceScreen()
    }

    /// Finder "Open With", or dropping a file on the Dock icon.
    func application(_ sender: NSApplication, open urls: [URL]) {
        guard let url = urls.first else { return }
        if stereoView == nil { pendingURL = url } else { open(url) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        // Always hand the glasses back in 2D: a 3D desktop is unusable, and they may have been
        // left in 3D by an earlier run that didn't get to clean up.
        if glasses.isConnected, weSwitchedTo3D || glassesIn3D() { glasses.setMode3D(false) }
        lockPointer(false)   // never leave the Mac's pointer frozen
        workspace?.stop()     // remove the virtual screens (their windows go back to the Mac's screen)
        screenSize.stop(immediately: true)
        remuxer?.cancel()
        fetcher?.cancel()
        movieSession?.save()
        headTracker.stop()
    }

    // MARK: Audio

    /// In 3D, macOS moves the Mac's output to its built-in speakers and gives the glasses a new audio
    /// device. If you were listening on the glasses (or macOS fell back to the speakers), keep sound on
    /// the glasses' current device. Headphones/AirPods are left alone. In 2D, use the Mac's normal output.
    private func routeAudio() {
        var target: String?
        if glassesIn3D(), let glassesAudio = AudioRouting.glassesDevice(screenName: glassesScreen()?.localizedName) {
            let current = AudioRouting.defaultOutput()
            if current == nil || current!.builtIn || current!.id == glassesAudio.id { target = glassesAudio.uid }
        }
        if player.audioOutputDeviceUniqueID != target { player.audioOutputDeviceUniqueID = target }
        // Web pages can't be routed per app, so during WebXR the Mac's output follows the glasses
        // (macOS moves it to the speakers in 3D). It moves back by itself when the glasses return to 2D.
        if xrActive, xrAudioOnGlasses, glassesIn3D(),
           let g = AudioRouting.glassesDevice(screenName: glassesScreen()?.localizedName),
           AudioRouting.defaultOutput()?.id != g.id {
            AudioRouting.setDefaultOutput(g.id)
        }
    }

    // MARK: Screens

    private func glassesIn3D() -> Bool {
        NSScreen.screens.contains { $0.frame.width / max($0.frame.height, 1) >= 3 }
    }

    private func toggleGlasses3D() {
        guard glasses.isConnected else {
            stereoView.flash("Glasses not found over USB — plug them into the Mac directly.", duration: 4)
            return
        }
        let to3D = !glassesIn3D()
        if glasses.setMode3D(to3D) {
            weSwitchedTo3D = to3D
            stereoView.flash(to3D ? "Switching glasses to 3D…" : "Switching glasses to 2D…")
        } else {
            stereoView.flash("Couldn't send the 2D/3D command to the glasses.", duration: 4)
        }
    }

    /// Test hook (`-testGlassesScreen YES`): a fake 1920×1080 "glasses" display, to try the 2D screen size without glasses.
    /// `-testGlassesScreen YES`; then `notifyutil`-style distributed notifications "io.github.mr70da.lensdeck.testUnplug"
    /// / "…testPlug" take the fake glasses away and bring them back.
    private lazy var testGlasses: VirtualDisplay? = {
        guard UserDefaults.standard.bool(forKey: "testGlassesScreen") else { return nil }
        let dnc = DistributedNotificationCenter.default()
        dnc.addObserver(forName: .init("io.github.mr70da.lensdeck.testUnplug"), object: nil, queue: .main) { [weak self] _ in
            self?.testGlassesGone = true; self?.testGlasses = nil
        }
        dnc.addObserver(forName: .init("io.github.mr70da.lensdeck.testPlug"), object: nil, queue: .main) { [weak self] _ in
            self?.testGlassesGone = false; self?.testGlasses = Self.makeTestGlasses()
        }
        return Self.makeTestGlasses()
    }()
    private var testGlassesGone = false
    private static func makeTestGlasses() -> VirtualDisplay? {
        guard let d = VirtualDisplay(index: 5, name: "Test Glasses") else { return nil }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { d.setResolution(width: 1920, height: 1080) }
        return d
    }

    private func glassesScreen() -> NSScreen? {
        if UserDefaults.standard.bool(forKey: "testGlassesScreen") { return testGlassesGone ? nil : testGlasses?.screen }
        let virtual = Set((workspace?.displays.map(\.displayID) ?? []) + [screenSize.displayID].compactMap { $0 })
        let screens = NSScreen.screens.filter { !virtual.contains($0.displayID) && !$0.localizedName.hasPrefix("Glasses Screen") }
        if let s = screens.first(where: { $0.localizedName.localizedCaseInsensitiveContains("rayneo") }) { return s }
        // RayNeo glasses call themselves "SmartGlasses"; with the lid closed they're the only screen.
        if let s = screens.first(where: { $0.localizedName.localizedCaseInsensitiveContains("glasses") && !$0.localizedName.hasPrefix("Test") }),
           CGDisplayIsBuiltin(s.displayID) == 0 { return s }
        if let s = screens.first(where: { $0.frame.width / $0.frame.height >= 3 }) { return s }   // 3840x1080
        if screens.count > 1 { return screens[1] }   // any external display
        return nil
    }

    private var isFullScreen: Bool { window.styleMask.contains(.fullScreen) }

    private func relayout() {
        stereoView.relayout()
        vrView?.needsLayout = true
    }

    /// Puts the window on `screen`, in macOS full screen there or as a normal window.
    private func show(on screen: NSScreen, fullScreen: Bool) {
        if isFullScreen {
            if window.screen == screen {
                if !fullScreen { window.toggleFullScreen(nil) }
                return
            }
            pendingMove = (screen, fullScreen)   // leave full screen first; windowDidExitFullScreen continues
            window.toggleFullScreen(nil)
            return
        }
        var moved = false
        if window.screen != screen {
            let v = screen.visibleFrame
            let w = min(window.frame.width, v.width), h = min(window.frame.height, v.height)
            window.setFrame(NSRect(x: v.midX - w / 2, y: v.midY - h / 2, width: w, height: h), display: true)
            moved = true
        }
        guard fullScreen else { return }
        // macOS ignores a full-screen request made while the window is still settling on its new screen.
        DispatchQueue.main.asyncAfter(deadline: .now() + (moved ? 0.4 : 0)) { [weak self] in
            guard let self, !self.isFullScreen else { return }
            self.window.toggleFullScreen(nil)
        }
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        guard let move = pendingMove else { return }
        pendingMove = nil
        DispatchQueue.main.async { self.show(on: move.screen, fullScreen: move.fullScreen) }
    }

    func windowDidEnterFullScreen(_ notification: Notification) { announceScreen() }

    @objc func moveToNextScreen(_ sender: Any?) {
        let screens = NSScreen.screens
        guard screens.count > 1 else { stereoView.flash("Only one screen — set the glasses to Extend, not Mirror", duration: 3); return }
        let current = window.screen.flatMap { screens.firstIndex(of: $0) } ?? 0
        show(on: screens[(current + 1) % screens.count], fullScreen: isFullScreen)
    }

    /// Full screen on the glasses, once per 3D/360 movie (you can leave with F or the green button).
    private func presentOnGlasses() {
        guard !presentedCurrentMovie, let g = glassesScreen(), g.frame.width / g.frame.height >= 3 else { return }
        presentedCurrentMovie = true
        if window.screen == g, isFullScreen { return }
        show(on: g, fullScreen: true)
    }

    @objc private func screensChanged() {
        updateKeepAwake()
        // Fires when the glasses switch 2D <-> 3D (1920x1080 <-> 3840x1080) or get plugged in.
        relayout()
        refitOutputWindow()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.refitOutputWindow() }
        if homeVisible { DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in self?.refreshHome() } }
        routeAudio()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self else { return }
            self.relayout()
            self.routeAudio()
            self.screenSize.sync()
            self.placeWorkspace()
            if !self.xrActive, self.workspace == nil, !self.isFullScreen, self.window.isVisible,
               !NSScreen.screens.contains(where: { $0.visibleFrame.intersection(self.window.frame).height >= 60 }) {
                self.bringWindowBack(to: self.window.screen ?? NSScreen.screens.first)   // fell off every screen
            }
            if self.wantGlassesWhenReady, self.glassesIn3D() {
                self.wantGlassesWhenReady = false
                self.presentOnGlasses()
            } else {
                self.announceScreen()
            }
        }
    }

    private func announceScreen() {
        guard let s = window.screen else { return }
        if stereoView.isStereoScreen {
            stereoView.flash("\(s.localizedName): 3D (\(Int(s.frame.width))×\(Int(s.frame.height)))")
        } else if player.currentItem != nil, stereoView.mode != .flat || vrMode != nil {
            stereoView.flash("Window preview — left eye only.\nF full screen · D move to the glasses · 3 glasses 2D/3D", duration: 4)
        }
    }

    // MARK: Playback

    @objc func openDocument(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.movie, .audiovisualContent]
            + Remuxer.extensions.compactMap { UTType(filenameExtension: $0) }
        panel.allowsMultipleSelection = false
        let result = panel.runModal()
        if result == .OK, let url = panel.url { open(url) }
    }

    func open(_ url: URL) {
        open(url, vr: nil, stereo: nil, name: nil)
    }

    private func open(_ url: URL, vr: VRMode?, stereo: StereoMode?, name: String?) {
        if workspace != nil { stopWorkspace(showHome: false) }
        hideHome()
        if browsing { closeBrowser(showHomeIfIdle: false) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.screenSize.sync() }
        // Our own recent list (macOS's recent documents skips types like MKV); newest first, 8 kept.
        var recent = UserDefaults.standard.stringArray(forKey: "recentMovies") ?? []
        recent.removeAll { $0 == url.path }
        UserDefaults.standard.set(Array(([url.path] + recent).prefix(8)), forKey: "recentMovies")
        remuxer?.cancel()
        remuxer = nil
        movieSession.save()
        closePlaylist()
        upNext = nil
        resumeAt = Settings.resume ? PlaybackMemory.position(url) : nil
        forcedVR = vr
        forcedStereo = stereo
        displayName = name
        presentedCurrentMovie = false
        stereoView.panOffset = .zero
        stereoView.zoom = 1
        window.title = name ?? url.lastPathComponent
        // Local files from VR cameras and YouTube downloads can carry 180/360 metadata themselves.
        if vr == nil, stereo == nil, !Remuxer.needsRemux(url),
           let info = SphericalInfo.read(url), !info.projection.isEmpty {
            forcedVR = info.vrMode
        }
        currentURL = url
        didGuessMode = false
        NSDocumentController.shared.noteNewRecentDocumentURL(url)

        guard Remuxer.needsRemux(url) else { return play(url) }
        if let cached = Remuxer.cached(url) { return play(cached) }

        player.replaceCurrentItem(with: nil)
        let name = url.lastPathComponent
        stereoView.flash("Preparing \(name)…", duration: 600)
        let r = Remuxer()
        remuxer = r
        r.convert(url, progress: { [weak self] pct in
            guard let self, self.remuxer === r else { return }
            self.stereoView.flash("Preparing \(name)… \(Int(pct * 100))%\n(first time only — no quality loss)", duration: 600)
        }, completion: { [weak self] result in
            guard let self, self.remuxer === r else { return }
            self.remuxer = nil
            switch result {
            case .success(let mp4): self.play(mp4)
            case .failure(let error):
                self.stereoView.flash(error.localizedDescription, duration: 10)
                self.showHomeLater()
            }
        })
    }

    /// `url` is what AVFoundation plays; `currentURL` stays the original file (its name drives the format guess).
    private func play(_ url: URL) {
        let item = AVPlayerItem(asset: AVURLAsset(url: url))
        sizeObs = item.observe(\.presentationSize, options: [.initial, .new]) { [weak self] item, _ in
            let size = item.presentationSize
            DispatchQueue.main.async { self?.videoSizeChanged(size) }
        }
        statusObs = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                if item.status == .readyToPlay, let t = self.resumeAt {
                    self.resumeAt = nil
                    self.player.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
                    self.resumedRecently = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                        self.stereoView.flash("Continuing at \(self.timeString(at: t))\n⌫ to start from the beginning", duration: 4)
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 30) { self.resumedRecently = false }
                }
                if item.status == .failed {
                    self.stereoView.flash("Can't play this file.\n\(item.error?.localizedDescription ?? "")", duration: 8)
                }
            }
        }
        movieSession.begin(original: currentURL ?? url, item: item)
        isSpatial = false
        // iPhone spatial videos: AVFoundation can give us both eyes (macOS 14.2+).
        if #available(macOS 14.2, *) {
            let asset = item.asset
            Task { @MainActor [weak self] in
                guard await SpatialTextureSource.isSpatial(asset), let self, self.player.currentItem === item else { return }
                self.isSpatial = true
                self.applySpatial(announce: true)
            }
        }

        AudioBoost.attach(to: item)
        player.replaceCurrentItem(with: item)
        routeAudio()
        player.play()
        NSCursor.setHiddenUntilMouseMoves(true)
    }

    private func videoSizeChanged(_ size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        stereoView.videoSize = size
        if !didGuessMode, let url = currentURL {
            didGuessMode = true
            let name = displayName ?? url.lastPathComponent
            if let vr = forcedVR ?? (forcedStereo == nil ? VRMode.guess(fileName: name, size: size) : nil) {
                vrMode = vr
                stereoView.flash("\(name)\n\(vr.name) · \(Int(size.width))×\(Int(size.height)) · turn your head to look around · R recenter · V to change", duration: 5)
            } else {
                vrMode = nil
                stereoView.mode = forcedStereo ?? StereoMode.guess(fileName: name, size: size)
                if isSpatial { applySpatial(announce: false) } else if theaterOn { applyTheater() }
                stereoView.flash("\(name)\n\(stereoView.mode.rawValue) · \(Int(size.width))×\(Int(size.height)) · M format · C theater", duration: 4)
            }
            switchGlassesTo3DIfNeeded()
        }
    }

    /// Only once a 3D movie actually starts: put the glasses into 3D (3840x1080).
    /// screensChanged() then moves the window onto them. 2D movies leave the glasses alone.
    private func switchGlassesTo3DIfNeeded() {
        guard player.currentItem != nil, stereoView.mode != .flat || vrMode != nil else { return }
        guard Settings.autoGlasses3D else { if glassesIn3D() { presentOnGlasses() }; return }
        if glassesIn3D() { presentOnGlasses(); return }
        guard glasses.isConnected, !presentedCurrentMovie else { return }
        if glasses.setMode3D(true) {
            weSwitchedTo3D = true
            wantGlassesWhenReady = true   // screensChanged() moves the window once the glasses report 3840x1080
        }
    }

    // MARK: 360 / 180

    private func applyVR() {
        vrView.mode = vrMode
        vrView.swapEyes = stereoView.swapEyes
        vrView.isHidden = vrMode == nil
        stereoView.vrActive = vrMode != nil
        guard vrMode != nil else { return }
        headTracker.start()
        vrView.resetDrag()
        // Straight ahead = wherever you look once the tracker has settled.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.headTracker.recenter() }
    }

    private func cycleVR() {
        let all = VRMode.all
        if let m = vrMode, let i = all.firstIndex(of: m) {
            vrMode = i + 1 < all.count ? all[i + 1] : nil
        } else {
            vrMode = all[0]
        }
        stereoView.flash(vrMode.map { "360/180: \($0.name)" } ?? "360/180 off · \(stereoView.mode.rawValue)")
        switchGlassesTo3DIfNeeded()
    }

    /// Picture back to the middle at normal size (360: straight ahead).
    private func resetView() {
        if vrMode != nil { recenterView(); return }
        stereoView.panOffset = .zero
        stereoView.zoom = 1
        stereoView.flash("Picture reset", duration: 1)
    }

    private func recenterView() {
        headTracker.recenter()
        vrView.resetDrag()
        stereoView.flash(headTracker.isActive ? "Recentered" : "Recentered · no head tracking (glasses not on USB)", duration: 1.5)
    }

    private func zoom(_ delta: CGFloat) {
        vrView.fieldOfView = min(max(vrView.fieldOfView + delta, 30), 100)
        Settings.vrFieldOfView = Double(vrView.fieldOfView)
        stereoView.flash("Field of view \(Int(vrView.fieldOfView))°", duration: 1.2)
    }

    // MARK: YouTube

    @objc func toggleBrowser(_ sender: Any?) {
        browsing ? closeBrowser() : openBrowser()
    }

    private func openBrowser() {
        if workspace != nil { stopWorkspace(showHome: false) }
        hideHome()
        player.pause()
        // Web pages need the normal 2D screen; 3D would stretch them across both eyes.
        if glasses.isConnected, glassesIn3D(), glasses.setMode3D(false) { weSwitchedTo3D = false }
        let b = browser ?? BrowserView(frame: container.bounds)
        if browser == nil {
            b.autoresizingMask = [.width, .height]
            b.onWatch = { [weak self] id, hint in self?.watchYouTube(id: id, hint: hint) }
            b.onClose = { [weak self] in self?.closeBrowser() }
            b.onXRStart = { [weak self] done in self?.startWebXR(done) ?? done("app closed") }
            b.onXREnd = { [weak self] in self?.endWebXR() }
            b.onXRRecenter = { [weak self] in self?.headTracker.recenter() }
            b.webVolume = volume
            b.poseProvider = { [weak self] in self?.headTracker.orientation ?? simd_quatf(ix: 0, iy: 0, iz: 0, r: 1) }
            browser = b
        }
        b.frame = container.bounds
        b.resumeMedia()
        container.addSubview(b)
        browsing = true
        NSCursor.unhide()
        b.focus()
    }

    // MARK: WebXR

    /// A page entered VR: glasses to 3D, window full screen on them, head tracking on.
    /// `done` answers the page once the glasses show 3840x1080 (or after a few seconds regardless).
    private func startWebXR(_ done: @escaping (String?) -> Void) {
        xrActive = true
        screenSize.sync()
        xrWasFullScreen = isFullScreen
        xrWindowBefore = (window.screen?.displayID, window.frame)
        xrAudioOnGlasses = AudioRouting.defaultOutput().map {
            $0.id == AudioRouting.glassesDevice(screenName: glassesScreen()?.localizedName)?.id
        } ?? false
        headTracker.start()
        NSCursor.setHiddenUntilMouseMoves(true)
        if !glassesIn3D(), glasses.isConnected, glasses.setMode3D(true) { weSwitchedTo3D = true }

        var waited = 0.0, moved = false
        func check() {
            guard xrActive else { return done("VR was cancelled") }
            if let g = glassesScreen(), g.frame.width / g.frame.height >= 3, !moved {
                moved = true
                show(on: g, fullScreen: true)
            }
            let ready = window.frame.width / max(window.frame.height, 1) >= 3 && isFullScreen
            if ready || waited >= 5 {
                // Let the page's first frames land after the full-screen animation.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                    done(nil)
                    self?.lockPointer(true)
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.headTracker.recenter() }
                routeAudio()
                return
            }
            waited += 0.25
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { check() }
        }
        check()
    }

    /// While in VR the mouse is a hand controller: the pointer is hidden and held in the middle of the
    /// window (so it can't wander off the glasses), and its movement aims the laser instead.
    private func lockPointer(_ on: Bool) {
        guard on != pointerLocked else { return }
        pointerLocked = on
        if on {
            let f = window.frame
            if let main = NSScreen.screens.first {   // Quartz coordinates: origin top-left of the main screen
                CGWarpMouseCursorPosition(CGPoint(x: f.midX, y: main.frame.maxY - f.midY))
            }
            CGAssociateMouseAndMouseCursorPosition(0)
            NSCursor.hide()
        } else {
            CGAssociateMouseAndMouseCursorPosition(1)
            NSCursor.unhide()
        }
    }

    func applicationDidResignActive(_ notification: Notification) { lockPointer(false) }   // ⌘Tab away: pointer back
    func applicationDidBecomeActive(_ notification: Notification) { if xrActive { lockPointer(true) } }

    private func endWebXR() {
        guard xrActive else { return }
        xrActive = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.screenSize.sync() }
        lockPointer(false)
        if glasses.isConnected, glassesIn3D(), glasses.setMode3D(false) { weSwitchedTo3D = false }
        if !xrWasFullScreen, isFullScreen { window.toggleFullScreen(nil) }
        NSCursor.unhide()
        returnWindowToGlasses(wasFullScreen: xrWasFullScreen) { [weak self] in self?.browser?.focus() }
    }

    /// After 3D: the glasses shrink back to 1920 wide and macOS leaves full screen slowly, so it can't put
    /// the window back where it was: it landed on the glasses (below the Mac's screen, so it seemed to
    /// vanish under the Dock) or under the menu bar. Wait until full screen has really ended and the
    /// screens have settled (up to 6 s), then put the window back where it was before VR, in front.
    private func returnWindowToGlasses(wasFullScreen wasFull: Bool, then: @escaping () -> Void) {
        var waited = 0.0
        func attempt() {
            guard !xrActive, workspace == nil else { return }
            let settled = wasFull || !isFullScreen
            if !settled && waited < 6 {
                waited += 0.25
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { attempt() }
                return
            }
            if !wasFull && isFullScreen { window.toggleFullScreen(nil) }   // still stuck: try once more
            DispatchQueue.main.asyncAfter(deadline: .now() + (settled ? 0.3 : 1.2)) { [weak self] in
                guard let self, !self.xrActive, self.workspace == nil else { return }
                // Back where it was before VR (usually the Mac's screen); else on the glasses.
                if !wasFull, let before = self.xrWindowBefore,
                   let screen = NSScreen.screens.first(where: { $0.displayID == before.screenID }),
                   screen.visibleFrame.contains(before.frame) {
                    self.window.setFrame(before.frame, display: true)
                    self.bringWindowBack()
                } else {
                    self.bringWindowBack(to: wasFull ? nil : (self.glassesScreen() ?? NSScreen.screens.first))
                }
                self.xrWindowBefore = nil
                then()
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { attempt() }
    }

    /// Shows the window in front on the desktop you're looking at, inside `screen`'s visible area (below
    /// the menu bar, above the Dock). With no screen given it stays where it is if it's fully reachable.
    private func bringWindowBack(to screen: NSScreen? = nil) {
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.collectionBehavior.insert(.moveToActiveSpace)
        window.makeKeyAndOrderFront(nil)
        NSApp.unhide(nil)
        NSApp.activate(ignoringOtherApps: true)
        if !isFullScreen {
            let target = screen ?? window.screen ?? NSScreen.main ?? NSScreen.screens[0]
            let v = target.visibleFrame, f = window.frame
            let reachable = screen == nil && NSScreen.screens.contains { $0.visibleFrame.contains(f) }
            if !reachable {
                let w = min(max(f.width, 640), v.width), h = min(max(f.height, 400), v.height)
                window.setFrame(NSRect(x: v.midX - w / 2, y: v.midY - h / 2, width: w, height: h), display: true)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.window.collectionBehavior.remove(.moveToActiveSpace)
        }
    }

    /// Window › Bring Window Back (⌘1), and clicking the app in the Dock: the window on the Mac's screen.
    @objc func bringWindowBackToMac(_ sender: Any?) {
        guard workspace == nil else { return }
        if isFullScreen, window.screen != NSScreen.screens.first { window.toggleFullScreen(nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in self?.bringWindowBack(to: NSScreen.screens.first) }
            return
        }
        bringWindowBack(to: isFullScreen ? nil : NSScreen.screens.first)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard workspace == nil, !xrActive else { return true }
        bringWindowBack()
        return false
    }

    private func closeBrowser(showHomeIfIdle: Bool = true) {
        browser?.endXR()
        guard browsing, let b = browser else { return }
        b.suspendMedia()
        b.removeFromSuperview()
        browsing = false
        window.makeFirstResponder(stereoView)
        if showHomeIfIdle, isIdle { showHome() }
    }

    /// Nothing playing, downloading or converting.
    private var isIdle: Bool { player.currentItem == nil && fetcher == nil && remuxer == nil }

    // MARK: Virtual desktop

    @objc func toggleWorkspace(_ sender: Any?) { workspace == nil ? startWorkspace() : stopWorkspace() }

    /// Extra screens floating in front of you on the glasses (see Workspace).
    private func startWorkspace() {
        guard workspace == nil else { return }
        guard DisplayCapture.hasPermission || DisplayCapture.requestPermission() else {
            askForScreenRecording()
            return
        }
        if browsing { closeBrowser(showHomeIfIdle: false) }
        hideHome()
        player.pause()
        let w = Workspace(headTracker: headTracker)
        w.glassesDisplay = { [weak self] in self?.glassesScreen()?.displayID }
        w.onExit = { [weak self] in self?.stopWorkspace() }
        w.onError = { [weak self] msg in self?.workspace?.view.flash(msg, duration: 6) }
        workspace = w
        screenSize.sync()   // the Virtual Desktop takes over the glasses (and the ⌃⌥ shortcuts)
        headTracker.start()
        NSCursor.unhide()
        w.start()
        if phone.pcName != nil { w.setExtraScreen(pcStream) }
        updatePCWindow()

        workspace3DAskedAt = nil
        workspaceDropWarned = false
        placeWorkspace(firstTime: true)
    }

    /// When LensDeck asked the glasses to switch to 3D for the Virtual Desktop (nil: not yet, or they left).
    private var workspace3DAskedAt: Date?
    private var workspacePlaceRetry: DispatchWorkItem?

    /// Where the Virtual Desktop shows: on the glasses when they're there (in 3D once they've switched, or as they
    /// are after a few seconds), otherwise as a preview in this window. Runs at start and whenever screens change,
    /// so unplugging the glasses (or them disconnecting while it starts) falls back to the preview, and plugging
    /// them back in moves it to them again.
    private func placeWorkspace(firstTime: Bool = false) {
        guard let w = workspace else { return }
        workspacePlaceRetry?.cancel()
        func retry(after t: TimeInterval) {
            let item = DispatchWorkItem { [weak self] in self?.placeWorkspace() }
            workspacePlaceRetry = item
            DispatchQueue.main.asyncAfter(deadline: .now() + t, execute: item)
        }
        guard let g = glassesScreen() else {
            // Mid-switch to 3D the glasses vanish for a few seconds: wait for them.
            if let asked = workspace3DAskedAt, Date().timeIntervalSince(asked) < 8 {
                if firstTime { showWorkspacePreview(w, message: nil) }
                retry(after: 0.3)
                return
            }
            workspace3DAskedAt = nil
            // Switching to 3D, the glasses vanish for a moment: only fall back once they've really gone.
            if outputWindow != nil, !firstTime, workspaceGoneSince == nil {
                workspaceGoneSince = Date(); retry(after: 2.5); return
            }
            if let since = workspaceGoneSince, Date().timeIntervalSince(since) < 2.4 { retry(after: 0.3); return }
            workspaceGoneSince = nil
            // Still plugged in over USB, but macOS dropped their picture: this Mac can't drive the glasses and all
            // these screens. One screen fewer at a time until they're back.
            if glasses.isConnected, w.screenCount > 1, Date().timeIntervalSince(workspaceShrunkAt) > 4 {
                let n = w.screenCount - 1
                workspaceShrunkAt = Date()
                w.setScreenCount(n)
                showWorkspacePreview(w, message: "macOS dropped the glasses — this Mac can't drive them with that many screens. "
                                     + "Trying \(n) screen\(n == 1 ? "" : "s")…")
                retry(after: 4)
                return
            }
            if glasses.isConnected, w.screenCount == 1, !firstTime {
                showWorkspacePreview(w, message: workspaceDropWarned ? nil : "macOS dropped the glasses. Try Mirror mode in System Settings › Displays, "
                                     + "or close the lid, so this Mac has room for them and the Virtual Desktop.")
                workspaceDropWarned = true
                retry(after: 4)
                return
            }
            showWorkspacePreview(w, message: firstTime
                ? "Glasses not found — showing a preview here. Plug them in and it moves to them."
                : "Glasses disconnected — showing a preview here until they're back.")
            return
        }
        workspaceGoneSince = nil
        // The glasses are here: ask for 3D once, then wait (up to 4 s) for them to show 3840×1080.
        if g.frame.width / max(g.frame.height, 1) < 3, glasses.isConnected {
            if workspace3DAskedAt == nil {
                workspace3DAskedAt = Date()
                if glasses.setMode3D(true) { weSwitchedTo3D = true }
            }
            if Date().timeIntervalSince(workspace3DAskedAt!) < 4 {
                if firstTime { showWorkspacePreview(w, message: nil) }
                retry(after: 0.25)
                return
            }
        }
        if let out = outputWindow, out.contentView === w.view {
            out.setFrame(g.frame, display: true)   // already on the glasses: keep covering them
            return
        }
        w.view.removeFromSuperview()
        let out = GlassesOutputWindow(content: w.view, screen: g)
        out.orderFrontRegardless()
        outputWindow = out
        // Out of the way: the glasses have their own window, and this one would only sit on the Mac's screen.
        if !mainWindowHidden, !isFullScreen { mainWindowHidden = true; window.orderOut(nil) }
        if !firstTime { w.view.flash("On the glasses", duration: 1.5) }
    }
    private var workspaceGoneSince: Date?
    private var workspaceShrunkAt = Date.distantPast
    private var workspaceDropWarned = false

    /// The Virtual Desktop as a preview in this window (no glasses).
    private func showWorkspacePreview(_ w: Workspace, message: String?) {
        if w.view.superview !== container {
            outputWindow?.contentView = NSView()
            outputWindow?.orderOut(nil)
            outputWindow = nil
            w.view.removeFromSuperview()
            w.view.frame = container.bounds
            w.view.autoresizingMask = [.width, .height]
            container.addSubview(w.view, positioned: .above, relativeTo: nil)
        }
        if mainWindowHidden { mainWindowHidden = false; window.makeKeyAndOrderFront(nil) }
        if let message { w.view.flash(message, duration: 4) }
    }

    private func stopWorkspace(showHome goHome: Bool = true) {
        guard let w = workspace else { return }
        workspace = nil
        workspacePlaceRetry?.cancel()
        workspaceGoneSince = nil
        w.stop()
        w.view.removeFromSuperview()
        outputWindow?.contentView = NSView()
        outputWindow?.orderOut(nil)
        outputWindow = nil
        if glasses.isConnected, glassesIn3D(), glasses.setMode3D(false) { weSwitchedTo3D = false }
        if mainWindowHidden {
            mainWindowHidden = false
            window.makeKeyAndOrderFront(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
        if goHome { showHome() }
        updatePCWindow()
        // Your own display arrangement again (Mirror mode included) — the Virtual Desktop changed it while it ran.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self, self.workspace == nil else { return }
            CGRestorePermanentDisplayConfiguration()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.screenSize.sync() }
        }
    }

    /// Keeps the glasses' window covering the glasses when they switch 2D/3D.
    private func refitOutputWindow() {
        guard let out = outputWindow, let g = glassesScreen() else { return }
        out.setFrame(g.frame, display: true)
    }

    private func askForScreenRecording() {
        let a = NSAlert()
        a.messageText = "Allow screen recording for LensDeck"
        a.informativeText = "To show the virtual screens on the glasses, LensDeck needs Screen Recording permission.\n\nTurn on LensDeck in System Settings › Privacy & Security › Screen & System Audio Recording, then quit and reopen LensDeck."
        a.addButton(withTitle: "Open System Settings")
        a.addButton(withTitle: "Cancel")
        a.beginSheetModal(for: window) { r in
            guard r == .alertFirstButtonReturn,
                  let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") else { return }
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: Home screen

    @objc func showHomeMenu(_ sender: Any?) { showHome() }

    private func showHome() {
        if workspace != nil { stopWorkspace(showHome: false) }
        player.pause()
        if browsing { closeBrowser(showHomeIfIdle: false) }
        // The home screen is a normal 2D screen; 3D would stretch it across both eyes.
        if glasses.isConnected, glassesIn3D(), glasses.setMode3D(false) { weSwitchedTo3D = false }
        refreshHome()
        home.frame = container.bounds
        if home.superview == nil { container.addSubview(home, positioned: .above, relativeTo: nil) }
        window.makeFirstResponder(home)
        NSCursor.unhide()
    }

    private func hideHome() {
        guard homeVisible else { return }
        home.removeFromSuperview()
        window.makeFirstResponder(stereoView)
    }

    private func refreshHome() {
        guard home != nil else { return }
        let recent = (UserDefaults.standard.stringArray(forKey: "recentMovies") ?? [])
            .map { URL(fileURLWithPath: $0) }.filter { FileManager.default.fileExists(atPath: $0.path) }
        home.reload(recent: recent, status: HomeView.Status(
            glassesOnUSB: glasses.isConnected, glassesScreen: glassesScreen() != nil, glassesIn3D: glassesIn3D(),
            headTracking: headTracker.isActive, volume: volume, phone: phone.phoneName, screenSize: Settings.glassesScreenSize))
    }

    private func homeAction(_ action: HomeView.Action) {
        switch action {
        case .openMovie: openDocument(nil)
        case .youTube: openBrowser(); browser?.load(BrowserView.homeURL)
        case .virtualDesktop: startWorkspace()
        case .browser: openBrowser(); browser?.focusAddressBar()
        case .glasses3D:
            toggleGlasses3D()
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.refreshHome() }
        case .screenSize:
            // 100 → 90 → 80 → 70 → 60 → 100%
            let now = Int((Settings.glassesScreenSize * 100).rounded())
            Settings.glassesScreenSize = now <= 60 ? 1 : Double((now - 1) / 10 * 10) / 100
            Settings.notify()
            NotificationCenter.default.post(name: Form.refresh, object: nil)
        case .fullScreen: window.toggleFullScreen(nil)
        case .nextScreen: moveToNextScreen(nil)
        case .volumeDown: volumeDown(nil)
        case .volumeUp: volumeUp(nil)
        case .shortcuts: showShortcuts()
        case .settings: showSettings(nil)
        case .phone: showPhoneController(nil)
        case .windowsPC: showWindowsPC(nil)
        case .setupGuide: showSetupGuide(nil)
        case .quit: NSApp.terminate(nil)
        case .recent(let url): open(url)
        }
    }

    @objc private func showShortcuts() { ShortcutsWindowController.shared.show() }

    @objc func showSettings(_ sender: Any?) {
        SettingsWindowController.shared.onShowSetup = { [weak self] in self?.showSetupGuide(nil) }
        SettingsWindowController.shared.show()
    }

    private var setupGuide: SetupGuideController?

    @objc func showSetupGuide(_ sender: Any?) {
        let g = setupGuide ?? SetupGuideController(glassesOnUSB: { [weak self] in self?.glasses.isConnected ?? false },
                                                   glassesScreen: { [weak self] in self?.glassesScreen() })
        g.onDone = { [weak self] in self?.window.makeKeyAndOrderFront(nil); self?.refreshHome() }
        setupGuide = g
        g.show()
    }

    @objc private func showAbout(_ sender: Any?) {
        let credits = NSMutableAttributedString(string:
            "3D movies, 180° / 360° video, VR websites and a virtual desktop for RayNeo glasses on the Mac.\n\n"
            + "Open source under the MIT License.\n"
            + "RayNeo USB protocol from rayneo-pin by Fuut4 (MIT).\n"
            + "YouTube downloads by yt-dlp; format conversion by FFmpeg.\n\n"
            + "Not affiliated with RayNeo or TCL.",
            attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor])
        NSApp.orderFrontStandardAboutPanel(options: [
            .credits: credits,
            .applicationVersion: AppInfo.version,
            .version: "build \(AppInfo.build)",
        ])
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func checkForUpdates(_ sender: Any?) { Updater.shared.check(userInitiated: true) }

    @objc private func openRepo(_ sender: Any?) { if let u = AppInfo.repoURL { NSWorkspace.shared.open(u) } }
    @objc private func reportProblem(_ sender: Any?) {
        if let u = AppInfo.repoURL?.appendingPathComponent("issues/new/choose") { NSWorkspace.shared.open(u) }
    }

    /// A setting changed in the Settings window: apply it to whatever is running.
    @objc private func settingsChanged() {
        updateKeepAwake()
        if Settings.volume != volume { setVolume(Settings.volume, quiet: true) }
        stereoView.depthShift = CGFloat(Settings.depthSteps * 3)
        stereoView.swapEyes = Settings.swapEyes
        vrView.swapEyes = Settings.swapEyes
        vrView.fieldOfView = CGFloat(Settings.vrFieldOfView)
        browser?.ipdMillimeters = Settings.ipd
        stereoView.subtitleScale = CGFloat(Settings.subtitleSize)
        if Settings.otherGlasses { headTracker.start() }
        if Settings.theater != theaterOn { setTheater(Settings.theater, announce: false) }
        workspace?.reloadSettings()
        screenSize.sync()
        if homeVisible { refreshHome() }
    }

    /// After a failed download or conversion, go back home once the message has been read.
    private func showHomeLater() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            guard let self, self.isIdle, !self.browsing else { return }
            self.showHome()
        }
    }

    private func watchYouTube(id: String, hint: String?) {
        closeBrowser(showHomeIfIdle: false)
        fetcher?.cancel()
        remuxer?.cancel()
        player.replaceCurrentItem(with: nil)
        stereoView.flash("Getting video from YouTube…", duration: 600)
        let f = YouTubeFetcher()
        fetcher = f
        f.fetch(id: id, progress: { [weak self] pct, status in
            guard let self, self.fetcher === f else { return }
            self.stereoView.flash("\(status)… \(Int(pct * 100))%", duration: 600)
        }, completion: { [weak self] result in
            guard let self, self.fetcher === f else { return }
            self.fetcher = nil
            switch result {
            case .success(let v):
                let (vr, stereo) = Self.youTubeLayout(v, hint: hint)
                self.open(v.file, vr: vr, stereo: stereo, name: v.title)
            case .failure(let error):
                self.stereoView.flash(error.localizedDescription, duration: 10)
                self.showHomeLater()
            }
        })
    }

    /// Best source first: metadata inside the video stream (tells 180 from 360), then YouTube's player
    /// ("MESH|STEREO_LAYOUT_LEFT_RIGHT"), then yt-dlp's "…s, mesh" note plus the frame shape.
    private static func youTubeLayout(_ v: YouTubeFetcher.Video, hint: String?) -> (VRMode?, StereoMode?) {
        if let info = v.sphericalInfo, !info.projection.isEmpty { return (info.vrMode, nil) }
        let h = (hint ?? "").uppercased()
        // YouTube's 3D 360 is always top-bottom; side-by-side mesh video is VR180.
        if h.hasPrefix("MESH"), h.contains("LEFT_RIGHT") {
            return (VRMode(name: "180° 3D", projection: .equirect180, packing: .sideBySide), nil)
        }
        let aspect = v.size.width / max(v.size.height, 1)
        let packing: VRPacking = h.contains("TOP_BOTTOM") ? .topBottom : h.contains("LEFT_RIGHT") ? .sideBySide
            : aspect < 1.2 ? .topBottom : aspect > 3 ? .sideBySide : .mono
        if h.hasPrefix("MESH") || (h.isEmpty && v.spherical) {
            let name = packing == .mono ? "YouTube 360° (2D)" : "YouTube 360° 3D"
            return (VRMode(name: name, projection: .eac, packing: packing), nil)
        }
        if h.hasPrefix("EQUIRECTANGULAR") {
            return (VRMode(name: packing == .mono ? "360° (2D)" : "360° 3D", projection: .equirect360, packing: packing), nil)
        }
        if h.contains("LEFT_RIGHT") { return (nil, .halfSBS) }
        if h.contains("TOP_BOTTOM") { return (nil, .halfTB) }
        return (nil, nil)   // flat video: the title-based guess decides (e.g. "… 3D SBS")
    }

    // MARK: Volume (VLC-style: up to 200%)

    @objc func volumeUp(_ sender: Any?) { setVolume(volume + 0.1) }
    @objc func volumeDown(_ sender: Any?) { setVolume(volume - 0.1) }
    @objc func toggleMute(_ sender: Any?) {
        if volume > 0 { volumeBeforeMute = volume; setVolume(0) } else { setVolume(max(volumeBeforeMute, 0.1)) }
    }

    private func setVolume(_ v: Float, quiet: Bool = false) {
        volume = (min(max(v, 0), 2) * 10).rounded() / 10
        AudioBoost.apply(volume: volume, to: player)
        browser?.webVolume = volume
        UserDefaults.standard.set(volume, forKey: "volume")
        if homeVisible { refreshHome() }
        if quiet { return }
        let pct = Int((volume * 100).rounded())
        let bar = String(repeating: "▮", count: pct / 10) + String(repeating: "▯", count: 20 - pct / 10)
        let note = volume == 0 ? "Muted" : volume > 1 ? "Volume \(pct)%  (boost)" : "Volume \(pct)%"
        stereoView.flash("\(note)\n\(bar)", duration: 1.5)
        if xrActive { browser?.showXRMessage(note) }
    }

    // MARK: Play / pause

    func togglePlay() {
        guard player.currentItem != nil else { openDocument(nil); return }
        if player.timeControlStatus == .paused {
            player.play()
            NSCursor.setHiddenUntilMouseMoves(true)
            stereoView.flash("▶︎  \(timeString())", duration: 1.2)
            stereoView.showProgress(fraction(), sticky: false)
        } else {
            player.pause()
            movieSession.save()
            stereoView.flash("❚❚  \(timeString())", duration: 3)
            stereoView.showProgress(fraction(), sticky: true)   // stays until you press play
        }
    }

    private var isPaused: Bool { player.timeControlStatus == .paused }

    private func fraction(at seconds: Double? = nil) -> Double {
        let total = player.currentItem?.duration.seconds ?? .nan
        guard total.isFinite, total > 0 else { return 0 }
        return (seconds ?? player.currentTime().seconds) / total
    }

    /// Each step moves each eye 3 px (6 px total disparity at 1920 per eye).
    private func changeDepth(by steps: Int) {
        let step: CGFloat = 3, limit: CGFloat = 60
        let value = min(max(stereoView.depthShift + CGFloat(steps) * step, -limit), limit)
        stereoView.depthShift = value
        UserDefaults.standard.set(Double(value), forKey: "depthShift")
        let n = Int(value / step)
        let text = n == 0 ? "Depth: normal" : n > 0 ? "Depth: farther +\(n)" : "Depth: closer \(n)"
        stereoView.flash("\(text)\n[ closer · ] farther · \\ reset", duration: 2)
    }

    private func seek(by seconds: Double) {
        guard let item = player.currentItem else { return }
        var target = player.currentTime().seconds + seconds
        let duration = item.duration.seconds
        if duration.isFinite { target = min(target, duration - 1) }
        target = max(target, 0)
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600))
        stereoView.flash(timeString(at: target), duration: isPaused ? 3 : 1.5)
        stereoView.showProgress(fraction(at: target), sticky: isPaused)
    }

    private func timeString(at seconds: Double? = nil) -> String {
        func fmt(_ t: Double) -> String {
            guard t.isFinite, t >= 0 else { return "--:--" }
            let s = Int(t)
            return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
                             : String(format: "%d:%02d", s / 60, s % 60)
        }
        let now = seconds ?? player.currentTime().seconds
        let total = player.currentItem?.duration.seconds ?? .nan
        return "\(fmt(now)) / \(fmt(total))"
    }

    // MARK: Keyboard

    private func handleKey(_ event: NSEvent) -> Bool {
        // Only the player window's keys: not the Open dialog, not other panels.
        guard event.window === window, NSApp.modalWindow == nil, window.attachedSheet == nil else { return false }
        if let w = workspace {                                        // virtual desktop (window on the glasses is in front)
            if event.modifierFlags.contains(.command) { return false }
            switch event.keyCode {
            case 53: stopWorkspace()                                 // Esc: leave
            case 15: w.recenter()                                    // R
            case 24, 69, 126: w.closer()                             // = or ↑
            case 27, 78, 125: w.farther()                            // - or ↓
            case 35: w.togglePin()                                   // P
            case 17: w.cycleFollow()                                 // T
            case 4: w.view.flash(Workspace.shortcutsText, duration: 8)   // H
            case 30: w.faster()                                      // ]
            case 33: w.slower()                                      // [
            case 47: w.bigger()                                      // .
            case 43: w.smaller()                                     // ,
            case 1: w.cycleSteadiness()                              // S
            case 8: w.toggleCurved()                                 // C
            case 123: w.switchScreen(toRight: false)                 // ←
            case 124: w.switchScreen(toRight: true)                  // →
            default: return false
            }
            return true
        }
        if homeVisible {
            if event.keyCode == 53, player.currentItem != nil { hideHome(); return true }   // Esc: back to the movie
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "o": openDocument(nil); return true
            case "b": openBrowser(); return true
            case "q": quitKeyPressed("Q"); return true
            default: return event.keyCode == 53 ? { quitKeyPressed("Esc"); return true }() : false
            }
        }
        if event.modifierFlags.contains(.command) { return false }   // leave ⌘O / ⌘B / ⌘Q to the menu
        if browsing, xrActive {                                       // in a page's VR: Esc leaves, R recenters
            switch event.keyCode {
            case 53: browser?.endXR(); return true
            case 15: headTracker.recenter(); browser?.recenterPage(); return true
            case 24, 69, 27, 78, 29, 82:                             // = / - / 0: zoom in, out, normal
                guard let b = browser else { return true }
                let z = b.zoomXR(by: [24, 69].contains(event.keyCode) ? 1.15 : [27, 78].contains(event.keyCode) ? 1 / 1.15 : 0)
                b.showXRMessage(String(format: "Zoom %.2f×", z))
                return true
            case 33, 30, 42:                                         // [ / ] / \: eye distance (IPD)
                guard let b = browser else { return true }
                b.ipdMillimeters = event.keyCode == 42 ? 64 : b.ipdMillimeters + (event.keyCode == 30 ? 2 : -2)
                b.showXRMessage("IPD \(Int(b.ipdMillimeters)) mm   [ narrower · ] wider · \\ reset")
                return true
            default: return false
            }
        }
        if browsing { return false }                                  // typing goes to the web page
        if playlist != nil { return playlistKey(event) }

        switch event.keyCode {
        case 49:  togglePlay(); return true           // space
        case 123: seek(by: -10); return true          // ←
        case 124: seek(by: 10); return true           // →
        case 125: seek(by: -60); return true          // ↓
        case 126: seek(by: 60); return true           // ↑
        case 53:                                       // esc ×3 quits (first one cancels the next episode)
            if upNext != nil { upNext = nil; stereoView.flash("Staying here", duration: 1.5); return true }
            quitKeyPressed("Esc"); return true
        case 33:  changeDepth(by: -1); return true    // [  (physical key, works on any layout)
        case 30:  changeDepth(by: 1); return true     // ]
        case 42:  changeDepth(by: -Int(stereoView.depthShift / 3)); return true   // \  reset
        case 27:  zoom(5); return true                 // -  wider view (zoom out)
        case 24:  zoom(-5); return true                // =  narrower view (zoom in)
        default: break
        }

        switch event.charactersIgnoringModifiers?.lowercased() {
        case "m":
            if isSpatial { stereoView.flash("Spatial video is already 3D — C switches window / theater"); return true }
            if isTheater { stereoView.mode = stereoView.mode.next; applyTheater() }
            else if vrMode != nil { vrMode = nil } else { stereoView.mode = stereoView.mode.next }
            stereoView.flash("Format: \(stereoView.mode.rawValue)")
            switchGlassesTo3DIfNeeded()
        case "v": cycleVR()
        case "r": recenterView()
        case "0": resetView()
        case "b": openBrowser()
        case "s":
            stereoView.swapEyes.toggle()
            vrView.swapEyes = stereoView.swapEyes
            Settings.swapEyes = stereoView.swapEyes
            stereoView.flash(stereoView.swapEyes ? "Eyes swapped (R/L)" : "Eyes normal (L/R)")
        case "d": moveToNextScreen(nil)
        case "f": window.toggleFullScreen(nil)
        case "3": toggleGlasses3D()
        case "[": changeDepth(by: -1)
        case "]": changeDepth(by: 1)
        case "\\": changeDepth(by: -Int(stereoView.depthShift / 3))
        case "o": openDocument(nil)
        case "n": playNeighbor(1)
        case "p": playNeighbor(-1)
        case "l": openPlaylist()
        case "t": if player.currentItem != nil { stereoView.flash(movieSession.cycle(), duration: 3) }
        case "z": if movieSession.hasSubtitles { stereoView.flash(movieSession.shift(by: -0.25), duration: 2) }
        case "x": if movieSession.hasSubtitles { stereoView.flash(movieSession.shift(by: 0.25), duration: 2) }
        case "c": toggleTheater()
        case "\u{7f}":                                  // ⌫: start over (right after continuing)
            guard player.currentItem != nil else { return false }
            player.seek(to: .zero)
            resumedRecently = false
            stereoView.flash("From the beginning", duration: 1.5)
        case "h", "?": stereoView.flash(helpText, duration: 5)
        case "q": quitKeyPressed("Q")                  // q ×3 quits
        default: return false
        }
        return true
    }

    // MARK: Spatial video

    /// Spatial video in 3D: a floating window in the dark, or the cinema room with theater mode on.
    private func applySpatial(announce: Bool) {
        let size = stereoView.videoSize
        if size.width > 0 { vrView.screenAspect = size.width / size.height }
        vrMode = theaterOn ? VRMode.spatialTheater : VRMode.spatialWindow
        if announce {
            stereoView.flash("Spatial video · 3D\(theaterOn ? " · theater" : "")\nC theater · R recenter · drag to look around", duration: 4)
        }
        switchGlassesTo3DIfNeeded()
    }

    // MARK: Theater

    private var isTheater: Bool { vrMode?.projection == .theater }

    private func toggleTheater() { setTheater(!theaterOn, announce: true) }

    private func setTheater(_ on: Bool, announce: Bool) {
        theaterOn = on
        Settings.theater = on
        if isSpatial, player.currentItem != nil {
            applySpatial(announce: false)
            if announce { stereoView.flash(on ? "Theater mode · C to leave" : "Spatial video window", duration: 2) }
            return
        }
        guard player.currentItem != nil, vrMode == nil || isTheater else {
            if announce { stereoView.flash(on ? "Theater mode on (for normal and 3D movies)" : "Theater mode off", duration: 2) }
            return
        }
        if on { applyTheater() } else { vrMode = nil }
        if announce { stereoView.flash(on ? "Theater mode · C to leave" : "Theater mode off", duration: 2) }
        switchGlassesTo3DIfNeeded()
    }

    /// Show the current (non-360) movie in the cinema room, in its current 3D format.
    private func applyTheater() {
        vrView.screenAspect = stereoView.mode.eyeAspect(for: stereoView.videoSize)
        vrMode = VRMode.theater(stereoView.mode)
    }

    // MARK: Playlist, next episode, gestures

    /// N / P: next or previous movie in the same folder.
    private func playNeighbor(_ offset: Int) {
        guard let url = currentURL else { return }
        guard let other = Playlist.neighbor(of: url, offset: offset) else {
            stereoView.flash(offset > 0 ? "This is the last movie in the folder" : "This is the first movie in the folder", duration: 2)
            return
        }
        open(other)
    }

    private func movieFinished() {
        guard Settings.autoPlayNext, let url = currentURL, let next = Playlist.neighbor(of: url, offset: 1) else { return }
        stereoView.flash("Up next: \(next.deletingPathExtension().lastPathComponent)\nStarting in 5 seconds · Esc to stay", duration: 5)
        upNext = next
        let started = url
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self, self.upNext == next, self.currentURL == started, !self.homeVisible, !self.browsing else { return }
            self.upNext = nil
            self.open(next)
        }
    }

    private func openPlaylist() {
        guard let url = currentURL else { stereoView.flash("Open a movie first", duration: 2); return }
        let items = Playlist.folder(of: url)
        let i = items.firstIndex { $0.standardizedFileURL == url.standardizedFileURL } ?? 0
        playlist = (items, i)
        drawPlaylist()
    }

    private func closePlaylist() {
        playlist = nil
        stereoView?.showList(nil)
    }

    private func drawPlaylist() {
        guard let pl = playlist else { return }
        let text = NSMutableAttributedString()
        let title: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 26, weight: .bold), .foregroundColor: NSColor.white]
        let dim: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 17), .foregroundColor: NSColor.white.withAlphaComponent(0.55)]
        let folder = pl.items.first?.deletingLastPathComponent().lastPathComponent ?? ""
        text.append(NSAttributedString(string: "  \(folder)\n", attributes: title))
        text.append(NSAttributedString(string: "  ↑ ↓ choose · Return play · Esc close\n\n", attributes: dim))
        let visible = 11
        let start = max(0, min(pl.selected - visible / 2, pl.items.count - visible))
        for (n, url) in pl.items.enumerated().dropFirst(start).prefix(visible) {
            let isSel = n == pl.selected, isNow = url.standardizedFileURL == currentURL?.standardizedFileURL
            var line = (isSel ? "  ▶︎ " : "     ") + url.deletingPathExtension().lastPathComponent
            if let p = PlaybackMemory.progress(url) { line += "   \(Int(p * 100))%" }
            if isNow { line += "   · playing" }
            text.append(NSAttributedString(string: line + "\n", attributes: [
                .font: NSFont.systemFont(ofSize: 21, weight: isSel ? .bold : .regular),
                .foregroundColor: isSel ? NSColor(calibratedRed: 0.55, green: 0.88, blue: 1, alpha: 1) : NSColor.white,
            ]))
        }
        if pl.items.count > visible { text.append(NSAttributedString(string: "\n  \(pl.selected + 1) of \(pl.items.count)", attributes: dim)) }
        stereoView.showList(text)
    }

    private func playlistKey(_ event: NSEvent) -> Bool {
        guard var pl = playlist else { return false }
        switch event.keyCode {
        case 125: pl.selected = min(pl.selected + 1, pl.items.count - 1)
        case 126: pl.selected = max(pl.selected - 1, 0)
        case 36, 76:
            let url = pl.items[pl.selected]
            closePlaylist()
            if url.standardizedFileURL != currentURL?.standardizedFileURL { open(url) }
            return true
        case 53, 37: closePlaylist(); return true           // Esc or L
        default: return true
        }
        playlist = pl
        drawPlaylist()
        return true
    }

    /// Nod: play / pause the movie, or the YouTube video in VR.
    private func nodded() {
        guard Settings.nodToPause, NSApp.isActive || xrActive else { return }
        if browsing, xrActive { browser?.youTubeTogglePlay(); return }
        guard workspace == nil, !homeVisible, !browsing, player.currentItem != nil else { return }
        togglePlay()
    }

    /// Double head-turn: in the Virtual Desktop, bring the next screen on that side in front of you.
    private func doubleTurned(_ side: HeadGestures.Side) {
        guard Settings.turnToSwitch, let w = workspace else { return }
        w.switchScreen(toRight: side == .right)
    }

    // MARK: Phone controller

    private var browserHaptics: ((Int) -> Void)?

    @objc func showWindowsPC(_ sender: Any?) {
        Settings.phoneController = true   // the same secure server as the phone controller
        phone.start()
        if pcWindow == nil {
            let w = WindowsPCWindow()
            w.onStartVirtualDesktop = { [weak self] in
                guard let self else { return }
                if self.workspace == nil { self.startWorkspace() }
                self.updatePCWindow()
            }
            w.virtualScreens = { [weak self] in self?.workspace?.displays.compactMap(\.screen) ?? [] }
            pcWindow = w
        }
        updatePCWindow()
        pcWindow?.showWindow(nil)
        pcWindow?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func updatePCWindow() {
        pcWindow?.update(url: phone.pcURL, pc: phone.pcName, stream: pcStream, workspaceRunning: workspace != nil)
    }

    @objc func showPhoneController(_ sender: Any?) {
        Settings.phoneController = true
        phone.start()
        if phoneWindow == nil { phoneWindow = PhoneControllerWindow() }
        phoneWindow?.update(url: phone.url, phone: phone.phoneName, error: phone.error)
        phoneWindow?.showWindow(nil)
        phoneWindow?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func flashAnywhere(_ text: String) {
        if let w = workspace { w.view.flash(text, duration: 2.5) }
        else if browsing, xrActive { browser?.showXRMessage(text) }
        else if !homeVisible, !browsing { stereoView.flash(text, duration: 2.5) }
    }

    /// ◎ on the phone: it points straight ahead now, and so does your head. As an air mouse it also puts the
    /// pointer back in the middle of the screen it's on (the phone and the pointer drift apart over time).
    private func phoneRecenter() {
        phoneAim = nil
        if browsing, xrActive {
            headTracker.recenter()
            vrView.resetDrag()
            browser?.recenterPage()
            flashAnywhere("Recentered")
            return
        }
        if phoneDrivesMovie {
            headTracker.recenter()
            vrView.resetDrag()
            flashAnywhere("Recentered")
            return
        }
        if let w = workspace { w.recenter() } else { headTracker.recenter(); vrView.resetDrag() }
        centerPointer()
    }

    /// Air mouse: the pointer jumps to the middle of the screen it's on, and the phone's current direction becomes "the middle".
    private func centerPointer() {
        phoneAim = nil
        macInput.center()
        flashAnywhere("Pointer centered")
        phone.vibrate(milliseconds: 25)
    }

    private var phoneDrivesMovie: Bool {
        workspace == nil && !homeVisible && !browsing && player.currentItem != nil && (NSApp.isActive || window.isVisible)
    }

    /// Keep the Mac awake while the glasses (on USB or as a display) or the phone are connected (Settings › General).
    private func updateKeepAwake() {
        let glassesOn = glasses.isConnected || glassesScreen() != nil
        keepAwake.update(glasses: glassesOn, phone: phone.phoneName != nil)
        keepAwake.guardClosedLid(glassesConnected: glassesOn)
    }

    /// The phone's touchpad and keyboard: they always drive the Mac itself (LensDeck's own shortcuts work too,
    /// since its keys arrive like a real keyboard's).
    private func phoneInput(_ m: [String: Any]) {
        phoneHeard()
        func num(_ k: String) -> Double { (m[k] as? Double) ?? (m[k] as? Int).map(Double.init) ?? 0 }
        let button: CGMouseButton = (m["b"] as? String) == "r" ? .right : .left
        switch m["t"] as? String {
        case "m":
            // Faster swipes go further (like a laptop touchpad's acceleration).
            let dx = num("x"), dy = num("y"), v = hypot(dx, dy)
            let gain = Settings.touchpadSpeed * (1 + min(v / 14, 2.5))
            macInput.move(by: CGPoint(x: dx * gain, y: dy * gain))
        case "g": macInput.gesture(m["d"] as? String ?? "")
        case "mb": macInput.button(button, down: (m["d"] as? Bool) ?? false)
        case "c": macInput.click(button)
        case "w": macInput.scroll(dx: -num("x") * 2, dy: -num("y") * 2)
        case "k": if let text = m["s"] as? String, !text.isEmpty { macInput.type(String(text.prefix(2000))) }
        case "key":
            let mods = (m["m"] as? [String]) ?? []
            for _ in 0..<min(max(Int(num("n")), 1), 200) {
                if let k = m["k"] as? String, !macInput.key(k, mods: mods), k.count == 1 {
                    macInput.type(k)      // a character without a key code (é, ا…): type it
                }
            }
        case "sw": macInput.appSwitcher(backwards: (m["back"] as? Bool) ?? false)
        case "ctr": centerPointer()
        default: break                    // "p": the touchpad is open, nothing to do
        }
    }

    /// Something arrived from the phone: a held button stays held only while the phone keeps talking.
    private func phoneHeard() {
        lastPhoneAt = Date()
        guard phoneWatchdog == nil else { return }
        // The page sends at least 4 times a second; a second of silence with a button held means the phone is gone.
        phoneWatchdog = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { [weak self] _ in
            guard let self, !self.lastPhone.buttons.isEmpty || self.macInput.left || self.macInput.right,
                  Date().timeIntervalSince(self.lastPhoneAt) > 1.0 else { return }
            self.releasePhoneButtons()
            self.macInput.releaseAll()
        }
    }

    /// Let go of every phone button (the phone disconnected or stopped sending), so nothing stays held down.
    private func releasePhoneButtons() {
        guard !lastPhone.buttons.isEmpty || lastPhone.stickX != 0 || lastPhone.stickY != 0 else { return }
        var s = lastPhone
        s.buttons = []
        s.stickX = 0; s.stickY = 0
        phoneState(s)
    }

    /// Where each phone message goes: the page's VR, the movie, or the Mac's pointer.
    private func phoneState(_ s: PhoneState) {
        if Date().timeIntervalSince(lastPhoneAt) > 0.5 { phoneAim = nil }   // the phone was on its touchpad: no jump
        phoneHeard()
        let pressed = s.buttons.subtracting(lastPhone.buttons), released = lastPhone.buttons.subtracting(s.buttons)
        defer { lastPhone = s }
        if browsing, xrActive {
            browser?.onHaptic = browserHaptics
            browser?.sendPad(s)
            phoneAim = nil
            return
        }
        if phoneDrivesMovie {
            phoneAim = nil
            movieButtons(s, pressed: pressed)
            return
        }
        airMouse(s, pressed: pressed, released: released)
    }

    /// Movies: trigger / A play-pause, stick ← → 10 s (held: repeats), ↑ ↓ volume, B subtitles, grip recenter, menu home.
    private func movieButtons(_ s: PhoneState, pressed: PhoneState.Buttons) {
        if playlist != nil {
            if pressed.contains(.trigger) || pressed.contains(.a) {
                if let pl = playlist { let url = pl.items[pl.selected]; closePlaylist(); if url.standardizedFileURL != currentURL?.standardizedFileURL { open(url) } }
            }
            if pressed.contains(.b) || pressed.contains(.menu) { closePlaylist() }
            stickRepeat(s) { dx, dy in
                guard var pl = self.playlist, dy != 0 else { return }
                pl.selected = min(max(pl.selected + dy, 0), pl.items.count - 1)
                self.playlist = pl
                self.drawPlaylist()
            }
            return
        }
        if pressed.contains(.trigger) || pressed.contains(.a) { togglePlay() }
        if pressed.contains(.b) { stereoView.flash(movieSession.cycle(), duration: 3) }
        if pressed.contains(.grip) { recenterView() }
        if pressed.contains(.stick) { openPlaylist() }
        if pressed.contains(.menu) { showHome() }
        stickRepeat(s) { dx, dy in
            if dx != 0 { self.seek(by: Double(dx) * 10) }
            if dy != 0 { self.setVolume(self.volume - Float(dy) * 0.1) }
        }
    }

    /// Calls `step` once when the stick is pushed past 70%, then every 0.3 s while it's held there.
    private func stickRepeat(_ s: PhoneState, _ step: (Int, Int) -> Void) {
        let dx = abs(s.stickX) > 0.7 ? (s.stickX > 0 ? 1 : -1) : 0, dy = abs(s.stickY) > 0.7 ? (s.stickY > 0 ? 1 : -1) : 0
        let was = (abs(lastPhone.stickX) > 0.7 ? 1 : 0) + (abs(lastPhone.stickY) > 0.7 ? 1 : 0)
        guard dx != 0 || dy != 0 else { return }
        if was == 0 { phoneRepeatAt = Date().addingTimeInterval(0.5); step(dx, dy); return }
        if Date() >= phoneRepeatAt { phoneRepeatAt = Date().addingTimeInterval(0.3); step(dx, dy) }
    }

    /// Air mouse: turning the phone moves the Mac's pointer. Trigger (or A) is the left button and grip the right one:
    /// they stay down while you hold them, so you can drag, hold to aim or fire in games, and long-press.
    /// Thumbstick ↑ ↓ ← → scrolls, a thumbstick click (or ◎) puts the pointer back in the middle of the screen.
    /// Using other apps needs Accessibility permission (asked once); LensDeck's own windows work without it.
    private func airMouse(_ s: PhoneState, pressed: PhoneState.Buttons, released: PhoneState.Buttons) {
        if let a = phoneAim {
            var dyaw = s.yaw - a.yaw
            if dyaw > .pi { dyaw -= 2 * .pi } else if dyaw < -.pi { dyaw += 2 * .pi }
            let dpitch = s.pitch - a.pitch
            // Ignore the sensor's tiny jitter (under ~0.05°) so a resting phone leaves the pointer alone.
            if abs(dyaw) > 0.0009 || abs(dpitch) > 0.0009 {
                let k = Settings.phonePointerSpeed
                macInput.move(by: CGPoint(x: -dyaw * k, y: -dpitch * k))
                phoneAim = (s.yaw, s.pitch)
            }
        } else {
            phoneAim = (s.yaw, s.pitch)
        }
        let left = s.buttons.contains(.trigger) || s.buttons.contains(.a)
        let wasLeft = lastPhone.buttons.contains(.trigger) || lastPhone.buttons.contains(.a)
        if left != wasLeft { macInput.button(.left, down: left) }
        if pressed.contains(.grip) { macInput.button(.right, down: true) }
        if released.contains(.grip) { macInput.button(.right, down: false) }
        if pressed.contains(.stick) { centerPointer() }
        if pressed.contains(.menu) { if workspace != nil { stopWorkspace() } else { showHome() } }
        if abs(s.stickY) > 0.2 || abs(s.stickX) > 0.2 { macInput.scroll(dx: -s.stickX * 40, dy: -s.stickY * 40) }
    }

    /// Clicks and drags on LensDeck's own windows work without any permission.
    private func postInOwnWindow(_ type: CGEventType, at p: CGPoint, clicks: Int64 = 1) -> Bool {
        let flipY = NSScreen.screens.first.map { $0.frame.maxY } ?? 0
        let pt = NSPoint(x: p.x, y: flipY - p.y)
        guard let w = NSApp.windows.first(where: { $0.isVisible && $0.frame.contains(pt) && $0.windowNumber == NSWindow.windowNumber(at: pt, belowWindowWithWindowNumber: 0) }) else { return false }
        let kind: NSEvent.EventType
        switch type {
        case .leftMouseDown: kind = .leftMouseDown
        case .leftMouseUp: kind = .leftMouseUp
        case .leftMouseDragged: kind = .leftMouseDragged
        case .rightMouseDown: kind = .rightMouseDown
        case .rightMouseUp: kind = .rightMouseUp
        case .rightMouseDragged: kind = .rightMouseDragged
        default: return false
        }
        guard let e = NSEvent.mouseEvent(with: kind, location: w.convertPoint(fromScreen: pt), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                         windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: Int(clicks), pressure: kind == .leftMouseUp || kind == .rightMouseUp ? 0 : 1) else { return false }
        if kind == .leftMouseDown { w.makeKeyAndOrderFront(nil) }
        // Queued, not sent directly: a held button starts a tracking loop (sliders, drags) that then picks up the
        // drags and the release that follow from the queue.
        NSApp.postEvent(e, atStart: false)
        return true
    }

    private func askForAccessibility() {
        guard !askedAccessibility else { return }
        askedAccessibility = true
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
        flashAnywhere("To click other apps with the phone, allow LensDeck in System Settings › Privacy & Security › Accessibility")
        phone.hint("Allow LensDeck in Accessibility on the Mac to click other apps")
    }

    // MARK: Menu

    private func buildMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        func item(_ menu: NSMenu, _ title: String, _ sel: Selector, _ key: String = "", _ mods: NSEvent.ModifierFlags = [.command]) {
            let i = NSMenuItem(title: title, action: sel, keyEquivalent: key)
            i.keyEquivalentModifierMask = mods
            i.target = self
            menu.addItem(i)
        }
        item(appMenu, "About LensDeck", #selector(showAbout(_:)))
        item(appMenu, "Check for Updates…", #selector(checkForUpdates(_:)))
        appMenu.addItem(.separator())
        item(appMenu, "Settings…", #selector(showSettings(_:)), ",")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide LensDeck", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let others = appMenu.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        others.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit LensDeck", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let fileItem = NSMenuItem()
        let fileMenu = NSMenu(title: "File")
        let open = NSMenuItem(title: "Open…", action: #selector(openDocument(_:)), keyEquivalent: "o")
        open.target = self
        fileMenu.addItem(open)
        let homeItem = NSMenuItem(title: "Home", action: #selector(showHomeMenu(_:)), keyEquivalent: "h")
        homeItem.keyEquivalentModifierMask = [.command, .shift]
        homeItem.target = self
        fileMenu.addItem(homeItem)
        let yt = NSMenuItem(title: "Browse YouTube", action: #selector(toggleBrowser(_:)), keyEquivalent: "b")
        yt.target = self
        fileMenu.addItem(yt)
        let vd = NSMenuItem(title: "Virtual Desktop", action: #selector(toggleWorkspace(_:)), keyEquivalent: "d")
        vd.keyEquivalentModifierMask = [.command, .shift]
        vd.target = self
        fileMenu.addItem(vd)
        let ph = NSMenuItem(title: "Phone Controller…", action: #selector(showPhoneController(_:)), keyEquivalent: "p")
        ph.keyEquivalentModifierMask = [.command, .shift]
        ph.target = self
        fileMenu.addItem(ph)
        let pc = NSMenuItem(title: "Windows PC…", action: #selector(showWindowsPC(_:)), keyEquivalent: "")
        pc.target = self
        fileMenu.addItem(pc)
        fileItem.submenu = fileMenu
        main.addItem(fileItem)

        let audioItem = NSMenuItem()
        let audioMenu = NSMenu(title: "Audio")
        let arrowUp = String(Character(UnicodeScalar(NSUpArrowFunctionKey)!))
        let arrowDown = String(Character(UnicodeScalar(NSDownArrowFunctionKey)!))
        for (title, sel, key, mods) in [("Volume Up", #selector(volumeUp(_:)), arrowUp, NSEvent.ModifierFlags.command),
                                        ("Volume Down", #selector(volumeDown(_:)), arrowDown, [.command]),
                                        ("Mute", #selector(toggleMute(_:)), arrowDown, [.command, .option])] {
            let item = NSMenuItem(title: title, action: sel, keyEquivalent: key)
            item.keyEquivalentModifierMask = mods
            item.target = self
            audioMenu.addItem(item)
        }
        audioItem.submenu = audioMenu
        main.addItem(audioItem)

        let viewItem = NSMenuItem()
        let viewMenu = NSMenu(title: "View")
        let fs = NSMenuItem(title: "Toggle Full Screen", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
        fs.keyEquivalentModifierMask = [.command, .control]
        viewMenu.addItem(fs)
        viewItem.submenu = viewMenu
        main.addItem(viewItem)

        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windowMenu.addItem(.separator())
        let next = NSMenuItem(title: "Move to Next Screen", action: #selector(moveToNextScreen(_:)), keyEquivalent: "")
        next.target = self
        windowMenu.addItem(next)
        let back = NSMenuItem(title: "Bring Window Back to the Mac", action: #selector(bringWindowBackToMac(_:)), keyEquivalent: "1")
        back.target = self
        windowMenu.addItem(back)
        windowMenu.addItem(.separator())
        windowMenu.addItem(withTitle: "Bring All to Front", action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
        windowItem.submenu = windowMenu
        main.addItem(windowItem)

        let helpItem = NSMenuItem()
        let helpMenu = NSMenu(title: "Help")
        item(helpMenu, "Keyboard Shortcuts", #selector(showShortcuts), "/")
        item(helpMenu, "Setup Guide", #selector(showSetupGuide(_:)))
        if AppInfo.repoURL != nil {
            helpMenu.addItem(.separator())
            item(helpMenu, "LensDeck on GitHub", #selector(openRepo(_:)))
            item(helpMenu, "Report a Problem…", #selector(reportProblem(_:)))
        }
        helpItem.submenu = helpMenu
        main.addItem(helpItem)

        NSApp.mainMenu = main
        NSApp.windowsMenu = windowMenu
        NSApp.helpMenu = helpMenu
    }
}


/// Shows the virtual desktop on the glasses. A plain window pinned above everything instead of a
/// full-screen Space: Mission Control, App Exposé, swiping between Spaces or full-screen apps, and ⌘Tab
/// all leave it alone, so the glasses keep showing your screens whatever gesture you make.
final class GlassesOutputWindow: NSWindow {
    init(content: NSView, screen: NSScreen) {
        super.init(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        level = .screenSaver                       // above the glasses' menu bar and Dock
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary, .fullScreenDisallowsTiling]
        backgroundColor = .black
        isOpaque = true
        hasShadow = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        title = "Glasses"
        content.frame = NSRect(origin: .zero, size: screen.frame.size)
        content.autoresizingMask = [.width, .height]
        contentView = content
        setFrame(screen.frame, display: true)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
