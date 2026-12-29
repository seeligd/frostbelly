/// Decides when a held paddle button should be felt: once as paddling takes hold, and once when the racer is fast enough to stop.
public struct PaddleFeel {
    public enum Cue { case start, done }
    private var working = false, spent = false
    /// Paddling hardly helps above `enough`. A button still held then has to slow to `again` before it is felt again,
    /// so that a speed hovering around the limit doesn't buzz over and over.
    public static let enough = Racer.paddleLimit * 0.92, again = Racer.paddleLimit * 0.7

    public init() {}

    public mutating func update(held: Bool, speed: Float, airborne: Bool) -> Cue? {
        guard held else { working = false; spent = false; return nil }
        if working {
            guard speed >= Self.enough else { return nil }      // a hop on the way doesn't count
            working = false; spent = true; return .done
        }
        guard !airborne, speed < (spent ? Self.again : Self.enough) else { return nil }
        working = true; return .start
    }
}
