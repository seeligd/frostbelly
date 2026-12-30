package net.dseelig.snowbelly

import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.os.Build
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.view.InputDevice
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.Surface
import kotlin.math.abs
import kotlin.math.hypot

class Settings(context: Context) {
    private val store = context.getSharedPreferences("settings", Context.MODE_PRIVATE)
    var course: String? get() = store.getString("course", null); set(v) = store.edit().putString("course", v).apply()
    var animal: Int get() = store.getInt("animal", 0).coerceIn(0, 2); set(v) = store.edit().putInt("animal", v).apply()
    var view: Int get() = store.getInt("view", 0).coerceIn(0, 2); set(v) = store.edit().putInt("view", v).apply()
    var tilt: Boolean get() = store.getBoolean("tilt", false); set(v) = store.edit().putBoolean("tilt", v).apply()
    var sensitivity: Float get() = store.getFloat("sensitivity", 1f); set(v) = store.edit().putFloat("sensitivity", v).apply()
    var seenTutorial: Boolean get() = store.getBoolean("seenTutorial", false); set(v) = store.edit().putBoolean("seenTutorial", v).apply()
    var hasLooked: Boolean get() = store.getBoolean("hasLooked", false); set(v) = store.edit().putBoolean("hasLooked", v).apply()
}

/** Gathers touch, tilt, keys and game controllers and passes them to the game, which decides what they mean. */
class Controls(private val context: Context, private val settings: Settings) : SensorEventListener {
    private val sensors = context.getSystemService(SensorManager::class.java); private val gravity = sensors.getDefaultSensor(Sensor.TYPE_GRAVITY) ?: sensors.getDefaultSensor(Sensor.TYPE_ACCELEROMETER)
    private val vibrator: Vibrator = if (Build.VERSION.SDK_INT >= 31) context.getSystemService(VibratorManager::class.java).defaultVibrator else @Suppress("DEPRECATION") context.getSystemService(Vibrator::class.java)
    private var held = 0; private var steer = 0f; private var tilt = 0f; private var stick = 0f; private var flicked = 0; private var listening = false

    fun send() = Native.control(held, steer, tilt, stick, settings.sensitivity, settings.tilt)
    fun hold(bit: Int, down: Boolean) { val now = if (down) held or bit else held and bit.inv(); if (now != held) { held = now; send() } }
    fun steer(v: Float) { if (v != steer) { steer = v; send() } }
    fun flick(way: Int) = Native.act(Act.FLICK, way.toFloat())
    fun clear() { held = 0; steer = 0f; stick = 0f; send() }

    /** Only listens while tilt steering is on and the game is in front. */
    fun listen(front: Boolean) {
        val want = front && settings.tilt && gravity != null; if (want == listening) return; listening = want
        if (want) sensors.registerListener(this, gravity, SensorManager.SENSOR_DELAY_GAME) else sensors.unregisterListener(this)
    }
    override fun onSensorChanged(e: SensorEvent) { tilt = e.values[1] / SensorManager.GRAVITY_EARTH * if (context.display.rotation == Surface.ROTATION_270) -1 else 1; send() }     // positive when the right edge dips
    override fun onAccuracyChanged(s: Sensor?, a: Int) {}

    fun buzz(k: Float) {
        if (k <= 0 || !vibrator.hasVibrator()) return; val s = k.coerceIn(0.1f, 1f)
        vibrator.vibrate(when {
            vibrator.areAllPrimitivesSupported(VibrationEffect.Composition.PRIMITIVE_CLICK) -> VibrationEffect.startComposition().addPrimitive(if (s > 0.35f) VibrationEffect.Composition.PRIMITIVE_CLICK else VibrationEffect.Composition.PRIMITIVE_TICK, s).compose()
            vibrator.hasAmplitudeControl() -> VibrationEffect.createOneShot((12 + 22 * s).toLong(), (s * 255).toInt())
            else -> VibrationEffect.createPredefined(if (s > 0.6f) VibrationEffect.EFFECT_CLICK else VibrationEffect.EFFECT_TICK)
        })
    }

    /** A firm click as paddling takes hold; three pulses, each softer, when it is no longer needed. */
    fun paddled(done: Boolean) {
        if (!done) { buzz(0.7f); return }; if (!vibrator.hasVibrator()) return
        vibrator.vibrate(when {
            vibrator.areAllPrimitivesSupported(VibrationEffect.Composition.PRIMITIVE_CLICK) -> VibrationEffect.startComposition().addPrimitive(VibrationEffect.Composition.PRIMITIVE_CLICK, 0.8f).addPrimitive(VibrationEffect.Composition.PRIMITIVE_CLICK, 0.45f, 85).addPrimitive(VibrationEffect.Composition.PRIMITIVE_CLICK, 0.2f, 85).compose()
            vibrator.hasAmplitudeControl() -> VibrationEffect.createWaveform(longArrayOf(0, 22, 80, 20, 80, 18), intArrayOf(0, 210, 0, 120, 0, 55), -1)
            else -> VibrationEffect.createPredefined(VibrationEffect.EFFECT_DOUBLE_CLICK)
        })
    }

