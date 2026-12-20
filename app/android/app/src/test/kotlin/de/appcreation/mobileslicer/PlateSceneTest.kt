package de.appcreation.mobileslicer

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import java.nio.ByteBuffer
import java.nio.ByteOrder
import org.junit.Test
import kotlin.math.abs

/**
 * JVM unit tests mirroring iOS RunnerTests.swift:
 * bed polygon triangulation & hit testing, ray picking, object movement,
 * transform gizmos, cut plane gizmos, dowel & dovetail connectors, painting, and labels.
 */
class PlateSceneTest {

    private fun orthoProjection(): Mat4 = Mat4.columns(
        Vec4(0.01f, 0f, 0f, 0f),
        Vec4(0f, 0f, -0.01f, 0f),
        Vec4(0f, -0.01f, 0f, 0f),
        Vec4(0f, 0f, 0.5f, 1f),
    )

    private fun createScene(): PlateScene {
        val vertices = floatArrayOf(
            -10f, -10f, 10f, 10f, -10f, 10f, 10f, 10f, 10f,
            -10f, -10f, 10f, 10f, 10f, 10f, -10f, 10f, 10f,
        )
        val args = mapOf(
            "vertices" to vertices,
            "objects" to listOf(
                mapOf(
                    "id" to "part",
                    "name" to "Deckel.stl",
                    "start" to 0,
                    "count" to 6,
                    "pivot" to listOf(0.0, 0.0, 10.0),
                    "rotation" to listOf(0.0, 0.0, 0.0),
                    "bounds" to listOf(-10.0, -10.0, 10.0, 10.0, 10.0, 10.0),
                ),
            ),
            "revision" to 17,
            "movementEnabled" to true,
            "scale" to 1.0,
            "rotation" to 0.0,
        )
        return PlateScene().apply {
            update(args, replaceMesh = true)
            gizmo.enabled = true
            lastProjection = orthoProjection()
        }
    }

    @Test
    fun maximumSizeMeshRetainsItsLastFacetForPickingAndPainting() {
        val faceCount = PlateScene.MAX_MESH_TRIANGLES
        val positions = FloatArray(faceCount * PlateScene.MESH_POSITION_FLOATS_PER_FACE)
        val lastFace = floatArrayOf(-10f, -10f, 10f, 10f, -10f, 10f, 10f, 10f, 10f)
        lastFace.copyInto(positions, positions.size - lastFace.size)
        val scene = PlateScene().apply {
            update(
                mapOf(
                    "vertices" to positions,
                    "objects" to listOf(
                        mapOf("id" to "overflow", "start" to 3, "count" to Int.MAX_VALUE - 1),
                        mapOf("id" to "misaligned", "start" to 1, "count" to 3),
                        mapOf("id" to "dense", "start" to 0, "count" to faceCount * 3),
                    ),
                    "paintTool" to "support",
                ),
                replaceMesh = true,
            )
            lastProjection = orthoProjection()
        }
        val point = Pt(520f, 500f)
        val size = Size2D(1000f, 1000f)
        assertEquals(2_097_150, PlateScene.MAX_MESH_TRIANGLES)
        assertEquals(faceCount * 3, scene.meshCount)
        assertEquals(positions.size, scene.meshPositions.limit())
        assertFalse(scene.hasMeshTints)
        assertEquals(faceCount - 1, scene.pick(point, size)?.facet)
        assertEquals("dense", scene.pick(point, size)?.id)
        scene.beginPaint(point, size)
        assertEquals(setOf(faceCount - 1), scene.paintStroke?.faces)
        assertEquals(1f, scene.meshTints.last(), 0f)
        scene.cancelPaint()
        assertFalse(scene.hasMeshTints)
    }

    @Test
    fun oversizedAndNonFiniteMeshPayloadsAreRejected() {
        val scene = createScene()
        val oversized = ByteArray((PlateScene.MAX_MESH_TRIANGLES + 1) * 9 * Float.SIZE_BYTES)
        scene.update(mapOf("vertices" to oversized), replaceMesh = true)
        assertEquals(0, scene.meshCount)
        val packed = ByteBuffer.allocate(9 * Float.SIZE_BYTES).order(ByteOrder.LITTLE_ENDIAN)
        packed.asFloatBuffer().put(8, 1f)
        scene.update(mapOf("vertices" to packed.array()), replaceMesh = true)
        assertEquals(3, scene.meshCount)
        assertEquals(1f, scene.modelHeight, 0f)
        packed.asFloatBuffer().put(8, Float.NaN)
        scene.update(mapOf("vertices" to packed.array()), replaceMesh = true)
        assertEquals(0, scene.meshCount)
    }

