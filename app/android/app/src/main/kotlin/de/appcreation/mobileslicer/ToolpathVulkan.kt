package de.appcreation.mobileslicer

import android.view.Surface
import androidx.annotation.Keep

/** JNI entry points for the Vulkan backend, called exclusively on the GPU worker. */
@Keep
internal object ToolpathVulkan {
    init {
        System.loadLibrary("toolpath_vulkan")
    }

    external fun nativeCreate(surface: Surface, width: Int, height: Int): Long

    external fun nativeUpload(
        handle: Long,
        vertices: ByteArray,
        indices: IntArray,
        travels: FloatArray?,
    ): Boolean

    external fun nativeDraw(
        handle: Long,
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
    ): Boolean

    external fun nativeReleaseWindow(handle: Long)

    external fun nativeDestroy(handle: Long)
}
