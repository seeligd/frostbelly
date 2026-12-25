import SnowCore
import SwiftUI

/// The slope around the racer seen from above, to the same scale in both directions so bends look as they ride,
/// beside a bar showing progress down the whole course. Downhill is up, so left and right match the slope.
struct RouteMap {
    private struct Lane { let path: Path, color: Color }
    static let size = CGSize(width: 102, height: 156)
    private static let slope = CGSize(width: 84, height: 156), scale: CGFloat = 0.42        // points per metre, about 370 m from top to bottom
    private static let ahead: CGFloat = 0.72        // how far down the card the racer sits
    private static let orange = Color(red: 1.0, green: 0.36, blue: 0.22), blue = Color(red: 0.15, green: 0.50, blue: 1.0)
    private let lanes: [Lane], length: Float, sides: ClosedRange<Float>, finish: (x: Float, half: Float)

    init(_ course: Course) {
        let length = course.length
        var lo = Float.infinity, hi = -Float.infinity
        lanes = (0...course.spec.branches.count).map { i in
            var left: [CGPoint] = [], right: [CGPoint] = []
            for d in stride(from: Float(0), through: length, by: 4) {
                guard let l = course.lane(i, d) else { continue }
                left.append(Self.place(SIMD2(l.x - l.half, d))); right.append(Self.place(SIMD2(l.x + l.half, d)))
                lo = min(lo, l.x - l.half); hi = max(hi, l.x + l.half)
            }
            var p = Path(); p.addLines(left + right.reversed()); p.closeSubpath()
            let color: Color = switch i == 0 ? nil : course.spec.branches[i - 1].style {
            case nil: .white
            case .easy: Color(red: 0.30, green: 0.88, blue: 0.58)
            case .fish: Color(red: 1.0, green: 0.80, blue: 0.30)
            case .fast: Color(red: 1.0, green: 0.45, blue: 0.40)
            }
            return Lane(path: p, color: color)
        }
        self.length = length; sides = lo...max(lo, hi); finish = course.lane(0, length) ?? (0, 8)
    }

    /// Metres on the slope to points on the map, before scrolling.
    private static func place(_ p: SIMD2<Float>) -> CGPoint { CGPoint(x: CGFloat(p.x) * scale, y: -CGFloat(p.y) * scale) }

    /// Scrolls sideways only as far as it must to keep the racer and the nearby routes in view.
    private func scroll(_ racer: SIMD2<Float>) -> CGPoint {
        let room = Float((Self.slope.width / 2 - 6) / Self.scale), lo = sides.lowerBound + room, hi = sides.upperBound - room
        let x = lo < hi ? clamp(racer.x, lo, hi) : (lo + hi) / 2, at = Self.place(SIMD2(x, racer.y))
        return CGPoint(x: Self.slope.width / 2 - at.x, y: Self.slope.height * Self.ahead - at.y)
    }

    func draw(_ g: inout GraphicsContext, trail: [SIMD2<Float>], racer: SIMD2<Float>, ghost: SIMD2<Float>?) {
        func dot(_ g: GraphicsContext, _ c: CGPoint, _ r: CGFloat, _ color: Color) {
            g.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)), with: .color(.white))
            g.fill(Path(ellipseIn: CGRect(x: c.x - r + 1.5, y: c.y - r + 1.5, width: 2 * r - 3, height: 2 * r - 3)), with: .color(color))
        }
        let by = scroll(racer)
        func point(_ p: SIMD2<Float>) -> CGPoint {      // kept on the card even when far up a bank
            var q = Self.place(p); q.x = min(max(q.x + by.x, 7), Self.slope.width - 7); q.y += by.y; return q
        }
        var m = g; m.clip(to: Path(CGRect(origin: .zero, size: Self.slope)))
        var ground = m; ground.translateBy(x: by.x, y: by.y)
        for l in lanes.reversed() { ground.fill(l.path, with: .color(l.color.opacity(0.72))) }
        let line = Self.place(SIMD2(finish.x - finish.half, length)), cell = CGFloat(finish.half) * 2 * Self.scale / 6      // chequered finish line
        for row in 0..<2 { for col in 0..<6 {
            ground.fill(Path(CGRect(x: line.x + CGFloat(col) * cell, y: line.y - 3 + CGFloat(row) * 3, width: cell, height: 3)), with: .color((row + col) % 2 == 0 ? .white : .black))
        } }
        var taken = Path(); taken.addLines((trail + [racer]).map(point))
        m.stroke(taken, with: .color(Self.orange), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
        if let ghost { dot(m, point(ghost), 4.5, Self.blue) }
        dot(m, point(racer), 6, Self.orange)

        // The whole course, start at the bottom and finish at the top.
        let x = Self.slope.width + 7, top: CGFloat = 13, bottom = Self.size.height - 13
        func height(_ d: Float) -> CGFloat { bottom - (bottom - top) * CGFloat(clamp(d / length, 0, 1)) }
        func bar(_ from: CGFloat, _ to: CGFloat) -> Path { Path(roundedRect: CGRect(x: x - 2, y: to, width: 4, height: from - to), cornerRadius: 2) }
        g.fill(bar(bottom, top), with: .color(.white.opacity(0.35)))
        g.fill(bar(bottom, height(racer.y)), with: .color(Self.orange))
        if let ghost { dot(g, CGPoint(x: x, y: height(ghost.y)), 4, Self.blue) }
        dot(g, CGPoint(x: x, y: height(racer.y)), 5, Self.orange)
    }
}

struct RouteMapView: View {
    let map: RouteMap, hud: Game.HUD
    var body: some View {
        Canvas { g, _ in map.draw(&g, trail: hud.trail, racer: hud.place, ghost: hud.ghost) }
            .frame(width: RouteMap.size.width, height: RouteMap.size.height).clipShape(.rect(cornerRadius: 16))
            .background(Color(red: 0.03, green: 0.12, blue: 0.20).opacity(0.62), in: .rect(cornerRadius: 16))
            .accessibilityElement().accessibilityLabel("Route map").accessibilityValue("\(Int(hud.progress * 100)) percent").accessibilityIdentifier("map")
            .allowsHitTesting(false)
    }
}
