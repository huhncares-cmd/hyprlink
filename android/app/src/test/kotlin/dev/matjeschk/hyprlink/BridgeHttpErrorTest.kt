package dev.matjeschk.hyprlink

import dev.matjeschk.hyprlink.PhoneNotificationListener.Companion.ForbiddenAction
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class BridgeHttpErrorTest {

    private fun err(code: Int, body: String?) =
        BridgeHttp.errorFromBody(code, body?.toByteArray(Charsets.UTF_8))

    @Test
    fun vaultLocked403_isRecognised() {
        val e = err(403, """{"ok":false,"requires_2fa":true,"requires_vault":true,"module":"notifications"}""")
        assertEquals(403, e.code)
        assertTrue(e.requiresVault)
        assertFalse(e.featureDisabled)
        assertEquals(ForbiddenAction.VAULT_LOCKED, PhoneNotificationListener.forbiddenAction(e))
    }

    @Test
    fun featureDisabled403_neverClearsVaultOrBuffers() {
        val e = err(403, """{"ok":false,"feature_disabled":true,"module":"notifications"}""")
        assertTrue(e.featureDisabled)
        assertFalse(e.requiresVault)
        assertEquals(ForbiddenAction.FEATURE_DISABLED, PhoneNotificationListener.forbiddenAction(e))
    }

    @Test
    fun featureDisabledWins_whenBothFlagsArePresent() {
        val e = err(403, """{"feature_disabled":true,"requires_vault":true}""")
        assertEquals(ForbiddenAction.FEATURE_DISABLED, PhoneNotificationListener.forbiddenAction(e))
    }

    @Test
    fun missingOrMalformedBodies_areTreatedAsUnknown() {
        for (body in listOf(null, "", "not json", "[1,2]", """{"requires_vault":"true"}""")) {
            val e = err(403, body)
            assertFalse("requiresVault for $body", e.requiresVault)
            assertFalse("featureDisabled for $body", e.featureDisabled)
            assertEquals(ForbiddenAction.OTHER, PhoneNotificationListener.forbiddenAction(e))
        }
        assertNull(err(500, "oops").body)
    }

    @Test
    fun httpErrorKeepsStatusInMessage() {
        assertEquals("HTTP 401", err(401, """{"ok":false}""").message)
    }
}
