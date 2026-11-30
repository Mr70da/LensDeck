import XCTest
@testable import LensDeck

final class StereoModeTests: XCTestCase {
    func testHalfSBSFromName() {
        XCTAssertEqual(StereoMode.guess(fileName: "Avatar.2009.1080p.HSBS.mkv", size: CGSize(width: 1920, height: 1080)), .halfSBS)
        XCTAssertEqual(StereoMode.guess(fileName: "Movie Half-SBS.mp4", size: CGSize(width: 1920, height: 1080)), .halfSBS)
    }

    func testFullSBSByShape() {
        XCTAssertEqual(StereoMode.guess(fileName: "clip.SBS.mp4", size: CGSize(width: 3840, height: 1080)), .fullSBS)
        XCTAssertEqual(StereoMode.guess(fileName: "clip.mp4", size: CGSize(width: 3840, height: 1080)), .fullSBS)
    }

    func testTopBottom() {
        XCTAssertEqual(StereoMode.guess(fileName: "film.HOU.mkv", size: CGSize(width: 1920, height: 1080)), .halfTB)
        XCTAssertEqual(StereoMode.guess(fileName: "film.OU.mkv", size: CGSize(width: 1920, height: 2160)), .fullTB)
    }

    func testEyeAspect() {
        XCTAssertEqual(StereoMode.halfSBS.eyeAspect(for: CGSize(width: 1920, height: 1080)), 1920.0 / 1080, accuracy: 0.001)
        XCTAssertEqual(StereoMode.fullSBS.eyeAspect(for: CGSize(width: 3840, height: 1080)), 1920.0 / 1080, accuracy: 0.001)
        XCTAssertEqual(StereoMode.fullTB.eyeAspect(for: CGSize(width: 1920, height: 2160)), 1920.0 / 1080, accuracy: 0.001)
    }

    func testCycleCoversAll() {
        var m = StereoMode.halfSBS
        var seen: Set<StereoMode> = []
        for _ in StereoMode.allCases { seen.insert(m); m = m.next }
        XCTAssertEqual(seen.count, StereoMode.allCases.count)
    }
}

final class VRModeTests: XCTestCase {
    func testGuess() {
        XCTAssertEqual(VRMode.guess(fileName: "trip_VR180.mp4", size: CGSize(width: 7680, height: 3840))?.projection, .equirect180)
        XCTAssertEqual(VRMode.guess(fileName: "dive 360.mp4", size: CGSize(width: 3840, height: 1920))?.packing, .mono)
        XCTAssertEqual(VRMode.guess(fileName: "dive 360.mp4", size: CGSize(width: 3840, height: 3840))?.packing, .topBottom)
        XCTAssertNil(VRMode.guess(fileName: "holiday.mp4", size: CGSize(width: 1920, height: 1080)))
    }
}

final class YouTubeLinkTests: XCTestCase {
    func testVideoIDs() {
        XCTAssertEqual(YouTubeFetcher.videoID(from: URL(string: "https://www.youtube.com/watch?v=abc123XYZ_-&t=4")!), "abc123XYZ_-")
        XCTAssertEqual(YouTubeFetcher.videoID(from: URL(string: "https://youtu.be/abc123")!), "abc123")
        XCTAssertEqual(YouTubeFetcher.videoID(from: URL(string: "https://www.youtube.com/shorts/xyz")!), "xyz")
        XCTAssertNil(YouTubeFetcher.videoID(from: URL(string: "https://www.youtube.com/results?search_query=360")!))
        XCTAssertNil(YouTubeFetcher.videoID(from: URL(string: "https://example.com/watch?v=abc")!))
    }
}

final class HeadFilterTests: XCTestCase {
    /// Holding still with sensor noise, the filtered angle must be far steadier than the input.
    func testStillHeadIsSteady() {
        var f = OneEuro()
        var out: [Float] = []
        var seed: UInt32 = 12345
        for i in 0..<240 {
            seed = seed &* 1664525 &+ 1013904223
            let noise = (Float(seed % 1000) / 1000 - 0.5) * 0.004
            let o = f.filter(noise, dt: 1 / 60, minCutoff: 0.5, beta: 4, deadZone: 0.1 * .pi / 180)
            if i > 60 { out.append(o) }
        }
        let spread = (out.max()! - out.min()!) * 180 / .pi
        XCTAssertLessThan(spread, 0.15, "still view moved \(spread)°")
    }

