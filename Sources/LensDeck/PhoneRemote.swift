import Foundation
import Network
import Security
import CryptoKit

/// What the phone reports ~60 times a second: where it points (radians, relative to where it pointed at the
/// last recenter: yaw + = left, pitch + = up, roll), its buttons and its thumbstick (-1…1, y + = down).
struct PhoneState: Equatable {
    struct Buttons: OptionSet, Hashable {
        let rawValue: Int
        static let trigger = Buttons(rawValue: 1), grip = Buttons(rawValue: 2), a = Buttons(rawValue: 4), b = Buttons(rawValue: 8)
        static let menu = Buttons(rawValue: 16), stick = Buttons(rawValue: 32)
    }
    var yaw = 0.0, pitch = 0.0, roll = 0.0
    var buttons: Buttons = []
    var stickX = 0.0, stickY = 0.0
}

/// The phone as a Quest-style controller: LensDeck serves a controller web page over HTTPS on the local
/// network (phones only give web pages the gyroscope on secure pages, so LensDeck makes its own certificate),
/// and the page streams the phone's orientation, buttons and thumbstick back over a WebSocket.
/// Nothing leaves your network; only one phone is used at a time (the newest).
final class PhoneRemote {
    static let port: UInt16 = 8765
    /// Called on the main queue.
    var onState: ((PhoneState) -> Void)?
    var onRecenter: (() -> Void)?
    /// Touchpad and keyboard messages (`t` = m move, mb button, c click, w scroll, k text, key, sw app switcher,
    /// ctr center, p still here), on the main queue.
    var onInput: (([String: Any]) -> Void)?
    var onConnectionChange: ((String?) -> Void)?
    /// A computer sharing its screen from the /pc page connected (its name) or left (nil), on the main queue.
    var onPC: ((String?) -> Void)?
    /// One encoded frame from that computer, on the server's queue (see PCStream).
    var onPCFrame: ((Data) -> Void)?

    private var listener: NWListener?
    private var clients: [ObjectIdentifier: Client] = [:]
    private weak var active: Client?
    private weak var pc: Client?
    private(set) var pcName: String?
    private let queue = DispatchQueue(label: "PhoneRemote")
    private(set) var phoneName: String?
    private(set) var error: String?

    var isRunning: Bool { listener != nil }

    /// https://<this Mac's address>:8765 — what the QR code holds.
    var url: String? { Self.localAddress().map { "https://\($0):\(Self.port)" } }

    func start() {
        guard listener == nil else { return }
        guard let identity = Self.identity() else { error = "Couldn't create the secure connection certificate."; return }
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_local_identity(tls.securityProtocolOptions, sec_identity_create(identity)!)
        sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv12)
        let params = NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
        params.allowLocalEndpointReuse = true
        do {
            let l = try NWListener(using: params, on: NWEndpoint.Port(rawValue: Self.port)!)
            l.newConnectionHandler = { [weak self] conn in self?.accept(conn) }
            l.stateUpdateHandler = { [weak self] st in
                if case .failed(let e) = st { DispatchQueue.main.async { self?.error = "Phone controller stopped: \(e)" } }
            }
            l.start(queue: queue)
            listener = l
            error = nil
        } catch {
            self.error = "Port \(Self.port) is busy: \(error.localizedDescription)"
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        clients.values.forEach { $0.conn.cancel() }
        clients = [:]
        setPhone(nil)
    }

    /// Vibrate the phone (Android; iPhones don't let web pages vibrate).
    func vibrate(milliseconds: Int) {
        queue.async { self.active?.sendText("{\"t\":\"v\",\"ms\":\(milliseconds)}") }
    }

    /// Ask the sharing computer for a key frame (the Mac's decoder starts there).
    func requestPCKeyFrame() {
        queue.async { self.pc?.sendText("{\"t\":\"kf\"}") }
    }

    /// https://<this Mac's address>:8765/pc — what a Windows PC opens to share its screen.
    var pcURL: String? { url.map { $0 + "/pc" } }

