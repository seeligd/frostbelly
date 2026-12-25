/// How a character rides. 1 is neutral; every value multiplies the shared physics.
public struct Handling: Sendable, Equatable {
    /// Downhill acceleration, and resistance at speed. Together they set the top speed.
    public var pull: Float = 1, drag: Float = 1
    public var paddle: Float = 1, turn: Float = 1, grip: Float = 1, jump: Float = 1
    /// How long tricks take, and how much deep powder slows you.
    public var trickTime: Float = 1, powder: Float = 1
    /// Share of a crash that is shrugged off, 0...1.
    public var toughness: Float = 0
    public init() {}

    private init(_ set: (inout Handling) -> Void) { set(&self) }

    /// Agile: turns tightest, grips best and tricks fastest, but tops out first.
    public static let penguin = Handling { $0.turn = 1.20; $0.grip = 1.30; $0.trickTime = 0.86; $0.drag = 1.06 }
    /// Springy: quick away from a standstill, jumps highest and floats over powder.
    public static let capybara = Handling { $0.paddle = 1.6; $0.jump = 1.20; $0.powder = 0.55; $0.pull = 1.02; $0.drag = 1.02 }
    /// Heavy: slow to build speed and wide in the turns, but fastest flat out and hard to stop.
    public static let walrus = Handling { $0.pull = 0.84; $0.drag = 0.71; $0.paddle = 0.65; $0.turn = 0.86; $0.grip = 0.92; $0.jump = 0.90; $0.trickTime = 1.08; $0.toughness = 0.5 }
}
