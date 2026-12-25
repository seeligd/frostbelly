import simd
import SnowCore

/// Light and colour for each kind of sky.
struct Theme {
    var sun: V3, power: Float, sunColor: V3, ambient: V3, horizon: V3, clouds: Float, glow: V3, zenith: V3, night: Float = 0
    /// Distance at which haze takes over, and how thick the falling snow is.
    var haze: Float = 620, flakes = 1400

    init(_ sky: Sky) {
        switch sky {
        case .morning:
            sun = V3(-0.56, 0.44, -0.72); power = 1.9; sunColor = V3(1.0, 0.80, 0.58); ambient = V3(0.17, 0.30, 0.58)
            horizon = V3(0.42, 0.62, 0.95); clouds = 1; glow = V3(1.02, 0.74, 0.55); zenith = V3(0.045, 0.17, 0.52)
        case .midday:
            sun = V3(0.48, 0.70, -0.62); power = 1.62; sunColor = V3(1.0, 0.93, 0.82); ambient = V3(0.17, 0.31, 0.58)
            horizon = V3(0.44, 0.68, 0.98); clouds = 1.15; glow = V3(0.80, 0.84, 0.95); zenith = V3(0.030, 0.19, 0.62)
        case .dusk:
            sun = V3(0.60, 0.36, -0.74); power = 1.95; sunColor = V3(1.0, 0.56, 0.36); ambient = V3(0.20, 0.23, 0.52)
            horizon = V3(0.46, 0.42, 0.78); clouds = 0.72; glow = V3(1.10, 0.52, 0.36); zenith = V3(0.055, 0.075, 0.33)
        case .dawn:
            sun = V3(0.50, 0.33, -0.80); power = 1.75; sunColor = V3(1.0, 0.66, 0.58); ambient = V3(0.24, 0.29, 0.56)
            horizon = V3(0.66, 0.58, 0.86); clouds = 0.95; glow = V3(1.12, 0.66, 0.58); zenith = V3(0.10, 0.20, 0.50); haze = 520
        case .golden:
            sun = V3(-0.62, 0.40, -0.67); power = 2.05; sunColor = V3(1.0, 0.72, 0.40); ambient = V3(0.18, 0.27, 0.52)
            horizon = V3(0.60, 0.62, 0.80); clouds = 0.95; glow = V3(1.18, 0.74, 0.40); zenith = V3(0.06, 0.18, 0.46)
        case .overcast:
            sun = V3(0.40, 0.74, -0.54); power = 0.95; sunColor = V3(0.90, 0.95, 1.0); ambient = V3(0.27, 0.36, 0.50)
            horizon = V3(0.52, 0.62, 0.74); clouds = 0.9; glow = V3(0.66, 0.72, 0.80); zenith = V3(0.20, 0.30, 0.44); haze = 330; flakes = 3600
        case .aurora:
            sun = V3(-0.42, 0.62, -0.66); power = 0.52; sunColor = V3(0.62, 0.80, 1.0); ambient = V3(0.045, 0.120, 0.200)
            horizon = V3(0.055, 0.135, 0.230); clouds = 0.10; glow = V3(0.10, 0.20, 0.30); zenith = V3(0.006, 0.014, 0.050); night = 1
        }
        sun = simd_normalize(sun)
    }
}
