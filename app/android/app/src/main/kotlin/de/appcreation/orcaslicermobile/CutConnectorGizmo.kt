package de.appcreation.orcaslicermobile

import java.util.Locale
import java.util.UUID
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.sin
import kotlin.math.tan

data class ConnectorHandle(
    val kind: Kind,
    val index: Int,
    val point: Pt,
    val anchor: Pt,
    val worldLength: Float,
    val fallback: Boolean,
) {
    enum class Kind { CENTER, U, V, ROTATION }
}

data class ConnectorOutline(
    val index: Int,
    val points: List<Pt>,
    val closed: Boolean,
)

data class ConnectorDrawing(
    val projection: GizmoProjection,
    val plane: CutPlaneState,
    val handles: List<ConnectorHandle>,
    val outlines: List<ConnectorOutline>,
    val positions: List<Vec2>,
    val selected: Int,
    val interactive: Boolean,
    val readout: String?,
) {
    fun hit(p: Pt): ConnectorHandle? {
        if (!interactive) return null
        val candidates = handles.filter { dist2D(it.point, p) <= 22f }
        if (candidates.isEmpty()) return null
        return candidates.minWith { a, b ->
            val da = dist2D(a.point, p)
            val db = dist2D(b.point, p)
            if (abs(da - db) < 0.1f) {
                when {
                    a.index == selected && b.index != selected -> -1
                    b.index == selected && a.index != selected -> 1
                    else -> da.compareTo(db)
                }
            } else {
                da.compareTo(db)
            }
        }
    }

    fun planePoint(p: Pt): Vec2? {
        val (origin, direction) = projection.ray(p) ?: return null
        val denominator = direction.dot(plane.normal)
        if (abs(denominator) <= 0.1f) return null
        val t = (plane.origin - origin).dot(plane.normal) / denominator
        if (t <= 0f || !t.isFinite()) return null
        val point = origin + direction * t - plane.origin
        val (u, v) = cutBasis(plane.normal)
        return Vec2(point.dot(u), point.dot(v))
    }
}

data class ConnectorDrag(
    val token: UUID = UUID.randomUUID(),
    val drawing: ConnectorDrawing,
    val handle: ConnectorHandle,
    val start: Pt,
    val original: Vec2,
    val startPlanePoint: Vec2?,
    val initialDirection: Float,
    var position: Vec2,
    var direction: Float,
    var lastAngle: Float?,
    var committed: Boolean = false,
)

/**
 * Dowel and through-dovetail cut connector positioning and rotation gizmo.
 * Mirrors iOS CutConnectorGizmo.swift.
 */
class CutConnectorGizmo {
    var kind: String = "none"
    var enabled: Boolean = false
    var interactive: Boolean = false
    var selected: Int = 0
    var positions: MutableList<Vec2> = mutableListOf()
    var diameter: Float = 4f
    var depth: Float = 4f
    var clearance: Float = 0.2f
    var width: Float = 4f
    var flank: Float = 60f
    var direction: Float = 0f
    var drag: ConnectorDrag? = null

    fun cancel() {
        drag = null
    }

    fun configure(args: Map<*, *>) {
        cancel()
        val options = args["connectors"] as? Map<*, *> ?: emptyMap<Any, Any>()
        kind = options["connectorType"] as? String ?: "none"
        enabled = args["enabled"] as? Boolean ?: false
        interactive = args["tool"] as? String == "connector"

        fun number(key: String, fallback: Float): Float {
            val v = (options[key] as? Number)?.toFloat() ?: fallback
            return if (v.isFinite()) v else fallback
        }

        diameter = number("connectorDiameter", 4f).coerceIn(1f, 30f)
        clearance = number("connectorClearance", 0.2f).coerceIn(0f, 1f)
        depth = number(if (kind == "dowel") "connectorDepth" else "dovetailDepth", 4f).coerceIn(1f, 30f)
        width = number("dovetailWidth", 4f).coerceIn(2f, 100f)
        flank = number("dovetailAngle", 60f).coerceIn(30f, 80f)
        direction = number("dovetailDirection", 0f)

        positions = when (kind) {
            "dovetail" -> mutableListOf(Vec2(number("dovetailX", 0f), number("dovetailY", 0f)))
            "dowel" -> {
                val rows = options["connectorPositions"] as? List<*> ?: listOf(listOf(0, 0))
                rows.take(16).mapNotNull { row ->
                    val pair = (row as? List<*>)?.mapNotNull { (it as? Number)?.toFloat() }
                    if (pair != null && pair.size == 2 && pair.all { it.isFinite() }) {
                        Vec2(pair[0], pair[1])
                    } else {
                        null
                    }
                }.toMutableList()
            }
            else -> mutableListOf()
        }
        val sel = (args["selectedConnector"] as? Number)?.toInt() ?: 0
        selected = if (positions.isEmpty()) 0 else sel.coerceIn(0, positions.size - 1)
    }