    private fun bedArea(scene: PlateScene): Float {
        var area = 0f
        val v = scene.bedVertices
        var i = 0
        while (i + 2 < scene.bedCount) {
            val a = i * PlateScene.FLOATS_PER_VERTEX
            val b = (i + 1) * PlateScene.FLOATS_PER_VERTEX
            val c = (i + 2) * PlateScene.FLOATS_PER_VERTEX
            val ax = v[a]; val az = v[a + 2]
            val bx = v[b]; val bz = v[b + 2]
            val cx = v[c]; val cz = v[c + 2]
            area += abs((bx - ax) * (cz - az) - (cx - ax) * (bz - az)) / 2f
            i += 3
        }
        return area
    }

    @Test
    fun orcaBedPolygonsClipRenderingAndHitTesting() {
        val scene = createScene()
        val size = Size2D(1000f, 1000f)

        // Diamond bed polygon (200x200 bounding square -> area = 20000)
        scene.update(
            mapOf(
                "bed" to 200,
                "depth" to 200,
                "bedShape" to listOf(listOf(100, 0), listOf(200, 100), listOf(100, 200), listOf(0, 100)),
            ),
            replaceMesh = false,
        )
        assertEquals(20000f, bedArea(scene), 0.1f)
        assertTrue(scene.isOnBed(Pt(500f, 500f), size))
        assertFalse(scene.isOnBed(Pt(50f, 50f), size))
        for (i in 0 until scene.gridCount) {
            val off = i * PlateScene.FLOATS_PER_VERTEX
            assertTrue(abs(scene.gridVertices[off]) + abs(scene.gridVertices[off + 2]) <= 100.01f)
        }

        // Concave U-shaped bed polygon (100x100 minus 20x60 notch = 8800)
        scene.update(
            mapOf(
                "bed" to 100,
                "depth" to 100,
                "bedShape" to listOf(
                    listOf(0, 0), listOf(100, 0), listOf(100, 100), listOf(60, 100),
                    listOf(60, 40), listOf(40, 40), listOf(40, 100), listOf(0, 100),
                ),
            ),
            replaceMesh = false,
        )
        assertEquals(8800f, bedArea(scene), 0.1f)
        assertFalse(scene.isOnBed(Pt(500f, 500f), size))
        assertTrue(scene.isOnBed(Pt(350f, 500f), size))
    }

    @Test
    fun rayPickAndHorizontalMoveFollowsGrabPoint() {
        val scene = createScene()
        val size = Size2D(1000f, 1000f)

        val hit = scene.pick(Pt(500f, 500f), size)
        assertNotNull(hit)
        assertEquals("part", hit!!.id)

        val movedId = scene.beginMove(Pt(500f, 500f), size)
        assertEquals("part", movedId)
        // Moving +50 px right in 1000px orthographic view spanning 200mm = +10mm in X
        scene.updateMove(Pt(550f, 500f), size)
        assertNotNull(scene.move)
        assertEquals(10f, scene.move!!.offset.x, 0.05f)
        assertEquals(0f, scene.move!!.offset.y, 0.001f)
        assertEquals(0f, scene.move!!.offset.z, 0.05f)
    }

    @Test
    fun transformGizmoMoveAndUniformScale() {
        val scene = createScene()
        val size = Size2D(1000f, 1000f)
        scene.selected = "part"
        scene.selectedIds = setOf("part")
        scene.gizmo.tool = GizmoTool.MOVE

        val layout = scene.gizmoLayout(size)
        assertNotNull(layout)
        val xHandle = layout!!.handles.first { it.axis == 0 }
        assertTrue(scene.gizmo.begin(xHandle.tip, layout))
        scene.gizmo.update(Pt(xHandle.tip.x + 50f, xHandle.tip.y))
        val finished = scene.gizmo.finish()
        assertNotNull(finished)
        assertEquals(10.0, finished!!.delta[0], 0.1)
        assertEquals(0.0, finished.delta[1], 0.001)
        assertEquals(0.0, finished.delta[2], 0.001)

        // Uniform scale handle at origin (axis == -1)
        scene.gizmo.tool = GizmoTool.SCALE
        val scaleLayout = scene.gizmoLayout(size)
        assertNotNull(scaleLayout)
        val uniform = scaleLayout!!.handles.first { it.axis == -1 }
        assertTrue(scene.gizmo.begin(uniform.tip, scaleLayout))
        scene.gizmo.update(Pt(uniform.tip.x + 70f, uniform.tip.y - 70f))
        val scaleFinished = scene.gizmo.finish()
        assertNotNull(scaleFinished)
        assertTrue(scaleFinished!!.delta[0] > 2.0)
        assertEquals(scaleFinished.delta[0], scaleFinished.delta[1], 0.0001)
        assertEquals(scaleFinished.delta[0], scaleFinished.delta[2], 0.0001)
    }

