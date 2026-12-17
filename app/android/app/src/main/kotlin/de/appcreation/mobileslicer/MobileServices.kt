package de.appcreation.mobileslicer

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import android.util.Base64
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileNotFoundException
import java.lang.ref.WeakReference
import java.nio.file.Files
import java.nio.file.LinkOption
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
    private val printerStore = SecurePrinterStore(activity.applicationContext)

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
                val args = call.arguments as? Map<*, *>
                val language = AppLanguage.fromCode(args?.get("language") as? String)
                if (pendingLoginResult != null) {
                    val message = language.localizedContext(activity).getString(R.string.cloud_login_busy)
                    result.error("busy", message, null)
                    return
                }
                val region = args?.get("region") as? String ?: "GLOBAL"
                val callbackBase = args?.get("callbackBase") as? String ?: ""
                pendingLoginResult = result
                val intent = Intent(activity, CloudLoginActivity::class.java).apply {
                    putExtra(CloudLoginActivity.EXTRA_REGION, region)
                    putExtra(CloudLoginActivity.EXTRA_CALLBACK_BASE, callbackBase)
                    putExtra(CloudLoginActivity.EXTRA_LANGUAGE, language.code)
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
                } catch (_: PendingLogoutException) {
                    pendingLogout(result)
                } catch (_: Exception) {
                    result.error("keystore", "Could not read credentials", null)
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
                } catch (_: PendingLogoutException) {
                    pendingLogout(result)
                } catch (_: Exception) {
                    result.error("keystore", "Could not securely save credentials", null)
                }
            }
            "secureDelete" -> {
                store.removeLegacyCloudPrintData()
                try {
                    store.delete()
                    result.success(null)
                } catch (_: PendingLogoutException) {
                    pendingLogout(result)
                } catch (_: Exception) {
                    result.error("keystore", "Could not start secure sign-out", null)
                }
            }
            "printerConnectionsRead", "printerConnectionsWrite" -> {
                try {
                    if (call.method == "printerConnectionsRead") {
                        result.success(printerStore.read())
                    } else {
                        val value = call.arguments as? String
                            ?: throw IllegalArgumentException("Invalid printer settings")
                        printerStore.write(value)
                        result.success(null)
                    }
                } catch (_: Exception) {
                    result.error("printerStorage", "Could not access protected printer settings", null)
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun pendingLogout(result: MethodChannel.Result) {
        result.error("logoutPending", "The saved session still needs to be removed", null)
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

private class PendingLogoutException : IllegalStateException()

/**
 * Encrypts the cloud account session with an AndroidKeyStore AES-256-GCM key.
 * A separate durable marker blocks restoration during an interrupted sign-out.
 */
class SecureSessionStore(context: Context) {
    private val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
    private val logout = AtomicFile(File(context.noBackupFilesDir, "cloud-logout"))

    fun removeLegacyCloudPrintData() {
        if (prefs.contains("signing") || prefs.contains("pending-job")) {
            prefs.edit().remove("signing").remove("pending-job").apply()
        }
    }

    fun read(): String? {
        finishPendingLogout()
        val encoded = prefs.getString(KEY_SESSION, null) ?: return null
        return AndroidVault.decrypt(Base64.decode(encoded, Base64.NO_WRAP), KEY_ALIAS)
            .toString(Charsets.UTF_8)
    }

    fun write(value: String) {
        finishPendingLogout()
        val encrypted = AndroidVault.encrypt(value.toByteArray(Charsets.UTF_8), KEY_ALIAS)
        val encoded = Base64.encodeToString(encrypted, Base64.NO_WRAP)
        check(prefs.edit().putString(KEY_SESSION, encoded).commit()) {
            "Could not persist encrypted session"
        }
    }

    fun delete() {
        if (!logout.baseFile.exists()) AndroidVault.writeAtomically(logout, byteArrayOf(1))
        finishPendingLogout()
    }

    private fun finishPendingLogout() {
        if (!logout.baseFile.exists()) return
        try {
            check(prefs.edit().remove(KEY_SESSION).commit())
            logout.delete()
            check(!logout.baseFile.exists())
        } catch (_: Exception) {
            throw PendingLogoutException()
        }
    }

    companion object {
        private const val KEY_ALIAS = "org.community.plateStudio.cloud.session"
        private const val PREFS_NAME = "org.community.plateStudio.cloud"
        private const val KEY_SESSION = "session"
    }
}

private class SecurePrinterStore(context: Context) {
    private val file = AtomicFile(File(context.noBackupFilesDir, "printer-connections.enc"))

    fun read(): String? {
        val encrypted = try {
            file.openRead().use {
                check(it.channel.size() <= MAX_BYTES + AndroidVault.OVERHEAD)
                it.readBytes()
            }
        } catch (e: FileNotFoundException) {
            if (!isMissing()) throw e
            return null
        }
        return AndroidVault.decrypt(encrypted, KEY_ALIAS).toString(Charsets.UTF_8)
    }

    fun write(value: String) {
        val bytes = value.toByteArray(Charsets.UTF_8)
        check(bytes.size <= MAX_BYTES)
        val encrypted = AndroidVault.encrypt(bytes, KEY_ALIAS, create = isMissing())
        AndroidVault.writeAtomically(file, encrypted)
    }

    private fun isMissing(): Boolean {
        // AtomicFile may recover an existing vault from an older .bak file.
        // notExists only reports absence when it can determine that conclusively.
        val backup = File(file.baseFile.path + ".bak")
        return Files.notExists(file.baseFile.toPath(), LinkOption.NOFOLLOW_LINKS) &&
            Files.notExists(backup.toPath(), LinkOption.NOFOLLOW_LINKS)
    }

    companion object {
        private const val KEY_ALIAS = "org.community.plateStudio.printer-connections"
        private const val MAX_BYTES = 2 * 1024 * 1024
    }
}

private object AndroidVault {
    private const val ANDROID_KEYSTORE = "AndroidKeyStore"
    private const val TRANSFORMATION = "AES/GCM/NoPadding"
    private const val IV_BYTES = 12
    private const val TAG_BITS = 128
    const val OVERHEAD = IV_BYTES + TAG_BITS / 8

    fun decrypt(encrypted: ByteArray, alias: String): ByteArray {
        check(encrypted.size >= OVERHEAD)
        val iv = encrypted.copyOfRange(0, IV_BYTES)
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.DECRYPT_MODE, key(alias, create = false), GCMParameterSpec(TAG_BITS, iv))
        return cipher.doFinal(encrypted, IV_BYTES, encrypted.size - IV_BYTES)
    }

    fun encrypt(value: ByteArray, alias: String, create: Boolean = true): ByteArray {
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.ENCRYPT_MODE, key(alias, create))
        check(cipher.iv.size == IV_BYTES)
        return cipher.iv + cipher.doFinal(value)
    }

    fun writeAtomically(file: AtomicFile, bytes: ByteArray) {
        val stream = file.startWrite()
        try {
            stream.write(bytes)
            stream.fd.sync()
        } catch (e: Exception) {
            file.failWrite(stream)
            throw e
        }
        file.finishWrite(stream)
        check(file.readFully().contentEquals(bytes))
    }

    private fun key(alias: String, create: Boolean): SecretKey {
        val store = KeyStore.getInstance(ANDROID_KEYSTORE).apply { load(null) }
        (store.getKey(alias, null) as? SecretKey)?.let { return it }
        check(create) { "Device encryption key is unavailable" }
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, ANDROID_KEYSTORE)
        val spec = KeyGenParameterSpec.Builder(
            alias,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
        )
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .build()
        generator.init(spec)
        return generator.generateKey()
    }
}
