package net.dseelig.snowbelly

import android.content.Context
import android.content.res.Configuration
import android.graphics.drawable.GradientDrawable
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.animation.OvershootInterpolator
import android.widget.FrameLayout
import android.widget.GridLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.ScrollView
import android.widget.SeekBar
import android.widget.TextView

/** What a screen can ask for. */
interface Host {
    val settings: Settings; val controls: Controls; val hud: Hud; val courses: List<Course>
    fun open(sheet: Sheet?); fun start(); fun pick(course: Course); fun choose(animal: Animal); fun nextView(); fun steeringChanged()
}
enum class Sheet { HELP, SETTINGS, COURSES }

abstract class Screen(protected val host: Host, context: Context) : FrameLayout(context) {
    /** What Enter, or A on a controller, presses. */
    var main: View? = null
    open fun update(h: Hud) {}
    init { clipChildren = false; clipToPadding = false }
    protected fun panel(vararg views: View, gap: Int = 16) = context.column(gap, *views).apply { pad(28, 24); background = shape(INK.alpha(0.66f), dp(32).toFloat()).apply { setStroke(dp(1), WHITE.alpha(0.14f)) }; isClickable = true }
    /** Scrolls only when a window is too small for it. */
    protected fun show(v: View) = addView(ScrollView(context).apply { isFillViewport = true; clipChildren = false; clipToPadding = false; pad(12, 10); isVerticalScrollBarEnabled = false; addView(FrameLayout(context).apply { clipChildren = false; addView(v, at(Gravity.CENTER)) }, FrameLayout.LayoutParams(-1, -2)) }, at(Gravity.FILL, -1, -1))
}

class LoadingScreen(host: Host, context: Context) : Screen(host, context) { init { setBackgroundResource(R.drawable.dawn); addView(ProgressBar(context).apply { indeterminateTintList = android.content.res.ColorStateList.valueOf(WHITE) }, at(Gravity.CENTER)) } }

/** Name on the left, clear of any banner at the top, the racer in the clear middle, and everything to tap centred below with Race the biggest. */
class TitleScreen(host: Host, context: Context, private val safe: Edges) : Screen(host, context) {
    private val course = context.label("", 16, 600).apply { pad(16, 13); background = shape(INK.alpha(0.55f)).apply { setStroke(dp(1), WHITE.alpha(0.16f)) } }.tap { host.open(Sheet.COURSES) }
    private val busy = ProgressBar(context).apply { indeterminateTintList = android.content.res.ColorStateList.valueOf(WHITE); visibility = GONE }; private val animals = Animal.entries.map { a -> context.label(a.title, 16, 600).apply { pad(16, 10) }.tap { host.choose(a) } }
    private val best = context.label("", 15, 600, shadow = true).icon(R.drawable.trophy, 16); private val style = context.label("", 15, 600, shadow = true); private var shown = ""
    private val hint = context.label("Drag to look around,\npinch to zoom", 15, 600).apply { icon(R.drawable.drag, 18); pad(14, 10); background = shape(INK.alpha(0.5f)) }; private val menus = FrameLayout(context)
    init {
        val racers = context.row(6, *animals.toTypedArray()).apply { setPadding(dp(4), dp(4), dp(4), dp(4)); background = shape(INK.alpha(0.55f)).apply { setStroke(dp(1), WHITE.alpha(0.16f)) } }; val race = context.primary("Race", R.drawable.flag, true) { host.start() }; main = race
        background = GradientDrawable(GradientDrawable.Orientation.TOP_BOTTOM, intArrayOf(0)).apply { setColors(intArrayOf(INK.alpha(0.30f), 0, 0, INK.alpha(0.60f)), floatArrayOf(0f, 0.30f, 0.48f, 1f)) }
        menus.clipChildren = false; menus.setPadding(safe.left, dp(20), safe.right, dp(20)); menus.addView(Headline(context, "Frostbelly", 50f), at(Gravity.TOP or Gravity.START).apply { topMargin = dp(48); marginStart = dp(8) })
        menus.addView(context.column(11, Fit(context, dp(12), context.row(8, course, busy.also { it.minimumWidth = 0 }), racers), context.row(0, best.apply { setPadding(0, 0, dp(14), 0) }, style), Centred(context, dp(16), context.secondary("How to play", R.drawable.question) { host.open(Sheet.HELP) }, race, context.secondary("Settings", R.drawable.gear) { host.open(Sheet.SETTINGS) })), at(Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL))
        busy.layoutParams.width = dp(24); busy.layoutParams.height = dp(24); addView(menus, at(Gravity.FILL, -1, -1)); addView(hint, at(Gravity.TOP or Gravity.START).apply { topMargin = dp(138); marginStart = safe.left + dp(8) }); hint.visibility = if (host.settings.hasLooked) GONE else VISIBLE
    }
    fun looking(now: Boolean) { menus.animate().alpha(if (now) 0.12f else 1f).setDuration(250); if (now) hint.visibility = GONE }
    override fun update(h: Hud) {
        val key = "${h.course} ${h.animal} ${h.best} ${h.loading}"; if (key == shown) return; shown = key; val c = host.courses[h.course]
        course.text = "${c.name}  ·  ${c.level}"; course.sign(c.level, 19, R.drawable.choose); busy.visibility = if (h.loading) VISIBLE else GONE; best.visibility = if (h.best > 0) VISIBLE else GONE; best.text = raceTime(h.best); style.text = h.animal.style
        animals.forEachIndexed { i, v -> val on = i == h.animal.ordinal; v.isSelected = on; v.setTextColor(if (on) INK else WHITE); v.background = if (on) shape(WHITE) else null }
    }
}

