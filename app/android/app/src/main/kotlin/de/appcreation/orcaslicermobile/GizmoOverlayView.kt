package de.appcreation.orcaslicermobile

import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.DashPathEffect
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.graphics.Typeface
import android.view.View
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin

/**
 * Screen-space 2D overlay rendering transform gizmos, cut planes, cut connectors,
 * and live numeric readouts in logical dp coordinates. Never intercepts touches.
 */
class GizmoOverlayView(context: Context) : View(context) {
    private val density = context.resources.displayMetrics.density

    var connectors: ConnectorDrawing? = null
        set(value) {
            field = value
            invalidate()
        }
    var plane: List<Pt> = emptyList()
        set(value) {
            field = value
            invalidate()
        }
    var drawing: GizmoLayout? = null
        set(value) {
            field = value
            invalidate()
        }

    private val fillPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.FILL }
    private val strokePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeCap = Paint.Cap.ROUND
        strokeJoin = Paint.Join.ROUND
    }
    private val textStrokePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        typeface = Typeface.DEFAULT_BOLD
        textSize = 14f
        color = Color.BLACK
        strokeWidth = 3f
    }
    private val textFillPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.FILL
        typeface = Typeface.DEFAULT_BOLD
        textSize = 14f
    }
    private val readoutPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.FILL
        typeface = Typeface.MONOSPACE
        textSize = 15f
        color = Color.WHITE
    }
    private val dashEffect = DashPathEffect(floatArrayOf(5f, 4f), 0f)

    override fun onDraw(canvas: Canvas) {
        super.onDraw(canvas)
        val logicalW = width / density
        val logicalH = height / density
        if (logicalW <= 0f || logicalH <= 0f) return

        canvas.save()
        canvas.scale(density, density)

        if (plane.size == 4) {
            val path = Path().apply {
                moveTo(plane[0].x, plane[0].y)
                for (i in 1 until 4) lineTo(plane[i].x, plane[i].y)
                close()
            }
            fillPaint.color = Color.argb(36, 255, 214, 10)
            canvas.drawPath(path, fillPaint)
            strokePaint.pathEffect = null
            strokePaint.color = Color.argb(230, 255, 214, 10)
            strokePaint.strokeWidth = 2f
            canvas.drawPath(path, strokePaint)
        }

        connectors?.let { drawConnectors(canvas, it, logicalW, logicalH) }
        drawing?.let { drawGizmo(canvas, it, logicalW, logicalH) }

        canvas.restore()
    }

    private fun drawConnectors(canvas: Canvas, c: ConnectorDrawing, logicalW: Float, logicalH: Float) {
        strokePaint.pathEffect = null
        for (outline in c.outlines) {
            if (outline.points.size <= 1) continue
            val path = Path().apply {
                moveTo(outline.points[0].x, outline.points[0].y)
                for (i in 1 until outline.points.size) lineTo(outline.points[i].x, outline.points[i].y)
                if (outline.closed) close()
            }
            strokePaint.color = Color.argb(166, 0, 0, 0)
            strokePaint.strokeWidth = 5f
            canvas.drawPath(path, strokePaint)
            strokePaint.color = if (outline.index == c.selected) COLOR_CYAN else Color.WHITE
            strokePaint.strokeWidth = 2f
            canvas.drawPath(path, strokePaint)
        }

        for (h in c.handles) {
            val color = when (h.kind) {
                ConnectorHandle.Kind.ROTATION -> COLOR_ORANGE
                ConnectorHandle.Kind.U -> COLOR_RED
                ConnectorHandle.Kind.V -> COLOR_GREEN
                ConnectorHandle.Kind.CENTER -> if (h.index == c.selected) COLOR_CYAN else Color.WHITE
            }
            if (h.kind != ConnectorHandle.Kind.CENTER) {
                strokePaint.pathEffect = if (h.fallback) dashEffect else null
                strokePaint.color = Color.argb(166, 0, 0, 0)
                strokePaint.strokeWidth = 5f
                canvas.drawLine(h.anchor.x, h.anchor.y, h.point.x, h.point.y, strokePaint)
                strokePaint.color = color
                strokePaint.strokeWidth = 2f
                canvas.drawLine(h.anchor.x, h.anchor.y, h.point.x, h.point.y, strokePaint)
                strokePaint.pathEffect = null
            }
            val r = if (h.kind == ConnectorHandle.Kind.CENTER) 10f else 9f
            fillPaint.color = color
            canvas.drawCircle(h.point.x, h.point.y, r, fillPaint)
            strokePaint.color = Color.BLACK
            strokePaint.strokeWidth = 2f
            canvas.drawCircle(h.point.x, h.point.y, r, strokePaint)

            val label = when (h.kind) {
                ConnectorHandle.Kind.CENTER -> "${h.index + 1}"
                ConnectorHandle.Kind.U -> "U"
                ConnectorHandle.Kind.V -> "V"
                ConnectorHandle.Kind.ROTATION -> "↻"
            }
            textFillPaint.color = Color.WHITE
            canvas.drawText(label, h.point.x + 12f, h.point.y - 6f, textStrokePaint)
            canvas.drawText(label, h.point.x + 12f, h.point.y - 6f, textFillPaint)
        }

        val readout = c.readout ?: return
        val center = c.handles.firstOrNull { it.kind == ConnectorHandle.Kind.CENTER && it.index == c.selected } ?: return
        drawReadoutPill(canvas, readout, center.point.x, center.point.y - 150f, logicalW, logicalH)
    }

    private fun drawGizmo(canvas: Canvas, d: GizmoLayout, logicalW: Float, logicalH: Float) {
        val axisColors = intArrayOf(COLOR_RED, COLOR_GREEN, COLOR_BLUE)
        for (h in d.handles) {
            val active = d.activeAxis == h.axis
            val color = when {
                active -> COLOR_YELLOW
                h.axis < 0 -> Color.WHITE
                else -> axisColors[h.axis]
            }
            if (h.points.isNotEmpty()) {
                val path = Path().apply {
                    moveTo(h.points[0].x, h.points[0].y)
                    for (i in 1 until h.points.size) lineTo(h.points[i].x, h.points[i].y)
                }
                strokePaint.pathEffect = if (h.fallback) dashEffect else null
                strokePaint.color = Color.argb(179, 0, 0, 0)
                strokePaint.strokeWidth = if (active) 7f else 6f
                canvas.drawPath(path, strokePaint)
                strokePaint.color = color
                strokePaint.strokeWidth = if (active) 4f else 3f
                canvas.drawPath(path, strokePaint)
                strokePaint.pathEffect = null
            }

            fillPaint.color = color
            strokePaint.color = Color.argb(204, 0, 0, 0)
            strokePaint.strokeWidth = 1.5f
            when (d.tool) {
                GizmoTool.MOVE -> {
                    val a = atan2(h.tip.y - d.origin.y, h.tip.x - d.origin.x)
                    val v = 13f
                    val side = 8f
                    val arrow = Path().apply {
                        moveTo(h.tip.x + cos(a) * v, h.tip.y + sin(a) * v)
                        lineTo(h.tip.x - cos(a) * v - sin(a) * side, h.tip.y - sin(a) * v + cos(a) * side)
                        lineTo(h.tip.x - cos(a) * v + sin(a) * side, h.tip.y - sin(a) * v - cos(a) * side)
                        close()
                    }
                    canvas.drawPath(arrow, fillPaint)
                    canvas.drawPath(arrow, strokePaint)
                }
                GizmoTool.ROTATE -> {
                    canvas.drawCircle(h.tip.x, h.tip.y, 8f, fillPaint)
                    canvas.drawCircle(h.tip.x, h.tip.y, 8f, strokePaint)
                }
                else -> {
                    val rect = RectF(h.tip.x - 9f, h.tip.y - 9f, h.tip.x + 9f, h.tip.y + 9f)
                    canvas.drawRoundRect(rect, 2f, 2f, fillPaint)
                    canvas.drawRoundRect(rect, 2f, 2f, strokePaint)
                }
            }

            val label = if (h.axis < 0) "XYZ" else listOf("X", "Y", "Z")[h.axis]
            textFillPaint.color = color
            canvas.drawText(label, h.tip.x + 12f, h.tip.y - 8f, textStrokePaint)
            canvas.drawText(label, h.tip.x + 12f, h.tip.y - 8f, textFillPaint)
        }

        d.readout?.let { text ->
            drawReadoutPill(canvas, text, d.origin.x, d.origin.y - 128f, logicalW, logicalH)
        }
    }

    private fun drawReadoutPill(canvas: Canvas, text: String, anchorX: Float, anchorY: Float, w: Float, h: Float) {
        val textWidth = readoutPaint.measureText(text)
        val boxW = textWidth + 16f
        val boxH = 32f
        val left = max(4f, min(w - boxW - 4f, anchorX - boxW / 2f))
        val top = max(4f, min(h - boxH - 4f, anchorY))
        fillPaint.color = Color.argb(217, 0, 0, 0)
        canvas.drawRoundRect(RectF(left, top, left + boxW, top + boxH), 6f, 6f, fillPaint)
        canvas.drawText(text, left + 8f, top + 21f, readoutPaint)
    }

    companion object {
        private val COLOR_RED = Color.rgb(255, 59, 48)
        private val COLOR_GREEN = Color.rgb(52, 199, 89)
        private val COLOR_BLUE = Color.rgb(10, 132, 255)
        private val COLOR_YELLOW = Color.rgb(255, 214, 10)
        private val COLOR_CYAN = Color.rgb(100, 210, 255)
        private val COLOR_ORANGE = Color.rgb(255, 159, 10)
    }
}