    /// After turning and stopping, the view ends where the head points.
    func testTurnArrives() {
        var f = OneEuro()
        var o: Float = 0
        for i in 0..<120 {
            let t = Float(i) / 60
            let truth: Float = t < 0.5 ? t * 1.2 : 0.6
            o = f.filter(truth, dt: 1 / 60, minCutoff: 0.5, beta: 4, deadZone: 0.1 * .pi / 180)
        }
        XCTAssertEqual(o, 0.6, accuracy: 0.004)
    }
}

final class CaptureSizeTests: XCTestCase {
    func testCapsHugeScreens() {
        let s = DisplayCapture.captureSize(CGSize(width: 7680, height: 2160))
        XCTAssertLessThanOrEqual(s.width, 5120)
        XCTAssertEqual(s.width / s.height, 7680.0 / 2160, accuracy: 0.01)
        XCTAssertEqual(DisplayCapture.captureSize(CGSize(width: 3840, height: 2160)), CGSize(width: 3840, height: 2160))
    }
}

final class SubtitleTests: XCTestCase {
    func testParsesSRT() {
        let srt = "\u{feff}1\r\n00:00:01,000 --> 00:00:03,500\r\n<i>Hello</i> there\r\n\r\n2\r\n00:00:04,000 --> 00:00:05,000\r\n{\\an8}Second\r\nline two\r\n"
        let t = SubtitleTrack.parseSRT(srt, name: "en")
        XCTAssertEqual(t.cues.count, 2)
        XCTAssertEqual(t.text(at: 0.5) ?? "none", "none")
        XCTAssertEqual(t.text(at: 2) ?? "", "Hello there")
        XCTAssertEqual(t.text(at: 4.5) ?? "", "Second\nline two")
        XCTAssertNil(t.text(at: 3.8))
        XCTAssertEqual(SubtitleTrack.time("01:02:03.250") ?? 0, 3723.25, accuracy: 0.001)
    }
}

final class LibraryTests: XCTestCase {
    func testResumeMemory() {
        let url = URL(fileURLWithPath: "/tmp/lensdeck-test-\(UUID().uuidString).mp4")
        PlaybackMemory.save(url, seconds: 600, duration: 3600)
        XCTAssertEqual(PlaybackMemory.position(url) ?? 0, 600, accuracy: 0.01)
        XCTAssertEqual(PlaybackMemory.progress(url) ?? 0, 600.0 / 3600, accuracy: 0.001)
        PlaybackMemory.save(url, seconds: 3590, duration: 3600)       // the credits: finished
        XCTAssertNil(PlaybackMemory.position(url))
        PlaybackMemory.save(url, seconds: 5, duration: 3600)          // barely started
        XCTAssertNil(PlaybackMemory.position(url))
    }

    func testPlaylistOrder() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ld-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for n in ["Show E10.mkv", "Show E2.mp4", "Show E1.mp4", "notes.txt", "Show E2.srt"] {
            FileManager.default.createFile(atPath: dir.appendingPathComponent(n).path, contents: Data())
        }
        XCTAssertEqual(Playlist.folder(of: dir.appendingPathComponent("Show E1.mp4")).map(\.lastPathComponent),
                       ["Show E1.mp4", "Show E2.mp4", "Show E10.mkv"])
        XCTAssertEqual(Playlist.neighbor(of: dir.appendingPathComponent("Show E2.mp4"), offset: 1)?.lastPathComponent ?? "", "Show E10.mkv")
        XCTAssertNil(Playlist.neighbor(of: dir.appendingPathComponent("Show E10.mkv"), offset: 1))
        XCTAssertEqual(SubtitleTrack.files(for: dir.appendingPathComponent("Show E2.mp4")).count, 1)
        try? FileManager.default.removeItem(at: dir)
    }
}

