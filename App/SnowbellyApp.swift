import MetalKit
import SnowCore
import SwiftUI

@main
struct SnowbellyApp: App {
    @State private var host: GameHost?
    @State private var failure: String?

    init() {
        #if DEBUG
        Export.runIfRequested()
        Capture.runIfRequested()
        #endif
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if let host {
                    GameScreen(host: host, loading: loading) { id in
                        UserDefaults.standard.set(id, forKey: "course"); Task { await load() }
                    }.id(ObjectIdentifier(host))
                }
                else {
                    ZStack {
                        LinearGradient(colors: [Color(red: 0.10, green: 0.27, blue: 0.52), Color(red: 0.93, green: 0.72, blue: 0.62)], startPoint: .top, endPoint: .bottom).ignoresSafeArea()
                        if let failure { Text(failure).foregroundStyle(.white).padding() } else { ProgressView().tint(.white) }
                    }
                }
            }
            .task { if host == nil { await load() } }
            #if os(macOS)
            .frame(minWidth: 800, minHeight: 450)
            #endif
        }
        #if os(macOS)
        .defaultSize(width: 1280, height: 720)
        .commands { CommandGroup(replacing: .newItem) {} }
        #endif
    }

    @State private var loading = false
    @State private var input = InputController()
    @State private var audio = AudioEngine()

    /// Builds the chosen course off the main thread; the current one keeps running until it is ready.
    private func load() async {
        struct Loaded: @unchecked Sendable { let course: Course, renderer: Renderer }
        guard !loading else { return }
        guard let device = MTLCreateSystemDefaultDevice() else { failure = "This device cannot run Metal."; return }
        loading = true; defer { loading = false }
        let spec = Courses.selected
        do {
            let l = try await Task.detached(priority: .userInitiated) {
                let c = Course(spec: spec)
                return Loaded(course: c, renderer: try Renderer(device: device, course: c))
            }.value
            let game = Game(course: l.course, input: input, audio: audio)
            #if DEBUG
            if CommandLine.arguments.contains("--demo") { game.forceAutopilot = true; game.start() }
            #endif
            host = GameHost(game: game, renderer: l.renderer)
        } catch { failure = "Could not start the graphics engine: \(error.localizedDescription)" }
    }
}

extension Courses {
    static var selected: CourseSpec {
        let id = UserDefaults.standard.string(forKey: "course")
        return all.first { $0.id == id } ?? firstLight
    }
}
