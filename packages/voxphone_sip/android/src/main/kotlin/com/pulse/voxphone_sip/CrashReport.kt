package com.pulse.voxphone_sip

import android.app.ActivityManager
import android.content.Context
import android.os.Build
import java.io.File

/**
 * When the app was killed by a crash (Java exception, native crash or "not responding"), Android remembers it.
 * On the next start this keeps a short report (reason + the app's own error lines) so that it can be shown in
 * Settings > About > "Last crash report" and sent to the developer. Nothing is sent automatically.
 */
object CrashReport {
    private const val FILE = "last_crash.txt"

    fun read(ctx: Context): String = try {
        val f = File(ctx.filesDir, FILE)
        if (f.isFile) f.readText() else ""
    } catch (_: Throwable) { "" }

    fun clear(ctx: Context) { try { File(ctx.filesDir, FILE).delete() } catch (_: Throwable) {} }

    fun capture(ctx: Context) {
        Thread {
            try {
                if (Build.VERSION.SDK_INT < 30) return@Thread
                val am = ctx.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
                val prefs = ctx.getSharedPreferences("vox_crash", Context.MODE_PRIVATE)
                val seen = prefs.getLong("seen", 0L)
                var newest = seen
                val sb = StringBuilder()
                for (r in am.getHistoricalProcessExitReasons(ctx.packageName, 0, 5)) {
                    if (r.timestamp <= seen) continue
                    if (r.timestamp > newest) newest = r.timestamp
                    val name = when (r.reason) {
                        ApplicationExitInfo_CRASH -> "CRASH (Java exception)"
                        ApplicationExitInfo_CRASH_NATIVE -> "CRASH_NATIVE (native library)"
                        ApplicationExitInfo_ANR -> "ANR (not responding)"
                        ApplicationExitInfo_INIT -> "INITIALIZATION_FAILURE"
                        else -> continue
                    }
                    sb.append("Exit: ").append(name).append("\n")
                    sb.append("When: ").append(java.util.Date(r.timestamp)).append("\n")
                    sb.append("Description: ").append(r.description ?: "-").append("\n\n")
                }
                prefs.edit().putLong("seen", newest).apply()
                if (sb.isEmpty()) return@Thread
                sb.append("Phone: ").append(Build.MANUFACTURER).append(' ').append(Build.MODEL)
                    .append(", Android ").append(Build.VERSION.RELEASE).append(" (API ").append(Build.VERSION.SDK_INT).append(")\n\n")
                sb.append(logcatTail())
                val head = sb.toString().take(20000)
                val trace = SipTrace.tail(ctx, 40000)
                File(ctx.filesDir, FILE).writeText(if (trace.isEmpty()) head else head + "\n\nSIP call log (end of it):\n" + trace)
            } catch (_: Throwable) {}
        }.start()
    }

    // The app may read only its own log lines (Android rule): enough for the error and the place where it stopped.
    private fun logcatTail(): String = try {
        val p = Runtime.getRuntime().exec(arrayOf("logcat", "-d", "-v", "time", "-t", "2500"))
        val lines = try { p.inputStream.bufferedReader().use { it.readLines() } } finally { try { p.errorStream.close() } catch (_: Throwable) {}; p.destroy() }
        var at = -1
        for (i in lines.indices.reversed()) {
            val l = lines[i]
            if (l.contains("FATAL EXCEPTION") || l.contains("Fatal signal") || l.contains("SIGSEGV") || l.contains("SIGABRT")) { at = i; break }
        }
        if (at >= 0) {
            "Log around the crash:\n" + lines.subList(maxOf(0, at - 15), minOf(lines.size, at + 70)).joinToString("\n")
        } else {
            val key = listOf("AndroidRuntime", "libc", "DEBUG", "pjsua", "PJ", "org.pjsip", "VOX", "Camera", "MediaCodec", "OMX", "Codec2", "GLSurface", "EGL", "SurfaceView")
            "Log lines (no crash marker found):\n" +
                lines.filter { l -> key.any { l.contains(it) } }.takeLast(80).joinToString("\n")
        }
    } catch (t: Throwable) { "Log not available: " + t.message }

    // ApplicationExitInfo constants (API 30), written out so the file compiles whatever the SDK stub says.
    private const val ApplicationExitInfo_CRASH = 4
    private const val ApplicationExitInfo_CRASH_NATIVE = 5
    private const val ApplicationExitInfo_ANR = 6
    private const val ApplicationExitInfo_INIT = 7
}