    fun layout(plane: CutPlaneState, projection: GizmoProjection): ConnectorDrawing? {
        if (kind == "none" || positions.isEmpty()) return null
        val (u, v) = cutBasis(plane.normal)
        val shown = positions.toMutableList()
        val activeDrag = drag
        if (activeDrag != null && activeDrag.handle.index in shown.indices) {
            shown[activeDrag.handle.index] = activeDrag.position
        }
        val index = activeDrag?.handle?.index ?: selected
        val angle = degToRad(activeDrag?.direction ?: direction)
        val across = u * cos(angle) + v * sin(angle)
        val along = -u * sin(angle) + v * cos(angle)

        val outlines = ArrayList<ConnectorOutline>()
        val handles = ArrayList<ConnectorHandle>()

        fun addOutline(points: List<Vec3>, idx: Int, closed: Boolean = true) {
            val projected = points.mapNotNull { projection.project(it) }
            if (projected.size == points.size) {
                outlines.add(ConnectorOutline(idx, projected, closed))
            }
        }

        for ((i, p) in shown.withIndex()) {
            val center = plane.origin + u * p.x + v * p.y
            if (kind == "dowel") {
                val radius = (diameter + clearance) / 2f
                for (h in floatArrayOf(-depth, 0f, depth)) {
                    val ring = (0 until 48).map { j ->
                        val a = j.toFloat() * 2f * PI.toFloat() / 48f
                        center + (u * cos(a) + v * sin(a)) * radius + plane.normal * h
                    }
                    addOutline(ring, i, true)
                }
                for (axis in listOf(u, -u, v, -v)) {
                    addOutline(
                        listOf(
                            center + axis * radius - plane.normal * depth,
                            center + axis * radius + plane.normal * depth,
                        ),
                        i,
                        false,
                    )
                }
            } else {
                val top = width / 2f
                val bottom = top + depth / tan(degToRad(flank))
                val length = plane.radius * 1.5f
                for (sign in floatArrayOf(-1f, 1f)) {
                    addOutline(
                        listOf(
                            center - across * top + along * (length * sign) + plane.normal * (depth / 2f),
                            center + across * top + along * (length * sign) + plane.normal * (depth / 2f),
                            center + across * bottom + along * (length * sign) - plane.normal * (depth / 2f),
                            center - across * bottom + along * (length * sign) - plane.normal * (depth / 2f),
                        ),
                        i,
                        true,
                    )
                }
                for (sign in floatArrayOf(-1f, 1f)) {
                    addOutline(
                        listOf(
                            center + across * (top * sign) - along * length + plane.normal * (depth / 2f),
                            center + across * (top * sign) + along * length + plane.normal * (depth / 2f),
                        ),
                        i,
                        false,
                    )
                    addOutline(
                        listOf(
                            center + across * (bottom * sign) - along * length - plane.normal * (depth / 2f),
                            center + across * (bottom * sign) + along * length - plane.normal * (depth / 2f),
                        ),
                        i,
                        false,
                    )
                }
            }

            val point = projection.project(center) ?: continue
            handles.add(ConnectorHandle(ConnectorHandle.Kind.CENTER, i, point, point, 0f, false))
            if (i != index || !interactive || !enabled) continue

            val clip = projection.matrix * Vec4(center.x, center.y, center.z, 1f)
            val unit = (projection.unproject(Pt(point.x + 1f, point.y), clip.z / clip.w) - center).length()
            if (!unit.isFinite() || unit <= 0.00001f) continue

            for ((j, axis) in listOf(u, v).withIndex()) {
                val length = unit * 96f
                var tip = projection.project(center + axis * length) ?: continue
                val fallback = dist2D(tip, point) < 35f
                if (fallback) {
                    val offsets = listOf(Pt(96f, 0f), Pt(0f, -96f), Pt(-96f, 0f), Pt(0f, 96f))
                    val other = projection.project(center + (if (j == 0) v else u) * length)
                    val existing = handles.filter { it.kind != ConnectorHandle.Kind.CENTER }.map { it.point } +
                        listOfNotNull(other)
                    tip = offsets
                        .map { Pt(point.x + it.x, point.y + it.y) }
                        .maxBy { cand -> existing.minOfOrNull { dist2D(cand, it) } ?: 96f }
                }
                handles.add(
                    ConnectorHandle(
                        if (j == 0) ConnectorHandle.Kind.U else ConnectorHandle.Kind.V,
                        i,
                        tip,
                        point,
                        length,
                        fallback,
                    ),
                )
            }
            if (kind == "dovetail") {
                var tip = projection.project(center + across * (unit * 140f))
                if (tip != null) {
                    val fallback = dist2D(tip, point) < 50f
                    if (fallback) tip = Pt(point.x - 100f, point.y - 100f)
                    handles.add(
                        ConnectorHandle(
                            ConnectorHandle.Kind.ROTATION,
                            i,
                            tip,
                            point,
                            unit * 140f,
                            fallback,
                        ),
                    )
                }
            }
        }

        val readout = activeDrag?.let { d ->
            val name = if (kind == "dowel") "Dowel ${d.handle.index + 1}" else "Dovetail"
            val suffix = if (kind == "dovetail") String.format(Locale.US, " · %.1f°", d.direction) else ""
            String.format(Locale.US, "%s  U %.2f · V %.2f mm%s", name, d.position.x, d.position.y, suffix)
        }
        return ConnectorDrawing(
            projection = projection,
            plane = plane,
            handles = handles,
            outlines = outlines,
            positions = shown,
            selected = index,
            interactive = enabled && interactive,
            readout = readout,
        )
    }

