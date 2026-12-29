import simd

public enum Courses {
    /// The first run: gentle opening, forest esses, a half-pipe, a frozen creek, moguls, then a fast finish.
    public static let firstLight = CourseSpec(
        id: "first-light", name: "First Light", level: "Medium", sky: .morning, length: 1500, seed: 7,
        sections: [
            CourseSection(-40, slope: 0.10, center: 0, width: 15),
            CourseSection(10, slope: 0.24, center: 0, width: 15),
            CourseSection(120, slope: 0.33, center: 8, width: 15),
            CourseSection(210, slope: 0.34, center: -22, width: 14),
            CourseSection(310, slope: 0.36, center: 20, width: 13),
            CourseSection(410, slope: 0.34, center: -14, width: 13),
            CourseSection(480, slope: 0.36, center: -10, width: 10, wall: 0.06),
            CourseSection(570, slope: 0.38, center: 14, width: 9, wall: 0.075),
            CourseSection(660, slope: 0.36, center: -8, width: 10, wall: 0.06),
            CourseSection(740, slope: 0.27, center: -4, width: 17),
            CourseSection(880, slope: 0.25, center: 26, width: 16),
            CourseSection(960, slope: 0.34, center: 10, width: 17, moguls: 0),
            CourseSection(1010, slope: 0.36, center: 0, width: 18, moguls: 0.26),
            CourseSection(1090, slope: 0.36, center: -6, width: 18, moguls: 0.26),
            CourseSection(1140, slope: 0.38, center: -16, width: 16),
            CourseSection(1250, slope: 0.46, center: 14, width: 14),
            CourseSection(1360, slope: 0.44, center: 0, width: 16),
            CourseSection(1460, slope: 0.30, center: 0, width: 19),
            CourseSection(1530, slope: 0.02, center: 0, width: 24, wall: 0.03),
            CourseSection(1660, slope: -0.10, center: 0, width: 26, wall: 0.03),
        ],
        kickers: [
            Kicker(d: 160, u: 0, width: 9, length: 10, height: 1.2),
            Kicker(d: 372, u: -3, width: 8, length: 11, height: 1.7),
            Kicker(d: 705, u: 0, width: 13, length: 13, height: 2.1),
            Kicker(d: 935, u: -5, width: 7, length: 10, height: 1.6),
            Kicker(d: 1111, u: 5, width: 7, length: 10, height: 1.8),
            Kicker(d: 1200, u: 3, width: 9, length: 12, height: 2.0),
            Kicker(d: 1395, u: 0, width: 15, length: 15, height: 2.8),
        ],
        ice: [
            IcePatch(d: 255, u: 4, radiusD: 22, radiusU: 6),
            IcePatch(d: 570, u: 0, radiusD: 48, radiusU: 5),
            IcePatch(d: 815, u: 0, radiusD: 72, radiusU: 11),
            IcePatch(d: 1290, u: -4, radiusD: 32, radiusU: 7),
        ],
        fish: [
            FishLine(d: 50, u: 0, count: 6), FishLine(d: 95, u: -5, count: 5, drift: 6),
            FishLine(d: 160, u: 0, count: 5, spacing: 4, lift: 1.6),
            FishLine(d: 215, u: 6, count: 6, drift: -8), FishLine(d: 290, u: -6, count: 6, drift: 6),
            FishLine(d: 372, u: -3, count: 5, spacing: 5, lift: 2),
            FishLine(d: 440, u: 3, count: 5, drift: -6),
            FishLine(d: 500, u: -7, count: 7, drift: 14), FishLine(d: 590, u: 7, count: 7, drift: -14),
            FishLine(d: 705, u: 0, count: 6, spacing: 5, lift: 2.6),
            FishLine(d: 775, u: -7, count: 5), FishLine(d: 830, u: 7, count: 6, drift: -5),
            FishLine(d: 935, u: -5, count: 5, spacing: 5, lift: 2),
            FishLine(d: 1015, u: 5, count: 7, drift: -10), FishLine(d: 1110, u: 5, count: 4, lift: 1.4), FishLine(d: 800, u: 0, count: 16, spacing: 13, tunnel: true),
            FishLine(d: 1200, u: 3, count: 6, spacing: 5, lift: 2.4),
            FishLine(d: 1260, u: -5, count: 6, drift: 8), FishLine(d: 1330, u: 4, count: 5, drift: -4),
            FishLine(d: 1395, u: 0, count: 7, spacing: 6, lift: 3.4), FishLine(d: 1460, u: 0, count: 6),
        ],
        rocks: [
            SIMD3(235, -7, 1.2), SIMD3(330, 6, 1.4), SIMD3(425, -6, 1.3), SIMD3(760, 6, 1.5),
            SIMD3(860, -8, 1.6), SIMD3(905, 7, 1.3), SIMD3(1040, 9, 1.3), SIMD3(1150, 7, 1.5), SIMD3(1345, -7, 1.4),
        ],
        trees: [
            SIMD3(275, -4, 7), SIMD3(395, 7, 8), SIMD3(790, 2, 8), SIMD3(845, -2, 7), SIMD3(975, 3, 9),
            SIMD3(1125, -8, 8), SIMD3(1225, -6, 9), SIMD3(1310, 6, 8),
        ],
        treeDensity: 0.62,
        powers: [(.speed, 185, -5), (.magnet, 405, 0), (.speed, 655, 0), (.jump, 675, 5), (.magnet, 985, -3), (.speed, 1105, -6), (.jump, 1365, 4)],
        pits: [Pit(d: 1112, length: 11, bridge: (u: -5, half: 3))], tunnels: [Tunnel(start: 760, end: 1065, side: -1)],
        arches: [452], spires: [SIMD3(300, 9, 3.4), SIMD3(1335, 10, 4)],
        landscape: Landscape(trees: SIMD4(0.55, 0.3, 0.13, 0.02), rock: SIMD3(0.25, 0.25, 0.30), bare: 0.6, crags: 6))

