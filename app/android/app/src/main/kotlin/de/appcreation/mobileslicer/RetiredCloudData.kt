package de.appcreation.mobileslicer

import android.content.Context
import android.util.Log
import android.webkit.WebStorage
import androidx.webkit.ProfileStore
import androidx.webkit.WebStorageCompat
import androidx.webkit.WebViewFeature
import java.io.File
import java.nio.file.Files
import java.security.KeyStore

/** Removes data written by earlier Android builds of Bambu account sign-in. */
internal object RetiredCloudData {
    private const val TAG = "MobileSlicerMigration"
    private const val MIGRATIONS = "org.community.plateStudio.migrations"
    private const val CREDENTIALS_REMOVED = "retired-bambu-credentials"
    private const val PROFILES_REMOVED = "retired-bambu-web-profiles"
    private const val SITES_REMOVED = "retired-bambu-web-sites"
    private const val CLOUD_PREFS = "org.community.plateStudio.cloud"
    private const val SESSION_KEY_ALIAS = "org.community.plateStudio.cloud.session"
    private val retiredProfile = Regex(
        "mobile-slicer-cloud-login-[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}",
    )
    private val legacySites = listOf("bambulab.com", "bambulab.cn")

    internal fun isRetiredLoginProfile(name: String): Boolean = retiredProfile.matches(name)

    // Called on the activity's main thread before exposing its Flutter bridge.
    fun remove(context: Context) {
        val migrations = context.getSharedPreferences(MIGRATIONS, Context.MODE_PRIVATE)
        if (!migrations.getBoolean(CREDENTIALS_REMOVED, false)) {
            val keyRemoved = attempt("session key") {
                val keyStore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
                if (keyStore.containsAlias(SESSION_KEY_ALIAS)) keyStore.deleteEntry(SESSION_KEY_ALIAS)
                check(!keyStore.containsAlias(SESSION_KEY_ALIAS))
            }
            val recordsRemoved = attempt("session records") {
                val cloudPrefs = context.getSharedPreferences(CLOUD_PREFS, Context.MODE_PRIVATE)
                check(cloudPrefs.edit().remove("session").remove("signing").remove("pending-job").commit())
                for (name in listOf("cloud-logout", "cloud-logout.bak", "cloud-logout.new")) {
                    Files.deleteIfExists(File(context.noBackupFilesDir, name).toPath())
                }
            }
            if (keyRemoved && recordsRemoved) migrations.edit().putBoolean(CREDENTIALS_REMOVED, true).apply()
        }

        if (!migrations.getBoolean(PROFILES_REMOVED, false)) {
            attempt("sign-in profiles") {
                if (WebViewFeature.isFeatureSupported(WebViewFeature.MULTI_PROFILE)) {
                    val store = ProfileStore.getInstance()
                    store.allProfileNames.filter(::isRetiredLoginProfile).forEach { store.deleteProfile(it) }
                    check(store.allProfileNames.none(::isRetiredLoginProfile))
                    migrations.edit().putBoolean(PROFILES_REMOVED, true).apply()
                }
            }
        }

        if (!migrations.getBoolean(SITES_REMOVED, false)) {
            attempt("legacy sign-in website data") {
                // Older versions used the default WebView profile. Clear only the
                // Bambu sites and retry on future starts if site deletion is unavailable.
                if (WebViewFeature.isFeatureSupported(WebViewFeature.DELETE_BROWSING_DATA)) {
                    val storage = WebStorage.getInstance()
                    var remaining = legacySites.size
                    for (site in legacySites) {
                        WebStorageCompat.deleteBrowsingDataForSite(storage, site) {
                            remaining--
                            if (remaining == 0) migrations.edit().putBoolean(SITES_REMOVED, true).apply()
                        }
                    }
                }
            }
        }
    }

    private fun attempt(description: String, cleanup: () -> Unit): Boolean = try {
        cleanup()
        true
    } catch (_: Exception) {
        Log.w(TAG, "Could not remove retired Bambu $description")
        false
    }
}
