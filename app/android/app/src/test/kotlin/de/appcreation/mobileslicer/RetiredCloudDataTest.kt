package de.appcreation.mobileslicer

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class RetiredCloudDataTest {
    @Test
    fun onlyEarlierSignInProfileNamesAreDeleted() {
        val name = "mobile-slicer-cloud-login-98f4452b-47ae-44f1-b64f-47d2935048b1"
        assertTrue(RetiredCloudData.isRetiredLoginProfile(name))

        for (profile in listOf(
            "Default",
            "printer-web",
            "mobile-slicer-cloud-login-",
            "mobile-slicer-cloud-login-recovery",
            name + "-copy",
            "old-" + name,
            name.replace("-44f1-", "-14f1-"),
        )) {
            assertFalse(profile, RetiredCloudData.isRetiredLoginProfile(profile))
        }
    }
}
