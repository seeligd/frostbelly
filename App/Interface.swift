import GameController
import SnowCore
import SwiftUI

extension Float {
    /// Rounded first, so 59.999 reads 1:00.00 rather than 0:60.00.
    var raceTime: String { let h = Int((self * 100).rounded()); return String(format: "%d:%02d.%02d", h / 6000, h / 100 % 60, h % 100) }
}

private extension Color {
    static let coral = Color(red: 1.0, green: 0.36, blue: 0.22), ink = Color(red: 0.03, green: 0.12, blue: 0.20)
}

// Nothing in the game may end in an ellipsis. Short labels keep their full width, headlines step
// down in size until they fit, and longer text wraps.
private struct Headline: View {
    let text: String, size: CGFloat
    init(_ text: String, size: CGFloat) { self.text = text; self.size = size }
    var body: some View {
        ViewThatFits(in: .horizontal) {
            ForEach([1, 0.8, 0.62, 0.48, 0.36], id: \.self) { k in Text(text).font(.system(size: size * k, weight: .black)).fixedSize() }
        }
    }
}
private extension View {
    func wraps() -> some View { lineLimit(nil).fixedSize(horizontal: false, vertical: true) }
    /// The see-through card behind How to play and Settings.
    func card() -> some View {
        foregroundStyle(.white).padding(24)
            .background(Color.ink.opacity(0.62), in: .rect(cornerRadius: 32)).glassEffect(.regular, in: .rect(cornerRadius: 32))
            .padding(12).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct GameScreen: View {
    let host: GameHost, loading: Bool, pickCourse: (String) -> Void
    @State private var showSettings = false
    @State private var showHelp = false
    @Environment(\.scenePhase) private var scenePhase
    private var game: Game { host.game }

    var body: some View {
        ZStack {
            MetalGameView(host: host).ignoresSafeArea()
            switch game.phase {
            case .title where showHelp, .paused where showHelp: TutorialOverlay(character: game.character, button: "Got it", icon: "checkmark") { showHelp = false }
            case .title where showSettings, .paused where showSettings: SettingsOverlay { showSettings = false }
            case .title: TitleOverlay(game: game, settings: $showSettings, help: $showHelp, loading: loading, pickCourse: pickCourse)
            case .tutorial: TutorialOverlay(character: game.character, button: "Let's go", icon: "flag.checkered") { game.finishTutorial() }
            case .countdown, .racing: RaceOverlay(game: game)
            case .paused: PauseOverlay(game: game, settings: $showSettings, help: $showHelp)
            case .finished: if let r = game.result { ResultOverlay(game: game, result: r) }
            }
        }
        .animation(.snappy, value: game.phase).animation(.snappy, value: showHelp).animation(.snappy, value: showSettings)
        .fontDesign(.rounded).dynamicTypeSize(...DynamicTypeSize.xLarge)
        .onChange(of: game.phase) { showHelp = false; showSettings = false }
        .onChange(of: scenePhase) { _, p in
            if p == .active { game.audio?.start() } else { game.pause(); game.audio?.stop() }
        }
        #if os(iOS)
        .statusBarHidden().persistentSystemOverlays(.hidden)
        #endif
    }
}

struct PrimaryButton: View {
    let title: String, icon: String, large: Bool, action: () -> Void
    init(title: String, icon: String, large: Bool = false, action: @escaping () -> Void) { self.title = title; self.icon = icon; self.large = large; self.action = action }
    var body: some View {
        Button(action: action) {
            Label(title, systemImage: icon).font(large ? .title.weight(.heavy) : .title3.weight(.bold)).fixedSize().padding(.horizontal, large ? 52 : 26).padding(.vertical, large ? 17 : 14)
                .foregroundStyle(.white).background(Color.coral.gradient, in: .capsule).contentShape(.capsule)
        }.buttonStyle(.plain).shadow(color: .coral.opacity(0.4), radius: 14, y: 5)
    }
}
struct SecondaryButton: View {
    let title: String, icon: String, action: () -> Void
    var body: some View {
        Button(action: action) {
            Label(title, systemImage: icon).font(.headline).fixedSize().padding(.horizontal, 20).padding(.vertical, 13).foregroundStyle(.white).contentShape(.capsule)
        }.buttonStyle(.plain).glassEffect(.regular.tint(.ink.opacity(0.55)).interactive(), in: .capsule)
    }
}

/// How hard a course is, in the signs of American ski runs. The diamonds have a light edge, to show up on dark cards.
struct SkiSign: View {
    let level: String
    @ScaledMetric(relativeTo: .headline) private var size: CGFloat = 16
    private struct Diamond: Shape {
        func path(in r: CGRect) -> Path { Path { p in p.move(to: CGPoint(x: r.midX, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX, y: r.midY)); p.addLine(to: CGPoint(x: r.midX, y: r.maxY)); p.addLine(to: CGPoint(x: r.minX, y: r.midY)); p.closeSubpath() } }
    }
    private var diamond: some View { Diamond().fill(.black).stroke(.white, style: StrokeStyle(lineWidth: 1.6, lineJoin: .round)).frame(width: size, height: size * 1.15) }
    var body: some View {
        Group {
            switch level {
            case "Easy": Circle().fill(Color(red: 0.16, green: 0.72, blue: 0.36)).stroke(.white, lineWidth: 1.6).frame(width: size, height: size)
            case "Medium": RoundedRectangle(cornerRadius: 2).fill(Color(red: 0.13, green: 0.47, blue: 0.96)).stroke(.white, lineWidth: 1.6).frame(width: size * 0.92, height: size * 0.92)
            case "Hard": diamond
            default: HStack(spacing: 1) { diamond; diamond }
            }
        }.accessibilityHidden(true)
    }
}

/// Every course with its sign, easiest first. As wide as its longest name, so that each stays on one line.
private struct CourseMenu: View {
    let current: String, pick: (String) -> Void, close: () -> Void
    var body: some View {
        ZStack {
            Color.clear.contentShape(.rect).ignoresSafeArea().onTapGesture(perform: close).accessibilityHidden(true)
            ViewThatFits { list(2); list(1); ScrollView { list(1) }.scrollBounceBehavior(.basedOnSize) }.padding(8)
        }
        .background { Button("", action: close).keyboardShortcut(.cancelAction).buttonStyle(.plain).opacity(0).accessibilityHidden(true) }
    }
    private func list(_ across: Int) -> some View {
        Grid(horizontalSpacing: 6, verticalSpacing: 6) {
            ForEach(Array(stride(from: 0, to: Courses.all.count, by: across)), id: \.self) { i in
                GridRow { ForEach(Courses.all[i..<min(i + across, Courses.all.count)], id: \.id, content: row) }
            }
        }
        .fixedSize().padding(10).background(Color.ink.opacity(0.62), in: .rect(cornerRadius: 28)).glassEffect(.regular, in: .rect(cornerRadius: 28))
    }
    private func row(_ c: CourseSpec) -> some View {
        let on = c.id == current
        return Button { pick(c.id) } label: {
            HStack(spacing: 10) {
                SkiSign(level: c.level).frame(minWidth: 36)
                Text(c.name).font(.headline).fixedSize(); Spacer(minLength: 18)
                Text(c.level).font(.subheadline.weight(.semibold)).fixedSize().opacity(0.75)
            }.padding(.leading, 8).padding(.trailing, 16).padding(.vertical, 12).frame(maxWidth: .infinity)
                .foregroundStyle(on ? Color.ink : .white).background(on ? Color.white : Color.white.opacity(0.08), in: .rect(cornerRadius: 18)).contentShape(.rect(cornerRadius: 18))
        }.buttonStyle(.plain).accessibilityLabel("\(c.name) (\(c.level))").accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct TitleOverlay: View {
    let game: Game
    @Binding var settings: Bool
    @Binding var help: Bool
    let loading: Bool, pickCourse: (String) -> Void
    @AppStorage("hasLookedAround") private var hasLooked = false
    @State private var looking = false
    @State private var choosing = false
    @State private var lookedNow = false
    @State private var last: (CGSize, Date)?
    @State private var pinch: CGFloat = 1

    /// Anywhere outside the menus: drag to look around the course, pinch to see more of it.
    private var lookAround: some View {
        Color.clear.contentShape(.rect).ignoresSafeArea()
            .gesture(DragGesture(minimumDistance: 4).onChanged { v in
                let (from, then) = last ?? (.zero, v.time)
                game.look(dx: Float(v.translation.width - from.width), dy: Float(v.translation.height - from.height), dt: Float(v.time.timeIntervalSince(then)))
                last = (v.translation, v.time); looking = true
            }.onEnded { _ in done() }
            .simultaneously(with: MagnifyGesture().onChanged { v in game.zoom(by: Float(v.magnification / pinch)); pinch = v.magnification; looking = true }.onEnded { _ in done() }))
            .accessibilityHidden(true)
    }
    private func done() { game.endLook(); last = nil; pinch = 1; looking = false; hasLooked = true; lookedNow = true }

    var body: some View {
        ZStack(alignment: .top) {
            lookAround
            menus.opacity(choosing ? 0 : looking ? 0.12 : 1).animation(.easeInOut(duration: 0.25), value: looking).allowsHitTesting(!choosing).accessibilityHidden(choosing)
            if choosing {
                CourseMenu(current: game.course.spec.id, pick: { id in choosing = false; if id != game.course.spec.id { pickCourse(id) } }, close: { choosing = false }).transition(.scale(scale: 0.94).combined(with: .opacity))
            } else if !hasLooked, !lookedNow, !looking {
                Label("Drag to look around,\npinch to zoom", systemImage: "hand.draw.fill").font(.subheadline.weight(.semibold)).fixedSize()
                    .foregroundStyle(.white).padding(.horizontal, 14).padding(.vertical, 9).background(Color.ink.opacity(0.5), in: .capsule)
                    .padding(.top, Self.nameTop + 72).padding(.leading, Self.nameLeading).frame(maxWidth: .infinity, alignment: .leading).allowsHitTesting(false).accessibilityIdentifier("lookhint")
            }
        }.animation(.snappy(duration: 0.22), value: choosing)
    }

    /// The top middle belongs to iOS, which shows its Game Mode and Game Center banners there.
    private static let nameTop: CGFloat = 76
    private static var nameLeading: CGFloat {
        #if os(iOS)
        UIDevice.current.userInterfaceIdiom == .phone ? 4 : 32
        #else
        32
        #endif
    }

    /// Name on the left, the racer in the clear middle, and everything to tap centred below with Race the biggest.
    private var menus: some View {
        VStack(spacing: 10) {
            Headline("Frostbelly", size: 54).allowsHitTesting(false).foregroundStyle(.white).shadow(color: .ink.opacity(0.55), radius: 16, y: 4)
                .padding(.leading, Self.nameLeading).frame(maxWidth: .infinity, alignment: .leading)
            Spacer()
            ViewThatFits(in: .horizontal) { HStack(spacing: 12) { coursePicker; racerPicker }; VStack(spacing: 10) { coursePicker; racerPicker } }
            HStack(spacing: 14) {
                if let b = game.best { Label(b.raceTime, systemImage: "trophy.fill").monospacedDigit().fixedSize() }
                Text(game.character.style).multilineTextAlignment(.center).wraps().id(game.character)
            }.font(.subheadline.weight(.semibold)).allowsHitTesting(false).foregroundStyle(.white).shadow(color: .ink.opacity(0.8), radius: 5)
            HStack(spacing: 16) {
                SecondaryButton(title: "How to play", icon: "questionmark.circle.fill") { help = true }.accessibilityIdentifier("howto").frame(maxWidth: .infinity, alignment: .trailing)
                PrimaryButton(title: "Race", icon: "flag.checkered", large: true) { game.start() }.keyboardShortcut(.defaultAction).accessibilityIdentifier("race")
                SecondaryButton(title: "Settings", icon: "gearshape.fill") { settings = true }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.top, Self.nameTop).padding(.bottom, 8).frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LinearGradient(colors: [.ink.opacity(0.38), .clear], startPoint: .leading, endPoint: UnitPoint(x: 0.48, y: 0.5)).ignoresSafeArea().allowsHitTesting(false))
        .background(LinearGradient(stops: [.init(color: .ink.opacity(0.30), location: 0), .init(color: .clear, location: 0.30), .init(color: .clear, location: 0.48), .init(color: .ink.opacity(0.60), location: 1)],
                                   startPoint: .top, endPoint: .bottom).ignoresSafeArea().allowsHitTesting(false))
    }
    private var coursePicker: some View {
        Button { choosing = true } label: {
            HStack(spacing: 8) {
                SkiSign(level: game.course.spec.level); Text(game.course.spec.name); Text(game.course.spec.level).opacity(0.75)
                if loading { ProgressView().tint(.white).controlSize(.small) } else { Image(systemName: "chevron.up.chevron.down").font(.footnote.weight(.bold)) }
            }.font(.headline).fixedSize().padding(.horizontal, 16).padding(.vertical, 12).foregroundStyle(.white).contentShape(.capsule)
        }.buttonStyle(.plain).glassEffect(.regular.tint(.ink.opacity(0.55)).interactive(), in: .capsule).accessibilityIdentifier("course")
    }
    private var racerPicker: some View {
        HStack(spacing: 6) {
            ForEach(Character.allCases) { c in
                Button { game.choose(c) } label: {
                    Text(c.name).font(.headline).fixedSize().padding(.horizontal, 16).padding(.vertical, 9)
                        .foregroundStyle(game.character == c ? Color.ink : .white)
                        .background(game.character == c ? Color.white : .clear, in: .capsule).contentShape(.capsule)
                }.buttonStyle(.plain).accessibilityAddTraits(game.character == c ? .isSelected : [])
            }
        }.padding(4).glassEffect(.regular.tint(.ink.opacity(0.55)), in: .capsule)
    }
}

struct RaceOverlay: View {
    let game: Game
    /// The same gap on every side of the screen.
    private static let margin: CGFloat = 22

    /// Measured from the edge of the screen on iPhone, where the corners are clear of the camera, and from the usable area elsewhere.
    private func edges(_ safe: EdgeInsets) -> EdgeInsets {
        let m = Self.margin
        #if os(iOS)
        if UIDevice.current.userInterfaceIdiom == .phone { return EdgeInsets(top: m - safe.top, leading: m - safe.leading, bottom: m - safe.bottom, trailing: m - safe.trailing) }
        return EdgeInsets(top: max(m - safe.top, 0), leading: m, bottom: m - safe.bottom, trailing: m)
        #else
        return EdgeInsets(top: m, leading: m, bottom: m, trailing: m)
        #endif
    }
    /// The map is tall enough to reach the camera when that is on the right, so the whole right side moves in together.
    /// Checked as the race clock redraws this view, because turning the phone over changes neither its size nor its safe area.
    private func camera(_ safe: EdgeInsets) -> CGFloat {
        #if os(iOS)
        let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene
        if UIDevice.current.userInterfaceIdiom == .phone, scene?.effectiveGeometry.interfaceOrientation == .landscapeLeft { return max(0, safe.trailing - Self.margin) }
        #endif
        return 0
    }

    var body: some View {
        GeometryReader { g in
            layout(right: camera(g.safeAreaInsets)).frame(maxWidth: .infinity, maxHeight: .infinity).padding(edges(g.safeAreaInsets))
        }
    }

    private func round(_ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).font(.title3).frame(width: 46, height: 46).contentShape(.circle) }
            .buttonStyle(.plain).glassEffect(.regular.tint(.ink.opacity(0.55)).interactive(), in: .circle)
    }

    private func layout(right: CGFloat) -> some View {
        ZStack {
            VStack {
                HStack(alignment: .top) {
                    VStack(spacing: 12) {
                        round("pause.fill") { game.pause() }.accessibilityLabel("Pause").accessibilityIdentifier("pause")
                        round("video.fill") { game.nextView() }.accessibilityLabel("Change view").accessibilityValue(game.view.name).accessibilityIdentifier("view")
                    }.padding(.trailing, 6)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(game.hud.time.raceTime).font(.system(size: 30, weight: .heavy)).monospacedDigit().fixedSize().accessibilityIdentifier("time")
                        Label("\(game.hud.fish)", systemImage: "fish.fill").font(.title3.weight(.bold)).foregroundStyle(Color(red: 1, green: 0.80, blue: 0.42)).monospacedDigit().fixedSize()
                        EffectBar(hud: game.hud).padding(.top, 6)       // not beside the clock, where messages go
                    }
                    Spacer()
                    RouteMapView(map: game.map, hud: game.hud).padding(.trailing, right)
                }
                Spacer()
            }
            VStack {
                Spacer()
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("\(game.hud.speed)").font(.system(size: 38, weight: .black)).monospacedDigit().fixedSize()
                    Text("km/h").font(.subheadline.weight(.bold)).fixedSize().opacity(0.85)
                }
            }.allowsHitTesting(false)
            #if os(iOS)
            VStack {
                Spacer()
                HStack(spacing: 14) {
                    Spacer()
                    HoldButton(icon: "exclamationmark.octagon.fill", label: "Brake") { game.input.touchBrake = $0 }
                    HoldButton(icon: "wind", label: "Paddle") { game.input.touchPaddle = $0 }
                        .opacity(game.hud.canPaddle ? 1 : 0.4).animation(.easeOut(duration: 0.2), value: game.hud.canPaddle)
                }.padding(.trailing, right)
            }
            #endif
            if game.phase == .countdown {
                Text(game.hud.count > 0 ? "\(game.hud.count)" : "Go!").font(.system(size: 120, weight: .black)).contentTransition(.numericText()).fixedSize().allowsHitTesting(false)
            } else if let m = game.message {
                // A new identity per message: otherwise new words are squeezed into the old one's animating frame.
                // At the very top, clear of the racer, and between the clock and the map.
                VStack {
                    Headline(m, size: 52).accessibilityIdentifier("message").id(m)
                        .transition(.asymmetric(insertion: .scale.combined(with: .opacity), removal: .opacity.animation(.easeOut(duration: 0.12))))
                    Spacer()
                }.padding(.top, 4).padding(.horizontal, 190).allowsHitTesting(false)
            }
        }
        .foregroundStyle(.white).shadow(color: .ink.opacity(0.5), radius: 6, y: 1)
        .animation(.snappy, value: game.hud.count).animation(.snappy, value: game.message)
    }
}