    /// Wide, sunny and forgiving, with plenty of fish and small hops.
    public static let powderMeadow = CourseSpec(
        id: "powder-meadow", name: "Powder Meadow", level: "Easy", sky: .midday, length: 1150, seed: 23,
        sections: [
            CourseSection(-40, slope: 0.08, center: 0, width: 20), CourseSection(15, slope: 0.21, center: 0, width: 20),
            CourseSection(160, slope: 0.25, center: 14, width: 21), CourseSection(330, slope: 0.24, center: -16, width: 22),
            CourseSection(480, slope: 0.27, center: 6, width: 20), CourseSection(620, slope: 0.24, center: 20, width: 22),
            CourseSection(780, slope: 0.27, center: -8, width: 20), CourseSection(930, slope: 0.29, center: -14, width: 20),
            CourseSection(1060, slope: 0.27, center: 0, width: 22), CourseSection(1130, slope: 0.20, center: 0, width: 24),
            CourseSection(1190, slope: 0.01, center: 0, width: 26, wall: 0.03), CourseSection(1310, slope: -0.10, center: 0, width: 28, wall: 0.03),
        ],
        kickers: [Kicker(d: 230, u: 0, width: 14, length: 10, height: 1.0), Kicker(d: 545, u: 0, width: 16, length: 11, height: 1.2),
                  Kicker(d: 850, u: 4, width: 13, length: 11, height: 1.3), Kicker(d: 1040, u: 0, width: 18, length: 13, height: 1.8)],
        ice: [IcePatch(d: 700, u: 0, radiusD: 34, radiusU: 9)],
        fish: [
            FishLine(d: 45, u: 0, count: 8), FishLine(d: 110, u: -7, count: 8, drift: 12), FishLine(d: 180, u: 6, count: 6, drift: -6),
            FishLine(d: 228, u: 0, count: 5, spacing: 4, lift: 1.4), FishLine(d: 280, u: 9, count: 8, drift: -16), FishLine(d: 350, u: -8, count: 8, drift: 14),
            FishLine(d: 430, u: 8, count: 8, drift: -12), FishLine(d: 543, u: 0, count: 5, spacing: 4, lift: 1.6), FishLine(d: 590, u: -9, count: 8, drift: 14),
            FishLine(d: 670, u: 6, count: 8, drift: -10), FishLine(d: 760, u: -8, count: 8, drift: 14), FishLine(d: 848, u: 4, count: 5, spacing: 4, lift: 1.7),
            FishLine(d: 900, u: 8, count: 9, drift: -14), FishLine(d: 1038, u: 0, count: 6, spacing: 5, lift: 2.2), FishLine(d: 1090, u: 0, count: 8),
        ],
        rocks: [SIMD3(395, 9, 1.3), SIMD3(640, 10, 1.4), SIMD3(980, -9, 1.3)],
        trees: [SIMD3(320, 13, 8), SIMD3(520, -13, 9), SIMD3(810, 12, 8)],
        treeDensity: 0.42,
        powers: [(.magnet, 95, 6), (.speed, 265, -6), (.jump, 500, 0), (.magnet, 635, -4), (.speed, 740, 5), (.jump, 1005, 0)],
        arches: [410, 905], spires: [SIMD3(300, -15, 3.2), SIMD3(700, 14, 3.6), SIMD3(716, 15, 2.6)],
        landscape: Landscape(trees: SIMD4(0.45, 0.08, 0.45, 0.02), rock: SIMD3(0.33, 0.29, 0.27), bare: 0.4, crags: 3, peaks: 5, peakHeight: 0.8))

