package de.appcreation.mobileslicer

import android.annotation.SuppressLint
import android.app.Activity
import android.app.AlertDialog
import android.content.Intent
import android.content.res.Resources
import android.graphics.Bitmap
import android.net.Uri
import android.os.Bundle
import android.os.Message
import android.view.Menu
import android.view.MenuItem
import android.webkit.WebChromeClient
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import android.webkit.WebResourceResponse
import androidx.annotation.StringRes
import androidx.webkit.JavaScriptReplyProxy
import androidx.webkit.ProfileStore
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature
import org.json.JSONObject
import java.util.UUID

/**
 * Ephemeral WebView sign-in flow for official Bambu Lab accounts (Global and China regions).
 * Mirrors iOS CloudLoginController origin checks, desktop ticket bridge, and cleanup.
 */
class CloudLoginActivity : Activity() {

    private lateinit var webView: WebView
    private var region: String = "GLOBAL"
    private var callbackBase: String = ""
    private var finished = false
    private var loginProfile: String? = null
    private lateinit var originPolicy: CloudLoginOriginPolicy
    private lateinit var localizedResources: Resources

    @SuppressLint("SetJavaScriptEnabled")
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        region = intent.getStringExtra(EXTRA_REGION) ?: "GLOBAL"
        originPolicy = CloudLoginOriginPolicy(region)
        callbackBase = intent.getStringExtra(EXTRA_CALLBACK_BASE) ?: ""
        val language = AppLanguage.fromCode(intent.getStringExtra(EXTRA_LANGUAGE))
        localizedResources = language.localizedContext(this).resources
        title = text(R.string.cloud_login_title)
        actionBar?.apply {
            setDisplayHomeAsUpEnabled(true)
            setHomeActionContentDescription(text(R.string.cloud_login_cancel))
        }

        MobileServices.attachLoginActivity(this)
        if (!WebViewFeature.isFeatureSupported(WebViewFeature.WEB_MESSAGE_LISTENER) ||
            !WebViewFeature.isFeatureSupported(WebViewFeature.DOCUMENT_START_SCRIPT) ||
            !WebViewFeature.isFeatureSupported(WebViewFeature.MULTI_PROFILE)
        ) {
            AlertDialog.Builder(this@CloudLoginActivity)
                .setTitle(text(R.string.cloud_login_webview_update))
                .setMessage(text(R.string.cloud_login_webview_required))
                .setPositiveButton(text(R.string.cloud_login_close)) { _, _ -> complete(null) }
                .setOnCancelListener { complete(null) }
                .show()
            return
        }