final class GestureTests: XCTestCase {
    /// Feeds a rotation-speed curve (rad/s per axis over time) at 500 Hz and counts what fires.
    private func run(_ rate: (Double) -> SIMD3<Double>, seconds: Double) -> (nods: Int, turns: [HeadGestures.Side]) {
        let g = HeadGestures()
        var nods = 0, turns: [HeadGestures.Side] = []
        g.onNod = { nods += 1 }
        g.onDoubleTurn = { turns.append($0) }
        var t = 0.0
        while t < seconds { g.add(rate: rate(t), dt: 0.002); t += 0.002 }
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))   // callbacks are dispatched to main
        return (nods, turns)
    }

    func testNod() {
        // Down at ~170°/s for 0.15 s, then back up.
        let r = run({ t in SIMD3(t < 0.15 ? -3 : t < 0.3 ? 3 : 0, 0.1, 0) }, seconds: 1)
        XCTAssertEqual(r.nods, 1)
        XCTAssertEqual(r.turns.count, 0)
    }

    func testSlowLookingAroundIsIgnored() {
        // Looking around a 360° video: up to ~60°/s, smooth.
        let r = run({ t in SIMD3(0.6 * sin(t * 2), 1.0 * sin(t * 1.3), 0) }, seconds: 10)
        XCTAssertEqual(r.nods, 0)
        XCTAssertEqual(r.turns.count, 0)
    }

    func testDoubleTurnRight() {
        // Two quick flicks to the right (yaw rate negative) and back.
        let r = run({ t in
            let phase = t.truncatingRemainder(dividingBy: 0.4)
            guard t < 0.8 else { return .zero }
            return SIMD3(0, phase < 0.12 ? -3.5 : phase < 0.24 ? 3.5 : 0, 0)
        }, seconds: 1.5)
        XCTAssertEqual(r.turns, [.right])
        XCTAssertEqual(r.nods, 0)
    }

    func testSingleTurnIsIgnored() {
        let r = run({ t in SIMD3(0, t < 0.12 ? -3.5 : t < 0.24 ? 3.5 : 0, 0) }, seconds: 2)
        XCTAssertEqual(r.turns.count, 0)
    }
}

final class GlassesProtocolTests: XCTestCase {
    func testCRC32() {
        XCTAssertEqual(XrealPacket.crc32(Array("123456789".utf8)[...]), 0xCBF43926)
    }

    func testXrealIMUPacket() {
        let p = XrealPacket.imu(command: 0x19, data: [1])
        XCTAssertEqual(Array(p.prefix(1)), [0xAA])
        XCTAssertEqual(Array(p[5..<9]), [0x04, 0x00, 0x19, 0x01])            // length 4, command, data
        let crc = XrealPacket.crc32(p[5..<9])
        XCTAssertEqual(Array(p[1..<5]), [UInt8(crc & 0xFF), UInt8(crc >> 8 & 0xFF), UInt8(crc >> 16 & 0xFF), UInt8(crc >> 24)])
    }

    func testViturePacketMatchesDocs() {
        // From viture-v2 PROTOCOL.md: raw IMU at 120 Hz = 10 00 01 03 02 00 04 00 02 02
        XCTAssertEqual(OtherGlassesSensor.viturePacket(msg: 0x0301, payload: [2, 2]), [0x10, 0x00, 0x01, 0x03, 0x02, 0x00, 0x04, 0x00, 0x02, 0x02])
    }
}

final class PhoneControllerTests: XCTestCase {
    func testQRCodeHasQuietZone() {
        let img = PhoneControllerWindow.qrImage("https://192.168.1.20:8765")
        XCTAssertEqual(img != nil, true)
        XCTAssertLessThan(200.0, Double(img?.size.width ?? 0))
    }

    func testButtonsMatchThePage() {
        // The page sends these bits (PhoneRemotePage: data-b attributes).
        XCTAssertEqual(PhoneState.Buttons([.trigger, .a]).rawValue, 5)
        XCTAssertEqual(PhoneState.Buttons.stick.rawValue, 32)
        XCTAssertEqual(PhoneRemotePage.html.contains("data-b=\"16\""), true)
    }
}

final class UpdaterTests: XCTestCase {
    func testVersionOrder() {
        XCTAssertEqual(AppVersion.isNewer("1.4.0", than: "1.3.0"), true)
        XCTAssertEqual(AppVersion.isNewer("1.10.0", than: "1.9.2"), true)
        XCTAssertEqual(AppVersion.isNewer("1.4", than: "1.4.0"), false)
        XCTAssertEqual(AppVersion.isNewer("1.3.9", than: "1.4.0"), false)
        XCTAssertEqual(AppVersion.isNewer("2.0.0-beta", than: "1.9"), true)
    }