    /// A narrow, winding half-pipe with long sheets of ice. Ride the walls to hold your line.
    public static let blueIceCanyon = CourseSpec(
        id: "blue-ice-canyon", name: "Blue Ice Canyon", level: "Hard", sky: .twilight, length: 1600, seed: 57,
        sections: [
            CourseSection(-40, slope: 0.10, center: 0, width: 13), CourseSection(10, slope: 0.28, center: 0, width: 13),
            CourseSection(100, slope: 0.32, center: 4, width: 10, wall: 0.05), CourseSection(190, slope: 0.33, center: -26, width: 9, wall: 0.085),
            CourseSection(290, slope: 0.33, center: 22, width: 9, wall: 0.09), CourseSection(390, slope: 0.34, center: -24, width: 8.5, wall: 0.09),
            CourseSection(480, slope: 0.32, center: 14, width: 9, wall: 0.085), CourseSection(560, slope: 0.30, center: 20, width: 13, wall: 0.04),
            CourseSection(680, slope: 0.34, center: -10, width: 9, wall: 0.085), CourseSection(770, slope: 0.35, center: -34, width: 8.5, wall: 0.095),
            CourseSection(870, slope: 0.35, center: 12, width: 8.5, wall: 0.095), CourseSection(960, slope: 0.33, center: 30, width: 9, wall: 0.085),
            CourseSection(1060, slope: 0.30, center: 0, width: 14, wall: 0.04), CourseSection(1160, slope: 0.36, center: -20, width: 9, wall: 0.09),
            CourseSection(1260, slope: 0.37, center: 18, width: 8.5, wall: 0.095), CourseSection(1360, slope: 0.38, center: -10, width: 9, wall: 0.085),
            CourseSection(1470, slope: 0.38, center: 0, width: 13, wall: 0.04), CourseSection(1570, slope: 0.26, center: 0, width: 17),
            CourseSection(1630, slope: 0.02, center: 0, width: 22, wall: 0.03), CourseSection(1760, slope: -0.10, center: 0, width: 24, wall: 0.03),
        ],
        kickers: [Kicker(d: 585, u: 0, width: 12, length: 12, height: 1.8), Kicker(d: 1070, u: 4, width: 9, length: 13, height: 2.0), Kicker(d: 1507, u: -4, width: 8, length: 13, height: 2.4)],
        ice: [IcePatch(d: 150, u: 0, radiusD: 34, radiusU: 6), IcePatch(d: 290, u: 0, radiusD: 60, radiusU: 6), IcePatch(d: 440, u: 0, radiusD: 50, radiusU: 6),
              IcePatch(d: 690, u: 0, radiusD: 42, radiusU: 6), IcePatch(d: 830, u: 0, radiusD: 74, radiusU: 6), IcePatch(d: 960, u: 0, radiusD: 40, radiusU: 6),
              IcePatch(d: 1190, u: 0, radiusD: 56, radiusU: 6), IcePatch(d: 1320, u: 0, radiusD: 52, radiusU: 6)],
        fish: [
            FishLine(d: 50, u: 0, count: 6), FishLine(d: 120, u: 0, count: 6, drift: 6), FishLine(d: 185, u: 6, count: 7, drift: -10), FishLine(d: 270, u: -6, count: 7, drift: 11),
            FishLine(d: 360, u: 6, count: 7, drift: -10), FishLine(d: 450, u: -5, count: 6, drift: 8), FishLine(d: 583, u: 0, count: 6, spacing: 5, lift: 2.2),
            FishLine(d: 660, u: 5, count: 7, drift: -9), FishLine(d: 755, u: -6, count: 7, drift: 10), FishLine(d: 850, u: -5, count: 7, drift: 10),
            FishLine(d: 945, u: 5, count: 6, drift: -8), FishLine(d: 1068, u: 4, count: 6, spacing: 5, lift: 2.4), FishLine(d: 1145, u: 5, count: 7, drift: -10),
            FishLine(d: 1240, u: -5, count: 7, drift: 10), FishLine(d: 1340, u: 4, count: 7, drift: -8), FishLine(d: 880, u: 0, count: 14, spacing: 12, tunnel: true), FishLine(d: 1505, u: -4, count: 5, spacing: 5, lift: 2.8), FishLine(d: 1545, u: 0, count: 7),
        ],
        rocks: [SIMD3(1180, 7, 1.3)],
        trees: [], treeDensity: 0.55,
        powers: [(.speed, 165, 0), (.magnet, 340, 0), (.jump, 550, -3), (.speed, 730, 0), (.magnet, 905, 0), (.jump, 1035, 3), (.speed, 1230, 0), (.speed, 1430, -3)],
        sideSlope: 0.85,
        pits: [Pit(d: 618, length: 10, u: -6, width: 9), Pit(d: 1508, length: 13, bridge: (u: 4, half: 2.8))], tunnels: [Tunnel(start: 840, end: 1115, side: -1, offset: 25)],
        arches: [215, 520, 1200, 1400], spires: [SIMD3(535, 7, 4), SIMD3(1030, 8, 4.4), SIMD3(1145, -7, 3.4), SIMD3(1440, 7, 3.8), SIMD3(1448, 8.5, 2.8)],
        landscape: Landscape(trees: SIMD4(0.2, 0.55, 0.05, 0.2), rock: SIMD3(0.17, 0.20, 0.27), bare: 0.9, crags: 13, peaks: 17, peakHeight: 1.15))