/// Active power-ups with their time left.
private struct EffectBar: View {
    let hud: Game.HUD
    var body: some View {
        HStack(spacing: 8) {
            ring("bolt.fill", hud.boost, 3, .orange); ring("arrow.up", hud.superJump, 9, .green); ring("dot.radiowaves.left.and.right", hud.magnet, 9, .red)
        }.animation(.snappy, value: [hud.boost > 0, hud.superJump > 0, hud.magnet > 0])
    }
    @ViewBuilder private func ring(_ icon: String, _ left: Float, _ full: Float, _ color: Color) -> some View {
        if left > 0 {
            Image(systemName: icon).font(.headline).frame(width: 40, height: 40).background(Color.ink.opacity(0.5), in: .circle)
                .overlay { Circle().trim(from: 0, to: CGFloat(min(1, left / full))).stroke(color, style: StrokeStyle(lineWidth: 4, lineCap: .round)).rotationEffect(.degrees(-90)) }
                .transition(.scale.combined(with: .opacity))
        }
    }
}

#if os(iOS)
struct HoldButton: View {
    let icon: String, label: String, changed: (Bool) -> Void
    @State private var down = false
    var body: some View {
        VStack(spacing: 3) { Image(systemName: icon).font(.title2); Text(label).font(.caption2.weight(.bold)).fixedSize() }
            .frame(width: 78, height: 78).contentShape(.circle)
            .glassEffect(down ? .regular.tint(.coral.opacity(0.8)) : .regular.tint(.ink.opacity(0.5)), in: .circle).scaleEffect(down ? 0.92 : 1)
            .gesture(DragGesture(minimumDistance: 0).onChanged { _ in if !down { down = true; changed(true) } }.onEnded { _ in down = false; changed(false) })
            .onDisappear { changed(false) }
            .accessibilityElement().accessibilityLabel(label).accessibilityAddTraits(.isButton)
    }
}
#endif

