package de.appcreation.mobileslicer

import kotlin.math.abs
import kotlin.math.hypot

internal data class TouchPointer(val id: Int, val point: Pt)

internal class MultiTouchCameraGesture {
    private data class Frame(val ids: Set<Int>, val center: Pt, val span: Float, val painting: Boolean)

    var active = false
        private set
    private var previous: Frame? = null
    private var panAnchor: Vec3? = null

    fun reset() {
        active = false
        previous = null
        panAnchor = null
    }

    /** Keeps navigation in control until every pointer has been lifted. */
    fun update(scene: PlateScene, size: Size2D, pointers: List<TouchPointer>): Boolean {
        active = true
        if (pointers.size < 2) {
            previous = null
            panAnchor = null
            return false
        }
        val center = Pt(
            pointers.map { it.point.x }.average().toFloat(),
            pointers.map { it.point.y }.average().toFloat(),
        )
        val span = pointers.map { hypot(it.point.x - center.x, it.point.y - center.y) }
            .average().toFloat()
        if (!center.x.isFinite() || !center.y.isFinite() || !span.isFinite()) {
            previous = null
            panAnchor = null
            return false
        }
        val frame = Frame(pointers.map { it.id }.toSet(), center, span, scene.paintTool != "none")
        val before = previous
        previous = frame
        if (before == null || before.ids != frame.ids || before.painting != frame.painting) {
            // Rebase both translation and zoom whenever the active fingers change.
            panAnchor = if (frame.painting) null else scene.panAnchor(center, size)
            return false
        }

        // A coincident pair cannot give a meaningful relative scale. Ignore the
        // subpixel rounding noise introduced when coordinates cross the platform view.
        val factor = if (before.span >= 1f && span >= 1f && abs(span - before.span) > 0.001f) {
            span / before.span
        } else {
            1f
        }
        if (frame.painting) {
            // Painting reserves single-finger drags for the brush and two-finger drags for orbiting.
            val distance = scene.distance
            if (factor != 1f) scene.zoom(factor)
            if (before.center != center) {
                scene.orbit(center.x - before.center.x, center.y - before.center.y)
                return true
            }
            return distance != scene.distance
        }

        val zoomed = scene.zoomAtScale(before.center, size, factor)
        val panned = scene.pan(before.center, center, size, panAnchor)
        return zoomed || panned
    }
}