    /** True when the key means something in a race. */
    fun key(e: KeyEvent): Boolean {
        val bit = when (e.keyCode) {
            KeyEvent.KEYCODE_DPAD_LEFT, KeyEvent.KEYCODE_A -> LEFT; KeyEvent.KEYCODE_DPAD_RIGHT, KeyEvent.KEYCODE_D -> RIGHT; KeyEvent.KEYCODE_DPAD_UP, KeyEvent.KEYCODE_W -> UP; KeyEvent.KEYCODE_DPAD_DOWN, KeyEvent.KEYCODE_S -> DOWN
            KeyEvent.KEYCODE_SPACE, KeyEvent.KEYCODE_BUTTON_A -> SPACE; KeyEvent.KEYCODE_Q -> SPIN_LEFT; KeyEvent.KEYCODE_E -> SPIN_RIGHT; KeyEvent.KEYCODE_BUTTON_B -> BRAKE; KeyEvent.KEYCODE_BUTTON_X -> PADDLE; else -> return false
        }
        hold(bit, e.action == KeyEvent.ACTION_DOWN); return true
    }
    fun motion(e: MotionEvent): Boolean {
        if (e.source and InputDevice.SOURCE_JOYSTICK != InputDevice.SOURCE_JOYSTICK) return false
        fun axis(vararg a: Int) = a.map(e::getAxisValue).maxBy { abs(it) }
        val x = axis(MotionEvent.AXIS_X, MotionEvent.AXIS_HAT_X); if (x != stick) { stick = x; send() }
        hold(BRAKE, axis(MotionEvent.AXIS_LTRIGGER, MotionEvent.AXIS_BRAKE) > 0.3f); hold(PADDLE, axis(MotionEvent.AXIS_RTRIGGER, MotionEvent.AXIS_GAS) > 0.3f)
        val rx = e.getAxisValue(MotionEvent.AXIS_Z); val ry = e.getAxisValue(MotionEvent.AXIS_RZ); val way = if (maxOf(abs(rx), abs(ry)) < 0.7f) 0 else 1 + direction(rx, ry); if (way != flicked) { flicked = way; if (way > 0) flick(way - 1) }; return true
    }

    // MARK: Fingers in a race. The left half steers; everywhere else jumps when held and does tricks when flicked.

    private class Press(var x: Float, var y: Float, var start: Long)
    private var steering = -1; private var origin = 0f; private var began = 0L; private var slid = 0f; private val presses = HashMap<Int, Press>(); private val density = context.resources.displayMetrics.density
    fun touch(e: MotionEvent, width: Int) {
        val i = e.actionIndex; val id = e.getPointerId(i)
        when (e.actionMasked) {
            MotionEvent.ACTION_DOWN, MotionEvent.ACTION_POINTER_DOWN -> if (!settings.tilt && steering < 0 && e.getX(i) < width / 2) { steering = id; origin = e.getX(i); began = e.eventTime; slid = 0f } else { presses[id] = Press(e.getX(i), e.getY(i), e.eventTime); hold(JUMP, true) }
            MotionEvent.ACTION_MOVE -> for (k in 0 until e.pointerCount) {
                val p = e.getPointerId(k); val x = e.getX(k) / density; val y = e.getY(k) / density
                if (p == steering) { val dx = x - origin / density; slid = maxOf(slid, abs(dx)); steer(dx / 70); continue }
                val from = presses[p] ?: continue; val dx = x - from.x / density; val dy = y - from.y / density
                if (hypot(dx, dy) > 34 && e.eventTime - from.start < 300) { flick(direction(dx, dy)); presses -= p; hold(JUMP, presses.isNotEmpty()) }      // a flick, not a press
                else if (e.eventTime - from.start >= 300) { from.x = e.getX(k); from.y = e.getY(k); from.start = e.eventTime - 150 }       // holding: allow a flick later
            }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_POINTER_UP -> {
                if (id == steering) { steering = -1; steer(0f); if (slid < 20 && e.eventTime - began < 250) Native.act(Act.HOP, if (slid > 8) 1f else 0f) }       // a quick tap hops on either side; in the air it may slide a little
                presses[id]?.let { if (e.eventTime - it.start < 50) Native.act(Act.HOP) }       // over before the game looked: still a tap
                presses -= id; hold(JUMP, presses.isNotEmpty()); if (e.actionMasked == MotionEvent.ACTION_UP) letGo()
            }
            MotionEvent.ACTION_CANCEL -> letGo()
        }
    }
    fun letGo() { steering = -1; presses.clear(); steer(0f); hold(JUMP, false) }
    /** Up, down, left and right, numbered as the game does. */
    private fun direction(dx: Float, dy: Float) = if (abs(dx) > abs(dy)) (if (dx > 0) 3 else 2) else if (dy > 0) 1 else 0

    companion object { const val JUMP = 1; const val BRAKE = 2; const val PADDLE = 4; const val LEFT = 8; const val RIGHT = 16; const val UP = 32; const val DOWN = 64; const val SPACE = 128; const val SPIN_LEFT = 256; const val SPIN_RIGHT = 512 }
}
