package de.appcreation.mobileslicer

import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.FloatBuffer
import java.util.BitSet
import java.util.UUID
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sin

data class MeshHit(val id: String, val point: Vec3, val facet: Int = 0, val plate: Int = 0)

data class PaintStroke(
    val token: UUID = UUID.randomUUID(),
    val id: String,
    val revision: Int,
    val tool: String,
    val value: Int,
    val configuration: Int,
    val seed: Int?,
    val faces: MutableSet<Int> = mutableSetOf(),
)

data class ObjectMove(
    val token: UUID = UUID.randomUUID(),
    val id: String,
    val ids: Set<String>,
    val revision: Int,
    val anchor: Vec3,
    var offset: Vec3 = Vec3.ZERO,
)

data class ObjectLabelProjection(
    val id: String,
    val name: String,
    val point: Pt,
    val depth: Float,
    val selected: Boolean,
)

data class PlateControlProjection(
    val plate: Int,
    val active: Boolean,
    val matrix: FloatArray,
    val corners: List<Pt>,
    val anchor: Pt,
    val minIconAxis: Float,
)

data class PlateIconState(
    val locked: Boolean = false,
    val canRemove: Boolean = false,
    val canOrient: Boolean = false,
    val canArrange: Boolean = false,
    val canLock: Boolean = true,
    val canSettings: Boolean = true,
)

data class PlateActionHit(val plate: Int, val action: String)

private data class ObjectLabelAnchor(
    val id: String,
    val name: String,
    val plate: Int,
    val point: Vec3,
)

data class ObjectRange(
    val id: String,
    val name: String,
    val plate: Int,
    val start: Int,
    val count: Int,
    val filament: Int,
    val volumeType: String,
    val pivot: Vec3?,
    val rotationDeg: Vec3?,
    val bounds: FloatArray?,
    val paint: Map<String, IntArray>,
) {
    fun isValidFor(vertexCount: Int): Boolean =
        start >= 0 && start <= vertexCount && start % 3 == 0 &&
            count > 0 && count <= vertexCount - start && count % 3 == 0
}

/**
 * Platform-independent 3D scene state for the build plate, meshes, camera, picking,
 * painting, object movement, transform/cut gizmos, and label projection.
 * Bed and grid vertices interleave position, normal, and tint. Meshes retain packed triangle positions.
 */
class PlateScene {
    companion object {
        // A binary STL uses an 84-byte header and 50 bytes per triangle.
        internal const val MAX_MESH_TRIANGLES = (100 * 1024 * 1024 - 84) / 50
        internal const val MESH_POSITION_FLOATS_PER_FACE = 9
        internal const val MESH_TINT_FLOATS_PER_FACE = 4
        const val FLOATS_PER_VERTEX = 12
        const val FLOATS_PER_ICON_VERTEX = 6 // x, y, z, u, v, alpha
        private const val MIN_CAMERA_DISTANCE = 35f
        private const val MAX_CAMERA_DISTANCE = 2800f
        private const val WHEEL_ZOOM_FACTOR = 1.12
        private val projectionYScale = Mat4.perspective(1f).m[5]
        val PLATE_ACTIONS = arrayOf("remove", "orient", "arrange", "lock", "settings")
        val FILAMENT_COLORS = listOf(
            Vec4(0.25f, 0.75f, 0.42f, 1f),
            Vec4(0.25f, 0.55f, 0.95f, 1f),
            Vec4(0.95f, 0.55f, 0.2f, 1f),
            Vec4(0.8f, 0.3f, 0.7f, 1f),
        )
    }

    var bedShape: List<Vec2> = emptyList()
    var filamentColors: List<Vec4> = FILAMENT_COLORS

    fun filamentColorFor(oneBasedFilament: Int): Vec4 {
        val palette = if (filamentColors.isNotEmpty()) filamentColors else FILAMENT_COLORS
        return palette[(max(1, oneBasedFilament) - 1) % palette.size]
    }

    fun updateFilamentColors(raw: Any?) {
        val list = raw as? List<*> ?: return
        val parsed = ArrayList<Vec4>(list.size)
        for (item in list) {
            val comps = item as? List<*> ?: continue
            if (comps.size < 3) continue
            val r = (comps[0] as? Number)?.toFloat() ?: continue
            val g = (comps[1] as? Number)?.toFloat() ?: continue
            val b = (comps[2] as? Number)?.toFloat() ?: continue
            val a = if (comps.size >= 4) (comps[3] as? Number)?.toFloat() ?: 1f else 1f
            if (r.isFinite() && g.isFinite() && b.isFinite() && a.isFinite()) {
                parsed.add(Vec4(r.coerceIn(0f, 1f), g.coerceIn(0f, 1f), b.coerceIn(0f, 1f), a.coerceIn(0f, 1f)))
            }
        }
        if (parsed.isNotEmpty()) {
            filamentColors = parsed
            updatePaintColors()
        }
    }
    var bedVertices: FloatArray = FloatArray(0)
    var bedCount: Int = 0
    var gridVertices: FloatArray = FloatArray(0)
    var gridCount: Int = 0
    internal var meshPositions: FloatBuffer = FloatBuffer.allocate(0)
        private set
    internal var meshTints: FloatArray = FloatArray(0)
        private set
    private val tintedMeshFaces = BitSet()
    internal val hasMeshTints: Boolean
        get() = !tintedMeshFaces.isEmpty
    var meshCount: Int = 0
        private set

    internal var ranges: List<ObjectRange> = emptyList()
        private set
    var selected: String? = null
    var selectedIds: Set<String> = emptySet()
    var showLabels: Boolean = false
    val cutPlane = CutPlaneGizmo()
    val gizmo = TransformGizmo()
    private var labelAnchors: List<ObjectLabelAnchor> = emptyList()

