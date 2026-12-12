package de.appcreation.orcaslicermobile

import java.util.Locale
import java.util.UUID
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.hypot
import kotlin.math.ln
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin
import kotlin.math.sqrt

enum class GizmoTool(val rawValue: String) {
    NONE("none"),
    MOVE("move"),
    ROTATE("rotate"),
    SCALE("scale");

    companion object {
        fun fromRaw(raw: String?): GizmoTool = entries.firstOrNull { it.rawValue == raw } ?: NONE
    }
}

data class GizmoTarget(
    val id: String,
    val ids: Set<String> = setOf(id),
    val revision: Int,
    val pivot: Vec3,
    val orientation: Mat3,
)

data class GizmoProjection(
    val matrix: Mat4,
    val size: Size2D,
) {
    private val inverseMatrix: Mat4 by lazy { matrix.inverse() }

    fun project(p: Vec3): Pt? {
        val c = matrix * Vec4(p.x, p.y, p.z, 1f)
        if (c.w <= 0f) return null
        val vx = c.x / c.w
        val vy = c.y / c.w
        val vz = c.z / c.w
        if (!vx.isFinite() || !vy.isFinite() || !vz.isFinite() || vz < -1f || vz > 1f) return null
        return Pt(((vx + 1f) / 2f) * size.width, ((1f - vy) / 2f) * size.height)
    }

    fun unproject(p: Pt, ndcZ: Float): Vec3 {
        val c = inverseMatrix * Vec4((p.x / size.width) * 2f - 1f, 1f - (p.y / size.height) * 2f, ndcZ, 1f)
        return Vec3(c.x / c.w, c.y / c.w, c.z / c.w)
    }

    fun ray(p: Pt): Pair<Vec3, Vec3>? {
        if (size.width <= 0f || size.height <= 0f) return null
        val near = unproject(p, -1f)
        val far = unproject(p, 1f)
        val dir = (far - near).normalized()
        if (!near.isFinite() || !dir.isFinite() || dir.lengthSq() < 1e-12f) return null
        return near to dir
    }

    fun angle(p: Pt, pivot: Vec3, axis: Int): Float? {
        val (o, d) = ray(p) ?: return null
        val normal = GIZMO_AXES[axis]
        val denominator = d.dot(normal)
        if (abs(denominator) <= 0.15f) return null
        val t = (pivot - o).dot(normal) / denominator
        val v = o + d * t - pivot
        if (t <= 0f || v.lengthSq() <= 0.000001f) return null
        return atan2(v.dot(GIZMO_AXES[(axis + 2) % 3]), v.dot(GIZMO_AXES[(axis + 1) % 3]))
    }
}

data class GizmoHandle(
    val axis: Int, // -1 is the uniform scale handle
    val points: List<Pt>,
    val tip: Pt,
    val worldLength: Float,
    val fallback: Boolean,
)

data class GizmoLayout(
    val target: GizmoTarget,
    val projection: GizmoProjection,
    val tool: GizmoTool,
    val origin: Pt,
    val handles: List<GizmoHandle>,
    val activeAxis: Int?,
    val readout: String?,
) {
    fun hit(p: Pt): GizmoHandle? {
        // Endpoint squares/arrows have 44 dp hit areas, independent of zoom.
        val tipHit = handles
            .filter { dist2D(it.tip, p) <= 22f }
            .minByOrNull { dist2D(it.tip, p) }
        if (tipHit != null) return tipHit

        var bestHandle: GizmoHandle? = null
        var bestDist = Float.POSITIVE_INFINITY
        for (handle in handles) {
            if (handle.axis < 0) continue
            val pts = handle.points
            for (i in 1 until pts.size) {
                val a = if (tool == GizmoTool.ROTATE) {
                    pts[i - 1]
                } else {
                    Pt(
                        origin.x + (handle.tip.x - origin.x) * 0.45f,
                        origin.y + (handle.tip.y - origin.y) * 0.45f,
                    )
                }
                val b = pts[i]
                val dx = b.x - a.x
                val dy = b.y - a.y
                val lenSq = dx * dx + dy * dy
                if (lenSq <= 0.001f) continue
                val t = (((p.x - a.x) * dx + (p.y - a.y) * dy) / lenSq).coerceIn(0f, 1f)
                val d = hypot(p.x - a.x - t * dx, p.y - a.y - t * dy)
                if (d <= 22f && d < bestDist) {
                    bestDist = d
                    bestHandle = handle
                }
            }
        }
        return bestHandle
    }
}

