import MetalKit
import SnowCore
import SwiftUI

/// Hosts the Metal view and drives the game once per display refresh.
@MainActor
final class GameHost: NSObject, MTKViewDelegate {
    let game: Game, renderer: Renderer
    private var last = CACurrentMediaTime()
    init(game: Game, renderer: Renderer) { self.game = game; self.renderer = renderer }

    nonisolated func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
    nonisolated func draw(in view: MTKView) { MainActor.assumeIsolated { render(view) } }

    private func render(_ view: MTKView) {
        let now = CACurrentMediaTime(), dt = Float(now - last); last = now
        let scene = game.frame(dt)
        renderer.draw(scene, size: view.drawableSize) {
            guard let d = view.currentDrawable else { return nil }
            return (d.texture, d)
        }
    }

    func configure(_ view: MTKView, fps: Int) {
        view.device = renderer.device; view.delegate = self
        view.colorPixelFormat = Renderer.outputFormat; view.framebufferOnly = true
        setRate(view, fps: fps)
    }

    func setRate(_ view: MTKView, fps: Int) {
        view.preferredFramesPerSecond = fps
        renderer.frameBudget = 1000 / Float(fps)
    }
}

#if os(iOS)
final class TouchMetalView: MTKView {
    weak var input: InputController?
    var onScreen: ((MTKView, Int) -> Void)?
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if let s = window?.windowScene?.screen { onScreen?(self, s.maximumFramesPerSecond) }
    }
    private var steering: UITouch?, origin: CGFloat = 0, began: TimeInterval = 0, slid: CGFloat = 0, jumps = [UITouch: (CGPoint, TimeInterval)]()

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches {
            let x = t.location(in: self).x
            if input?.mode == .touch, steering == nil, x < bounds.midX { steering = t; origin = x; began = t.timestamp; slid = 0 } else { jumps[t] = (t.location(in: self), t.timestamp) }
        }
        input?.touchJump = !jumps.isEmpty
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches {
            guard let (from, start) = jumps[t] else { continue }
            let p = t.location(in: self), dx = p.x - from.x, dy = p.y - from.y
            if hypot(dx, dy) > 34, t.timestamp - start < 0.3 {      // a flick, not a press
                input?.flicked(abs(dx) > abs(dy) ? (dx > 0 ? .right : .left) : (dy > 0 ? .down : .up))
                jumps[t] = nil; input?.touchJump = !jumps.isEmpty
            } else if t.timestamp - start >= 0.3 { jumps[t] = (p, t.timestamp - 0.15) }     // holding: allow a flick later
        }
        guard let s = steering, touches.contains(s) else { return }
        let dx = s.location(in: self).x - origin
        slid = max(slid, abs(dx))
        input?.touchSteer = Float(dx / 70)
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let s = steering, touches.contains(s) {
            steering = nil; input?.touchSteer = 0
            if slid < 20, s.timestamp - began < 0.25, s.phase == .ended { input?.tapJump(loose: slid > 8) }     // a quick tap hops on either side; in the air it may slide a little
        }
        // Over before the game looked: still a tap.
        for t in touches { if let (_, start) = jumps[t], t.phase == .ended, t.timestamp - start < 0.05 { input?.tapJump(loose: false) } }
        touches.forEach { jumps[$0] = nil }; input?.touchJump = !jumps.isEmpty
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { touchesEnded(touches, with: event) }
}

struct MetalGameView: UIViewRepresentable {
    let host: GameHost
    func makeUIView(context: Context) -> TouchMetalView {
        let v = TouchMetalView(); v.isMultipleTouchEnabled = true; v.input = host.game.input
        host.configure(v, fps: 60)
        v.onScreen = { [host] in host.setRate($0, fps: $1) }
        return v
    }
    func updateUIView(_ v: TouchMetalView, context: Context) {}
}
#else
final class KeyMetalView: MTKView {
    override var acceptsFirstResponder: Bool { true }
    override func keyDown(with event: NSEvent) { if event.modifierFlags.contains(.command) { super.keyDown(with: event) } }  // no beep
    override func viewDidMoveToWindow() { window?.makeFirstResponder(self) }
}

struct MetalGameView: NSViewRepresentable {
    let host: GameHost
    func makeNSView(context: Context) -> KeyMetalView {
        let v = KeyMetalView(); host.configure(v, fps: NSScreen.main?.maximumFramesPerSecond ?? 60); return v
    }
    func updateNSView(_ v: KeyMetalView, context: Context) {}
}
#endif
