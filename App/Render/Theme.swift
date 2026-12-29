import simd
import SnowCore

/// Light and colour for each kind of sky.
struct Theme {
    var sun: V3, power: Float, sunColor: V3, ambient: V3, horizon: V3, clouds: Float, glow: V3, zenith: V3
    /// Stars come out from 0 to 0.5, and the aurora from 0.5 to 1.
    var night: Float = 0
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
            sun = V3(0.60, 0.36, -0.74); power = 1.15; sunColor = V3(1.0, 0.56, 0.36); ambient = V3(0.135, 0.158, 0.370)
            horizon = V3(0.320, 0.290, 0.560); clouds = 0.48; glow = V3(0.90, 0.40, 0.27); zenith = V3(0.035, 0.050, 0.230)
        case .dawn:
            sun = V3(0.50, 0.33, -0.80); power = 1.75; sunColor = V3(1.0, 0.66, 0.58); ambient = V3(0.24, 0.29, 0.56)
            horizon = V3(0.66, 0.58, 0.86); clouds = 0.95; glow = V3(1.12, 0.66, 0.58); zenith = V3(0.10, 0.20, 0.50); haze = 520
        case .golden:
            sun = V3(-0.62, 0.40, -0.67); power = 2.05; sunColor = V3(1.0, 0.72, 0.40); ambient = V3(0.18, 0.27, 0.52)
            horizon = V3(0.60, 0.62, 0.80); clouds = 0.95; glow = V3(1.18, 0.74, 0.40); zenith = V3(0.06, 0.18, 0.46)
        case .overcast:
            sun = V3(0.40, 0.74, -0.54); power = 0.36; sunColor = V3(0.80, 0.90, 1.0); ambient = V3(0.088, 0.135, 0.215)
            horizon = V3(0.150, 0.200, 0.275); clouds = 0.22; glow = V3(0.20, 0.25, 0.32); zenith = V3(0.045, 0.075, 0.130); haze = 330; flakes = 3600
        case .moonlit:
            sun = V3(0.34, 0.50, -0.80); power = 0.44; sunColor = V3(0.66, 0.80, 1.0); ambient = V3(0.034, 0.066, 0.165)
            horizon = V3(0.050, 0.090, 0.215); clouds = 0.08; glow = V3(0.12, 0.17, 0.32); zenith = V3(0.008, 0.018, 0.070); night = 0.5
        case .twilight:
            sun = V3(0.60, 0.34, -0.74); power = 0.46; sunColor = V3(0.95, 0.56, 0.66); ambient = V3(0.092, 0.135, 0.315)
            horizon = V3(0.115, 0.135, 0.350); clouds = 0.18; glow = V3(0.46, 0.20, 0.30); zenith = V3(0.012, 0.024, 0.115); night = 0.2
        case .ember:
            sun = V3(-0.50, 0.32, -0.80); power = 0.82; sunColor = V3(1.0, 0.45, 0.24); ambient = V3(0.080, 0.082, 0.215)
            horizon = V3(0.220, 0.130, 0.280); clouds = 0.26; glow = V3(0.82, 0.25, 0.11); zenith = V3(0.040, 0.040, 0.170); night = 0.08
        case .jungle:
            sun = V3(-0.50, 0.60, -0.62); power = 1.40; sunColor = V3(1.0, 0.91, 0.72); ambient = V3(0.125, 0.225, 0.215)
            horizon = V3(0.215, 0.430, 0.425); clouds = 0.90; glow = V3(0.52, 0.64, 0.50); zenith = V3(0.075, 0.300, 0.350); haze = 270; flakes = 420
        case .desert:
            sun = V3(-0.60, 0.46, -0.66); power = 1.60; sunColor = V3(1.0, 0.78, 0.56); ambient = V3(0.200, 0.210, 0.330)
            horizon = V3(0.50, 0.46, 0.47); clouds = 0.80; glow = V3(0.98, 0.58, 0.32); zenith = V3(0.060, 0.200, 0.420); haze = 520; flakes = 420
        case .neon:
            sun = V3(0.55, 0.32, -0.78); power = 0.80; sunColor = V3(1.0, 0.48, 0.50); ambient = V3(0.130, 0.125, 0.300)
            horizon = V3(0.190, 0.130, 0.360); clouds = 0.26; glow = V3(0.78, 0.27, 0.32); zenith = V3(0.030, 0.030, 0.170); night = 0.30; haze = 560; flakes = 240
        case .aurora:
            sun = V3(-0.42, 0.62, -0.66); power = 0.52; sunColor = V3(0.62, 0.80, 1.0); ambient = V3(0.045, 0.120, 0.200)
            horizon = V3(0.055, 0.135, 0.230); clouds = 0.10; glow = V3(0.10, 0.20, 0.30); zenith = V3(0.006, 0.014, 0.050); night = 1
        }
        sun = simd_normalize(sun)
    }
}