data class GizmoDrag(
    val token: UUID = UUID.randomUUID(),
    val target: GizmoTarget,
    val tool: GizmoTool,
    val handle: GizmoHandle,
    val projection: GizmoProjection,
    val start: Pt,
    val screenAxis: Vec2,
    val pixelsPerUnit: Float,
    val tangent: Vec2,
    var lastAngle: Float?,
    var amount: Float = 0f,
    var committed: Boolean = false,
) {
    val delta: List<Double>
        get() {
            if (handle.axis == -1) {
                val factor = exp(amount.toDouble())
                return listOf(factor, factor, factor)
            }
            val values = MutableList(3) { if (tool == GizmoTool.SCALE) 1.0 else 0.0 }
            values[handle.axis] = when (tool) {
                GizmoTool.SCALE -> exp(amount.toDouble())
                GizmoTool.ROTATE -> amount.toDouble() * 180.0 / PI
                else -> amount.toDouble()
            }
            return values
        }

    val preview: Mat4
        get() {
            if (tool == GizmoTool.MOVE) {
                return Mat4.translation(GIZMO_AXES[handle.axis] * amount)
            }
            val change = if (tool == GizmoTool.ROTATE) {
                Quat.fromAxisAngle(amount, GIZMO_AXES[handle.axis]).toMat3()
            } else {
                val v = delta.map { it.toFloat() }
                val local = Mat3.diagonal(Vec3(v[0], v[2], v[1]))
                target.orientation * local * target.orientation.transpose()
            }
            return Mat4.translation(target.pivot) * Mat4.fromMat3(change) * Mat4.translation(-target.pivot)
        }

    val readout: String
        get() {
            val axis = if (handle.axis < 0) "XYZ" else listOf("X", "Y", "Z")[handle.axis]
            return when (tool) {
                GizmoTool.MOVE -> String.format(Locale.US, "%s  %+.2f mm", axis, amount)
                GizmoTool.ROTATE -> String.format(Locale.US, "%s  %+.1f°", axis, amount * 180f / PI.toFloat())
                GizmoTool.SCALE -> String.format(Locale.US, "%s  %.1f %%", axis, exp(amount) * 100f)
                GizmoTool.NONE -> ""
            }
        }
}

/**
 * Projection, hit testing and GPU-only drag preview. Flutter receives one
 * revision-checked delta at release, never a stream of large mesh buffers.
 */
class TransformGizmo {
    var tool: GizmoTool = GizmoTool.NONE
        set(value) {
            if (field != value) {
                field = value
                cancel()
            }
        }

    var enabled: Boolean = true
        set(value) {
            field = value
            if (!value) cancel()
        }

    var drag: GizmoDrag? = null

    fun cancel() {
        drag = null
    }

    fun layout(target: GizmoTarget?, projection: GizmoProjection): GizmoLayout? {
        if (!enabled || tool == GizmoTool.NONE || target == null) return null
        if (projection.size.width <= 0f || projection.size.height <= 0f) return null
        var pivot = target.pivot
        drag?.let { d ->
            if (d.target.ids == target.ids) {
                pivot = (d.preview * Vec4(pivot.x, pivot.y, pivot.z, 1f)).xyz()
            }
        }
        val origin = projection.project(pivot) ?: return null
        if (origin.x < 0f || origin.y < 0f || origin.x > projection.size.width || origin.y > projection.size.height) {
            return null
        }
        val clip = projection.matrix * Vec4(pivot.x, pivot.y, pivot.z, 1f)
        val onePoint = projection.unproject(Pt(origin.x + 1f, origin.y), clip.z / clip.w)
        val unit = (onePoint - pivot).length()
        if (!unit.isFinite() || unit <= 0.00001f) return null
        val length = unit * (if (tool == GizmoTool.ROTATE) 88f else 96f)
        val handles = ArrayList<GizmoHandle>()

        for (axis in 0 until 3) {
            if (tool == GizmoTool.ROTATE) {
                val u = GIZMO_AXES[(axis + 1) % 3]
                val v = GIZMO_AXES[(axis + 2) % 3]
                val points = ArrayList<Pt>(97)
                var valid = true
                for (i in 0..96) {
                    val a = i.toFloat() * 2f * PI.toFloat() / 96f
                    val pt = projection.project(pivot + (u * cos(a) + v * sin(a)) * length)
                    if (pt == null) {
                        valid = false
                        break
                    }
                    points.add(pt)
                }
                if (!valid || points.size != 97) continue
                val tipIdx = intArrayOf(12, 44, 76)[axis]
                handles.add(GizmoHandle(axis, points, points[tipIdx], length, fallback = false))
            } else {
                val direction = if (tool == GizmoTool.SCALE) target.orientation * GIZMO_AXES[axis] else GIZMO_AXES[axis]
                var tip = projection.project(pivot + direction * length) ?: continue
                val fallback = dist2D(tip, origin) < 30f
                if (fallback) {
                    val offsets = listOf(
                        Pt(96f, 0f), Pt(-80f, 55f), Pt(0f, -96f),
                        Pt(80f, 55f), Pt(-80f, -55f), Pt(0f, 96f),
                    )
                    val otherTips = ArrayList<Pt>()
                    handles.forEach { otherTips.add(it.tip) }
                    for (other in 0 until 3) {
                        if (other == axis) continue
                        val v = if (tool == GizmoTool.SCALE) target.orientation * GIZMO_AXES[other] else GIZMO_AXES[other]
                        val point = projection.project(pivot + v * length)
                        if (point != null && dist2D(point, origin) >= 30f) otherTips.add(point)
                    }
                    fun clearance(off: Pt): Float =
                        otherTips.minOfOrNull { dist2D(Pt(origin.x + off.x, origin.y + off.y), it) } ?: 96f
                    val chosen = offsets.maxBy { clearance(it) }
                    tip = Pt(origin.x + chosen.x, origin.y + chosen.y)
                }
                handles.add(GizmoHandle(axis, listOf(origin, tip), tip, length, fallback))
            }
        }
        if (tool == GizmoTool.SCALE) {
            handles.add(GizmoHandle(-1, emptyList(), origin, length, fallback = false))
        }
        return GizmoLayout(target, projection, tool, origin, handles, drag?.handle?.axis, drag?.readout)
    }