    var move: ObjectMove? = null
    var revision: Int = 0
    var lastProjection: Mat4 = Mat4.IDENTITY
    var scale: Float = 1f
    var rotation: Float = 0f
    var bed: Float = 256f
    var bedDepth: Float = 256f
    var plateCount: Int = 1
    var activePlate: Int = 0
    var plateStates: List<PlateIconState> = emptyList()
    var plateIconVersion: Long = 0L
    var yaw: Float = 0.65f
    var pitch: Float = 0.75f
    var distance: Float = 450f
    var modelHeight: Float = 0f
    var viewportAspect: Float = 1f
    private var cameraInitialized: Boolean = false
    private var cameraOffset = Vec3.ZERO

    private val cameraTarget: Vec3
        get() = Vec3(0f, min(modelHeight * scale / 2f, 80f), 0f) + cameraOffset

    private val cameraBack: Vec3
        get() = Vec3(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch))

    var paintTool: String = "none"
    var paintValue: Int = 1
    var brushRadius: Float = 4f
    private var paintSelection = "brush"
    private var paintConfiguration = 0
    var paintStroke: PaintStroke? = null

    var bedVersion: Long = 0L
        private set
    var meshVersion: Long = 0L
        private set
    var paintVersion: Long = 0L
        private set

    init {
        rebuildBed()
    }

    fun update(args: Map<*, *>, replaceMesh: Boolean) {
        if (replaceMesh) {
            meshPositions = FloatBuffer.allocate(0)
            meshTints = FloatArray(0)
            tintedMeshFaces.clear()
            meshCount = 0
            modelHeight = 0f
            labelAnchors = emptyList()
        }
        configurePainting(args)
        cancelMove()
        gizmo.cancel()
        if (args.containsKey("cutPlane")) {
            cutPlane.configure(args["cutPlane"])
        } else if (replaceMesh) {
            cutPlane.configure(null)
        }
        (args["gizmoTool"] as? String)?.let { gizmo.tool = GizmoTool.fromRaw(it) }
        (args["scale"] as? Number)?.toFloat()?.let { scale = it }
        rotation = degToRad((args["rotation"] as? Number)?.toFloat() ?: 0f)

        val newBed = (args["bed"] as? Number)?.toFloat() ?: bed
        val newDepth = (args["depth"] as? Number)?.toFloat() ?: newBed
        val rawShape = args["bedShape"] as? List<*>
        val shape = if (rawShape != null) {
            rawShape.mapNotNull { entry ->
                val pair = (entry as? List<*>)?.mapNotNull { (it as? Number)?.toFloat() }
                if (pair != null && pair.size == 2 && pair[0].isFinite() && pair[1].isFinite()) {
                    Vec2(pair[0] - newBed / 2f, newDepth / 2f - pair[1])
                } else {
                    null
                }
            }
        } else if (replaceMesh) {
            emptyList()
        } else {
            bedShape
        }
        val bedSizeChanged = newBed != bed || newDepth != bedDepth
        if (bedSizeChanged || shape != bedShape) {
            bed = newBed
            bedDepth = newDepth
            bedShape = shape
            rebuildBed()
        }

        val prevPlateCount = plateCount
        val prevActivePlate = activePlate
        (args["plateCount"] as? Number)?.toInt()?.let { plateCount = max(1, it) }
        (args["activePlate"] as? Number)?.toInt()?.let {
            activePlate = it.coerceIn(0, max(0, plateCount - 1))
        }
        if (args.containsKey("plateStates")) {
            updatePlateStates(args["plateStates"])
        }
        if (args.containsKey("filamentColors")) {
            updateFilamentColors(args["filamentColors"])
        }
        if (prevPlateCount != plateCount || prevActivePlate != activePlate) {
            plateIconVersion++
        }
        (args["objects"] as? List<*>)?.let { rawList ->
            ranges = rawList.mapNotNull { parseRange(it as? Map<*, *>) }
        }
        if (args.containsKey("selected")) {
            selected = args["selected"] as? String
        }
        (args["selectedIds"] as? List<*>)?.let { rawIds ->
            selectedIds = rawIds.mapNotNull { it as? String }.toSet()
        }
        (args["showLabels"] as? Boolean)?.let { showLabels = it }

        if (!replaceMesh) return

        (args["revision"] as? Number)?.toInt()?.let { revision = it }
        val positions = extractMeshPositions(args["vertices"])
        if (positions != null) {
            var height = 0f
            var valid = true
            for (offset in 0 until positions.limit() step 3) {
                val x = positions[offset]
                val y = positions[offset + 1]
                val z = positions[offset + 2]
                if (!x.isFinite() || !y.isFinite() || !z.isFinite()) {
                    valid = false
                    break
                }
                height = max(height, z)
            }
            if (valid) {
                meshPositions = positions
                meshCount = positions.limit() / 3
                modelHeight = height
                updatePaintColors()

                val anchors = ArrayList<ObjectLabelAnchor>()
                for (range in ranges) {
                    if (!range.isValidFor(meshCount)) continue
                    var minX = Float.POSITIVE_INFINITY
                    var minY = Float.POSITIVE_INFINITY
                    var minZ = Float.POSITIVE_INFINITY
                    var maxX = Float.NEGATIVE_INFINITY
                    var maxY = Float.NEGATIVE_INFINITY
                    var maxZ = Float.NEGATIVE_INFINITY
                    for (v in range.start until range.start + range.count) {
                        val off = v * 3
                        val x = positions[off]
                        val y = positions[off + 2]
                        val z = -positions[off + 1]
                        minX = min(minX, x)
                        minY = min(minY, y)
                        minZ = min(minZ, z)
                        maxX = max(maxX, x)
                        maxY = max(maxY, y)
                        maxZ = max(maxZ, z)
                    }
                    val centre = Vec3((minX + maxX) / 2f, (minY + maxY) / 2f, (minZ + maxZ) / 2f)
                    anchors.add(ObjectLabelAnchor(range.id, range.name, range.plate, centre))
                }
                labelAnchors = anchors
            }
        }
        meshVersion++
        if (!cameraInitialized || prevPlateCount != plateCount || bedSizeChanged) resetCamera()
    }

    private fun extractMeshPositions(raw: Any?): FloatBuffer? {
        val positions = when (raw) {
            is FloatArray -> FloatBuffer.wrap(raw)
            is ByteArray -> {
                if (raw.size % Float.SIZE_BYTES != 0) return null
                ByteBuffer.wrap(raw).order(ByteOrder.LITTLE_ENDIAN).asFloatBuffer()
            }
            else -> return null
        }
        val count = positions.limit()
        if (count == 0 || count % MESH_POSITION_FLOATS_PER_FACE != 0 ||
            count / MESH_POSITION_FLOATS_PER_FACE > MAX_MESH_TRIANGLES
        ) return null
        return positions
    }

    private fun meshRangeInt(raw: Any?): Int = when (raw) {
        is Int -> raw
        is Long -> if (raw in 0L..Int.MAX_VALUE.toLong()) raw.toInt() else -1
        else -> -1
    }

    private fun parseRange(map: Map<*, *>?): ObjectRange? {
        if (map == null) return null
        val id = map["id"] as? String ?: return null
        val name = map["name"] as? String ?: ""
        val plate = (map["plate"] as? Number)?.toInt() ?: activePlate
        val start = meshRangeInt(map["start"])
        val count = meshRangeInt(map["count"])
        val filament = (map["filament"] as? Number)?.toInt() ?: 1
        val volumeType = map["volumeType"] as? String ?: "part"

        val pivotList = (map["pivot"] as? List<*>)?.mapNotNull { (it as? Number)?.toFloat() }
        val pivot = if (pivotList != null && pivotList.size == 3 && pivotList.all { it.isFinite() }) {
            Vec3(pivotList[0], pivotList[2], -pivotList[1])
        } else {
            null
        }
        val rotList = (map["rotation"] as? List<*>)?.mapNotNull { (it as? Number)?.toFloat() }
        val rotationDeg = if (rotList != null && rotList.size == 3 && rotList.all { it.isFinite() }) {
            Vec3(rotList[0], rotList[1], rotList[2])
        } else {
            null
        }
        val boundsList = (map["bounds"] as? List<*>)?.mapNotNull { (it as? Number)?.toFloat() }
        val bounds = if (boundsList != null && boundsList.size == 6 && boundsList.all { it.isFinite() } &&
            boundsList[0] <= boundsList[3] && boundsList[1] <= boundsList[4] && boundsList[2] <= boundsList[5]
        ) {
            boundsList.toFloatArray()
        } else {
            null
        }

        return ObjectRange(id, name, plate, start, count, filament, volumeType, pivot, rotationDeg, bounds, readPaint(map["paint"]))
    }

    private fun readPaint(raw: Any?): Map<String, IntArray> =
        (raw as? Map<*, *>)?.entries?.mapNotNull { (key, value) ->
            if (key is String && value is IntArray) key to value else null
        }?.toMap() ?: emptyMap()

    fun plateCenterOffset(plateIndex: Int): Vec2 {
        if (plateCount <= 1) return Vec2(0f, 0f)
        val cols = min(3, max(1, plateCount))
        val rows = (plateCount + cols - 1) / cols
        val col = plateIndex % cols
        val row = plateIndex / cols
        val centerCol = (cols - 1) / 2f
        val centerRow = (rows - 1) / 2f
        val stepX = bed * 1.24f
        val stepZ = bedDepth * 1.24f
        return Vec2((col - centerCol) * stepX, (row - centerRow) * stepZ)
    }

    fun resetCamera() {
        cameraInitialized = true
        yaw = 0.65f
        pitch = 0.75f
        cameraOffset = Vec3.ZERO
        distance = fitDistance()
    }

    private fun fitDistance(): Float {
        val spanFactor = when {
            plateCount <= 1 -> 2.55f
            plateCount == 2 -> 3.05f
            else -> 3.65f
        }
        return max(bed, bedDepth) * spanFactor / min(1f, max(0.25f, viewportAspect))
    }

    fun setCamera(name: String) {
        val pi = PI.toFloat()
        when (name) {
            "top" -> { yaw = 0f; pitch = 1.569f }
            "front" -> { yaw = 0f; pitch = 0.05f }
            "rear" -> { yaw = pi; pitch = 0.05f }
            "left" -> { yaw = -pi / 2f; pitch = 0.05f }
            "right" -> { yaw = pi / 2f; pitch = 0.05f }
            else -> resetCamera()
        }
    }

    fun orbit(dx: Float, dy: Float) {
        yaw -= dx * 0.008f
        pitch = (pitch + dy * 0.008f).coerceIn(0.10f, 1.48f)
    }

    fun zoom(factor: Float) {
        if (factor > 0f && factor.isFinite()) {
            distance = (distance / factor).coerceIn(MIN_CAMERA_DISTANCE, MAX_CAMERA_DISTANCE)
        }
    }

    fun panAnchor(point: Pt, size: Size2D): Vec3? {
        if (size.width <= 0f || size.height <= 0f) return null
        computeProjectionView(size.width / size.height)
        pick(point, size)?.let { return it.point }
        return bedPoint(point, size)?.takeIf { plateAt(it) != null }
    }

    fun pan(from: Pt, to: Pt, size: Size2D, anchor: Vec3? = null): Boolean {
        if (from == to) return false
        val depth = anchor?.let { distance + (cameraTarget - it).dot(cameraBack) }
        val dragDepth = depth?.takeIf { it in 1f..4000f } ?: distance
        val movement = screenPlaneOffset(to.x - from.x, to.y - from.y, size, dragDepth) ?: return false
        cameraOffset -= movement
        return true
    }

    fun zoomAt(point: Pt, size: Size2D, steps: Float): Boolean {
        if (!steps.isFinite() || steps == 0f) return false
        return zoomAtDistance(point, size, distance / WHEEL_ZOOM_FACTOR.pow(steps.toDouble()))
    }

    fun zoomAtScale(point: Pt, size: Size2D, factor: Float): Boolean {
        if (!factor.isFinite() || factor <= 0f || factor == 1f) return false
        return zoomAtDistance(point, size, distance / factor.toDouble())
    }

    private fun zoomAtDistance(point: Pt, size: Size2D, requestedDistance: Double): Boolean {
        // A fit on a tall viewport can start farther out than the normal zoom limit.
        val maxDistance = max(MAX_CAMERA_DISTANCE, fitDistance())
        val nextDistance = requestedDistance.coerceIn(MIN_CAMERA_DISTANCE.toDouble(), maxDistance.toDouble())
            .toFloat()
        if (nextDistance == distance) return false
        // Move the eye along the cursor ray so points at every visible depth stay under it.
        val movement = screenPlaneOffset(
            point.x - size.width / 2f,
            point.y - size.height / 2f,
            size,
            distance - nextDistance,
        ) ?: return false
        cameraOffset += movement
        distance = nextDistance
        return true
    }

    private fun screenPlaneOffset(dx: Float, dy: Float, size: Size2D, depth: Float): Vec3? {
        if (!size.width.isFinite() || size.width <= 0f || !size.height.isFinite() || size.height <= 0f) {
            return null
        }
        val right = Vec3(cos(yaw), 0f, -sin(yaw))
        val up = cameraBack.cross(right)
        val worldPerPixel = 2f * depth / (size.height * projectionYScale)
        return (right * (dx * worldPerPixel) - up * (dy * worldPerPixel)).takeIf { it.isFinite() }
    }

    fun computeProjectionView(aspect: Float): Mat4 {
        val safeAspect = if (aspect > 0f && aspect.isFinite()) aspect else 1f
        val target = cameraTarget
        val eye = target + cameraBack * distance
        val pv = Mat4.perspective(safeAspect) * Mat4.lookAt(eye, target)
        lastProjection = pv
        return pv
    }

    val platePolygon: List<Vec2>
        get() = if (bedShape.size >= 3) {
            bedShape
        } else {
            listOf(
                Vec2(-bed / 2f, -bedDepth / 2f),
                Vec2(bed / 2f, -bedDepth / 2f),
                Vec2(bed / 2f, bedDepth / 2f),
                Vec2(-bed / 2f, bedDepth / 2f),
            )
        }

    fun plateContains(p: Vec2): Boolean {
        val polygon = platePolygon
        var inside = false
        for (i in polygon.indices) {
            val a = polygon[i]
            val b = polygon[(i + 1) % polygon.size]
            if ((a.y > p.y) != (b.y > p.y) && p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x) {
                inside = !inside
            }
        }
        return inside
    }

    private fun rebuildBed() {
        val polygon = platePolygon

        fun xAt(edge: Pair<Vec2, Vec2>, y: Float): Float =
            edge.first.x + (edge.second.x - edge.first.x) * (y - edge.first.y) / (edge.second.y - edge.first.y)

        fun crossings(y: Float, swapped: Boolean = false): List<Pair<Vec2, Vec2>> {
            val edges = ArrayList<Pair<Vec2, Vec2>>()
            for (i in polygon.indices) {
                val p0 = polygon[i]
                val p1 = polygon[(i + 1) % polygon.size]
                val a = if (swapped) Vec2(p0.y, p0.x) else p0
                val b = if (swapped) Vec2(p1.y, p1.x) else p1
                if ((a.y > y) != (b.y > y)) edges.add(a to b)
            }
            edges.sortBy { xAt(it, y) }
            return edges
        }

        val triangles = ArrayList<Float>()
        val grid = ArrayList<Float>()

        fun appendVertex(target: ArrayList<Float>, x: Float, y: Float, h: Float) {
            target.add(x); target.add(h); target.add(y); target.add(1f)
            target.add(0f); target.add(1f); target.add(0f); target.add(0f)
            target.add(0f); target.add(0f); target.add(0f); target.add(0f)
        }

        val levels = polygon.map { it.y }.toSortedSet().toList()
        for (band in 0 until max(0, levels.size - 1)) {
            val lo = levels[band]
            val hi = levels[band + 1]
            val edges = crossings((lo + hi) / 2f)
            var i = 0
            while (i + 1 < edges.size) {
                val ax = xAt(edges[i], lo); val bx = xAt(edges[i + 1], lo)
                val cx = xAt(edges[i + 1], hi); val dx = xAt(edges[i], hi)
                appendVertex(triangles, ax, lo, -0.05f)
                appendVertex(triangles, cx, hi, -0.05f)
                appendVertex(triangles, bx, lo, -0.05f)
                appendVertex(triangles, ax, lo, -0.05f)
                appendVertex(triangles, dx, hi, -0.05f)
                appendVertex(triangles, cx, hi, -0.05f)
                i += 2
            }
        }

        // Render only the outer build-plate border (no interior grid lines).
        for (i in polygon.indices) {
            val a = polygon[i]
            val b = polygon[(i + 1) % polygon.size]
            appendVertex(grid, a.x, a.y, 0.05f)
            appendVertex(grid, b.x, b.y, 0.05f)
        }

        bedVertices = triangles.toFloatArray()
        bedCount = bedVertices.size / FLOATS_PER_VERTEX
        gridVertices = grid.toFloatArray()
        gridCount = gridVertices.size / FLOATS_PER_VERTEX
        bedVersion++
        plateIconVersion++
    }

    fun updatePlateStates(raw: Any?) {
        val list = raw as? List<*> ?: return
        val next = list.map { entry ->
            val m = entry as? Map<*, *>
            PlateIconState(
                locked = m?.get("locked") as? Boolean ?: false,
                canRemove = m?.get("canRemove") as? Boolean ?: false,
                canOrient = m?.get("canOrient") as? Boolean ?: false,
                canArrange = m?.get("canArrange") as? Boolean ?: false,
                canLock = m?.get("canLock") as? Boolean ?: true,
                canSettings = m?.get("canSettings") as? Boolean ?: true,
            )
        }
        if (next != plateStates) {
            plateStates = next
            plateIconVersion++
        }
    }

    private fun plateBounds(): FloatArray? {
        val poly = platePolygon
        if (poly.isEmpty()) return null
        var minX = Float.POSITIVE_INFINITY
        var maxX = Float.NEGATIVE_INFINITY
        var minZ = Float.POSITIVE_INFINITY
        var maxZ = Float.NEGATIVE_INFINITY
        for (p in poly) {
            if (p.x < minX) minX = p.x
            if (p.x > maxX) maxX = p.x
            if (p.y < minZ) minZ = p.y
            if (p.y > maxZ) maxZ = p.y
        }
        return floatArrayOf(minX, maxX, minZ, maxZ)
    }

    /**
     * Builds textured 3D quads lying flat on the build-plate plane (Y = 0.06)
     * beside every plate so OpenGL draws them in the exact same projectionView
     * pass as the build plate with zero frame lag.
     */
    fun buildPlateIconVertices(): FloatArray {
        val b = plateBounds() ?: return FloatArray(0)
        if (plateCount <= 0) return FloatArray(0)
        val width = max(1f, b[1] - b[0])
        val depth = max(1f, b[3] - b[2])
        val iconWorld = min(depth / 8.0f, width * 0.12f) * 0.75f
        val iconGap = iconWorld * (12.0f / 40.0f)
        val gapLeft = width * 0.02f
        val gapTop = depth * 0.02f
        val y = 0.06f

        val out = FloatArray(plateCount * 5 * 6 * FLOATS_PER_ICON_VERTEX)
        var idx = 0
        val padU = (6f / 256f) / 6f
        val padV = 6f / 256f

        fun put(x: Float, z: Float, u: Float, v: Float, alpha: Float) {
            out[idx++] = x
            out[idx++] = y
            out[idx++] = z
            out[idx++] = u
            out[idx++] = v
            out[idx++] = alpha
        }

        for (plate in 0 until plateCount) {
            val st = plateStates.getOrNull(plate) ?: PlateIconState(canRemove = plateCount > 1)
            val off = plateCenterOffset(plate)
            val x0 = off.x + b[1] + gapLeft
            val x1 = x0 + iconWorld
            val plateAlpha = if (plate == activePlate) 1.0f else 0.78f
            for (slot in 0 until 5) {
                val z0 = off.y + b[2] + gapTop + slot * (iconWorld + iconGap)
                val z1 = z0 + iconWorld
                val tile = when (slot) {
                    0 -> 0
                    1 -> 1
                    2 -> 2
                    3 -> if (st.locked) 3 else 4
                    else -> 5
                }
                val enabled = when (slot) {
                    0 -> st.canRemove
                    1 -> st.canOrient
                    2 -> st.canArrange
                    3 -> st.canLock
                    else -> st.canSettings
                }
                val alpha = (if (enabled) 1.0f else 0.45f) * plateAlpha
                val u0 = tile / 6f + padU
                val u1 = (tile + 1) / 6f - padU
                val v0 = padV
                val v1 = 1f - padV
                // Triangle 1: TL, TR, BR
                put(x0, z0, u0, v0, alpha)
                put(x1, z0, u1, v0, alpha)
                put(x1, z1, u1, v1, alpha)
                // Triangle 2: TL, BR, BL
                put(x0, z0, u0, v0, alpha)
                put(x1, z1, u1, v1, alpha)
                put(x0, z1, u0, v1, alpha)
            }
        }
        return out
    }

    /**
     * Raycasts a screen tap onto the build-plate plane (Y = 0.06) to hit-test
     * the 5 in-plane action icons of any build plate.
     */
    fun pickPlateAction(point: Pt, size: Size2D, enabledOnly: Boolean = true): PlateActionHit? {
        val b = plateBounds() ?: return null
        if (plateCount <= 0) return null
        val (origin, dir) = ray(point, size) ?: return null
        if (abs(dir.y) < 1e-6f) return null
        val t = (0.06f - origin.y) / dir.y
        if (t <= 0f) return null
        val hx = origin.x + dir.x * t
        val hz = origin.z + dir.z * t

        val width = max(1f, b[1] - b[0])
        val depth = max(1f, b[3] - b[2])
        val iconWorld = min(depth / 8.0f, width * 0.12f) * 0.75f
        val iconGap = iconWorld * (12.0f / 40.0f)
        val gapLeft = width * 0.02f
        val gapTop = depth * 0.02f
        val hitPad = iconGap * 0.45f

        for (plate in 0 until plateCount) {
            val st = plateStates.getOrNull(plate) ?: PlateIconState(canRemove = plateCount > 1)
            val off = plateCenterOffset(plate)
            val x0 = off.x + b[1] + gapLeft
            val x1 = x0 + iconWorld
            if (hx < x0 - hitPad || hx > x1 + hitPad) continue
            for (slot in 0 until 5) {
                val z0 = off.y + b[2] + gapTop + slot * (iconWorld + iconGap)
                val z1 = z0 + iconWorld
                if (hz >= z0 - hitPad && hz <= z1 + hitPad) {
                    val enabled = when (slot) {
                        0 -> st.canRemove
                        1 -> st.canOrient
                        2 -> st.canArrange
                        3 -> st.canLock
                        else -> st.canSettings
                    }
                    if (!enabledOnly || enabled) {
                        return PlateActionHit(plate, PLATE_ACTIONS[slot])
                    }
                    return null
                }
            }
        }
        return null
    }

    val baseModelMatrix: Mat4
        get() {
            val c = cos(rotation) * scale
            val s = sin(rotation) * scale
            return Mat4.columns(
                Vec4(c, 0f, -s, 0f),
                Vec4(0f, scale, 0f, 0f),
                Vec4(s, 0f, c, 0f),
                Vec4(0f, 0.1f, 0f, 1f),
            )
        }

    fun modelMatrix(id: String?): Mat4 {
        var matrix = baseModelMatrix
        val m = move
        if (m != null && id != null && id in m.ids) {
            matrix = matrix.translatedBy(m.offset)
        }
        val d = gizmo.drag
        if (d != null && id != null && id in d.target.ids) {
            matrix = d.preview * matrix
        }
        return matrix
    }

    private fun ray(point: Pt, size: Size2D): Pair<Vec3, Vec3>? =
        GizmoProjection(lastProjection, size).ray(point)

    private fun loadWorldTriangle(vertex: Int, model: FloatArray, triangle: FloatArray) {
        var offset = vertex * 3
        for (i in triangle.indices step 3) {
            val x = meshPositions[offset]
            val y = meshPositions[offset + 2]
            val z = -meshPositions[offset + 1]
            triangle[i] = model[0] * x + model[4] * y + model[8] * z + model[12]
            triangle[i + 1] = model[1] * x + model[5] * y + model[9] * z + model[13]
            triangle[i + 2] = model[2] * x + model[6] * y + model[10] * z + model[14]
            offset += 3
        }
    }

    fun pick(point: Pt, size: Size2D, paintableOnly: Boolean = false, activePlateOnly: Boolean = false): MeshHit? {
        if (meshCount <= 0) return null
        val (origin, direction) = ray(point, size) ?: return null
        var closest = Float.POSITIVE_INFINITY
        var hitRange: ObjectRange? = null
        var hitFacet = 0
        val triangle = FloatArray(9)

        for (range in ranges) {
            if (activePlateOnly && range.plate != activePlate) continue
            if (paintableOnly && (range.volumeType != "part" || range.plate != activePlate)) continue
            if (!range.isValidFor(meshCount)) continue
            val model = modelMatrix(range.id).m
            for (i in range.start until range.start + range.count step 3) {
                loadWorldTriangle(i, model, triangle)
                val ax = triangle[0]
                val ay = triangle[1]
                val az = triangle[2]
                val e1x = triangle[3] - ax
                val e1y = triangle[4] - ay
                val e1z = triangle[5] - az
                val e2x = triangle[6] - ax
                val e2y = triangle[7] - ay
                val e2z = triangle[8] - az
                val hx = direction.y * e2z - direction.z * e2y
                val hy = direction.z * e2x - direction.x * e2z
                val hz = direction.x * e2y - direction.y * e2x
                val det = e1x * hx + e1y * hy + e1z * hz
                if (abs(det) < 0.000001f) continue

                val sx = origin.x - ax
                val sy = origin.y - ay
                val sz = origin.z - az
                val u = (sx * hx + sy * hy + sz * hz) / det
                if (u !in 0f..1f) continue
                val qx = sy * e1z - sz * e1y
                val qy = sz * e1x - sx * e1z
                val qz = sx * e1y - sy * e1x
                val v = (direction.x * qx + direction.y * qy + direction.z * qz) / det
                if (v < 0f || u + v > 1f) continue
                val t = (e2x * qx + e2y * qy + e2z * qz) / det
                if (t > 0f && t < closest) {
                    closest = t
                    hitRange = range
                    hitFacet = (i - range.start) / 3
                }
            }
        }
        val range = hitRange ?: return null
        return MeshHit(range.id, origin + direction * closest, hitFacet, range.plate)
    }

    fun configurePainting(args: Map<*, *>) {
        (args["paintTool"] as? String)?.let { paintTool = it }
        (args["paintValue"] as? Number)?.toInt()?.let { paintValue = it }
        (args["brushRadius"] as? Number)?.toFloat()?.let { brushRadius = it.coerceIn(0.5f, 30f) }
        (args["paintSelection"] as? String)?.let { paintSelection = it }
        (args["paintConfiguration"] as? Number)?.toInt()?.let { paintConfiguration = it }
        cancelPaint()
    }

    fun updatePaintAnnotations(args: Map<*, *>) {
        val nextRevision = (args["revision"] as? Number)?.toInt() ?: return
        val changes = (args["objects"] as? List<*>)?.mapNotNull { it as? Map<*, *> } ?: return
        ranges = ranges.map { range ->
            val update = changes.firstOrNull { it["id"] == range.id }
            if (update == null) range else range.copy(paint = readPaint(update["paint"]))
        }
        revision = nextRevision
        cancelPaint()
    }

    fun cancelPaint() {
        paintStroke = null
        updatePaintColors()
    }

    fun beginPaint(point: Pt, size: Size2D): Boolean {
        if (paintTool == "none") return false
        val hit = pick(point, size, paintableOnly = true) ?: return false
        val seed = if (paintSelection == "brush") null else hit.facet
        paintStroke = PaintStroke(
            id = hit.id, revision = revision, tool = paintTool, value = paintValue,
            configuration = paintConfiguration, seed = seed,
        )
        if (seed == null) paintHit(hit, point, size)
        return true
    }

    fun continuePaint(point: Pt, size: Size2D) {
        val stroke = paintStroke ?: return
        if (stroke.seed != null) return
        val hit = pick(point, size, paintableOnly = true) ?: return
        paintHit(hit, point, size)
    }

    private fun paintHit(hit: MeshHit, point: Pt, size: Size2D) {
        val stroke = paintStroke ?: return
        if (hit.id != stroke.id) return
        val range = ranges.firstOrNull { it.id == hit.id && it.isValidFor(meshCount) } ?: return
        val (_, rayDir) = ray(point, size) ?: return
        val model = modelMatrix(hit.id).m
        val triangle = FloatArray(9)
        val radiusSq = brushRadius * brushRadius

        stroke.faces.add(hit.facet)
        for (i in range.start until range.start + range.count step 3) {
            loadWorldTriangle(i, model, triangle)
            val dx = (triangle[0] + triangle[3] + triangle[6]) / 3f - hit.point.x
            val dy = (triangle[1] + triangle[4] + triangle[7]) / 3f - hit.point.y
            val dz = (triangle[2] + triangle[5] + triangle[8]) / 3f - hit.point.z
            if (dx * dx + dy * dy + dz * dz > radiusSq) continue

            val e1x = triangle[3] - triangle[0]
            val e1y = triangle[4] - triangle[1]
            val e1z = triangle[5] - triangle[2]
            val e2x = triangle[6] - triangle[0]
            val e2y = triangle[7] - triangle[1]
            val e2z = triangle[8] - triangle[2]
            val nx = e1y * e2z - e1z * e2y
            val ny = e1z * e2x - e1x * e2z
            val nz = e1x * e2y - e1y * e2x
            if (nx * rayDir.x + ny * rayDir.y + nz * rayDir.z < 0f) {
                stroke.faces.add((i - range.start) / 3)
            }
        }
        updatePaintColors()
    }

    fun updatePaintColors() {
        if (meshCount <= 0) return
        val hadTints = hasMeshTints
        var face = tintedMeshFaces.nextSetBit(0)
        while (face >= 0) {
            val off = face * MESH_TINT_FLOATS_PER_FACE
            meshTints.fill(0f, off, off + MESH_TINT_FLOATS_PER_FACE)
            face = tintedMeshFaces.nextSetBit(face + 1)
        }
        tintedMeshFaces.clear()

        val tool = if (paintTool == "none") "material" else paintTool
        val stroke = paintStroke
        val added = Vec4(0.15f, 0.9f, 0.45f, 1f)
        val removed = Vec4(1f, 0.2f, 0.2f, 1f)
        for (range in ranges) {
            if (!range.isValidFor(meshCount)) continue
            val first = range.start / 3
            val count = range.count / 3
            fun tintFace(facet: Int, state: Int) {
                if (facet !in 0 until count) return
                if (meshTints.isEmpty()) {
                    if (state == 0) return
                    meshTints = FloatArray(meshCount / 3 * MESH_TINT_FLOATS_PER_FACE)
                }
                val tint = when {
                    state == 0 -> Vec4.ZERO
                    tool == "material" -> filamentColorFor(state)
                    state == 1 -> added
                    else -> removed
                }
                val index = first + facet
                val off = index * MESH_TINT_FLOATS_PER_FACE
                meshTints[off] = tint.x
                meshTints[off + 1] = tint.y
                meshTints[off + 2] = tint.z
                meshTints[off + 3] = tint.w
                tintedMeshFaces.set(index, state != 0)
            }
            range.paint[tool]?.forEach { packed -> tintFace(packed shr 5, packed and 31) }
            if (stroke != null && stroke.id == range.id) {
                for (facet in stroke.faces) tintFace(facet, stroke.value)
            }
        }
        if (hadTints || hasMeshTints) paintVersion++
    }

    fun isSelectedObjectAt(point: Pt, size: Size2D): Boolean {
        val hit = pick(point, size, activePlateOnly = true) ?: return false
        return hit.id == selected || hit.id in selectedIds
    }

    fun beginMove(point: Pt, size: Size2D): String? {
        if (move != null) return null
        val hit = pick(point, size, activePlateOnly = true) ?: return null
        selected = hit.id
        val ids = if (hit.id in selectedIds) selectedIds else setOf(hit.id)
        move = ObjectMove(id = hit.id, ids = ids, revision = revision, anchor = hit.point)
        return hit.id
    }

    fun updateMove(point: Pt, size: Size2D) {
        val m = move ?: return
        val (origin, direction) = ray(point, size) ?: return
        if (abs(direction.y) <= 0.0001f) return
        val t = (m.anchor.y - origin.y) / direction.y
        if (t <= 0f || !t.isFinite()) return
        val pos = origin + direction * t
        m.offset = Vec3(pos.x - m.anchor.x, 0f, pos.z - m.anchor.z)
    }

    fun cancelMove() {
        move = null
    }

    fun isOnBed(point: Pt, size: Size2D): Boolean {
        val p = bedPoint(point, size) ?: return false
        val off = plateCenterOffset(activePlate)
        return plateContains(Vec2(p.x - off.x, p.z - off.y))
    }

    private fun bedPoint(point: Pt, size: Size2D): Vec3? {
        val (origin, direction) = ray(point, size) ?: return null
        if (abs(direction.y) <= 0.0001f) return null
        val t = -origin.y / direction.y
        if (t <= 0f || !t.isFinite()) return null
        return origin + direction * t
    }

    fun pickPlate(point: Pt, size: Size2D): Int? = bedPoint(point, size)?.let(::plateAt)

    private fun plateAt(p: Vec3): Int? {
        for (i in 0 until plateCount) {
            val off = plateCenterOffset(i)
            if (plateContains(Vec2(p.x - off.x, p.z - off.y))) {
                return i
            }
        }
        return null
    }

    fun cutPlaneLayout(size: Size2D): CutPlaneDrawing? =
        cutPlane.layout(GizmoProjection(lastProjection, size))

    fun gizmoLayout(size: Size2D): GizmoLayout? {
        if (cutPlane.state != null) return null
        val ids = if (selectedIds.isNotEmpty()) selectedIds else setOfNotNull(selected)
        val firstId = ids.sorted().firstOrNull() ?: return null
        val selectedRanges = ranges.filter { it.id in ids }
        if (selectedRanges.size != ids.size) return null

        val pivot: Vec3
        var orientation = Mat3.IDENTITY
        if (ids.size == 1) {
            val range = selectedRanges[0]
            pivot = range.pivot ?: return null
            val a = range.rotationDeg ?: return null
            val q = Quat.fromAxisAngle(degToRad(a.z), GIZMO_AXES[2]) *
                Quat.fromAxisAngle(degToRad(a.y), GIZMO_AXES[1]) *
                Quat.fromAxisAngle(degToRad(a.x), GIZMO_AXES[0])
            orientation = q.toMat3()
        } else {
            var low = Vec3(Float.POSITIVE_INFINITY, Float.POSITIVE_INFINITY, Float.POSITIVE_INFINITY)
            var high = Vec3(Float.NEGATIVE_INFINITY, Float.NEGATIVE_INFINITY, Float.NEGATIVE_INFINITY)
            for (range in selectedRanges) {
                val b = range.bounds ?: return null
                low = low.min(Vec3(b[0], b[2], -b[4]))
                high = high.max(Vec3(b[3], b[5], -b[1]))
            }
            pivot = (low + high) / 2f
        }

        var p = baseModelMatrix * Vec4(pivot.x, pivot.y, pivot.z, 1f)
        val m = move
        if (m != null && ids.all { it in m.ids }) {
            p += Vec4(m.offset.x, m.offset.y, m.offset.z, 0f)
        }
        val target = GizmoTarget(firstId, ids, revision, p.xyz(), orientation)
        return gizmo.layout(target, GizmoProjection(lastProjection, size))
    }

    fun projectedLabels(size: Size2D): List<ObjectLabelProjection> {
        if (!showLabels || size.width <= 0f || size.height <= 0f) return emptyList()
        return labelAnchors.mapNotNull { anchor ->
            if (anchor.plate != activePlate) return@mapNotNull null
            val clip = lastProjection * modelMatrix(anchor.id) * Vec4(anchor.point.x, anchor.point.y, anchor.point.z, 1f)
            if (clip.w <= 0f) return@mapNotNull null
            val nx = clip.x / clip.w
            val ny = clip.y / clip.w
            val nz = clip.z / clip.w
            if (!nx.isFinite() || !ny.isFinite() || !nz.isFinite() ||
                abs(nx) > 1f || abs(ny) > 1f || nz < -1f || nz > 1f
            ) {
                return@mapNotNull null
            }
            ObjectLabelProjection(
                id = anchor.id,
                name = anchor.name,
                point = Pt(((nx + 1f) / 2f) * size.width, ((1f - ny) / 2f) * size.height),
                depth = nz,
                selected = anchor.id in selectedIds || anchor.id == selected,
            )
        }.sortedWith { a, b ->
            if (a.selected == b.selected) b.depth.compareTo(a.depth)
            else if (!a.selected) -1 else 1
        }
    }

    /**
     * Computes the exact 4x4 projective plane matrix mapping a local 40x248
     * vertical 5-icon strip (40px icons + 12px gaps) onto the build-plate plane
     * (Y = 0.05) along each plate's +X right edge in logical viewport pixels.
     */
    fun projectedPlateControls(size: Size2D): List<PlateControlProjection> {
        if (size.width <= 0f || size.height <= 0f || plateCount <= 0) return emptyList()
        val poly = platePolygon
        if (poly.isEmpty()) return emptyList()
        var minX = Float.POSITIVE_INFINITY
        var maxX = Float.NEGATIVE_INFINITY
        var minZ = Float.POSITIVE_INFINITY
        var maxZ = Float.NEGATIVE_INFINITY
        for (p in poly) {
            if (p.x < minX) minX = p.x
            if (p.x > maxX) maxX = p.x
            if (p.y < minZ) minZ = p.y
            if (p.y > maxZ) maxZ = p.y
        }
        val width = max(1f, maxX - minX)
        val depth = max(1f, maxZ - minZ)
        val localIcon = 40f
        val localStripH = 248f // 5 * 40 + 4 * 12
        val iconWorld = min(depth / 8.0f, width * 0.12f) * 0.75f
        val mmPerUnit = iconWorld / localIcon
        val gapLeft = width * 0.02f
        val gapTop = depth * 0.02f
        val midZ = (minZ + maxZ) / 2f

        val halfW = size.width / 2f
        val halfH = size.height / 2f
        val viewport = Mat4.columns(
            Vec4(halfW, 0f, 0f, 0f),
            Vec4(0f, -halfH, 0f, 0f),
            Vec4(0f, 0f, 1f, 0f),
            Vec4(halfW, halfH, 0f, 1f),
        )
        val vp = viewport * lastProjection

        fun projectWorld(w: Vec3): Pt? {
            val clip = lastProjection * Vec4(w.x, w.y, w.z, 1f)
            if (clip.w <= 0.1f) return null
            val nx = clip.x / clip.w
            val ny = clip.y / clip.w
            val nz = clip.z / clip.w
            if (!nx.isFinite() || !ny.isFinite() || !nz.isFinite() || nz < -1f || nz > 1f) {
                return null
            }
            return Pt(((nx + 1f) / 2f) * size.width, ((1f - ny) / 2f) * size.height)
        }

        val results = ArrayList<PlateControlProjection>(plateCount)
        for (plate in 0 until plateCount) {
            val off = plateCenterOffset(plate)
            val ox = off.x + maxX + gapLeft
            val oz = off.y + minZ + gapTop
            val planeToWorld = Mat4.columns(
                Vec4(mmPerUnit, 0f, 0f, 0f),
                Vec4(0f, 0f, mmPerUnit, 0f),
                Vec4(0f, 1f, 0f, 0f),
                Vec4(ox, 0.05f, oz, 1f),
            )
            val m = vp * planeToWorld

            fun projectLocal(u: Float, v: Float): Pt? {
                val p = m * Vec4(u, v, 0f, 1f)
                if (!p.w.isFinite() || p.w <= 0.1f) return null
                val x = p.x / p.w
                val y = p.y / p.w
                if (!x.isFinite() || !y.isFinite()) return null
                return Pt(x, y)
            }

            val tl = projectLocal(0f, 0f) ?: continue
            val tr = projectLocal(localIcon, 0f) ?: continue
            val br = projectLocal(localIcon, localStripH) ?: continue
            val bl = projectLocal(0f, localStripH) ?: continue
            val iconBl = projectLocal(0f, localIcon) ?: continue
            val corners = listOf(tl, tr, br, bl)

            val isActive = plate == activePlate
            val margin = 48f
            val anyVisible = corners.any {
                it.x >= -margin && it.x <= size.width + margin &&
                    it.y >= -margin && it.y <= size.height + margin
            }
            if (!isActive && !anyVisible) continue

            val wScale = m.m[15]
            if (!wScale.isFinite() || abs(wScale) < 1e-6f) continue
            val h = FloatArray(16) { idx -> m.m[idx] / wScale }
            // Pure 2D planar homography: zero row 2 & col 2 with identity Z so
            // Skia/Impeller painting and Flutter hit-testing use the exact same matrix.
            h[2] = 0f; h[6] = 0f; h[14] = 0f
            h[8] = 0f; h[9] = 0f; h[11] = 0f
            h[10] = 1f

            val minIconAxis = min(dist2D(tl, tr), dist2D(tl, iconBl))
            val anchor = projectWorld(Vec3(ox + iconWorld / 2f, 0.05f, off.y + midZ))
                ?: Pt((tl.x + br.x) / 2f, (tl.y + br.y) / 2f)
            results.add(PlateControlProjection(plate, isActive, h, corners, anchor, minIconAxis))
        }
        return results.sortedBy { if (it.active) 1 else 0 }
    }
}
