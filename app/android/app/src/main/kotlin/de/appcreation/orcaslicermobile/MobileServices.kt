package de.appcreation.orcaslicermobile

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.lang.ref.WeakReference
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * Handles Android Keystore-backed session persistence and Bambu Lab WebView sign-in
 * over the shared `plate_studio/mobile` MethodChannel.
 */
class MobileServices(
    private val activity: Activity,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler {

    private val channel = MethodChannel(messenger, "plate_studio/mobile")
    private val store = SecureSessionStore(activity.applicationContext)

    init {
        store.removeLegacyCloudPrintData()
        channel.setMethodCallHandler(this)
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        finishLogin(null)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "cloudLogin" -> {
                if (pendingLoginResult != null) {
                    result.error("busy", "Sign-in is already open", null)
                    return
                }
                val args = call.arguments as? Map<*, *>
                val region = args?.get("region") as? String ?: "GLOBAL"
                val callbackBase = args?.get("callbackBase") as? String ?: ""
                pendingLoginResult = result
                val intent = Intent(activity, CloudLoginActivity::class.java).apply {
                    putExtra(CloudLoginActivity.EXTRA_REGION, region)
                    putExtra(CloudLoginActivity.EXTRA_CALLBACK_BASE, callbackBase)
                }
                activity.startActivity(intent)
            }
            "cloudFinish" -> {
                finishLogin(call.arguments as? String)
                result.success(null)
            }
            "secureRead" -> {
                store.removeLegacyCloudPrintData()
                try {
                    result.success(store.read())
                } catch (e: Exception) {
                    result.error("keystore", "Could not read credentials", e.message)
                }
            }
            "secureWrite" -> {
                store.removeLegacyCloudPrintData()
                val text = call.arguments as? String
                if (text == null) {
                    result.error("data", "Invalid session", null)
                    return
                }
                try {
                    store.write(text)
                    result.success(null)
                } catch (e: Exception) {
                    result.error("keystore", "Could not securely save credentials", e.message)
                }
            }
            "secureDelete" -> {
                store.removeLegacyCloudPrintData()
                try {
                    store.delete()
                    result.success(null)
                } catch (e: Exception) {
                    result.error("keystore", "Could not delete credentials", e.message)
                }
            }
            else -> result.notImplemented()
        }
    }

    companion object {
        @Volatile
        private var pendingLoginResult: MethodChannel.Result? = null

        @Volatile
        private var activeLoginActivity: WeakReference<CloudLoginActivity>? = null

        fun attachLoginActivity(activity: CloudLoginActivity) {
            activeLoginActivity = WeakReference(activity)
        }

        fun detachLoginActivity(activity: CloudLoginActivity) {
            if (activeLoginActivity?.get() === activity) {
                activeLoginActivity = null
            }
        }

        fun finishLogin(payload: String?) {
            val activity = activeLoginActivity?.get()
            activeLoginActivity = null
            val pending = pendingLoginResult
            pendingLoginResult = null
            activity?.let { act ->
                act.runOnUiThread {
                    if (!act.isFinishing && !act.isDestroyed) {
                        act.finish()
                    }
                }
            }
            pending?.success(payload)
        }
    }
}

/**
 * Encrypts the cloud account session with an AndroidKeyStore AES-256-GCM key and stores
 * IV + ciphertext in private SharedPreferences.
 */
class SecureSessionStore(context: Context) {
    private val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

    fun removeLegacyCloudPrintData() {
        if (prefs.contains("signing") || prefs.contains("pending-job")) {
            prefs.edit().remove("signing").remove("pending-job").apply()
        }
    }

    fun read(): String? {
        val encoded = prefs.getString(KEY_SESSION, null) ?: return null
        val raw = Base64.decode(encoded, Base64.NO_WRAP)
        if (raw.size <= GCM_IV_BYTES) return null
        val iv = raw.copyOfRange(0, GCM_IV_BYTES)
        val ciphertext = raw.copyOfRange(GCM_IV_BYTES, raw.size)
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.DECRYPT_MODE, getOrCreateKey(), GCMParameterSpec(GCM_TAG_BITS, iv))
        return String(cipher.doFinal(ciphertext), Charsets.UTF_8)
    }

    fun write(value: String) {
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.ENCRYPT_MODE, getOrCreateKey())
        val iv = cipher.iv
        val ciphertext = cipher.doFinal(value.toByteArray(Charsets.UTF_8))
        val combined = ByteArray(iv.size + ciphertext.size)
        System.arraycopy(iv, 0, combined, 0, iv.size)
        System.arraycopy(ciphertext, 0, combined, iv.size, ciphertext.size)
        val encoded = Base64.encodeToString(combined, Base64.NO_WRAP)
        if (!prefs.edit().putString(KEY_SESSION, encoded).commit()) {
            throw IllegalStateException("Could not persist encrypted session")
        }
    }

    fun delete() {
        prefs.edit().remove(KEY_SESSION).commit()
    }

    private fun getOrCreateKey(): SecretKey {
        val ks = KeyStore.getInstance(ANDROID_KEYSTORE).apply { load(null) }
        (ks.getKey(KEY_ALIAS, null) as? SecretKey)?.let { return it }
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, ANDROID_KEYSTORE)
        val spec = KeyGenParameterSpec.Builder(
            KEY_ALIAS,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
        )
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .build()
        generator.init(spec)
        return generator.generateKey()
    }

    companion object {
        private const val ANDROID_KEYSTORE = "AndroidKeyStore"
        private const val KEY_ALIAS = "org.community.plateStudio.cloud.session"
        private const val PREFS_NAME = "org.community.plateStudio.cloud"
        private const val KEY_SESSION = "session"
        private const val TRANSFORMATION = "AES/GCM/NoPadding"
        private const val GCM_IV_BYTES = 12
        private const val GCM_TAG_BITS = 128
    }
}