    /// Show a short message on the phone (what the buttons do right now).
    func hint(_ text: String) {
        let json = (try? JSONSerialization.data(withJSONObject: ["t": "h", "s": text])).flatMap { String(data: $0, encoding: .utf8) }
        if let json { queue.async { self.active?.sendText(json) } }
    }

    private func setPhone(_ name: String?) {
        DispatchQueue.main.async {
            self.phoneName = name
            self.onConnectionChange?(name)
        }
    }

    // MARK: Connections

    private func accept(_ conn: NWConnection) {
        let c = Client(conn: conn)
        clients[ObjectIdentifier(c)] = c
        c.onClose = { [weak self, weak c] in
            guard let self, let c else { return }
            self.clients.removeValue(forKey: ObjectIdentifier(c))
            if self.active === c { self.active = nil; self.setPhone(nil) }
            if self.pc === c { self.pc = nil; DispatchQueue.main.async { self.pcName = nil; self.onPC?(nil) } }
        }
        c.onBinary = { [weak self, weak c] data in
            guard let self, let c, c.isPC, self.pc === c else { return }
            self.onPCFrame?(data)
        }
        c.onMessage = { [weak self, weak c] text in
            guard let self, let c else { return }
            self.handle(text, from: c)
        }
        c.start(queue: queue)
    }

    private func handle(_ text: String, from c: Client) {
        guard let data = text.data(using: .utf8), let m = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let t = m["t"] as? String else { return }
        // A computer sharing its screen (the /pc page) — never the phone.
        if t == "pc" {
            c.isPC = true
            let old = pc
            pc = c
            if let old, old !== c { old.conn.cancel() }   // the newest computer wins
            let name = (m["n"] as? String).map { $0.isEmpty ? "PC" : $0 } ?? "PC"
            DispatchQueue.main.async { self.pcName = name; self.onPC?(name) }
            return
        }
        if c.isPC { return }
        if active !== c {
            active = c
            setPhone((m["n"] as? String) ?? "Phone")
        }
        switch t {
        case "hi":
            setPhone((m["n"] as? String) ?? "Phone")
        case "s":
            var s = PhoneState()
            s.yaw = m["y"] as? Double ?? 0
            s.pitch = m["p"] as? Double ?? 0
            s.roll = m["r"] as? Double ?? 0
            s.buttons = PhoneState.Buttons(rawValue: m["b"] as? Int ?? 0)
            s.stickX = m["x"] as? Double ?? 0
            s.stickY = m["z"] as? Double ?? 0
            DispatchQueue.main.async { self.onState?(s) }
        case "rc":
            DispatchQueue.main.async { self.onRecenter?() }
        case "m", "mb", "c", "w", "k", "key", "sw", "ctr", "p":
            DispatchQueue.main.async { self.onInput?(m) }
        default: break
        }
    }

    // MARK: Certificate

