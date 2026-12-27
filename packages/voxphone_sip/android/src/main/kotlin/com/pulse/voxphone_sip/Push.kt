package com.pulse.voxphone_sip

import android.content.Context
import com.google.firebase.FirebaseApp
import com.google.firebase.messaging.FirebaseMessaging

/**
 * Optional push wake-up (VOXCORE sends a small Firebase message when a call arrives for a sleeping phone).
 * Everything here is inert when the build has no Firebase configuration or the user has not switched push on:
 * the phone then registers and rings exactly as before. The token is only ever sent to the user's own PBX, inside the
 * SIP REGISTER (Contact URI parameters, RFC 8599), which the PBX has already authenticated.
 */
object Push {
    private val TOKEN_OK = Regex("^[A-Za-z0-9_:\\-]{20,400}$")
    private fun p(ctx: Context) = ctx.getSharedPreferences("vox_push", Context.MODE_PRIVATE)

    /** True when this build carries a Firebase configuration. */
    fun available(ctx: Context): Boolean = try { FirebaseApp.getApps(ctx).isNotEmpty() } catch (_: Throwable) { false }

    fun enabled(ctx: Context): Boolean = try { p(ctx).getBoolean("on", false) } catch (_: Throwable) { false }

    fun token(ctx: Context): String = try { p(ctx).getString("token", "") ?: "" } catch (_: Throwable) { "" }

    fun saveToken(ctx: Context, t: String) {
        if (!TOKEN_OK.matches(t)) return
        try { p(ctx).edit().putString("token", t).apply() } catch (_: Throwable) {}
    }

    /** The part added to the Contact URI of the REGISTER, or "" when push is off or no valid token is known yet. */
    fun contactParams(ctx: Context): String {
        if (!enabled(ctx) || !available(ctx)) return ""
        val t = token(ctx)
        return if (TOKEN_OK.matches(t)) ";pn-provider=fcm;pn-param=voxphone;pn-prid=$t" else ""
    }

    /** Asks Firebase for this phone's token (needs internet; the result arrives later). */
    fun fetchToken(ctx: Context) {
        if (!available(ctx)) return
        try {
            FirebaseMessaging.getInstance().token.addOnCompleteListener { t ->
                if (t.isSuccessful) {
                    val v = t.result ?: ""
                    if (TOKEN_OK.matches(v)) { saveToken(ctx, v); SipCore.worker.execute { try { SipCore.onWorker { SipCore.applyPush() } } catch (_: Throwable) {} } }
                }
            }
        } catch (_: Throwable) {}
    }

    fun set(ctx: Context, on: Boolean) {
        try { p(ctx).edit().putBoolean("on", on).apply() } catch (_: Throwable) {}
        if (on) fetchToken(ctx)
        else try { FirebaseMessaging.getInstance().deleteToken(); p(ctx).edit().remove("token").apply() } catch (_: Throwable) {}
        SipCore.worker.execute { try { SipCore.onWorker { SipCore.applyPush() } } catch (_: Throwable) {} }
    }

    /** A wake-up message arrived. Only a small, fixed set of fields is read; nothing from the message is executed. */
    fun onWake(ctx: Context, data: Map<String, String>) {
        if (!enabled(ctx)) return
        if (data["t"] == "test") {                       // "Send test" on the VOXCORE push page
            if (SipCore.isStarted()) SipCore.worker.execute { try { SipCore.onWorker { SipCore.refreshRegistrations() } } catch (_: Throwable) {} }
            Notifier.pushTest(ctx)
            return
        }
        if (data["t"] != "call") return
        val from = (data["from"] ?: "").filter { it.isLetterOrDigit() || it in " +-_.@" }.take(64)
        SipCore.ensureApp(ctx)
        if (SipCore.isStarted()) {
            // The engine is alive: register again now (the old registration may be stale after a long sleep). The call follows.
            SipCore.worker.execute { try { SipCore.onWorker { SipCore.refreshRegistrations() } } catch (_: Throwable) {} }
        } else {
            // The process was gone: start the service and open the app, which registers by itself.
            CallService.start(ctx)
            Notifier.wake(ctx, from)
        }
    }
}