    fun begin(p: Pt, layout: GizmoLayout): Boolean {
        if (!enabled || drag != null) return false
        val handle = layout.hit(p) ?: return false
        val diff = Vec2(handle.tip.x - layout.origin.x, handle.tip.y - layout.origin.y)
        val pixels = max(1f, diff.length())
        var tangent = Vec2(1f, 0f)
        if (layout.tool == GizmoTool.ROTATE && handle.points.size >= 2) {
            val pts = handle.points
            val index = (0 until pts.size - 1).minByOrNull { dist2D(pts[it], p) } ?: 0
            val a = pts[index]
            val b = pts[index + 1]
            val d = Vec2(b.x - a.x, b.y - a.y)
            if (d.length() > 0.001f) tangent = d.normalized()
        }
        drag = GizmoDrag(
            target = layout.target,
            tool = layout.tool,
            handle = handle,
            projection = layout.projection,
            start = p,
            screenAxis = diff / pixels,
            pixelsPerUnit = pixels / handle.worldLength,
            tangent = tangent,
            lastAngle = if (layout.tool == GizmoTool.ROTATE) layout.projection.angle(p, layout.target.pivot, handle.axis) else null,
        )
        return true
    }

    fun update(p: Pt) {
        val d = drag ?: return
        if (d.committed) return
        val offset = Vec2(p.x - d.start.x, p.y - d.start.y)
        var amount = d.amount
        var lastAngle = d.lastAngle
        val pi = PI.toFloat()
        when (d.tool) {
            GizmoTool.MOVE -> {
                amount = (offset.dot(d.screenAxis) / d.pixelsPerUnit).coerceIn(-100000f, 100000f)
            }
            GizmoTool.SCALE -> {
                val distance = if (d.handle.axis < 0) (offset.x - offset.y) / sqrt(2f) else offset.dot(d.screenAxis)
                amount = (distance / 100f).coerceIn(ln(0.01f), ln(100f))
            }
            GizmoTool.ROTATE -> {
                val last = lastAngle
                if (last != null) {
                    val angle = d.projection.angle(p, d.target.pivot, d.handle.axis)
                    if (angle != null) {
                        var change = angle - last
                        if (change > pi) change -= 2f * pi
                        if (change < -pi) change += 2f * pi
                        amount = (amount + change).coerceIn(-20f * pi, 20f * pi)
                        lastAngle = angle
                    }
                } else {
                    amount = (offset.dot(d.tangent) / 88f).coerceIn(-20f * pi, 20f * pi)
                }
            }
            GizmoTool.NONE -> Unit
        }
        if (amount.isFinite()) {
            d.amount = amount
            d.lastAngle = lastAngle
        }
    }

    fun finish(): GizmoDrag? {
        val d = drag ?: return null
        if (d.committed) return null
        if (abs(d.amount) < 0.000001f) {
            cancel()
            return null
        }
        d.committed = true
        return d
    }
}
