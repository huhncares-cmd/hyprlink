package dev.matjeschk.hyprlink

import android.app.Activity
import android.content.Context
import android.hardware.biometrics.BiometricManager
import android.hardware.biometrics.BiometricPrompt
import android.os.Build
import android.os.CancellationSignal
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyInfo
import android.security.keystore.KeyPermanentlyInvalidatedException
import android.security.keystore.KeyProperties
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.security.KeyFactory
import java.security.KeyPair
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.PrivateKey
import java.security.Signature
import java.security.spec.ECGenParameterSpec

/**
 * Two-key Android Keystore manager for HyprLink:
 *
 * 1. Device Key (`hyprlink_device_key_v2`): EC P-256 key stored in AndroidKeyStore without
 *    biometric gating so paired reconnects and background services can authenticate the device.
 * 2. Vault Key (`hyprlink_vault_key_v2`): Separate EC P-256 key strictly bound to
 *    BiometricPrompt authentication (`AUTH_BIOMETRIC_STRONG | AUTH_DEVICE_CREDENTIAL`). Android
 *    deletes it when the screen lock is removed. The phone stays paired then: [createVaultKey]
 *    makes a new one, which somebody has to allow at the PC.
 *
 * Every paired PC has a key pair of its own, so no PC can tell from the key which other PCs this
 * phone uses. The first one keeps the plain names, the others add their slot ([PcSlot]).
 *
 * Inspects `KeyInfo` to report real hardware-backing security level (`strongbox`,
 * `trusted_environment`, or `software`) truthfully instead of assuming hardware backing.
 */
