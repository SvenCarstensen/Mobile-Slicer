package de.appcreation.mobileslicer

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class CloudLoginOriginPolicyTest {
    private val global = CloudLoginOriginPolicy("GLOBAL")

    @Test
    fun acceptsExactHttpsMainFrameForSelectedRegion() {
        assertTrue(global.accepts("https", "bambulab.com", -1, null, mainFrame = true))
        assertTrue(global.accepts("https", "www.bambulab.com", 443, null, mainFrame = true))
        val china = CloudLoginOriginPolicy("CN")
        assertTrue(china.accepts("https", "bambulab.cn", -1, null, mainFrame = true))
        assertFalse(china.accepts("https", "bambulab.com", -1, null, mainFrame = true))
    }

    @Test
    fun rejectsSubframesAndUnexpectedOrigins() {
        assertFalse(global.accepts("https", "bambulab.com", -1, null, mainFrame = false))
        assertFalse(global.accepts("http", "bambulab.com", -1, null, mainFrame = true))
        assertFalse(global.accepts("https", "bambulab.com", 444, null, mainFrame = true))
        assertFalse(global.accepts("https", "signin.bambulab.com", -1, null, mainFrame = true))
        assertFalse(global.accepts("https", "bambulab.com", -1, "userinfo", mainFrame = true))
    }
}