struct TutorialOverlay: View {
    @AppStorage("steering") private var steering = SteeringMode.touch
    let character: Character, button: String, icon: String, done: () -> Void
    private struct Tip: Identifiable { let icon: String, title: String, text: String; var id: String { title } }
    private var tips: [Tip] {
        #if os(iOS)
        let steer = steering == .touch ? Tip(icon: "hand.draw.fill", title: "Steer", text: "Drag left or right on the left side of the screen.")
            : Tip(icon: "iphone.landscape", title: "Steer", text: "Turn your device like a steering wheel.")
        return [steer, Tip(icon: "hand.tap.fill", title: "Jump", text: "Tap to hop, or flick up. Hold, then let go, to jump higher."),
                Tip(icon: "arrow.trianglehead.2.clockwise.rotate.90", title: "Tricks", text: "Flick any way in the air, or tap for the \(character.signature.lowercased()). Land it for a speed boost. More tricks, more boost!"),
                Tip(icon: "wind", title: "Paddle & brake", text: "Paddle gets you moving when you're slow. Brake for tight turns.")]
        #else
        return [Tip(icon: "arrow.left.and.right", title: "Steer", text: "Arrow keys, or A and D."), Tip(icon: "space", title: "Jump", text: "Space to hop. Hold, then let go, to jump higher."),
                Tip(icon: "arrow.trianglehead.2.clockwise.rotate.90", title: "Tricks", text: "In the air: Up or Down to flip, Q or E to spin, Space for the \(character.signature.lowercased()). Land it for a speed boost. More tricks, more boost!"),
                Tip(icon: "arrow.up.and.down", title: "Paddle & brake", text: "Up to get moving when you're slow. Down to brake.")]
        #endif
    }
    var body: some View {
        VStack(spacing: 20) {
            Text("How to play").font(.largeTitle.weight(.black))
            HStack(alignment: .top, spacing: 14) {
                ForEach(tips) { tip in
                    VStack(spacing: 8) {
                        Image(systemName: tip.icon).font(.system(size: 30, weight: .bold)).frame(height: 38).foregroundStyle(Color(red: 1, green: 0.80, blue: 0.42))
                        Text(tip.title).font(.headline).multilineTextAlignment(.center).wraps()
                        Text(tip.text).font(.subheadline).multilineTextAlignment(.center).wraps()
                    }.frame(maxWidth: 170).accessibilityElement(children: .combine)
                }
            }
            PrimaryButton(title: button, icon: icon, action: done).keyboardShortcut(.defaultAction).accessibilityIdentifier("letsgo")
        }
        .card()
    }
}