    @Test
    fun cutPlaneAndDowelPinDragOnTiltedPlane() {
        val scene = createScene()
        val size = Size2D(1000f, 1000f)

        scene.cutPlane.configure(
            mapOf(
                "id" to "part",
                "revision" to 17,
                "version" to 3,
                "origin" to listOf(0.0, 0.0, 10.0),
                "normal" to listOf(0.3, 0.2, 1.0),
                "radius" to 25.0,
                "tool" to "connector",
                "enabled" to true,
                "selectedConnector" to 0,
                "connectors" to mapOf(
                    "connectorType" to "dowel",
                    "connectorPositions" to listOf(listOf(-8.0, 2.0), listOf(9.0, -3.0)),
                ),
            ),
        )
        val drawing = scene.cutPlaneLayout(size)?.connectors
        assertNotNull(drawing)
        val h1 = drawing!!.handles.first { it.kind == ConnectorHandle.Kind.CENTER && it.index == 1 }
        assertEquals(1, drawing.hit(Pt(h1.point.x + 18f, h1.point.y))?.index)

        val (u, v) = cutBasis(drawing.plane.normal)
        val endPt = drawing.projection.project(drawing.plane.origin + u * 11f + v * 0f)
        assertNotNull(endPt)

        assertTrue(scene.cutPlane.connectors.begin(h1.point, drawing))
        scene.cutPlane.connectors.update(endPt!!)
        val preview = scene.cutPlaneLayout(size)?.connectors
        assertNotNull(preview)
        assertEquals(-8f, preview!!.positions[0].x, 0.001f)
        assertEquals(2f, preview.positions[0].y, 0.001f)
        assertEquals(11f, preview.positions[1].x, 0.01f)
        assertEquals(0f, preview.positions[1].y, 0.01f)
        assertEquals(1, preview.selected)

        val finished = scene.cutPlane.connectors.finish()
        assertNotNull(finished)
        assertEquals("dowel", finished!!.second["kind"])
        assertEquals(1, finished.second["index"])
    }

    @Test
    fun facePaintingUpdatesTintAndCancelRestores() {
        val scene = createScene()
        val size = Size2D(1000f, 1000f)
        scene.configurePainting(mapOf("paintTool" to "support", "paintValue" to 1, "brushRadius" to 5.0))
        scene.beginPaint(Pt(500f, 500f), size)
        assertNotNull(scene.paintStroke)
        assertTrue(scene.paintStroke!!.faces.isNotEmpty())
        val tintedFace = scene.paintStroke!!.faces.first()
        val alphaIdx = tintedFace * PlateScene.MESH_TINT_FLOATS_PER_FACE + 3
        assertEquals(1f, scene.meshTints[alphaIdx], 0.001f)

        scene.cancelPaint()
        assertNull(scene.paintStroke)
        assertEquals(0f, scene.meshTints[alphaIdx], 0.001f)
    }

    @Test
    fun regionPaintingKeepsOneSeedAndPackedTintsPreserveGeometry() {
        val scene = createScene()
        val size = Size2D(1000f, 1000f)
        scene.configurePainting(mapOf(
            "paintTool" to "support", "paintValue" to 1,
            "paintSelection" to "smartFill", "paintConfiguration" to 6,
        ))
        assertTrue(scene.beginPaint(Pt(500f, 500f), size))
        val stroke = scene.paintStroke!!
        assertNotNull(stroke.seed)
        assertEquals(6, stroke.configuration)
        scene.continuePaint(Pt(490f, 510f), size)
        assertTrue(stroke.faces.isEmpty())
        val positions = scene.meshPositions
        val facet = stroke.seed!!
        scene.updatePaintAnnotations(mapOf(
            "revision" to 18,
            "objects" to listOf(mapOf(
                "id" to stroke.id, "paint" to mapOf("support" to intArrayOf((facet shl 5) or 1)),
            )),
        ))
        assertEquals(18, scene.revision)
        assertTrue(positions === scene.meshPositions)
        assertNull(scene.paintStroke)
        assertEquals(1f, scene.meshTints[facet * PlateScene.MESH_TINT_FLOATS_PER_FACE + 3], 0.001f)
    }