    private static var supportDir: URL {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("LensDeck")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    /// A self-signed certificate made once with macOS's openssl and kept in Application Support
    /// (loaded into memory only on macOS 15+, never into your keychain).
    static func identity() -> SecIdentity? {
        let p12 = supportDir.appendingPathComponent("phone-controller.p12")
        let pass = "lensdeck"
        if !FileManager.default.fileExists(atPath: p12.path) {
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("lensdeck-cert-\(UUID().uuidString)")
            try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: tmp) }
            let key = tmp.appendingPathComponent("key.pem").path, cert = tmp.appendingPathComponent("cert.pem").path
            guard run("/usr/bin/openssl", ["req", "-x509", "-newkey", "rsa:2048", "-nodes", "-keyout", key, "-out", cert,
                                           "-days", "3650", "-subj", "/CN=LensDeck Phone Controller"]),
                  run("/usr/bin/openssl", ["pkcs12", "-export", "-inkey", key, "-in", cert, "-out", p12.path,
                                           "-passout", "pass:\(pass)", "-name", "LensDeck"])
            else { return nil }
        }
        guard let data = try? Data(contentsOf: p12) else { return nil }
        var items: CFArray?
        var options: [String: Any] = [kSecImportExportPassphrase as String: pass]
        // Keep the key in LensDeck's memory only. Imported into the login keychain, macOS would ask for your
        // keychain password every time LensDeck uses it (and again after each update).
        if #available(macOS 15.0, *) { options[kSecImportToMemoryOnly as String] = true }
        let status = SecPKCS12Import(data as CFData, options as CFDictionary, &items)
        guard status == errSecSuccess, let first = (items as? [[String: Any]])?.first,
              let id = first[kSecImportItemIdentity as String] else {
            try? FileManager.default.removeItem(at: p12)   // made by an incompatible openssl: make a new one next time
            return nil
        }
        return (id as! SecIdentity)
    }

    @discardableResult
    private static func run(_ tool: String, _ args: [String]) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return false }
        p.waitUntilExit()
        return p.terminationStatus == 0
    }

    /// The Mac's Wi-Fi / Ethernet IPv4 address (en0 first).
    static func localAddress() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }
        var found: [(String, String)] = []
        for p in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let a = p.pointee
            guard let sa = a.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET), (a.ifa_flags & UInt32(IFF_UP)) != 0,
                  (a.ifa_flags & UInt32(IFF_LOOPBACK)) == 0 else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
            let name = String(cString: a.ifa_name), ip = String(cString: host)
            if name.hasPrefix("en") || name.hasPrefix("bridge") { found.append((name, ip)) }
        }
        return (found.first { $0.0 == "en0" } ?? found.first)?.1
    }
}

// MARK: - One phone connection: HTTPS page or WebSocket

private final class Client {
    let conn: NWConnection
    var onMessage: ((String) -> Void)?
    var onBinary: ((Data) -> Void)?
    var onClose: (() -> Void)?
    /// This connection is a computer sharing its screen.
    var isPC = false
    private var partial: (opcode: UInt8, data: Data)?
    private var buffer = Data()
    private var isSocket = false
    private var closed = false

    init(conn: NWConnection) { self.conn = conn }

    func start(queue: DispatchQueue) {
        conn.stateUpdateHandler = { [weak self] st in
            switch st {
            case .failed, .cancelled: self?.close()
            default: break
            }
        }
        conn.start(queue: queue)
        receive()
    }

    private func close() {
        guard !closed else { return }
        closed = true
        conn.cancel()
        onClose?()
    }

