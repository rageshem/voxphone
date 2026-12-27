package com.pulse.voxphone_sip

import android.content.Context
import org.pjsip.pjsua2.LogEntry
import org.pjsip.pjsua2.LogWriter
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * Optional troubleshooting log of the SIP signalling (the messages to and from the server, with the media negotiation).
 * Off by default. When switched on in Settings it is written to a private file of the app (two files of at most 200 KB,
 * the oldest is dropped), and the end of it is added to the crash report. It is never sent anywhere by the app.
 * Secrets are removed before anything is written: the push address and the digest response of a login.
 * It takes effect the next time the app is started.
 */
object SipTrace {
    private const val F0 = "sip_trace.txt"
    private const val F1 = "sip_trace.1.txt"
    private const val MAX = 200_000L
    private val lock = Any()
    private val clock = SimpleDateFormat("HH:mm:ss.SSS", Locale.US)
    private val rxPrid = Regex("pn-prid=[^;>\\s]+")
    private val rxResp = Regex("response=\"[0-9a-fA-F]+\"")

    private const val MAX_AGE_MS = 24L * 60 * 60 * 1000          // switches itself off after one day

    fun enabled(ctx: Context): Boolean = try {
        val p = ctx.getSharedPreferences("vox_diag", Context.MODE_PRIVATE)
        var on = p.getBoolean("trace", false)
        if (on && System.currentTimeMillis() - p.getLong("trace_at", 0L) > MAX_AGE_MS) {       // forgotten switch: off, and the file is deleted
            p.edit().putBoolean("trace", false).apply()
            clear(ctx)
            on = false
        }
        on
    } catch (_: Throwable) { false }

    fun set(ctx: Context, on: Boolean) {
        try { ctx.getSharedPreferences("vox_diag", Context.MODE_PRIVATE).edit().putBoolean("trace", on).putLong("trace_at", System.currentTimeMillis()).apply() } catch (_: Throwable) {}
        if (!on) clear(ctx)
    }

    fun clear(ctx: Context) {
        synchronized(lock) {
            try { File(ctx.filesDir, F0).delete() } catch (_: Throwable) {}
            try { File(ctx.filesDir, F1).delete() } catch (_: Throwable) {}
        }
    }

    fun tail(ctx: Context, max: Int): String = synchronized(lock) {
        try {
            val sb = StringBuilder()
            for (n in listOf(F1, F0)) { val f = File(ctx.filesDir, n); if (f.isFile) sb.append(f.readText()) }
            if (sb.length > max) sb.substring(sb.length - max) else sb.toString()
        } catch (_: Throwable) { "" }
    }

    private fun redact(s: String): String = s.replace(rxPrid, "pn-prid=<hidden>").replace(rxResp, "response=\"<hidden>\"")

    private fun append(ctx: Context, text: String) {
        synchronized(lock) {
            try {
                val f = File(ctx.filesDir, F0)
                if (f.length() > MAX) {
                    val old = File(ctx.filesDir, F1)
                    old.delete(); f.renameTo(old)
                }
                File(ctx.filesDir, F0).appendText(clock.format(Date()) + " " + text.trimEnd() + "\n")
            } catch (_: Throwable) {}
        }
    }

    /** A line from the app itself (for example why the camera did not start), only while the call log is on. */
    fun note(ctx: Context, text: String) { if (enabled(ctx)) append(ctx, "[app] " + text) }

    /** Receives the engine's log lines. Only the signalling messages and the normal log (level 4 and below) are kept. */
    class Writer(private val ctx: Context) : LogWriter() {
        override fun write(entry: LogEntry) {
            try {
                val m = entry.msg ?: return
                if (entry.level > 4 && !(m.contains("bytes Request msg") || m.contains("bytes Response msg"))) return
                append(ctx, redact(m))
            } catch (_: Throwable) {}
        }
    }
}
