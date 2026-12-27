package com.pulse.voxphone_sip

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat

/** Notifications: the permanent one of the foreground service and the incoming-call one. Never shows passwords. */
object Notifier {
    const val SERVICE_ID = 4701
    const val INCOMING_ID = 4702
    const val WAKE_ID = 4703
    const val VOICEMAIL_ID = 4705
    private const val CH_SERVICE = "voxphone_service"
    private const val CH_INCOMING = "voxphone_incoming"
    private const val CH_VOICEMAIL = "voxphone_voicemail"

    fun ensureChannels(ctx: Context) {
        if (Build.VERSION.SDK_INT < 26) return
        val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        nm.createNotificationChannel(NotificationChannel(CH_SERVICE, "VOXPHONE connection", NotificationManager.IMPORTANCE_LOW).apply {
            description = "Shows that VOXPHONE is ready to receive calls"
            setShowBadge(false)
        })
        nm.createNotificationChannel(NotificationChannel(CH_VOICEMAIL, "Voicemail", NotificationManager.IMPORTANCE_DEFAULT).apply {
            description = "New voicemail messages"
        })
        nm.createNotificationChannel(NotificationChannel(CH_INCOMING, "Incoming calls", NotificationManager.IMPORTANCE_HIGH).apply {
            description = "Incoming calls"
            setSound(null, null)                      // the ringtone is played by the app itself
            enableVibration(true)
            lockscreenVisibility = Notification.VISIBILITY_PUBLIC
        })
    }

    private fun openApp(ctx: Context): PendingIntent {
        val i = ctx.packageManager.getLaunchIntentForPackage(ctx.packageName) ?: Intent()
        i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_RESET_TASK_IF_NEEDED)
        return PendingIntent.getActivity(ctx, 1, i, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
    }

    private fun action(ctx: Context, act: String, call: Int, req: Int): PendingIntent {
        val i = Intent(ctx, CallActionReceiver::class.java).setAction(act).putExtra("call", call)
        return PendingIntent.getBroadcast(ctx, req, i, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
    }

    fun service(ctx: Context, calls: Int): Notification {
        ensureChannels(ctx)
        val quit = PendingIntent.getService(ctx, 2, Intent(ctx, CallService::class.java).setAction(CallService.ACTION_QUIT),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        return NotificationCompat.Builder(ctx, CH_SERVICE)
            .setSmallIcon(R.drawable.ic_stat_call)
            .setContentTitle("VOXPHONE")
            .setContentText(if (calls > 0) "Call in progress" else "Running")
            .setOngoing(true)
            .setCategory(if (calls > 0) NotificationCompat.CATEGORY_CALL else NotificationCompat.CATEGORY_SERVICE)
            .setContentIntent(openApp(ctx))
            .addAction(0, "Quit", quit)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .build()
    }

    fun incoming(ctx: Context, callId: Int, name: String, uri: String, video: Boolean = false) {
        try {
            ensureChannels(ctx)
            val who = if (name.isNotEmpty()) name else uri.substringAfter("sip:").substringBefore(">").substringBefore(";")
            val n = NotificationCompat.Builder(ctx, CH_INCOMING)
                .setSmallIcon(R.drawable.ic_stat_call)
                .setContentTitle(if (video) "Incoming video call" else "Incoming call")
                .setContentText(who)
                .setCategory(NotificationCompat.CATEGORY_CALL)
                .setPriority(NotificationCompat.PRIORITY_MAX)
                .setOngoing(true)
                .setAutoCancel(false)
                .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
                .setFullScreenIntent(openApp(ctx), true)
                .setContentIntent(openApp(ctx))
                .addAction(0, "Decline", action(ctx, CallActionReceiver.DECLINE, callId, 10 + callId % 1000))
                .addAction(0, "Answer", action(ctx, CallActionReceiver.ANSWER, callId, 2000 + callId % 1000))
                .build()
            NotificationManagerCompat.from(ctx).notify(INCOMING_ID, n)
        } catch (_: SecurityException) {
            // The notification permission was refused: the call still rings inside the app.
        }
    }

    fun cancelIncoming(ctx: Context) {
        try { NotificationManagerCompat.from(ctx).cancel(INCOMING_ID); NotificationManagerCompat.from(ctx).cancel(WAKE_ID) } catch (_: Throwable) {}
    }

    /** New voicemail: one quiet notification with the number of new messages. Never says what the messages are. */
    fun voicemail(ctx: Context, count: Int) {
        try {
            ensureChannels(ctx)
            val n = NotificationCompat.Builder(ctx, CH_VOICEMAIL)
                .setSmallIcon(R.drawable.ic_stat_call)
                .setContentTitle("Voicemail")
                .setContentText(if (count == 1) "1 new message" else "$count new messages")
                .setAutoCancel(true)
                .setOnlyAlertOnce(true)
                .setCategory(NotificationCompat.CATEGORY_MESSAGE)
                .setContentIntent(openApp(ctx))
                .build()
            NotificationManagerCompat.from(ctx).notify(VOICEMAIL_ID, n)
        } catch (_: SecurityException) {
        }
    }

    fun cancelVoicemail(ctx: Context) {
        try { NotificationManagerCompat.from(ctx).cancel(VOICEMAIL_ID) } catch (_: Throwable) {}
    }

    /** The push test of the server's admin page arrived: a short, quiet confirmation. */
    fun pushTest(ctx: Context) {
        try {
            ensureChannels(ctx)
            val n = NotificationCompat.Builder(ctx, CH_SERVICE)
                .setSmallIcon(R.drawable.ic_stat_call)
                .setContentTitle("VOXPHONE")
                .setContentText("Push test received from the server")
                .setAutoCancel(true)
                .setTimeoutAfter(15_000)
                .setPriority(NotificationCompat.PRIORITY_LOW)
                .build()
            NotificationManagerCompat.from(ctx).notify(WAKE_ID + 1, n)
        } catch (_: SecurityException) {
        }
    }

    /** A push wake-up arrived while the app was not running: opens the app (over the lock screen) so that it can register. */
    fun wake(ctx: Context, who: String) {
        try {
            ensureChannels(ctx)
            val n = NotificationCompat.Builder(ctx, CH_INCOMING)
                .setSmallIcon(R.drawable.ic_stat_call)
                .setContentTitle("Incoming call")
                .setContentText(if (who.isEmpty()) "Connecting..." else who)
                .setCategory(NotificationCompat.CATEGORY_CALL)
                .setPriority(NotificationCompat.PRIORITY_MAX)
                .setAutoCancel(true)
                .setTimeoutAfter(45_000)
                .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
                .setFullScreenIntent(openApp(ctx), true)
                .setContentIntent(openApp(ctx))
                .build()
            NotificationManagerCompat.from(ctx).notify(WAKE_ID, n)
        } catch (_: SecurityException) {
        }
    }
}
