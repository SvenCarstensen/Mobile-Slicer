package de.appcreation.mobileslicer

import android.app.Activity
import android.content.ContentResolver
import android.content.Intent
import android.net.Uri
import android.os.CancellationSignal
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.io.InterruptedIOException
import java.io.OutputStream
import java.util.concurrent.Executors

internal class ModelDocumentPicker(private val activity: Activity) {
    private val cache = activity.cacheDir
    private val resolver = activity.applicationContext.contentResolver
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var pending: Selection? = null
    private var cancellation: CancellationSignal? = null

    private data class Selection(val directory: File, val result: MethodChannel.Result)

    @Suppress("DEPRECATION")
    fun open(path: String?, result: MethodChannel.Result) {
        if (pending != null) {
            result.success(null)
            return
        }
        try {
            pending = Selection(modelImportDirectory(cache, path), result)
            val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = "*/*"
                putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
            }
            activity.startActivityForResult(intent, REQUEST_CODE)
        } catch (_: Exception) {
            pending = null
            result.error("modelOpen", null, null)
        }
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != REQUEST_CODE) return false
        val selection = pending ?: return true
        if (cancellation != null) return true
        if (resultCode != Activity.RESULT_OK || data == null) {
            pending = null
            selection.result.success(null)
            return true
        }
        val clips = data.clipData
        if (clips != null && clips.itemCount > MODEL_IMPORT_MAX_FILES) {
            pending = null
            selection.result.error("modelCount", null, null)
            return true
        }
        val uris = if (clips != null && clips.itemCount > 0) {
            List(clips.itemCount) { clips.getItemAt(it).uri }
        } else {
            listOfNotNull(data.data)
        }
        val signal = CancellationSignal()
        cancellation = signal
        worker.execute {
            val copied = try {
                var remainingBytes = MODEL_IMPORT_MAX_BATCH_BYTES
                val paths = uris.mapIndexed { index, uri ->
                    signal.throwIfCanceled()
                    val folder = File(selection.directory, index.toString())
                    if (!folder.mkdir()) throw IOException()
                    val (path, size) = copyDocument(uri ?: throw IOException(), folder, remainingBytes, signal)
                    remainingBytes -= size
                    path
                }
                Result.success(paths)
            } catch (error: Exception) {
                selection.directory.deleteRecursively()
                Result.failure(error)
            }
            main.post {
                if (pending !== selection) {
                    selection.directory.deleteRecursively()
                    return@post
                }
                pending = null
                cancellation = null
                copied.fold(
                    onSuccess = { selection.result.success(it) },
                    onFailure = { error ->
                        selection.result.error((error as? ModelDocumentTooLarge)?.code ?: "modelOpen", null, null)
                    },
                )
            }
        }
        return true
    }

    fun dispose() {
        val selection = pending
        pending = null
        cancellation?.cancel()
        cancellation = null
        worker.shutdownNow()
        selection?.directory?.deleteRecursively()
        selection?.result?.success(null)
    }

    private fun copyDocument(
        uri: Uri,
        directory: File,
        remainingBytes: Long,
        signal: CancellationSignal,
    ): Pair<String, Long> {
        if (uri.scheme != ContentResolver.SCHEME_CONTENT) throw IOException()
        val columns = arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE)
        val name = resolver.query(uri, columns, null, null, null, signal)?.use { cursor ->
            if (!cursor.moveToFirst()) return@use null
            val size = cursor.getColumnIndex(OpenableColumns.SIZE)
            if (size >= 0 && !cursor.isNull(size)) {
                checkModelDocumentSize(cursor.getLong(size), MODEL_IMPORT_MAX_FILE_BYTES, remainingBytes)
            }
            val displayName = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
            if (displayName >= 0) cursor.getString(displayName) else null
        }
        val file = File(directory, modelDocumentName(name ?: uri.lastPathSegment))
        val descriptor = resolver.openAssetFileDescriptor(uri, "r", signal) ?: throw IOException()
        val bytes = descriptor.use {
            signal.setOnCancelListener {
                try {
                    descriptor.close()
                } catch (_: IOException) {
                    // Closing a cancelled provider stream is best effort.
                }
            }
            try {
                signal.throwIfCanceled()
                checkModelDocumentSize(descriptor.declaredLength, MODEL_IMPORT_MAX_FILE_BYTES, remainingBytes)
                descriptor.createInputStream().use { input ->
                    file.outputStream().use { output ->
                        copyBoundedModelDocument(input, output, MODEL_IMPORT_MAX_FILE_BYTES, remainingBytes)
                    }
                }
            } finally {
                signal.setOnCancelListener(null)
            }
        }
        return file.absolutePath to bytes
    }

    private companion object {
        const val REQUEST_CODE = 0x4D4F
        const val MODEL_IMPORT_MAX_FILES = 32
        const val MODEL_IMPORT_MAX_FILE_BYTES = 100L * 1024 * 1024
        const val MODEL_IMPORT_MAX_BATCH_BYTES = 256L * 1024 * 1024
    }
}

internal fun modelImportDirectory(cache: File, path: String?): File {
    val directory = File(path ?: throw IOException()).canonicalFile
    if (directory.parentFile != cache.canonicalFile || !directory.name.startsWith("model-import-") ||
        !directory.isDirectory || directory.list()?.isEmpty() != true
    ) throw IOException()
    return directory
}

internal fun modelDocumentName(name: String?): String {
    val leaf = name.orEmpty().substringAfterLast('/').substringAfterLast('\\').trim()
    val safe = leaf.replace(Regex("[\\x00-\\x1f\\x7f?:#]"), "_")
    if (safe.isEmpty() || safe == "." || safe == "..") return "model"
    if (safe.toByteArray().size <= 255) return safe
    // Keep the extension and preserve the beginning of a provider's long name.
    return safe.take(48).trimEnd { it.isHighSurrogate() } + "_" +
        safe.takeLast(28).trimStart { it.isLowSurrogate() }
}

internal class ModelDocumentTooLarge(val code: String) : IOException()

private fun checkModelDocumentSize(size: Long, fileLimit: Long, batchLimit: Long) {
    if (size > fileLimit) throw ModelDocumentTooLarge("modelFileSize")
    if (size > batchLimit) throw ModelDocumentTooLarge("modelBatchSize")
}

internal fun copyBoundedModelDocument(
    input: InputStream,
    output: OutputStream,
    fileLimit: Long,
    batchLimit: Long,
): Long {
    val buffer = ByteArray(64 * 1024)
    val limit = minOf(fileLimit, batchLimit)
    var copied = 0L
    while (true) {
        if (Thread.currentThread().isInterrupted) throw InterruptedIOException()
        val count = input.read(buffer, 0, minOf(buffer.size.toLong(), limit - copied + 1).toInt())
        if (count < 0) return copied
        checkModelDocumentSize(copied + count, fileLimit, batchLimit)
        output.write(buffer, 0, count)
        copied += count
    }
}
