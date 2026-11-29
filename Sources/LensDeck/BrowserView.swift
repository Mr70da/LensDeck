import AppKit
import WebKit
import simd

/// Forwards WebXR messages without the user-content controller keeping the browser alive.
private final class XRMessageProxy: NSObject, WKScriptMessageHandlerWithReply {
    weak var target: BrowserView?
    init(_ target: BrowserView) { self.target = target }
    func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        guard let target else { return replyHandler(nil, "browser closed") }
        target.handleXRMessage(message, reply: replyHandler)
    }
}

/// A flat icon button for the dark toolbar: SF Symbol, rounded highlight under the mouse.
final class IconButton: NSButton {
    private var hovering = false { didSet { updateLook() } }
    var accent: NSColor? { didSet { updateLook() } }

    init(_ symbol: String, _ tip: String, target: AnyObject?, action: Selector?, size: CGFloat = 17) {
        super.init(frame: .zero)
        self.target = target
        self.action = action
        isBordered = false
        bezelStyle = .regularSquare
        imagePosition = .imageOnly
        toolTip = tip
        setAccessibilityLabel(tip)
        setSymbol(symbol, size: size)
        wantsLayer = true
        layer?.cornerRadius = 8
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 34).isActive = true
        heightAnchor.constraint(equalToConstant: 34).isActive = true
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
        updateLook()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not used") }

    func setSymbol(_ symbol: String, size: CGFloat = 17) {
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: toolTip)?
            .withSymbolConfiguration(.init(pointSize: size, weight: .medium))
    }

    override var isEnabled: Bool { didSet { updateLook() } }

    private func updateLook() {
        contentTintColor = !isEnabled ? NSColor.white.withAlphaComponent(0.25) : accent ?? NSColor.white.withAlphaComponent(0.85)
        layer?.backgroundColor = hovering && isEnabled ? NSColor.white.withAlphaComponent(0.12).cgColor : nil
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
}

/// The in-app browser. YouTube: on a video page, "Watch in VR" (⌘Return) plays it on the glasses right
/// away (YouTubeVR); "Download" (⌥⌘Return) hands the video to
/// the stereo/360 player. WebXR: pages see a VR headset (`navigator.xr`); entering VR puts the glasses
/// in 3D full screen and the page draws both eyes, following your head.
/// Browser features: favorites bar, smart address bar (address, Google or YouTube search), loading bar,
/// page zoom, find in page, pop-up links open in place, page dialogs, file upload, video full screen.
final class BrowserView: NSView, WKNavigationDelegate, WKUIDelegate, NSTextFieldDelegate {
    let webView: WKWebView
    var onWatch: ((_ videoID: String, _ layoutHint: String?) -> Void)?
    var onClose: (() -> Void)?
    /// A page asked for VR. Call the completion with nil once the glasses show it, or an error message.
    var onXRStart: ((_ done: @escaping (String?) -> Void) -> Void)?
    var onXREnd: (() -> Void)?
    /// The page asked to recenter the head (YouTube VR's control bar).
    var onXRRecenter: (() -> Void)?
    /// Head orientation for WebXR (x right, y up, -z forward — the same axes as WebXR).
    var poseProvider: (() -> simd_quatf)?
    private(set) var xrActive = false
    /// Mouse movement not yet sent to the page (aims the active hand controller), and the VR zoom.
    private var aimDelta = CGPoint.zero
    private(set) var xrZoom: CGFloat = 1
    /// Distance between the eyes for WebXR, in millimeters (50–80, saved between launches).
    var ipdMillimeters: Double = {
        let v = UserDefaults.standard.double(forKey: "webxrIPD")
        return v == 0 ? 64 : v
    }() {
        didSet {
            ipdMillimeters = min(max(ipdMillimeters.rounded(), 50), 80)
            UserDefaults.standard.set(ipdMillimeters, forKey: "webxrIPD")
        }
    }
    private let xrLabels = [NSTextField(labelWithString: ""), NSTextField(labelWithString: "")]
    private var xrLabelHide: DispatchWorkItem?

