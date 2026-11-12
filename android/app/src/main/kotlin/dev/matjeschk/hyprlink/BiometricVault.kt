package dev.matjeschk.hyprlink

import android.app.Activity
import android.content.Context
import android.hardware.biometrics.BiometricManager
import android.hardware.biometrics.BiometricPrompt
import android.os.Build
import android.os.CancellationSignal
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyPermanentlyInvalidatedException
import android.security.keystore.KeyProperties
import android.util.Base64
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * Keeps the desktop vault's per-device unlock secret encrypted with an AES-GCM key from the
 * Android Keystore. The key can only be used right after a strong biometric authentication
 * and is invalidated when new biometrics are enrolled.
 */
class BiometricVault(private val activity: Activity) : MethodChannel.MethodCallHandler {
    private val prefs = activity.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "status" -> result.success(mapOf("available" to isAvailable(), "enrolled" to isEnrolled()))
            "deviceId" -> result.success(prefs.getString(KEY_DEVICE_ID, "") ?: "")
            "store" -> {
                val deviceId = call.argument<String>("device_id").orEmpty()
                val secret = call.argument<String>("secret").orEmpty()
                if (deviceId.isEmpty() || secret.isEmpty()) {
                    result.error("INVALID", "Missing device credential", null)
                } else {
                    store(deviceId, secret, result)
                }
            }
            "unlock" -> unlock(result)
            "clear" -> {
                clear()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun isAvailable(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return false
        val bm = activity.getSystemService(BiometricManager::class.java) ?: return false
        return bm.canAuthenticate(BiometricManager.Authenticators.BIOMETRIC_STRONG) == BiometricManager.BIOMETRIC_SUCCESS
    }

    private fun isEnrolled(): Boolean =
        !prefs.getString(KEY_CIPHERTEXT, null).isNullOrEmpty() && !prefs.getString(KEY_DEVICE_ID, null).isNullOrEmpty()

    private fun clear() {
        prefs.edit().clear().apply()
        try {
            KeyStore.getInstance(KEYSTORE).apply { load(null) }.deleteEntry(KEY_ALIAS)
        } catch (_: Exception) {
        }
    }

    private fun secretKey(createIfMissing: Boolean): SecretKey? {
        val ks = KeyStore.getInstance(KEYSTORE).apply { load(null) }
        (ks.getKey(KEY_ALIAS, null) as? SecretKey)?.let { return it }
        if (!createIfMissing || Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return null
        val spec = KeyGenParameterSpec.Builder(KEY_ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .setUserAuthenticationRequired(true)
            .setUserAuthenticationParameters(0, KeyProperties.AUTH_BIOMETRIC_STRONG)
            .setInvalidatedByBiometricEnrollment(true)
            .build()
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, KEYSTORE).run {
            init(spec)
            generateKey()
        }
    }

    private fun store(deviceId: String, secret: String, result: MethodChannel.Result) {
        if (!isAvailable()) return result.error("UNAVAILABLE", "Keine starke Biometrie eingerichtet", null)
        val cipher = try {
            clear()
            Cipher.getInstance(TRANSFORMATION).apply { init(Cipher.ENCRYPT_MODE, secretKey(true)) }
        } catch (e: Exception) {
            return result.error("KEYSTORE", e.message, null)
        }
        authenticate(cipher, "Schnell-Entsperrung einrichten", result) { authed ->
            val ciphertext = authed.doFinal(secret.toByteArray(Charsets.UTF_8))
            prefs.edit()
                .putString(KEY_DEVICE_ID, deviceId)
                .putString(KEY_IV, Base64.encodeToString(authed.iv, Base64.NO_WRAP))
                .putString(KEY_CIPHERTEXT, Base64.encodeToString(ciphertext, Base64.NO_WRAP))
                .apply()
            null
        }
    }

    private fun unlock(result: MethodChannel.Result) {
        val deviceId = prefs.getString(KEY_DEVICE_ID, null)
        val iv = prefs.getString(KEY_IV, null)
        val ciphertext = prefs.getString(KEY_CIPHERTEXT, null)
        if (deviceId.isNullOrEmpty() || iv.isNullOrEmpty() || ciphertext.isNullOrEmpty()) {
            return result.error("NOT_ENROLLED", "Schnell-Entsperrung ist nicht eingerichtet", null)
        }
        val cipher = try {
            val key = secretKey(false) ?: throw KeyPermanentlyInvalidatedException()
            Cipher.getInstance(TRANSFORMATION).apply {
                init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, Base64.decode(iv, Base64.NO_WRAP)))
            }
        } catch (e: KeyPermanentlyInvalidatedException) {
            clear()
            return result.error("INVALIDATED", "Biometric key invalidated", null)
        } catch (e: Exception) {
            return result.error("KEYSTORE", e.message, null)
        }
        authenticate(cipher, "Vault entsperren", result) { authed ->
            val secret = String(authed.doFinal(Base64.decode(ciphertext, Base64.NO_WRAP)), Charsets.UTF_8)
            mapOf("device_id" to deviceId, "secret" to secret)
        }
    }

    private fun authenticate(
        cipher: Cipher,
        title: String,
        result: MethodChannel.Result,
        onSuccess: (Cipher) -> Any?,
    ) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return result.error("UNAVAILABLE", "Android 11+ erforderlich", null)
        val executor = activity.mainExecutor
        var answered = false
        fun reply(block: () -> Unit) {
            if (!answered) {
                answered = true
                block()
            }
        }
        val prompt = BiometricPrompt.Builder(activity)
            .setTitle(title)
            .setSubtitle("HyprLink · Datei-Manager & Shell")
            .setAllowedAuthenticators(BiometricManager.Authenticators.BIOMETRIC_STRONG)
            .setNegativeButton("Abbrechen", executor) { _, _ -> reply { result.error("CANCELLED", "Abgebrochen", null) } }
            .build()
        prompt.authenticate(
            BiometricPrompt.CryptoObject(cipher),
            CancellationSignal(),
            executor,
            object : BiometricPrompt.AuthenticationCallback() {
                override fun onAuthenticationSucceeded(authResult: BiometricPrompt.AuthenticationResult) {
                    reply {
                        try {
                            val authed = authResult.cryptoObject?.cipher ?: cipher
                            result.success(onSuccess(authed))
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
        private const val KEYSTORE = "AndroidKeyStore"
        private const val KEY_ALIAS = "hyprlink_vault_key"
        private const val TRANSFORMATION = "AES/GCM/NoPadding"
        private const val PREFS = "hyprlink_vault"
        private const val KEY_DEVICE_ID = "device_id"
        private const val KEY_IV = "iv"
        private const val KEY_CIPHERTEXT = "ciphertext"
    }
}
