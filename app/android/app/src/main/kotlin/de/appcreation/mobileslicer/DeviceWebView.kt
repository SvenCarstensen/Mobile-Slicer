package de.appcreation.mobileslicer

import android.annotation.SuppressLint
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.graphics.Bitmap
import android.graphics.Color
import android.os.Handler
import android.os.Looper
import android.view.View
import android.webkit.WebChromeClient
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature
import java.net.InetAddress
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
    private val initialUrl = (args as? Map<*, *>)?.get("url") as? String
    private val approvedOrigin = initialUrl?.let(Uri::parse)?.takeIf {
        it.scheme == "https" || (it.scheme == "http" && isLocalIp(it.host))
    }?.let(::origin)
    private var disposed = false

    init {
        if (WebViewFeature.isFeatureSupported(WebViewFeature.MULTI_PROFILE)) {
            WebViewCompat.setProfile(webView, "mobile-slicer-printer")
        }
        webView.setBackgroundColor(Color.parseColor("#242428"))
        webView.settings.apply {
            javaScriptEnabled = true
            domStorageEnabled = true
            loadWithOverviewMode = true
            useWideViewPort = true
            builtInZoomControls = true
            displayZoomControls = false
            allowFileAccess = false
            allowContentAccess = false
            mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
            userAgentString = "$userAgentString MobileSlicer/0.4"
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
                val url = request?.url ?: return true
                if (isApproved(url)) return false
                if (request.isForMainFrame && request.hasGesture()) openExternal(url)
                return true
            }

            override fun shouldInterceptRequest(
                view: WebView?,
                request: WebResourceRequest?,
            ): WebResourceResponse? {
                val url = request?.url ?: return null
                if ((request.isForMainFrame || url.scheme == "http") && !isApproved(url)) {
                    return WebResourceResponse("text/plain", "utf-8", null)
                }
                return null
            }

            override fun onPageStarted(view: WebView?, url: String?, favicon: Bitmap?) {
                if (url == null || !isApproved(Uri.parse(url))) {
                    view?.stopLoading()
                    return
                }
                emit(
                    "onPageStarted",
                    mapOf(
                        "url" to url,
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

        initialUrl?.let { if (isApproved(Uri.parse(it))) webView.loadUrl(it) }
    }

    private fun isApproved(uri: Uri): Boolean =
        approvedOrigin != null && origin(uri) == approvedOrigin

    private fun openExternal(uri: Uri) {
        if (uri.scheme != "https" || origin(uri) == null) return
        runCatching { webView.context.startActivity(Intent(Intent.ACTION_VIEW, uri)) }
    }

    private fun origin(uri: Uri): Triple<String, String, Int>? {
        val scheme = uri.scheme?.lowercase() ?: return null
        val host = uri.host?.lowercase() ?: return null
        if (host.isEmpty() || uri.userInfo != null || (scheme != "http" && scheme != "https")) return null
        val port = if (uri.port != -1) uri.port else if (scheme == "https") 443 else 80
        if (port !in 1..65535) return null
        return Triple(scheme, host, port)
    }

    private fun isLocalIp(host: String?): Boolean {
        if (host == null) return false
        val value = host.removePrefix("[").removeSuffix("]")
        if (value.contains(':') && value.all { it in "0123456789abcdefABCDEF:" }) {
            val address = runCatching { InetAddress.getByName(value) }.getOrNull() ?: return false
            return address.isLoopbackAddress || address.isLinkLocalAddress ||
                (address.address.size == 16 && (address.address[0].toInt() and 0xfe) == 0xfc)
        }
        val octets = value.split('.')
        if (octets.size != 4 || octets.any { !it.matches(Regex("0|[1-9][0-9]{0,2}")) }) return false
        val bytes = octets.map(String::toInt)
        if (bytes.any { it !in 0..255 }) return false
        val first = bytes[0]
        val second = bytes[1]
        return first == 10 || first == 127 || (first == 169 && second == 254) ||
            (first == 172 && second in 16..31) || (first == 192 && second == 168)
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
                    val uri = Uri.parse(url)
                    if (isApproved(uri)) webView.loadUrl(url) else openExternal(uri)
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
