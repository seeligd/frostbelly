package net.dseelig.snowbelly

import android.content.res.AssetManager
import android.view.Surface

/** The game itself, in C++. See engine.cpp. Every call returns at once; the work happens on the game's own thread. */
object Native {
    init { System.loadLibrary("snowbelly") }

    external fun open(assets: AssetManager, folder: String)
    external fun window(surface: Surface?, hz: Float)
    external fun load(course: String)
    external fun act(op: Int, a: Float, b: Float, c: Float)
    external fun control(held: Int, steer: Float, tilt: Float, stick: Float, sensitivity: Float, tilting: Boolean)
    external fun poll(out: FloatArray)
    external fun message(): String
    external fun map(): FloatArray
    external fun result(): FloatArray
    /** Id, name and level of each course in turn. */
    external fun courses(): Array<String>

    fun act(op: Act, a: Float = 0f, b: Float = 0f, c: Float = 0f) = act(op.ordinal, a, b, c)
}

/** In the same order as `Act` in engine.cpp. */
enum class Act { FRONT, AWAY, CHOOSE, START, COUNTDOWN, PAUSE, RESUME, QUIT, REJOIN, LOOK, ZOOM, LET_GO, FLICK, HOP, DEMO, RATE, SEE }
enum class Phase { TITLE, TUTORIAL, COUNTDOWN, RACING, PAUSED, FINISHED }

data class Course(val id: String, val name: String, val level: String)
enum class Animal(val title: String, val style: String, val move: String) {
    PENGUIN("Penguin", "Agile: tightest turns and quickest tricks", "barrel roll"),
    CAPYBARA("Capybara", "Springy: fast starts and the highest jumps", "yuzu toss"),
    WALRUS("Walrus", "Heavy: slow to get going, fastest flat out", "helicopter"),
}

/** The latest numbers from the game, in the order `publish` writes them. */
class Hud {
    val raw = FloatArray(120)
    fun refresh() = Native.poll(raw)
    val phase get() = Phase.entries.getOrNull(raw[0].toInt())
    val time get() = raw[1]; val fish get() = raw[2].toInt(); val speed get() = raw[3].toInt(); val count get() = raw[4].toInt(); val canPaddle get() = raw[5] > 0
    val boost get() = raw[6]; val superJump get() = raw[7]; val magnet get() = raw[8]; val x get() = raw[9]; val d get() = raw[10]
    val hasGhost get() = raw[11] > 0; val ghostX get() = raw[12]; val ghostD get() = raw[13]; val message get() = raw[14].toInt(); val buzz get() = raw[15]; val paddleCue get() = raw[26].toInt()
    val loading get() = raw[16] > 0; val progress get() = raw[17]; val best get() = raw[18]; val totalFish get() = raw[19].toInt(); val scale get() = raw[20]; val gpu get() = raw[21]; val fps get() = raw[22]
    val course get() = raw[23].toInt(); val animal get() = Animal.entries[raw[24].toInt()]; val world get() = raw[25].toInt()
    val trail get() = raw[32].toInt()
    init { raw[0] = -1f }
}

/** Rounded first, so 59.999 reads 1:00.00 rather than 0:60.00. */
fun raceTime(t: Float): String { val h = hundredths(t); return "%d:%02d.%02d".format(java.util.Locale.ROOT, h / 6000, h / 100 % 60, h % 100) }
fun hundredths(t: Float) = Math.round(t * 100)
fun seconds(h: Int): String = "%d.%02d".format(java.util.Locale.ROOT, h / 100, h % 100)
