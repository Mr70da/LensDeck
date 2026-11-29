import AppKit
import CryptoKit

/// A LensDeck release on GitHub: its version, notes and the zipped app.
struct ReleaseInfo: Equatable {
    var version: String
    var notes: String
    var zip: URL
    var checksum: URL?
    var page: URL?

    /// Reads GitHub's "latest release" answer. Nil when it isn't a LensDeck release with a zipped app.
    static func parse(_ data: Data) -> ReleaseInfo? {
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = j["tag_name"] as? String, j["draft"] as? Bool != true, j["prerelease"] as? Bool != true else { return nil }
        let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        let assets = (j["assets"] as? [[String: Any]] ?? []).compactMap { a -> (String, URL)? in
            guard let n = a["name"] as? String, let u = (a["browser_download_url"] as? String).flatMap(URL.init(string:)) else { return nil }
            return (n, u)
        }
        guard let zip = assets.first(where: { $0.0 == "LensDeck-\(version).zip" })?.1 else { return nil }
        return ReleaseInfo(version: version, notes: j["body"] as? String ?? "", zip: zip,
                           checksum: assets.first(where: { $0.0 == "LensDeck-\(version).zip.sha256" })?.1,
                           page: (j["html_url"] as? String).flatMap(URL.init(string:)))
    }
}

enum AppVersion {
    /// "1.10.0" > "1.9.2", "1.4" == "1.4.0". Anything after a "-" (like "-beta") is ignored.
    static func isNewer(_ a: String, than b: String) -> Bool {
        func parts(_ s: String) -> [Int] { s.split(separator: "-")[0].split(separator: ".").map { Int($0) ?? 0 } }
        let x = parts(a), y = parts(b)
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l > r }
        }
        return false
    }
}

/// Keeps LensDeck up to date from its GitHub releases: checks once a day (or from the menu), shows what's new,
/// then downloads the zip, checks it (SHA-256, bundle id, version, code signature), swaps the app in place and
/// restarts it. Your settings and permissions stay. Only github.com is contacted, and only to read the release.
final class Updater: NSObject {
    static let shared = Updater()

    /// Not while you're watching something or in VR: a quiet check waits until this says yes.
    var canInterrupt: () -> Bool = { true }

    private var feed: URL {
        // `-updateFeedURL <url>` on the command line points it somewhere else (for testing an update).
        if let s = UserDefaults.standard.string(forKey: "updateFeedURL"), let u = URL(string: s) { return u }
        return URL(string: "https://api.github.com/repos/Mr70da/LensDeck/releases/latest")!
    }
    private var checking = false
    private var waiting: ReleaseInfo?
    private var panel: NSPanel?
    private var progress: NSProgressIndicator?
    private var progressLabel: NSTextField?
    private var task: URLSessionDownloadTask?
    private var observation: NSKeyValueObservation?

    private var lastCheck: Date {
        get { UserDefaults.standard.object(forKey: "lastUpdateCheck") as? Date ?? .distantPast }
        set { UserDefaults.standard.set(newValue, forKey: "lastUpdateCheck") }
    }
    private var skipped: String? {
        get { UserDefaults.standard.string(forKey: "skippedUpdate") }
        set { UserDefaults.standard.set(newValue, forKey: "skippedUpdate") }
    }

