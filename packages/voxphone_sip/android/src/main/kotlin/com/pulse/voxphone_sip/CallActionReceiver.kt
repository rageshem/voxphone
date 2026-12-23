package com.pulse.voxphone_sip

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/** Answer / Decline buttons of the incoming-call notification. Not exported: only this app can send these intents. */
class CallActionReceiver : BroadcastReceiver() {
    override fun onReceive(ctx: Context, intent: Intent) {
        val id = intent.getIntExtra("call", -1)
        if (id < 0) return
        val act = intent.action
        val pending = goAsync()
        SipCore.worker.execute {
            try {
                SipCore.onWorker {
                    if (act == ANSWER) SipCore.answer(id) else if (act == DECLINE) SipCore.hangup(id, 603)
                }
            } catch (_: Throwable) {
            } finally {
                Notifier.cancelIncoming(ctx)
                pending.finish()
            }
        }
    }

    companion object {
        const val ANSWER = "com.pulse.voxphone_sip.ANSWER"
        const val DECLINE = "com.pulse.voxphone_sip.DECLINE"
    }
}