    fun begin(p: Pt, drawing: ConnectorDrawing): Boolean {
        if (drag != null || !enabled || !interactive) return false
        val h = drawing.hit(p) ?: return false
        if (h.index !in positions.indices) return false
        val uv = drawing.planePoint(p)
        val pos = positions[h.index]
        val angle = uv?.let { atan2(it.y - pos.y, it.x - pos.x) }
        drag = ConnectorDrag(
            drawing = drawing,
            handle = h,
            start = p,
            original = pos,
            startPlanePoint = uv,
            initialDirection = direction,
            position = pos,
            direction = direction,
            lastAngle = angle,
        )
        return true
    }

    fun update(p: Pt) {
        val d = drag ?: return
        if (d.committed) return
        val offset = Vec2(p.x - d.start.x, p.y - d.start.y)
        val vector = Vec2(d.handle.point.x - d.handle.anchor.x, d.handle.point.y - d.handle.anchor.y)
        val pixels = max(1f, vector.length())
        val axis = vector / pixels
        var pos = d.position
        var dir = d.direction
        var lastAngle = d.lastAngle
        val pi = PI.toFloat()

        when (d.handle.kind) {
            ConnectorHandle.Kind.CENTER -> {
                val startUv = d.startPlanePoint
                if (startUv != null) {
                    val uv = d.drawing.planePoint(p)
                    if (uv != null) pos = d.original + uv - startUv
                } else {
                    val (u, v) = cutBasis(d.drawing.plane.normal)
                    val center = d.drawing.plane.origin + u * d.original.x + v * d.original.y
                    val origin = d.drawing.projection.project(center)
                    if (origin != null) {
                        val axes = listOf(u, v).map { a ->
                            val pt = d.drawing.projection.project(center + a)
                            if (pt != null) Vec2(pt.x - origin.x, pt.y - origin.y) else Vec2.ZERO
                        }
                        val j = if (axes[0].lengthSq() >= axes[1].lengthSq()) 0 else 1
                        if (axes[j].lengthSq() > 0.0001f) {
                            pos = pos.with(j, d.original[j] + offset.dot(axes[j]) / axes[j].lengthSq())
                        }
                    }
                }
            }
            ConnectorHandle.Kind.U, ConnectorHandle.Kind.V -> {
                val j = if (d.handle.kind == ConnectorHandle.Kind.U) 0 else 1
                pos = pos.with(j, d.original[j] + offset.dot(axis) * d.handle.worldLength / pixels)
            }
            ConnectorHandle.Kind.ROTATION -> {
                val last = lastAngle
                if (last != null) {
                    val uv = d.drawing.planePoint(p)
                    if (uv != null) {
                        val angle = atan2(uv.y - d.original.y, uv.x - d.original.x)
                        var delta = angle - last
                        if (delta > pi) delta -= 2f * pi
                        if (delta < -pi) delta += 2f * pi
                        dir += radToDeg(delta)
                        lastAngle = angle
                    }
                } else {
                    dir = d.initialDirection + radToDeg(offset.dot(Vec2(-axis.y, axis.x)) / 100f)
                }
            }
        }
        pos = pos.clamp(-10000f, 10000f)
        dir = ((dir + 180f) % 360f).let { if (it < 0f) it + 360f else it } - 180f
        if (pos.x.isFinite() && pos.y.isFinite() && dir.isFinite()) {
            d.position = pos
            d.direction = dir
            d.lastAngle = lastAngle
        }
    }

    fun finish(): Pair<UUID, Map<String, Any>>? {
        val d = drag ?: return null
        if (d.committed) return null
        d.committed = true
        return d.token to mapOf(
            "id" to d.drawing.plane.id,
            "revision" to d.drawing.plane.revision,
            "version" to d.drawing.plane.version,
            "kind" to kind,
            "index" to d.handle.index,
            "position" to listOf(d.position.x.toDouble(), d.position.y.toDouble()),
            "direction" to d.direction.toDouble(),
        )
    }
}
