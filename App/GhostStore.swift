import Foundation
import SnowCore

/// Keeps the fastest recorded run of each course on this device.
enum GhostStore {
    private static func file(_ course: String) -> URL { URL.applicationSupportDirectory.appending(path: "Ghosts/\(course).ghost") }

    static func load(_ course: String) -> GhostRun? { (try? Data(contentsOf: file(course))).flatMap(GhostRun.init(data:)) }

    static func save(_ run: GhostRun, course: String) {
        let url = file(course)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try run.data.write(to: url, options: .atomic)
        } catch { print("Could not save the ghost: \(error.localizedDescription)") }
    }
}
