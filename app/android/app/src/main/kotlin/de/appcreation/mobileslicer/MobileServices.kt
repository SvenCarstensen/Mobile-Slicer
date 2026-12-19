package de.appcreation.mobileslicer

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileNotFoundException
import java.nio.file.Files
import java.nio.file.LinkOption
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** Exposes Android document pickers and protected settings to Flutter. */
class MobileServices(
    activity: Activity,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler {

    private val channel = MethodChannel(messenger, "plate_studio/mobile")
    private val context = activity.applicationContext
    private val printerDocuments = OrcaPrinterDocumentPicker(activity)
    private val modelDocuments = ModelDocumentPicker(activity)
    private val printerStore = ProtectedStringStore(
        context,
        "printer-connections.enc",
        "org.community.plateStudio.printer-connections",
        2 * 1024 * 1024,
    )
    private val slicingServerStore = ProtectedStringStore(
        context,
        "slicing-server.enc",
        "org.community.plateStudio.slicing-server",
        2048,
    )

    init {
        RetiredCloudData.remove(context)
        channel.setMethodCallHandler(this)
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        printerDocuments.dispose()
        modelDocuments.dispose()
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean =
        modelDocuments.onActivityResult(requestCode, resultCode, data) ||
            printerDocuments.onActivityResult(requestCode, resultCode, data)

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "openOrcaPrinterDocument" -> printerDocuments.open(result)
            "openModelDocuments" -> modelDocuments.open(call.arguments as? String, result)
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
            "slicingServerRead", "slicingServerWrite", "slicingServerDelete" -> {
                try {
                    when (call.method) {
                        "slicingServerRead" -> result.success(slicingServerStore.read())
                        "slicingServerWrite" -> {
                            val value = call.arguments as? String
                                ?: throw IllegalArgumentException("Invalid slicing server settings")
                            slicingServerStore.write(value)
                            result.success(null)
                        }
                        else -> {
                            slicingServerStore.delete()
                            result.success(null)
                        }
                    }
                } catch (_: Exception) {
                    result.error("slicingServerStorage", "Could not access protected slicing server settings", null)
                }
            }
            else -> result.notImplemented()
        }
    }
}

private class ProtectedStringStore(
    context: Context,
    filename: String,
    private val keyAlias: String,
    private val maximumBytes: Int,
) {
    private val file = AtomicFile(File(context.noBackupFilesDir, filename))

    fun read(): String? {
        val encrypted = try {
            file.openRead().use {
                check(it.channel.size() <= maximumBytes + AndroidVault.OVERHEAD)
                it.readBytes()
            }
        } catch (e: FileNotFoundException) {
            if (!isMissing()) throw e
            return null
        }
        return AndroidVault.decrypt(encrypted, keyAlias).toString(Charsets.UTF_8)
    }

    fun write(value: String) {
        val bytes = value.toByteArray(Charsets.UTF_8)
        check(bytes.size <= maximumBytes)
        val encrypted = AndroidVault.encrypt(bytes, keyAlias, create = isMissing())
        AndroidVault.writeAtomically(file, encrypted)
    }

    fun delete() {
        file.delete()
        check(isMissing() && Files.notExists(File(file.baseFile.path + ".new").toPath(), LinkOption.NOFOLLOW_LINKS))
    }

    private fun isMissing(): Boolean {
        // AtomicFile may recover an existing vault from an older .bak file.
        // notExists only reports absence when it can determine that conclusively.
        val backup = File(file.baseFile.path + ".bak")
        return Files.notExists(file.baseFile.toPath(), LinkOption.NOFOLLOW_LINKS) &&
            Files.notExists(backup.toPath(), LinkOption.NOFOLLOW_LINKS)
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
