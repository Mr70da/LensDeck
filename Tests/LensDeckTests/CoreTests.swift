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
