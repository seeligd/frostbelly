package net.dseelig.snowbelly

import android.content.Context
import android.content.res.ColorStateList
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.Typeface
import android.graphics.drawable.Drawable
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.RippleDrawable
import android.util.TypedValue
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

// The pieces every screen is made of. Nothing in the game may end in an ellipsis: labels wrap, and headlines shrink until they fit.

const val INK = 0xFF081F33.toInt(); const val CORAL = 0xFFFF5C38.toInt(); const val GOLD = 0xFFFFCC6B.toInt(); const val WHITE = Color.WHITE
fun Int.alpha(a: Float) = (this and 0xFFFFFF) or ((a * 255).roundToInt() shl 24)
fun View.dp(v: Number) = context.dp(v)
fun Context.dp(v: Number) = (v.toFloat() * resources.displayMetrics.density).roundToInt()

fun shape(color: Int, radius: Float = 1e4f) = GradientDrawable().apply { setColor(color); cornerRadius = radius }
private fun pressable(d: Drawable) = RippleDrawable(ColorStateList.valueOf(WHITE.alpha(0.3f)), d, shape(WHITE))

fun Context.label(text: CharSequence, size: Number, weight: Int = 600, color: Int = WHITE, shadow: Boolean = false) = TextView(this).apply {
    this.text = text; setTextSize(TypedValue.COMPLEX_UNIT_SP, size.toFloat()); typeface = Typeface.create(Typeface.DEFAULT, weight, false); setTextColor(color); includeFontPadding = false; gravity = Gravity.CENTER; fontFeatureSettings = "tnum"
    if (shadow) setShadowLayer(dp(5).toFloat(), 0f, dp(1).toFloat(), INK.alpha(0.6f))
}
fun TextView.icon(res: Int, size: Number, tint: Int = currentTextColor, end: Int = 0) = apply {
    fun d(r: Int) = if (r == 0) null else context.getDrawable(r)!!.mutate().apply { setTint(tint); setBounds(0, 0, dp(size), dp(size)) }
    setCompoundDrawablesRelative(d(res), null, d(end), null); compoundDrawablePadding = dp(8)
}
fun <T : View> T.tap(done: () -> Unit) = apply { isClickable = true; isFocusable = true; setOnClickListener { done() } }
fun View.pad(h: Number, v: Number) = setPadding(dp(h), dp(v), dp(h), dp(v))

fun Context.primary(text: String, icon: Int, large: Boolean = false, done: () -> Unit) = label(text, if (large) 27 else 20, if (large) 800 else 700).apply {
    icon(icon, if (large) 27 else 21); pad(if (large) 50 else 26, if (large) 18 else 14); background = pressable(shape(CORAL)); elevation = dp(6).toFloat(); outlineAmbientShadowColor = CORAL; outlineSpotShadowColor = CORAL
}.tap(done)
fun Context.secondary(text: String, icon: Int, done: () -> Unit) = label(text, 16, 600).apply { icon(icon, 18); pad(20, 14); background = pressable(shape(INK.alpha(0.55f)).apply { setStroke(dp(1), WHITE.alpha(0.16f)) }) }.tap(done)
fun Context.round(icon: Int, name: String, done: () -> Unit) = Picture(this, icon, 20).apply { background = pressable(shape(INK.alpha(0.55f)).apply { setStroke(dp(1), WHITE.alpha(0.16f)) }); contentDescription = name }.tap(done)

fun Context.row(gap: Number, vararg views: View) = LinearLayout(this).apply { gravity = Gravity.CENTER; clipChildren = false; clipToPadding = false; views.forEachIndexed { i, v -> addView(v, LinearLayout.LayoutParams(-2, -2).apply { if (i > 0) marginStart = dp(gap) }) } }
fun Context.column(gap: Number, vararg views: View) = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; gravity = Gravity.CENTER_HORIZONTAL; clipChildren = false; clipToPadding = false; views.forEachIndexed { i, v -> addView(v, LinearLayout.LayoutParams(-2, -2).apply { if (i > 0) topMargin = dp(gap) }) } }
fun at(gravity: Int, w: Int = -2, h: Int = -2) = FrameLayout.LayoutParams(w, h, gravity)

class Picture(context: Context, icon: Int, private val size: Number, tint: Int = WHITE) : View(context) {
    private val drawing = context.getDrawable(icon)!!.mutate().apply { setTint(tint) }
    override fun onMeasure(w: Int, h: Int) = setMeasuredDimension(resolveSize(dp(size), w), resolveSize(dp(size), h))
    override fun onDraw(c: Canvas) { val r = dp(size) / 2; drawing.setBounds(width / 2 - r, height / 2 - r, width / 2 + r, height / 2 + r); drawing.draw(c) }
}

