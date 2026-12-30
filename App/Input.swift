import Foundation
import GameController
import SnowCore
#if os(iOS)
@preconcurrency import CoreHaptics
import CoreMotion
import UIKit
#endif

enum SteeringMode: String, CaseIterable, Identifiable {
    case tilt, touch
    var id: String { rawValue }
}

/// Merges tilt, touch, keyboard and game controllers into one `RacerInput`.
@MainActor
final class InputController {
    // Touch state, written by the game view and on-screen buttons.
    var touchSteer: Float = 0, touchJump = false, touchBrake = false, touchPaddle = false
    private var flick: Flick?, heldTrick: Flick?, heldStick: Flick?
    func flicked(_ f: Flick) { flick = f }
    func takeFlick() -> Flick? { defer { flick = nil }; return flick }
    private var hopUntil: CFTimeInterval = 0
    private var looseTap = false
    /// `loose`: the finger slid a little, which in the air is still a tap for a trick but on the snow is steering.
    func tapJump(loose: Bool) { hopUntil = CACurrentMediaTime() + 0.05; looseTap = loose }
    var mode: SteeringMode { SteeringMode(rawValue: UserDefaults.standard.string(forKey: "steering") ?? "") ?? .touch }
    private var sensitivity: Float { let v = UserDefaults.standard.float(forKey: "sensitivity"); return v > 0 ? v : 1 }
    private var keySteer: Float = 0, lastPoll = CACurrentMediaTime(), pauseWasDown = false, viewWasDown = false
    #if os(iOS)
    private let motion = CMMotionManager()
    private var neutral: Float = 0
    private let light = UIImpactFeedbackGenerator(style: .light), heavy = UIImpactFeedbackGenerator(style: .heavy), firm = UIImpactFeedbackGenerator(style: .rigid)
    private var pulses: CHHapticEngine?
    #endif

    init() {
        #if os(iOS)
        if motion.isDeviceMotionAvailable { motion.deviceMotionUpdateInterval = 1 / 100; motion.startDeviceMotionUpdates() }
        #endif
    }

    #if os(iOS)
    /// Sideways component of gravity on screen: -1...1, positive when the right edge dips.
    private var sideways: Float? {
        guard let g = motion.deviceMotion?.gravity else { return nil }
        let scene = UIApplication.shared.connectedScenes.first { $0 is UIWindowScene } as? UIWindowScene
        return Float(scene?.effectiveGeometry.interfaceOrientation == .landscapeLeft ? g.y : -g.y)
    }
    #endif

    /// Treats however the device is held right now as straight ahead (within reason).
    func recenter() {
        #if os(iOS)
        neutral = clamp(sideways ?? 0, -0.25, 0.25)
        #endif
        touchSteer = 0; touchJump = false; touchBrake = false; touchPaddle = false
    }

    func haptic(_ strength: Float) {
        #if os(iOS)
        (strength > 0.6 ? heavy : light).impactOccurred(intensity: CGFloat(clamp(strength, 0.1, 1)))
        #endif
    }

    /// A firm click as paddling takes hold; three pulses, each softer, when it is no longer needed.
    func haptic(_ cue: PaddleFeel.Cue) {
        #if os(iOS)
        if cue == .start { firm.impactOccurred(intensity: 0.8); return }
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return }
        if pulses == nil { pulses = try? CHHapticEngine(); pulses?.playsHapticsOnly = true; pulses?.isAutoShutdownEnabled = true }
        guard let engine = pulses else { return }
        engine.start { error in
            guard error == nil else { return }
            let taps = [(0.0, 0.85, 0.6), (0.10, 0.50, 0.4), (0.20, 0.25, 0.2)].map { time, strength, sharp in
                CHHapticEvent(eventType: .hapticTransient, parameters: [.init(parameterID: .hapticIntensity, value: Float(strength)), .init(parameterID: .hapticSharpness, value: Float(sharp))], relativeTime: time)
            }
            if let pattern = try? CHHapticPattern(events: taps, parameters: []), let player = try? engine.makePlayer(with: pattern) { try? player.start(atTime: CHHapticTimeImmediate) }
        }
        #endif
    }

    func consumePause() -> Bool {
        let keys = GCKeyboard.coalesced?.keyboardInput
        let down = keys?.button(forKeyCode: .escape)?.isPressed ?? false || keys?.button(forKeyCode: .keyP)?.isPressed ?? false
            || GCController.current?.extendedGamepad?.buttonMenu.isPressed ?? false
        defer { pauseWasDown = down }
        return down && !pauseWasDown
    }

    /// C on a keyboard, Y on a controller.
    func consumeView() -> Bool {
        let down = GCKeyboard.coalesced?.keyboardInput?.button(forKeyCode: .keyC)?.isPressed ?? false || GCController.current?.extendedGamepad?.buttonY.isPressed ?? false
        defer { viewWasDown = down }
        return down && !viewWasDown
    }

    func poll(airborne: Bool) -> RacerInput {
        let now = CACurrentMediaTime(), dt = Float(min(0.1, now - lastPoll)); lastPoll = now
        if looseTap, !airborne { hopUntil = 0 }; looseTap = false
        var out = RacerInput(steer: 0, brake: touchBrake, paddle: touchPaddle, jump: touchJump || now < hopUntil)
        #if os(iOS)
        if mode == .tilt, let s = sideways {
            let v = (s - neutral) / 0.46 * sensitivity, dead: Float = 0.05
            let m = clamp((abs(v) - dead) / (1 - dead), 0, 1)
            out.steer = (v < 0 ? -1 : 1) * pow(m, 1.25)
        } else { out.steer = clamp(touchSteer * sensitivity, -1, 1) }
        #endif
        if let k = GCKeyboard.coalesced?.keyboardInput {
            func down(_ codes: GCKeyCode...) -> Bool { codes.contains { k.button(forKeyCode: $0)?.isPressed ?? false } }
            let want: Float = (down(.rightArrow, .keyD) ? 1 : 0) - (down(.leftArrow, .keyA) ? 1 : 0)
            // Ramp digital keys so short taps make small corrections.
            keySteer += clamp(want - keySteer, -dt * (want == 0 ? 9 : 5), dt * (want == 0 ? 9 : 5))
            if abs(keySteer) > 0.01 { out.steer = keySteer }
            let key: Flick? = down(.keyQ) ? .left : down(.keyE) ? .right : down(.upArrow, .keyW) ? .up : down(.downArrow, .keyS) ? .down : nil
            if key != heldTrick { heldTrick = key; if let key, airborne { flick = key } }
            out.brake = out.brake || down(.downArrow, .keyS); out.paddle = out.paddle || down(.upArrow, .keyW); out.jump = out.jump || down(.spacebar)
        }
        if let g = GCController.current?.extendedGamepad {
            let x = g.leftThumbstick.xAxis.value + g.dpad.xAxis.value
            if abs(x) > 0.08 { out.steer = clamp(x, -1, 1) }
            out.jump = out.jump || g.buttonA.isPressed
            let r = SIMD2(g.rightThumbstick.xAxis.value, g.rightThumbstick.yAxis.value)
            let push: Flick? = max(abs(r.x), abs(r.y)) < 0.7 ? nil : abs(r.x) > abs(r.y) ? (r.x > 0 ? .right : .left) : (r.y > 0 ? .up : .down)
            if push != heldStick { heldStick = push; if let push { flick = push } }
            out.brake = out.brake || g.leftTrigger.value > 0.3 || g.buttonB.isPressed
            out.paddle = out.paddle || g.rightTrigger.value > 0.3 || g.buttonX.isPressed
        }
        out.flick = takeFlick()
        return out
    }
}
