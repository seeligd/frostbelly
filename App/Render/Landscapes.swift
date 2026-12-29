import SnowCore

/// Which scenery goes with which kind of land.
extension Landscape.Style {
    func levels(_ look: Obstacle.Look) -> Scenery.Levels {
        switch self { case .snow: Scenery.levels(look); case .city: Overgrown.levels(look); case .desert: Desert.levels(look); case .park: SkatePark.levels(look) }
    }
    var shrub: MeshData { switch self { case .snow: Scenery.shrub(); case .city: Overgrown.fern(); case .desert: Desert.pear(); case .park: SkatePark.flowers() } }
    var spire: MeshData { switch self { case .snow: Models.spire(); case .city: Models.brokenColumn(); case .desert: Desert.cairn(); case .park: SkatePark.cone() } }
    /// How rare shrubs are, and how much of the ground stays bare.
    var undergrowth: (thin: Float, bald: Float) { switch self { case .snow: (0.86, 0.46); case .city: (0.42, 0.18); case .desert: (0.88, 0.42); case .park: (0.80, 0.42) } }
    /// Bridges, arches, tubes and buildings.
    func build(_ course: Course) -> MeshData {
        switch self { case .snow: Structures.build(course); case .city: Overgrown.build(course); case .desert: Desert.build(course); case .park: SkatePark.build(course) }
    }
    /// Large things a little way off, which need no shadows.
    func towers(_ course: Course) -> MeshData { switch self { case .snow: MeshData(); case .city: Overgrown.towers(course); case .desert: Desert.buttes(course); case .park: SkatePark.towers(course) } }
    /// Takes the place of the distant mountains.
    var skyline: MeshData? { switch self { case .snow: nil; case .city: Overgrown.skyline(); case .desert: Desert.skyline(); case .park: SkatePark.skyline() } }
}