class RaceScreen(host: Host, context: Context, private val safe: Edges) : Screen(host, context) {
    private val time = context.label("0:00.00", 29, 800, shadow = true); private val fish = context.label("0", 20, 700, GOLD, true).icon(R.drawable.fish, 21); private val speed = context.label("0", 38, 900, shadow = true); private val count = context.label("", 120, 900, shadow = true); private val map = RouteMap(context)
    private val boost = Ring(context, R.drawable.bolt, 0xFFFF9500.toInt(), 3f, "Speed boost"); private val jump = Ring(context, R.drawable.up, 0xFF34C759.toInt(), 9f, "Super jump"); private val magnet = Ring(context, R.drawable.magnet, 0xFFFF3B30.toInt(), 9f, "Fish magnet")
    private val brake = HoldButton(context, R.drawable.brake, "Brake") { host.controls.hold(Controls.BRAKE, it) }; private val paddle = HoldButton(context, R.drawable.wind, "Paddle") { host.controls.hold(Controls.PADDLE, it) }
    private val middle = (safe.sideRight - safe.sideLeft) / 2f; private var words: View? = null; private var said = 0; private var world = -1; private var drawn = ""; private var ticks = 0
    init {
        val m = dp(MARGIN); setPadding(m + safe.sideLeft, m, m + safe.sideRight, m)
        val top = LinearLayout(context).apply { gravity = Gravity.TOP; addView(LinearLayout(context).apply { orientation = LinearLayout.VERTICAL; addView(context.round(R.drawable.pause, "Pause") { Native.act(Act.PAUSE) }, LinearLayout.LayoutParams(dp(48), dp(48))); addView(context.round(R.drawable.camera, "Change view") { host.nextView() }, LinearLayout.LayoutParams(dp(48), dp(48)).apply { topMargin = dp(12) }) }, LinearLayout.LayoutParams(-2, -2).apply { marginEnd = dp(14) }); addView(LinearLayout(context).apply { orientation = LinearLayout.VERTICAL; addView(time, LinearLayout.LayoutParams(-2, -2)); addView(fish, LinearLayout.LayoutParams(-2, -2).apply { topMargin = dp(5) }); addView(context.row(8, boost, jump, magnet), LinearLayout.LayoutParams(-2, -2).apply { topMargin = dp(8) }) }) }
        addView(top, at(Gravity.TOP or Gravity.START)); addView(map, at(Gravity.TOP or Gravity.END)); addView(context.row(4, speed, context.label("km/h", 15, 700, shadow = true)).apply { gravity = Gravity.BOTTOM; translationX = middle }, at(Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL))
        addView(LinearLayout(context).apply { addView(brake, LinearLayout.LayoutParams(dp(78), dp(78))); addView(paddle, LinearLayout.LayoutParams(dp(78), dp(78)).apply { marginStart = dp(14) }) }, at(Gravity.BOTTOM or Gravity.END)); count.translationX = middle; addView(count, at(Gravity.CENTER))
    }
    override fun update(h: Hud) {
        if (h.world != world) { world = h.world; map.course(Native.map()) }
        val counting = h.phase == Phase.COUNTDOWN; count.visibility = if (counting) VISIBLE else GONE; val n = if (h.count > 0) "${h.count}" else "Go!"; if (counting && count.text.toString() != n) { count.text = n; pop(count) }
        if (ticks++ % 4 != 0) return     // text and map do not need 120 updates a second
        val key = "${h.time}${h.fish}${h.speed}${h.d}"; if (key != drawn) { drawn = key; time.text = raceTime(h.time); fish.text = "${h.fish}"; speed.text = "${h.speed}"; map.show(h) }
        boost.left = h.boost; jump.left = h.superJump; magnet.left = h.magnet; val alpha = if (h.canPaddle) 1f else 0.4f; if (paddle.alpha != alpha) paddle.alpha = alpha
        // At the very top, clear of the racer, and between the clock and the map.
        if (h.message != said) { said = h.message; words?.let(::removeView); words = null; val text = Native.message(); if (said != 0 && text.isNotEmpty()) words = Headline(context, text, 48f).also { it.translationX = middle; addView(it, at(Gravity.TOP or Gravity.CENTER_HORIZONTAL).apply { topMargin = dp(4); marginStart = dp(190); marginEnd = dp(190) }); pop(it) } }
    }
    private fun pop(v: View) { v.scaleX = 0.6f; v.scaleY = 0.6f; v.alpha = 0.3f; v.animate().scaleX(1f).scaleY(1f).alpha(1f).setDuration(220).setInterpolator(OvershootInterpolator()) }
    companion object { const val MARGIN = 22 }
}