    /// A deep, narrow gully under the northern lights: steep sides, crevasses, moguls and the biggest jumps.
    public static let auroraPlunge = CourseSpec(
        id: "aurora-plunge", name: "Aurora Plunge", level: "Expert", sky: .aurora, length: 1900, seed: 91,
        sections: [
            CourseSection(-40, slope: 0.12, center: 0, width: 13, wall: 0.03), CourseSection(10, slope: 0.34, center: 0, width: 12, wall: 0.05),
            CourseSection(130, slope: 0.44, center: -12, width: 9, wall: 0.10), CourseSection(250, slope: 0.42, center: 18, width: 8.5, wall: 0.12),
            CourseSection(330, slope: 0.40, center: 10, width: 11, wall: 0.10, moguls: 0.26), CourseSection(430, slope: 0.40, center: -4, width: 11, wall: 0.10, moguls: 0.26),
            CourseSection(490, slope: 0.44, center: -10, width: 11, wall: 0.10), CourseSection(620, slope: 0.48, center: 14, width: 8.5, wall: 0.12),
            CourseSection(740, slope: 0.42, center: -20, width: 8, wall: 0.13), CourseSection(850, slope: 0.42, center: 16, width: 8, wall: 0.13),
            CourseSection(960, slope: 0.36, center: 0, width: 11, wall: 0.09), CourseSection(1090, slope: 0.46, center: -14, width: 10, wall: 0.10),
            CourseSection(1190, slope: 0.42, center: 0, width: 11, wall: 0.08, moguls: 0.28), CourseSection(1290, slope: 0.42, center: 12, width: 11, wall: 0.08, moguls: 0.28),
            CourseSection(1350, slope: 0.48, center: 14, width: 9.5, wall: 0.10), CourseSection(1480, slope: 0.50, center: -14, width: 9, wall: 0.10),
            CourseSection(1620, slope: 0.52, center: 6, width: 10, wall: 0.10), CourseSection(1760, slope: 0.48, center: 0, width: 11, wall: 0.08),
            CourseSection(1860, slope: 0.32, center: 0, width: 16, wall: 0.04), CourseSection(1935, slope: 0.02, center: 0, width: 25, wall: 0.03), CourseSection(2060, slope: -0.12, center: 0, width: 27, wall: 0.03),
        ],
        kickers: [Kicker(d: 185, u: 0, width: 8, length: 12, height: 2.0), Kicker(d: 540, u: 2, width: 7, length: 12, height: 2.2), Kicker(d: 905, u: 0, width: 9, length: 14, height: 2.6),
                  Kicker(d: 1019, u: 5, width: 6, length: 12, height: 2.2), Kicker(d: 1560, u: 0, width: 8, length: 13, height: 2.5), Kicker(d: 1664, u: -5, width: 6, length: 12, height: 2.4), Kicker(d: 1745, u: 0, width: 13, length: 17, height: 3.4)],
        ice: [IcePatch(d: 270, u: 0, radiusD: 26, radiusU: 6), IcePatch(d: 780, u: 0, radiusD: 60, radiusU: 6), IcePatch(d: 1610, u: 2, radiusD: 26, radiusU: 6)],
        fish: [
            FishLine(d: 60, u: 0, count: 6), FishLine(d: 120, u: 3, count: 6, drift: -5), FishLine(d: 183, u: 0, count: 6, spacing: 6, lift: 2.6), FishLine(d: 290, u: 4, count: 6, drift: -6),
            FishLine(d: 370, u: -4, count: 8, drift: 7), FishLine(d: 538, u: 2, count: 6, spacing: 6, lift: 2.8), FishLine(d: 610, u: -3, count: 6, drift: 5), FishLine(d: 700, u: 3, count: 7, drift: -6),
            FishLine(d: 800, u: -3, count: 7, drift: 6), FishLine(d: 903, u: 0, count: 7, spacing: 6, lift: 3.2), FishLine(d: 1018, u: 5, count: 5, spacing: 5, lift: 2.6), FishLine(d: 1095, u: -3, count: 7, drift: 6),
            FishLine(d: 1210, u: 5, count: 8, drift: -8), FishLine(d: 1215, u: 0, count: 15, spacing: 14, tunnel: true), FishLine(d: 1300, u: -4, count: 7, drift: 6), FishLine(d: 1558, u: 0, count: 6, spacing: 6, lift: 3),
            FishLine(d: 1662, u: -5, count: 5, spacing: 6, lift: 3), FishLine(d: 1743, u: 0, count: 8, spacing: 7, lift: 4), FishLine(d: 1840, u: 0, count: 8),
        ],
        rocks: [SIMD3(240, -5.5, 1.2), SIMD3(655, -5, 1.2), SIMD3(1075, 6, 1.3), SIMD3(1385, -5, 1.3), SIMD3(1590, -6.5, 1.3)],
        trees: [SIMD3(95, -7, 8), SIMD3(320, -7, 8), SIMD3(575, 6.5, 9), SIMD3(975, 7, 9), SIMD3(1330, 0, 9), SIMD3(1365, 6, 8), SIMD3(1510, -6, 9)],
        treeDensity: 0.7,
        powers: [(.jump, 150, -3), (.speed, 345, 4), (.magnet, 565, 0), (.speed, 760, 0), (.jump, 880, 0), (.magnet, 1160, 2), (.speed, 1300, 4), (.jump, 1535, 2), (.speed, 1640, 3), (.jump, 1715, 0)],
        sideSlope: 1.15,
        pits: [Pit(d: 472, length: 12, u: 5, width: 9), Pit(d: 1020, length: 15, bridge: (u: -4, half: 2.3)), Pit(d: 1665, length: 16, bridge: (u: 4, half: 2.3))],
        tunnels: [Tunnel(start: 1170, end: 1480, side: -1)],
        arches: [215, 690, 930, 1620], spires: [SIMD3(405, -7, 4.2), SIMD3(645, 5.5, 3.6), SIMD3(1100, -6.5, 4), SIMD3(1108, -8, 2.8), SIMD3(1395, 6, 4.4), SIMD3(1800, 9, 5)],
        landscape: Landscape(trees: SIMD4(0.25, 0.6, 0, 0.15), rock: SIMD3(0.19, 0.19, 0.24), bare: 0.9, crags: 13, peaks: 29, peakHeight: 1.3))

    /// From easiest to hardest.
    public static let all = [powderMeadow, silverRiver, firstLight, lanternLakes, longWayDown, mirageCanyon, blueIceCanyon, splitPeak, lostCity, neonBowl, auroraPlunge, razorbackRidge]
    public static func named(_ id: String) -> CourseSpec? { all.first { $0.id == id } }
}
