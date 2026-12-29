package de.appcreation.mobileslicer

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test

class PlateSceneNavigationTest {
    private val size = Size2D(968f, 593f)
    private val aspect = size.width / size.height

    private fun scene(distance: Float = 640f) = PlateScene().apply {
        viewportAspect = aspect
        modelHeight = 46f
        yaw = 0.81f
        pitch = 0.47f
        this.distance = distance
    }

    private fun projection(scene: PlateScene) =
        GizmoProjection(scene.computeProjectionView(aspect), size)

    private fun assertScreenPoint(expected: Pt, actual: Pt?, tolerance: Float = 0.08f) {
        assertNotNull("Expected a visible projected point at $expected", actual)
        assertEquals("screen x", expected.x, actual!!.x, tolerance)
        assertEquals("screen y", expected.y, actual.y, tolerance)
    }

    @Test
    fun middleDragTranslatesBothScreenAxesWithoutOrbiting() {
        val scene = scene()
        val pointAtTargetDepth = Vec3(0f, 23f, 0f)
        val start = projection(scene).project(pointAtTargetDepth)!!
        val end = Pt(start.x + 123f, start.y - 66f)
        val yaw = scene.yaw
        val pitch = scene.pitch
        val distance = scene.distance

        assertTrue(scene.pan(start, end, size))
        assertScreenPoint(end, projection(scene).project(pointAtTargetDepth))
        assertEquals(yaw, scene.yaw, 0f)
        assertEquals(pitch, scene.pitch, 0f)
        assertEquals(distance, scene.distance, 0f)
    }

    @Test
    fun middleDragKeepsTheGrabbedMeshPointAttachedToThePointer() {
        val scene = scene().apply {
            update(
                mapOf(
                    "vertices" to floatArrayOf(-67f, -55f, 85f, 77f, -55f, 85f, 5f, 65f, 85f),
                    "objects" to listOf(mapOf("id" to "part", "start" to 0, "count" to 3)),
                    "selected" to "part",
                ),
                replaceMesh = true,
            )
        }
        val pointOnPart = Vec3(20f, 85.1f, 20f)
        val start = projection(scene).project(pointOnPart)!!
        val end = Pt(start.x + 123f, start.y - 66f)
        val anchor = scene.panAnchor(start, size)
        assertNotNull(anchor)
        assertEquals(pointOnPart.y, anchor!!.y, 0.02f)

        assertTrue(scene.pan(start, end, size, anchor))
        assertScreenPoint(end, projection(scene).project(pointOnPart))
        assertEquals("part", scene.pick(end, size)?.id)
        assertEquals("part", scene.selected)
    }

    @Test
    fun wheelKeepsAnOffCenterPointOnAnObliqueBuildPlateUnderThePointer() {
        val scene = scene()
        val pointOnPlate = Vec3(79f, 0.06f, -117f)
        val before = projection(scene)
        val anchor = before.project(pointOnPlate)!!
        val center = before.project(Vec3(0f, 23f, 0f))!!
        assertTrue(dist2D(center, anchor) > 100f)

        assertTrue(scene.zoomAt(anchor, size, 1f))
        val zoomed = projection(scene)
        assertTrue(scene.distance < 640f)
        assertScreenPoint(anchor, zoomed.project(pointOnPlate))
        assertTrue(dist2D(anchor, zoomed.project(Vec3(0f, 23f, 0f))!!) > dist2D(anchor, center))

        assertTrue(scene.zoomAt(anchor, size, -1f))
        assertEquals(640f, scene.distance, 0.01f)
        assertScreenPoint(anchor, projection(scene).project(pointOnPlate))
        assertScreenPoint(center, projection(scene).project(Vec3(0f, 23f, 0f)))
    }

