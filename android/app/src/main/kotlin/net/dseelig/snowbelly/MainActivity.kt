package net.dseelig.snowbelly

import android.app.Activity
import android.content.Context
import android.content.res.Configuration
import android.graphics.Rect
import android.os.Build
import android.os.Bundle
import android.view.Choreographer
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.ScaleGestureDetector
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.View
import android.view.WindowInsets
import android.view.WindowInsetsController
import android.view.WindowManager
import android.widget.FrameLayout
import android.window.OnBackInvokedCallback
import android.window.OnBackInvokedDispatcher
import java.io.File
import kotlin.math.max

/** Hosts the game's surface and puts the right screen over it. All the drawing underneath is done in C++. */
class MainActivity : Activity(), Host, SurfaceHolder.Callback, Choreographer.FrameCallback {
    override val hud = Hud(); override lateinit var settings: Settings; override lateinit var controls: Controls; override lateinit var courses: List<Course>
    private lateinit var root: FrameLayout; private lateinit var view: GameView; private var screen: Screen? = null; private var showing: Any? = null; private var sheet: Sheet? = null; private var edges = Edges(0, 0, 0, 0); private var hz = 60f; private var back: OnBackInvokedCallback? = null; private var front = false
    private var rate = 0f; private var frames = 0

    /** Large text is respected up to the point where it would push the race off the screen. */
    override fun attachBaseContext(base: Context) { val c = Configuration(base.resources.configuration); if (c.fontScale > 1.2f) c.fontScale = 1.2f; super.attachBaseContext(base.createConfigurationContext(c)) }

