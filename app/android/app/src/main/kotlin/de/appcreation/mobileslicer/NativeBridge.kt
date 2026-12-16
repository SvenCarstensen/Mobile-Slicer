package de.appcreation.mobileslicer

import androidx.annotation.Keep
import java.io.ByteArrayOutputStream
import java.net.URL
import javax.net.ssl.HttpsURLConnection

/**
 * JNI bridge for libplate_bambu.so: camera stream calls and Android HTTPS transport
 * for Open Bamboo Networking cloud requests.
 */
object NativeBridge {
    @Volatile
    private var loaded = false

    @JvmStatic
    fun ensureLoaded() {
        if (loaded) return
        synchronized(this) {
            if (loaded) return
            System.loadLibrary("plate_bambu")
            nativeInitHttpBridge()
            loaded = true
        }
    }

    @JvmStatic
    external fun nativeInitHttpBridge()

    @JvmStatic
    external fun cameraOpen(url: String, ca: String): Long

    @JvmStatic
    external fun cameraRead(handle: Long, outMeta: IntArray): ByteArray?

    @JvmStatic
    external fun cameraCancel(handle: Long)

    @JvmStatic
    external fun cameraClose(handle: Long)

    @JvmStatic
    external fun cameraError(): String

    private const val MAX_RESPONSE_BYTES = 16 * 1024 * 1024

    /**
     * Called from Core/Networking/HTTPAndroid.cpp via JNI.
     * Uses Android's verified system TLS stack, disables redirects, and caps responses at 16 MB.
     * Returns Object[4]: [Integer statusCode, byte[] body, String contentType, String error].
     */
    @Keep // HTTPAndroid.cpp resolves this method by name and signature through JNI.
    @JvmStatic
    fun httpPerform(
        method: String,
        urlString: String,
        headerKeys: Array<String>,
        headerVals: Array<String>,
        body: ByteArray?,
        timeoutSeconds: Int,
        noDefaultAccept: Boolean,
        noDefaultContentType: Boolean,
    ): Array<Any?> {
        var connection: HttpsURLConnection? = null
        try {
            val url = URL(urlString)
            if (url.protocol != "https" || url.host.isNullOrEmpty() || !url.userInfo.isNullOrEmpty()) {
                return arrayOf(0, null, "", "Cloud requests require verified HTTPS")
            }
            connection = (url.openConnection() as? HttpsURLConnection)
                ?: return arrayOf(0, null, "", "Cloud requests require verified HTTPS")
            val timeoutMs = maxOf(1, timeoutSeconds) * 1000
            connection.instanceFollowRedirects = false
            connection.useCaches = false
            connection.connectTimeout = timeoutMs
            connection.readTimeout = timeoutMs
            connection.requestMethod = method

            var hasAccept = false
            var hasContentType = false
            val count = minOf(headerKeys.size, headerVals.size)
            for (i in 0 until count) {
                val k = headerKeys[i]
                val v = headerVals[i]
                if (k.equals("Accept", ignoreCase = true)) hasAccept = true
                if (k.equals("Content-Type", ignoreCase = true)) hasContentType = true
                connection.setRequestProperty(k, v)
            }
            if (!noDefaultAccept && !hasAccept) {
                connection.setRequestProperty("Accept", "application/json")
            }
            if (body != null && body.isNotEmpty()) {
                if (!noDefaultContentType && !hasContentType) {
                    connection.setRequestProperty("Content-Type", "application/json")
                }
                connection.doOutput = true
                connection.setFixedLengthStreamingMode(body.size)
                connection.outputStream.use { out ->
                    out.write(body)
                    out.flush()
                }
            }

            val status = connection.responseCode
            val contentType = connection.contentType ?: ""
            val stream = if (status in 200..399) connection.inputStream else connection.errorStream
            val out = ByteArrayOutputStream()
            if (stream != null) {
                stream.use { input ->
                    val buffer = ByteArray(16384)
                    var total = 0
                    while (true) {
                        val read = input.read(buffer)
                        if (read < 0) break
                        total += read
                        if (total > MAX_RESPONSE_BYTES) {
                            return arrayOf(status, null, contentType, "Cloud response exceeds 16 MB")
                        }
                        out.write(buffer, 0, read)
                    }
                }
            }
            return arrayOf(status, out.toByteArray(), contentType, "")
        } catch (_: Exception) {
            return arrayOf(0, null, "", "Cloud transport interrupted")
        } finally {
            connection?.disconnect()
        }
    }
}
