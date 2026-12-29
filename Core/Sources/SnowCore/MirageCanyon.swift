import simd

extension Courses {
    /// Dunes and red rock: a slot canyon, a cave with a river in it, rope bridges, a mesa to ride along, and three oases.
    public static let mirageCanyon = CourseSpec(
        id: "mirage-canyon", name: "Mirage Canyon", level: "Medium", sky: .desert, length: 1850, seed: 419,
        sections: [
            CourseSection(-40, slope: 0.12, center: 0, width: 15), CourseSection(15, slope: 0.32, center: 0, width: 15, wall: 0.035),
            CourseSection(120, slope: 0.38, center: 10, width: 13, wall: 0.05), CourseSection(220, slope: 0.37, center: -12, width: 13, wall: 0.05),
            CourseSection(300, slope: 0.34, center: 0, width: 17, wall: 0.04), CourseSection(350, slope: 0.17, center: 0, width: 27, wall: 0.03),
            CourseSection(470, slope: 0.17, center: 6, width: 27, wall: 0.03), CourseSection(540, slope: 0.38, center: 0, width: 13, wall: 0.06),
            CourseSection(640, slope: 0.40, center: 12, width: 11, wall: 0.085), CourseSection(740, slope: 0.40, center: -10, width: 11, wall: 0.085),
            CourseSection(840, slope: 0.39, center: 10, width: 11, wall: 0.075), CourseSection(930, slope: 0.37, center: 0, width: 14, wall: 0.05),
            CourseSection(1020, slope: 0.36, center: 0, width: 18, wall: 0.04), CourseSection(1130, slope: 0.39, center: 8, width: 12, wall: 0.05),
            CourseSection(1250, slope: 0.39, center: -8, width: 12, wall: 0.05), CourseSection(1360, slope: 0.39, center: 6, width: 12, wall: 0.05),
            CourseSection(1460, slope: 0.36, center: 0, width: 18, wall: 0.04), CourseSection(1540, slope: 0.38, center: 0, width: 16, wall: 0.04),
            CourseSection(1640, slope: 0.36, center: 0, width: 18, wall: 0.04), CourseSection(1700, slope: 0.22, center: 0, width: 23, wall: 0.03),
            CourseSection(1760, slope: 0.42, center: 0, width: 17, wall: 0.04), CourseSection(1830, slope: 0.32, center: 0, width: 18, wall: 0.04),
            CourseSection(1885, slope: 0.02, center: 0, width: 24, wall: 0.03), CourseSection(2010, slope: -0.10, center: 0, width: 26, wall: 0.03),
        ],
        kickers: [Kicker(d: 105, u: 0, width: 10, length: 12, height: 1.7), Kicker(d: 262, u: 0, width: 11, length: 13, height: 2.0), Kicker(d: 330, u: 7, width: 9, length: 12, height: 1.9), Kicker(d: 565, u: 0, width: 10, length: 12, height: 1.9),
                  Kicker(d: 934, u: -5, width: 7, length: 12, height: 2.2), Kicker(d: 1185, u: 0, width: 9, length: 12, height: 1.9), Kicker(d: 1310, u: 0, width: 9, length: 12, height: 1.9), Kicker(d: 1778, u: 0, width: 14, length: 16, height: 2.9)],
        ice: [IcePatch(d: 412, u: -15, radiusD: 44, radiusU: 12), IcePatch(d: 455, u: 15, radiusD: 26, radiusU: 8), IcePatch(d: 990, u: 9, radiusD: 22, radiusU: 6), IcePatch(d: 1698, u: 9, radiusD: 30, radiusU: 10)],
        fish: [
            FishLine(d: 48, u: 0, count: 6), FishLine(d: 103, u: 0, count: 5, spacing: 5, lift: 2.0), FishLine(d: 160, u: 4, count: 7, drift: -7), FishLine(d: 215, u: -4, count: 6, drift: 5), FishLine(d: 260, u: 0, count: 6, spacing: 6, lift: 2.4),
            FishLine(d: 328, u: 7, count: 6, spacing: 5, lift: 2.3), FishLine(d: 375, u: -9, count: 10, spacing: 6, drift: 8), FishLine(d: 470, u: 5, count: 8, spacing: 6, drift: -5), FishLine(d: 563, u: 0, count: 6, spacing: 5, lift: 2.3),
            FishLine(d: 625, u: -3, count: 7, drift: 6), FishLine(d: 660, u: 0, count: 14, spacing: 13, tunnel: true), FishLine(d: 700, u: 3, count: 7, drift: -6), FishLine(d: 790, u: -3, count: 7, drift: 6), FishLine(d: 880, u: 3, count: 6, drift: -5),
            FishLine(d: 934, u: 4, count: 5, spacing: 4.5), FishLine(d: 985, u: 5, count: 7, drift: -5), FishLine(d: 1125, u: 3, count: 6, drift: -4), FishLine(d: 1183, u: 0, count: 6, spacing: 5, lift: 2.3), FishLine(d: 1250, u: -4, count: 7, drift: 6),
            FishLine(d: 1308, u: 0, count: 6, spacing: 5, lift: 2.3), FishLine(d: 1375, u: 3, count: 6, drift: -4), FishLine(d: 1560, u: 0, count: 14, spacing: 6), FishLine(d: 1665, u: 0, count: 8, spacing: 6, drift: 5), FishLine(d: 1776, u: 0, count: 7, spacing: 6, lift: 3.4), FishLine(d: 1838, u: 0, count: 5),
        ],
        rocks: [SIMD3(185, -7.5, 1.4), SIMD3(290, -9, 1.5), SIMD3(520, 7.5, 1.4), SIMD3(690, 8, 1.2), SIMD3(815, 8.5, 1.2), SIMD3(1225, 7, 1.3), SIMD3(1345, -7, 1.3), SIMD3(1500, -10, 1.5), SIMD3(1745, 9, 1.4)],
        trees: [SIMD3(80, 9, 6), SIMD3(205, 8, 7), SIMD3(385, 4, 8), SIMD3(485, -14, 7), SIMD3(1050, -8, 7), SIMD3(1280, 7.5, 7), SIMD3(1475, 10, 7), SIMD3(1720, -9, 6),
                // Palms by the pools.
                SIMD3(382, -28.5, 9), SIMD3(394, -29, 7), SIMD3(424, -29, 8), SIMD3(438, -27.5, 10), SIMD3(441, 24.5, 9), SIMD3(452, 25, 7), SIMD3(463, 24.5, 10), SIMD3(474, 23, 7), SIMD3(980, 17, 8), SIMD3(996, 17.5, 10), SIMD3(1684, 20.5, 9), SIMD3(1695, 21.5, 7), SIMD3(1709, 21, 10)], treeDensity: 0.17,
        powers: [(.speed, 82, -4), (.jump, 240, 0), (.magnet, 355, -6), (.speed, 505, 0), (.magnet, 645, 0), (.speed, 760, 0), (.jump, 905, -5), (.speed, 1030, 0), (.magnet, 1240, 0), (.jump, 1290, 0), (.speed, 1535, 0), (.magnet, 1650, 0), (.jump, 1752, 0)],
        sideSlope: 0.9,
        pits: [Pit(d: 935, length: 17, bridge: (u: 4, half: 2.4), sag: 1.0)],
        tunnels: [Tunnel(start: 600, end: 885, side: -1, offset: 25)],
        arches: [172, 585, 1110, 1395, 1512],
        branches: [
            Branch("Palm Valley", style: .fish, start: 1035, end: 1455, join: 105, wall: 0.05,
                   path: [Branch.Node(1035, x: 40, width: 11), Branch.Node(1170, x: 44, width: 10), Branch.Node(1280, x: 38, width: 10), Branch.Node(1455, x: 42, width: 11)],
                   kickers: [Kicker(d: 1235, u: 0, width: 9, length: 10, height: 1.5)],
                   ice: [IcePatch(d: 1190, u: -5, radiusD: 24, radiusU: 5), IcePatch(d: 1305, u: 5, radiusD: 28, radiusU: 5)],
                   fish: [FishLine(d: 1130, u: -4, count: 11, drift: 8), FishLine(d: 1190, u: 4, count: 7, drift: -4), FishLine(d: 1233, u: 0, count: 6, spacing: 5, lift: 1.9), FishLine(d: 1270, u: -4, count: 9, drift: 7), FishLine(d: 1318, u: 4, count: 11, drift: -5)],
                   powers: [(.magnet, 1160, 0), (.magnet, 1290, 0)]),
            Branch("Slot Canyon", style: .fast, start: 1035, end: 1455, join: 105, wall: 0.13,
                   path: [Branch.Node(1035, x: -40, width: 8), Branch.Node(1160, x: -44, width: 6.5), Branch.Node(1330, x: -40, width: 6.5), Branch.Node(1455, x: -42, width: 8)],
                   ribbons: [IceRibbon(1150, 1345, cover: 0.7)], fish: [FishLine(d: 1165, u: 0, count: 6), FishLine(d: 1300, u: 0, count: 6)],
                   powers: [(.speed, 1145, 0), (.speed, 1215, 0), (.speed, 1285, 0), (.speed, 1350, 0)]),
        ],
        ridges: [Ridge(1530, 1642, half: 6.5, height: 5.5, ramp: 40)],
        drops: [Drop(232, 1.8), Drop(1735, 1.8)],
        islands: [Island(405, u: -18, radius: 8, height: 1.4, trees: 3)],
        cabins: [SIMD2(66, -22), SIMD2(430, 32), SIMD2(1020, -27), SIMD2(1838, 25)], snowmen: [SIMD2(52, 17), SIMD2(370, -26), SIMD2(376, -29), SIMD2(478, 31), SIMD2(1005, 21), SIMD2(1712, -26), SIMD2(1825, -20)],
        ruins: [Ruin(18, side: 1, away: 9, length: 16, floors: 2), Ruin(268, side: -1, away: 5, length: 20, floors: 3), Ruin(420, side: -1, away: 9, length: 20, floors: 2), Ruin(896, side: 1, away: 4, length: 16, floors: 3), Ruin(1660, side: 1, away: 8, length: 24, floors: 3), Ruin(1790, side: -1, away: 6, length: 16, floors: 2)],
        landscape: Landscape(trees: SIMD4(0.56, 0, 0.30, 0.14), rock: SIMD3(0.46, 0.235, 0.120), bare: 0.95, crags: 13, style: .desert))
}
