package com.pulse.voxphone_sip

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import java.util.Calendar

/**
 * The battery choices of the user (kept in the app's private preferences, so the service can read them without the screen):
 *  - fastWifi (default off): keep the Wi-Fi radio in low-latency mode while idle (calls ring at once, uses more battery).
 *  - saver (default on): do not hold the CPU awake while idle (uses much less battery, calls may ring late or be missed with the screen off).
 *  - working hours (default off): while they are on and the time is inside them, the saver is paused, so the phone is ready for calls.
 *    Outside them the saver applies. Days are a bit mask, Monday = bit 0 ... Sunday = bit 6.
 * During a call both are always on, so the sound quality never depends on them.
 */
object Power {
    private fun p(ctx: Context) = ctx.getSharedPreferences("vox_power", Context.MODE_PRIVATE)
    fun fastWifi(ctx: Context): Boolean = try { p(ctx).getBoolean("fast", false) } catch (_: Throwable) { false }
    fun saver(ctx: Context): Boolean = try { p(ctx).getBoolean("saver", true) } catch (_: Throwable) { true }
    fun set(ctx: Context, fast: Boolean, saver: Boolean) {
        try { p(ctx).edit().putBoolean("fast", fast).putBoolean("saver", saver).apply() } catch (_: Throwable) {}
    }

    // ---- working hours
    fun schedOn(ctx: Context): Boolean = try { p(ctx).getBoolean("sched_on", false) } catch (_: Throwable) { false }
    fun schedStart(ctx: Context): Int = try { p(ctx).getInt("sched_start", 9 * 60) } catch (_: Throwable) { 9 * 60 }
    fun schedEnd(ctx: Context): Int = try { p(ctx).getInt("sched_end", 18 * 60) } catch (_: Throwable) { 18 * 60 }
    fun schedDays(ctx: Context): Int = try { p(ctx).getInt("sched_days", 31) } catch (_: Throwable) { 31 }       // Monday to Friday

    fun setSchedule(ctx: Context, on: Boolean, start: Int, end: Int, days: Int) {
        try {
            p(ctx).edit().putBoolean("sched_on", on).putInt("sched_start", start.coerceIn(0, 1439))
                .putInt("sched_end", end.coerceIn(0, 1439)).putInt("sched_days", days and 127).apply()
        } catch (_: Throwable) {}
    }

    /** True when the schedule is on and now is inside it. A start after the end means the hours run past midnight. */
    fun inHours(ctx: Context, now: Calendar = Calendar.getInstance()): Boolean {
        if (!schedOn(ctx)) return false
        val s = schedStart(ctx); val e = schedEnd(ctx); val days = schedDays(ctx)
        val today = (now.get(Calendar.DAY_OF_WEEK) + 5) % 7           // Calendar: Sunday = 1  ->  Monday = 0
        val yesterday = (today + 6) % 7
        val m = now.get(Calendar.HOUR_OF_DAY) * 60 + now.get(Calendar.MINUTE)
        fun day(d: Int) = (days shr d) and 1 == 1
        return when {
            s == e -> day(today)
            s < e -> day(today) && m >= s && m < e
            else -> (day(today) && m >= s) || (day(yesterday) && m < e)
        }
    }

    /** The battery saver as it applies right now. */
    fun effectiveSaver(ctx: Context): Boolean = saver(ctx) && !inHours(ctx)

    /** Wakes the service at the next start or end time, so that the locks are taken or released on time even when the phone sleeps. */
    fun arm(ctx: Context) {
        try {
            val am = ctx.getSystemService(Context.ALARM_SERVICE) as AlarmManager
            val pi = PendingIntent.getBroadcast(ctx, 7, Intent(ctx, ScheduleReceiver::class.java), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
            if (!schedOn(ctx) || !saver(ctx)) { am.cancel(pi); return }
            val now = Calendar.getInstance()
            var best = Long.MAX_VALUE
            for (dayOffset in 0..1) for (mins in intArrayOf(schedStart(ctx), schedEnd(ctx))) {
                val c = Calendar.getInstance()
                c.add(Calendar.DAY_OF_YEAR, dayOffset)
                c.set(Calendar.HOUR_OF_DAY, mins / 60); c.set(Calendar.MINUTE, mins % 60); c.set(Calendar.SECOND, 0); c.set(Calendar.MILLISECOND, 0)
                if (c.timeInMillis > now.timeInMillis + 1000 && c.timeInMillis < best) best = c.timeInMillis
            }
            if (best != Long.MAX_VALUE) am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, best, pi)
        } catch (_: Throwable) {}
    }
}

/** Fired at the start and the end of the working hours: re-checks what the service holds awake, and sets the next alarm. */
class ScheduleReceiver : BroadcastReceiver() {
    override fun onReceive(ctx: Context, intent: Intent?) {
        try { CallService.reapply() } catch (_: Throwable) {}
        Power.arm(ctx)
    }
}