class BiometricVault(private val activity: Activity) : MethodChannel.MethodCallHandler {
    private val prefs = activity.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    init {
        activity.getSharedPreferences(LEGACY_PREFS, Context.MODE_PRIVATE).edit().clear().apply()
        runCatching { keyStore().deleteEntry(LEGACY_DEVICE_ALIAS) }
        runCatching { keyStore().deleteEntry(LEGACY_VAULT_ALIAS) }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val pc = PcSlot.of(call.argument<String>("slot").orEmpty()) ?: return result.error("INVALID", "Invalid slot", null)
        when (call.method) {
            "status" -> result.success(statusMap(pc))
            "deviceId" -> result.success(prefs.getString(pc.deviceId, "") ?: "")
            "setDeviceId" -> {
                prefs.edit().putString(pc.deviceId, call.argument<String>("device_id").orEmpty()).apply()
                result.success(null)
            }
            "createKeyPairSet" -> createKeyPairSet(pc, result)
            "createVaultKey" -> createVaultKey(pc, result)
            "vaultKeyAllowed" -> {
                prefs.edit().remove(pc.vaultKeyNew).apply()
                result.success(null)
            }
            "signDevice", "signVault" -> {
                val nonce = call.argument<String>("nonce").orEmpty()
                VaultChallenge.problem(nonce)?.let { return result.error("INVALID", it, null) }
                val vault = call.method == "signVault"
                val message = VaultChallenge.message(
                    call.argument<Int>("version") ?: 1,
                    if (vault) "vault" else "device",
                    prefs.getString(pc.deviceId, "").orEmpty(),
                    call.argument<String>("pin").orEmpty(),
                    VaultChallenge.decode(nonce) ?: ByteArray(0),
                ) ?: return result.error("INVALID", "Invalid challenge", null)
                if (vault) signVault(pc, message, result) else signDevice(pc, message, result)
            }
            "clear" -> {
                clear(pc)
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun statusMap(pc: PcSlot): Map<String, Any> {
        val devKey = privateKey(pc.deviceKey)
        val vltKey = privateKey(pc.vaultKey)
        val devId = prefs.getString(pc.deviceId, "").orEmpty()
        val vaultReady = vltKey != null && !prefs.getBoolean(pc.vaultKeyNew, false)
        return mapOf(
            "available" to isAvailable(),
            "paired" to (devId.isNotEmpty() && devKey != null && vaultReady),
            "needsVaultKey" to (devId.isNotEmpty() && devKey != null && !vaultReady),
            "hasDeviceKey" to (devKey != null),
            "hasVaultKey" to (vltKey != null),
            "deviceKeyHw" to inspectSecurityLevel(devKey),
            "vaultKeyHw" to inspectSecurityLevel(vltKey),
        )
    }

    private fun isAvailable(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return false
        val bm = activity.getSystemService(BiometricManager::class.java) ?: return false
        return bm.canAuthenticate(AUTHENTICATORS) == BiometricManager.BIOMETRIC_SUCCESS
    }

    private fun keyStore(): KeyStore = KeyStore.getInstance(KEYSTORE).apply { load(null) }

    private fun privateKey(alias: String): PrivateKey? = try {
        keyStore().getKey(alias, null) as? PrivateKey
    } catch (_: Exception) {
        null
    }

    @Suppress("DEPRECATION")
    private fun inspectSecurityLevel(key: PrivateKey?): String {
        if (key == null) return "unknown"
        return try {
            val factory = KeyFactory.getInstance(key.algorithm, KEYSTORE)
            val info = factory.getKeySpec(key, KeyInfo::class.java)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                when (info.securityLevel) {
                    KeyProperties.SECURITY_LEVEL_STRONGBOX -> "strongbox"
                    KeyProperties.SECURITY_LEVEL_TRUSTED_ENVIRONMENT -> "trusted_environment"
                    KeyProperties.SECURITY_LEVEL_SOFTWARE -> "software"
                    else -> "unknown"
                }
            } else {
                if (info.isInsideSecureHardware) "trusted_environment" else "software"
            }
        } catch (_: Exception) {
            "unknown"
        }
    }

    private fun clear(pc: PcSlot) {
        prefs.edit().remove(pc.deviceId).remove(pc.vaultKeyNew).apply()
        runCatching { keyStore().deleteEntry(pc.deviceKey) }
        runCatching { keyStore().deleteEntry(pc.vaultKey) }
    }

    private fun generateEcKey(alias: String, requireBiometric: Boolean): KeyPair {
        val builder = KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_SIGN)
            .setAlgorithmParameterSpec(ECGenParameterSpec("secp256r1"))
            .setDigests(KeyProperties.DIGEST_SHA256)
        if (requireBiometric) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                builder.setUserAuthenticationRequired(true)
                    .setUserAuthenticationParameters(
                        0,
                        KeyProperties.AUTH_BIOMETRIC_STRONG or KeyProperties.AUTH_DEVICE_CREDENTIAL,
                    )
                    .setInvalidatedByBiometricEnrollment(true)
            }
        }
        // Prefer StrongBox when available on Android 9+, falling back cleanly to TEE
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            try {
                val sbSpec = KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_SIGN)
                    .setAlgorithmParameterSpec(ECGenParameterSpec("secp256r1"))
                    .setDigests(KeyProperties.DIGEST_SHA256)
                    .setIsStrongBoxBacked(true)
                    .apply {
                        if (requireBiometric && Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                            setUserAuthenticationRequired(true)
                            setUserAuthenticationParameters(
                                0,
                                KeyProperties.AUTH_BIOMETRIC_STRONG or KeyProperties.AUTH_DEVICE_CREDENTIAL,
                            )
                            setInvalidatedByBiometricEnrollment(true)
                        }
                    }
                    .build()
                return KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_EC, KEYSTORE).run {
                    initialize(sbSpec)
                    generateKeyPair()
                }
            } catch (_: Exception) {
                // StrongBox unavailable or does not support parameters — fall back to TEE Keystore
            }
        }
        return KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_EC, KEYSTORE).run {
            initialize(builder.build())
            generateKeyPair()
        }
    }

    /** Generates independent Device Key and Biometric Vault Key; returns both SPKI public keys + HW levels. */
    private fun createKeyPairSet(pc: PcSlot, result: MethodChannel.Result) {
        if (!isAvailable()) {
            return result.error("UNAVAILABLE", activity.getString(R.string.vault_needs_lock), null)
        }
        try {
            clear(pc)
            val devPair = generateEcKey(pc.deviceKey, requireBiometric = false)
            val vltPair = generateEcKey(pc.vaultKey, requireBiometric = true)
            result.success(
                mapOf(
                    "device_public_key" to VaultChallenge.encode(devPair.public.encoded),
                    "vault_public_key" to VaultChallenge.encode(vltPair.public.encoded),
                    "device_key_hw" to inspectSecurityLevel(devPair.private),
                    "vault_key_hw" to inspectSecurityLevel(vltPair.private),
                ),
            )
        } catch (e: Exception) {
            result.error("KEYSTORE", e.message, null)
        }
    }

    /** A new Vault Key for a phone that stays paired. It counts once the PC allowed it ("vaultKeyAllowed"). */
    private fun createVaultKey(pc: PcSlot, result: MethodChannel.Result) {
        if (!isAvailable()) return result.error("UNAVAILABLE", activity.getString(R.string.vault_needs_lock), null)
        try {
            val devicePublic = keyStore().getCertificate(pc.deviceKey)?.publicKey ?: return result.error("NOT_PAIRED", "No device key paired", null)
            prefs.edit().putBoolean(pc.vaultKeyNew, true).commit() // before the old key is overwritten
            val pair = generateEcKey(pc.vaultKey, requireBiometric = true)
            result.success(
                mapOf(
                    "device_public_key" to VaultChallenge.encode(devicePublic.encoded),
                    "vault_public_key" to VaultChallenge.encode(pair.public.encoded),
                    "vault_key_hw" to inspectSecurityLevel(pair.private),
                ),
            )
        } catch (e: Exception) {
            result.error("KEYSTORE", e.message, null)
        }
    }

    /** Signs a device-auth challenge with the non-biometric Device Key. */
    private fun signDevice(pc: PcSlot, message: ByteArray, result: MethodChannel.Result) {
        val key = privateKey(pc.deviceKey) ?: return result.error("NOT_PAIRED", "No device key paired", null)
        try {
            result.success(VaultChallenge.encode(VaultChallenge.sign(key, message)))
        } catch (e: Exception) {
            result.error("CRYPTO", e.message, null)
        }
    }

    /** Signs a Vault challenge with the biometric-bound Vault Key after BiometricPrompt succeeds. */
    private fun signVault(pc: PcSlot, message: ByteArray, result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return result.error("UNAVAILABLE", "Android 11+ required", null)
        val key = privateKey(pc.vaultKey)
        if (key == null || prefs.getBoolean(pc.vaultKeyNew, false)) return result.error("INVALIDATED", "No Vault key that the PC knows", null)
        val signature = try {
            Signature.getInstance("SHA256withECDSA").apply { initSign(key) }
        } catch (_: KeyPermanentlyInvalidatedException) {
            // Only this key: with the Device Key everything outside the Vault goes on working.
            runCatching { keyStore().deleteEntry(pc.vaultKey) }
            return result.error("INVALIDATED", "Vault key invalidated (screen lock changed)", null)
        } catch (e: Exception) {
            return result.error("KEYSTORE", e.message, null)
        }

        var answered = false
        fun reply(block: () -> Unit) {
            if (!answered) {
                answered = true
                block()
            }
        }
        val prompt = BiometricPrompt.Builder(activity)
            .setTitle(activity.getString(R.string.vault_title))
            .setSubtitle(activity.getString(R.string.vault_subtitle))
            .setAllowedAuthenticators(AUTHENTICATORS)
            .build()
        prompt.authenticate(
            BiometricPrompt.CryptoObject(signature),
            CancellationSignal(),
            activity.mainExecutor,
            object : BiometricPrompt.AuthenticationCallback() {
                override fun onAuthenticationSucceeded(authResult: BiometricPrompt.AuthenticationResult) {
                    reply {
                        try {
                            val s = authResult.cryptoObject?.signature ?: signature
                            s.update(message)
                            result.success(VaultChallenge.encode(s.sign()))
                        } catch (e: Exception) {
                            result.error("CRYPTO", e.message, null)
                        }
                    }
                }

                override fun onAuthenticationError(errorCode: Int, errString: CharSequence) {
                    val cancelled = errorCode == BiometricPrompt.BIOMETRIC_ERROR_USER_CANCELED ||
                        errorCode == BiometricPrompt.BIOMETRIC_ERROR_CANCELED
                    reply { result.error(if (cancelled) "CANCELLED" else "AUTH_ERROR", errString.toString(), null) }
                }
            },
        )
    }

    companion object {
        const val CHANNEL = "dev.matjeschk.hyprlink/vault"
        internal const val KEYSTORE = "AndroidKeyStore"
        private const val LEGACY_DEVICE_ALIAS = "hyprlink_device_key"
        private const val LEGACY_VAULT_ALIAS = "hyprlink_vault_key"
        internal const val PREFS = "hyprlink_device"
        private const val LEGACY_PREFS = "hyprlink_vault"
        private const val AUTHENTICATORS =
            BiometricManager.Authenticators.BIOMETRIC_STRONG or BiometricManager.Authenticators.DEVICE_CREDENTIAL
    }
}

