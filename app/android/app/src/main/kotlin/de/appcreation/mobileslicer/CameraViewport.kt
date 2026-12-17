package de.appcreation.mobileslicer

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color
import android.graphics.Matrix
import android.graphics.SurfaceTexture
import android.media.MediaCodec
import android.media.MediaFormat
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.view.Gravity
import android.view.Surface
import android.view.TextureView
import android.view.View
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.TextView
import androidx.annotation.StringRes
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger

class CameraViewportFactory(
    private val messenger: BinaryMessenger,
) : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, viewId: Int, args: Any?): PlatformView =
        CameraPlatformView(context, viewId, args, messenger)
}

/**
 * Native Android camera platform view for LAN MJPEG and RTSPS/H.264 streams.
 * Accepts framed JPEG images and H.264 access units from Dart.
 */
class CameraPlatformView(
    context: Context,
    viewId: Int,
    args: Any?,
    messenger: BinaryMessenger,
) : PlatformView, MethodChannel.MethodCallHandler {

    private val mainHandler = Handler(Looper.getMainLooper())
    private val container = FrameLayout(context)
    private val textureView = TextureView(context)
    private val imageView = ImageView(context)
    private val statusView = TextView(context)
    private val parameters = args as? Map<*, *>
    private val jpeg = parameters?.get("mode") == "jpeg"
    private val messages = AppLanguage.fromCode(parameters?.get("language") as? String).localizedContext(context)
    private val channel = MethodChannel(messenger, "plate_studio/camera/$viewId")

    private val stopped = AtomicBoolean(false)
    private val framesAccepted = AtomicInteger(0)
    @Volatile private var streamWidth = 0
    @Volatile private var streamHeight = 0
    @Volatile private var rendering = false
    @Volatile private var videoSurface: Surface? = null

    private val h264Decoder = H264Decoder()
    private val workerThread = HandlerThread("CameraDecoder").apply { start() }
    private val decoderHandler = Handler(workerThread.looper)
    private var framePending = false

    init {
        container.setBackgroundColor(Color.BLACK)
        textureView.layoutParams = FrameLayout.LayoutParams(
            FrameLayout.LayoutParams.MATCH_PARENT,
            FrameLayout.LayoutParams.MATCH_PARENT,
        )
        textureView.surfaceTextureListener = object : TextureView.SurfaceTextureListener {
            override fun onSurfaceTextureAvailable(st: SurfaceTexture, width: Int, height: Int) {
                if (stopped.get() || jpeg) return
                synchronized(h264Decoder) {
                    videoSurface?.release()
                    videoSurface = Surface(st)
                    h264Decoder.setSurface(videoSurface)
                }
                updateVideoAspectTransform()
            }

            override fun onSurfaceTextureSizeChanged(st: SurfaceTexture, width: Int, height: Int) {
                updateVideoAspectTransform()
            }

            override fun onSurfaceTextureDestroyed(st: SurfaceTexture): Boolean {
                synchronized(h264Decoder) {
                    h264Decoder.setSurface(null)
                    videoSurface?.release()
                    videoSurface = null
                }
                if (!jpeg) rendering = false
                return true
            }

            override fun onSurfaceTextureUpdated(st: SurfaceTexture) {}
        }
        container.addView(textureView)

        imageView.layoutParams = FrameLayout.LayoutParams(
            FrameLayout.LayoutParams.MATCH_PARENT,
            FrameLayout.LayoutParams.MATCH_PARENT,
        )
        imageView.scaleType = ImageView.ScaleType.FIT_CENTER
        container.addView(imageView)

        val pad = (20 * context.resources.displayMetrics.density).toInt()
        statusView.layoutParams = FrameLayout.LayoutParams(
            FrameLayout.LayoutParams.MATCH_PARENT,
            FrameLayout.LayoutParams.MATCH_PARENT,
        )
        statusView.setPadding(pad, pad, pad, pad)
        statusView.setTextColor(Color.WHITE)
        statusView.gravity = Gravity.CENTER
        statusView.text = messages.getString(R.string.camera_connecting)
        container.addView(statusView)

        channel.setMethodCallHandler(this)

    }

    override fun getView(): View = container

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "frame" -> {
                val frame = call.arguments as? ByteArray
                if (frame == null || frame.isEmpty() || frame.size > 8 * 1024 * 1024 ||
                    framePending || stopped.get()
                ) {
                    result.success(false)
                    return
                }
                framePending = true
                if (!decoderHandler.post {
                    val accepted = try {
                        !stopped.get() && if (jpeg) handleJpegFrame(frame) else handleH264Frame(frame)
                    } catch (_: Exception) {
                        postStatus(R.string.camera_decode_failed)
                        false
                    }
                    mainHandler.post {
                        framePending = false
                        result.success(accepted && !stopped.get())
                    }
                }) {
                    framePending = false
                    result.success(false)
                }
            }
            "status" -> {
                val message = when (call.arguments as? String) {
                    "camera_open_failed" -> R.string.camera_open_failed
                    "camera_format_unavailable" -> R.string.camera_format_unavailable
                    "camera_interrupted" -> R.string.camera_interrupted
                    "camera_decode_failed" -> R.string.camera_decode_failed
                    else -> null
                }
                if (message != null) postStatus(message)
                result.success(null)
            }
            "stop" -> {
                stopDecoder()
                result.success(null)
            }
            "diagnostics" -> {
                result.success(
                    mapOf(
                        "framesAccepted" to framesAccepted.get(),
                        "width" to streamWidth,
                        "height" to streamHeight,
                        "rendering" to rendering,
                    ),
                )
            }
            else -> result.notImplemented()
        }
    }

    override fun dispose() {
        channel.setMethodCallHandler(null)
        stopDecoder()
    }

    private fun stopDecoder() {
        if (!stopped.compareAndSet(false, true)) return
        synchronized(h264Decoder) {
            h264Decoder.setSurface(null)
            videoSurface?.release()
            videoSurface = null
        }
        workerThread.quitSafely()
        imageView.setImageDrawable(null)
        rendering = false
    }

    private fun handleJpegFrame(data: ByteArray): Boolean {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(data, 0, data.size, bounds)
        if (bounds.outWidth !in 1..4096 || bounds.outHeight !in 1..4096) return false
        val bitmap: Bitmap = BitmapFactory.decodeByteArray(data, 0, data.size) ?: return false
        mainHandler.post {
            if (!stopped.get()) {
                streamWidth = bitmap.width
                streamHeight = bitmap.height
                rendering = true
                framesAccepted.incrementAndGet()
                imageView.visibility = View.VISIBLE
                imageView.setImageBitmap(bitmap)
                statusView.text = ""
            }
        }
        return true
    }

    private fun handleH264Frame(data: ByteArray): Boolean = synchronized(h264Decoder) {
        val accepted = h264Decoder.accept(data)
        if (accepted) framesAccepted.incrementAndGet()
        if (h264Decoder.renderedAny) onH264FrameRendered()
        if (h264Decoder.failed) postStatus(R.string.camera_decode_failed)
        accepted
    }

    private fun onH264FrameRendered() {
        mainHandler.post {
            if (!stopped.get() && streamWidth > 0 && streamHeight > 0) {
                rendering = true
                imageView.visibility = View.GONE
                statusView.text = ""
            }
        }
    }

    private fun postStatus(@StringRes message: Int) {
        mainHandler.post {
            if (!stopped.get()) {
                statusView.text = messages.getString(message)
            }
        }
    }

    private fun updateVideoAspectTransform() {
        mainHandler.post {
            val vw = textureView.width
            val vh = textureView.height
            val sw = streamWidth
            val sh = streamHeight
            if (vw <= 0 || vh <= 0 || sw <= 0 || sh <= 0) return@post
            val viewRatio = vw.toFloat() / vh.toFloat()
            val videoRatio = sw.toFloat() / sh.toFloat()
            var scaleX = 1f
            var scaleY = 1f
            if (videoRatio > viewRatio) {
                scaleY = viewRatio / videoRatio
            } else {
                scaleX = videoRatio / viewRatio
            }
            val matrix = Matrix()
            matrix.setScale(scaleX, scaleY, vw / 2f, vh / 2f)
            textureView.setTransform(matrix)
        }
    }

    private inner class H264Decoder {
        private var codec: MediaCodec? = null
        private var surface: Surface? = null
        private var sps: ByteArray? = null
        private var pps: ByteArray? = null
        private var configured = false
        private var ptsUs = 0L
        private var needsKeyFrame = true
        @Volatile var failed = false
        @Volatile var renderedAny = false

        fun setSurface(s: Surface?) {
            if (surface === s) return
            release()
            surface = s
            tryConfigure()
        }

        fun release() {
            configured = false
            renderedAny = false
            needsKeyFrame = true
            codec?.let { c ->
                try {
                    c.stop()
                } catch (_: Exception) {
                }
                try {
                    c.release()
                } catch (_: Exception) {
                }
            }
            codec = null
        }

        fun accept(data: ByteArray): Boolean {
            val starts = ArrayList<Pair<Int, Int>>()
            var i = 0
            while (i + 3 <= data.size) {
                if (data[i].toInt() == 0 && data[i + 1].toInt() == 0) {
                    if (data[i + 2].toInt() == 1) {
                        starts.add(i to 3)
                        i += 3
                        continue
                    }
                    if (i + 4 <= data.size && data[i + 2].toInt() == 0 && data[i + 3].toInt() == 1) {
                        starts.add(i to 4)
                        i += 4
                        continue
                    }
                }
                i++
            }
            val frameOut = ByteArrayOutputStream()
            var paramsChanged = false
            var keyFrame = false
            for (idx in starts.indices) {
                val (pos, scLen) = starts[idx]
                val begin = pos + scLen
                val end = if (idx + 1 < starts.size) starts[idx + 1].first else data.size
                if (begin >= end) continue
                val nalType = data[begin].toInt() and 0x1F
                val nal = data.copyOfRange(begin, end)
                if (nalType == 7) {
                    if (sps == null || !sps!!.contentEquals(nal)) {
                        sps = nal
                        paramsChanged = true
                    }
                    continue
                }
                if (nalType == 8) {
                    if (pps == null || !pps!!.contentEquals(nal)) {
                        pps = nal
                        paramsChanged = true
                    }
                    continue
                }
                if (nalType == 5) keyFrame = true
                frameOut.write(0)
                frameOut.write(0)
                frameOut.write(0)
                frameOut.write(1)
                frameOut.write(nal)
            }
            if (paramsChanged) {
                release()
            }
            if (!configured) {
                tryConfigure()
            }
            val active = codec ?: return false
            val payload = frameOut.toByteArray()
            if (payload.isEmpty() || (needsKeyFrame && !keyFrame)) return false
            return try {
                val inputIndex = active.dequeueInputBuffer(20_000)
                var accepted = false
                if (inputIndex >= 0) {
                    val buf = active.getInputBuffer(inputIndex)
                    if (buf != null && buf.capacity() >= payload.size) {
                        buf.clear()
                        buf.put(payload)
                        active.queueInputBuffer(inputIndex, 0, payload.size, ptsUs, 0)
                        ptsUs += 33_333L
                        accepted = true
                    } else {
                        active.queueInputBuffer(inputIndex, 0, 0, 0, 0)
                    }
                }
                drainOutput(active, if (renderedAny) 0L else 10_000L)
                failed = false
                needsKeyFrame = !accepted
                accepted
            } catch (_: Exception) {
                failed = true
                release()
                false
            }
        }

        private fun tryConfigure() {
            val s = surface ?: return
            val spsBytes = sps ?: return
            val ppsBytes = pps ?: return
            if (configured) return
            try {
                val format = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, 1280, 720)
                val csd0 = ByteArray(4 + spsBytes.size)
                csd0[3] = 1
                System.arraycopy(spsBytes, 0, csd0, 4, spsBytes.size)
                val csd1 = ByteArray(4 + ppsBytes.size)
                csd1[3] = 1
                System.arraycopy(ppsBytes, 0, csd1, 4, ppsBytes.size)
                format.setByteBuffer("csd-0", ByteBuffer.wrap(csd0))
                format.setByteBuffer("csd-1", ByteBuffer.wrap(csd1))
                val c = MediaCodec.createDecoderByType(MediaFormat.MIMETYPE_VIDEO_AVC)
                codec = c
                c.configure(format, s, null, 0)
                c.start()
                configured = true
                failed = false
            } catch (_: Exception) {
                failed = true
                release()
            }
        }

        private fun drainOutput(active: MediaCodec, firstTimeoutUs: Long): Boolean {
            val info = MediaCodec.BufferInfo()
            var timeoutUs = firstTimeoutUs
            var rendered = false
            while (true) {
                val outIndex = active.dequeueOutputBuffer(info, timeoutUs)
                timeoutUs = 0L
                when {
                    outIndex >= 0 -> {
                        active.releaseOutputBuffer(outIndex, true)
                        rendered = true
                        renderedAny = true
                    }
                    outIndex == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                        val fmt = active.outputFormat
                        val w = if (fmt.containsKey("crop-right") && fmt.containsKey("crop-left")) {
                            fmt.getInteger("crop-right") - fmt.getInteger("crop-left") + 1
                        } else if (fmt.containsKey(MediaFormat.KEY_WIDTH)) {
                            fmt.getInteger(MediaFormat.KEY_WIDTH)
                        } else {
                            0
                        }
                        val h = if (fmt.containsKey("crop-bottom") && fmt.containsKey("crop-top")) {
                            fmt.getInteger("crop-bottom") - fmt.getInteger("crop-top") + 1
                        } else if (fmt.containsKey(MediaFormat.KEY_HEIGHT)) {
                            fmt.getInteger(MediaFormat.KEY_HEIGHT)
                        } else {
                            0
                        }
                        if (w > 0 && h > 0) {
                            streamWidth = w
                            streamHeight = h
                            updateVideoAspectTransform()
                        }
                    }
                    else -> break
                }
            }
            return rendered
        }
    }
}
