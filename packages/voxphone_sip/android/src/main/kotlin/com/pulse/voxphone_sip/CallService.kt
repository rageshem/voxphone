package com.pulse.voxphone_sip

import android.app.Notification
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.net.wifi.WifiManager
import androidx.core.content.ContextCompat

/**
 * Foreground service: keeps the process (and so the SIP registration) alive while the screen is closed, shows the
 * ongoing notification and, during a call, keeps the microphone usable in the background.
 * Without a push gateway on the PBX this is the only way Android lets a SIP phone receive calls.
 */
class CallService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    private var wake: PowerManager.WakeLock? = null
    private var wifi: WifiManager.WifiLock? = null

    private var wifiFast = false

    /** Without these Android puts the CPU and the Wi-Fi to sleep and the PBX can no longer reach the phone.
     *  Re-checked at every start, call start and call end, because the user's battery choices change what is held when idle. */
    private fun applyLocks() {
        val inCall = SipCore.callCount() > 0
        val saver = Power.effectiveSaver(this)
        val wantWake = inCall || !saver
        val wantFast = inCall || (Power.fastWifi(this) && !saver)
        try {
            if (wantWake) {
                if (wake == null) {
                    val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
                    wake = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "voxphone:sip").apply { setReferenceCounted(false) }
                }
                wake?.let { if (!it.isHeld) it.acquire() }
            } else {
                wake?.let { if (it.isHeld) it.release() }
                wake = null
            }
        } catch (_: Throwable) {}
        try {
            if (wifi != null && wifiFast != wantFast) { try { wifi?.let { if (it.isHeld) it.release() } } catch (_: Throwable) {}; wifi = null }
            if (wifi == null) {
                val wm = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
                @Suppress("DEPRECATION")
                val mode = if (!wantFast) WifiManager.WIFI_MODE_FULL
                           else if (Build.VERSION.SDK_INT >= 29) WifiManager.WIFI_MODE_FULL_LOW_LATENCY else WifiManager.WIFI_MODE_FULL_HIGH_PERF
                wifi = wm.createWifiLock(mode, "voxphone:sip").apply { setReferenceCounted(false) }
                wifiFast = wantFast
            }
            wifi?.let { if (!it.isHeld) it.acquire() }
        } catch (_: Throwable) {}
    }

    private fun releaseLocks() {
        try { wake?.let { if (it.isHeld) it.release() } } catch (_: Throwable) {}
        try { wifi?.let { if (it.isHeld) it.release() } } catch (_: Throwable) {}
        wake = null; wifi = null
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_QUIT) {
            SipCore.worker.execute { try { SipCore.onWorker { SipCore.shutdown() } } catch (_: Throwable) {} }
            running = false
            releaseLocks()
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf()
            return START_NOT_STICKY
        }
        val n = Notifier.service(this, SipCore.callCount())
        val mic = SipCore.callCount() > 0 && ContextCompat.checkSelfPermission(this, android.Manifest.permission.RECORD_AUDIO) ==
            PackageManager.PERMISSION_GRANTED
        val cam = SipCore.hasVideoCall() && ContextCompat.checkSelfPermission(this, android.Manifest.permission.CAMERA) ==
            PackageManager.PERMISSION_GRANTED
        try {
            promote(n, mic, cam)
            running = true
        } catch (_: Throwable) {
            // Android refused (for example a start from the background): the app still works while it is visible.
            try { startForeground(Notifier.SERVICE_ID, n) ; running = true } catch (_: Throwable) { running = false; stopSelf() }
        }
        self = this
        if (running) { applyLocks(); Power.arm(this) }
        return START_STICKY
    }

    private fun promote(n: Notification, mic: Boolean, cam: Boolean = false) {
        if (Build.VERSION.SDK_INT >= 34) {
            var t = ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE
            if (mic) t = t or ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
            if (cam) t = t or ServiceInfo.FOREGROUND_SERVICE_TYPE_CAMERA
            try { startForeground(Notifier.SERVICE_ID, n, t) }
            catch (_: Throwable) { startForeground(Notifier.SERVICE_ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE) }
        } else if (Build.VERSION.SDK_INT >= 29) {
            startForeground(Notifier.SERVICE_ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_MANIFEST)
        } else {
            startForeground(Notifier.SERVICE_ID, n)
        }
    }

    override fun onDestroy() { running = false; self = null; releaseLocks(); super.onDestroy() }

    companion object {
        const val ACTION_QUIT = "com.pulse.voxphone_sip.QUIT"
        @Volatile var running = false

        fun start(ctx: Context) {
            try { ContextCompat.startForegroundService(ctx, Intent(ctx, CallService::class.java)) } catch (_: Throwable) {}
        }
        /** Updates the notification text and the service type when calls start or end. */
        fun refresh(ctx: Context) { if (running) start(ctx) }
        @Volatile private var self: CallService? = null
        /** Re-evaluates the wake lock and the Wi-Fi lock without starting anything (used by the working-hours alarm). */
        fun reapply() { self?.applyLocks() }
        fun stop(ctx: Context) { try { ctx.stopService(Intent(ctx, CallService::class.java)) } catch (_: Throwable) {}; running = false }
    }
}