    override fun onCreate(state: Bundle?) {
        super.onCreate(state); window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON); window.setDecorFitsSystemWindows(false); settings = Settings(this); controls = Controls(this, settings)
        Native.open(assets, File(filesDir, "runs").apply { mkdirs() }.path); courses = Native.courses().toList().chunked(3).map { (id, name, level) -> Course(id, name, level) }
        root = FrameLayout(this); view = GameView(this); root.addView(view, FrameLayout.LayoutParams(-1, -1)); setContentView(root); view.holder.addCallback(this)
        root.setOnApplyWindowInsetsListener { _, i -> measure(i); WindowInsets.CONSUMED }
        // The game draws fastest without any scaling, so ask for the panel's best speed up to 120.
        val best = display.supportedModes.filter { it.physicalWidth == display.mode.physicalWidth && it.refreshRate < 121 }.maxByOrNull { it.refreshRate }; hz = best?.refreshRate ?: display.refreshRate; if (best != null) window.attributes = window.attributes.apply { preferredDisplayModeId = best.modeId }
        Native.act(Act.CHOOSE, settings.animal.toFloat()); Native.act(Act.SEE, settings.view.toFloat()); val testing = BuildConfig.BUILD_TYPE != "release"; Native.load(intent.getStringExtra("course")?.takeIf { testing } ?: settings.course ?: "first-light"); if (testing) rehearse(); update()
    }
    /** For testing: `am start -n net.dseelig.snowbelly/.MainActivity --es course aurora-plunge --ei animal 2 --ef demo 20` watches a race that began 20 seconds ago. */
    private fun rehearse() {
        intent.getIntExtra("view", -1).let { if (it >= 0) Native.act(Act.SEE, it.toFloat()) }
        intent.getIntExtra("animal", -1).let { if (it >= 0) Native.act(Act.CHOOSE, it.toFloat()) }; intent.getFloatExtra("demo", -1f).let { if (it >= 0) Native.act(Act.DEMO, it) }
    }

    // MARK: Life

    override fun onResume() { super.onResume(); front = true; hideBars(); Native.act(Act.FRONT); controls.listen(true); Choreographer.getInstance().postFrameCallback(this) }
    override fun onPause() { super.onPause(); front = false; controls.clear(); controls.letGo(); controls.listen(false); Native.act(Act.AWAY); Choreographer.getInstance().removeFrameCallback(this) }
    override fun onWindowFocusChanged(focus: Boolean) { super.onWindowFocusChanged(focus); if (focus) hideBars() }
    private fun hideBars() { window.insetsController?.apply { hide(WindowInsets.Type.systemBars()); systemBarsBehavior = WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE } }
    override fun surfaceCreated(h: SurfaceHolder) {}
    override fun surfaceChanged(h: SurfaceHolder, format: Int, w: Int, height: Int) = Native.window(h.surface, hz)
    override fun surfaceDestroyed(h: SurfaceHolder) = Native.window(null, hz)      // waits until the game has let go of it
    override fun onConfigurationChanged(c: Configuration) { super.onConfigurationChanged(c); root.requestApplyInsets() }

    /** Works out how far a camera hole pushes things in. */
    private fun measure(i: WindowInsets) {
        val cut = i.displayCutout; val safe = i.getInsets(WindowInsets.Type.displayCutout()); val d = resources.displayMetrics.density; fun px(v: Int) = (v * d).toInt()
        val width = windowManager.currentWindowMetrics.bounds.width(); val height = windowManager.currentWindowMetrics.bounds.height()
        // The race keeps the same margin on every side, unless the hole itself would touch something there.
        fun near(r: Rect?, vararg used: IntRange) = r != null && !r.isEmpty && used.any { r.top - px(6) < it.last && r.bottom + px(6) > it.first }
        val m = RaceScreen.MARGIN; val top = px(m); val bottom = height - px(m); val l = cut?.boundingRectLeft; val r = cut?.boundingRectRight
        val left = if (near(l, top..px(m + 108))) max(0, l!!.right + px(6) - px(m)) else 0; val right = if (near(r, top..px(m + RouteMap.HEIGHT), px(0).let { bottom - px(78) }..bottom)) max(0, width - r!!.left + px(6) - px(m)) else 0
        val side = max(safe.left, safe.right)      // the same on both sides, so that menus stay in the middle
        if (BuildConfig.BUILD_TYPE != "release") android.util.Log.i("Snowbelly", "Cut-out ${cut?.boundingRects} in $width x $height: menus $side, race $left and $right")
        val now = Edges(side, side, left, right); if (now != edges) { edges = now; showing = null; update() }
    }

    /** The screen may refuse the speed we asked for, when saving power or with Smooth Display off, so the game follows the speed it really has. */
    private fun pace() {
        val now = display?.refreshRate ?: return; if (now != rate) { rate = now; Native.act(Act.RATE, now) }
        if (BuildConfig.BUILD_TYPE != "release" && frames % 60 == 1) android.util.Log.i("Snowbelly", "Pace %.0f Hz, %.1f fps, GPU %.2f ms, scale %.2f".format(rate, hud.fps, hud.gpu, hud.scale))
    }

    // MARK: Screens

    override fun doFrame(t: Long) { if (!front) return; Choreographer.getInstance().postFrameCallback(this); if (frames++ % 30 == 0) pace(); hud.refresh(); if (hud.paddleCue > 0 && hud.buzz <= 0.6f) controls.paddled(hud.paddleCue == 2) else controls.buzz(hud.buzz); update() }
    private fun update() {
        val phase = hud.phase; val calm = phase == Phase.TITLE || phase == Phase.PAUSED; if (!calm) sheet = null
        val want: Any = if (sheet != null) sheet!! else when (phase) { null -> "loading"; Phase.COUNTDOWN, Phase.RACING -> "race"; else -> phase }
        if (want != showing) {
            showing = want; screen?.let(root::removeView); if (want != "race") controls.letGo()
            val next = when (want) {
                "loading" -> LoadingScreen(this, this); "race" -> RaceScreen(this, this, edges); Phase.TITLE -> TitleScreen(this, this, edges); Phase.PAUSED -> PauseScreen(this, this); Phase.FINISHED -> ResultScreen(this, this)
                Phase.TUTORIAL -> HelpScreen(this, this, hud.animal, "Let's go", R.drawable.flag) { settings.seenTutorial = true; Native.act(Act.COUNTDOWN) }
                Sheet.HELP -> HelpScreen(this, this, hud.animal, "Got it", R.drawable.tick) { open(null) }; Sheet.SETTINGS -> SettingsScreen(this, this); else -> CourseScreen(this, this)
            }
            screen = next; root.addView(next, FrameLayout.LayoutParams(-1, -1)); catchBack(sheet != null || phase != null && phase != Phase.TITLE)
        }
        if (phase != null) screen?.update(hud)
    }
    override fun open(sheet: Sheet?) { this.sheet = sheet; update() }
    override fun start() = Native.act(Act.START, if (settings.seenTutorial) 0f else 1f)
    override fun pick(course: Course) { settings.course = course.id; Native.load(course.id); open(null) }
    override fun choose(animal: Animal) { settings.animal = animal.ordinal; Native.act(Act.CHOOSE, animal.ordinal.toFloat()) }
    override fun nextView() { settings.view = (settings.view + 1) % 3; Native.act(Act.SEE, settings.view.toFloat()) }
    override fun steeringChanged() { controls.listen(true); controls.send() }

    // MARK: Back and keys

    /** Only caught when it does something here, so that on the title it leaves the game with the usual animation. */
    private fun catchBack(on: Boolean) {
        if (Build.VERSION.SDK_INT < 33 || on == (back != null)) return
        if (on) back = OnBackInvokedCallback { goBack() }.also { onBackInvokedDispatcher.registerOnBackInvokedCallback(OnBackInvokedDispatcher.PRIORITY_DEFAULT, it) } else { onBackInvokedDispatcher.unregisterOnBackInvokedCallback(back!!); back = null }
    }
    private fun goBack(): Boolean {
        if (sheet != null) open(null) else when (hud.phase) { Phase.COUNTDOWN, Phase.RACING -> Native.act(Act.PAUSE); Phase.PAUSED -> Native.act(Act.RESUME); Phase.TUTORIAL, Phase.FINISHED -> Native.act(Act.QUIT); else -> return false }; return true
    }
    @Deprecated("Used before Android 13") override fun onBackPressed() { if (!goBack()) @Suppress("DEPRECATION") super.onBackPressed() }
    override fun dispatchKeyEvent(e: KeyEvent): Boolean {
        val down = e.action == KeyEvent.ACTION_DOWN && e.repeatCount == 0; val racing = sheet == null && (hud.phase == Phase.COUNTDOWN || hud.phase == Phase.RACING)
        when (e.keyCode) {
            KeyEvent.KEYCODE_ESCAPE, KeyEvent.KEYCODE_BUTTON_START, KeyEvent.KEYCODE_P -> { if (down) goBack(); return true }
            KeyEvent.KEYCODE_C, KeyEvent.KEYCODE_BUTTON_Y -> if (racing) { if (down) nextView(); return true }
            KeyEvent.KEYCODE_BUTTON_B -> if (!racing) { if (down) goBack(); return true }
            KeyEvent.KEYCODE_BUTTON_A, KeyEvent.KEYCODE_ENTER, KeyEvent.KEYCODE_DPAD_CENTER -> if (!racing) { if (down) (currentFocus?.takeIf { it.isClickable && it.isAttachedToWindow } ?: screen?.main)?.performClick(); return true }
        }
        return if (racing && controls.key(e)) true else super.dispatchKeyEvent(e)
    }
    override fun onGenericMotionEvent(e: MotionEvent) = if (hud.phase == Phase.RACING || hud.phase == Phase.COUNTDOWN) controls.motion(e) || super.onGenericMotionEvent(e) else super.onGenericMotionEvent(e)

    // MARK: Touch

    /** Where the game is drawn. In a race it takes the fingers that are not on a button; on the title it turns the view. */
    inner class GameView(context: Context) : SurfaceView(context) {
        private var x = 0f; private var y = 0f; private var t = 0L; private var turning = false; private var pinched = false
        private val pinch = ScaleGestureDetector(context, object : ScaleGestureDetector.SimpleOnScaleGestureListener() { override fun onScale(d: ScaleGestureDetector): Boolean { pinched = true; begin(); Native.act(Act.ZOOM, d.scaleFactor); return true } })
        private fun begin() { if (!turning) { turning = true; (screen as? TitleScreen)?.looking(true) } }
        @android.annotation.SuppressLint("ClickableViewAccessibility") override fun onTouchEvent(e: MotionEvent): Boolean {
            if (sheet == null && (hud.phase == Phase.RACING || hud.phase == Phase.COUNTDOWN)) { controls.touch(e, width); return true }
            if (sheet != null || hud.phase != Phase.TITLE) return true; pinch.onTouchEvent(e); val d = resources.displayMetrics.density
            when (e.actionMasked) {
                MotionEvent.ACTION_DOWN -> { x = e.x; y = e.y; t = e.eventTime; pinched = false }
                MotionEvent.ACTION_MOVE -> if (e.pointerCount == 1 && !pinched) { val dx = (e.x - x) / d; val dy = (e.y - y) / d; if (turning || dx * dx + dy * dy > 16) { begin(); Native.act(Act.LOOK, dx, dy, (e.eventTime - t) / 1000f); x = e.x; y = e.y; t = e.eventTime } }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> if (turning) { turning = false; settings.hasLooked = true; Native.act(Act.LET_GO); (screen as? TitleScreen)?.looking(false) }
            }
            return true
        }
    }
}
