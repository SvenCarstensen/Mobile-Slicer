package de.appcreation.mobileslicer

import android.content.Context
import android.graphics.BitmapFactory
import android.graphics.Color
import android.graphics.SurfaceTexture
import android.graphics.drawable.GradientDrawable
import android.opengl.EGL14
import android.opengl.EGLConfig
import android.opengl.EGLContext
import android.opengl.EGLDisplay
import android.opengl.EGLSurface
import android.opengl.GLES30
import android.opengl.GLUtils
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.text.TextUtils
import android.util.TypedValue
import android.view.GestureDetector
import android.view.Gravity
import android.view.HapticFeedbackConstants
import android.view.InputDevice
import android.view.MotionEvent
import android.view.ScaleGestureDetector
import android.view.TextureView
import android.view.View
import android.view.ViewConfiguration
import android.widget.FrameLayout
import android.widget.TextView
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.FloatBuffer
import java.util.Collections
import java.util.WeakHashMap
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicLong
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min

class OpenGLViewportFactory(
    private val messenger: BinaryMessenger,
) : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, viewId: Int, args: Any?): PlatformView =
        OpenGLViewport(context, viewId, args, messenger)
}

/**
 * Android OpenGL ES 3.0 3D build-plate viewport with touch, stylus, and mouse controls,
 * direct transform/cut/connector gizmos, face painting, and floating object labels.
 */
