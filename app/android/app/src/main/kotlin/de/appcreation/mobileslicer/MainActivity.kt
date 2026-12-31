package de.appcreation.mobileslicer

import android.content.Intent
import android.os.Bundle
import android.os.SystemClock
import android.system.Os
import android.view.InputDevice
import android.view.KeyEvent
import android.view.MotionEvent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var mobileServices: MobileServices? = null
    private var toolpathGpu: ToolpathGpu? = null
    private var lastSecondaryMouseEventMs: Long = 0L

    override fun onCreate(savedInstanceState: Bundle?) {
        // Ensure C++ std::filesystem::temp_directory_path() and libslic3r use a writable cache dir.
        try {
            Os.setenv("TMPDIR", cacheDir.absolutePath, true)
        } catch (_: Throwable) {
        }
        super.onCreate(savedInstanceState)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        mobileServices = MobileServices(this, messenger)
        toolpathGpu = ToolpathGpu(messenger, flutterEngine.renderer)
        flutterEngine.platformViewsController.registry.registerViewFactory(
            "plate_studio/camera",
            CameraViewportFactory(messenger),
        )
        flutterEngine.platformViewsController.registry.registerViewFactory(
            "plate_studio/viewport",
            OpenGLViewportFactory(messenger),
        )
        flutterEngine.platformViewsController.registry.registerViewFactory(
            "plate_studio/webview",
            DeviceWebViewFactory(messenger),
        )
    }

    private fun isSecondaryMouseButton(event: MotionEvent): Boolean =
        (event.buttonState and MotionEvent.BUTTON_SECONDARY) != 0 ||
            event.actionButton == MotionEvent.BUTTON_SECONDARY

    override fun dispatchTouchEvent(ev: MotionEvent): Boolean {
        val secondary = isSecondaryMouseButton(ev)
        if (secondary) {
            lastSecondaryMouseEventMs = SystemClock.uptimeMillis()
        }
        val handled = super.dispatchTouchEvent(ev)
        // Always consume secondary mouse clicks so Android / the emulator does
        // not translate an unhandled right-click into KEYCODE_BACK and exit.
        return handled || secondary
    }

    override fun dispatchGenericMotionEvent(ev: MotionEvent): Boolean {
        val secondary = isSecondaryMouseButton(ev)
        if (secondary) {
            lastSecondaryMouseEventMs = SystemClock.uptimeMillis()
        }
        val handled = super.dispatchGenericMotionEvent(ev)
        return handled || secondary
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (event.keyCode == KeyEvent.KEYCODE_BACK) {
            val fromMouse = (event.source and InputDevice.SOURCE_MOUSE) != 0
            val recentRightClick =
                SystemClock.uptimeMillis() - lastSecondaryMouseEventMs <= 300L
            if (fromMouse || recentRightClick) {
                return true
            }
        }
        return super.dispatchKeyEvent(event)
    }

    override fun onPause() {
        OpenGLViewport.cancelAllActiveInteractions()
        super.onPause()
    }

    override fun onResume() {
        super.onResume()
        OpenGLViewport.resumeAll()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) {
            OpenGLViewport.resumeAll()
        }
    }

    @Suppress("DEPRECATION", "OVERRIDE_DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (mobileServices?.onActivityResult(requestCode, resultCode, data) != true) {
            super.onActivityResult(requestCode, resultCode, data)
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        toolpathGpu?.dispose()
        toolpathGpu = null
        mobileServices?.dispose()
        mobileServices = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