private struct Panel<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 16) { content }.padding(28).foregroundStyle(.white)
            .background(Color.ink.opacity(0.45), in: .rect(cornerRadius: 32)).glassEffect(.regular, in: .rect(cornerRadius: 32))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct PauseOverlay: View {
    let game: Game
    @Binding var settings: Bool
    @Binding var help: Bool
    var body: some View {
        Panel {
            Text("Paused").font(.largeTitle.weight(.black))
            PrimaryButton(title: "Resume", icon: "play.fill") { game.resume() }
            HStack {
                SecondaryButton(title: "Restart", icon: "arrow.counterclockwise") { game.start() }
                SecondaryButton(title: "Back to the run", icon: "arrow.uturn.up") { game.returnToRun() }
            }
            HStack {
                SecondaryButton(title: "How to play", icon: "questionmark.circle.fill") { help = true }.accessibilityIdentifier("howto")
                SecondaryButton(title: "Settings", icon: "gearshape.fill") { settings = true }
                SecondaryButton(title: "Quit", icon: "xmark") { game.quit() }
            }
        }
    }
}

struct ResultOverlay: View {
    let game: Game, result: Game.Result
    private static let gold = Color(red: 1, green: 0.8, blue: 0.42)
    var body: some View {
        Panel {
            ViewThatFits(in: .horizontal) { HStack(spacing: 28) { summary; board }; VStack(spacing: 16) { summary; board } }
            HStack(spacing: 14) {
                SecondaryButton(title: "Menu", icon: "house.fill") {}.hidden()      // balances the row so Again is in the middle of the screen
                PrimaryButton(title: "Again", icon: "arrow.counterclockwise", large: true) { game.start() }.keyboardShortcut(.defaultAction).accessibilityIdentifier("again")
                SecondaryButton(title: "Menu", icon: "house.fill") { game.quit() }
            }
        }
    }
    private var summary: some View {
        VStack(spacing: 8) {
            Text(result.isBest ? "New best!" : "Finished").font(.title2.weight(.bold)).fixedSize().foregroundStyle(result.isBest ? Self.gold : .white)
            Text(result.time.raceTime).font(.system(size: 50, weight: .black)).monospacedDigit().fixedSize().accessibilityIdentifier("result")
            Text(gap).font(.headline).monospacedDigit().fixedSize().foregroundStyle(Self.gold).accessibilityIdentifier("gap")
            HStack(spacing: 18) {
                Label("\(result.fish) of \(game.totalFish)", systemImage: "fish.fill").fixedSize()
                if result.tricks > 0 { Label(result.tricks == 1 ? "1 trick" : "\(result.tricks) tricks", systemImage: "sparkles").fixedSize() }
            }.font(.headline).monospacedDigit()
        }
    }
    private var gap: String {
        guard let best = result.best else { return "Your first time on this course" }
        let apart = seconds(abs(hundredths(result.time) - hundredths(best)))
        return result.isBest ? "\(apart) s faster than your old best" : "\(apart) s behind your best"
    }
    private func hundredths(_ t: Float) -> Int { BestRun(time: t).hundredths }
    private func seconds(_ h: Int) -> String { String(format: "%d.%02d", h / 100, h % 100) }