    private func receive() {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, done, error in
            guard let self else { return }
            if let data { self.buffer.append(data); self.process() }
            if done || error != nil { self.close(); return }
            if !self.closed { self.receive() }
        }
    }

    private func process() {
        if !isSocket {
            guard let end = buffer.range(of: Data("\r\n\r\n".utf8)) else { return }
            let head = String(decoding: buffer[..<end.lowerBound], as: UTF8.self)
            buffer.removeSubrange(..<end.upperBound)
            handleHTTP(head)
        }
        while isSocket, let raw = nextFrame() {
            var frame = (opcode: raw.opcode, payload: raw.payload)
            // A message split over several frames: collect it until the last one.
            if raw.opcode == 0x0 {
                guard var p = partial else { continue }
                p.data.append(raw.payload)
                if !raw.fin { partial = p; continue }
                partial = nil
                frame = (p.opcode, p.data)
            } else if (raw.opcode == 0x1 || raw.opcode == 0x2) && !raw.fin {
                partial = (raw.opcode, raw.payload)
                continue
            }
            switch frame.opcode {
            case 0x1: onMessage?(String(decoding: frame.payload, as: UTF8.self))
            case 0x2: onBinary?(frame.payload)
            case 0x8: close(); return
            case 0x9: send(opcode: 0xA, frame.payload)
            default: break
            }
        }
    }

    private func handleHTTP(_ head: String) {
        let lines = head.components(separatedBy: "\r\n")
        let path = lines.first?.split(separator: " ").dropFirst().first.map(String.init) ?? "/"
        var headers: [String: String] = [:]
        for l in lines.dropFirst() {
            if let i = l.firstIndex(of: ":") {
                headers[l[..<i].lowercased()] = l[l.index(after: i)...].trimmingCharacters(in: .whitespaces)
            }
        }
        if headers["upgrade"]?.lowercased() == "websocket", let key = headers["sec-websocket-key"] {
            let accept = Data(Insecure.SHA1.hash(data: Data((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").utf8))).base64EncodedString()
            let reply = "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: \(accept)\r\n\r\n"
            conn.send(content: Data(reply.utf8), completion: .contentProcessed { _ in })
            isSocket = true
            return
        }
        let page = path.split(separator: "?").first.map(String.init) ?? path
        let (status, type, body): (String, String, Data) = page == "/"
            ? ("200 OK", "text/html; charset=utf-8", Data(PhoneRemotePage.html.utf8))
            : page == "/pc" || page == "/pc/"
            ? ("200 OK", "text/html; charset=utf-8", Data(PCSharePage.html.utf8))
            : ("404 Not Found", "text/plain", Data("Not found".utf8))
        let reply = "HTTP/1.1 \(status)\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
        conn.send(content: Data(reply.utf8) + body, completion: .contentProcessed { [weak self] _ in self?.close() })
    }

    /// One complete WebSocket frame from the buffer (client frames are masked).
    private func nextFrame() -> (opcode: UInt8, fin: Bool, payload: Data)? {
        let b = [UInt8](buffer.prefix(14))
        guard b.count >= 2 else { return nil }
        let opcode = b[0] & 0x0F, fin = b[0] & 0x80 != 0, masked = b[1] & 0x80 != 0
        var len = Int(b[1] & 0x7F), offset = 2
        if len == 126 { guard b.count >= 4 else { return nil }; len = Int(b[2]) << 8 | Int(b[3]); offset = 4 }
        else if len == 127 {
            guard b.count >= 10 else { return nil }
            len = (2..<10).reduce(0) { $0 << 8 | Int(b[$1]) }
            offset = 10
        }
        let maskLen = masked ? 4 : 0
        guard buffer.count >= offset + maskLen + len else { return nil }
        let start = buffer.startIndex
        let mask = masked ? [UInt8](buffer[(start + offset)..<(start + offset + 4)]) : [0, 0, 0, 0]
        var payload = [UInt8](buffer[(start + offset + maskLen)..<(start + offset + maskLen + len)])
        if masked {
            // Unmask 4 bytes at a time (screen frames are big).
            let m32 = UInt32(mask[0]) | UInt32(mask[1]) << 8 | UInt32(mask[2]) << 16 | UInt32(mask[3]) << 24
            payload.withUnsafeMutableBytes { raw in
                let words = raw.count / 4
                if words > 0 {
                    let w = raw.baseAddress!.assumingMemoryBound(to: UInt32.self)
                    for i in 0..<words { w[i] ^= m32 }
                }
                for i in (words * 4)..<raw.count { raw[i] ^= mask[i % 4] }
            }
        }
        buffer.removeSubrange(start..<(start + offset + maskLen + len))
        if buffer.isEmpty { buffer = Data() }   // fresh storage, so indices start at 0 again
        return (opcode, fin, Data(payload))
    }

    func sendText(_ s: String) { send(opcode: 0x1, Data(s.utf8)) }

    private func send(opcode: UInt8, _ payload: Data) {
        guard isSocket, !closed else { return }
        var frame = Data([0x80 | opcode])
        if payload.count < 126 { frame.append(UInt8(payload.count)) }
        else { frame.append(126); frame.append(UInt8(payload.count >> 8 & 0xFF)); frame.append(UInt8(payload.count & 0xFF)) }
        frame.append(payload)
        conn.send(content: frame, completion: .contentProcessed { _ in })
    }
}
