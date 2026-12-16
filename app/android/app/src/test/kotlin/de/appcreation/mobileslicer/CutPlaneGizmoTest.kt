package de.appcreation.mobileslicer

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.abs

class CutPlaneGizmoTest {

    private fun validArgs(origin: List<Double> = listOf(1.0, 2.0, 3.0)) = mapOf(
        "id" to "p1", "revision" to 7, "version" to 2,
        "origin" to origin,
        "normal" to listOf(0.0, 0.0, 1.0),
        "radius" to 12f, "tool" to "rotate", "enabled" to true,
    )

    private fun projection() = GizmoProjection(
        Mat4.perspective(4f / 3f) * Mat4.lookAt(Vec3(0f, 0f, 100f), Vec3.ZERO),
        Size2D(800f, 600f),
    )

    private fun near(a: Float, b: Float, eps: Float = 1e-3f) = assertTrue("$a ≠ $b", abs(a - b) < eps)

    @Test
    fun configureParsesAndRemapsCoordinates() {
        val g = CutPlaneGizmo()
        g.configure(validArgs())
        val s = requireNotNull(g.state)
        assertEquals("p1", s.id)
        assertEquals(7, s.revision)
        assertEquals(2, s.version)
        near(s.origin.x, 1f)
        near(s.origin.y, 3.1f)
        near(s.origin.z, -2f)
        near(s.normal.x, 0f)
        near(s.normal.y, 1f)
        near(s.normal.z, 0f)
        assertEquals(GizmoTool.ROTATE, g.grips.tool)
        assertTrue(g.grips.enabled)
        g.configure(null)
        assertNull(g.state)
    }

    @Test
    fun configureRejectsInvalidPayloads() {
        val g = CutPlaneGizmo()
        g.configure(validArgs() + ("normal" to listOf(0.0, 0.0, 0.0)))
        assertNull(g.state)
        g.configure(validArgs() + ("radius" to 0f))
        assertNull(g.state)
        g.configure(validArgs() + ("origin" to listOf(1.0, 2.0)))
        assertNull(g.state)
        g.configure(validArgs() + ("origin" to listOf(Double.NaN, 0.0, 0.0)))
        assertNull(g.state)
        g.configure(validArgs() - "revision")
        assertNull(g.state)
    }

    @Test
    fun messageRoundTripsIntoOriginalCoordinateSystem() {
        val g = CutPlaneGizmo()
        g.configure(validArgs())
        val msg = requireNotNull(g.message())
        val origin = requireNotNull(msg["origin"] as? List<*>)
        val normal = requireNotNull(msg["normal"] as? List<*>)
        assertEquals(3, origin.size)
        near((origin[0] as Number).toFloat(), 1f)
        near((origin[1] as Number).toFloat(), 2f)
        near((origin[2] as Number).toFloat(), 3f)
        near((normal[0] as Number).toFloat(), 0f)
        near((normal[1] as Number).toFloat(), 0f)
        near((normal[2] as Number).toFloat(), 1f)
        g.configure(mapOf("id" to "x"))
        assertNull(g.message())
    }

    @Test
    fun rotateLayoutShowsExactlyTwoHandlesWithFullRings() {
        val g = CutPlaneGizmo()
        g.configure(validArgs(origin = listOf(0.0, 0.0, 0.0)))
        val drawing = requireNotNull(g.layout(projection()))
        val grip = requireNotNull(drawing.grips)
        assertEquals(GizmoTool.ROTATE, grip.tool)
        assertEquals(listOf(0, 1), grip.handles.map { it.axis }.sorted())
        for (ring in grip.handles) {
            assertTrue(ring.points.size > 2)
            near(ring.points.first().x, ring.points.last().x)
            near(ring.points.first().y, ring.points.last().y)
        }
        assertEquals(4, drawing.points.size)
        assertTrue(drawing.points.all { it.x in 0f..800f && it.y in 0f..600f })
    }

    @Test
    fun moveDragPositiveXThenCancelReverts() {
        val g = CutPlaneGizmo()
        g.configure(validArgs(origin = listOf(0.0, 0.0, 0.0)) + ("tool" to "move"))
        val base = requireNotNull(g.state)
        val grip = requireNotNull(requireNotNull(g.layout(projection())).grips)
        assertEquals(GizmoTool.MOVE, grip.tool)
        assertEquals(3, grip.handles.size)
        val xHandle = requireNotNull(grip.handles.firstOrNull { it.axis == 0 })
        // World +X projects to screen right, so the tip is right of the origin.
        assertTrue(xHandle.tip.x > grip.origin.x)
        assertTrue(g.grips.begin(xHandle.tip, grip))
        val drag = requireNotNull(g.grips.drag)
        assertEquals(0f, drag.amount, 1e-6f)
        g.grips.update(Pt(xHandle.tip.x + 50f, xHandle.tip.y))
        val preview = requireNotNull(g.preview)
        assertTrue("amount ${drag.amount}", drag.amount > 0f)
        assertTrue(preview.origin.x > base.origin.x)
        // Cancel clears the active drag; message/preview remain available but unshifted.
        g.cancel()
        assertNull(g.grips.drag)
        val reverted = requireNotNull(g.preview)
        near(reverted.origin.x, base.origin.x, 1e-4f)
    }
}
