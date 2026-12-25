package net.dseelig.snowbelly

import android.content.Context
import android.graphics.Canvas
import android.graphics.Outline
import android.graphics.Paint
import android.graphics.Path
import android.view.View
import android.view.ViewOutlineProvider
import kotlin.math.max
import kotlin.math.min

/**
 * The slope around the racer seen from above, to the same scale in both directions so bends look as they ride.
 * Downhill is up, so left and right match the slope.
 */
class RouteMap(context: Context) : View(context) {
    private class Lane(val path: Path, val color: Int)
    private val lanes = ArrayList<Lane>(); private var length = 0f; private var finishX = 0f; private var finishHalf = 8f; private var lo = 0f; private var hi = 0f; private var hud: Hud? = null; private val taken = Path()
    private val fill = Paint(Paint.ANTI_ALIAS_FLAG); private val line = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE; strokeCap = Paint.Cap.ROUND; strokeJoin = Paint.Join.ROUND; color = CORAL }
    private val scale = SCALE * resources.displayMetrics.density       // pixels per metre, 600 m from top to bottom

    init { background = shape(INK.alpha(0.40f), dp(22).toFloat()); clipToOutline = true; outlineProvider = object : ViewOutlineProvider() { override fun getOutline(v: View, o: Outline) = o.setRoundRect(0, 0, v.width, v.height, dp(22).toFloat()) }; contentDescription = "Route map" }
    override fun onMeasure(w: Int, h: Int) = setMeasuredDimension(dp(WIDTH), dp(HEIGHT))

    fun course(m: FloatArray) {
        lanes.clear(); lo = Float.MAX_VALUE; hi = -Float.MAX_VALUE; length = m[0]; finishX = m[1]; finishHalf = m[2]; var i = 4
        repeat(m[3].toInt()) {
            val style = m[i++].toInt(); val n = m[i++].toInt(); val p = Path(); val from = i
            for (k in 0 until n) { val d = m[from + k * 3]; val x = m[from + k * 3 + 1]; val half = m[from + k * 3 + 2]; if (k == 0) p.moveTo((x - half) * scale, -d * scale) else p.lineTo((x - half) * scale, -d * scale); lo = min(lo, x - half); hi = max(hi, x + half) }
            for (k in n - 1 downTo 0) p.lineTo((m[from + k * 3 + 1] + m[from + k * 3 + 2]) * scale, -m[from + k * 3] * scale)
            p.close(); i = from + n * 3; lanes += Lane(p, when (style) { 0 -> 0xFF4DE094.toInt(); 1 -> 0xFFFFCC4D.toInt(); 2 -> 0xFFFF7366.toInt(); else -> WHITE })
        }
    }
    fun show(h: Hud) { hud = h; invalidate() }

    override fun onDraw(c: Canvas) {
        val h = hud ?: return; val m = h.raw; val one = resources.displayMetrics.density
        // Scrolls sideways only as far as it must to keep the racer and the nearby routes in view.
        val room = (width / 2 - 6 * one) / scale; val a = lo + room; val b = hi - room; val x = if (a < b) h.x.coerceIn(a, b) else (a + b) / 2; val bx = width / 2 - x * scale; val by = height * AHEAD + h.d * scale
        fun px(v: Float) = (v * scale + bx).coerceIn(7 * one, width - 7 * one)
        fun py(v: Float) = by - v * scale       // kept on the card even when far up a bank
        c.save(); c.translate(bx, by); for (l in lanes.asReversed()) { fill.color = l.color.alpha(0.85f); c.drawPath(l.path, fill) }
        val cell = finishHalf * 2 * scale / 6; val left = (finishX - finishHalf) * scale; val top = -length * scale - 3 * one
        for (r in 0..1) for (k in 0..5) { fill.color = if ((r + k) % 2 == 0) WHITE else 0xFF000000.toInt(); c.drawRect(left + k * cell, top + r * 3 * one, left + (k + 1) * cell, top + (r + 1) * 3 * one, fill) }
        c.restore(); taken.rewind(); for (k in 0 until h.trail) { val tx = px(m[33 + k * 2]); val ty = py(m[34 + k * 2]); if (k == 0) taken.moveTo(tx, ty) else taken.lineTo(tx, ty) }
        if (h.trail > 0) { taken.lineTo(px(h.x), py(h.d)); line.strokeWidth = 2.5f * one; c.drawPath(taken, line) }
        if (h.hasGhost) dot(c, px(h.ghostX), py(h.ghostD), 4.5f * one, 0xFF2680FF.toInt()); dot(c, px(h.x), py(h.d), 6 * one, CORAL)
    }
    private fun dot(c: Canvas, x: Float, y: Float, r: Float, color: Int) { fill.color = WHITE; c.drawCircle(x, y, r, fill); fill.color = color; c.drawCircle(x, y, r - 1.5f * resources.displayMetrics.density, fill) }
    companion object { const val WIDTH = 84; const val HEIGHT = 156; private const val SCALE = 0.26f; private const val AHEAD = 0.78f }
}
