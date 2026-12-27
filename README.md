# Frostbelly

A downhill belly-sliding racer for iPhone, iPad and Mac (OS 27, Apple silicon). Swift and Metal, no third-party code. The project, scripts and app ID (`net.dseelig.snowbelly`) keep the original working name, Snowbelly.

Inspired by the classic Tux Racer, but written from scratch: it contains none of that game's code, courses, art or audio.

## Layout
- `Core/`: courses, terrain and a fixed 120 Hz simulation with no UI or graphics code. Tests: `cd Core && swift test`
- `App/Render/`: Metal renderer, shaders and procedural models
- `App/Puppet.swift`: animates any racer from simulation states: the player, a ghost, later a friend
- `App/`: game flow, input, synthesised audio, SwiftUI interface
- `project.yml`: run `xcodegen generate` after changing it or adding files

## Develop
- `scripts/build.sh mac` or `scripts/build.sh sim`
- `scripts/shots.sh <folder> 5,14,43 [--slalom|--title|--icon] [--course <id>] [--route easy|fish|fast] [--portrait <degrees>] [--character 0-2] [--power N] [--ghost 0-2] [--signature] [--tunnel] [--magnet] [--look <distance>] [--size 1600x740]`: autopilot screenshots and GPU timings
- Launch a debug build with `--demo` to watch the autopilot race
- Character handling is data too: `Core/Sources/SnowCore/Handling.swift`. The tests check that racers stay close in time
- Pits, bridges, the bobsled tunnel, arches and ice spires are part of a `CourseSpec`. Raise its `version` when a layout changes: best times, fastest runs and ghosts are kept per version
- New courses are data: add a `CourseSpec` in `Core/Sources/SnowCore/Courses.swift` or `MoreCourses.swift`; branches, ridges, drops, islands and landscape are described in `Features.swift`
- Racers are sculpted in `App/Render/Animals.swift`; trees, rocks and cabins in `Scenery.swift`

## Controls
Drag on the left to steer (or tilt, in Settings); tap or flick up to jump, hold and release to jump higher; flick in the air for tricks, or tap for the character's signature move; Brake and Paddle buttons.
The camera button steps through three views: behind, high and far, and first person.
Keyboard: arrows or WASD, Space, Q/E to spin, Space in the air for the signature move, C for the view, Esc. Game controllers work too (right stick for tricks, Y for the view).

## TestFlight
`python3 scripts/testflight.py --version 0.1.0 --build 1` archives both platforms locally; `--upload` sends them. Then `python3 scripts/distribute.py --build 1 --notes "What to test" --wait 900` gives them to the internal testers, adds them to the external Beta group and submits them for beta review.

## Next
Head-to-head over Game Center: see `docs/head-to-head.md`.

## Android

`android/` holds the same game for Android 11 and later, in C++ with a Vulkan 1.1 renderer and AAudio sound. The menus are Kotlin with platform
views only, so the app has no third-party libraries. It is a port, not a wrapper: `racer.cpp`, `course.cpp`, `game.cpp` and `renderer.cpp` follow
the Swift files of the same purpose, and `scene.glsl` follows `Shaders.metal`.

Courses, models and characters have one source, the Swift app, which exports them to the Android assets. The export also records reference races,
and a test checks that the C++ simulation still behaves the same. After changing a course, a model or the physics:

    scripts/android.sh export     # write assets and reference races from the Swift app
    scripts/android.sh test       # compare the two simulations
    scripts/android.sh install    # build an optimised app and put it on the connected phone
    scripts/android.sh bundle     # signed bundle for Google Play; needs ~/.android/snowbelly-signing.properties
    scripts/play.py               # upload that bundle to Google Play's internal testing track

Needs JDK 21, the Android SDK with platform 37, and the NDK and CMake versions named in `android/app/build.gradle.kts`. Trial builds can watch a race:
`adb shell am start -n net.dseelig.snowbelly/.MainActivity --es course aurora-plunge --ei animal 2 --ef demo 20`. Debug builds report Vulkan
mistakes to the log when the Khronos validation layer is installed.

## License
The code is under the [MIT License](LICENSE). It does not cover the Frostbelly name or the app icon: if you publish your own version, give it a different name
and icon, your own app ID, and your own `DEVELOPMENT_TEAM` in `project.yml`. The Gradle wrapper in `android/` is Gradle's, under the Apache License 2.0.

[Privacy policy](PRIVACY.md). Questions and bugs: [open an issue](https://github.com/seeligd/frostbelly/issues).