    /// At launch and every few hours: checks if it's on and the last check was a day ago.
    func startAutomaticChecks() {
        Timer.scheduledTimer(withTimeInterval: 3 * 3600, repeats: true) { [weak self] _ in self?.checkIfDue() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in self?.checkIfDue() }
        // A found update waits until you're on the home screen or not watching anything.
        Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            guard let self, let r = self.waiting, self.canInterrupt() else { return }
            self.waiting = nil
            self.offer(r, userInitiated: false)
        }
    }

    private func checkIfDue() {
        guard Settings.autoUpdate, Date().timeIntervalSince(lastCheck) > 20 * 3600 else { return }
        check(userInitiated: false)
    }

    /// LensDeck › Check for Updates… (userInitiated: always answers, even "you're up to date").
    func check(userInitiated: Bool) {
        guard !checking, panel == nil else { panel?.makeKeyAndOrderFront(nil); return }
        checking = true
        var req = URLRequest(url: feed, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("LensDeck-Updater", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: req) { [weak self] data, response, error in
            DispatchQueue.main.async {
                guard let self else { return }
                self.checking = false
                let status = (response as? HTTPURLResponse)?.statusCode ?? 200
                guard let data, error == nil, status == 200, let r = ReleaseInfo.parse(data) else {
                    if userInitiated {
                        self.alert("Couldn't check for updates", error?.localizedDescription ?? "GitHub didn't answer (\(status)). Try again later.")
                    }
                    return
                }
                self.lastCheck = Date()
                guard AppVersion.isNewer(r.version, than: AppInfo.version) else {
                    if userInitiated { self.alert("LensDeck is up to date", "You have version \(AppInfo.version), the newest one.") }
                    return
                }
                if !userInitiated, self.skipped == r.version { return }
                if userInitiated || self.canInterrupt() { self.offer(r, userInitiated: userInitiated) } else { self.waiting = r }
            }
        }.resume()
    }

    // MARK: Asking

    private func offer(_ r: ReleaseInfo, userInitiated: Bool) {
        // Testing an update end to end: `-updateFeedURL file://… -updateInstallWithoutAsking YES` installs it
        // straight away. Only for a feed on this Mac, never one from the internet.
        if feed.isFileURL, UserDefaults.standard.bool(forKey: "updateInstallWithoutAsking") { install(r); return }
        let a = NSAlert()
        a.messageText = "LensDeck \(r.version) is available"
        a.informativeText = "You have \(AppInfo.version). It downloads, installs and restarts LensDeck in a few seconds; your settings stay."
        let notes = NSTextView(frame: NSRect(x: 0, y: 0, width: 440, height: 220))
        notes.isEditable = false
        notes.textContainerInset = NSSize(width: 6, height: 6)
        notes.textStorage?.setAttributedString(Self.render(markdown: r.notes))
        let scroll = NSScrollView(frame: notes.frame)
        scroll.documentView = notes
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        a.accessoryView = scroll
        a.addButton(withTitle: "Install and Restart")
        a.addButton(withTitle: "Later")
        a.addButton(withTitle: "Skip This Version")
        NSApp.activate(ignoringOtherApps: true)
        switch a.runModal() {
        case .alertFirstButtonReturn: install(r)
        case .alertThirdButtonReturn: skipped = r.version
        default: break
        }
    }

    /// GitHub release notes are Markdown; show them as readable text (headings bold, bullets, no ** marks).
    static func render(markdown: String) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let body: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.labelColor]
        for raw in markdown.replacingOccurrences(of: "\r", with: "").components(separatedBy: "\n") {
            var line = raw
            var attrs = body
            if line.hasPrefix("#") {
                line = line.drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespaces)
                attrs[.font] = NSFont.boldSystemFont(ofSize: 13)
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                line = "•  " + line.dropFirst(2)
            }
            // **bold** → bold, `code` → plain
            let parts = line.replacingOccurrences(of: "`", with: "").components(separatedBy: "**")
            for (i, p) in parts.enumerated() {
                var a = attrs
                if i % 2 == 1 { a[.font] = NSFont.boldSystemFont(ofSize: 12) }
                out.append(NSAttributedString(string: p, attributes: a))
            }
            out.append(NSAttributedString(string: "\n", attributes: body))
        }
        return out
    }

    private func alert(_ title: String, _ text: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        NSApp.activate(ignoringOtherApps: true)
        a.runModal()
    }

    // MARK: Installing

    enum Failure: LocalizedError {
        case download(String), checksum, contents(String), cantReplace(String)
        var errorDescription: String? {
            switch self {
            case .download(let s): return "The download failed: \(s)"
            case .checksum: return "The download is damaged (its checksum doesn't match). Nothing was changed."
            case .contents(let s): return "The download isn't a valid LensDeck: \(s). Nothing was changed."
            case .cantReplace(let s): return s
            }
        }
    }

    private func install(_ r: ReleaseInfo) {
        let current = Bundle.main.bundleURL
        if current.path.contains("/AppTranslocation/") || !FileManager.default.isWritableFile(atPath: current.deletingLastPathComponent().path) {
            let a = NSAlert()
            a.messageText = "LensDeck can't update itself from here"
            a.informativeText = current.path.contains("/AppTranslocation/")
                ? "Move LensDeck to your Applications folder first (drag it there from Downloads), open it from there, and check again."
                : "This Mac doesn't let LensDeck replace itself in \(current.deletingLastPathComponent().path). Download the new version instead."
            a.addButton(withTitle: "Open the Download Page")
            a.addButton(withTitle: "Cancel")
            if a.runModal() == .alertFirstButtonReturn { NSWorkspace.shared.open(r.page ?? r.zip) }
            return
        }
        showProgress("Downloading LensDeck \(r.version)…")
        download(r.zip) { [weak self] result in
            guard let self else { return }
            switch result {
            case .failure(let e): if self.task != nil { self.fail(e) }   // nil: you pressed Cancel
            case .success(let zip):
                self.progressLabel?.stringValue = "Checking it…"
                self.progress?.isIndeterminate = true
                self.progress?.startAnimation(nil)
                Task.detached {
                    do {
                        let app = try await Self.prepare(zip: zip, checksum: r.checksum, version: r.version)
                        await MainActor.run { self.swapAndRelaunch(with: app) }
                    } catch {
                        await MainActor.run { self.fail(error) }
                    }
                }
            }
        }
    }

    private func download(_ url: URL, done: @escaping (Result<URL, Error>) -> Void) {
        let t = URLSession.shared.downloadTask(with: url) { tmp, response, error in
            var result: Result<URL, Error>
            if let error { result = .failure(Failure.download(error.localizedDescription)) }
            else if let code = (response as? HTTPURLResponse)?.statusCode, code != 200 { result = .failure(Failure.download("error \(code)")) }
            else if let tmp {
                // The temporary file is deleted when this returns, so move it first.
                let keep = FileManager.default.temporaryDirectory.appendingPathComponent("LensDeck-update-\(UUID().uuidString).zip")
                do { try FileManager.default.moveItem(at: tmp, to: keep); result = .success(keep) }
                catch { result = .failure(Failure.download(error.localizedDescription)) }
            } else { result = .failure(Failure.download("no file")) }
            DispatchQueue.main.async { done(result) }
        }
        observation = t.progress.observe(\.fractionCompleted) { [weak self] p, _ in
            DispatchQueue.main.async {
                self?.progress?.isIndeterminate = false
                self?.progress?.doubleValue = p.fractionCompleted
            }
        }
        task = t
        t.resume()
    }

    /// Unzips and checks the new app; returns where it is. Throws without touching the installed app.
    static func prepare(zip: URL, checksum: URL?, version: String) async throws -> URL {
        defer { try? FileManager.default.removeItem(at: zip) }
        if let checksum {
            let (data, _) = try await URLSession.shared.data(from: checksum)
            let expected = String(decoding: data, as: UTF8.self).split(whereSeparator: { $0 == " " || $0 == "\n" }).first.map(String.init)?.lowercased()
            let actual = SHA256.hash(data: try Data(contentsOf: zip)).map { String(format: "%02x", $0) }.joined()
            guard expected == actual else { throw Failure.checksum }
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("LensDeck-update-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        guard run("/usr/bin/ditto", ["-x", "-k", zip.path, dir.path]) == 0 else { throw Failure.contents("it couldn't be unzipped") }
        let app = dir.appendingPathComponent("LensDeck.app")
        guard let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")) else { throw Failure.contents("no app inside") }
        guard info["CFBundleIdentifier"] as? String == Bundle.main.bundleIdentifier else { throw Failure.contents("it's a different app") }
        guard info["CFBundleShortVersionString"] as? String == version else { throw Failure.contents("it's not version \(version)") }
        guard run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path]) == 0 else { throw Failure.contents("its code signature is broken") }
        return app
    }

    @discardableResult
    static func run(_ tool: String, _ args: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return -1 }
        p.waitUntilExit()
        return p.terminationStatus
    }

    /// A small script waits for LensDeck to quit, puts the new app where the old one was (the old one goes to a
    /// backup, put back if anything fails), and opens it.
    private func swapAndRelaunch(with newApp: URL) {
        let current = Bundle.main.bundleURL.path
        let backup = FileManager.default.temporaryDirectory.appendingPathComponent("LensDeck-previous-\(UUID().uuidString).app").path
        func q(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        let script = """
        while /bin/kill -0 \(ProcessInfo.processInfo.processIdentifier) 2>/dev/null; do /bin/sleep 0.2; done
        if /bin/mv \(q(current)) \(q(backup)) && /bin/mv \(q(newApp.path)) \(q(current)); then
          /bin/rm -rf \(q(backup)) \(q(newApp.deletingLastPathComponent().path))
        else
          [ -e \(q(current)) ] || /bin/mv \(q(backup)) \(q(current))
        fi
        /usr/bin/open \(q(current))
        """
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", script]
        do { try p.run() } catch { fail(Failure.cantReplace("Couldn't start the installer: \(error.localizedDescription)")); return }
        progressLabel?.stringValue = "Restarting…"
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { NSApp.terminate(nil) }
    }

    private func fail(_ error: Error) {
        closeProgress()
        alert("The update didn't install", error.localizedDescription)
    }

    // MARK: Progress window

    private func showProgress(_ text: String) {
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 380, height: 110), styleMask: [.titled], backing: .buffered, defer: false)
        p.title = "Updating LensDeck"
        let label = NSTextField(labelWithString: text)
        let bar = NSProgressIndicator()
        bar.style = .bar
        bar.isIndeterminate = false
        bar.minValue = 0; bar.maxValue = 1
        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancelDownload))
        let stack = NSStackView(views: [label, bar, cancel])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.edgeInsets = NSEdgeInsets(top: 18, left: 20, bottom: 16, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false
        bar.widthAnchor.constraint(equalToConstant: 340).isActive = true
        p.contentView = stack
        p.center()
        p.isReleasedWhenClosed = false
        p.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        panel = p; progress = bar; progressLabel = label
    }

    @objc private func cancelDownload() {
        task?.cancel()
        task = nil
        closeProgress()
    }

    private func closeProgress() {
        observation = nil
        panel?.orderOut(nil)
        panel = nil; progress = nil; progressLabel = nil
    }
}