        val profileStore = ProfileStore.getInstance()
        for (profile in profileStore.allProfileNames.filter { it.startsWith(LOGIN_PROFILE_PREFIX) }) {
            runCatching { profileStore.deleteProfile(profile) }
        }
        val profile = LOGIN_PROFILE_PREFIX + UUID.randomUUID()
        loginProfile = profile
        webView = WebView(this).apply {
            WebViewCompat.setProfile(this, profile)
            settings.javaScriptEnabled = true
            settings.domStorageEnabled = true
            settings.cacheMode = WebSettings.LOAD_NO_CACHE
            settings.allowFileAccess = false
            settings.allowContentAccess = false
            settings.mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
            settings.setSupportMultipleWindows(true)
            // The official page uses BBL-Slicer to activate its desktop ticket bridge.
            settings.userAgentString =
                "Mozilla/5.0 (Linux; Android 14; Tablet) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36 BBL-Slicer/v02.09.02.62 MobileSlicer/0.4"
            WebViewCompat.addWebMessageListener(this, BRIDGE_NAME, originPolicy.origins) { _, message, sourceOrigin, mainFrame, reply ->
                if (acceptsLoginOrigin(sourceOrigin, mainFrame)) {
                    handleLoginMessage(runCatching { message.data }.getOrNull(), reply)
                }
            }
            WebViewCompat.addDocumentStartJavaScript(this, WX_SHIM, originPolicy.origins)
            webViewClient = LoginWebViewClient()
            webChromeClient = object : WebChromeClient() {
                override fun onCreateWindow(
                    view: WebView?,
                    isDialog: Boolean,
                    isUserGesture: Boolean,
                    resultMsg: Message?,
                ): Boolean {
                    if (isUserGesture) {
                        val uri = view?.hitTestResult?.extra?.let(Uri::parse)
                        if (uri != null && isLoginOrigin(uri)) view.loadUrl(uri.toString())
                        else if (uri != null) openExternalLogin(uri)
                    }
                    return false
                }
            }
        }
        setContentView(webView)
        val loginUrl = if (region == "CN") {
            "https://bambulab.cn/zh-cn/sign-in"
        } else {
            "https://bambulab.com/${language.code}/sign-in"
        }
        webView.loadUrl(loginUrl)
    }

    private fun text(@StringRes message: Int): String = localizedResources.getString(message)

    override fun onCreateOptionsMenu(menu: Menu): Boolean {
        menu.add(0, MENU_CANCEL, 0, text(R.string.cloud_login_cancel))
            .setShowAsAction(MenuItem.SHOW_AS_ACTION_ALWAYS)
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
            WebViewCompat.removeWebMessageListener(webView, BRIDGE_NAME)
            webView.stopLoading()
            webView.clearHistory()
            webView.destroy()
        }
        loginProfile?.let { profile ->
            runCatching { ProfileStore.getInstance().deleteProfile(profile) }
        }
        super.onDestroy()
    }

    private fun complete(payload: String?) {
        if (finished) return
        finished = true
        MobileServices.finishLogin(payload)
    }

    private fun isHttpsOrigin(uri: Uri): Boolean =
        uri.scheme == "https" && (uri.port == -1 || uri.port == 443) &&
            uri.userInfo == null && !uri.host.isNullOrEmpty()

    private fun acceptsLoginOrigin(uri: Uri, mainFrame: Boolean): Boolean =
        originPolicy.accepts(uri.scheme, uri.host, uri.port, uri.userInfo, mainFrame)

    private fun isLoginOrigin(uri: Uri): Boolean = acceptsLoginOrigin(uri, mainFrame = true)

    private fun openExternalLogin(uri: Uri) {
        if (!isHttpsOrigin(uri) || uri.host?.lowercase() !in EXTERNAL_LOGIN_HOSTS) return
        runCatching { startActivity(Intent(Intent.ACTION_VIEW, uri)) }
    }

    private fun handleLoginMessage(raw: String?, reply: JavaScriptReplyProxy) {
        if (finished || raw.isNullOrEmpty() || raw.length > 64 * 1024) return
        val message = runCatching { JSONObject(raw) }.getOrNull() ?: return
        when (val command = message.optString("command")) {
            "user_login", "user_ticket_login" -> complete(raw)
            "get_localhost_url" -> {
                if (callbackBase.isEmpty()) return
                val response = JSONObject()
                    .put("base_url", callbackBase)
                    .put("result", "success")
                reply.postMessage(
                    JSONObject().put("command", command)
                        .put("sequence_id", message.opt("sequence_id") ?: "")
                        .put("response", response)
                        .toString(),
                )
            }
            "thirdparty_login", "new_webpage" -> {
                val url = message.optJSONObject("data")?.optString("url") ?: return
                openExternalLogin(Uri.parse(url))
            }
        }
    }

    private inner class LoginWebViewClient : WebViewClient() {
        override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
            if (isLoginOrigin(request.url)) return false
            if (request.isForMainFrame && request.hasGesture()) openExternalLogin(request.url)
            return true
        }

        override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest): WebResourceResponse? {
            // The navigation callback is skipped for some user agent loads, including POST.
            if (request.isForMainFrame && !isLoginOrigin(request.url)) {
                return WebResourceResponse("text/plain", "utf-8", null)
            }
            return null
        }

        override fun onPageStarted(view: WebView, url: String?, favicon: Bitmap?) {
            if (url != null && !isLoginOrigin(Uri.parse(url))) view.stopLoading()
        }

        override fun onReceivedError(
            view: WebView,
            request: WebResourceRequest,
            error: WebResourceError,
        ) {
            super.onReceivedError(view, request, error)
            if (!request.isForMainFrame || finished) return
            AlertDialog.Builder(this@CloudLoginActivity)
                .setTitle(text(R.string.cloud_login_unreachable))
                .setMessage(text(R.string.cloud_login_check_connection))
                .setPositiveButton(text(R.string.cloud_login_try_again)) { _, _ -> view.reload() }
                .setNegativeButton(text(R.string.cloud_login_cancel)) { _, _ -> complete(null) }
                .setOnCancelListener { complete(null) }
                .show()
        }
    }

    companion object {
        const val EXTRA_REGION = "region"
        const val EXTRA_CALLBACK_BASE = "callbackBase"
        const val EXTRA_LANGUAGE = "language"
        private const val MENU_CANCEL = 1
        private const val BRIDGE_NAME = "_mobileSlicerLogin"
        private const val LOGIN_PROFILE_PREFIX = "mobile-slicer-cloud-login-"
        private val EXTERNAL_LOGIN_HOSTS = setOf(
            "accounts.google.com", "appleid.apple.com", "account.apple.com",
            "open.weixin.qq.com", "weixin.qq.com",
        )
        private const val WX_SHIM = """
            if (window === window.top && window._mobileSlicerLogin) {
                window.wx = {
                    postMessage: (message) => window._mobileSlicerLogin.postMessage(
                        typeof message === 'string' ? message : JSON.stringify(message)
                    )
                };
                window._mobileSlicerLogin.onmessage = ({data}) => {
                    window.postMessage(JSON.parse(data), window.location.origin);
                };
            }
        """
    }
}