    /// The fastest runs here, each with its distance from the fastest.
    private var board: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Your fastest runs").font(.subheadline.weight(.bold)).fixedSize().opacity(0.8).padding(.leading, 10)
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 9) {
                ForEach(result.board.rows) { row in
                    GridRow {
                        Text("\(row.rank)").fixedSize().opacity(0.7).gridColumnAlignment(.trailing)
                        Text(row.run.racer.flatMap(Character.init(rawValue:))?.name ?? "Earlier run").fixedSize()
                        Text(row.run.time.raceTime).fixedSize().gridColumnAlignment(.trailing)
                        Text(row.rank == 1 ? "Fastest" : "+" + seconds(row.run.hundredths - (result.board.rows.first?.run.hundredths ?? 0))).fixedSize().opacity(0.8).gridColumnAlignment(.trailing)
                    }
                    .fontWeight(row.isThis ? .black : .semibold).foregroundStyle(row.isThis ? Self.gold : .white)
                }
            }
            .font(.subheadline).monospacedDigit().padding(.horizontal, 14).padding(.vertical, 10).background(Color.ink.opacity(0.4), in: .rect(cornerRadius: 16))
        }.accessibilityElement(children: .contain).accessibilityIdentifier("board")
    }
}

struct SettingsOverlay: View {
    let done: () -> Void
    @AppStorage("steering") private var steering = SteeringMode.touch
    @AppStorage("sensitivity") private var sensitivity = 1.0
    @State private var hasKeyboard = Self.keyboardConnected
    private static let gold = Color(red: 1, green: 0.80, blue: 0.42)
    private static let keys = [("Steer", "← →  or  A D"), ("Jump (hold for more)", "Space"), ("Brake / Paddle", "↓ ↑  or  S W"), ("Tricks in the air", "↑ ↓  Q E  Space"), ("Change view", "C"), ("Pause", "Esc")]