/** How hard a course is, in the signs of American ski runs: green circle, blue square, black diamond and two black diamonds. */
class SkiSign(private val level: String, private val size: Int) : Drawable() {
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { strokeJoin = Paint.Join.ROUND }; private val edge = size * 0.10f
    override fun getIntrinsicWidth() = if (level == "Expert") size * 2 else size
    override fun getIntrinsicHeight() = size
    override fun draw(c: Canvas) {
        val r = size / 2f - edge; val y = bounds.exactCenterY(); val x = bounds.exactCenterX()
        fun both(color: Int, shape: () -> Unit) { paint.style = Paint.Style.FILL; paint.color = color; shape(); paint.style = Paint.Style.STROKE; paint.strokeWidth = edge; paint.color = WHITE; shape() }
        fun diamond(x: Float) { val p = Path().apply { moveTo(x, y - r); lineTo(x + r * 0.9f, y); lineTo(x, y + r); lineTo(x - r * 0.9f, y); close() }; both(Color.BLACK) { c.drawPath(p, paint) } }
        when (level) {
            "Easy" -> both(0xFF29B85C.toInt()) { c.drawCircle(x, y, r * 0.92f, paint) }
            "Medium" -> both(0xFF2178F5.toInt()) { val h = r * 0.84f; c.drawRoundRect(x - h, y - h, x + h, y + h, edge, edge, paint) }
            "Hard" -> diamond(x)
            else -> { diamond(x - size / 2f); diamond(x + size / 2f) }
        }
    }
    override fun setAlpha(a: Int) {}
    override fun setColorFilter(f: android.graphics.ColorFilter?) {}
    @Deprecated("Deprecated in Java") override fun getOpacity() = android.graphics.PixelFormat.TRANSLUCENT
}
/** Puts the sign for a level before the words, and optionally an icon after them. */
fun TextView.sign(level: String, size: Number, end: Int = 0) = apply {
    val s = SkiSign(level, dp(size)).apply { setBounds(0, 0, intrinsicWidth, intrinsicHeight) }
    setCompoundDrawablesRelative(s, null, if (end == 0) null else context.getDrawable(end)!!.mutate().apply { setTint(currentTextColor); setBounds(0, 0, dp(size), dp(size)) }, null); compoundDrawablePadding = dp(8)
}

/** Steps down in size until the words fit on one line. */
class Headline(context: Context, text: String, private val size: Float) : TextView(context) {
    init { this.text = text; typeface = Typeface.create(Typeface.DEFAULT, 900, false); setTextColor(WHITE); includeFontPadding = false; gravity = Gravity.CENTER; maxLines = 1; setShadowLayer(dp(12).toFloat(), 0f, dp(3).toFloat(), INK.alpha(0.55f)); setPadding(dp(12), dp(4), dp(12), dp(4)) }
    override fun onMeasure(w: Int, h: Int) {
        val room = if (MeasureSpec.getMode(w) == MeasureSpec.UNSPECIFIED) Int.MAX_VALUE else MeasureSpec.getSize(w)
        for (k in floatArrayOf(1f, 0.8f, 0.62f, 0.48f, 0.36f, 0.25f)) { setTextSize(TypedValue.COMPLEX_UNIT_SP, size * k); if (paint.measureText(text.toString()) + paddingLeft + paddingRight <= room) break }
        super.onMeasure(w, h)
    }
}

/** Side by side when there is room, otherwise one above the other. */
class Fit(context: Context, private val gap: Int, vararg views: View) : ViewGroup(context) {
    private var stacked = false
    init { views.forEach { addView(it) }; clipChildren = false }
    override fun onMeasure(w: Int, h: Int) {
        val room = MeasureSpec.getSize(w); val loose = MeasureSpec.makeMeasureSpec(room, MeasureSpec.AT_MOST); val any = MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED)
        fun views() = (0 until childCount).map(::getChildAt)
        views().forEach { it.measure(any, any) }; val across = views().sumOf { it.measuredWidth } + gap * (childCount - 1); stacked = MeasureSpec.getMode(w) != MeasureSpec.UNSPECIFIED && across > room
        if (stacked) { views().forEach { it.measure(loose, any) }; setMeasuredDimension(views().maxOf { it.measuredWidth }, views().sumOf { it.measuredHeight } + gap * (childCount - 1)) } else setMeasuredDimension(across, views().maxOf { it.measuredHeight })
    }
    override fun onLayout(changed: Boolean, l: Int, t: Int, r: Int, b: Int) {
        var at = 0
        for (i in 0 until childCount) { val v = getChildAt(i); if (stacked) { val x = (width - v.measuredWidth) / 2; v.layout(x, at, x + v.measuredWidth, at + v.measuredHeight); at += v.measuredHeight + gap } else { val y = (height - v.measuredHeight) / 2; v.layout(at, y, at + v.measuredWidth, y + v.measuredHeight); at += v.measuredWidth + gap } }
    }
}

