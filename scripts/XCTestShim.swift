// Just enough of XCTest for scripts/test-without-xcode.sh. Runs every test* method it is told about.
import Foundation
import CoreGraphics

class XCTestCase { required init() {} }
var failures = 0
private func fail(_ msg: String, _ file: StaticString, _ line: UInt) { failures += 1; print("  ✗ \(file):\(line) \(msg)") }
func XCTAssertEqual<T: Equatable>(_ a: T, _ b: T, _ m: String = "", file: StaticString = #file, line: UInt = #line) { if a != b { fail("\(a) != \(b) \(m)", file, line) } }
func XCTAssertEqual<T: FloatingPoint>(_ a: T, _ b: T, accuracy: T, _ m: String = "", file: StaticString = #file, line: UInt = #line) { if abs(a - b) > accuracy { fail("\(a) != \(b) ± \(accuracy) \(m)", file, line) } }
func XCTAssertNil<T>(_ a: T?, _ m: String = "", file: StaticString = #file, line: UInt = #line) { if a != nil { fail("\(a!) is not nil \(m)", file, line) } }
func XCTAssertLessThan<T: Comparable>(_ a: T, _ b: T, _ m: String = "", file: StaticString = #file, line: UInt = #line) { if !(a < b) { fail("\(a) !< \(b) \(m)", file, line) } }
func XCTAssertLessThanOrEqual<T: Comparable>(_ a: T, _ b: T, _ m: String = "", file: StaticString = #file, line: UInt = #line) { if !(a <= b) { fail("\(a) !<= \(b) \(m)", file, line) } }

@main enum LocalTestRunner {
    static func main() {
        let tests: [(String, () -> Void)] = [
            ("StereoMode.halfSBSFromName", { StereoModeTests().testHalfSBSFromName() }),
            ("StereoMode.fullSBSByShape", { StereoModeTests().testFullSBSByShape() }),
            ("StereoMode.topBottom", { StereoModeTests().testTopBottom() }),
            ("StereoMode.eyeAspect", { StereoModeTests().testEyeAspect() }),
            ("StereoMode.cycleCoversAll", { StereoModeTests().testCycleCoversAll() }),
            ("VRMode.guess", { VRModeTests().testGuess() }),
            ("YouTube.videoIDs", { YouTubeLinkTests().testVideoIDs() }),
            ("HeadFilter.stillHeadIsSteady", { HeadFilterTests().testStillHeadIsSteady() }),
            ("HeadFilter.turnArrives", { HeadFilterTests().testTurnArrives() }),
            ("Capture.capsHugeScreens", { CaptureSizeTests().testCapsHugeScreens() }),
            ("Subtitles.parsesSRT", { SubtitleTests().testParsesSRT() }),
            ("Library.resumeMemory", { LibraryTests().testResumeMemory() }),
            ("Library.playlistOrder", { LibraryTests().testPlaylistOrder() }),
            ("Gestures.nod", { GestureTests().testNod() }),
            ("Gestures.slowLookingAroundIsIgnored", { GestureTests().testSlowLookingAroundIsIgnored() }),
            ("Gestures.doubleTurnRight", { GestureTests().testDoubleTurnRight() }),
            ("Gestures.singleTurnIsIgnored", { GestureTests().testSingleTurnIsIgnored() }),
            ("Glasses.crc32", { GlassesProtocolTests().testCRC32() }),
            ("Glasses.xrealIMUPacket", { GlassesProtocolTests().testXrealIMUPacket() }),
            ("Glasses.viturePacketMatchesDocs", { GlassesProtocolTests().testViturePacketMatchesDocs() }),
            ("Phone.qrCodeHasQuietZone", { PhoneControllerTests().testQRCodeHasQuietZone() }),
            ("Phone.buttonsMatchThePage", { PhoneControllerTests().testButtonsMatchThePage() }),
            ("Updater.versionOrder", { UpdaterTests().testVersionOrder() }),
            ("Updater.readsGitHubRelease", { UpdaterTests().testReadsGitHubRelease() }),
            ("Updater.releaseNotesLoseMarkdown", { UpdaterTests().testReleaseNotesLoseMarkdown() }),
            ("Phone.pageKeysExist", { PhoneKeyboardTests().testPageKeysExist() }),
            ("KeepAwake.modes", { PhoneKeyboardTests().testKeepAwakeModes() }),
            ("ScreenSize.pictureRect", { ScreenSizeTests().testPictureRect() }),
            ("PC.nalUnits", { PCStreamTests().testNALUnits() }),
            ("PC.sharePage", { PCStreamTests().testSharePage() }),
        ]
        for (name, t) in tests {
            let before = failures
            t()
            print(failures == before ? "✓ \(name)" : "✗ \(name)")
        }
        print(failures == 0 ? "All \(tests.count) tests passed" : "\(failures) failure(s)")
        exit(failures == 0 ? 0 : 1)
    }
}
