package dev.matjeschk.hyprlink

import android.content.Context
import org.json.JSONObject
import java.security.KeyStore
import java.security.PrivateKey

/**
 * Background session renewal for the native services (media mirror, notification listener).
 *
 * Desktop sessions expire after 7 days and "sign out everywhere" ends them early. The Flutter app
 * renews its own session with the Device Key, but the services used to wipe their token on the
 * first 401 and silently stop until the app was opened. They now run the same challenge-response:
 *
 * - only with the non-biometric Device Key (the Vault Key always needs the user),
 * - only against the pinned desktop (BridgeHttp refuses unpinned or non-HTTPS URLs),
 * - never after an intentional sign-out: an empty stored token means "signed out", and a token
 *   minted while the user signed out is revoked again instead of stored,
 * - never for another PC: the app may have switched to one while a request was on its way, so the
 *   stored token only counts together with the certificate it belongs to,
 * - at most once per [MIN_INTERVAL_MS], so a desktop that keeps rejecting fresh sessions cannot
 *   make the phone hammer the auth endpoints (the desktop rate-limits them as well).
 */
internal object DeviceReauth {
    enum class Outcome { RENEWED, REJECTED, TRANSIENT, SIGNED_OUT }

    data class Result(val outcome: Outcome, val token: String = "")

    const val MIN_INTERVAL_MS = 20_000L

    private val networkLock = Any()

    /** Guards the stored token: renewal's compare-and-set and every clear go through it. */
    val storeLock = Any()

    @Volatile private var lastAttemptMs = 0L

    /** A 401 from the challenge/verify endpoints or `device_unknown` means the desktop dropped us. */
    fun classifyFailure(code: Int, body: JSONObject?): Outcome =
        if (code == 401 || body?.optBoolean("device_unknown") == true) Outcome.REJECTED else Outcome.TRANSIENT

    enum class Commit { STORE, KEEP_EXISTING, DISCARD_SIGNED_OUT }

    /** What to do with a freshly minted token, given what is stored now and what got the 401. */
    fun commitDecision(storedNow: String, staleToken: String): Commit = when {
        storedNow.isEmpty() -> Commit.DISCARD_SIGNED_OUT // user signed out meanwhile: never resurrect
        storedNow != staleToken -> Commit.KEEP_EXISTING // the app already stored a newer token
        else -> Commit.STORE
    }

    fun throttled(nowMs: Long, lastMs: Long): Boolean = lastMs > 0 && nowMs - lastMs < MIN_INTERVAL_MS

    fun isSessionToken(token: String): Boolean = token.startsWith("hl_dev_") && token.length in 20..200

    /**
     * Renews the service session after [staleToken] was rejected with 401 by [baseUrl].
     * Returns the token to use from now on, or why there is none.
     */
    fun renew(ctx: Context, baseUrl: String, pin: String, staleToken: String): Result {
        val app = ctx.applicationContext
        synchronized(networkLock) {
            // Another service may have renewed while we waited for the lock.
            val (stored, storedPin, slot) = DesktopMediaService.readLogin(app)
            if (stored.isEmpty() || storedPin != pin) return Result(Outcome.SIGNED_OUT)
            if (stored != staleToken) return Result(Outcome.RENEWED, stored)

            val now = System.currentTimeMillis()
            if (throttled(now, lastAttemptMs)) return Result(Outcome.TRANSIENT)
            lastAttemptMs = now

            val pc = PcSlot.of(slot) ?: return Result(Outcome.REJECTED)
            val deviceId = app.getSharedPreferences(BiometricVault.PREFS, Context.MODE_PRIVATE).getString(pc.deviceId, "").orEmpty()
            val key = deviceKey(pc) ?: return Result(Outcome.REJECTED)
            if (deviceId.isEmpty()) return Result(Outcome.REJECTED)

            val fresh = try {
                val http = BridgeHttp(baseUrl, "", pin)
                val ch = http.postJson("/api/v1/auth/challenge", JSONObject().put("device_id", deviceId))
                val nonce = VaultChallenge.decode(ch.optString("nonce")) ?: return Result(Outcome.TRANSIENT)
                val version = VaultChallenge.version(ch.optInt("signature_version", 1))
                val message = VaultChallenge.message(version, "device", deviceId, pin, nonce) ?: return Result(Outcome.TRANSIENT)
                val sig = VaultChallenge.encode(VaultChallenge.sign(key, message))
                val res = http.postJson(
                    "/api/v1/auth/device",
                    JSONObject()
                        .put("device_id", deviceId)
                        .put("challenge_id", ch.optString("challenge_id"))
                        .put("signature", sig)
                        .put("signature_version", version),
                )
                res.optString("token")
            } catch (e: BridgeHttp.HttpError) {
                return Result(classifyFailure(e.code, e.body))
            } catch (_: Exception) {
                return Result(Outcome.TRANSIENT)
            }
            if (!isSessionToken(fresh)) return Result(Outcome.TRANSIENT)

            var existing = ""
            val decision = synchronized(storeLock) {
                val now = DesktopMediaService.readLogin(app)
                existing = if (now.pin == pin) now.token else ""
                commitDecision(existing, staleToken).also {
                    if (it == Commit.STORE) DesktopMediaService.storeToken(app, fresh)
                }
            }
            if (decision == Commit.STORE) return Result(Outcome.RENEWED, fresh)
            // Signed out meanwhile, or the app stored its own newer token: end ours on the desktop.
            runCatching { BridgeHttp(baseUrl, fresh, pin).postJson("/api/v1/auth/logout", JSONObject()) }
            return if (decision == Commit.KEEP_EXISTING) Result(Outcome.RENEWED, existing) else Result(Outcome.SIGNED_OUT)
        }
    }

    private fun deviceKey(pc: PcSlot): PrivateKey? = try {
        KeyStore.getInstance(BiometricVault.KEYSTORE).apply { load(null) }
            .getKey(pc.deviceKey, null) as? PrivateKey
    } catch (_: Exception) {
        null
    }
}
