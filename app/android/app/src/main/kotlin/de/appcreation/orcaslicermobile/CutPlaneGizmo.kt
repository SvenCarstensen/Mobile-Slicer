package de.appcreation.orcaslicermobile

import kotlin.math.abs

data class CutPlaneState(
    val id: String,
    val revision: Int,
    val version: Int,
    var origin: Vec3,
    var normal: Vec3,
    val radius: Float,
)

data class CutPlaneDrawing(
    val points: List<Pt>,
    val grips: GizmoLayout?,
    val connectors: ConnectorDrawing? = null,
) {
    fun hit(p: Pt): Boolean = grips?.hit(p) != null || connectors?.hit(p) != null
}

/**
 * Owns only a temporary plane, never an object transform or mesh buffer.
 * Mirrors iOS CutPlaneGizmo.swift.
 */
class CutPlaneGizmo {
    var state: CutPlaneState? = null
    val grips = TransformGizmo()
    val connectors = CutConnectorGizmo()

    fun configure(args: Any?) {
        cancel()
        val map = args as? Map<*, *>
        connectors.configure(map ?: emptyMap<String, Any?>())
        if (map == null) {
            state = null
            return
        }
        val id = map["id"] as? String
        val revision = (map["revision"] as? Number)?.toInt()
        val version = (map["version"] as? Number)?.toInt()
        val pList = (map["origin"] as? List<*>)?.mapNotNull { (it as? Number)?.toFloat() }
        val nList = (map["normal"] as? List<*>)?.mapNotNull { (it as? Number)?.toFloat() }
        val radius = (map["radius"] as? Number)?.toFloat()
        if (id == null || revision == null || version == null ||
            pList == null || pList.size != 3 || nList == null || nList.size != 3 || radius == null ||
            !(pList + nList + radius).all { it.isFinite() && abs(it) <= 100000f }
        ) {
            state = null
            return
        }
        val normal = Vec3(nList[0], nList[2], -nList[1])
        if (normal.length() <= 0.000001f || radius <= 0f) {
            state = null
            return
        }
        state = CutPlaneState(
            id = id,
            revision = revision,
            version = version,
            origin = Vec3(pList[0], pList[2] + 0.1f, -pList[1]),
            normal = normal.normalized(),
            radius = radius,
        )
        grips.enabled = map["enabled"] as? Boolean ?: false
        grips.tool = if (map["tool"] as? String == "rotate") GizmoTool.ROTATE else GizmoTool.MOVE
    }

    fun cancel() {
        grips.cancel()
        connectors.cancel()
    }

    val preview: CutPlaneState?
        get() {
            val base = state ?: return null
            val d = grips.drag ?: return base
            val p = (d.preview * Vec4(base.origin.x, base.origin.y, base.origin.z, 1f)).xyz()
            val n = (d.preview * Vec4(base.normal.x, base.normal.y, base.normal.z, 0f)).xyz().normalized()
            return base.copy(origin = p, normal = n)
        }

    fun layout(projection: GizmoProjection): CutPlaneDrawing? {
        val plane = state ?: return null
        val shown = preview ?: return null
        val target = GizmoTarget(
            id = plane.id,
            revision = plane.revision,
            pivot = plane.origin,
            orientation = Mat3.IDENTITY,
        )
        var layout = if (connectors.interactive) null else grips.layout(target, projection)
        if (layout != null && layout.tool == GizmoTool.ROTATE) {
            // X and Y already provide both degrees of freedom of a plane normal.
            layout = layout.copy(handles = layout.handles.filter { it.axis != 2 })
        }
        val (axisU, axisV) = cutBasis(shown.normal)
        val u = axisU * shown.radius
        val v = axisV * shown.radius
        val corners = listOf(
            shown.origin - u - v,
            shown.origin + u - v,
            shown.origin + u + v,
            shown.origin - u + v,
        ).mapNotNull { projection.project(it) }
        return CutPlaneDrawing(
            points = if (corners.size == 4) corners else emptyList(),
            grips = layout,
            connectors = connectors.layout(shown, projection),
        )
    }

    fun message(): Map<String, Any>? {
        val plane = preview ?: return null
        return mapOf(
            "id" to plane.id,
            "revision" to plane.revision,
            "version" to plane.version,
            "origin" to listOf(plane.origin.x.toDouble(), (-plane.origin.z).toDouble(), (plane.origin.y - 0.1f).toDouble()),
            "normal" to listOf(plane.normal.x.toDouble(), (-plane.normal.z).toDouble(), plane.normal.y.toDouble()),
        )
    }
}
