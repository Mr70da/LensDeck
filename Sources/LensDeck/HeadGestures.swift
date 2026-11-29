import Foundation
import simd

/// Spots quick head gestures in the glasses' rotation speed (rad/s, x = pitch: + looks up, y = yaw: + turns left).
/// - Nod: a fast look down and back up (or up and back down) within half a second, with little sideways turn.
/// - Double turn: two quick flicks to the same side and back within 1.2 s ("next screen that way").
/// Slow, normal head movement (looking around a 360° video, reading another screen) is far below the thresholds.
final class HeadGestures {
    enum Side { case left, right }
    /// Called on the main queue.
    var onNod: (() -> Void)?
    var onDoubleTurn: ((Side) -> Void)?

    private let nodSpeed = 1.6       // rad/s (~90°/s) each way
    private let turnSpeed = 2.0      // rad/s (~115°/s)
    private var time = 0.0
    private var cooldownUntil = 0.0

    // nod
    private var pitchPeak: (sign: Double, at: Double)?
    private var maxYawDuringNod = 0.0
    private var nodArmed = true
    // double turn
    private var flickStart: (sign: Double, at: Double)?
    private var flicks: [(sign: Double, at: Double)] = []
    private var maxPitchDuringTurn = 0.0
    private var turnArmed = true     // a flick's return must slow down before the next flick can start

    /// Feed every sample (any thread; called with the tracker's lock held, so keep it cheap).
    func add(rate: SIMD3<Double>, dt: Double) {
        time += dt
        guard time >= cooldownUntil else { return }
        let pitch = rate.x, yaw = rate.y

        // Nod
        if abs(pitch) < nodSpeed * 0.4 { nodArmed = true }
        if abs(pitch) > nodSpeed, nodArmed || pitchPeak != nil {
            let sign = pitch > 0 ? 1.0 : -1.0
            if let p = pitchPeak, p.sign != sign, time - p.at < 0.5 {
                if maxYawDuringNod < 0.9 * abs(pitch) { fire { self.onNod?() } }
                pitchPeak = nil
                nodArmed = false
            } else if pitchPeak == nil || pitchPeak!.sign == sign {
                pitchPeak = (sign, time)
                maxYawDuringNod = abs(yaw)
            }
        }
        if pitchPeak != nil { maxYawDuringNod = max(maxYawDuringNod, abs(yaw)) }
        if let p = pitchPeak, time - p.at > 0.5 { pitchPeak = nil }

        // Double turn: a flick = fast turn one way followed by a fast turn back.
        if abs(yaw) < turnSpeed * 0.4 { turnArmed = true }
        if abs(yaw) > turnSpeed, turnArmed || flickStart != nil {
            let sign = yaw > 0 ? 1.0 : -1.0
            if let f = flickStart, f.sign != sign, time - f.at < 0.45 {
                flicks.append((f.sign, f.at))
                flickStart = nil
                turnArmed = false
                flicks.removeAll { time - $0.at > 1.2 }
                if flicks.count >= 2, flicks[flicks.count - 1].sign == flicks[flicks.count - 2].sign,
                   maxPitchDuringTurn < 0.8 * turnSpeed {
                    let side: Side = flicks.last!.sign > 0 ? .left : .right
                    flicks.removeAll()
                    fire { self.onDoubleTurn?(side) }
                }
            } else if flickStart == nil || flickStart!.sign == sign {
                if flickStart == nil { maxPitchDuringTurn = 0 }
                flickStart = (sign, time)
            }
        }
        maxPitchDuringTurn = max(maxPitchDuringTurn, abs(pitch))
        if let f = flickStart, time - f.at > 0.45 { flickStart = nil }
    }

    private func fire(_ action: @escaping () -> Void) {
        cooldownUntil = time + 1.0
        pitchPeak = nil; flickStart = nil; flicks.removeAll()
        DispatchQueue.main.async(execute: action)
    }
}
