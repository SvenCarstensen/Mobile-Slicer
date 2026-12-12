package de.appcreation.orcaslicermobile

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Color
import android.os.Handler
import android.os.Looper
import android.view.View
import android.webkit.WebChromeClient
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory

class DeviceWebViewFactory(
    private val messenger: BinaryMessenger,
) : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, viewId: Int, args: Any?): PlatformView =
        DeviceWebPlatformView(context, viewId, args, messenger)
}

/**
 * Embedded native Android WebView PlatformView for printer web interfaces
 * (Mainsail, Fluidd, OctoPrint, PrusaLink, Duet Web Control, etc.) inside
 * the Device tab.
 */
@SuppressLint("SetJavaScriptEnabled")
class DeviceWebPlatformView(
    context: Context,
    viewId: Int,
    args: Any?,
    messenger: BinaryMessenger,
) : PlatformView, MethodChannel.MethodCallHandler {

    private val mainHandler = Handler(Looper.getMainLooper())
    private val channel = MethodChannel(messenger, "plate_studio/webview/$viewId")
    private val webView = WebView(context)
    private var disposed = false

    init {
        webView.setBackgroundColor(Color.parseColor("#242428"))
        webView.settings.apply {
            javaScriptEnabled = true
            domStorageEnabled = true
            loadWithOverviewMode = true
            useWideViewPort = true
            builtInZoomControls = true
            displayZoomControls = false
            mixedContentMode = WebSettings.MIXED_CONTENT_COMPATIBILITY_MODE
            userAgentString = "$userAgentString OrcaSlicerMobile/0.4"
        }

        webView.webChromeClient = object : WebChromeClient() {
            override fun onProgressChanged(view: WebView?, newProgress: Int) {
                emit("onProgress", mapOf("progress" to newProgress))
            }
        }

        webView.webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(
                view: WebView?,
                request: WebResourceRequest?,
            ): Boolean {
                val scheme = request?.url?.scheme?.lowercase()
                return scheme != "http" && scheme != "https"
            }

            override fun onPageStarted(view: WebView?, url: String?, favicon: Bitmap?) {
                emit(
                    "onPageStarted",
                    mapOf(
                        "url" to (url ?: ""),
                        "canGoBack" to webView.canGoBack(),
                        "canGoForward" to webView.canGoForward(),
                    ),
                )
            }

            override fun onPageFinished(view: WebView?, url: String?) {
                emit(
                    "onPageFinished",
                    mapOf(
                        "url" to (url ?: ""),
                        "title" to (view?.title ?: ""),
                        "canGoBack" to webView.canGoBack(),
                        "canGoForward" to webView.canGoForward(),
                    ),
                )
            }

            override fun onReceivedError(
                view: WebView?,
                request: WebResourceRequest?,
                error: WebResourceError?,
            ) {
                if (request?.isForMainFrame != true) return
                emit(
                    "onError",
                    mapOf(
                        "url" to (request.url?.toString() ?: ""),
                        "message" to (error?.description?.toString() ?: "Could not load page."),
                    ),
                )
            }
        }

        channel.setMethodCallHandler(this)

        val map = args as? Map<*, *>
        val initialUrl = map?.get("url") as? String
        if (!initialUrl.isNullOrBlank()) {
            webView.loadUrl(initialUrl)
        }
    }

    private fun emit(method: String, payload: Map<String, Any>) {
        if (disposed) return
        mainHandler.post {
            if (!disposed) {
                channel.invokeMethod(method, payload)
            }
        }
    }

    override fun getView(): View = webView

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (disposed) {
            result.success(null)
            return
        }
        when (call.method) {
            "loadUrl" -> {
                val url = call.argument<String>("url")
                if (!url.isNullOrBlank()) {
                    webView.loadUrl(url)
                }
                result.success(null)
            }
            "reload" -> {
                webView.reload()
                result.success(null)
            }
            "goBack" -> {
                if (webView.canGoBack()) webView.goBack()
                result.success(null)
            }
            "goForward" -> {
                if (webView.canGoForward()) webView.goForward()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    override fun dispose() {
        disposed = true
        channel.setMethodCallHandler(null)
        webView.stopLoading()
        webView.webChromeClient = null
        webView.webViewClient = WebViewClient()
        webView.loadUrl("about:blank")
        webView.destroy()
    }
}