/** Where the keys for one of the paired PCs are. Slot "" is the first PC, also from older versions. */
internal class PcSlot private constructor(slot: String) {
    private val suffix = if (slot.isEmpty()) "" else ".$slot"
    val deviceKey = "hyprlink_device_key_v2$suffix"
    val vaultKey = "hyprlink_vault_key_v2$suffix"
    val deviceId = "device_id$suffix"
    val vaultKeyNew = "vault_key_new$suffix"

    companion object {
        fun of(slot: String): PcSlot? = if (slot.length <= 8 && slot.all { it in '0'..'9' }) PcSlot(slot) else null
    }
}

/** Pure challenge handling shared by the Device and Vault key flows (JVM unit-testable). */
internal object VaultChallenge {
    const val MIN_BYTES = 16
    const val MAX_BYTES = 128

    /** Human-readable reason a challenge is rejected, or null if it is acceptable. */
    fun problem(nonceB64: String): String? {
        if (nonceB64.isBlank()) return "Empty challenge"
        val bytes = decodeRaw(nonceB64) ?: return "Invalid challenge"
        if (bytes.size !in MIN_BYTES..MAX_BYTES) return "Invalid challenge length"
        return null
    }

    /** Decoded nonce if it is valid base64 of an acceptable length, else null. */
    fun decode(nonceB64: String): ByteArray? =
        decodeRaw(nonceB64)?.takeIf { nonceB64.isNotBlank() && it.size in MIN_BYTES..MAX_BYTES }

