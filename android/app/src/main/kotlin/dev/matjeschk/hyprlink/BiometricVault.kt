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
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.PrivateKey
import java.security.Signature
import java.security.spec.ECGenParameterSpec

/**
 * Device key for the desktop vault: an EC P-256 key pair generated inside the Android
 * Keystore. The private key never leaves the secure hardware and can only sign right after
 * a fingerprint / screen-lock confirmation. The desktop stores the public key when the
 * pairing is approved there and later verifies signatures over random challenges.
 */
class BiometricVault(private val activity: Activity) : MethodChannel.MethodCallHandler {
    private val prefs = activity.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    init {
        // Leftovers of the old shared-secret scheme.
        activity.getSharedPreferences(LEGACY_PREFS, Context.MODE_PRIVATE).edit().clear().apply()
        try {
            keyStore().deleteEntry(LEGACY_ALIAS)
        } catch (_: Exception) {
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "status" -> result.success(mapOf("available" to isAvailable(), "paired" to isPaired()))
            "deviceId" -> result.success(prefs.getString(KEY_DEVICE_ID, "") ?: "")
            "setDeviceId" -> {
                prefs.edit().putString(KEY_DEVICE_ID, call.argument<String>("device_id").orEmpty()).apply()
                result.success(null)
            }
            "createKey" -> createKey(result)
            "sign" -> sign(call.argument<String>("nonce").orEmpty(), result)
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
        return bm.canAuthenticate(AUTHENTICATORS) == BiometricManager.BIOMETRIC_SUCCESS
    }

    private fun isPaired(): Boolean = !prefs.getString(KEY_DEVICE_ID, null).isNullOrEmpty() && privateKey() != null

    private fun keyStore(): KeyStore = KeyStore.getInstance(KEYSTORE).apply { load(null) }

    private fun privateKey(): PrivateKey? = try {
        keyStore().getKey(KEY_ALIAS, null) as? PrivateKey
    } catch (_: Exception) {
        null
    }

    private fun clear() {
        prefs.edit().clear().apply()
        try {
            keyStore().deleteEntry(KEY_ALIAS)
        } catch (_: Exception) {
        }
    }

    /** Creates a fresh key pair and returns the public key (X.509 SubjectPublicKeyInfo, base64). */
    private fun createKey(result: MethodChannel.Result) {
        if (!isAvailable()) {
            return result.error("UNAVAILABLE", "Bitte am Handy eine Displaysperre bzw. einen Fingerabdruck einrichten.", null)
        }
        try {
            clear()
            val spec = KeyGenParameterSpec.Builder(KEY_ALIAS, KeyProperties.PURPOSE_SIGN)
                .setAlgorithmParameterSpec(ECGenParameterSpec("secp256r1"))
                .setDigests(KeyProperties.DIGEST_SHA256)
                .setUserAuthenticationRequired(true)
                .setUserAuthenticationParameters(0, KeyProperties.AUTH_BIOMETRIC_STRONG or KeyProperties.AUTH_DEVICE_CREDENTIAL)
                .setInvalidatedByBiometricEnrollment(true)
                .build()
            val pair = KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_EC, KEYSTORE).run {
                initialize(spec)
                generateKeyPair()
            }
            result.success(Base64.encodeToString(pair.public.encoded, Base64.NO_WRAP))
        } catch (e: Exception) {
            result.error("KEYSTORE", e.message, null)
        }
    }

    /** Signs the server's challenge (base64) after fingerprint / screen lock; returns the DER signature (base64). */
    private fun sign(nonceB64: String, result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return result.error("UNAVAILABLE", "Android 11+ erforderlich", null)
        val key = privateKey() ?: return result.error("NOT_PAIRED", "Kein Geräteschlüssel vorhanden", null)
        val nonce = try {
            Base64.decode(nonceB64, Base64.DEFAULT)
        } catch (_: Exception) {
            return result.error("INVALID", "Ungültige Challenge", null)
        }
        val signature = try {
            Signature.getInstance("SHA256withECDSA").apply { initSign(key) }
        } catch (_: KeyPermanentlyInvalidatedException) {
            clear()
            return result.error("INVALIDATED", "Geräteschlüssel ungültig (Biometrie geändert)", null)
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
            .setTitle("Vault entsperren")
            .setSubtitle("HyprLink · Desktop-Zugriff freigeben")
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
                            s.update(nonce)
                            result.success(Base64.encodeToString(s.sign(), Base64.NO_WRAP))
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
        private const val KEY_ALIAS = "hyprlink_device_key"
        private const val PREFS = "hyprlink_device"
        private const val KEY_DEVICE_ID = "device_id"
        private const val LEGACY_ALIAS = "hyprlink_vault_key"
        private const val LEGACY_PREFS = "hyprlink_vault"
        private const val AUTHENTICATORS =
            BiometricManager.Authenticators.BIOMETRIC_STRONG or BiometricManager.Authenticators.DEVICE_CREDENTIAL
    }
}