/** Keeps the main button exactly in the middle of the screen, with others beside it, or below when the window is narrow. */
class Centred(context: Context, private val gap: Int, private val left: View?, private val main: View, private val right: View?) : ViewGroup(context) {
    private var stacked = false
    init { left?.let(::addView); addView(main); right?.let(::addView); clipChildren = false; clipToPadding = false }
    override fun onMeasure(w: Int, h: Int) {
        val any = MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED); listOfNotNull(left, main, right).forEach { it.measure(any, any) }
        val side = max(left?.measuredWidth ?: 0, right?.measuredWidth ?: 0) + gap; val across = main.measuredWidth + 2 * side; stacked = MeasureSpec.getMode(w) != MeasureSpec.UNSPECIFIED && across > MeasureSpec.getSize(w)
        val sides = max(left?.measuredHeight ?: 0, right?.measuredHeight ?: 0)
        if (stacked) setMeasuredDimension(MeasureSpec.getSize(w), main.measuredHeight + gap + sides) else setMeasuredDimension(across, max(main.measuredHeight, sides))
    }
    override fun onLayout(changed: Boolean, l: Int, t: Int, r: Int, b: Int) {
        fun put(v: View, x: Int, y: Int) = v.layout(x, y, x + v.measuredWidth, y + v.measuredHeight)
        val x = (width - main.measuredWidth) / 2
        if (stacked) { put(main, x, 0); val y = main.measuredHeight + gap; val total = (left?.measuredWidth ?: 0) + (right?.measuredWidth ?: 0) + if (left != null && right != null) gap else 0; var at = (width - total) / 2; left?.let { put(it, at, y); at += it.measuredWidth + gap }; right?.let { put(it, at, y) } }
        else {
            fun y(v: View) = (height - v.measuredHeight) / 2
            put(main, x, y(main)); left?.let { put(it, x - gap - it.measuredWidth, y(it)) }; right?.let { put(it, x + main.measuredWidth + gap, y(it)) } }
    }
}

/** Held down rather than tapped. */
class HoldButton(context: Context, icon: Int, name: String, private val changed: (Boolean) -> Unit) : LinearLayout(context) {
    private val idle = shape(INK.alpha(0.50f)).apply { setStroke(dp(1), WHITE.alpha(0.16f)) }; private val held = shape(CORAL.alpha(0.85f))
    init { orientation = VERTICAL; gravity = Gravity.CENTER; background = idle; contentDescription = name; isClickable = true; addView(Picture(context, icon, 25)); addView(context.label(name, 11, 700), LayoutParams(-2, -2).apply { topMargin = dp(4) }) }
    override fun onTouchEvent(e: MotionEvent): Boolean {
        when (e.actionMasked) { MotionEvent.ACTION_DOWN -> set(true); MotionEvent.ACTION_UP -> { set(false); performClick() }; MotionEvent.ACTION_CANCEL -> set(false) }; return true
    }
    private fun set(down: Boolean) { background = if (down) held else idle; animate().scaleX(if (down) 0.92f else 1f).scaleY(if (down) 0.92f else 1f).setDuration(90); changed(down) }
    override fun onDetachedFromWindow() { super.onDetachedFromWindow(); changed(false) }
}

/** A power-up with the time it has left. */
class Ring(context: Context, icon: Int, private val color: Int, private val full: Float, name: String) : View(context) {
    private val drawing = context.getDrawable(icon)!!.mutate().apply { setTint(WHITE) }; private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { strokeCap = Paint.Cap.ROUND }
    var left = 0f; set(v) { if ((v > 0) != (field > 0)) visibility = if (v > 0) VISIBLE else GONE; if (v != field) { field = v; invalidate() } }
    init { visibility = GONE; contentDescription = name }
    override fun onMeasure(w: Int, h: Int) = setMeasuredDimension(dp(42), dp(42))
    override fun onDraw(c: Canvas) {
        val m = width / 2f; paint.style = Paint.Style.FILL; paint.color = INK.alpha(0.5f); c.drawCircle(m, m, m, paint); val r = dp(10); drawing.setBounds((m - r).toInt(), (m - r).toInt(), (m + r).toInt(), (m + r).toInt()); drawing.draw(c)
        paint.style = Paint.Style.STROKE; paint.color = color; paint.strokeWidth = dp(4).toFloat(); val i = dp(2).toFloat(); c.drawArc(i, i, width - i, height - i, -90f, 360 * min(1f, left / full), false, paint)
    }
}
