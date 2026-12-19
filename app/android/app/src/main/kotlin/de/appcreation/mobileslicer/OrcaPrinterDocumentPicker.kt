package de.appcreation.mobileslicer

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.CancellationSignal
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.io.InputStream
import java.io.InterruptedIOException
import java.util.concurrent.Executors

internal class OrcaPrinterDocumentPicker(private val activity: Activity) {
    private val resolver = activity.applicationContext.contentResolver
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var pending: MethodChannel.Result? = null
    private var cancellation: CancellationSignal? = null

    @Suppress("DEPRECATION")
    fun open(result: MethodChannel.Result) {
        if (pending != null) {
            result.error("orcaPrinterOpen", "A printer file is already being selected.", null)
            return
        }
        pending = result
        try {
            val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = "*/*"
            }
            activity.startActivityForResult(intent, REQUEST_CODE)
        } catch (_: Exception) {
            pending = null
            openError(result)
        }
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != REQUEST_CODE) return false
        val result = pending ?: return true
        if (cancellation != null) return true
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            pending = null
            result.success(null)
            return true
        }
        val signal = CancellationSignal()
        cancellation = signal
        worker.execute {
            val document = try {
                Result.success(readDocument(uri, signal))
            } catch (error: Exception) {
                Result.failure(error)
            }
            main.post {
                if (pending !== result) return@post
                pending = null
                cancellation = null
                document.fold(
                    onSuccess = { result.success(it) },
                    onFailure = { error ->
                        when (error) {
                            is UnsupportedPrinterDocument -> result.error(
                                "orcaPrinterUnsupported",
                                "Choose an OrcaSlicer printer JSON or .orca_printer file.",
                                null,
                            )
                            is PrinterDocumentTooLarge -> result.error(
                                "orcaPrinterTooLarge",
                                "The OrcaSlicer printer file exceeds the import limits.",
                                null,
                            )
                            else -> openError(result)
                        }
                    },
                )
            }
        }
        return true
    }

    fun dispose() {
        val result = pending
        pending = null
        cancellation?.cancel()
        cancellation = null
        worker.shutdownNow()
        result?.success(null)
    }

    private fun readDocument(uri: Uri, signal: CancellationSignal): Map<String, Any> {
        val columns = arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE)
        val (name, declaredSize) = resolver.query(uri, columns, null, null, null, signal)
            ?.use { cursor ->
                if (!cursor.moveToFirst()) throw UnsupportedPrinterDocument()
                val nameIndex = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                val sizeIndex = cursor.getColumnIndex(OpenableColumns.SIZE)
                val name = if (nameIndex < 0) null else cursor.getString(nameIndex)
                val size = if (sizeIndex < 0 || cursor.isNull(sizeIndex)) null else cursor.getLong(sizeIndex)
                name to size
            } ?: throw UnsupportedPrinterDocument()
        val format = OrcaPrinterDocumentFormat.fromDisplayName(name)
            ?: throw UnsupportedPrinterDocument()
        if (declaredSize != null && declaredSize > format.maximumBytes) {
            throw PrinterDocumentTooLarge()
        }

        val asset = resolver.openAssetFileDescriptor(uri, "r", signal)
            ?: throw IOException("Could not read the selected printer file.")
        val bytes = asset.use {
            signal.setOnCancelListener {
                try {
                    asset.close()
                } catch (_: IOException) {
                    // Closing a cancelled provider stream is best effort.
                }
            }
            try {
                signal.throwIfCanceled()
                if (asset.declaredLength > format.maximumBytes) throw PrinterDocumentTooLarge()
                asset.createInputStream().use { input ->
                    readBoundedPrinterDocument(input, format.maximumBytes)
                }
            } finally {
                signal.setOnCancelListener(null)
            }
        }
        return mapOf("suffix" to format.suffix, "bytes" to bytes)
    }

    private fun openError(result: MethodChannel.Result) {
        result.error("orcaPrinterOpen", "Could not open the OrcaSlicer printer file.", null)
    }

    private class UnsupportedPrinterDocument : IOException()

    private companion object {
        const val REQUEST_CODE = 0x4F52
    }
}

internal enum class OrcaPrinterDocumentFormat(val suffix: String, val maximumBytes: Int) {
    JSON(".json", 512 * 1024),
    BUNDLE(".orca_printer", 16 * 1024 * 1024);

    companion object {
        fun fromDisplayName(name: String?): OrcaPrinterDocumentFormat? =
            entries.firstOrNull { name?.endsWith(it.suffix, ignoreCase = true) == true }
    }
}

internal class PrinterDocumentTooLarge : IOException()

internal fun readBoundedPrinterDocument(input: InputStream, maximumBytes: Int): ByteArray {
    val buffer = ByteArray(64 * 1024)
    val output = ByteArrayOutputStream(buffer.size)
    while (true) {
        if (Thread.currentThread().isInterrupted) throw InterruptedIOException()
        val remaining = maximumBytes - output.size()
        val count = input.read(buffer, 0, minOf(buffer.size, remaining + 1))
        if (count < 0) return output.toByteArray()
        if (count > remaining) throw PrinterDocumentTooLarge()
        output.write(buffer, 0, count)
    }
}
