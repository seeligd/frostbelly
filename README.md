# Snowbelly Racer

A downhill belly-sliding racer for iPhone, iPad and Mac (OS 27, Apple silicon). Swift and Metal, no third-party code.

`reference/` holds GPL-licensed Tux Racer sources, kept only to study how the original feels. Nothing in it is built into or shipped with the app: do not copy code, courses, art or audio from it.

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
Keyboard: arrows or WASD, Space, Q/E to spin, Space in the air for the signature move, Esc. Game controllers work too (right stick for tricks).

## TestFlight
`python3 scripts/testflight.py --version 0.1.0 --build 1` archives both platforms locally; `--upload` sends them.

## Next
Head-to-head over Game Center: see `docs/head-to-head.md`.
