package com.pulse.voxphone_sip

import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage

/** Receives the Firebase wake-up. All logic is in Push; this class only hands over what arrives. */
class PushService : FirebaseMessagingService() {
    override fun onNewToken(token: String) {
        try {
            SipCore.ensureApp(applicationContext)
            Push.saveToken(applicationContext, token)
            SipCore.worker.execute { try { SipCore.onWorker { SipCore.applyPush() } } catch (_: Throwable) {} }
        } catch (_: Throwable) {}
    }

    override fun onMessageReceived(message: RemoteMessage) {
        try { Push.onWake(applicationContext, message.data) } catch (_: Throwable) {}
    }
}
