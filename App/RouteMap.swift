import SnowCore
import SwiftUI

/// The whole course at a glance: every route, the line taken so far, and the ghost.
/// The finish is at the top, so left and right on the map match left and right on the slope.
struct RouteMap {
    private struct Lane { let path: Path, color: Color }
    static let size = CGSize(width: 84, height: 156)
    private let lanes: [Lane], length: Float, middle: Float, sideways: Float
    private static let inset: CGFloat = 12

    init(_ course: Course) {
        let count = course.spec.branches.count + 1, length = course.length, steps = stride(from: Float(0), through: length, by: 10)
        let centres = (0..<count).map { i in steps.compactMap { d in course.lane(i, d).map { SIMD2($0.x, d) } } }
        let xs = centres.joined().map(\.x), lo = xs.min() ?? 0, hi = xs.max() ?? 0
        let middle = (lo + hi) / 2, sideways = min(1.1, Float(Self.size.width / 2 - Self.inset) / max(1, (hi - lo) / 2))      // bends are exaggerated, or a long run would look straight
        self.length = length; self.middle = middle; self.sideways = sideways
        lanes = centres.enumerated().map { i, points in
            var p = Path(); p.addLines(points.map { Self.place($0, length, middle, sideways) })
            let color: Color = switch i == 0 ? nil : course.spec.branches[i - 1].style {
            case nil: .white
            case .easy: Color(red: 0.30, green: 0.88, blue: 0.58)
            case .fish: Color(red: 1.0, green: 0.80, blue: 0.30)
            case .fast: Color(red: 1.0, green: 0.45, blue: 0.40)
            }
            return Lane(path: p, color: color)
        }
    }

    private static func place(_ p: SIMD2<Float>, _ length: Float, _ middle: Float, _ sideways: Float) -> CGPoint {
        CGPoint(x: size.width / 2 + CGFloat((p.x - middle) * sideways),
                y: size.height - inset - (size.height - 2 * inset) * CGFloat(clamp(p.y / length, 0, 1)))
    }
    /// Kept inside the card even when the racer strays far up a bank.
    private func point(_ p: SIMD2<Float>) -> CGPoint {
        var q = Self.place(p, length, middle, sideways); q.x = min(max(q.x, 7), Self.size.width - 7); return q
    }

    func draw(_ g: inout GraphicsContext, trail: [SIMD2<Float>], racer: SIMD2<Float>, ghost: SIMD2<Float>?) {
        let line = StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round)
        for l in lanes.reversed() { g.stroke(l.path, with: .color(l.color.opacity(0.62)), style: line) }
        // Chequered finish line.
        let top = lanes[0].path.currentPoint ?? .zero
        for row in 0..<2 { for col in 0..<6 {
            g.fill(Path(CGRect(x: top.x - 9 + CGFloat(col) * 3, y: top.y - 3 + CGFloat(row) * 3, width: 3, height: 3)), with: .color((row + col) % 2 == 0 ? .white : .black))
        } }
        var taken = Path(); taken.addLines((trail + [racer]).map(point))
        g.stroke(taken, with: .color(Color(red: 1.0, green: 0.36, blue: 0.22)), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
        func dot(_ p: SIMD2<Float>, _ r: CGFloat, _ color: Color) {
            let c = point(p)
            g.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)), with: .color(.white))
            g.fill(Path(ellipseIn: CGRect(x: c.x - r + 1.5, y: c.y - r + 1.5, width: 2 * r - 3, height: 2 * r - 3)), with: .color(color))
        }
        if let ghost { dot(ghost, 4.5, Color(red: 0.15, green: 0.50, blue: 1.0)) }
        dot(racer, 6, Color(red: 1.0, green: 0.36, blue: 0.22))
    }
}

struct RouteMapView: View {
    let map: RouteMap, hud: Game.HUD
    var body: some View {
        Canvas { g, _ in map.draw(&g, trail: hud.trail, racer: hud.place, ghost: hud.ghost) }
            .frame(width: RouteMap.size.width, height: RouteMap.size.height)
            .background(Color(red: 0.03, green: 0.12, blue: 0.20).opacity(0.45), in: .rect(cornerRadius: 16))
            .accessibilityElement().accessibilityLabel("Route map").accessibilityValue("\(Int(hud.progress * 100)) percent").accessibilityIdentifier("map")
            .allowsHitTesting(false)
    }
}