    @Test
    fun closeZoomPreservesOffCenterPointsAtDifferentDepths() {
        val scene = scene(distance = 53f)
        val anchor = Pt(size.width * 0.88f, size.height * 0.17f)
        val before = projection(scene)
        val nearer = before.unproject(anchor, 0.90f)
        val farther = before.unproject(anchor, 0.96f)
        assertTrue((farther - nearer).length() > 25f)

        assertTrue(scene.zoomAt(anchor, size, 1f))
        val zoomed = projection(scene)
        assertScreenPoint(anchor, zoomed.project(nearer))
        assertScreenPoint(anchor, zoomed.project(farther))
    }

    @Test
    fun rapidMixedEventsUseTheCurrentCameraBeforeAnotherFrameRenders() {
        val rapid = scene()
        val renderedBetweenEvents = scene()
        val firstPointer = Pt(72f, 155f)
        val secondPointer = Pt(790f, 430f)
        val startDrag = Pt(280f, 164f)
        val endDrag = Pt(328f, 149f)
        projection(rapid)
        projection(renderedBetweenEvents)

        for (camera in listOf(rapid, renderedBetweenEvents)) {
            repeat(8) {
                assertTrue(camera.zoomAt(firstPointer, size, 0.75f))
                if (camera === renderedBetweenEvents) projection(camera)
                assertTrue(camera.pan(startDrag, endDrag, size))
                if (camera === renderedBetweenEvents) projection(camera)
                assertTrue(camera.zoomAt(secondPointer, size, -1f))
                if (camera === renderedBetweenEvents) projection(camera)
            }
        }

        val rapidProjection = projection(rapid)
        val renderedProjection = projection(renderedBetweenEvents)
        assertEquals(renderedBetweenEvents.distance, rapid.distance, 0.001f)
        for (point in listOf(Vec3.ZERO, Vec3(68f, 34f, -94f), Vec3(-83f, 43f, 37f))) {
            assertScreenPoint(renderedProjection.project(point)!!, rapidProjection.project(point))
        }
    }

    @Test
    fun scrollAtDistanceLimitsKeepsThePointerAnchorAndStopsMoving() {
        for ((distance, steps, limit) in listOf(
            Triple(45f, 3f, 35f),
            Triple(2600f, -3f, 2800f),
        )) {
            val scene = scene(distance)
            val anchor = Pt(size.width * 0.21f, size.height * 0.67f)
            val point = projection(scene).unproject(anchor, if (steps > 0) 0.95f else 0.99f)

            assertTrue(scene.zoomAt(anchor, size, steps))
            assertEquals(limit, scene.distance, 0.001f)
            val clamped = projection(scene)
            assertScreenPoint(anchor, clamped.project(point))
            repeat(6) { assertFalse(scene.zoomAt(Pt(700f, 180f), size, steps)) }
            assertArrayEquals(clamped.matrix.m, projection(scene).matrix.m, 0f)
        }
    }

    @Test
    fun invalidPointerInputLeavesTheCameraIntactAndResetClearsNavigation() {
        val scene = scene()
        scene.resetCamera()
        val initial = projection(scene).matrix
        val start = Pt(100f, 200f)
        val end = Pt(170f, 270f)
        val emptySize = Size2D(0f, size.height)

        assertFalse(scene.pan(start, end, emptySize))
        assertFalse(scene.pan(start, Pt(Float.NaN, 270f), size))
        assertFalse(scene.pan(start, start, size))
        assertFalse(scene.zoomAt(start, emptySize, 1f))
        assertFalse(scene.zoomAt(Pt(100f, Float.POSITIVE_INFINITY), size, 1f))
        assertFalse(scene.zoomAt(start, size, Float.NaN))
        assertFalse(scene.zoomAt(start, size, 0f))
        assertArrayEquals(initial.m, projection(scene).matrix.m, 0f)

        assertTrue(scene.pan(start, end, size))
        assertTrue(scene.zoomAt(start, size, 2f))
        scene.resetCamera()
        assertArrayEquals(initial.m, projection(scene).matrix.m, 0f)
    }
}