class OpenGLViewport(
    private val context: Context,
    viewId: Int,
    args: Any?,
    messenger: BinaryMessenger,
) : PlatformView, MethodChannel.MethodCallHandler {

    private val density = context.resources.displayMetrics.density
    private val mainHandler = Handler(Looper.getMainLooper())
    private val swappedFrame = AtomicLong(0L)
    private var presentedFrame = 0L
    private val scene = PlateScene()
    private val sceneLock = Any()
    private val channel = MethodChannel(messenger, "plate_studio/viewport/$viewId")

    private val textureView = TextureView(context)
    private val gizmoView = GizmoOverlayView(context)
    private val objectLabels = HashMap<String, TextView>()
    private val renderer = EglViewportRenderer()

    private var movementEnabled = false
    private var showingPlateMenu = false
    private var pendingSelectedMove = false

    private enum class GestureMode { NONE, PENDING, ORBIT, MOVE, GIZMO, CUT_PLANE, CUT_CONNECTOR, PAINT, PINCH }
    private var gestureMode = GestureMode.NONE
    private var lastTouchX = 0f
    private var lastTouchY = 0f
    private var downTouchX = 0f
    private var downTouchY = 0f
    private var twoFingerLastX = 0f
    private var twoFingerLastY = 0f
    private var twoFingerActive = false
    private val viewConfiguration = ViewConfiguration.get(context)
    private val touchSlopDp = viewConfiguration.scaledTouchSlop / density
    private data class MousePan(var last: Pt, var anchor: Vec3? = null, var dragging: Boolean = false)
    private var mousePan: MousePan? = null
    private var mouseTouchDown = false
    private var suppressMouseGesture = false
    private var longPressRunnable: Runnable? = null
    private val resumeCallbacks = ArrayList<Runnable>()
    @Volatile private var disposed = false

    private val container = object : FrameLayout(context) {
        override fun onAttachedToWindow() {
            super.onAttachedToWindow()
            scheduleResumeRedraw()
        }

        override fun onWindowVisibilityChanged(visibility: Int) {
            super.onWindowVisibilityChanged(visibility)
            if (visibility == View.VISIBLE) {
                scheduleResumeRedraw()
            } else {
                mousePan = null
                mouseTouchDown = false
            }
        }

        override fun onWindowFocusChanged(hasWindowFocus: Boolean) {
            super.onWindowFocusChanged(hasWindowFocus)
            if (hasWindowFocus) {
                scheduleResumeRedraw()
            } else {
                mousePan = null
                mouseTouchDown = false
            }
        }

        override fun onTouchEvent(event: MotionEvent): Boolean =
            handleMousePan(event) || handleTouch(event)

        override fun onHoverEvent(event: MotionEvent): Boolean =
            handleMousePan(event) || super.onHoverEvent(event)

        override fun onGenericMotionEvent(event: MotionEvent): Boolean {
            if (event.actionMasked == MotionEvent.ACTION_SCROLL) {
                val steps = event.getAxisValue(MotionEvent.AXIS_VSCROLL)
                if (steps.isFinite() && steps != 0f) {
                    zoomAtPointer(toLogicalPt(event.x, event.y), steps)
                    return true
                }
            }
            if (handleMousePan(event)) return true
            if (event.actionButton == MotionEvent.BUTTON_SECONDARY ||
                (event.buttonState and MotionEvent.BUTTON_SECONDARY) != 0
            ) {
                return true
            }
            return super.onGenericMotionEvent(event)
        }
        override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
            super.onSizeChanged(w, h, oldw, oldh)
            if (w > 0 && h > 0) {
                mousePan = null
                synchronized(sceneLock) {
                    scene.cancelMove()
                    scene.gizmo.cancel()
                    scene.cutPlane.cancel()
                    scene.viewportAspect = w.toFloat() / h.toFloat()
                    scene.resetCamera()
                }
                requestFrame()
            }
        }
    }

    private val scaleDetector = ScaleGestureDetector(
        context,
        object : ScaleGestureDetector.SimpleOnScaleGestureListener() {
            override fun onScaleBegin(detector: ScaleGestureDetector): Boolean {
                cancelPendingLongPress()
                synchronized(sceneLock) {
                    scene.cancelPaint()
                    scene.cancelMove()
                    scene.gizmo.cancel()
                    scene.cutPlane.cancel()
                }
                gestureMode = GestureMode.PINCH
                return true
            }

            override fun onScale(detector: ScaleGestureDetector): Boolean {
                synchronized(sceneLock) {
                    scene.zoom(detector.scaleFactor)
                }
                requestFrame()
                return true
            }
        },
    )

    private val tapDetector = GestureDetector(
        context,
        object : GestureDetector.SimpleOnGestureListener() {
            override fun onSingleTapUp(e: MotionEvent): Boolean {
                if (gestureMode != GestureMode.PENDING) return false
                val pt = toLogicalPt(e.x, e.y)
                val size = logicalSize()
                var actionHit: PlateActionHit? = null
                var hitId: String? = null
                var hitPlate: Int? = null
                var prevActivePlate = 0
                synchronized(sceneLock) {
                    if (scene.cutPlane.state != null || scene.paintTool != "none") return@synchronized
                    actionHit = scene.pickPlateAction(pt, size, enabledOnly = true)
                    if (actionHit != null) return@synchronized
                    prevActivePlate = scene.activePlate
                    val hit = scene.pick(pt, size)
                    if (hit != null) {
                        hitId = hit.id
                        hitPlate = hit.plate
                        if (scene.activePlate != hit.plate) {
                            scene.activePlate = hit.plate
                            scene.plateIconVersion++
                        }
                        scene.selected = hit.id
                        if (hit.id !in scene.selectedIds) {
                            scene.selectedIds = setOf(hit.id)
                        }
                    } else {
                        val bedPlate = scene.pickPlate(pt, size)
                        if (bedPlate != null && bedPlate != prevActivePlate) {
                            hitPlate = bedPlate
                            scene.activePlate = bedPlate
                            scene.plateIconVersion++
                            scene.selected = null
                            scene.selectedIds = emptySet()
                        }
                    }
                }
                val action = actionHit
                if (action != null) {
                    channel.invokeMethod("plateAction", mapOf("plate" to action.plate, "action" to action.action))
                    return true
                }
                if (hitPlate != null && hitPlate != prevActivePlate) {
                    requestFrame()
                    channel.invokeMethod("selectPlate", mapOf("plate" to hitPlate, "objectId" to hitId))
                } else if (hitId != null) {
                    requestFrame()
                    channel.invokeMethod("selected", hitId)
                }
                return hitId != null || (hitPlate != null && hitPlate != prevActivePlate)
            }

            override fun onDoubleTap(e: MotionEvent): Boolean {
                val pt = toLogicalPt(e.x, e.y)
                val size = logicalSize()
                var didReset = false
                synchronized(sceneLock) {
                    if (scene.cutPlane.state != null || scene.paintTool != "none") return@synchronized
                    // Never reset the camera when double-tapping an object or a plate icon.
                    if (scene.pickPlateAction(pt, size, enabledOnly = false) != null) return@synchronized
                    if (scene.pick(pt, size) != null) return@synchronized
                    scene.cancelMove()
                    scene.gizmo.cancel()
                    scene.cutPlane.cancel()
                    scene.resetCamera()
                    didReset = true
                }
                if (didReset) requestFrame()
                return didReset
            }
        },
    )

    init {
        activeViewports.add(this)
        container.isClickable = true
        container.isFocusable = true
        setLanguage((args as? Map<*, *>)?.get("language") as? String)

        textureView.layoutParams = FrameLayout.LayoutParams(
            FrameLayout.LayoutParams.MATCH_PARENT,
            FrameLayout.LayoutParams.MATCH_PARENT,
        )
        textureView.isOpaque = true
        textureView.surfaceTextureListener = object : TextureView.SurfaceTextureListener {
            override fun onSurfaceTextureAvailable(st: SurfaceTexture, width: Int, height: Int) {
                renderer.attachSurface(st, width, height)
                requestFrame()
            }

            override fun onSurfaceTextureSizeChanged(st: SurfaceTexture, width: Int, height: Int) {
                renderer.resize(width, height)
                requestFrame()
            }

            override fun onSurfaceTextureDestroyed(st: SurfaceTexture): Boolean {
                renderer.detachSurfaceSync()
                return true
            }

            override fun onSurfaceTextureUpdated(st: SurfaceTexture) {
                val latest = swappedFrame.get()
                if (presentedFrame < latest) {
                    presentedFrame = latest
                    gizmoView.postInvalidateOnAnimation()
                    container.postInvalidateOnAnimation()
                }
            }
        }
        container.addView(textureView)

        gizmoView.layoutParams = FrameLayout.LayoutParams(
            FrameLayout.LayoutParams.MATCH_PARENT,
            FrameLayout.LayoutParams.MATCH_PARENT,
        )
        container.addView(gizmoView)

        val initialArgs = args as? Map<*, *> ?: emptyMap<String, Any?>()
        movementEnabled = initialArgs["movementEnabled"] as? Boolean ?: false
        synchronized(sceneLock) {
            scene.update(initialArgs, replaceMesh = true)
            scene.gizmo.enabled = movementEnabled
        }

        channel.setMethodCallHandler(this)
        requestFrame()
    }

    override fun getView(): View = container

    fun cancelActiveInteractions() {
        cancelPendingLongPress()
        gestureMode = GestureMode.NONE
        showingPlateMenu = false
        pendingSelectedMove = false
        twoFingerActive = false
        mousePan = null
        synchronized(sceneLock) {
            scene.cancelPaint()
            scene.cancelMove()
            scene.gizmo.cancel()
            scene.cutPlane.cancel()
        }
        requestFrame()
    }

    private fun setLanguage(code: String?) {
        val language = AppLanguage.fromCode(code)
        container.contentDescription =
            language.localizedContext(context).getString(R.string.viewport_accessibility)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method == "setLanguage") {
            setLanguage(call.arguments as? String)
            result.success(null)
            return
        }
        if (call.method == "zoomAtPointer") {
            val args = call.arguments as? Map<*, *>
            val x = (args?.get("x") as? Number)?.toFloat()
            val y = (args?.get("y") as? Number)?.toFloat()
            val scroll = (args?.get("scrollDeltaY") as? Number)?.toFloat()
            if (x != null && y != null && scroll != null) {
                // Flutter scales Android's wheel axis by the vertical scroll factor and sends dp.
                zoomAtPointer(Pt(x, y), -scroll * density / viewConfiguration.scaledVerticalScrollFactor)
            }
            result.success(null)
            return
        }
        synchronized(sceneLock) {
            when (call.method) {
                "setMesh", "setTransform" -> {
                    mousePan = null
                    scene.update(
                        call.arguments as? Map<*, *> ?: emptyMap<Any, Any>(),
                        replaceMesh = call.method == "setMesh",
                    )
                }
                "setPaintAnnotations" -> scene.updatePaintAnnotations(call.arguments as? Map<*, *> ?: emptyMap<Any, Any>())
                "setSelection" -> {
                    val sel = call.arguments as? Map<*, *>
                    scene.gizmo.cancel()
                    scene.cancelPaint()
                    scene.cutPlane.configure(null)
                    (sel?.get("activePlate") as? Number)?.toInt()?.let {
                        val clamped = it.coerceIn(0, max(0, scene.plateCount - 1))
                        if (scene.activePlate != clamped) {
                            scene.activePlate = clamped
                            scene.plateIconVersion++
                        }
                    }
                    scene.selected = sel?.get("selected") as? String
                    scene.selectedIds = (sel?.get("selectedIds") as? List<*>)?.mapNotNull { it as? String }?.toSet() ?: emptySet()
                }
                "setPlateStates" -> scene.updatePlateStates(call.arguments)
                "setFilamentColors" -> scene.updateFilamentColors(call.arguments)
                "setCutPlane" -> {
                    scene.cutPlane.configure(call.arguments)
                    scene.cancelMove()
                    scene.gizmo.cancel()
                }
                "setPainting" -> scene.configurePainting(call.arguments as? Map<*, *> ?: emptyMap<Any, Any>())
                "setShowLabels" -> scene.showLabels = call.arguments as? Boolean ?: false
                "setGizmoTool" -> scene.gizmo.tool = GizmoTool.fromRaw(call.arguments as? String)
                "setMovementEnabled" -> {
                    movementEnabled = call.arguments as? Boolean ?: false
                    scene.gizmo.enabled = movementEnabled
                    if (!movementEnabled) {
                        scene.cancelMove()
                        scene.cancelPaint()
                    }
                }
                "resetCamera" -> {
                    mousePan = null
                    scene.cancelPaint()
                    scene.cancelMove()
                    scene.gizmo.cancel()
                    scene.cutPlane.cancel()
                    scene.resetCamera()
                }
                "setCamera" -> {
                    mousePan = null
                    scene.cancelPaint()
                    scene.cancelMove()
                    scene.gizmo.cancel()
                    scene.cutPlane.cancel()
                    scene.setCamera(call.arguments as? String ?: "iso")
                }
                "redraw" -> {
                    scheduleResumeRedraw()
                    result.success(null)
                    return
                }
                else -> {
                    result.notImplemented()
                    return
                }
            }
        }
        requestFrame()
        result.success(null)
    }

    override fun dispose() {
        disposed = true
        activeViewports.remove(this)
        cancelPendingLongPress()
        clearResumeCallbacks()
        mainHandler.removeCallbacksAndMessages(null)
        channel.setMethodCallHandler(null)
        renderer.release()
    }

    private fun clearResumeCallbacks() {
        for (r in resumeCallbacks) {
            mainHandler.removeCallbacks(r)
        }
        resumeCallbacks.clear()
    }

    /**
     * Re-renders and invalidates the TextureView across the first few frames
     * after returning from an external Activity (e.g. Android file picker) so
     * Flutter's PlatformViewWrapper always composites a fresh 3D frame without
     * waiting for user touch input.
     */
    fun scheduleResumeRedraw() {
        mainHandler.post {
            if (disposed) return@post
            clearResumeCallbacks()
            ensureSurfaceAndRedraw()
            for (delayMs in longArrayOf(32L, 96L, 220L, 420L)) {
                val r = Runnable {
                    if (!disposed) ensureSurfaceAndRedraw()
                }
                resumeCallbacks.add(r)
                mainHandler.postDelayed(r, delayMs)
            }
        }
    }

    private fun ensureSurfaceAndRedraw() {
        val st = textureView.surfaceTexture
        val w = textureView.width
        val h = textureView.height
        if (textureView.isAvailable && st != null && w > 0 && h > 0) {
            renderer.ensureAttachedAndRender(st, w, h)
        } else {
            renderer.requestRender()
        }
        textureView.invalidate()
        gizmoView.invalidate()
        container.invalidate()
    }

    private fun toLogicalPt(px: Float, py: Float) = Pt(px / density, py / density)

    private fun logicalSize(): Size2D = Size2D(container.width / density, container.height / density)

    private fun cancelPendingLongPress() {
        longPressRunnable?.let { mainHandler.removeCallbacks(it) }
        longPressRunnable = null
    }

    private fun zoomAtPointer(point: Pt, steps: Float) {
        val changed = synchronized(sceneLock) { scene.zoomAt(point, logicalSize(), steps) }
        if (changed) requestFrame()
    }

    private fun beginMousePan(event: MotionEvent, point: Pt) {
        val cancel = MotionEvent.obtain(event)
        try {
            cancel.action = MotionEvent.ACTION_CANCEL
            scaleDetector.onTouchEvent(cancel)
            tapDetector.onTouchEvent(cancel)
        } finally {
            cancel.recycle()
        }
        if (gestureMode != GestureMode.NONE) cancelActiveInteractions()
        suppressMouseGesture = true
        mousePan = MousePan(point)
    }

    private fun handleMousePan(event: MotionEvent): Boolean {
        if (!event.isFromSource(InputDevice.SOURCE_MOUSE) &&
            (event.pointerCount == 0 || event.getToolType(0) != MotionEvent.TOOL_TYPE_MOUSE)
        ) return false
        val middleHeld = (event.buttonState and MotionEvent.BUTTON_TERTIARY) != 0
        val middleChanged = event.actionButton == MotionEvent.BUTTON_TERTIARY
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                mouseTouchDown = true
                mousePan = null
                suppressMouseGesture = false
                if (!middleHeld) return false
                beginMousePan(event, toLogicalPt(event.x, event.y))
                return true
            }
            MotionEvent.ACTION_BUTTON_PRESS -> {
                if (!middleChanged) return mousePan != null
                if (mousePan == null) beginMousePan(event, toLogicalPt(event.x, event.y))
                return true
            }
            MotionEvent.ACTION_BUTTON_RELEASE -> {
                if (!middleChanged) return mousePan != null
                // The platform view may still be receiving earlier moves through Flutter.
                if (!mouseTouchDown) mousePan = null
                return true
            }
            MotionEvent.ACTION_MOVE, MotionEvent.ACTION_HOVER_MOVE -> {
                if (!middleHeld) {
                    if (event.actionMasked == MotionEvent.ACTION_MOVE) {
                        mousePan = null
                        return suppressMouseGesture
                    }
                    if (!mouseTouchDown) mousePan = null
                    return false
                }
                val point = toLogicalPt(event.x, event.y)
                val pan = mousePan
                if (pan == null) {
                    beginMousePan(event, point)
                } else if (point != pan.last) {
                    val size = logicalSize()
                    val changed = synchronized(sceneLock) {
                        if (!pan.dragging) {
                            pan.anchor = scene.panAnchor(pan.last, size)
                            pan.dragging = true
                        }
                        scene.pan(pan.last, point, size, pan.anchor)
                    }
                    pan.last = point
                    if (changed) requestFrame()
                }
                return true
            }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                val handled = suppressMouseGesture
                mouseTouchDown = false
                suppressMouseGesture = false
                mousePan = null
                return handled
            }
        }
        return false
    }

    private fun handleTouch(event: MotionEvent): Boolean {
        scaleDetector.onTouchEvent(event)
        if (event.pointerCount == 1) {
            tapDetector.onTouchEvent(event)
        }

        val action = event.actionMasked
        if (event.pointerCount >= 2) {
            cancelPendingLongPress()
            val cx = (event.getX(0) + event.getX(1)) * 0.5f / density
            val cy = (event.getY(0) + event.getY(1)) * 0.5f / density
            when (action) {
                MotionEvent.ACTION_POINTER_DOWN -> {
                    synchronized(sceneLock) {
                        scene.cancelPaint()
                        scene.cancelMove()
                        scene.gizmo.cancel()
                        scene.cutPlane.cancel()
                    }
                    gestureMode = GestureMode.PINCH
                    twoFingerLastX = cx
                    twoFingerLastY = cy
                    twoFingerActive = true
                    requestFrame()
                }
                MotionEvent.ACTION_MOVE -> {
                    if (twoFingerActive && synchronized(sceneLock) { scene.paintTool != "none" }) {
                        val dx = cx - twoFingerLastX
                        val dy = cy - twoFingerLastY
                        synchronized(sceneLock) { scene.orbit(dx, dy) }
                        requestFrame()
                    }
                    twoFingerLastX = cx
                    twoFingerLastY = cy
                    twoFingerActive = true
                }
                MotionEvent.ACTION_POINTER_UP -> {
                    twoFingerActive = false
                }
            }
            return true
        }

        val pt = toLogicalPt(event.x, event.y)
        val size = logicalSize()

        when (action) {
            MotionEvent.ACTION_DOWN -> {
                twoFingerActive = false
                showingPlateMenu = false
                downTouchX = pt.x
                downTouchY = pt.y
                lastTouchX = pt.x
                lastTouchY = pt.y
                cancelPendingLongPress()

                var mode = GestureMode.PENDING
                var haptic = false
                synchronized(sceneLock) {
                    if (scene.cutPlane.state != null) {
                        val cutLayout = scene.cutPlaneLayout(size)
                        if (scene.cutPlane.connectors.interactive && cutLayout?.connectors != null &&
                            scene.cutPlane.connectors.begin(pt, cutLayout.connectors)
                        ) {
                            mode = GestureMode.CUT_CONNECTOR
                            haptic = true
                        } else if (!scene.cutPlane.connectors.interactive && scene.cutPlane.grips.enabled &&
                            cutLayout?.grips != null && scene.cutPlane.grips.begin(pt, cutLayout.grips)
                        ) {
                            mode = GestureMode.CUT_PLANE
                            haptic = true
                        } else {
                            mode = GestureMode.ORBIT
                        }
                    } else if (scene.paintTool != "none") {
                        if (movementEnabled && scene.beginPaint(pt, size)) {
                            mode = GestureMode.PAINT
                        } else {
                            mode = GestureMode.NONE
                        }
                    } else {
                        val gizmoLayout = if (movementEnabled) scene.gizmoLayout(size) else null
                        if (gizmoLayout != null && scene.gizmo.begin(pt, gizmoLayout)) {
                            scene.cancelMove()
                            mode = GestureMode.GIZMO
                            haptic = true
                        } else {
                            mode = GestureMode.PENDING
                        }
                    }
                }
                gestureMode = mode
                pendingSelectedMove = false
                if (haptic) container.performHapticFeedback(HapticFeedbackConstants.VIRTUAL_KEY)
                if (mode == GestureMode.PENDING && movementEnabled) {
                    pendingSelectedMove = synchronized(sceneLock) { scene.isSelectedObjectAt(pt, size) }
                    val startPt = pt
                    val runnable = Runnable {
                        if (gestureMode != GestureMode.PENDING) return@Runnable
                        var movedId: String? = null
                        var onBed = false
                        synchronized(sceneLock) {
                            movedId = scene.beginMove(startPt, size)
                            if (movedId == null && scene.move == null) {
                                onBed = scene.isOnBed(startPt, size)
                            }
                        }
                        if (movedId != null) {
                            gestureMode = GestureMode.MOVE
                            container.performHapticFeedback(HapticFeedbackConstants.LONG_PRESS)
                            channel.invokeMethod("moveStarted", movedId)
                            requestFrame()
                        } else if (onBed) {
                            showingPlateMenu = true
                            gestureMode = GestureMode.NONE
                            container.performHapticFeedback(HapticFeedbackConstants.LONG_PRESS)
                            channel.invokeMethod(
                                "plateContextMenu",
                                mapOf("x" to startPt.x.toDouble(), "y" to startPt.y.toDouble()),
                            )
                        }
                    }
                    longPressRunnable = runnable
                    mainHandler.postDelayed(runnable, 350L)
                }
                requestFrame()
            }

            MotionEvent.ACTION_MOVE -> {
                if (gestureMode == GestureMode.PINCH) return true
                val dx = pt.x - lastTouchX
                val dy = pt.y - lastTouchY
                lastTouchX = pt.x
                lastTouchY = pt.y

                if (gestureMode == GestureMode.PENDING) {
                    val dragDist = hypot(pt.x - downTouchX, pt.y - downTouchY)
                    if (pendingSelectedMove && dragDist > max(4f, touchSlopDp * 0.5f)) {
                        cancelPendingLongPress()
                        pendingSelectedMove = false
                        val movedId = synchronized(sceneLock) {
                            scene.beginMove(Pt(downTouchX, downTouchY), size)
                        }
                        if (movedId != null) {
                            gestureMode = GestureMode.MOVE
                            channel.invokeMethod("moveStarted", movedId)
                        } else {
                            gestureMode = GestureMode.ORBIT
                        }
                    } else if (!pendingSelectedMove && dragDist > max(8f, touchSlopDp)) {
                        cancelPendingLongPress()
                        gestureMode = GestureMode.ORBIT
                    }
                }

                when (gestureMode) {
                    GestureMode.ORBIT -> {
                        synchronized(sceneLock) {
                            if (scene.move == null && scene.gizmo.drag == null &&
                                scene.cutPlane.grips.drag == null && scene.cutPlane.connectors.drag == null &&
                                !showingPlateMenu
                            ) {
                                scene.orbit(dx, dy)
                            }
                        }
                        requestFrame()
                    }
                    GestureMode.MOVE -> {
                        synchronized(sceneLock) { scene.updateMove(pt, size) }
                        requestFrame()
                    }
                    GestureMode.GIZMO -> {
                        synchronized(sceneLock) { scene.gizmo.update(pt) }
                        requestFrame()
                    }
                    GestureMode.CUT_PLANE -> {
                        synchronized(sceneLock) { scene.cutPlane.grips.update(pt) }
                        requestFrame()
                    }
                    GestureMode.CUT_CONNECTOR -> {
                        synchronized(sceneLock) { scene.cutPlane.connectors.update(pt) }
                        requestFrame()
                    }
                    GestureMode.PAINT -> {
                        synchronized(sceneLock) { scene.continuePaint(pt, size) }
                        requestFrame()
                    }
                    else -> Unit
                }
            }

            MotionEvent.ACTION_UP -> {
                cancelPendingLongPress()
                when (gestureMode) {
                    GestureMode.MOVE -> {
                        val moveSnapshot = synchronized(sceneLock) {
                            scene.updateMove(pt, size)
                            val m = scene.move
                            if (m != null && m.offset.lengthSq() > 0.00000001f) m else {
                                scene.cancelMove()
                                null
                            }
                        }
                        if (moveSnapshot != null) {
                            channel.invokeMethod(
                                "moveObject",
                                mapOf(
                                    "id" to moveSnapshot.id,
                                    "dx" to moveSnapshot.offset.x.toDouble(),
                                    "dy" to (-moveSnapshot.offset.z).toDouble(),
                                    "revision" to moveSnapshot.revision,
                                ),
                                object : MethodChannel.Result {
                                    override fun success(accepted: Any?) {
                                        if (accepted != true) {
                                            synchronized(sceneLock) {
                                                if (scene.move?.token == moveSnapshot.token) scene.cancelMove()
                                            }
                                            requestFrame()
                                        }
                                    }
                                    override fun error(code: String, msg: String?, details: Any?) {
                                        synchronized(sceneLock) {
                                            if (scene.move?.token == moveSnapshot.token) scene.cancelMove()
                                        }
                                        requestFrame()
                                    }
                                    override fun notImplemented() {}
                                },
                            )
                        }
                    }
                    GestureMode.GIZMO -> {
                        val finished = synchronized(sceneLock) {
                            scene.gizmo.update(pt)
                            scene.gizmo.finish()
                        }
                        if (finished != null) {
                            channel.invokeMethod(
                                "transformObject",
                                mapOf(
                                    "id" to finished.target.id,
                                    "ids" to finished.target.ids.sorted(),
                                    "revision" to finished.target.revision,
                                    "tool" to finished.tool.rawValue,
                                    "delta" to finished.delta,
                                ),
                                object : MethodChannel.Result {
                                    override fun success(accepted: Any?) {
                                        if (accepted != true) {
                                            synchronized(sceneLock) {
                                                if (scene.gizmo.drag?.token == finished.token) scene.gizmo.cancel()
                                            }
                                            requestFrame()
                                        }
                                    }
                                    override fun error(code: String, msg: String?, details: Any?) {
                                        synchronized(sceneLock) {
                                            if (scene.gizmo.drag?.token == finished.token) scene.gizmo.cancel()
                                        }
                                        requestFrame()
                                    }
                                    override fun notImplemented() {}
                                },
                            )
                        }
                    }
                    GestureMode.CUT_PLANE -> {
                        val pair = synchronized(sceneLock) {
                            scene.cutPlane.grips.update(pt)
                            val drag = scene.cutPlane.grips.finish()
                            val msg = if (drag != null) scene.cutPlane.message() else null
                            if (drag != null && msg != null) drag.token to msg else null
                        }
                        if (pair != null) {
                            channel.invokeMethod(
                                "cutPlaneChanged",
                                pair.second,
                                object : MethodChannel.Result {
                                    override fun success(accepted: Any?) {
                                        if (accepted != true) {
                                            synchronized(sceneLock) {
                                                if (scene.cutPlane.grips.drag?.token == pair.first) scene.cutPlane.cancel()
                                            }
                                            requestFrame()
                                        }
                                    }
                                    override fun error(code: String, msg: String?, details: Any?) {
                                        synchronized(sceneLock) {
                                            if (scene.cutPlane.grips.drag?.token == pair.first) scene.cutPlane.cancel()
                                        }
                                        requestFrame()
                                    }
                                    override fun notImplemented() {}
                                },
                            )
                        }
                    }
                    GestureMode.CUT_CONNECTOR -> {
                        val pair = synchronized(sceneLock) {
                            scene.cutPlane.connectors.update(pt)
                            scene.cutPlane.connectors.finish()
                        }
                        if (pair != null) {
                            channel.invokeMethod(
                                "cutConnectorChanged",
                                pair.second,
                                object : MethodChannel.Result {
                                    override fun success(accepted: Any?) {
                                        if (accepted != true) {
                                            synchronized(sceneLock) {
                                                if (scene.cutPlane.connectors.drag?.token == pair.first) scene.cutPlane.cancel()
                                            }
                                            requestFrame()
                                        }
                                    }
                                    override fun error(code: String, msg: String?, details: Any?) {
                                        synchronized(sceneLock) {
                                            if (scene.cutPlane.connectors.drag?.token == pair.first) scene.cutPlane.cancel()
                                        }
                                        requestFrame()
                                    }
                                    override fun notImplemented() {}
                                },
                            )
                        }
                    }
                    GestureMode.PAINT -> {
                        val stroke = synchronized(sceneLock) {
                            scene.continuePaint(pt, size)
                            scene.paintStroke
                        }
                        if (stroke != null) {
                            val args = mutableMapOf<String, Any>(
                                "id" to stroke.id,
                                "tool" to stroke.tool,
                                "value" to stroke.value,
                                "revision" to stroke.revision,
                            )
                            val method = if (stroke.seed != null) {
                                args["facet"] = stroke.seed
                                args["configuration"] = stroke.configuration
                                "paintRegion"
                            } else {
                                args["faces"] = stroke.faces.sorted()
                                "paintFaces"
                            }
                            channel.invokeMethod(
                                method,
                                args,
                                object : MethodChannel.Result {
                                    override fun success(accepted: Any?) {
                                        if (accepted != true) {
                                            synchronized(sceneLock) {
                                                if (scene.paintStroke?.token == stroke.token) scene.cancelPaint()
                                            }
                                            requestFrame()
                                        }
                                    }
                                    override fun error(code: String, msg: String?, details: Any?) {
                                        synchronized(sceneLock) {
                                            if (scene.paintStroke?.token == stroke.token) scene.cancelPaint()
                                        }
                                        requestFrame()
                                    }
                                    override fun notImplemented() {}
                                },
                            )
                        }
                    }
                    else -> Unit
                }
                showingPlateMenu = false
                pendingSelectedMove = false
                gestureMode = GestureMode.NONE
                requestFrame()
            }

            MotionEvent.ACTION_CANCEL -> {
                pendingSelectedMove = false
                cancelActiveInteractions()
            }
        }
        return true
    }

    private fun requestFrame() {
        val w = container.width
        val h = container.height
        val size = logicalSize()
        val labels: List<ObjectLabelProjection>
        val gizmoDrawing: GizmoLayout?
        val cutDrawing: CutPlaneDrawing?
        synchronized(sceneLock) {
            if (w > 0 && h > 0) {
                scene.computeProjectionView(w.toFloat() / h.toFloat())
            }
            labels = scene.projectedLabels(size)
            gizmoDrawing = scene.gizmoLayout(size)
            cutDrawing = scene.cutPlaneLayout(size)
        }
        updateLabels(labels)
        gizmoView.plane = cutDrawing?.points ?: emptyList()
        gizmoView.connectors = cutDrawing?.connectors
        gizmoView.drawing = cutDrawing?.grips ?: gizmoDrawing
        gizmoView.bringToFront()
        renderer.requestRender()
    }

    private fun updateLabels(projections: List<ObjectLabelProjection>) {
        val visibleIds = projections.map { it.id }.toSet()
        val toRemove = objectLabels.keys.filter { it !in visibleIds }
        for (id in toRemove) {
            objectLabels.remove(id)?.let { container.removeView(it) }
        }
        val vw = container.width
        val vh = container.height
        if (vw <= 0 || vh <= 0) return

        for (proj in projections) {
            val tv = objectLabels.getOrPut(proj.id) {
                TextView(context).apply {
                    setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f)
                    setTextColor(Color.WHITE)
                    gravity = Gravity.CENTER
                    maxLines = 1
                    ellipsize = TextUtils.TruncateAt.MIDDLE
                    isClickable = false
                    isFocusable = false
                    val padH = (8 * density).toInt()
                    val padV = (4 * density).toInt()
                    setPadding(padH, padV, padH, padV)
                    container.addView(this)
                }
            }
            tv.text = proj.name
            val bg = GradientDrawable().apply {
                setColor(Color.argb(153, 0, 0, 0))
                cornerRadius = 4f * density
                if (proj.selected) {
                    setStroke((2 * density).toInt(), Color.rgb(0, 173, 66))
                }
            }
            tv.background = bg
            val maxW = max(1, min((224 * density).toInt(), vw - (16 * density).toInt()))
            tv.measure(
                View.MeasureSpec.makeMeasureSpec(maxW, View.MeasureSpec.AT_MOST),
                View.MeasureSpec.makeMeasureSpec((100 * density).toInt(), View.MeasureSpec.AT_MOST),
            )
            val lw = min(vw, tv.measuredWidth)
            val lh = max((28 * density).toInt(), tv.measuredHeight)
            val left = (proj.point.x * density - lw / 2f).toInt().coerceIn(0, max(0, vw - lw))
            val top = (proj.point.y * density - lh / 2f).toInt().coerceIn(0, max(0, vh - lh))
            val lp = FrameLayout.LayoutParams(lw, lh).apply {
                leftMargin = left
                topMargin = top
            }
            tv.layoutParams = lp
            tv.bringToFront()
        }
    }

    private data class DrawBatch(
        val start: Int,
        val count: Int,
        val model: Mat4,
        val color: Vec4,
        val modifier: Boolean,
        val cut: Boolean,
    )

    private data class PlateDraw(
        val index: Int,
        val active: Boolean,
        val model: Mat4,
    )

    private data class RenderSnapshot(
        val projectionView: Mat4,
        val bedVersion: Long,
        val bedVertices: FloatArray?,
        val bedCount: Int,
        val gridVertices: FloatArray?,
        val gridCount: Int,
        val iconVersion: Long,
        val iconVertices: FloatArray?,
        val iconCount: Int,
        val plates: List<PlateDraw>,
        val meshCount: Int,
        val meshHasTints: Boolean,
        val cutPlaneVec: Vec4,
        val batches: List<DrawBatch>,
    )

    private fun buildRenderSnapshot(
        width: Int,
        height: Int,
        lastBedVer: Long,
        lastIconVer: Long,
    ): RenderSnapshot {
        val pv = scene.computeProjectionView(width.toFloat() / max(1, height).toFloat())
        val cutState = scene.cutPlane.preview
        val cutVec = if (cutState != null) {
            Vec4(cutState.normal.x, cutState.normal.y, cutState.normal.z, -cutState.normal.dot(cutState.origin))
        } else {
            Vec4.ZERO
        }
        val plates = ArrayList<PlateDraw>(scene.plateCount)
        for (i in 0 until scene.plateCount) {
            val off = scene.plateCenterOffset(i)
            plates.add(
                PlateDraw(
                    index = i,
                    active = i == scene.activePlate,
                    model = Mat4.IDENTITY.translatedBy(Vec3(off.x, 0f, off.y)),
                ),
            )
        }
        val batches = ArrayList<DrawBatch>()
        if (scene.ranges.isEmpty() && scene.meshCount > 0) {
            batches.add(DrawBatch(0, scene.meshCount, scene.baseModelMatrix, PlateScene.FILAMENT_COLORS[0], false, false))
        } else {
            for (range in scene.ranges) {
                if (!range.isValidFor(scene.meshCount)) continue
                val onActive = range.plate == scene.activePlate
                var color = scene.filamentColorFor(range.filament)
                if (onActive && (range.id in scene.selectedIds || range.id == scene.selected)) {
                    color = (color * 1.35f).clampMax(1f).copy(w = 1f)
                } else if (!onActive) {
                    color = (color * 0.72f).copy(w = 1f)
                }
                val modifier = range.volumeType != "part"
                if (modifier) color = if (onActive) Vec4(1f, 0.65f, 0.15f, 1f) else Vec4(0.7f, 0.45f, 0.12f, 1f)
                batches.add(
                    DrawBatch(
                        start = range.start,
                        count = range.count,
                        model = scene.modelMatrix(range.id),
                        color = color,
                        modifier = modifier,
                        cut = onActive && range.id == scene.cutPlane.state?.id,
                    ),
                )
            }
        }
        val needBed = scene.bedVersion != lastBedVer
        val needIcons = scene.plateIconVersion != lastIconVer
        val iconVerts = if (needIcons) scene.buildPlateIconVertices() else null
        return RenderSnapshot(
            projectionView = pv,
            bedVersion = scene.bedVersion,
            bedVertices = if (needBed) scene.bedVertices.copyOf() else null,
            bedCount = scene.bedCount,
            gridVertices = if (needBed) scene.gridVertices.copyOf() else null,
            gridCount = scene.gridCount,
            iconVersion = scene.plateIconVersion,
            iconVertices = iconVerts,
            iconCount = scene.plateCount * 5 * 6,
            plates = plates,
            meshCount = scene.meshCount,
            meshHasTints = scene.hasMeshTints,
            cutPlaneVec = cutVec,
            batches = batches,
        )
    }

    /** Dedicated on-demand EGL 1.4 + OpenGL ES 3.0 renderer targeting TextureView. */
    private inner class EglViewportRenderer {
        private val thread = HandlerThread("OrcaGLViewport").apply { start() }
        private val glHandler = Handler(thread.looper)

        private var eglDisplay: EGLDisplay = EGL14.EGL_NO_DISPLAY
        private var eglContext: EGLContext = EGL14.EGL_NO_CONTEXT
        private var eglSurface: EGLSurface = EGL14.EGL_NO_SURFACE
        private var attachedTexture: SurfaceTexture? = null
        private var surfaceWidth = 0
        private var surfaceHeight = 0

        private var program = 0
        private var uProjectionView = -1
        private var uModel = -1
        private var uColor = -1
        private var uCutPlane = -1
        private var uCutOptions = -1
        private var uMeshMode = -1
        private var uStartFace = -1
        private var uHasMeshTints = -1
        private var uMeshTints = -1

        private var iconProgram = 0
        private var uIconProjectionView = -1
        private var uIconTexture = -1
        private var iconTexture = 0

        private var bedVbo = 0
        private var gridVbo = 0
        private var iconVbo = 0
        private var meshVbo = 0
        private var meshTintTexture = 0
        private var meshTintWidth = 0
        private var meshTintHeight = 0
        private val meshUploadBuffer: FloatBuffer by lazy {
            ByteBuffer.allocateDirect(256 * 1024).order(ByteOrder.nativeOrder()).asFloatBuffer()
        }

        private var uploadedBedVer = -1L
        private var uploadedIconVer = -1L
        private var uploadedMeshVer = -1L
        private var uploadedPaintVer = -1L
        private var renderScheduled = false
        private var released = false

        fun attachSurface(st: SurfaceTexture, width: Int, height: Int) {
            glHandler.post {
                if (released) return@post
                destroySurfaceAndContext()
                surfaceWidth = width
                surfaceHeight = height
                if (initEgl(st)) {
                    attachedTexture = st
                    initGl()
                    drawNow()
                }
            }
        }

        fun ensureAttachedAndRender(st: SurfaceTexture, width: Int, height: Int) {
            glHandler.post {
                if (released) return@post
                if (eglSurface == EGL14.EGL_NO_SURFACE ||
                    eglContext == EGL14.EGL_NO_CONTEXT ||
                    attachedTexture !== st
                ) {
                    destroySurfaceAndContext()
                    surfaceWidth = width
                    surfaceHeight = height
                    if (initEgl(st)) {
                        attachedTexture = st
                        initGl()
                    }
                } else {
                    surfaceWidth = width
                    surfaceHeight = height
                }
                drawNow()
            }
        }

        fun resize(width: Int, height: Int) {
            glHandler.post {
                surfaceWidth = width
                surfaceHeight = height
                drawNow()
            }
        }

        fun detachSurfaceSync() {
            if (released) return
            val latch = CountDownLatch(1)
            val posted = glHandler.post {
                try {
                    destroySurfaceAndContext()
                } finally {
                    latch.countDown()
                }
            }
            if (posted) {
                try {
                    latch.await(250L, TimeUnit.MILLISECONDS)
                } catch (_: InterruptedException) {
                }
            }
        }

        fun requestRender() {
            glHandler.post {
                if (released || renderScheduled) return@post
                renderScheduled = true
                glHandler.post {
                    renderScheduled = false
                    drawNow()
                }
            }
        }

        fun release() {
            released = true
            glHandler.post {
                destroySurfaceAndContext()
                thread.quitSafely()
            }
        }

        private fun initEgl(st: SurfaceTexture): Boolean {
            eglDisplay = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY)
            if (eglDisplay == EGL14.EGL_NO_DISPLAY) return false
            val version = IntArray(2)
            if (!EGL14.eglInitialize(eglDisplay, version, 0, version, 1)) return false

            val config = chooseConfig(24) ?: chooseConfig(16) ?: return false
            val ctxAttrs = intArrayOf(EGL14.EGL_CONTEXT_CLIENT_VERSION, 3, EGL14.EGL_NONE)
            eglContext = EGL14.eglCreateContext(eglDisplay, config, EGL14.EGL_NO_CONTEXT, ctxAttrs, 0)
            if (eglContext == EGL14.EGL_NO_CONTEXT) return false

            val surfAttrs = intArrayOf(EGL14.EGL_NONE)
            eglSurface = EGL14.eglCreateWindowSurface(eglDisplay, config, st, surfAttrs, 0)
            if (eglSurface == EGL14.EGL_NO_SURFACE) return false

            return EGL14.eglMakeCurrent(eglDisplay, eglSurface, eglSurface, eglContext)
        }

        private fun chooseConfig(depthBits: Int): EGLConfig? {
            val attrs = intArrayOf(
                EGL14.EGL_RED_SIZE, 8,
                EGL14.EGL_GREEN_SIZE, 8,
                EGL14.EGL_BLUE_SIZE, 8,
                EGL14.EGL_ALPHA_SIZE, 8,
                EGL14.EGL_DEPTH_SIZE, depthBits,
                EGL14.EGL_RENDERABLE_TYPE, 0x0040, // EGL_OPENGL_ES3_BIT_KHR
                EGL14.EGL_NONE,
            )
            val configs = arrayOfNulls<EGLConfig>(1)
            val num = IntArray(1)
            if (EGL14.eglChooseConfig(eglDisplay, attrs, 0, configs, 0, 1, num, 0) && num[0] > 0) {
                return configs[0]
            }
            return null
        }

        private fun initGl() {
            val vs = compileShader(GLES30.GL_VERTEX_SHADER, VERTEX_SHADER)
            val fs = compileShader(GLES30.GL_FRAGMENT_SHADER, FRAGMENT_SHADER)
            program = GLES30.glCreateProgram()
            GLES30.glAttachShader(program, vs)
            GLES30.glAttachShader(program, fs)
            GLES30.glLinkProgram(program)
            GLES30.glDeleteShader(vs)
            GLES30.glDeleteShader(fs)

            uProjectionView = GLES30.glGetUniformLocation(program, "uProjectionView")
            uModel = GLES30.glGetUniformLocation(program, "uModel")
            uColor = GLES30.glGetUniformLocation(program, "uColor")
            uCutPlane = GLES30.glGetUniformLocation(program, "uCutPlane")
            uCutOptions = GLES30.glGetUniformLocation(program, "uCutOptions")
            uMeshMode = GLES30.glGetUniformLocation(program, "uMeshMode")
            uStartFace = GLES30.glGetUniformLocation(program, "uStartFace")
            uHasMeshTints = GLES30.glGetUniformLocation(program, "uHasMeshTints")
            uMeshTints = GLES30.glGetUniformLocation(program, "uMeshTints")

            val ivs = compileShader(GLES30.GL_VERTEX_SHADER, ICON_VERTEX_SHADER)
            val ifs = compileShader(GLES30.GL_FRAGMENT_SHADER, ICON_FRAGMENT_SHADER)
            iconProgram = GLES30.glCreateProgram()
            GLES30.glAttachShader(iconProgram, ivs)
            GLES30.glAttachShader(iconProgram, ifs)
            GLES30.glLinkProgram(iconProgram)
            GLES30.glDeleteShader(ivs)
            GLES30.glDeleteShader(ifs)
            uIconProjectionView = GLES30.glGetUniformLocation(iconProgram, "uProjectionView")
            uIconTexture = GLES30.glGetUniformLocation(iconProgram, "uTexture")

            iconTexture = loadIconAtlasTexture()

            val buffers = IntArray(4)
            GLES30.glGenBuffers(buffers.size, buffers, 0)
            bedVbo = buffers[0]
            gridVbo = buffers[1]
            iconVbo = buffers[2]
            meshVbo = buffers[3]
            uploadedBedVer = -1L
            uploadedIconVer = -1L
            uploadedMeshVer = -1L
            uploadedPaintVer = -1L
        }

        private fun loadIconAtlasTexture(): Int {
            val opts = BitmapFactory.Options().apply { inPremultiplied = false }
            val bitmap = try {
                context.assets.open("flutter_assets/assets/icons/plate/plate_icons_atlas.png").use {
                    BitmapFactory.decodeStream(it, null, opts)
                }
            } catch (_: Throwable) {
                null
            } ?: return 0
            val texIds = IntArray(1)
            GLES30.glGenTextures(1, texIds, 0)
            val tex = texIds[0]
            GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, tex)
            GLES30.glTexParameteri(GLES30.GL_TEXTURE_2D, GLES30.GL_TEXTURE_MIN_FILTER, GLES30.GL_LINEAR_MIPMAP_LINEAR)
            GLES30.glTexParameteri(GLES30.GL_TEXTURE_2D, GLES30.GL_TEXTURE_MAG_FILTER, GLES30.GL_LINEAR)
            GLES30.glTexParameteri(GLES30.GL_TEXTURE_2D, GLES30.GL_TEXTURE_WRAP_S, GLES30.GL_CLAMP_TO_EDGE)
            GLES30.glTexParameteri(GLES30.GL_TEXTURE_2D, GLES30.GL_TEXTURE_WRAP_T, GLES30.GL_CLAMP_TO_EDGE)
            GLUtils.texImage2D(GLES30.GL_TEXTURE_2D, 0, bitmap, 0)
            GLES30.glGenerateMipmap(GLES30.GL_TEXTURE_2D)
            val exts = GLES30.glGetString(GLES30.GL_EXTENSIONS) ?: ""
            if (exts.contains("GL_EXT_texture_filter_anisotropic")) {
                val maxAniso = FloatArray(1)
                GLES30.glGetFloatv(0x84FF /* GL_MAX_TEXTURE_MAX_ANISOTROPY_EXT */, maxAniso, 0)
                if (maxAniso[0] > 1f) {
                    GLES30.glTexParameterf(GLES30.GL_TEXTURE_2D, 0x84FE /* GL_TEXTURE_MAX_ANISOTROPY_EXT */, min(8f, maxAniso[0]))
                }
            }
            GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, 0)
            bitmap.recycle()
            return tex
        }

        private fun compileShader(type: Int, source: String): Int {
            val shader = GLES30.glCreateShader(type)
            GLES30.glShaderSource(shader, source)
            GLES30.glCompileShader(shader)
            return shader
        }

        private fun uploadVbo(vbo: Int, data: FloatArray) {
            GLES30.glBindBuffer(GLES30.GL_ARRAY_BUFFER, vbo)
            if (data.isEmpty()) {
                GLES30.glBufferData(GLES30.GL_ARRAY_BUFFER, 0, null, GLES30.GL_STATIC_DRAW)
                return
            }
            val bb: FloatBuffer = ByteBuffer.allocateDirect(data.size * 4)
                .order(ByteOrder.nativeOrder())
                .asFloatBuffer()
            bb.put(data).position(0)
            GLES30.glBufferData(GLES30.GL_ARRAY_BUFFER, data.size * 4, bb, GLES30.GL_STATIC_DRAW)
        }

        private fun uploadMeshBuffer(vbo: Int, source: FloatBuffer) {
            val input = source.duplicate()
            GLES30.glBindBuffer(GLES30.GL_ARRAY_BUFFER, vbo)
            GLES30.glBufferData(GLES30.GL_ARRAY_BUFFER, input.remaining() * Float.SIZE_BYTES, null, GLES30.GL_STATIC_DRAW)
            val end = input.limit()
            while (input.hasRemaining()) {
                val offset = input.position()
                val count = min(input.remaining(), meshUploadBuffer.capacity())
                input.limit(offset + count)
                meshUploadBuffer.clear()
                meshUploadBuffer.put(input).flip()
                GLES30.glBufferSubData(
                    GLES30.GL_ARRAY_BUFFER, offset * Float.SIZE_BYTES, count * Float.SIZE_BYTES, meshUploadBuffer,
                )
                input.limit(end)
            }
        }

        private fun uploadMeshTints(data: FloatArray) {
            if (data.isEmpty()) {
                if (meshTintTexture != 0) GLES30.glDeleteTextures(1, intArrayOf(meshTintTexture), 0)
                meshTintTexture = 0
                meshTintWidth = 0
                meshTintHeight = 0
                return
            }
            if (meshTintTexture == 0) {
                val textures = IntArray(1)
                GLES30.glGenTextures(1, textures, 0)
                meshTintTexture = textures[0]
                GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, meshTintTexture)
                GLES30.glTexParameteri(GLES30.GL_TEXTURE_2D, GLES30.GL_TEXTURE_MIN_FILTER, GLES30.GL_NEAREST)
                GLES30.glTexParameteri(GLES30.GL_TEXTURE_2D, GLES30.GL_TEXTURE_MAG_FILTER, GLES30.GL_NEAREST)
            } else {
                GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, meshTintTexture)
            }

            val floatsPerTint = PlateScene.MESH_TINT_FLOATS_PER_FACE
            val faceCount = data.size / floatsPerTint
            val width = min(faceCount, MESH_TINT_TEXTURE_WIDTH)
            val height = (faceCount + width - 1) / width
            if (width != meshTintWidth || height != meshTintHeight) {
                GLES30.glTexImage2D(
                    GLES30.GL_TEXTURE_2D, 0, GLES30.GL_RGBA32F, width, height, 0, GLES30.GL_RGBA, GLES30.GL_FLOAT, null,
                )
                meshTintWidth = width
                meshTintHeight = height
            }

            val rowSize = width * floatsPerTint
            var row = 0
            val fullRows = faceCount / width
            val rowsPerUpload = meshUploadBuffer.capacity() / rowSize
            while (row < fullRows) {
                val rows = min(rowsPerUpload, fullRows - row)
                meshUploadBuffer.clear()
                meshUploadBuffer.put(data, row * rowSize, rows * rowSize).flip()
                GLES30.glTexSubImage2D(
                    GLES30.GL_TEXTURE_2D, 0, 0, row, width, rows, GLES30.GL_RGBA, GLES30.GL_FLOAT, meshUploadBuffer,
                )
                row += rows
            }
            val remainder = faceCount % width
            if (remainder != 0) {
                meshUploadBuffer.clear()
                meshUploadBuffer.put(data, row * rowSize, remainder * floatsPerTint).flip()
                GLES30.glTexSubImage2D(
                    GLES30.GL_TEXTURE_2D, 0, 0, row, remainder, 1, GLES30.GL_RGBA, GLES30.GL_FLOAT, meshUploadBuffer,
                )
            }
        }

        private fun drawNow(allowRecover: Boolean = true) {
            if (released || eglSurface == EGL14.EGL_NO_SURFACE || surfaceWidth <= 0 || surfaceHeight <= 0) return
            if (!EGL14.eglMakeCurrent(eglDisplay, eglSurface, eglSurface, eglContext)) {
                val st = attachedTexture
                if (allowRecover && st != null) {
                    destroySurfaceAndContext()
                    if (initEgl(st)) {
                        attachedTexture = st
                        initGl()
                        drawNow(allowRecover = false)
                    }
                }
                return
            }
            val snap = synchronized(sceneLock) {
                val meshChanged = scene.meshVersion != uploadedMeshVer
                if (meshChanged) {
                    uploadMeshBuffer(meshVbo, scene.meshPositions)
                    uploadedMeshVer = scene.meshVersion
                }
                if (meshChanged || scene.paintVersion != uploadedPaintVer) {
                    uploadMeshTints(if (scene.hasMeshTints) scene.meshTints else NO_MESH_TINTS)
                    uploadedPaintVer = scene.paintVersion
                }
                buildRenderSnapshot(surfaceWidth, surfaceHeight, uploadedBedVer, uploadedIconVer)
            }

            snap.bedVertices?.let {
                uploadVbo(bedVbo, it)
                uploadVbo(gridVbo, snap.gridVertices ?: FloatArray(0))
                uploadedBedVer = snap.bedVersion
            }
            snap.iconVertices?.let {
                uploadVbo(iconVbo, it)
                uploadedIconVer = snap.iconVersion
            }
            GLES30.glViewport(0, 0, surfaceWidth, surfaceHeight)
            GLES30.glClearColor(0.28f, 0.29f, 0.31f, 1.0f)
            GLES30.glClear(GLES30.GL_COLOR_BUFFER_BIT or GLES30.GL_DEPTH_BUFFER_BIT)
            GLES30.glEnable(GLES30.GL_DEPTH_TEST)
            GLES30.glDepthFunc(GLES30.GL_LEQUAL)
            GLES30.glDisable(GLES30.GL_CULL_FACE)
            GLES30.glUseProgram(program)
            GLES30.glUniformMatrix4fv(uProjectionView, 1, false, snap.projectionView.m, 0)
            GLES30.glUniform1i(uMeshMode, 0)
            GLES30.glUniform1i(uHasMeshTints, 0)
            GLES30.glUniform1i(uMeshTints, 0)

            val stride = PlateScene.FLOATS_PER_VERTEX * 4
            fun bindVbo(vbo: Int) {
                GLES30.glBindBuffer(GLES30.GL_ARRAY_BUFFER, vbo)
                GLES30.glEnableVertexAttribArray(0)
                GLES30.glVertexAttribPointer(0, 4, GLES30.GL_FLOAT, false, stride, 0)
                GLES30.glEnableVertexAttribArray(1)
                GLES30.glVertexAttribPointer(1, 4, GLES30.GL_FLOAT, false, stride, 16)
                GLES30.glEnableVertexAttribArray(2)
                GLES30.glVertexAttribPointer(2, 4, GLES30.GL_FLOAT, false, stride, 32)
            }

            fun setUniforms(model: Mat4, color: Vec4, cut: Boolean) {
                GLES30.glUniformMatrix4fv(uModel, 1, false, model.m, 0)
                GLES30.glUniform4f(uColor, color.x, color.y, color.z, color.w)
                if (cut) {
                    GLES30.glUniform4f(uCutPlane, snap.cutPlaneVec.x, snap.cutPlaneVec.y, snap.cutPlaneVec.z, snap.cutPlaneVec.w)
                    GLES30.glUniform4f(uCutOptions, 1f, 0f, 0f, 0f)
                } else {
                    GLES30.glUniform4f(uCutPlane, 0f, 0f, 0f, 0f)
                    GLES30.glUniform4f(uCutOptions, 0f, 0f, 0f, 0f)
                }
            }

            if (snap.bedCount > 0) {
                bindVbo(bedVbo)
                for (plate in snap.plates) {
                    val bedColor = if (plate.active) Vec4(0.36f, 0.37f, 0.40f, 1f) else Vec4(0.28f, 0.29f, 0.32f, 1f)
                    setUniforms(plate.model, bedColor, false)
                    GLES30.glDrawArrays(GLES30.GL_TRIANGLES, 0, snap.bedCount)
                }
            }
            if (snap.gridCount > 0) {
                bindVbo(gridVbo)
                for (plate in snap.plates) {
                    val borderColor = if (plate.active) {
                        if (snap.plates.size > 1) Vec4(0.0f, 0.65f, 0.58f, 1f) else Vec4(0.52f, 0.54f, 0.58f, 1f)
                    } else {
                        Vec4(0.42f, 0.43f, 0.46f, 1f)
                    }
                    setUniforms(plate.model, borderColor, false)
                    GLES30.glLineWidth(if (plate.active && snap.plates.size > 1) 2.4f else 1.5f)
                    GLES30.glDrawArrays(GLES30.GL_LINES, 0, snap.gridCount)
                }
            }
            if (snap.meshCount > 0 && snap.batches.isNotEmpty()) {
                GLES30.glActiveTexture(GLES30.GL_TEXTURE0)
                GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, meshTintTexture)
                GLES30.glUniform1i(uHasMeshTints, if (snap.meshHasTints) 1 else 0)
                GLES30.glDisableVertexAttribArray(2)
                for (batch in snap.batches) {
                    setUniforms(batch.model, batch.color, batch.cut)
                    drawMeshBatch(batch)
                }
                resetWireAttributes()
                GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, 0)
            }

            if (iconProgram != 0 && iconTexture != 0 && snap.iconCount > 0) {
                GLES30.glEnable(GLES30.GL_BLEND)
                GLES30.glBlendFunc(GLES30.GL_SRC_ALPHA, GLES30.GL_ONE_MINUS_SRC_ALPHA)
                GLES30.glDepthMask(false)
                GLES30.glUseProgram(iconProgram)
                GLES30.glUniformMatrix4fv(uIconProjectionView, 1, false, snap.projectionView.m, 0)
                GLES30.glActiveTexture(GLES30.GL_TEXTURE0)
                GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, iconTexture)
                GLES30.glUniform1i(uIconTexture, 0)
                val iconStride = PlateScene.FLOATS_PER_ICON_VERTEX * 4
                GLES30.glBindBuffer(GLES30.GL_ARRAY_BUFFER, iconVbo)
                GLES30.glEnableVertexAttribArray(0)
                GLES30.glVertexAttribPointer(0, 3, GLES30.GL_FLOAT, false, iconStride, 0)
                GLES30.glEnableVertexAttribArray(1)
                GLES30.glVertexAttribPointer(1, 2, GLES30.GL_FLOAT, false, iconStride, 12)
                GLES30.glEnableVertexAttribArray(2)
                GLES30.glVertexAttribPointer(2, 1, GLES30.GL_FLOAT, false, iconStride, 20)
                GLES30.glDrawArrays(GLES30.GL_TRIANGLES, 0, snap.iconCount)
                GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, 0)
                GLES30.glDepthMask(true)
                GLES30.glDisable(GLES30.GL_BLEND)
            }

            GLES30.glBindBuffer(GLES30.GL_ARRAY_BUFFER, 0)
            GLES30.glFinish()
            val swapped = EGL14.eglSwapBuffers(eglDisplay, eglSurface)
            if (!swapped) {
                val st = attachedTexture
                if (allowRecover && st != null) {
                    destroySurfaceAndContext()
                    if (initEgl(st)) {
                        attachedTexture = st
                        initGl()
                        drawNow(allowRecover = false)
                    }
                }
                return
            }
            val seq = swappedFrame.incrementAndGet()
            mainHandler.post {
                textureView.invalidate()
                gizmoView.invalidate()
                container.invalidate()
            }
            mainHandler.postDelayed({
                if (presentedFrame < seq) {
                    textureView.invalidate()
                    gizmoView.invalidate()
                    container.invalidate()
                }
            }, 32L)
        }

        private fun resetWireAttributes() {
            GLES30.glVertexAttribDivisor(0, 0)
            GLES30.glVertexAttribDivisor(1, 0)
            GLES30.glVertexAttribDivisor(3, 0)
            GLES30.glDisableVertexAttribArray(1)
            GLES30.glDisableVertexAttribArray(3)
        }

        private fun drawMeshBatch(batch: DrawBatch) {
            val positionBytes = 3 * Float.SIZE_BYTES
            GLES30.glBindBuffer(GLES30.GL_ARRAY_BUFFER, meshVbo)
            GLES30.glEnableVertexAttribArray(0)
            if (!batch.modifier) {
                resetWireAttributes()
                GLES30.glVertexAttribPointer(0, 3, GLES30.GL_FLOAT, false, positionBytes, 0)
                GLES30.glUniform1i(uMeshMode, 1)
                GLES30.glDrawArrays(GLES30.GL_TRIANGLES, batch.start, batch.count)
                return
            }

            // An instance emits all three edges of each modifier face.
            val startFace = batch.start / 3
            val faceStride = PlateScene.MESH_POSITION_FLOATS_PER_FACE * Float.SIZE_BYTES
            val offset = startFace * faceStride
            GLES30.glVertexAttribPointer(0, 3, GLES30.GL_FLOAT, false, faceStride, offset)
            GLES30.glVertexAttribDivisor(0, 1)
            GLES30.glEnableVertexAttribArray(1)
            GLES30.glVertexAttribPointer(1, 3, GLES30.GL_FLOAT, false, faceStride, offset + positionBytes)
            GLES30.glVertexAttribDivisor(1, 1)
            GLES30.glEnableVertexAttribArray(3)
            GLES30.glVertexAttribPointer(3, 3, GLES30.GL_FLOAT, false, faceStride, offset + 2 * positionBytes)
            GLES30.glVertexAttribDivisor(3, 1)
            GLES30.glUniform1i(uMeshMode, 2)
            GLES30.glUniform1i(uStartFace, startFace)
            GLES30.glLineWidth(1.5f)
            GLES30.glDrawArraysInstanced(GLES30.GL_LINES, 0, 6, batch.count / 3)
        }

        private fun destroySurfaceAndContext() {
            if (eglDisplay != EGL14.EGL_NO_DISPLAY) {
                if (eglContext != EGL14.EGL_NO_CONTEXT && eglSurface != EGL14.EGL_NO_SURFACE) {
                    EGL14.eglMakeCurrent(eglDisplay, eglSurface, eglSurface, eglContext)
                    val buffers = intArrayOf(bedVbo, gridVbo, iconVbo, meshVbo)
                    GLES30.glDeleteBuffers(buffers.size, buffers, 0)
                    if (meshTintTexture != 0) GLES30.glDeleteTextures(1, intArrayOf(meshTintTexture), 0)
                    if (iconTexture != 0) GLES30.glDeleteTextures(1, intArrayOf(iconTexture), 0)
                    if (program != 0) GLES30.glDeleteProgram(program)
                    if (iconProgram != 0) GLES30.glDeleteProgram(iconProgram)
                }
                EGL14.eglMakeCurrent(eglDisplay, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT)
                if (eglSurface != EGL14.EGL_NO_SURFACE) EGL14.eglDestroySurface(eglDisplay, eglSurface)
                if (eglContext != EGL14.EGL_NO_CONTEXT) EGL14.eglDestroyContext(eglDisplay, eglContext)
                EGL14.eglTerminate(eglDisplay)
            }
            eglDisplay = EGL14.EGL_NO_DISPLAY
            eglContext = EGL14.EGL_NO_CONTEXT
            eglSurface = EGL14.EGL_NO_SURFACE
            attachedTexture = null
            program = 0
            iconProgram = 0
            iconTexture = 0
            bedVbo = 0; gridVbo = 0; iconVbo = 0; meshVbo = 0
            meshTintTexture = 0; meshTintWidth = 0; meshTintHeight = 0
            uploadedBedVer = -1L; uploadedIconVer = -1L; uploadedMeshVer = -1L; uploadedPaintVer = -1L
        }
    }

    companion object {
        // OpenGL ES 3 supports 2048 texture rows, enough for the project limit at this width.
        private const val MESH_TINT_TEXTURE_WIDTH = 1024
        private val NO_MESH_TINTS = FloatArray(0)
        private val activeViewports: MutableSet<OpenGLViewport> =
            Collections.newSetFromMap(WeakHashMap())

        fun cancelAllActiveInteractions() {
            for (vp in activeViewports.toList()) {
                vp.cancelActiveInteractions()
            }
        }

        fun resumeAll() {
            for (vp in activeViewports.toList()) {
                vp.scheduleResumeRedraw()
            }
        }

        private const val VERTEX_SHADER = """#version 300 es
precision highp float;
layout(location = 0) in vec4 aPosition;
layout(location = 1) in vec4 aNormal;
layout(location = 2) in vec4 aTint;
layout(location = 3) in vec3 aThirdPosition;
uniform mat4 uProjectionView;
uniform mat4 uModel;
uniform vec4 uColor;
uniform vec4 uCutPlane;
uniform vec4 uCutOptions;
uniform highp int uMeshMode;
uniform int uStartFace;
out vec3 vWorldPosition;
out vec3 vNormal;
out vec4 vColor;
out float vCutDistance;
out float vCutEnabled;
flat out highp int vFace;
void main() {
    vec4 position = aPosition;
    vec3 normal = aNormal.xyz;
    vFace = gl_VertexID / 3;
    if (uMeshMode == 1) {
        position = vec4(aPosition.x, aPosition.z, -aPosition.y, 1.0);
    } else if (uMeshMode == 2) {
        vec3 a = aPosition.xyz;
        vec3 b = aNormal.xyz;
        vec3 c = aThirdPosition;
        // A wireframe instance emits the three edges as vertex pairs 01, 12, 20.
        int vertex = ((gl_VertexID + 1) / 2) % 3;
        vec3 p = vertex == 0 ? a : (vertex == 1 ? b : c);
        position = vec4(p.x, p.z, -p.y, 1.0);
        vec3 n = cross(b - a, c - a);
        float lengthSquared = dot(n, n);
        n = lengthSquared > 1e-12 && !isinf(lengthSquared) ? n * inversesqrt(lengthSquared) : vec3(0, 0, 1);
        normal = vec3(n.x, n.z, -n.y);
        vFace = uStartFace + gl_InstanceID;
    }
    vec4 world = uModel * position;
    gl_Position = uProjectionView * world;
    vWorldPosition = world.xyz;
    vCutDistance = dot(uCutPlane, world);
    vCutEnabled = uCutOptions.x;
    vNormal = vec3(0);
    if (uMeshMode != 1) {
        mat3 normals = mat3(
            cross(uModel[1].xyz, uModel[2].xyz),
            cross(uModel[2].xyz, uModel[0].xyz),
            cross(uModel[0].xyz, uModel[1].xyz)
        );
        vNormal = normals * normal;
    }
    vColor = uMeshMode == 0 && aTint.a > 0.0 ? aTint : uColor;
}
"""

        private const val FRAGMENT_SHADER = """#version 300 es
precision highp float;
uniform highp int uMeshMode;
uniform bool uHasMeshTints;
uniform highp sampler2D uMeshTints;
in vec3 vWorldPosition;
in vec3 vNormal;
in vec4 vColor;
in float vCutDistance;
in float vCutEnabled;
flat in highp int vFace;
out vec4 fragColor;
void main() {
    vec3 n;
    if (uMeshMode == 1) {
        // Screen-space derivatives form a face normal pointing toward the camera on either side.
        vec3 faceNormal = cross(dFdx(vWorldPosition), dFdy(vWorldPosition));
        n = dot(faceNormal, faceNormal) > 0.0 ? normalize(faceNormal) : vec3(0, 1, 0);
    } else {
        n = normalize(vNormal);
        if (!gl_FrontFacing) n = -n;
    }
    float light = 0.40 + 0.60 * max(dot(n, normalize(vec3(-0.4, 0.9, 0.5))), 0.0);
    vec4 tint = vColor;
    if (uHasMeshTints) {
        ivec2 texel = ivec2(vFace % $MESH_TINT_TEXTURE_WIDTH, vFace / $MESH_TINT_TEXTURE_WIDTH);
        vec4 paint = texelFetch(uMeshTints, texel, 0);
        if (paint.a > 0.0) tint = paint;
    }
    vec3 color = tint.rgb;
    if (vCutEnabled > 0.5) {
        color = vCutDistance >= 0.0 ? vec3(0.25, 0.6, 1.0) : vec3(1.0, 0.55, 0.2);
        float width = max(fwidth(vCutDistance) * 1.3, 0.06);
        color = mix(vec3(1.0, 0.9, 0.2), color, smoothstep(width, width * 1.6, abs(vCutDistance)));
    }
    fragColor = vec4(color * light, tint.a);
}
"""

        private const val ICON_VERTEX_SHADER = """#version 300 es
precision highp float;
layout(location = 0) in vec3 aPosition;
layout(location = 1) in vec2 aUv;
layout(location = 2) in float aAlpha;
uniform mat4 uProjectionView;
out vec2 vUv;
out float vAlpha;
void main() {
    gl_Position = uProjectionView * vec4(aPosition, 1.0);
    vUv = aUv;
    vAlpha = aAlpha;
}
"""

        private const val ICON_FRAGMENT_SHADER = """#version 300 es
precision highp float;
in vec2 vUv;
in float vAlpha;
uniform sampler2D uTexture;
out vec4 fragColor;
void main() {
    vec4 tex = texture(uTexture, vUv);
    if (tex.a < 0.01) discard;
    fragColor = vec4(tex.rgb, tex.a * vAlpha);
}
"""
    }
}