    /** The newest way to sign that this app and a PC with [offered] both know. */
    fun version(offered: Int): Int = if (offered >= 2) 2 else 1

    /**
     * What is signed, matching `hyprlink_desktop.security.signed_message`, or null if it must not be.
     * Version 1 is the bare nonce. Version 2 names the PC by the certificate this phone really talks
     * to ([pin]) and the purpose, so one PC cannot use the answer to sign in to another one.
     */
    fun message(version: Int, purpose: String, deviceId: String, pin: String, nonce: ByteArray): ByteArray? {
        // An old-style nonce that is a new-style message in disguise
        if (version < 2) return nonce.takeUnless { String(it, Charsets.ISO_8859_1).startsWith(PREFIX) }
        val hex = pin.replace(":", "")
        if (hex.length != 64 || deviceId.isEmpty()) return null
        val fingerprint = ByteArray(32) { (hex.substring(it * 2, it * 2 + 2).toIntOrNull(16) ?: return null).toByte() }
        return "$PREFIX-v2\u0000$purpose\u0000$deviceId\u0000".toByteArray() + fingerprint + nonce
    }

    private const val PREFIX = "hyprlink-auth"

    fun sign(key: PrivateKey, message: ByteArray): ByteArray =
        Signature.getInstance("SHA256withECDSA").apply {
            initSign(key)
            update(message)
        }.sign()

    fun encode(bytes: ByteArray): String = java.util.Base64.getEncoder().encodeToString(bytes)

    // Lenient on whitespace/line breaks like android.util.Base64.DEFAULT, strict on everything else.
    private fun decodeRaw(nonceB64: String): ByteArray? = try {
        java.util.Base64.getDecoder().decode(nonceB64.filterNot { it.isWhitespace() })
    } catch (_: IllegalArgumentException) {
        null
    }
}