    /// A short message in both eyes at the same spot (so it sits at screen depth) while in VR.
    func showXRMessage(_ text: String) {
        let w = bounds.width / 2
        for (i, l) in xrLabels.enumerated() {
            if l.superview == nil {
                l.font = .systemFont(ofSize: 22, weight: .semibold)
                l.textColor = .white
                l.alignment = .center
                l.wantsLayer = true
                l.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.7).cgColor
                l.layer?.cornerRadius = 10
                addSubview(l, positioned: .above, relativeTo: nil)
            }
            l.stringValue = "  \(text)  "
            l.sizeToFit()
            l.frame = NSRect(x: CGFloat(i) * w + (w - l.frame.width) / 2, y: 60,
                             width: l.frame.width, height: l.frame.height + 8)
            l.isHidden = false
        }
        xrLabelHide?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.xrLabels.forEach { $0.isHidden = true } }
        xrLabelHide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    func addAim(dx: CGFloat, dy: CGFloat) { aimDelta.x += dx; aimDelta.y += dy }
    /// Multiplies the zoom (> 1 = closer, < 1 = wider view), 0.25…4. Returns the new zoom.
    @discardableResult func zoomXR(by factor: CGFloat) -> CGFloat {
        xrZoom = factor == 0 ? 1 : min(max(xrZoom * factor, 0.25), 4)
        return xrZoom
    }
    private var xrFrame: WKFrameInfo?
    private var poseTimer: Timer?

    // MARK: Chrome (toolbar, favorites, find bar)

    private let chrome = NSStackView()
    private var webTopToChrome: NSLayoutConstraint!
    private var webTopToEdge: NSLayoutConstraint!
    private lazy var back = IconButton("chevron.left", "Back (⌘[)", target: self, action: #selector(goBack))
    private lazy var forward = IconButton("chevron.right", "Forward (⌘])", target: self, action: #selector(goForward))
    private lazy var reload = IconButton("arrow.clockwise", "Reload (⌘R)", target: self, action: #selector(reloadOrStop))
    private lazy var home = IconButton("house", "YouTube home", target: self, action: #selector(goHome))
    private lazy var star = IconButton("star", "Add to favorites (⌘D)", target: self, action: #selector(toggleFavorite))
    private lazy var menuButton = IconButton("ellipsis.circle", "More", target: self, action: #selector(showMoreMenu))
    private lazy var close = IconButton("xmark", "Close browser (⌘W)", target: self, action: #selector(closeTapped))
    private let address = NSTextField()
    private let watch = NSButton(title: "Watch in VR", target: nil, action: nil)
    private let download = NSButton(title: "Download", target: nil, action: nil)
    private let progress = CALayer()
    private let progressHost = NSView()
    private let favoritesBar = NSStackView()
    private let findBar = NSStackView()
    private let findField = NSSearchField()
    private let findStatus = NSTextField(labelWithString: "")
    private let zoomLabel = NSTextField(labelWithString: "")
    private var observers: [NSKeyValueObservation] = []
    private var mobileSite = false

    static let homeURL = URL(string: "https://www.youtube.com")!
    private static let desktopAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"
    private static let mobileAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"

    struct Favorite: Codable, Equatable { var title: String; var url: String }
    private static let defaultFavorites = [
        Favorite(title: "YouTube", url: "https://www.youtube.com"),
        Favorite(title: "360° Videos", url: "https://www.youtube.com/results?search_query=360+video+4k"),
        Favorite(title: "VR180", url: "https://www.youtube.com/results?search_query=vr180"),
        Favorite(title: "3D SBS", url: "https://www.youtube.com/results?search_query=3d+sbs"),
        Favorite(title: "WebXR Samples", url: "https://immersive-web.github.io/webxr-samples/"),
        Favorite(title: "VR Websites", url: "https://immersiveweb.dev"),
        Favorite(title: "Google", url: "https://www.google.com"),
    ]
    private var favorites: [Favorite] = {
        if let d = UserDefaults.standard.data(forKey: "browserFavorites"),
           let f = try? JSONDecoder().decode([Favorite].self, from: d) { return f }
        return defaultFavorites
    }() {
        didSet {
            if let d = try? JSONEncoder().encode(favorites) { UserDefaults.standard.set(d, forKey: "browserFavorites") }
            rebuildFavorites()
            updateStar()
        }
    }

    override init(frame: NSRect) {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()          // stay signed in between launches
        config.mediaTypesRequiringUserActionForPlayback = []
        config.preferences.isElementFullscreenEnabled = true   // a video's own full-screen button works
        config.preferences.javaScriptCanOpenWindowsAutomatically = true
        webView = WKWebView(frame: .zero, configuration: config)
        // Desktop Safari's user agent: YouTube serves its full site and 360 player.
        webView.customUserAgent = Self.desktopAgent
        webView.allowsBackForwardNavigationGestures = true
        webView.allowsMagnification = true
        super.init(frame: frame)
        appearance = NSAppearance(named: .darkAqua)
        wantsLayer = true
        layer?.backgroundColor = NSColor(calibratedRed: 0.07, green: 0.08, blue: 0.11, alpha: 1).cgColor

        buildChrome()
        webView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(webView)
        webTopToChrome = webView.topAnchor.constraint(equalTo: chrome.bottomAnchor)
        webTopToEdge = webView.topAnchor.constraint(equalTo: topAnchor)
        NSLayoutConstraint.activate([
            chrome.topAnchor.constraint(equalTo: topAnchor),
            chrome.leadingAnchor.constraint(equalTo: leadingAnchor),
            chrome.trailingAnchor.constraint(equalTo: trailingAnchor),
            webTopToChrome,
            webView.leadingAnchor.constraint(equalTo: leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        webView.navigationDelegate = self
        webView.uiDelegate = self
        let content = webView.configuration.userContentController
        content.addUserScript(WKUserScript(source: WebXRPolyfill.source, injectionTime: .atDocumentStart,
                                           forMainFrameOnly: false, in: .page))
        content.addScriptMessageHandler(XRMessageProxy(self), contentWorld: .page, name: "sbsxr")
        content.addUserScript(WKUserScript(source: WebVolume.source, injectionTime: .atDocumentStart,
                                           forMainFrameOnly: false, in: .page))
        content.addUserScript(WKUserScript(source: YouTubeVR.source, injectionTime: .atDocumentStart,
                                           forMainFrameOnly: true, in: .page))
        let changed: () -> Void = { [weak self] in DispatchQueue.main.async { self?.urlChanged() } }
        observers += [
            webView.observe(\.url, options: [.initial, .new]) { _, _ in changed() },
            webView.observe(\.canGoBack, options: [.new]) { _, _ in changed() },
            webView.observe(\.canGoForward, options: [.new]) { _, _ in changed() },
            webView.observe(\.isLoading, options: [.new]) { _, _ in changed() },
            webView.observe(\.title, options: [.new]) { _, _ in changed() },
        ]
        observers.append(webView.observe(\.estimatedProgress, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async { self?.updateProgress() }
        })
        webView.load(URLRequest(url: Self.homeURL))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not used") }

    private func buildChrome() {
        // Address bar: rounded, big enough to read on the glasses.
        address.font = .systemFont(ofSize: 16)
        address.placeholderString = "Search Google or YouTube, or type an address"
        address.bezelStyle = .roundedBezel
        address.delegate = self
        address.target = self
        address.action = #selector(addressEntered)
        address.cell?.isScrollable = true
        address.cell?.wraps = false
        address.setContentHuggingPriority(.defaultLow, for: .horizontal)
        address.heightAnchor.constraint(equalToConstant: 32).isActive = true

        // Watch in VR: YouTube's own stream drawn around you, starts at once (YouTubeVR).
        watch.target = self
        watch.action = #selector(watchInVR)
        watch.bezelStyle = .rounded
        watch.bezelColor = .systemRed
        watch.image = NSImage(systemSymbolName: "visionpro", accessibilityDescription: nil)
            ?? NSImage(systemSymbolName: "eyeglasses", accessibilityDescription: nil)
        watch.imagePosition = .imageLeading
        watch.font = .systemFont(ofSize: 15, weight: .semibold)
        watch.keyEquivalent = "\r"
        watch.keyEquivalentModifierMask = [.command]
        watch.toolTip = "Watch now in VR on the glasses: 360°, 180°, 3D or a big cinema screen (⌘Return)"
        // Download: the best version (up to 8K) into the app's player — sharper, works offline.
        download.target = self
        download.action = #selector(watchTapped)
        download.bezelStyle = .rounded
        download.image = NSImage(systemSymbolName: "arrow.down.circle", accessibilityDescription: nil)
        download.imagePosition = .imageLeading
        download.font = .systemFont(ofSize: 14, weight: .medium)
        download.keyEquivalent = "\r"
        download.keyEquivalentModifierMask = [.command, .option]
        download.toolTip = "Download the best version (up to 8K) and play it in the 3D / 360° player (⌥⌘Return)"

        zoomLabel.font = .systemFont(ofSize: 12, weight: .medium)
        zoomLabel.textColor = NSColor.white.withAlphaComponent(0.6)

        let toolbar = NSStackView(views: [back, forward, reload, home, address, zoomLabel, star, watch, download, menuButton, close])
        toolbar.orientation = .horizontal
        toolbar.spacing = 6
        toolbar.setCustomSpacing(12, after: home)
        toolbar.setCustomSpacing(12, after: address)
        toolbar.edgeInsets = NSEdgeInsets(top: 8, left: 10, bottom: 6, right: 10)

        // Thin loading bar under the toolbar.
        progressHost.wantsLayer = true
        progressHost.translatesAutoresizingMaskIntoConstraints = false
        progressHost.heightAnchor.constraint(equalToConstant: 2).isActive = true
        progress.backgroundColor = NSColor.systemBlue.cgColor
        progressHost.layer?.addSublayer(progress)

        favoritesBar.orientation = .horizontal
        favoritesBar.spacing = 4
        favoritesBar.edgeInsets = NSEdgeInsets(top: 2, left: 12, bottom: 6, right: 12)
        favoritesBar.setClippingResistancePriority(.defaultLow, for: .horizontal)
        rebuildFavorites()

        // Find in page (⌘F).
        findField.placeholderString = "Find in page"
        findField.target = self
        findField.action = #selector(findNext)
        findField.sendsSearchStringImmediately = false
        findField.widthAnchor.constraint(equalToConstant: 260).isActive = true
        findStatus.textColor = NSColor.white.withAlphaComponent(0.6)
        let prev = IconButton("chevron.up", "Previous match (⇧⌘G)", target: self, action: #selector(findPrevious), size: 13)
        let next = IconButton("chevron.down", "Next match (⌘G)", target: self, action: #selector(findNext), size: 13)
        let done = IconButton("xmark.circle.fill", "Done (Esc)", target: self, action: #selector(hideFind), size: 14)
        findBar.setViews([findField, prev, next, findStatus, NSView(), done], in: .leading)
        findBar.orientation = .horizontal
        findBar.spacing = 6
        findBar.edgeInsets = NSEdgeInsets(top: 0, left: 12, bottom: 6, right: 12)
        findBar.isHidden = true

        let divider = NSBox()
        divider.boxType = .separator

        chrome.setViews([toolbar, favoritesBar, findBar, progressHost, divider], in: .top)
        chrome.orientation = .vertical
        chrome.alignment = .leading
        chrome.spacing = 0
        chrome.translatesAutoresizingMaskIntoConstraints = false
        for v in chrome.arrangedSubviews { v.widthAnchor.constraint(equalTo: chrome.widthAnchor).isActive = true }
        chrome.wantsLayer = true
        chrome.layer?.backgroundColor = NSColor(calibratedRed: 0.10, green: 0.11, blue: 0.15, alpha: 1).cgColor
        addSubview(chrome)
    }

    override func layout() {
        super.layout()
        updateProgress()
    }

    private func updateProgress() {
        let p = webView.isLoading ? max(webView.estimatedProgress, 0.05) : 0
        CATransaction.begin()
        CATransaction.setDisableActions(!webView.isLoading)
        progress.frame = CGRect(x: 0, y: 0, width: progressHost.bounds.width * p, height: 2)
        progress.opacity = webView.isLoading ? 1 : 0
        CATransaction.commit()
    }

    // MARK: Favorites

    private func rebuildFavorites() {
        favoritesBar.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (i, f) in favorites.enumerated() {
            let b = NSButton(title: f.title, target: self, action: #selector(openFavorite(_:)))
            b.tag = i
            b.bezelStyle = .recessed
            b.showsBorderOnlyWhileMouseInside = true
            b.font = .systemFont(ofSize: 13, weight: .medium)
            b.contentTintColor = NSColor.white.withAlphaComponent(0.85)
            b.toolTip = f.url
            let menu = NSMenu()
            let remove = NSMenuItem(title: "Remove “\(f.title)”", action: #selector(removeFavorite(_:)), keyEquivalent: "")
            remove.target = self
            remove.tag = i
            menu.addItem(remove)
            b.menu = menu   // right-click
            favoritesBar.addArrangedSubview(b)
        }
        if favorites.isEmpty {
            let hint = NSTextField(labelWithString: "Click ☆ to add the page you're on")
            hint.textColor = NSColor.white.withAlphaComponent(0.4)
            favoritesBar.addArrangedSubview(hint)
        }
    }

    @objc private func openFavorite(_ sender: NSButton) {
        guard favorites.indices.contains(sender.tag), let url = URL(string: favorites[sender.tag].url) else { return }
        load(url)
        focus()
    }

    @objc private func removeFavorite(_ sender: NSMenuItem) {
        guard favorites.indices.contains(sender.tag) else { return }
        favorites.remove(at: sender.tag)
    }

    private var currentFavoriteIndex: Int? {
        guard let u = webView.url?.absoluteString else { return nil }
        return favorites.firstIndex { $0.url == u }
    }

    @objc private func toggleFavorite() {
        guard let url = webView.url else { return }
        if let i = currentFavoriteIndex {
            favorites.remove(at: i)
        } else {
            var title = webView.title ?? url.host ?? url.absoluteString
            title = title.replacingOccurrences(of: " - YouTube", with: "")
            if title.count > 24 { title = String(title.prefix(23)) + "…" }
            favorites.append(Favorite(title: title.isEmpty ? (url.host ?? "Page") : title, url: url.absoluteString))
        }
    }

    private func updateStar() {
        let on = currentFavoriteIndex != nil
        star.setSymbol(on ? "star.fill" : "star")
        star.accent = on ? .systemYellow : nil
        star.toolTip = on ? "Remove from favorites (⌘D)" : "Add to favorites (⌘D)"
        star.isEnabled = webView.url != nil
    }

    // MARK: More menu

    @objc private func showMoreMenu() {
        let m = NSMenu()
        func add(_ title: String, _ sel: Selector, _ key: String = "", _ symbol: String? = nil, on: Bool = false) {
            let item = NSMenuItem(title: title, action: sel, keyEquivalent: key)
            item.target = self
            item.state = on ? .on : .off
            if let symbol { item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
            m.addItem(item)
        }
        add("Zoom In", #selector(zoomIn), "=", "plus.magnifyingglass")
        add("Zoom Out", #selector(zoomOut), "-", "minus.magnifyingglass")
        add("Actual Size", #selector(zoomReset), "0", "1.magnifyingglass")
        m.addItem(.separator())
        add("Find in Page…", #selector(showFind), "f", "text.magnifyingglass")
        add("Reload", #selector(reloadOrStop), "r", "arrow.clockwise")
        add("Request Mobile Site", #selector(toggleMobile), "", "iphone", on: mobileSite)
        m.addItem(.separator())
        add("Copy Link", #selector(copyLink), "", "link")
        add("Open in Safari", #selector(openInSafari), "", "safari")
        m.addItem(.separator())
        add("Reset Favorites", #selector(resetFavorites), "", "star.slash")
        add("Clear History & Cookies…", #selector(clearData), "", "trash")
        m.popUp(positioning: nil, at: NSPoint(x: 0, y: menuButton.bounds.height + 4), in: menuButton)
    }

    @objc private func zoomIn() { setPageZoom(webView.pageZoom + 0.1) }
    @objc private func zoomOut() { setPageZoom(webView.pageZoom - 0.1) }
    @objc private func zoomReset() { setPageZoom(1) }
    private func setPageZoom(_ z: CGFloat) {
        webView.pageZoom = min(max((z * 10).rounded() / 10, 0.5), 3)
        zoomLabel.stringValue = webView.pageZoom == 1 ? "" : "\(Int((webView.pageZoom * 100).rounded()))%"
    }

    @objc private func toggleMobile() {
        mobileSite.toggle()
        webView.customUserAgent = mobileSite ? Self.mobileAgent : Self.desktopAgent
        webView.reload()
    }

    @objc private func copyLink() {
        guard let u = webView.url else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(u.absoluteString, forType: .string)
    }

    @objc private func openInSafari() { if let u = webView.url { NSWorkspace.shared.open(u) } }
    @objc private func resetFavorites() { favorites = Self.defaultFavorites }

    @objc private func clearData() {
        let alert = NSAlert()
        alert.messageText = "Clear history and cookies?"
        alert.informativeText = "This signs you out of websites in this browser (YouTube included)."
        alert.addButton(withTitle: "Clear")
        alert.addButton(withTitle: "Cancel")
        guard let w = window else { return }
        alert.beginSheetModal(for: w) { [weak self] r in
            guard r == .alertFirstButtonReturn else { return }
            let store = WKWebsiteDataStore.default()
            store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) {
                self?.webView.reload()
            }
        }
    }

    // MARK: Find

    @objc private func showFind() {
        findBar.isHidden = false
        window?.makeFirstResponder(findField)
    }

    @objc private func hideFind() {
        findBar.isHidden = true
        findStatus.stringValue = ""
        focus()
    }

    @objc private func findNext() { find(backwards: false) }
    @objc private func findPrevious() { find(backwards: true) }

    private func find(backwards: Bool) {
        let text = findField.stringValue
        guard !text.isEmpty else { findStatus.stringValue = ""; return }
        let c = WKFindConfiguration()
        c.backwards = backwards
        c.wraps = true
        webView.find(text, configuration: c) { [weak self] r in
            self?.findStatus.stringValue = r.matchFound ? "" : "Not found"
        }
    }

    // MARK: Keyboard shortcuts (⌘L, ⌘R, ⌘[, ⌘], ⌘F, ⌘G, ⌘D, ⌘= / ⌘- / ⌘0, ⌘W)

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard !xrActive, superview != nil else { return super.performKeyEquivalent(with: event) }
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if event.keyCode == 53, !findBar.isHidden, window?.firstResponder === findField.currentEditor() {
            hideFind(); return true
        }
        guard mods.contains(.command), !mods.contains(.control) else { return super.performKeyEquivalent(with: event) }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "l": focusAddressBar()
        case "r": reloadOrStop()
        case "[": goBack()
        case "]": goForward()
        case "f": showFind()
        case "g": mods.contains(.shift) ? findPrevious() : findNext()
        case "d": toggleFavorite()
        case "=", "+": zoomIn()
        case "-": zoomOut()
        case "0": zoomReset()
        case "w": closeTapped()
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }

    // MARK: Page dialogs, pop-ups, uploads

    /// Links that open a new window (target=_blank, window.open) load here instead.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil, let url = navigationAction.request.url { webView.load(URLRequest(url: url)) }
        return nil
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        pageAlert(message, buttons: ["OK"]) { _ in completionHandler() }
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        pageAlert(message, buttons: ["OK", "Cancel"]) { completionHandler($0 == .alertFirstButtonReturn) }
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        field.stringValue = defaultText ?? ""
        pageAlert(prompt, buttons: ["OK", "Cancel"], accessory: field) {
            completionHandler($0 == .alertFirstButtonReturn ? field.stringValue : nil)
        }
    }

    private func pageAlert(_ text: String, buttons: [String], accessory: NSView? = nil,
                           done: @escaping (NSApplication.ModalResponse) -> Void) {
        guard let w = window, !xrActive else { return done(.alertSecondButtonReturn) }
        let a = NSAlert()
        a.messageText = webView.url?.host ?? "This page says"
        a.informativeText = text
        buttons.forEach { a.addButton(withTitle: $0) }
        a.accessoryView = accessory
        a.beginSheetModal(for: w, completionHandler: done)
    }

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        guard let w = window else { return completionHandler(nil) }
        let p = NSOpenPanel()
        p.allowsMultipleSelection = parameters.allowsMultipleSelection
        p.canChooseDirectories = parameters.allowsDirectories
        p.beginSheetModal(for: w) { completionHandler($0 == .OK ? p.urls : nil) }
    }

    // MARK: WebXR

    fileprivate func handleXRMessage(_ message: WKScriptMessage, reply: @escaping (Any?, String?) -> Void) {
        let type = (message.body as? [String: Any])?["type"] as? String
        switch type {
        case "start":
            guard let onXRStart else { return reply(nil, "VR isn't available") }
            xrFrame = message.frameInfo
            setImmersive(true)
            onXRStart { [weak self] error in
                if error != nil { self?.setImmersive(false) }
                reply(error == nil ? true : nil, error)
            }
        case "end":
            setImmersive(false)
            onXREnd?()
            reply(true, nil)
        case "toast":
            if let text = (message.body as? [String: Any])?["text"] as? String { showXRMessage(text) }
            reply(true, nil)
        case "zoom":
            let f = ((message.body as? [String: Any])?["factor"] as? NSNumber)?.doubleValue ?? 0
            showXRMessage(String(format: "Zoom %.2f×", zoomXR(by: CGFloat(f))))
            reply(xrZoom, nil)
        case "recenter":
            onXRRecenter?()
            reply(true, nil)
        case "haptic":
            let ms = ((message.body as? [String: Any])?["ms"] as? NSNumber)?.intValue ?? 30
            onHaptic?(min(max(ms, 10), 1000))
            reply(true, nil)
        default:
            reply(nil, "unknown message")
        }
    }

    /// Called when a VR page vibrates its controller (sent on to the phone).
    var onHaptic: ((Int) -> Void)?

    /// The phone controller in a page's VR: YouTube VR's own controls, or the active hand controller.
    func sendPad(_ s: PhoneState) {
        guard xrActive else { return }
        let args = String(format: "%.4f,%.4f,%d,%.2f,%.2f", s.yaw, s.pitch, s.buttons.rawValue, s.stickX, s.stickY)
        webView.evaluateJavaScript("window.__sbsytvr && __sbsytvr.active ? __sbsytvr.pad(\(args)) : (window.__sbsxr && __sbsxr.setPad(\(args)))",
                                   in: xrFrame, in: .page) { _ in }
    }

    /// Nod in YouTube VR: play / pause.
    func youTubeTogglePlay() {
        guard xrActive else { return }
        webView.evaluateJavaScript("window.__sbsytvr && __sbsytvr.active && __sbsytvr.togglePlay()", in: xrFrame, in: .page) { _ in }
    }

    /// R in VR: YouTube VR also forgets how far the mouse turned the view.
    func recenterPage() {
        guard xrActive else { return }
        webView.evaluateJavaScript("window.__sbsytvr && __sbsytvr.active && __sbsytvr.recenter()", in: xrFrame, in: .page) { _ in }
    }

    /// Ends the page's VR session (Esc, closing the browser, leaving the page).
    func endXR() {
        guard xrActive else { return }
        webView.evaluateJavaScript("window.__sbsxr && __sbsxr.end()", in: xrFrame, in: .page) { _ in }
        // If the page is gone and can't answer, finish on our side.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self, self.xrActive else { return }
            self.setImmersive(false)
            self.onXREnd?()
        }
    }

    /// VR: no toolbar, page fills the window, head pose sent to the page every frame.
    private func setImmersive(_ on: Bool) {
        xrActive = on
        chrome.isHidden = on
        webTopToChrome.isActive = !on
        webTopToEdge.isActive = on
        poseTimer?.invalidate()
        poseTimer = nil
        aimDelta = .zero
        if on {
            xrZoom = 1
            let t = Timer(timeInterval: 1.0 / 120, repeats: true) { [weak self] _ in self?.sendPose() }
            RunLoop.main.add(t, forMode: .common)
            poseTimer = t
            window?.makeFirstResponder(webView)
        } else {
            xrFrame = nil
        }
    }

    private func sendPose() {
        guard let q = poseProvider?() else { return }
        let js = String(format: "window.__sbsxr && __sbsxr.setPose(%.6f,%.6f,%.6f,%.6f,%.2f,%.2f,%.4f,%.4f)",
                        q.imag.x, q.imag.y, q.imag.z, q.real, aimDelta.x, aimDelta.y, xrZoom, ipdMillimeters / 1000)
        aimDelta = .zero
        webView.evaluateJavaScript(js, in: xrFrame, in: .page) { _ in }
    }

    // A new page in the main frame ends any VR session of the old one.
    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        if xrActive { setImmersive(false); onXREnd?() }
    }

    // MARK: Media

    /// Stop any video playing in the page (the player takes over the audio).
    func pausePage() {
        webView.evaluateJavaScript("document.querySelectorAll('video, audio').forEach(v => v.pause())")
        webView.pauseAllMediaPlayback()
    }

    /// While the player is in front the page must stay silent. Pausing alone isn't enough (YouTube
    /// resumes, autoplays the next video, or keeps a miniplayer going), so media is suspended:
    /// nothing in the page can play until `resumeMedia()`.
    func suspendMedia() {
        pausePage()
        webView.setAllMediaPlaybackSuspended(true)
    }

    func resumeMedia() {
        webView.setAllMediaPlaybackSuspended(false)
    }

    // MARK: Navigation

    func focus() { window?.makeFirstResponder(webView) }

    func load(_ url: URL) { webView.load(URLRequest(url: url)) }

    /// Puts the cursor in the address bar with its text selected, ready to type a site or search.
    func focusAddressBar() {
        window?.makeFirstResponder(address)
        address.currentEditor()?.selectAll(nil)
    }

    private var currentVideoID: String? { webView.url.flatMap(YouTubeFetcher.videoID(from:)) }

    private func urlChanged() {
        back.isEnabled = webView.canGoBack
        forward.isEnabled = webView.canGoForward
        reload.setSymbol(webView.isLoading ? "xmark" : "arrow.clockwise")
        reload.toolTip = webView.isLoading ? "Stop" : "Reload (⌘R)"
        watch.isHidden = currentVideoID == nil   // only on a YouTube video page
        download.isHidden = currentVideoID == nil
        if window?.firstResponder != address.currentEditor() {
            address.stringValue = webView.url?.absoluteString ?? ""
        }
        updateStar()
        updateProgress()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        urlChanged()
        pushWebVolume()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { urlChanged() }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        urlChanged()
        let e = error as NSError
        guard e.code != NSURLErrorCancelled else { return }
        let html = """
        <html><body style="background:#12141c;color:#ddd;font:18px -apple-system;display:flex;align-items:center;justify-content:center;height:90vh;text-align:center">
        <div><div style="font-size:48px">⚠︎</div><h2>Can't open this page</h2><p style="opacity:.7">\(e.localizedDescription)</p></div></body></html>
        """
        webView.loadHTMLString(html, baseURL: nil)
    }

    /// Volume for sound in web pages, 0…2 (above 1 = boost). Same level as the player's.
    var webVolume: Float = 1 { didSet { pushWebVolume() } }

    private func pushWebVolume() {
        webView.evaluateJavaScript(String(format: "window.__sbsvol && __sbsvol.set(%.2f)", webVolume), in: nil, in: .page) { _ in }
    }

    @objc private func goBack() { webView.goBack() }
    @objc private func goForward() { webView.goForward() }
    @objc private func goHome() { webView.load(URLRequest(url: Self.homeURL)) }
    @objc private func reloadOrStop() { if webView.isLoading { webView.stopLoading() } else { webView.reload() } }
    @objc private func closeTapped() { pausePage(); onClose?() }

    /// An address ("youtube.com", "https://…"), or a search: YouTube's while you're on YouTube, Google's otherwise.
    @objc private func addressEntered() {
        let text = address.stringValue.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        if let url = URL(string: text), url.scheme.map({ ["http", "https", "file"].contains($0) }) == true {
            load(url)
        } else if !text.contains(" "), text.contains("."), let url = URL(string: "https://" + text), url.host != nil {
            load(url)
        } else if webView.url?.host?.contains("youtube") == true {
            var c = URLComponents(string: "https://www.youtube.com/results")!
            c.queryItems = [URLQueryItem(name: "search_query", value: text)]
            load(c.url!)
        } else {
            var c = URLComponents(string: "https://www.google.com/search")!
            c.queryItems = [URLQueryItem(name: "q", value: text)]
            load(c.url!)
        }
        focus()
    }

    /// Starts the in-page VR viewer on the playing video (see YouTubeVR).
    @objc private func watchInVR() {
        guard currentVideoID != nil else { return }
        webView.callAsyncJavaScript("return window.__sbsytvr ? await window.__sbsytvr.start({ theater }) : 'missing'",
                                    arguments: ["theater": Settings.theater], in: nil, in: .page) { [weak self] result in
            if case .success(let v) = result, (v as? String) == "missing" {
                self?.webView.reload()   // page opened before the viewer existed
            }
        }
    }

    @objc private func watchTapped() {
        guard let id = currentVideoID else { return }
        suspendMedia()
        // YouTube's own player knows the projection and 3D layout; ask it (best effort).
        let js = """
        (() => { try {
          const p = document.getElementById('movie_player');
          const r = (p && p.getPlayerResponse && p.getPlayerResponse()) || window.ytInitialPlayerResponse;
          const f = ((r && r.streamingData && r.streamingData.adaptiveFormats) || []).find(f => f.width);
          return f ? ((f.projectionType || '') + '|' + (f.stereoLayout || '')) : '';
        } catch (e) { return ''; } })()
        """
        webView.evaluateJavaScript(js) { [weak self] result, _ in
            let hint = (result as? String).flatMap { $0.isEmpty ? nil : $0 }
            self?.onWatch?(id, hint)
        }
    }
}
