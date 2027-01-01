package de.appcreation.mobileslicer

import android.opengl.EGL14
import android.opengl.EGLConfig
import android.opengl.EGLContext
import android.opengl.EGLDisplay
import android.opengl.EGLSurface
import android.opengl.GLES30
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.util.Log
import android.view.Surface
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry
import java.nio.ByteBuffer
import java.nio.ByteOrder

private const val TAG = "ToolpathGpu"
private const val VERTEX_BYTES = 16
private const val TRAVEL_FLOATS = 7

/** Flutter textures backed by hardware-rasterized, immutable toolpath meshes. */
class ToolpathGpu(
    messenger: BinaryMessenger,
    private val textures: TextureRegistry,
) : MethodChannel.MethodCallHandler {
    private val channel = MethodChannel(messenger, "plate_studio/toolpath_gpu")
    private val main = Handler(Looper.getMainLooper())
    private val workerThread = lazy { HandlerThread("ToolpathGpu").apply { start() } }
    private val worker by lazy { Handler(workerThread.value.looper) }
    private val sessions = mutableMapOf<Long, Session>()
    private var closingSessions = 0
    private var queuedMeshBytes = 0L

    init {
        channel.setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val arguments = call.arguments as? Map<*, *>
        val id = when (val value = arguments?.get("id")) {
            is Int -> value.toLong()
            is Long -> value
            else -> null
        }
        val session = sessions[id]
        when (call.method) {
            "create" -> {
                val size = parseSize(arguments)
                if (size == null || sessions.size + closingSessions >= MAX_SESSIONS) {
                    result.success(null)
                } else {
                    create(size, result)
                }
            }
            "meshBudget" -> {
                val runtime = Runtime.getRuntime()
                val available = runtime.maxMemory() - (runtime.totalMemory() - runtime.freeMemory())
                result.success((available - 32L * 1024 * 1024).coerceIn(0L, MAX_MESH_BYTES))
            }
            "upload" -> {
                val vertices = arguments?.get("vertices") as? ByteArray
                val indices = arguments?.get("indices") as? IntArray
                val travelArgument = arguments?.get("travels")
                val travels = travelArgument as? FloatArray
                if (session == null || vertices == null || indices == null ||
                    vertices.size % VERTEX_BYTES != 0 || indices.size % 3 != 0 ||
                    (travelArgument != null && travels == null) ||
                    (travels != null && travels.size % TRAVEL_FLOATS != 0) ||
                    vertices.size.toLong() + indices.size.toLong() * Int.SIZE_BYTES +
                        (travels?.size ?: 0).toLong() * Float.SIZE_BYTES > MAX_MESH_BYTES
                ) {
                    result.success(false)
                } else {
                    session.upload(vertices, indices, travels, result)
                }
            }
            "render" -> {
                val transform = arguments?.get("transform") as? FloatArray
                val first = arguments?.get("first") as? Int
                val count = arguments?.get("count") as? Int
                val travelFirst = (arguments?.get("travelFirst") ?: 0) as? Int
                val travelCount = (arguments?.get("travelCount") ?: 0) as? Int
                val travelScale = (arguments?.get("travelScale") ?: 0.0) as? Double
                val travelMinWidth = (arguments?.get("travelMinWidth") ?: 0.0) as? Double
                val size = if (arguments?.containsKey("width") == true || arguments?.containsKey("height") == true) {
                    parseSize(arguments)
                } else {
                    session?.requestedSize
                }
                if (session == null || size == null || transform == null || transform.size != 16 ||
                    !transform.all { it.isFinite() } || first == null || count == null ||
                    first % 3 != 0 || count % 3 != 0 ||
                    travelFirst == null || travelCount == null ||
                    travelScale == null || travelScale < 0 || !travelScale.toFloat().isFinite() ||
                    travelMinWidth == null || travelMinWidth < 0 || !travelMinWidth.toFloat().isFinite() ||
                    (travelCount > 0 &&
                        (arguments["travelScale"] == null || arguments["travelMinWidth"] == null))
                ) {
                    result.success(false)
                } else {
                    session.render(
                        Frame(
                            transform, first, count, travelFirst, travelCount,
                            travelScale.toFloat(), travelMinWidth.toFloat(), size,
                        ),
                        result,
                    )
                }
            }
            "dispose" -> {
                if (id != null) sessions.remove(id)?.close()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private data class Size(val width: Int, val height: Int)

    private fun parseSize(arguments: Map<*, *>?): Size? {
        val width = arguments?.get("width") as? Int ?: return null
        val height = arguments["height"] as? Int ?: return null
        return if (width in 1..MAX_SIDE && height in 1..MAX_SIDE && width.toLong() * height <= MAX_PIXELS) {
            Size(width, height)
        } else {
            null
        }
    }

    private fun create(size: Size, result: MethodChannel.Result) {
        var producer: TextureRegistry.SurfaceProducer? = null
        try {
            // Preview textures must retain the most recent image when the app is backgrounded.
            producer = textures.createSurfaceProducer(TextureRegistry.SurfaceLifecycle.manual)
            producer.setSize(size.width, size.height)
            val surface = producer.surface
            val session = Session(producer, size)
            producer.setCallback(session)
            sessions[producer.id()] = session
            session.initialize(surface, result)
        } catch (error: RuntimeException) {
            Log.w(TAG, "Could not create toolpath texture", error)
            producer?.let { sessions.remove(it.id())?.close() ?: releaseProducer(it) }
            result.success(null)
        } catch (error: OutOfMemoryError) {
            Log.w(TAG, "Could not allocate toolpath texture", error)
            producer?.let { sessions.remove(it.id())?.close() ?: releaseProducer(it) }
            result.success(null)
        }
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        sessions.values.forEach { it.close() }
        sessions.clear()
        if (workerThread.isInitialized()) workerThread.value.quitSafely()
    }

    private fun releaseProducer(producer: TextureRegistry.SurfaceProducer) {
        try {
            producer.setCallback(null)
            producer.release()
        } catch (error: RuntimeException) {
            Log.w(TAG, "Could not release toolpath texture", error)
        }
    }

    private data class Frame(
        val transform: FloatArray,
        val first: Int,
        val count: Int,
        val travelFirst: Int,
        val travelCount: Int,
        val travelScale: Float,
        val travelMinWidth: Float,
        val size: Size,
    )

    private data class RenderRequest(
        val frame: Frame,
        val generation: Int,
        val results: List<MethodChannel.Result>,
    )

    // Session state lives on the platform thread. The renderer is owned by the GPU worker.
    private inner class Session(
        private val producer: TextureRegistry.SurfaceProducer,
        initialSize: Size,
    ) : TextureRegistry.SurfaceProducer.Callback {
        private val renderer = ToolpathRenderer(initialSize.width, initialSize.height)
        var requestedSize = initialSize
            private set
        @Volatile private var closed = false
        private var initialized = false
        private var surfaceAvailable = true
        private var meshIndexCount: Int? = null
        private var travelInstanceCount = 0
        private var uploading = false
        private var generation = 0
        private var rendering = false
        private var pending: RenderRequest? = null
        private var lastFrame: Frame? = null

        fun initialize(surface: Surface, result: MethodChannel.Result) {
            worker.post {
                val success = !closed && renderer.initialize(surface)
                main.post {
                    if (closed) {
                        result.success(null)
                    } else if (success) {
                        initialized = true
                        result.success(producer.id())
                    } else {
                        sessions.remove(producer.id())
                        close()
                        result.success(null)
                    }
                }
            }
        }

        fun upload(vertices: ByteArray, indices: IntArray, travels: FloatArray?, result: MethodChannel.Result) {
            val bytes = vertices.size.toLong() + indices.size.toLong() * Int.SIZE_BYTES +
                (travels?.size ?: 0).toLong() * Float.SIZE_BYTES
            if (closed || !initialized || uploading || queuedMeshBytes + bytes > MAX_MESH_BYTES) {
                result.success(false)
                return
            }
            uploading = true
            queuedMeshBytes += bytes
            val count = indices.size
            val instances = (travels?.size ?: 0) / TRAVEL_FLOATS
            generation++
            lastFrame = null
            cancelPending()
            worker.post {
                val success = !closed && renderer.upload(vertices, indices, travels)
                main.post {
                    uploading = false
                    queuedMeshBytes -= bytes
                    meshIndexCount = if (success) count else null
                    travelInstanceCount = if (success) instances else 0
                    result.success(!closed && success)
                }
            }
        }

        fun render(frame: Frame, result: MethodChannel.Result?) {
            val size = meshIndexCount
            if (closed || !initialized || !surfaceAvailable || uploading ||
                size == null || frame.first < 0 || frame.count < 0 || frame.first > size - frame.count ||
                frame.travelFirst < 0 || frame.travelCount < 0 ||
                frame.travelFirst > travelInstanceCount - frame.travelCount
            ) {
                result?.success(false)
                return
            }
            // Coalesce the latest pose and dimensions before acquiring a surface. Complete
            // superseded requests when the coalesced frame has actually been presented.
            val waiters = pending?.results.orEmpty()
            if (result != null && waiters.size >= MAX_RENDER_WAITERS) {
                result.success(false)
                return
            }
            val request = RenderRequest(frame, generation, waiters + listOfNotNull(result))
            requestedSize = frame.size
            lastFrame = frame
            if (rendering) {
                pending = request
            } else {
                draw(request)
            }
        }

        private fun draw(request: RenderRequest) {
            rendering = true
            val frame = request.frame
            // SurfaceProducer is owned by the platform thread. Resize it only between
            // actual draws so an in-flight swap cannot race a camera-driven size change.
            val surface = try {
                if (producer.width != frame.size.width || producer.height != frame.size.height) {
                    producer.setSize(frame.size.width, frame.size.height)
                }
                producer.surface
            } catch (error: RuntimeException) {
                Log.w(TAG, "Could not obtain toolpath surface", error)
                null
            } catch (error: OutOfMemoryError) {
                Log.w(TAG, "Could not allocate toolpath surface", error)
                null
            }
            if (surface == null || closed || !surfaceAvailable || request.generation != generation) {
                completeDraw(request, false)
                return
            }
            worker.post {
                val success = !closed && renderer.draw(
                    surface, frame.size.width, frame.size.height, frame.transform, frame.first, frame.count,
                    frame.travelFirst, frame.travelCount, frame.travelScale, frame.travelMinWidth,
                )
                main.post { completeDraw(request, success) }
            }
        }

        private fun completeDraw(request: RenderRequest, success: Boolean) {
            rendering = false
            val presented = !closed && surfaceAvailable && request.generation == generation && success
            request.results.forEach { it.success(presented) }
            val next = pending
            pending = null
            if (!closed && surfaceAvailable && next != null) draw(next)
            else next?.results?.forEach { it.success(false) }
        }

        override fun onSurfaceCleanup() {
            if (closed) return
            surfaceAvailable = false
            generation++
            cancelPending()
            worker.post { renderer.releaseWindow() }
        }

        override fun onSurfaceAvailable() {
            if (closed) return
            surfaceAvailable = true
            lastFrame?.let { render(it, null) }
        }

        private fun cancelPending() {
            pending?.results?.forEach { it.success(false) }
            pending = null
        }

        fun close() {
            if (closed) return
            closed = true
            cancelPending()
            // Unregister while the Flutter engine is still attached to its platform thread.
            // Invalidating a Surface during a swap makes that swap fail on the worker.
            releaseProducer(producer)
            if (workerThread.isInitialized()) {
                closingSessions++
                worker.post {
                    renderer.dispose()
                    main.post { closingSessions-- }
                }
            }
        }
    }

    private companion object {
        const val MAX_SIDE = 4096
        const val MAX_SESSIONS = 4
        const val MAX_PIXELS = 8L * 1024 * 1024
        const val MAX_MESH_BYTES = 256L * 1024 * 1024
        const val MAX_RENDER_WAITERS = 32
    }
}

/** Selects a GPU backend on the worker without retaining the uploaded mesh arrays. */
private class ToolpathRenderer(private var width: Int, private var height: Int) {
    private var vulkanHandle = 0L
    private var egl: ToolpathEglRenderer? = null
    private var surface: Surface? = null
    private var reportedBackend: String? = null

    fun initialize(surface: Surface): Boolean {
        if (ByteOrder.nativeOrder() != ByteOrder.LITTLE_ENDIAN) return false
        this.surface = surface
        vulkanHandle = vulkanCall("initialize", 0L) {
            ToolpathVulkan.nativeCreate(surface, width, height)
        }
        if (vulkanHandle != 0L) return true
        return initializeEgl(surface)
    }

    private fun initializeEgl(surface: Surface?): Boolean = try {
        val window = surface?.takeIf { it.isValid }
        val renderer = ToolpathEglRenderer(width, height)
        if (renderer.initialize(window)) {
            egl = renderer
            true
        } else {
            renderer.dispose()
            false
        }
    } catch (error: RuntimeException) {
        Log.w(TAG, "Could not initialize OpenGL ES toolpath preview", error)
        false
    } catch (error: OutOfMemoryError) {
        Log.w(TAG, "Could not allocate resources for OpenGL ES toolpath preview", error)
        false
    }

    fun upload(vertices: ByteArray, indices: IntArray, travels: FloatArray?): Boolean {
        if (!validateMesh(vertices, indices, travels)) return false
        if (vulkanHandle != 0L) {
            val uploaded = vulkanCall("upload", false) {
                ToolpathVulkan.nativeUpload(vulkanHandle, vertices, indices, travels)
            }
            if (uploaded) {
                reportBackend("Vulkan")
                return true
            }
            // Retry while the validated mesh is still in the worker's upload request.
            destroyVulkan()
        }
        if (egl == null && !initializeEgl(surface)) return false
        val success = egl?.upload(vertices, indices, travels) == true
        if (success) reportBackend("OpenGL ES")
        return success
    }

    fun draw(
        surface: Surface,
        width: Int,
        height: Int,
        transform: FloatArray,
        first: Int,
        count: Int,
        travelFirst: Int,
        travelCount: Int,
        travelScale: Float,
        travelMinWidth: Float,
    ): Boolean {
        this.surface = surface
        this.width = width
        this.height = height
        if (vulkanHandle != 0L) {
            // Mesh data is resident on the GPU. Flutter's CPU preview handles render failures.
            return vulkanCall("render", false) {
                ToolpathVulkan.nativeDraw(
                    vulkanHandle, surface, width, height, transform, first, count,
                    travelFirst, travelCount, travelScale, travelMinWidth,
                )
            }
        }
        return egl?.draw(
            surface, width, height, transform, first, count, travelFirst, travelCount, travelScale, travelMinWidth,
        ) == true
    }

    fun releaseWindow() {
        surface = null
        if (vulkanHandle != 0L) {
            vulkanCall("release window", Unit) { ToolpathVulkan.nativeReleaseWindow(vulkanHandle) }
        }
        egl?.releaseWindow()
    }

    fun dispose() {
        surface = null
        destroyVulkan()
        egl?.dispose()
        egl = null
    }

    private fun destroyVulkan() {
        val handle = vulkanHandle
        if (handle == 0L) return
        vulkanHandle = 0L
        vulkanCall("destroy", Unit) { ToolpathVulkan.nativeDestroy(handle) }
    }

    private fun reportBackend(name: String) {
        val previous = reportedBackend
        if (previous == null) {
            Log.i(TAG, "Toolpath preview backend: $name")
        } else if (previous != name) {
            Log.w(TAG, "Toolpath preview switched to $name")
        }
        reportedBackend = name
    }

    private inline fun <T> vulkanCall(operation: String, fallback: T, action: () -> T): T = try {
        action()
    } catch (error: LinkageError) {
        Log.w(TAG, "Could not $operation Vulkan toolpath preview", error)
        fallback
    } catch (error: RuntimeException) {
        Log.w(TAG, "Could not $operation Vulkan toolpath preview", error)
        fallback
    } catch (error: OutOfMemoryError) {
        Log.w(TAG, "Could not allocate resources to $operation Vulkan toolpath preview", error)
        fallback
    }

    // Input geometry is checked once on the worker, before either backend receives it.
    private fun validateMesh(vertices: ByteArray, indices: IntArray, travels: FloatArray?): Boolean = try {
        val vertexCount = vertices.size / VERTEX_BYTES
        check(indices.all { it >= 0 && it < vertexCount }) { "Invalid toolpath mesh indices" }
        val vertexData = ByteBuffer.wrap(vertices).order(ByteOrder.LITTLE_ENDIAN)
        for (offset in vertices.indices step VERTEX_BYTES) {
            check(vertexData.getFloat(offset).isFinite() &&
                vertexData.getFloat(offset + 4).isFinite() &&
                vertexData.getFloat(offset + 8).isFinite()
            ) { "Invalid toolpath mesh position" }
        }
        if (travels != null) {
            check(travels.all { it.isFinite() }) { "Invalid toolpath travel move" }
            for (offset in 6 until travels.size step TRAVEL_FLOATS) {
                check(travels[offset] >= 0) { "Invalid toolpath travel width" }
            }
        }
        true
    } catch (error: RuntimeException) {
        Log.w(TAG, "Could not validate toolpath mesh", error)
        false
    } catch (error: OutOfMemoryError) {
        Log.w(TAG, "Could not allocate resources to validate toolpath mesh", error)
        false
    }
}

/** An EGL ES 3.0 renderer. All calls are made from the same GPU worker thread. */
private class ToolpathEglRenderer(private var width: Int, private var height: Int) {
    private var display: EGLDisplay = EGL14.EGL_NO_DISPLAY
    private var displayInitialized = false
    private var context: EGLContext = EGL14.EGL_NO_CONTEXT
    private var pbuffer: EGLSurface = EGL14.EGL_NO_SURFACE
    private var window: EGLSurface = EGL14.EGL_NO_SURFACE
    private var config: EGLConfig? = null
    private var nativeWindow: Surface? = null
    private var boundSurface: EGLSurface = EGL14.EGL_NO_SURFACE
    private var program = 0
    private var transformUniform = -1
    private var travelProgram = 0
    private var travelTransformUniform = -1
    private var viewportUniform = -1
    private var travelScaleUniform = -1
    private var travelMinWidthUniform = -1
    private val buffers = IntArray(3)
    private val vaos = IntArray(2)
    private val discardDepth = intArrayOf(GLES30.GL_DEPTH)
    private val staging by lazy { ByteBuffer.allocateDirect(1024 * 1024).order(ByteOrder.nativeOrder()) }
    private val stagingIndices by lazy {
        val buffer = staging.duplicate().order(ByteOrder.nativeOrder())
        buffer.clear()
        buffer.asIntBuffer()
    }
    private val stagingTravels by lazy {
        val buffer = staging.duplicate().order(ByteOrder.nativeOrder())
        buffer.clear()
        buffer.asFloatBuffer()
    }
    private var indexCount: Int? = null
    private var travelInstanceCount = 0
    private var travelAttributeFirst = -1

    fun initialize(surface: Surface?): Boolean = guarded("initialize") {
        display = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY)
        check(display != EGL14.EGL_NO_DISPLAY)
        val version = IntArray(2)
        checkEgl(EGL14.eglInitialize(display, version, 0, version, 1), "eglInitialize")
        displayInitialized = true
        checkEgl(EGL14.eglBindAPI(EGL14.EGL_OPENGL_ES_API), "eglBindAPI")
        config = chooseConfig() ?: error("No RGBA8/depth24 ES3 EGL configuration")
        context = EGL14.eglCreateContext(
            display, config, EGL14.EGL_NO_CONTEXT,
            intArrayOf(EGL14.EGL_CONTEXT_CLIENT_VERSION, 3, EGL14.EGL_NONE), 0,
        )
        checkEgl(context != EGL14.EGL_NO_CONTEXT, "eglCreateContext")
        pbuffer = EGL14.eglCreatePbufferSurface(
            display, config, intArrayOf(EGL14.EGL_WIDTH, 1, EGL14.EGL_HEIGHT, 1, EGL14.EGL_NONE), 0,
        )
        checkEgl(pbuffer != EGL14.EGL_NO_SURFACE, "eglCreatePbufferSurface")
        if (surface != null) makeWindowCurrent(surface) else makeCurrent(pbuffer)
        val depthBits = IntArray(1)
        GLES30.glGetIntegerv(GLES30.GL_DEPTH_BITS, depthBits, 0)
        check(depthBits[0] >= 24) { "Insufficient toolpath depth buffer precision" }
        program = createProgram(VERTEX_SHADER, FRAGMENT_SHADER)
        transformUniform = GLES30.glGetUniformLocation(program, "uTransform")
        check(transformUniform >= 0)
        travelProgram = createProgram(TRAVEL_VERTEX_SHADER, TRAVEL_FRAGMENT_SHADER)
        travelTransformUniform = GLES30.glGetUniformLocation(travelProgram, "uTransform")
        viewportUniform = GLES30.glGetUniformLocation(travelProgram, "uViewport")
        travelScaleUniform = GLES30.glGetUniformLocation(travelProgram, "uScale")
        travelMinWidthUniform = GLES30.glGetUniformLocation(travelProgram, "uMinWidth")
        check(travelTransformUniform >= 0 && viewportUniform >= 0 &&
            travelScaleUniform >= 0 && travelMinWidthUniform >= 0)
        GLES30.glGenVertexArrays(vaos.size, vaos, 0)
        GLES30.glGenBuffers(buffers.size, buffers, 0)
        check(vaos.all { it != 0 } && buffers.all { it != 0 })

        GLES30.glUseProgram(travelProgram)
        GLES30.glUniform2f(viewportUniform, width.toFloat(), height.toFloat())
        GLES30.glBindVertexArray(vaos[1])
        GLES30.glBindBuffer(GLES30.GL_ARRAY_BUFFER, buffers[2])
        setTravelAttributeFirst(0)
        for (attribute in 0..2) {
            GLES30.glEnableVertexAttribArray(attribute)
            GLES30.glVertexAttribDivisor(attribute, 1)
        }

        // The extrusion pipeline stays bound between frames when travel is hidden.
        GLES30.glUseProgram(program)
        GLES30.glBindVertexArray(vaos[0])
        GLES30.glBindBuffer(GLES30.GL_ARRAY_BUFFER, buffers[0])
        GLES30.glVertexAttribPointer(0, 3, GLES30.GL_FLOAT, false, VERTEX_BYTES, 0)
        GLES30.glEnableVertexAttribArray(0)
        GLES30.glVertexAttribPointer(1, 4, GLES30.GL_UNSIGNED_BYTE, true, VERTEX_BYTES, 12)
        GLES30.glEnableVertexAttribArray(1)
        GLES30.glBindBuffer(GLES30.GL_ELEMENT_ARRAY_BUFFER, buffers[1])
        GLES30.glViewport(0, 0, width, height)
        GLES30.glClearColor(0f, 0f, 0f, 0f)
        GLES30.glClearDepthf(1f)
        GLES30.glEnable(GLES30.GL_DEPTH_TEST)
        GLES30.glDepthFunc(GLES30.GL_LEQUAL)
        GLES30.glDepthMask(true)
        GLES30.glDisable(GLES30.GL_CULL_FACE)
        GLES30.glDisable(GLES30.GL_BLEND)
        GLES30.glBlendFunc(GLES30.GL_ONE, GLES30.GL_ONE_MINUS_SRC_ALPHA)
        GLES30.glDisable(GLES30.GL_DITHER)
        checkGl("initialize GL")
    }

    private fun chooseConfig(): EGLConfig? {
        val attributes = intArrayOf(
            EGL14.EGL_SURFACE_TYPE, EGL14.EGL_WINDOW_BIT or EGL14.EGL_PBUFFER_BIT,
            EGL14.EGL_RENDERABLE_TYPE, 0x0040, // EGL_OPENGL_ES3_BIT_KHR
            EGL14.EGL_RED_SIZE, 8,
            EGL14.EGL_GREEN_SIZE, 8,
            EGL14.EGL_BLUE_SIZE, 8,
            EGL14.EGL_ALPHA_SIZE, 8,
            EGL14.EGL_DEPTH_SIZE, 24,
            EGL14.EGL_SAMPLE_BUFFERS, 0,
            EGL14.EGL_NONE,
        )
        val configs = arrayOfNulls<EGLConfig>(1)
        val count = IntArray(1)
        return if (EGL14.eglChooseConfig(display, attributes, 0, configs, 0, 1, count, 0) && count[0] > 0) {
            configs[0]
        } else {
            null
        }
    }

    private fun bind(surface: EGLSurface): Boolean {
        if (currentRenderer.get() === this && boundSurface == surface) return true
        if (!EGL14.eglMakeCurrent(display, surface, surface, context)) return false
        currentRenderer.set(this)
        boundSurface = surface
        return true
    }

    private fun makeCurrent(surface: EGLSurface) {
        checkEgl(bind(surface), "eglMakeCurrent")
    }

    private fun makeWindowCurrent(surface: Surface) {
        if (nativeWindow !== surface || window == EGL14.EGL_NO_SURFACE) {
            releaseWindow()
            check(surface.isValid) { "Invalid toolpath surface" }
            window = EGL14.eglCreateWindowSurface(display, config, surface, intArrayOf(EGL14.EGL_NONE), 0)
            checkEgl(window != EGL14.EGL_NO_SURFACE, "eglCreateWindowSurface")
            nativeWindow = surface
            makeCurrent(window)
            // Confirm the window really has the requested physical pixel size.
            // A smaller viewport alone would still require full-size color and depth buffers.
            val dimension = IntArray(1)
            val correctSize = EGL14.eglQuerySurface(display, window, EGL14.EGL_WIDTH, dimension, 0) &&
                dimension[0] == width &&
                EGL14.eglQuerySurface(display, window, EGL14.EGL_HEIGHT, dimension, 0) &&
                dimension[0] == height
            if (!correctSize) {
                releaseWindow()
                error("Unexpected toolpath surface size")
            }
            // Flutter drives frame pacing. Keep the producer free to deliver the newest camera pose.
            if (!EGL14.eglSwapInterval(display, 0)) EGL14.eglGetError()
        } else {
            makeCurrent(window)
        }
    }

    fun upload(vertices: ByteArray, indices: IntArray, travels: FloatArray?): Boolean = guarded("upload") {
        indexCount = null
        // The small pbuffer also allows uploads when the producer's window has been reset.
        makeCurrent(pbuffer)
        GLES30.glBindBuffer(GLES30.GL_ARRAY_BUFFER, buffers[0])
        GLES30.glBufferData(GLES30.GL_ARRAY_BUFFER, vertices.size, null, GLES30.GL_STATIC_DRAW)
        GLES30.glBufferData(GLES30.GL_ELEMENT_ARRAY_BUFFER, indices.size * Int.SIZE_BYTES, null, GLES30.GL_STATIC_DRAW)
        checkGl("allocate mesh")
        var offset = 0
        // A reusable staging buffer keeps large geometry uploads off the Java heap and avoids
        // allocating an additional direct buffer as large as the entire payload.
        while (offset < vertices.size) {
            val count = minOf(staging.capacity(), vertices.size - offset)
            staging.clear()
            staging.put(vertices, offset, count).flip()
            GLES30.glBufferSubData(GLES30.GL_ARRAY_BUFFER, offset, count, staging)
            offset += count
        }
        offset = 0
        while (offset < indices.size) {
            val count = minOf(stagingIndices.capacity(), indices.size - offset)
            stagingIndices.clear()
            stagingIndices.put(indices, offset, count).flip()
            GLES30.glBufferSubData(
                GLES30.GL_ELEMENT_ARRAY_BUFFER, offset * Int.SIZE_BYTES, count * Int.SIZE_BYTES, stagingIndices,
            )
            offset += count
        }
        if (travels != null && travels.isNotEmpty()) {
            GLES30.glBindBuffer(GLES30.GL_ARRAY_BUFFER, buffers[2])
            GLES30.glBufferData(GLES30.GL_ARRAY_BUFFER, travels.size * Float.SIZE_BYTES, null, GLES30.GL_STATIC_DRAW)
            checkGl("allocate travel moves")
            offset = 0
            while (offset < travels.size) {
                val count = minOf(stagingTravels.capacity(), travels.size - offset)
                stagingTravels.clear()
                stagingTravels.put(travels, offset, count).flip()
                GLES30.glBufferSubData(
                    GLES30.GL_ARRAY_BUFFER, offset * Float.SIZE_BYTES, count * Float.SIZE_BYTES, stagingTravels,
                )
                offset += count
            }
        } else if (travelInstanceCount > 0) {
            GLES30.glBindBuffer(GLES30.GL_ARRAY_BUFFER, buffers[2])
            GLES30.glBufferData(GLES30.GL_ARRAY_BUFFER, 0, null, GLES30.GL_STATIC_DRAW)
        }
        checkGl("upload mesh")
        indexCount = indices.size
        travelInstanceCount = (travels?.size ?: 0) / TRAVEL_FLOATS
    }

    fun draw(
        surface: Surface,
        width: Int,
        height: Int,
        transform: FloatArray,
        first: Int,
        count: Int,
        travelFirst: Int,
        travelCount: Int,
        travelScale: Float,
        travelMinWidth: Float,
    ): Boolean = guarded("render") {
        val size = requireNotNull(indexCount)
        check(first >= 0 && count >= 0 && first <= size - count)
        check(travelFirst >= 0 && travelCount >= 0 && travelFirst <= travelInstanceCount - travelCount)
        if (this.width != width || this.height != height) {
            // Recreate only the EGL window surface. Its context, programs and mesh
            // buffers are kept resident even on SurfaceTexture-based devices.
            releaseWindow()
            this.width = width
            this.height = height
        }
        makeWindowCurrent(surface)
        GLES30.glViewport(0, 0, width, height)
        GLES30.glClear(GLES30.GL_COLOR_BUFFER_BIT or GLES30.GL_DEPTH_BUFFER_BIT)
        if (count > 0) {
            GLES30.glUniformMatrix4fv(transformUniform, 1, false, transform, 0)
            GLES30.glDrawElements(GLES30.GL_TRIANGLES, count, GLES30.GL_UNSIGNED_INT, first * Int.SIZE_BYTES)
        }
        if (travelCount > 0) {
            GLES30.glUseProgram(travelProgram)
            GLES30.glUniformMatrix4fv(travelTransformUniform, 1, false, transform, 0)
            GLES30.glUniform2f(viewportUniform, width.toFloat(), height.toFloat())
            GLES30.glUniform1f(travelScaleUniform, travelScale)
            GLES30.glUniform1f(travelMinWidthUniform, travelMinWidth)
            GLES30.glBindVertexArray(vaos[1])
            if (travelFirst != travelAttributeFirst) {
                GLES30.glBindBuffer(GLES30.GL_ARRAY_BUFFER, buffers[2])
                setTravelAttributeFirst(travelFirst)
            }
            // Disabling the depth test also disables depth writes.
            GLES30.glDisable(GLES30.GL_DEPTH_TEST)
            GLES30.glEnable(GLES30.GL_BLEND)
            GLES30.glDrawArraysInstanced(GLES30.GL_TRIANGLE_STRIP, 0, 4, travelCount)
            GLES30.glDisable(GLES30.GL_BLEND)
            GLES30.glEnable(GLES30.GL_DEPTH_TEST)
            GLES30.glBindVertexArray(vaos[0])
            GLES30.glUseProgram(program)
        }
        // The depth buffer has no consumers after rasterization. On tile-based
        // GPUs this avoids storing it to memory before handing off the color image.
        GLES30.glInvalidateFramebuffer(GLES30.GL_FRAMEBUFFER, 1, discardDepth, 0)
        checkGl("draw mesh")
        checkEgl(EGL14.eglSwapBuffers(display, window), "eglSwapBuffers")
    }

    private fun setTravelAttributeFirst(first: Int) {
        val offset = first * TRAVEL_BYTES
        GLES30.glVertexAttribPointer(0, 3, GLES30.GL_FLOAT, false, TRAVEL_BYTES, offset)
        GLES30.glVertexAttribPointer(1, 3, GLES30.GL_FLOAT, false, TRAVEL_BYTES, offset + 12)
        GLES30.glVertexAttribPointer(2, 1, GLES30.GL_FLOAT, false, TRAVEL_BYTES, offset + 24)
        travelAttributeFirst = first
    }

    fun releaseWindow() {
        if (window == EGL14.EGL_NO_SURFACE) return
        if (currentRenderer.get() === this && boundSurface == window && !bind(pbuffer)) {
            unbind()
        }
        EGL14.eglDestroySurface(display, window)
        window = EGL14.EGL_NO_SURFACE
        nativeWindow = null
    }

    private fun unbind() {
        EGL14.eglMakeCurrent(display, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT)
        currentRenderer.remove()
        boundSurface = EGL14.EGL_NO_SURFACE
    }

    fun dispose() {
        if (!displayInitialized) return
        releaseWindow()
        if (context != EGL14.EGL_NO_CONTEXT) {
            if (pbuffer != EGL14.EGL_NO_SURFACE && bind(pbuffer)) {
                GLES30.glDeleteBuffers(buffers.size, buffers, 0)
                GLES30.glDeleteVertexArrays(vaos.size, vaos, 0)
                if (program != 0) GLES30.glDeleteProgram(program)
                if (travelProgram != 0) GLES30.glDeleteProgram(travelProgram)
            }
            if (currentRenderer.get() === this) unbind()
            EGL14.eglDestroyContext(display, context)
            context = EGL14.EGL_NO_CONTEXT
        }
        if (pbuffer != EGL14.EGL_NO_SURFACE) {
            EGL14.eglDestroySurface(display, pbuffer)
            pbuffer = EGL14.EGL_NO_SURFACE
        }
        EGL14.eglTerminate(display)
        displayInitialized = false
        display = EGL14.EGL_NO_DISPLAY
    }

    private fun createProgram(vertexSource: String, fragmentSource: String): Int {
        val shaders = IntArray(2)
        var candidate = 0
        try {
            shaders[0] = compileShader(GLES30.GL_VERTEX_SHADER, vertexSource)
            shaders[1] = compileShader(GLES30.GL_FRAGMENT_SHADER, fragmentSource)
            candidate = GLES30.glCreateProgram()
            check(candidate != 0) { "Could not create toolpath shader program" }
            shaders.forEach { GLES30.glAttachShader(candidate, it) }
            GLES30.glLinkProgram(candidate)
            val linked = IntArray(1)
            GLES30.glGetProgramiv(candidate, GLES30.GL_LINK_STATUS, linked, 0)
            check(linked[0] == GLES30.GL_TRUE) { GLES30.glGetProgramInfoLog(candidate) }
            return candidate
        } catch (error: RuntimeException) {
            if (candidate != 0) GLES30.glDeleteProgram(candidate)
            throw error
        } finally {
            shaders.filter { it != 0 }.forEach { GLES30.glDeleteShader(it) }
        }
    }

    private fun compileShader(type: Int, source: String): Int {
        val shader = GLES30.glCreateShader(type)
        check(shader != 0) { "Could not create toolpath shader" }
        GLES30.glShaderSource(shader, source)
        GLES30.glCompileShader(shader)
        val compiled = IntArray(1)
        GLES30.glGetShaderiv(shader, GLES30.GL_COMPILE_STATUS, compiled, 0)
        if (compiled[0] != GLES30.GL_TRUE) {
            val log = GLES30.glGetShaderInfoLog(shader)
            GLES30.glDeleteShader(shader)
            error(log)
        }
        return shader
    }

    private inline fun guarded(operation: String, action: () -> Unit): Boolean = try {
        action()
        true
    } catch (error: RuntimeException) {
        Log.w(TAG, "Could not $operation toolpath preview", error)
        false
    } catch (error: OutOfMemoryError) {
        Log.w(TAG, "Could not allocate resources to $operation toolpath preview", error)
        false
    }

    private fun checkEgl(success: Boolean, operation: String) {
        check(success) { "$operation failed with EGL error 0x${EGL14.eglGetError().toString(16)}" }
    }

    private fun checkGl(operation: String) {
        val error = GLES30.glGetError()
        check(error == GLES30.GL_NO_ERROR) { "$operation failed with GL error 0x${error.toString(16)}" }
    }

    private companion object {
        // All of our EGL calls are made on private worker threads. A different
        // session on the same thread can replace the current context.
        val currentRenderer = ThreadLocal<ToolpathEglRenderer>()
        const val TRAVEL_BYTES = TRAVEL_FLOATS * Float.SIZE_BYTES
        const val VERTEX_SHADER = """#version 300 es
            layout(location = 0) in vec3 aPosition;
            layout(location = 1) in vec4 aColor;
            uniform mat4 uTransform;
            out mediump vec4 vColor;
            void main() {
                vec4 clip = uTransform * vec4(aPosition, 1.0);
                // The shared transform uses [0,1] clip depth; OpenGL expects [-1,1].
                gl_Position = vec4(clip.xy, 2.0 * clip.z - clip.w, clip.w);
                vColor = aColor;
            }
        """
        const val FRAGMENT_SHADER = """#version 300 es
            precision mediump float;
            in mediump vec4 vColor;
            out vec4 fragmentColor;
            void main() {
                fragmentColor = vec4(vColor.rgb, 1.0);
            }
        """
        const val TRAVEL_VERTEX_SHADER = """#version 300 es
            layout(location = 0) in vec3 aStart;
            layout(location = 1) in vec3 aEnd;
            layout(location = 2) in float aWidth;
            uniform mat4 uTransform;
            uniform vec2 uViewport;
            uniform float uScale;
            uniform float uMinWidth;
            out highp vec2 vLocal;
            flat out highp float vLength;
            flat out highp float vRadius;
            void main() {
                vec4 clipStart = uTransform * vec4(aStart, 1.0);
                vec4 clipEnd = uTransform * vec4(aEnd, 1.0);
                vec2 halfViewport = uViewport * 0.5;
                vec2 start = (clipStart.xy / clipStart.w) * halfViewport;
                vec2 end = (clipEnd.xy / clipEnd.w) * halfViewport;
                vec2 delta = end - start;
                float segmentLength = length(delta);
                vec2 tangent = segmentLength > 0.0 ? delta / segmentLength : vec2(1.0, 0.0);
                vec2 perpendicular = vec2(-tangent.y, tangent.x);
                float radius = 0.5 * max(uMinWidth, uScale * aWidth);
                float extent = radius + 0.5;
                bool atEnd = (gl_VertexID & 1) != 0;
                float along = atEnd ? extent : -extent;
                float y = gl_VertexID < 2 ? -extent : extent;
                vLocal = vec2(atEnd ? segmentLength + extent : -extent, y);
                vLength = segmentLength;
                vRadius = radius;
                vec2 position = (atEnd ? end : start) + along * tangent + y * perpendicular;
                gl_Position = vec4(position / halfViewport, 0.0, 1.0);
            }
        """
        const val TRAVEL_FRAGMENT_SHADER = """#version 300 es
            precision highp float;
            in highp vec2 vLocal;
            flat in highp float vLength;
            flat in highp float vRadius;
            out vec4 fragmentColor;
            void main() {
                float outside = max(0.0, max(-vLocal.x, vLocal.x - vLength));
                float distanceToSegment = length(vec2(outside, vLocal.y));
                float coverage = 1.0 - smoothstep(-0.5, 0.5, distanceToSegment - vRadius);
                vec3 color = vec3(96.0, 101.0, 109.0) / 255.0;
                fragmentColor = vec4(color * coverage, coverage);
            }
        """
    }
}