    func testReadsGitHubRelease() {
        let json = """
        {"tag_name":"v1.4.0","draft":false,"prerelease":false,"body":"## New\\n- **Updates**","html_url":"https://github.com/Mr70da/LensDeck/releases/tag/v1.4.0",
         "assets":[{"name":"LensDeck-1.4.0.zip.sha256","browser_download_url":"https://example.com/a.sha256"},
                   {"name":"LensDeck-1.4.0.zip","browser_download_url":"https://example.com/a.zip"}]}
        """
        let r = ReleaseInfo.parse(Data(json.utf8))
        XCTAssertEqual(r?.version, "1.4.0")
        XCTAssertEqual(r?.zip.absoluteString, "https://example.com/a.zip")
        XCTAssertEqual(r?.checksum?.absoluteString, "https://example.com/a.sha256")
        // A release without the zipped app, or a pre-release, is not offered.
        XCTAssertEqual(ReleaseInfo.parse(Data(#"{"tag_name":"v2.0.0","assets":[]}"#.utf8)) == nil, true)
        XCTAssertEqual(ReleaseInfo.parse(Data(json.replacingOccurrences(of: #""prerelease":false"#, with: #""prerelease":true"#).utf8)) == nil, true)
    }

    func testReleaseNotesLoseMarkdown() {
        let s = Updater.render(markdown: "## What's new\n- **Bold** and `code`").string
        XCTAssertEqual(s, "What's new\n•  Bold and code\n")
    }
}

final class PhoneKeyboardTests: XCTestCase {
    /// Every key button on the phone page is one the Mac knows how to press.
    func testPageKeysExist() {
        let html = PhoneRemotePage.html
        let keys = html.components(separatedBy: "data-key=\"").dropFirst().compactMap { $0.split(separator: "\"").first.map(String.init) }
        XCTAssertEqual(keys.count > 15, true)
        for k in keys { XCTAssertEqual(MacInput.keyCodes[k] != nil || MacInput.mediaKeys[k] != nil, true, "unknown key \(k)") }
        XCTAssertEqual(MacInput.keyCodes["c"], 8)
        XCTAssertEqual(MacInput.keyCodes["enter"], 36)
    }

    func testKeepAwakeModes() {
        XCTAssertEqual(KeepAwake.Mode.allCases.count, 3)
        XCTAssertEqual(KeepAwake.Mode(rawValue: 1), .whileConnected)
    }
}

final class ScreenSizeTests: XCTestCase {
    /// The smaller glasses screen: centered by default, keeps its shape, moves within the black space, never past it.
    func testPictureRect() {
        let area = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        XCTAssertEqual(ScreenFit.pictureRect(in: area, scale: 1, offset: .zero), area)
        XCTAssertEqual(ScreenFit.pictureRect(in: area, scale: 0.8, offset: .zero), CGRect(x: 192, y: 108, width: 1536, height: 864))
        // Offset (1, 1) = right and down as far as it goes (the view's y goes up, so down is y = 0).
        XCTAssertEqual(ScreenFit.pictureRect(in: area, scale: 0.8, offset: CGPoint(x: 1, y: 1)), CGRect(x: 384, y: 0, width: 1536, height: 864))
        XCTAssertEqual(ScreenFit.pictureRect(in: area, scale: 0.8, offset: CGPoint(x: -5, y: -5)), CGRect(x: 0, y: 216, width: 1536, height: 864))
        // The right eye's half in 3D.
        let right = CGRect(x: 1920, y: 0, width: 1920, height: 1080)
        XCTAssertEqual(ScreenFit.pictureRect(in: right, scale: 0.5, offset: .zero), CGRect(x: 2400, y: 270, width: 960, height: 540))
    }
}

final class PCStreamTests: XCTestCase {
    /// Annex B → NAL units: 3- and 4-byte start codes, nothing lost or added.
    func testNALUnits() {
        let stream = Data([0, 0, 0, 1, 0x67, 1, 2, 0, 0, 1, 0x68, 3, 0, 0, 0, 1, 0x65, 9, 9, 9])
        let units = PCStream.nalUnits(stream)
        XCTAssertEqual(units.count, 3)
        XCTAssertEqual(units[0], Data([0x67, 1, 2]))
        XCTAssertEqual(units[1], Data([0x68, 3]))
        XCTAssertEqual(units[2], Data([0x65, 9, 9, 9]))
        XCTAssertEqual(PCStream.nalUnits(Data([1, 2, 3])).count, 0)
    }

    /// The share page and the phone page both exist; the share page uses the PC's encoder.
    func testSharePage() {
        XCTAssertEqual(PCSharePage.html.contains("VideoEncoder"), true)
        XCTAssertEqual(PCSharePage.html.contains("'pc'"), true)
    }
}