class HelpScreen(host: Host, context: Context, animal: Animal, button: String, icon: Int, done: () -> Unit) : Screen(host, context) {
    init {
        val steer = if (host.settings.tilt) Triple(R.drawable.phone, "Steer", "Turn your device like a steering wheel.") else Triple(R.drawable.drag, "Steer", "Drag left or right on the left side of the screen.")
        val tips = listOf(steer, Triple(R.drawable.tap, "Jump", "Tap to hop, or flick up. Hold, then let go, to jump higher."), Triple(R.drawable.spin, "Tricks", "Flick any way in the air, or tap for the ${animal.move}. Land it for a speed boost. More tricks, more boost!"), Triple(R.drawable.wind, "Paddle & brake", "Paddle gets you moving when you're slow. Brake for tight turns."))
        val go = context.primary(button, icon, done = done); main = go
        val all = LinearLayout(context).apply { tips.forEachIndexed { i, (art, title, text) -> addView(context.column(8, Picture(context, art, 34, GOLD), context.label(title, 17, 700), context.label(text, 15, 400).apply { setLineSpacing(0f, 1.12f) }), LinearLayout.LayoutParams(dp(168), -2).apply { if (i > 0) marginStart = dp(14) }) } }
        show(panel(context.label("How to play", 32, 900), all, go, gap = 20))
    }
}

class PauseScreen(host: Host, context: Context) : Screen(host, context) {
    init {
        val go = context.primary("Resume", R.drawable.play) { Native.act(Act.RESUME) }; main = go
        show(panel(context.label("Paused", 32, 900), go, Fit(context, dp(10), context.secondary("Restart", R.drawable.again) { host.start() }, context.secondary("Back to the run", R.drawable.rejoin) { Native.act(Act.REJOIN) }),
            Fit(context, dp(10), context.secondary("How to play", R.drawable.question) { host.open(Sheet.HELP) }, context.secondary("Settings", R.drawable.gear) { host.open(Sheet.SETTINGS) }, context.secondary("Quit", R.drawable.close) { Native.act(Act.QUIT) })))
    }
}

