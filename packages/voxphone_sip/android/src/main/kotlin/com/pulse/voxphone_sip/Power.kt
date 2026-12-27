package com.pulse.voxphone_sip

import android.content.Context

/**
 * The two battery choices of the user (kept in the app's private preferences, so the service can read them without the screen):
 *  - fastWifi (default off): keep the Wi-Fi radio in low-latency mode while idle (calls ring at once, uses more battery).
 *  - saver (default on): do not hold the CPU awake while idle (uses much less battery, calls may ring late or be missed with the screen off).
 * During a call both are always on, so the sound quality never depends on them.
 */
object Power {
    private fun p(ctx: Context) = ctx.getSharedPreferences("vox_power", Context.MODE_PRIVATE)
    fun fastWifi(ctx: Context): Boolean = try { p(ctx).getBoolean("fast", false) } catch (_: Throwable) { false }
    fun saver(ctx: Context): Boolean = try { p(ctx).getBoolean("saver", true) } catch (_: Throwable) { true }
    fun set(ctx: Context, fast: Boolean, saver: Boolean) {
        try { p(ctx).edit().putBoolean("fast", fast).putBoolean("saver", saver).apply() } catch (_: Throwable) {}
    }
}
