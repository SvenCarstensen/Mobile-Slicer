package de.appcreation.mobileslicer

import java.io.ByteArrayInputStream
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Test

class OrcaPrinterDocumentPickerTest {
    @Test
    fun usesTheOriginalDisplayNameForFormatAndLimit() {
        val json = OrcaPrinterDocumentFormat.fromDisplayName("Workshop.JSON")
        val bundle = OrcaPrinterDocumentFormat.fromDisplayName("Workshop.ORCA_PRINTER")

        assertEquals(512 * 1024, json?.maximumBytes)
        assertEquals(16 * 1024 * 1024, bundle?.maximumBytes)
        assertNull(OrcaPrinterDocumentFormat.fromDisplayName("Workshop.zip"))
        assertNull(OrcaPrinterDocumentFormat.fromDisplayName(null))
    }

    @Test
    fun preservesAllBytesAtTheLimit() {
        val limit = OrcaPrinterDocumentFormat.JSON.maximumBytes
        val bytes = ByteArray(limit) { it.toByte() }

        assertArrayEquals(bytes, readBoundedPrinterDocument(ByteArrayInputStream(bytes), limit))
    }

    @Test
    fun stopsReadingAnOversizedStreamAfterOneExtraByte() {
        val limit = OrcaPrinterDocumentFormat.JSON.maximumBytes
        val input = ByteArrayInputStream(ByteArray(limit + 20))

        assertThrows(PrinterDocumentTooLarge::class.java) {
            readBoundedPrinterDocument(input, limit)
        }
        assertEquals(19, input.available())
    }
}
