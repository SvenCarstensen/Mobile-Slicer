package de.appcreation.orcaslicermobile

import android.annotation.SuppressLint
import android.app.Activity
import android.app.AlertDialog
import android.content.Intent
import android.graphics.Bitmap
import android.net.Uri
import android.os.Bundle
import android.os.Message
import android.view.Menu
import android.view.MenuItem
import android.webkit.CookieManager
import android.webkit.JavascriptInterface
import android.webkit.WebChromeClient
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebSettings
import android.webkit.WebStorage
import android.webkit.WebView
import android.webkit.WebViewClient
import org.json.JSONObject

/**
 * Ephemeral WebView sign-in flow for official Bambu Lab accounts (Global and China regions).
 * Mirrors iOS CloudLoginController origin checks, desktop ticket bridge, and cleanup.
 */
class CloudLoginActivity : Activity() {

    private lateinit var webView: WebView
    private var region: String = "GLOBAL"
    private var callbackBase: String = ""
    private var finished = false

    @SuppressLint("SetJavaScriptEnabled")
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        region = intent.getStringExtra(EXTRA_REGION) ?: "GLOBAL"
        callbackBase = intent.getStringExtra(EXTRA_CALLBACK_BASE) ?: ""
        title = "Sign in to Bambu account"
        actionBar?.setDisplayHomeAsUpEnabled(true)

        MobileServices.attachLoginActivity(this)
        clearEphemeralWebData()