    /// Always on a Mac. `--keyboard` and `--no-keyboard` let tests see both.
    private static var keyboardConnected: Bool {
        #if os(macOS)
        true
        #else
        CommandLine.arguments.contains("--keyboard") || !CommandLine.arguments.contains("--no-keyboard") && GCKeyboard.coalesced != nil
        #endif
    }

    var body: some View {
        ViewThatFits(in: .vertical) { content; ScrollView { content }.scrollBounceBehavior(.basedOnSize) }
            #if os(iOS)
            .onReceive(NotificationCenter.default.publisher(for: .GCKeyboardDidConnect)) { _ in withAnimation(.snappy) { hasKeyboard = Self.keyboardConnected } }
            .onReceive(NotificationCenter.default.publisher(for: .GCKeyboardDidDisconnect)) { _ in withAnimation(.snappy) { hasKeyboard = false } }
            #endif
    }
    private var content: some View {
        VStack(spacing: 20) {
            Text("Settings").font(.largeTitle.weight(.black)).fixedSize()
            #if os(iOS)
            if hasKeyboard { ViewThatFits(in: .horizontal) { HStack(alignment: .top, spacing: 34) { touch; keyboard }; VStack(spacing: 20) { touch; keyboard } } } else { touch }
            #else
            keyboard
            #endif
            PrimaryButton(title: "Done", icon: "checkmark", action: done).keyboardShortcut(.defaultAction).accessibilityIdentifier("done")
                .background { Button("", action: done).keyboardShortcut(.cancelAction).buttonStyle(.plain).opacity(0).accessibilityHidden(true) }
        }
        .card()
    }
    #if os(iOS)
    private var touch: some View {
        VStack(spacing: 14) {
            HStack(spacing: 16) {
                Text("Steering").font(.headline).fixedSize()
                HStack(spacing: 4) { choice("Touch", .touch); choice("Tilt", .tilt) }.padding(4).background(Color.ink.opacity(0.5), in: .capsule)
            }
            HStack(spacing: 16) {
                Text("Sensitivity").font(.headline).fixedSize()
                Slider(value: $sensitivity, in: 0.5...1.8).tint(Self.gold).accessibilityLabel("Sensitivity")
            }
            Text(steering == .tilt ? "Turn the device like a steering wheel. The angle you hold when a race starts counts as straight." : "Drag on the left half of the screen to steer.")
                .font(.subheadline).multilineTextAlignment(.center).wraps()
        }.frame(width: 340)
    }
    private func choice(_ title: String, _ mode: SteeringMode) -> some View {
        Button { steering = mode } label: {
            Text(title).font(.headline).fixedSize().padding(.horizontal, 24).padding(.vertical, 9)
                .foregroundStyle(steering == mode ? Color.ink : .white).background(steering == mode ? Color.white : .clear, in: .capsule).contentShape(.capsule)
        }.buttonStyle(.plain).accessibilityAddTraits(steering == mode ? .isSelected : [])
    }
    #endif
    private var keyboard: some View {
        VStack(spacing: 10) {
            #if os(iOS)
            Text("With a keyboard").font(.headline).foregroundStyle(Self.gold).fixedSize()
            #endif
            Grid(horizontalSpacing: 28, verticalSpacing: 7) {
                ForEach(Self.keys, id: \.0) { name, key in
                    GridRow { Text(name).fixedSize().gridColumnAlignment(.leading); Text(key).fontWeight(.bold).fixedSize().gridColumnAlignment(.trailing) }
                }
            }.font(.subheadline).accessibilityIdentifier("keys")
        }
    }
}
