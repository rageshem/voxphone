package com.pulse.voxphone_sip

import android.app.Notification
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import androidx.core.content.ContextCompat

/**
 * Foreground service: keeps the process (and so the SIP registration) alive while the screen is closed, shows the
 * ongoing notification and, during a call, keeps the microphone usable in the background.
 * Without a push gateway on the PBX this is the only way Android lets a SIP phone receive calls.
 */
class CallService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_QUIT) {
            SipCore.worker.execute { try { SipCore.onWorker { SipCore.shutdown() } } catch (_: Throwable) {} }
            running = false
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf()
            return START_NOT_STICKY
        }
        val n = Notifier.service(this, SipCore.callCount())
        val mic = SipCore.callCount() > 0 && ContextCompat.checkSelfPermission(this, android.Manifest.permission.RECORD_AUDIO) ==
            PackageManager.PERMISSION_GRANTED
        try {
            promote(n, mic)
            running = true
        } catch (_: Throwable) {
            // Android refused (for example a start from the background): the app still works while it is visible.
            try { startForeground(Notifier.SERVICE_ID, n) ; running = true } catch (_: Throwable) { running = false; stopSelf() }
        }
        return START_STICKY
    }

    private fun promote(n: Notification, mic: Boolean) {
        if (Build.VERSION.SDK_INT >= 34) {
            var t = ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE
            if (mic) t = t or ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
            try { startForeground(Notifier.SERVICE_ID, n, t) }
            catch (_: Throwable) { startForeground(Notifier.SERVICE_ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE) }
        } else if (Build.VERSION.SDK_INT >= 29) {
            startForeground(Notifier.SERVICE_ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_MANIFEST)
        } else {
            startForeground(Notifier.SERVICE_ID, n)
        }
    }

    override fun onDestroy() { running = false; super.onDestroy() }

    companion object {
        const val ACTION_QUIT = "com.pulse.voxphone_sip.QUIT"
        @Volatile var running = false

        fun start(ctx: Context) {
            try { ContextCompat.startForegroundService(ctx, Intent(ctx, CallService::class.java)) } catch (_: Throwable) {}
        }
        /** Updates the notification text and the service type when calls start or end. */
        fun refresh(ctx: Context) { if (running) start(ctx) }
        fun stop(ctx: Context) { try { ctx.stopService(Intent(ctx, CallService::class.java)) } catch (_: Throwable) {}; running = false }
    }
}