        webView = WebView(this).apply {
            settings.javaScriptEnabled = true
            settings.domStorageEnabled = true
            settings.cacheMode = WebSettings.LOAD_NO_CACHE
            settings.setSupportMultipleWindows(true)
            settings.javaScriptCanOpenWindowsAutomatically = true
            // The official page uses BBL-Slicer to activate its desktop ticket bridge.
            settings.userAgentString =
                "Mozilla/5.0 (Linux; Android 14; Tablet) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36 BBL-Slicer/v02.09.02.62 OrcaSlicerMobile/0.4"
            addJavascriptInterface(WxJsBridge(), "_orcaWx")
            webViewClient = LoginWebViewClient()
            webChromeClient = object : WebChromeClient() {
                override fun onCreateWindow(
                    view: WebView?,
                    isDialog: Boolean,
                    isUserGesture: Boolean,
                    resultMsg: Message?,
                ): Boolean {
                    val href = view?.hitTestResult?.extra
                    if (href != null) {
                        val uri = Uri.parse(href)
                        if (uri.scheme == "https") {
                            view.loadUrl(href)
                        }
                    }
                    return false
                }
            }
        }
        setContentView(webView)
        val loginUrl = if (region == "CN") {
            "https://bambulab.cn/zh-cn/sign-in"
        } else {
            "https://bambulab.com/en/sign-in"
        }
        webView.loadUrl(loginUrl)
    }

    override fun onCreateOptionsMenu(menu: Menu): Boolean {
        menu.add(0, MENU_CANCEL, 0, "Cancel").setShowAsAction(MenuItem.SHOW_AS_ACTION_ALWAYS)
        return true
    }

    override fun onOptionsItemSelected(item: MenuItem): Boolean {
        if (item.itemId == android.R.id.home || item.itemId == MENU_CANCEL) {
            complete(null)
            return true
        }
        return super.onOptionsItemSelected(item)
    }

    @Deprecated("Deprecated in Java")
    override fun onBackPressed() {
        if (this::webView.isInitialized && webView.canGoBack()) {
            webView.goBack()
        } else {
            complete(null)
        }
    }

    override fun onDestroy() {
        MobileServices.detachLoginActivity(this)
        if (!finished) {
            finished = true
            MobileServices.finishLogin(null)
        }
        if (this::webView.isInitialized) {
            webView.removeJavascriptInterface("_orcaWx")
            webView.stopLoading()
            webView.clearHistory()
            webView.clearCache(true)
            webView.destroy()
        }
        clearEphemeralWebData()
        super.onDestroy()
    }

    private fun complete(payload: String?) {
        if (finished) return
        finished = true
        MobileServices.finishLogin(payload)
    }

    private fun clearEphemeralWebData() {
        try {
            CookieManager.getInstance().removeAllCookies(null)
            CookieManager.getInstance().flush()
            WebStorage.getInstance().deleteAllData()
        } catch (_: Exception) {
        }
    }

    private fun isTrustedOrigin(urlString: String?): Boolean {
        if (urlString.isNullOrEmpty()) return false
        val uri = Uri.parse(urlString)
        val host = uri.host?.lowercase() ?: return false
        if (uri.scheme != "https") return false
        return host == "bambulab.com" || host.endsWith(".bambulab.com") ||
            host == "bambulab.cn" || host.endsWith(".bambulab.cn")
    }

    private fun injectWxShim(view: WebView) {
        view.evaluateJavascript(
            """
            (function() {
              if (window._orcaWx && (!window.wx || !window.wx.__orcaWrapped)) {
                window.wx = {
                  __orcaWrapped: true,
                  postMessage: function(m) {
                    window._orcaWx.postMessage(typeof m === 'string' ? m : JSON.stringify(m));
                  }
                };
              }
            })();
            """.trimIndent(),
            null,
        )
    }

    private inner class WxJsBridge {
        @JavascriptInterface
        fun postMessage(raw: String?) {
            if (raw.isNullOrEmpty()) return
            runOnUiThread {
                if (finished || !isTrustedOrigin(webView.url)) return@runOnUiThread
                val json = try {
                    JSONObject(raw)
                } catch (_: Exception) {
                    return@runOnUiThread
                }
                when (val command = json.optString("command", "")) {
                    "user_login", "user_ticket_login" -> complete(raw)
                    "get_localhost_url" -> {
                        if (callbackBase.isNotEmpty()) {
                            val response = JSONObject().apply {
                                put("command", command)
                                put("sequence_id", json.opt("sequence_id") ?: "")
                                put(
                                    "response",
                                    JSONObject().apply {
                                        put("base_url", callbackBase)
                                        put("result", "success")
                                    },
                                )
                            }
                            webView.evaluateJavascript("window.postMessage($response, '*');", null)
                        }
                    }
                    "thirdparty_login", "new_webpage" -> {
                        val address = json.optJSONObject("data")?.optString("url", "") ?: ""
                        val uri = Uri.parse(address)
                        if (uri.scheme == "https") {
                            try {
                                startActivity(Intent(Intent.ACTION_VIEW, uri))
                            } catch (_: Exception) {
                            }
                        }
                    }
                }
            }
        }
    }

    private inner class LoginWebViewClient : WebViewClient() {
        override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
            val scheme = request.url?.scheme?.lowercase() ?: return true
            return !(scheme == "https" || scheme == "about")
        }

        override fun onPageStarted(view: WebView, url: String?, favicon: Bitmap?) {
            super.onPageStarted(view, url, favicon)
            injectWxShim(view)
        }

        override fun onPageCommitVisible(view: WebView, url: String?) {
            super.onPageCommitVisible(view, url)
            injectWxShim(view)
        }

        override fun onPageFinished(view: WebView, url: String?) {
            super.onPageFinished(view, url)
            injectWxShim(view)
        }

        override fun onReceivedError(
            view: WebView,
            request: WebResourceRequest,
            error: WebResourceError,
        ) {
            super.onReceivedError(view, request, error)
            if (!request.isForMainFrame || finished) return
            AlertDialog.Builder(this@CloudLoginActivity)
                .setTitle("Sign-in is unreachable")
                .setMessage("Check your internet connection and try again.")
                .setPositiveButton("Try again") { _, _ -> view.reload() }
                .setNegativeButton("Cancel") { _, _ -> complete(null) }
                .setOnCancelListener { complete(null) }
                .show()
        }
    }

    companion object {
        const val EXTRA_REGION = "region"
        const val EXTRA_CALLBACK_BASE = "callbackBase"
        private const val MENU_CANCEL = 1
    }
}