    @Test
    fun projectedLabelsIncludeSelectedObject() {
        val scene = createScene()
        scene.showLabels = true
        scene.selected = "part"
        val labels = scene.projectedLabels(Size2D(1000f, 1000f))
        assertEquals(1, labels.size)
        assertEquals("Deckel.stl", labels[0].name)
        assertTrue(labels[0].selected)
        assertEquals(500f, labels[0].point.x, 0.1f)
        assertEquals(500f, labels[0].point.y, 0.1f)
    }

    @Test
    fun bedRendersOuterBorderWithoutInteriorGridAndPicksAdjacentPlates() {
        val scene = PlateScene()
        // Default 4-corner bed should have only the 4 outer border segments (8 vertices), no 10 mm grid.
        assertEquals(8, scene.gridCount)

        // Wide orthographic top-down projection spanning [-500..500] in X and Z.
        scene.lastProjection = Mat4.columns(
            Vec4(0.002f, 0f, 0f, 0f),
            Vec4(0f, 0f, -0.002f, 0f),
            Vec4(0f, -0.002f, 0f, 0f),
            Vec4(0f, 0f, 0.5f, 1f),
        )
        val stepX = 200f * 1.24f // 248mm
        // 4 plates -> 3 cols x 2 rows centered at (0, 0):
        // plate 0: (-stepX, -stepX/2), plate 1: (0, -stepX/2), plate 3: (-stepX, +stepX/2).
        val p0x = -stepX
        val p0z = -stepX / 2f
        val p1x = 0f
        val p1z = -stepX / 2f
        // Dart Z-up y = -worldZ -> so worldZ = p0z corresponds to raw y = -p0z.
        val vertices = floatArrayOf(
            // Plate 0 object centered at (p0x, -p0z)
            p0x - 10f, -p0z - 10f, 10f, p0x + 10f, -p0z - 10f, 10f, p0x + 10f, -p0z + 10f, 10f,
            p0x - 10f, -p0z - 10f, 10f, p0x + 10f, -p0z + 10f, 10f, p0x - 10f, -p0z + 10f, 10f,
            // Plate 1 object centered at (p1x, -p1z)
            p1x - 10f, -p1z - 10f, 10f, p1x + 10f, -p1z - 10f, 10f, p1x + 10f, -p1z + 10f, 10f,
            p1x - 10f, -p1z - 10f, 10f, p1x + 10f, -p1z + 10f, 10f, p1x - 10f, -p1z + 10f, 10f,
        )
        scene.update(
            mapOf(
                "bed" to 200,
                "depth" to 200,
                "plateCount" to 4,
                "activePlate" to 0,
                "vertices" to vertices,
                "objects" to listOf(
                    mapOf("id" to "p0", "name" to "A.stl", "plate" to 0, "start" to 0, "count" to 6),
                    mapOf("id" to "p1", "name" to "B.stl", "plate" to 1, "start" to 6, "count" to 6),
                ),
            ),
            replaceMesh = true,
        )
        assertEquals(8, scene.gridCount)

        // Verify centered 3-column virtual table offsets are fixed independent of activePlate.
        val off0Before = scene.plateCenterOffset(0)
        val off1Before = scene.plateCenterOffset(1)
        assertEquals(p0x, off0Before.x, 0.01f)
        assertEquals(p0z, off0Before.y, 0.01f)
        assertEquals(p1x, off1Before.x, 0.01f)
        assertEquals(p1z, off1Before.y, 0.01f)
        assertEquals(p0x, scene.plateCenterOffset(3).x, 0.01f)
        assertEquals(stepX / 2f, scene.plateCenterOffset(3).y, 0.01f)
        scene.activePlate = 1
        assertEquals(off0Before, scene.plateCenterOffset(0))
        assertEquals(off1Before, scene.plateCenterOffset(1))
        scene.activePlate = 0

        val size = Size2D(1000f, 1000f)
        val s0 = Pt(500f + p0x, 500f + p0z)
        val s1 = Pt(500f + p1x, 500f + p1z)
        val s3 = Pt(500f + p0x, 500f + stepX / 2f)
        assertEquals(0, scene.pickPlate(s0, size))
        assertEquals(1, scene.pickPlate(s1, size))
        assertEquals(3, scene.pickPlate(s3, size))
        assertTrue(scene.isOnBed(s0, size))
        assertFalse(scene.isOnBed(s1, size))

        // Ray pick finds inactive-plate object with its plate index, while beginMove & isSelectedObjectAt restrict to active plate.
        val hitInactive = scene.pick(s1, size)
        assertNotNull(hitInactive)
        assertEquals("p1", hitInactive!!.id)
        assertEquals(1, hitInactive.plate)
        assertNull(scene.beginMove(s1, size))
        assertFalse(scene.isSelectedObjectAt(s0, size))
        scene.selected = "p0"
        assertTrue(scene.isSelectedObjectAt(s0, size))
        assertFalse(scene.isSelectedObjectAt(s1, size))
        assertEquals("p0", scene.beginMove(s0, size))

        // Verify projected in-plane 4x4 homography for active & adjacent plates.
        val controls = scene.projectedPlateControls(size)
        val p0Controls = controls.firstOrNull { it.plate == 0 }
        val p1Controls = controls.firstOrNull { it.plate == 1 }
        assertNotNull(p0Controls)
        assertNotNull(p1Controls)
        assertTrue(p0Controls!!.active)
        assertFalse(p1Controls!!.active)
        assertEquals(16, p0Controls.matrix.size)
        assertEquals(4, p0Controls.corners.size)
        assertEquals(4, p1Controls.corners.size)
        assertTrue(p0Controls.minIconAxis > 10f)
        // 25% smaller icon width on a 200 mm bed: 200 * 0.12 * 0.75 = 18 mm (= 18 px under unit scale).
        assertEquals(18f, p0Controls.minIconAxis, 0.25f)
        // Plate 0 spans x in [500+p0x-100 .. 500+p0x+100] = [152..352]; Plate 1 starts at 400.
        assertTrue(p0Controls.corners.all { it.x > 352f && it.x < 400f })
        assertTrue(p0Controls.corners[0].y < p0Controls.corners[2].y)
        // Matrix maps local (40, 248) directly onto bottom-right corner.
        val h0 = Mat4(p0Controls.matrix)
        val mappedBr = h0 * Vec4(40f, 248f, 0f, 1f)
        assertEquals(p0Controls.corners[2].x, mappedBr.x / mappedBr.w, 0.05f)
        assertEquals(p0Controls.corners[2].y, mappedBr.y / mappedBr.w, 0.05f)
        // Plate 1 spans x in [400..600]; its in-plane icons sit right of x=600.
        assertTrue(p1Controls.corners.all { it.x > 600f })

        // Verify native in-scene textured 3D icon quads and 3D ray-plane tap hit-testing.
        scene.updatePlateStates(
            listOf(
                mapOf("locked" to false, "canRemove" to true, "canOrient" to true, "canArrange" to true, "canLock" to true, "canSettings" to true),
                mapOf("locked" to true, "canRemove" to true, "canOrient" to false, "canArrange" to false, "canLock" to true, "canSettings" to true),
            ),
        )
        val iconVerts = scene.buildPlateIconVertices()
        assertEquals(4 * 5 * 6 * PlateScene.FLOATS_PER_ICON_VERTEX, iconVerts.size)
        // Tap on Plate 0's lock icon (slot 3) and Plate 1's close icon (slot 0) on the 3D bed plane.
        val iconCenterX0 = (p0Controls.corners[0].x + p0Controls.corners[1].x) / 2f
        val lockY0 = p0Controls.corners[0].y + (3f * 52f + 20f) / 248f * (p0Controls.corners[2].y - p0Controls.corners[0].y)
        assertEquals(PlateActionHit(0, "lock"), scene.pickPlateAction(Pt(iconCenterX0, lockY0), size))
        val iconCenterX1 = (p1Controls.corners[0].x + p1Controls.corners[1].x) / 2f
        val removeY1 = p1Controls.corners[0].y + 20f / 248f * (p1Controls.corners[2].y - p1Controls.corners[0].y)
        assertEquals(PlateActionHit(1, "remove"), scene.pickPlateAction(Pt(iconCenterX1, removeY1), size))
        // Disabled orient icon on locked Plate 1 returns null when enabledOnly=true, and hit when enabledOnly=false.
        val orientY1 = p1Controls.corners[0].y + (52f + 20f) / 248f * (p1Controls.corners[2].y - p1Controls.corners[0].y)
        assertNull(scene.pickPlateAction(Pt(iconCenterX1, orientY1), size, enabledOnly = true))
        assertEquals(PlateActionHit(1, "orient"), scene.pickPlateAction(Pt(iconCenterX1, orientY1), size, enabledOnly = false))
    }
}
