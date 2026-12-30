package de.appcreation.mobileslicer

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class MultiTouchCameraGestureTest {
    private val size = Size2D(968f, 593f)
    private val aspect = size.width / size.height

    private fun scene() = PlateScene().apply {
        update(mapOf("plateCount" to 2, "selected" to "part", "selectedIds" to listOf("part")), replaceMesh = true)
        viewportAspect = aspect
        modelHeight = 46f
        yaw = 0.81f
        pitch = 0.47f
        distance = 960f
    }

    private fun projection(scene: PlateScene) = GizmoProjection(scene.computeProjectionView(aspect), size)

    private fun fingers(center: Pt, halfSpan: Float = 50f) = listOf(
        TouchPointer(1, Pt(center.x - halfSpan, center.y)),
        TouchPointer(4, Pt(center.x + halfSpan, center.y)),
    )

    private fun assertPoint(expected: Pt, actual: Pt) {
        assertEquals(expected.x, actual.x, 0.1f)
        assertEquals(expected.y, actual.y, 0.1f)
    }

    @Test
    fun constantSpanDragMovesTheGrabbedPlateAcrossBothAxes() {
        val scene = scene()
        val gesture = MultiTouchCameraGesture()
        val plateCenter = scene.plateCenterOffset(1)
        val point = Vec3(plateCenter.x, 0f, plateCenter.y)
        val center = projection(scene).project(point)!!
        val moved = Pt(center.x + 98f, center.y - 72f)
        val yaw = scene.yaw
        val pitch = scene.pitch

        assertFalse(gesture.update(scene, size, fingers(center)))
        assertTrue(gesture.update(scene, size, fingers(moved)))
        assertPoint(moved, projection(scene).project(point)!!)
        assertEquals(960f, scene.distance, 0f)
        assertEquals(yaw, scene.yaw, 0f)
        assertEquals(pitch, scene.pitch, 0f)
        assertEquals(0, scene.activePlate)
        assertEquals("part", scene.selected)
        assertEquals(setOf("part"), scene.selectedIds)
        assertNull(scene.move)
        assertNull(scene.paintStroke)
    }

    @Test
    fun translationIgnoresSubpixelSpanRoundingThroughThePlatformView() {
        val scene = scene()
        val gesture = MultiTouchCameraGesture()
        gesture.update(scene, size, fingers(Pt(420f, 290f)))
        assertTrue(gesture.update(scene, size, fingers(Pt(475f, 280f), halfSpan = 50.0001f)))
        assertEquals(960f, scene.distance, 0f)
    }

    @Test
    fun simultaneousDragAndPinchKeepTheGrabbedPointAtTheMovingCentroid() {
        val scene = scene()
        val gesture = MultiTouchCameraGesture()
        val plateCenter = scene.plateCenterOffset(0)
        val point = Vec3(plateCenter.x, 0f, plateCenter.y)
        val start = projection(scene).project(point)!!
        val moved = Pt(start.x + 92f, start.y + 51f)
        gesture.update(scene, size, fingers(start))

        assertTrue(gesture.update(scene, size, fingers(moved, halfSpan = 80f)))
        assertEquals(600f, scene.distance, 0.001f)
        assertPoint(moved, projection(scene).project(point)!!)

        assertTrue(gesture.update(scene, size, fingers(start)))
        assertEquals(960f, scene.distance, 0.001f)
        assertPoint(start, projection(scene).project(point)!!)
    }

    @Test
    fun navigationOverSelectedMeshKeepsItsTransformAndSelection() {
        val scene = scene().apply {
            update(
                mapOf(
                    "plateCount" to 1,
                    "vertices" to floatArrayOf(-67f, -55f, 85f, 77f, -55f, 85f, 5f, 65f, 85f),
                    "objects" to listOf(mapOf("id" to "part", "start" to 0, "count" to 3)),
                    "selected" to "part",
                    "selectedIds" to listOf("part"),
                    "revision" to 3,
                ),
                replaceMesh = true,
            )
        }
        val gesture = MultiTouchCameraGesture()
        val point = Vec3(20f, 85.1f, 20f)
        val center = projection(scene).project(point)!!
        val moved = Pt(center.x + 98f, center.y - 72f)
        val transform = scene.modelMatrix("part").m.clone()
        assertEquals("part", scene.pick(center, size)?.id)
        gesture.update(scene, size, fingers(center))

        assertTrue(gesture.update(scene, size, fingers(moved, halfSpan = 65f)))
        assertPoint(moved, projection(scene).project(point)!!)
        assertEquals("part", scene.pick(moved, size)?.id)
        assertEquals("part", scene.selected)
        assertEquals(setOf("part"), scene.selectedIds)
        assertEquals(3, scene.revision)
        assertArrayEquals(transform, scene.modelMatrix("part").m, 0f)
        assertNull(scene.move)
        assertNull(scene.paintStroke)
    }

    @Test
    fun pointerReorderingAndReplacementDoNotJumpTheCamera() {
        val scene = scene()
        val gesture = MultiTouchCameraGesture()
        val start = fingers(Pt(420f, 300f))
        assertFalse(gesture.update(scene, size, start))
        val before = projection(scene).matrix.m

        assertFalse(gesture.update(scene, size, start.reversed()))
        assertFalse(gesture.update(scene, size, start + TouchPointer(7, Pt(150f, 100f))))
        assertFalse(gesture.update(scene, size, listOf(start[1], TouchPointer(7, Pt(150f, 100f)))))
        assertFalse(gesture.update(scene, size, listOf(start[1])))
        assertTrue(gesture.active)
        assertFalse(gesture.update(scene, size, listOf(TouchPointer(4, Pt(650f, 250f)))))
        assertFalse(gesture.update(scene, size, listOf(TouchPointer(4, Pt(650f, 250f)), TouchPointer(3, Pt(450f, 250f)))))
        assertArrayEquals(before, projection(scene).matrix.m, 0f)

        assertTrue(gesture.update(scene, size, listOf(TouchPointer(4, Pt(670f, 260f)), TouchPointer(3, Pt(470f, 260f)))))
        assertEquals(960f, scene.distance, 0f)
        gesture.reset()
        assertFalse(gesture.active)
        val afterReset = projection(scene).matrix.m
        assertFalse(gesture.update(scene, size, start))
        assertArrayEquals(afterReset, projection(scene).matrix.m, 0f)
    }

    @Test
    fun stationaryCentroidPinchKeepsAnOffCenterPlatePointFixed() {
        val scene = scene()
        val gesture = MultiTouchCameraGesture()
        val point = Vec3(215f, 0f, -72f)
        val center = projection(scene).project(point)!!
        gesture.update(scene, size, fingers(center))

        assertTrue(gesture.update(scene, size, fingers(center, halfSpan = 75f)))
        assertPoint(center, projection(scene).project(point)!!)
        assertEquals(640f, scene.distance, 0.001f)
    }

    @Test
    fun paintModeRetainsTwoFingerOrbitAndPinch() {
        val scene = scene().apply { paintTool = "support" }
        val gesture = MultiTouchCameraGesture()
        val start = Pt(430f, 270f)
        val yaw = scene.yaw
        val pitch = scene.pitch
        gesture.update(scene, size, fingers(start))

        assertTrue(gesture.update(scene, size, fingers(Pt(start.x + 20f, start.y - 15f), halfSpan = 80f)))
        assertEquals(yaw - 20f * 0.008f, scene.yaw, 0.0001f)
        assertEquals(pitch - 15f * 0.008f, scene.pitch, 0.0001f)
        assertEquals(600f, scene.distance, 0.001f)
        assertNull(scene.paintStroke)
    }
}