class ResultScreen(host: Host, context: Context) : Screen(host, context) {
    init {
        val r = Native.result(); val time = r[0]; val tricks = r[2].toInt(); val best = r[3]; val isBest = r[4] > 0; val again = context.primary("Again", R.drawable.again, true) { host.start() }; main = again
        val apart = seconds(Math.abs(hundredths(time) - hundredths(best))); val gap = if (best < 0) "Your first time on this course" else if (isBest) "$apart s faster than your old best" else "$apart s behind your best"
        val caught = context.row(18, context.label("${r[1].toInt()} of ${host.hud.totalFish}", 16, 600).icon(R.drawable.fish, 18)); if (tricks > 0) caught.addView(context.label(if (tricks == 1) "1 trick" else "$tricks tricks", 16, 600).icon(R.drawable.spark, 17), LinearLayout.LayoutParams(-2, -2).apply { marginStart = dp(18) })
        val summary = context.column(9, context.label(if (isBest) "New best!" else "Finished", 21, 700, if (isBest) GOLD else WHITE), context.label(raceTime(time), 48, 900), context.label(gap, 16, 600, GOLD), caught)
        val grid = GridLayout(context).apply { columnCount = 4; pad(14, 10); background = shape(INK.alpha(0.45f), dp(16).toFloat()) }; val first = hundredths(r[6])
        for (i in 5 until r.size step 4) {
            val mine = r[i + 3] > 0; val rank = r[i].toInt(); val cells = listOf("$rank", Animal.entries[r[i + 2].toInt()].title, raceTime(r[i + 1]), if (rank == 1) "Fastest" else "+" + seconds(hundredths(r[i + 1]) - first))
            cells.forEachIndexed { k, t -> grid.addView(context.label(t, 15, if (mine) 900 else 600, if (mine) GOLD else WHITE), GridLayout.LayoutParams().apply { setGravity(if (k == 1) Gravity.START else Gravity.END); marginStart = if (k > 0) dp(14) else 0; topMargin = dp(5); bottomMargin = dp(5) }) }
        }
        val board = context.column(7, context.label("Your fastest runs", 15, 700).apply { alpha = 0.8f }, grid)
        show(panel(Fit(context, dp(28), summary, board), Centred(context, dp(14), null, again, context.secondary("Menu", R.drawable.home) { Native.act(Act.QUIT) })))
    }
}

/** Every course with its sign, easiest first. As wide as its longest entry, so that each stays on one line. */
class CourseScreen(host: Host, context: Context) : Screen(host, context) {
    init {
        val rows = host.courses.map { c ->
            val on = c.id == host.courses[host.hud.course].id; val color = if (on) INK else WHITE
            LinearLayout(context).apply {
                gravity = Gravity.CENTER_VERTICAL; setPadding(dp(8), dp(12), dp(16), dp(12)); background = shape(if (on) WHITE else WHITE.alpha(0.08f), dp(18).toFloat()); contentDescription = "${c.name}, ${c.level}"; isSelected = on
                addView(ImageView(context).apply { scaleType = ImageView.ScaleType.CENTER; setImageDrawable(SkiSign(c.level, dp(19))) }, LinearLayout.LayoutParams(dp(40), dp(22)))
                addView(context.label(c.name, 17, 700, color), LinearLayout.LayoutParams(-2, -2).apply { marginStart = dp(8) }); addView(View(context), LinearLayout.LayoutParams(0, 1, 1f))
                addView(context.label(c.level, 15, 600, color).apply { alpha = 0.75f }, LinearLayout.LayoutParams(-2, -2).apply { marginStart = dp(20) })
            }.tap { host.pick(c) }
        }
        val any = View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED); val widest = rows.maxOf { it.measure(any, any); it.measuredWidth }
        val across = if (2 * widest + dp(60) <= resources.displayMetrics.widthPixels) 2 else 1
        val lines = rows.chunked(across).map { line -> LinearLayout(context).apply { line.forEachIndexed { i, v -> addView(v, LinearLayout.LayoutParams(widest, -2).apply { if (i > 0) marginStart = dp(6) }) } } }
        show(panel(*lines.toTypedArray(), gap = 6).apply { pad(10, 10) }); tap { host.open(null) }
    }
}

