package de.appcreation.mobileslicer

import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.nio.file.Files
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class ModelDocumentPickerTest {
    @Test
    fun keepsTheOriginalNameAndExtensionInASafeBasename() {
        assertEquals("Düse 0.4.STL", modelDocumentName("../../Düse 0.4.STL"))
        assertEquals("cube.3mf", modelDocumentName("sample\\cube.3mf"))
        assertEquals("model", modelDocumentName("../.."))
        val longName = modelDocumentName("é".repeat(200) + ".amf.xml")
        assertTrue(longName.toByteArray().size <= 255)
        assertTrue(longName.endsWith(".amf.xml"))
    }

    @Test
    fun acceptsOnlyEmptyModelImportDirectoriesInsideTheCache() {
        val root = Files.createTempDirectory("model-picker-test-").toFile()
        try {
            val cache = File(root, "cache").apply { mkdir() }
            val directory = File(cache, "model-import-valid").apply { mkdir() }
            val outside = File(root, "model-import-outside").apply { mkdir() }
            val alias = File(cache, "model-import-alias")
            Files.createSymbolicLink(alias.toPath(), outside.toPath())
            assertEquals(directory.canonicalFile, modelImportDirectory(cache, directory.path))
            assertThrows(IOException::class.java) { modelImportDirectory(cache, outside.path) }
            assertThrows(IOException::class.java) { modelImportDirectory(cache, alias.path) }
            File(directory, "existing.stl").writeText("existing")
            assertThrows(IOException::class.java) { modelImportDirectory(cache, directory.path) }
        } finally {
            File(root, "cache/model-import-alias").delete()
            root.deleteRecursively()
        }
    }

    @Test
    fun streamsTheFullFileAtThe100MiBLimitInBoundedChunks() {
        val limit = 100L * 1024 * 1024
        var remaining = limit
        val input = object : InputStream() {
            override fun read(): Int = error("Expected chunked reads")

            override fun read(bytes: ByteArray, offset: Int, length: Int): Int {
                assertTrue(bytes.size <= 64 * 1024)
                if (remaining == 0L) return -1
                return minOf(remaining, length.toLong()).toInt().also { remaining -= it }
            }
        }
        var total = 0L
        val output = object : OutputStream() {
            override fun write(value: Int) = error("Expected chunked writes")

            override fun write(bytes: ByteArray, offset: Int, length: Int) {
                total += length
            }
        }

        assertEquals(limit, copyBoundedModelDocument(input, output, limit, limit))
        assertEquals(limit, total)
    }

    @Test
    fun distinguishesPerFileAndRemainingBatchLimits() {
        val bytes = byteArrayOf(1, 2, 3, 4, 5)
        val output = ByteArrayOutputStream()
        assertEquals(5L, copyBoundedModelDocument(ByteArrayInputStream(bytes), output, 5, 5))
        assertArrayEquals(bytes, output.toByteArray())

        for ((file, batch, code) in listOf(Triple(3L, 5L, "modelFileSize"), Triple(5L, 3L, "modelBatchSize"))) {
            val input = ByteArrayInputStream(bytes)
            val error = assertThrows(ModelDocumentTooLarge::class.java) {
                copyBoundedModelDocument(input, ByteArrayOutputStream(), file, batch)
            }
            assertEquals(code, error.code)
            assertEquals(1, input.available())
        }
    }
}