class SettingsScreen(host: Host, context: Context) : Screen(host, context) {
    private val touch = context.label("Touch", 16, 600).apply { pad(26, 11) }; private val tilt = context.label("Tilt", 16, 600).apply { pad(26, 11) }; private val help = context.label("", 14, 400).apply { maxWidth = dp(380); setLineSpacing(0f, 1.12f) }
    init {
        touch.tap { set(false) }; tilt.tap { set(true) }; val done = context.primary("Done", R.drawable.tick) { host.open(null) }; main = done
        val slider = SeekBar(context).apply { max = 130; progress = ((host.settings.sensitivity - 0.5f) * 100).toInt(); contentDescription = "Sensitivity"; setOnSeekBarChangeListener(object : SeekBar.OnSeekBarChangeListener { override fun onProgressChanged(s: SeekBar, v: Int, user: Boolean) { if (user) { host.settings.sensitivity = 0.5f + v / 100f; host.controls.send() } }; override fun onStartTrackingTouch(s: SeekBar) {}; override fun onStopTrackingTouch(s: SeekBar) {} }) }
        val keys = GridLayout(context).apply { columnCount = 2; for ((a, b) in listOf("Steer" to "← →  or  A D", "Jump (hold for more)" to "Space", "Brake / Paddle" to "↓ ↑  or  S W", "Tricks in the air" to "↑ ↓  Q E  Space", "Change view" to "C", "Pause" to "Esc")) { addView(context.label(a, 14, 500), GridLayout.LayoutParams().apply { setGravity(Gravity.START); setMargins(0, dp(3), dp(30), dp(3)) }); addView(context.label(b, 14, 700), GridLayout.LayoutParams().apply { setGravity(Gravity.END); setMargins(0, dp(3), 0, dp(3)) }) } }
        val main = context.column(13, context.row(18, context.label("Steering", 16, 600), context.row(4, touch, tilt).apply { setPadding(dp(4), dp(4), dp(4), dp(4)); background = shape(INK.alpha(0.6f)) }), LinearLayout(context).apply { gravity = Gravity.CENTER; addView(context.label("Sensitivity", 16, 600)); addView(slider, LinearLayout.LayoutParams(dp(280), dp(40)).apply { marginStart = dp(10) }) },
            help)
        val hasKeys = resources.configuration.keyboard == Configuration.KEYBOARD_QWERTY
        show(panel(context.label("Settings", 28, 900), if (hasKeys) Fit(context, dp(34), main, context.column(9, context.label("With a keyboard", 15, 700, GOLD), keys)) else main, done, gap = 16)); refresh(); tap { host.open(null) }
    }
    private fun set(on: Boolean) { host.settings.tilt = on; host.steeringChanged(); refresh() }
    private fun refresh() {
        val on = host.settings.tilt; for ((v, chosen) in listOf(touch to !on, tilt to on)) { v.isSelected = chosen; v.setTextColor(if (chosen) INK else WHITE); v.background = if (chosen) shape(WHITE) else null }
        help.text = if (on) "Turn the device like a steering wheel. The angle you hold when a race starts counts as straight." else "Drag on the left half of the screen to steer. Tap to hop, or hold and let go for a bigger jump."
    }
}

/** Room to leave at each side: `left` and `right` for menus, and `sideLeft` and `sideRight` for the race, where only a camera that would touch the map or buttons matters. */
data class Edges(val left: Int, val right: Int, val sideLeft: Int, val sideRight: Int)
