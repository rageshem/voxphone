package com.pulse.voxphone_sip

import android.content.Context
import android.media.AudioManager
import android.os.Build
import org.pjsip.pjsua2.AccountConfig
import org.pjsip.pjsua2.Account
import org.pjsip.pjsua2.AuthCredInfo
import org.pjsip.pjsua2.Call
import org.pjsip.pjsua2.CallOpParam
import org.pjsip.pjsua2.CallSendDtmfParam
import org.pjsip.pjsua2.AudioMedia
import org.pjsip.pjsua2.CallVidSetStreamParam
import org.pjsip.pjsua2.VideoPreview
import org.pjsip.pjsua2.VideoPreviewOpParam
import org.pjsip.pjsua2.VideoWindow
import org.pjsip.pjsua2.VideoWindowHandle
import org.pjsip.pjsua2.pjmedia_dir
import org.pjsip.pjsua2.pjsua_call_vid_strm_op
import org.pjsip.pjsua2.Endpoint
import org.pjsip.pjsua2.EpConfig
import org.pjsip.pjsua2.OnCallMediaStateParam
import org.pjsip.pjsua2.OnCallRxOfferParam
import org.pjsip.pjsua2.OnMwiInfoParam
import org.pjsip.pjsua2.OnCallStateParam
import org.pjsip.pjsua2.OnDtmfDigitParam
import org.pjsip.pjsua2.OnIncomingCallParam
import org.pjsip.pjsua2.OnRegStateParam
import org.pjsip.pjsua2.ToneDesc
import org.pjsip.pjsua2.ToneDescVector
import org.pjsip.pjsua2.ToneDigit
import org.pjsip.pjsua2.ToneDigitVector
import org.pjsip.pjsua2.ToneGenerator
import org.pjsip.pjsua2.TransportConfig
import org.pjsip.pjsua2.pjmedia_srtp_use
import org.pjsip.pjsua2.pjmedia_type
import org.pjsip.pjsua2.pjsip_inv_state
import org.pjsip.pjsua2.pjsip_status_code
import org.pjsip.pjsua2.pjsip_transport_type_e
import org.pjsip.pjsua2.pjsua_call_flag
import org.pjsip.pjsua2.pjsua_call_media_status
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.ConcurrentLinkedDeque
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledExecutorService
import java.util.concurrent.TimeUnit

/**
 * The SIP engine of VOXPHONE for Android: PJSIP (pjsua2) behind the Flutter channel "voxphone/sip".
 * It mirrors packages/voxphone_sip/windows/voxphone_sip_plugin.cpp.
 *
 * One instance per process (an object), owned by the process and not by the Flutter screen, so a registration and a
 * ringing call survive when the screen is closed while the foreground service keeps the process alive.
 *
 * Threading: every call into PJSIP runs on ONE worker thread ("vox-sip"), which is registered with PJSIP. PJSIP calls
 * the callbacks below on its own threads; they only push small events into a queue. Dart collects them with "poll".
 *
 * Security: SIP passwords exist only in the account configuration handed to PJSIP. They are never logged, never
 * written to disk and never put into events. PJSIP's log level is kept low.
 */
typealias Ev = HashMap<String, Any?>

object SipCore {
    val libError: String? = try {
        System.loadLibrary("c++_shared")
        System.loadLibrary("pjsua2")
        null
    } catch (t: Throwable) {
        "The SIP library is missing from this build (libpjsua2.so): " + (t.message ?: t.toString())
    }

    lateinit var app: Context
    /** Used by the push service, which can start in a fresh process before any screen exists. */
    fun ensureApp(ctx: Context) { if (!::app.isInitialized) app = ctx.applicationContext }
    fun isStarted(): Boolean = started
    @Volatile var flutterAttached = false   // a Flutter screen is alive and handles ringing and the incoming-call screen

    val worker: ScheduledExecutorService = Executors.newSingleThreadScheduledExecutor { r -> Thread(r, "vox-sip") }

    private var ep: Endpoint? = null
    @Volatile private var started = false
    private var tlsOk = false
    private var micAsked = false
    private val queue = ConcurrentLinkedDeque<Ev>()
    private val accs = HashMap<Int, VAccount>()          // worker thread only
    private val accCfgs = HashMap<Int, AccountConfig>()  // worker thread only: kept to change the push parameters later
    private val accKeys = HashMap<String, Int>()         // "user@domain|transport" -> account id (worker thread only)
    private val calls = ConcurrentHashMap<Int, VCall>()
    private val dead = ArrayList<Pair<Int, Long>>()      // guarded by itself
    @Volatile var dnd = false
    private var nextAcc = 1
    private var dialTone: ToneGenerator? = null
    private var keyTone: ToneGenerator? = null
    private var keyToneAt = 0L
    private var dialToneAt = 0L
    private var threadReady = false
    private var housekeepingTask: java.util.concurrent.ScheduledFuture<*>? = null
    private var lastWatch = 0L
    private val watch = HashMap<Int, Pair<Long, Long>>()  // call id -> (packets, since)
    private var speaker = false

    // ------------------------------------------------------------------------------------------- helpers

    fun push(e: Ev) {
        if (queue.size > 2000) queue.pollFirst()
        queue.addLast(e)
    }

    fun poll(): List<Ev> {
        val out = ArrayList<Ev>()
        while (true) out.add(queue.pollFirst() ?: break)
        return out
    }

    fun s(v: Any?): String = if (v is String) v else ""
    fun i(v: Any?, d: Int = 0): Int = when (v) { is Int -> v; is Long -> v.toInt(); else -> d }
    fun b(v: Any?, d: Boolean = false): Boolean = if (v is Boolean) v else d

    /** Only characters of a plain SIP URI we built ourselves: rejects anything that could add parameters or headers. */
    fun safeUri(u: String): Boolean {
        if (u.length < 7 || u.length > 300) return false
        if (!u.startsWith("sip:") && !u.startsWith("sips:")) return false
        return u.all { it.isLetterOrDigit() && it.code < 128 || "*#+._-%@:[]".indexOf(it) >= 0 }
    }
    fun safeHost(h: String): Boolean =
        h.isNotEmpty() && h.length <= 255 && h.all { it.isLetterOrDigit() && it.code < 128 || ".-:[]".indexOf(it) >= 0 }
    fun safeUser(u: String): Boolean =
        u.isNotEmpty() && u.length <= 64 && u.all { it.isLetterOrDigit() && it.code < 128 || "*#+._-".indexOf(it) >= 0 }
    fun cleanDisplay(x: String): String {
        val sb = StringBuilder()
        for (c in x) {
            if (c.code < 0x20 || c == '"' || c == '\\' || c == '<' || c == '>') continue
            sb.append(c)
            if (sb.length >= 64) break
        }
        return sb.toString()
    }
    fun displayNameOf(uri: String): String {
        val a = uri.indexOf('"')
        if (a < 0) return ""
        val b2 = uri.indexOf('"', a + 1)
        if (b2 < 0) return ""
        return cleanDisplay(uri.substring(a + 1, b2))
    }
    private fun transportParam(t: String) = when (t) { "tcp" -> ";transport=tcp"; "tls" -> ";transport=tls"; else -> "" }
    private fun sv(n: Int): Short = n.toShort()

    /** Runs on the worker thread; the first run registers the thread with PJSIP. */
    fun <T> onWorker(block: () -> T): T {
        val e = ep
        if (e != null && !threadReady) {
            try { if (!e.libIsThreadRegistered()) e.libRegisterThread("vox-sip") } catch (_: Throwable) {}
            threadReady = true
        }
        return block()
    }

    // ------------------------------------------------------------------------------------------- lifecycle

    @Volatile private var traceWriter: org.pjsip.pjsua2.LogWriter? = null   // kept referenced while the engine runs (optional call log)

    fun init(a: Map<*, *>) {
        if (started) return                                  // the process (and its registrations) outlived the screen
        libError?.let { throw IllegalStateException(it) }
        val e = Endpoint()
        e.libCreate()
        ep = e
        started = true
        try {
            val ec = EpConfig()
            ec.logConfig.level = 3
            ec.logConfig.consoleLevel = 0
            if (SipTrace.enabled(app)) {
                try { val w = SipTrace.Writer(app); traceWriter = w; ec.logConfig.writer = w; ec.logConfig.level = 5 } catch (_: Throwable) { traceWriter = null }
            }
            ec.uaConfig.userAgent = cleanDisplay(s(a["userAgent"]).ifEmpty { "VOXPHONE/1.0" })
            ec.uaConfig.maxCalls = 8
            ec.medConfig.ecTailLen = 200                     // echo cancellation
            val stun = s(a["stun"])
            if (stun.isNotEmpty() && safeHost(stun)) ec.uaConfig.stunServer.add(stun)
            try { org.pjsip.PjCameraInfo2.SetCameraManager(app.getSystemService(Context.CAMERA_SERVICE) as android.hardware.camera2.CameraManager) } catch (t: Throwable) { SipTrace.note(app, "camera manager not set: $t") }
            e.libInit(ec)
            if (SipTrace.enabled(app)) try {
                val dv = e.vidDevManager().enumDev2()
                val names = ArrayList<String>()
                for (q in 0 until dv.size) names.add("#" + dv[q].id + " " + dv[q].name + " dir=" + dv[q].dir)
                SipTrace.note(app, "video devices: " + dv.size + " " + names.joinToString("; ") + "; camera permission=" + cameraAllowed())
            } catch (t: Throwable) { SipTrace.note(app, "video devices not listed: $t") }
            val port = i(a["port"]).coerceIn(0, 65535)
            val tc = TransportConfig()
            tc.port = port.toLong()                          // 0 = random local port
            e.transportCreate(pjsip_transport_type_e.PJSIP_TRANSPORT_UDP, tc)
            try { e.transportCreate(pjsip_transport_type_e.PJSIP_TRANSPORT_TCP, tc) } catch (_: Throwable) {}
            try {
                val tls = TransportConfig()
                tls.port = (if (port == 0) 0 else if (port == 5060) 5061 else minOf(port + 1, 65535)).toLong()
                tls.tlsConfig.verifyServer = b(a["tlsVerify"], true)
                e.transportCreate(pjsip_transport_type_e.PJSIP_TRANSPORT_TLS, tls)
                tlsOk = true
            } catch (_: Throwable) {
                // PJSIP built without TLS (no OpenSSL): TLS accounts will fail to register.
            }
            e.libStart()
            try { setupVideoCodecs(e) } catch (_: Throwable) {}
            threadReady = false
            housekeepingTask?.cancel(false)
            housekeepingTask = worker.scheduleWithFixedDelay({ try { onWorker { housekeeping() } } catch (_: Throwable) {} }, 1, 1, TimeUnit.SECONDS)
        } catch (t: Throwable) {
            try { e.libDestroy() } catch (_: Throwable) {}
            try { e.delete() } catch (_: Throwable) {}
            ep = null
            started = false
            throw t
        }
    }

    fun shutdown() {
        if (!started) return
        try {
            ringStop()
            freeTone(dialTone); dialTone = null; freeTone(keyTone); keyTone = null
            for (c in calls.values) try { c.delete() } catch (_: Throwable) {}
            calls.clear()
            // Tell the server we are going away (REGISTER with expires 0) so it marks the phone offline at once,
            // and give the network a moment (at most 1.5 s) to deliver it before the engine is torn down.
            for (a in accs.values) try { a.setRegistration(false) } catch (_: Throwable) {}
            val until = System.currentTimeMillis() + 1500
            while (System.currentTimeMillis() < until) {
                val pending = accs.values.any { try { it.getInfo().regIsActive } catch (_: Throwable) { false } }
                if (!pending) break
                try { Thread.sleep(50) } catch (_: InterruptedException) { break }
            }
            for (a in accs.values) try { a.delete() } catch (_: Throwable) {}
            accs.clear(); accKeys.clear(); accCfgs.clear()
            synchronized(mwiNew) { mwiNew.clear() }
            housekeepingTask?.cancel(false); housekeepingTask = null
            ep?.hangupAllCalls()
            ep?.libDestroy()
            // Free the engine object here, on a PJSIP thread. If it were left to the garbage collector it would be cleaned up
            // later on a thread PJSIP does not know (crash), and could even clear a newer engine started in the meantime.
            try { ep?.delete() } catch (_: Throwable) {}
        } catch (_: Throwable) {}
        ep = null; traceWriter = null
        calls.clear(); watch.clear(); autoHeld.clear(); synchronized(dead) { dead.clear() }
        started = false
        setCommunicationMode(false)
        CallService.stop(app)
    }

    // ------------------------------------------------------------------------------------------- accounts

    fun addAccount(a: Map<*, *>): Int {
        val e = ep ?: throw IllegalStateException("The SIP engine is not started.")
        if (b(a["local"])) {
            // No registrar: direct IP calls (user@192.168.1.50) and incoming direct calls.
            accKeys["local"]?.let { return it }
            val uid = nextAcc++
            val acc = VAccount(uid)
            val ac = AccountConfig()
            // pjsua2 starts with both OFF (unlike plain PJSIP): without them no camera picture is ever sent and no window is shown.
            ac.videoConfig.autoTransmitOutgoing = true
            ac.videoConfig.autoShowIncoming = true
            ac.idUri = "sip:voxphone@localhost"
            ac.mediaConfig.srtpUse = pjmedia_srtp_use.PJMEDIA_SRTP_DISABLED
            acc.create(ac)
            accs[uid] = acc
            accKeys["local"] = uid
            return uid
        }
        val user = s(a["user"])
        var auth = s(a["authUser"])
        val domain = s(a["domain"])
        val proxy = s(a["proxy"])
        val transport = s(a["transport"]).ifEmpty { "udp" }
        if (transport == "tls" && !tlsOk) throw IllegalStateException("TLS is not available in this VOXPHONE build (PJSIP was built without OpenSSL). Use UDP or TCP.")
        val srtp = s(a["srtp"]).ifEmpty { "off" }
        if (!safeUser(user) || !safeHost(domain)) throw IllegalArgumentException("invalid user or domain")
        if (auth.isNotEmpty() && !safeUser(auth)) throw IllegalArgumentException("invalid authentication user")
        if (proxy.isNotEmpty() && !safeHost(proxy)) throw IllegalArgumentException("invalid proxy")
        if (auth.isEmpty()) auth = user
        val password = s(a["password"])

        val key = "$user@$domain|$transport"
        val sig = (listOf(auth, proxy, srtp, s(a["displayName"]), i(a["expiry"], 300).toString()).joinToString("\u0001") + "\u0001" + password).hashCode()
        accKeys[key]?.let { old ->
            val oa = accs[old]
            if (oa != null && oa.sig == sig) {                // same account after a screen restart: keep the registration
                try { oa.setRegistration(true) } catch (_: Throwable) {}
                return old
            }
            removeAccount(old)
        }
        val uid = nextAcc++
        val acc = VAccount(uid)
        acc.sig = sig
        val disp = cleanDisplay(s(a["displayName"]))
        val ac = AccountConfig()
        // pjsua2 starts with both OFF (unlike plain PJSIP): without them no camera picture is ever sent and no window is shown.
        ac.videoConfig.autoTransmitOutgoing = true
        ac.videoConfig.autoShowIncoming = true
        ac.idUri = (if (disp.isEmpty()) "" else "\"$disp\" ") + "<sip:$user@$domain>"
        ac.regConfig.registrarUri = "sip:$domain" + transportParam(transport)
        ac.regConfig.timeoutSec = i(a["expiry"], 300).coerceIn(60, 3600).toLong()
        ac.regConfig.retryIntervalSec = 30
        ac.sipConfig.authCreds.add(AuthCredInfo("digest", "*", auth, 0, password))
        if (proxy.isNotEmpty()) ac.sipConfig.proxies.add("sip:$proxy;lr" + transportParam(transport))
        ac.natConfig.udpKaIntervalSec = 25
        ac.mediaConfig.srtpUse = when (srtp) {
            "mandatory" -> pjmedia_srtp_use.PJMEDIA_SRTP_MANDATORY
            "optional" -> pjmedia_srtp_use.PJMEDIA_SRTP_OPTIONAL
            else -> pjmedia_srtp_use.PJMEDIA_SRTP_DISABLED
        }
        ac.mediaConfig.srtpSecureSignaling = if (transport == "tls") 1 else 0
        ac.sipConfig.contactUriParams = Push.contactParams(app)
        acc.create(ac)
        accs[uid] = acc
        accCfgs[uid] = ac
        accKeys[key] = uid
        CallService.start(app)                               // keeps the registration alive with the screen off
        return uid
    }

    fun removeAccount(id: Int) {
        val acc = accs.remove(id) ?: return
        accCfgs.remove(id)
        accKeys.entries.removeAll { it.value == id }
        try { acc.delete() } catch (_: Throwable) {}
    }

    /** The push token or the push switch changed: register again with (or without) the push parameters. */
    // ------------------------------------------------------------------------------------------- voicemail (message waiting)
    private val mwiNew = HashMap<Int, Int>()                 // account -> new voicemail messages, as the server last told us

    /** The server says how many new voicemail messages an account has (RFC 3842). */
    fun mwi(acc: Int, n: Int) {
        val (before, total) = synchronized(mwiNew) {
            val b = mwiNew.values.sum()
            mwiNew[acc] = n
            Pair(b, mwiNew.values.sum())
        }
        val e = Ev(); e["type"] = "mwi"; e["acc"] = acc; e["new"] = n
        push(e)
        if (total > before) Notifier.voicemail(app, total) else if (total == 0) Notifier.cancelVoicemail(app)
    }

    fun applyPush() {
        val params = Push.contactParams(app)
        for ((uid, cfg) in accCfgs.entries.toList()) {
            val acc = accs[uid] ?: continue
            try {
                if (cfg.sipConfig.contactUriParams != params) { cfg.sipConfig.contactUriParams = params; acc.modify(cfg) }
            } catch (_: Throwable) {}
        }
    }

    /** Registers every account again now (after a push wake-up). */
    fun refreshRegistrations() {
        for (a in accs.values) try { a.setRegistration(true) } catch (_: Throwable) {}
    }

    fun setRegistration(id: Int, on: Boolean) {
        (accs[id] ?: throw IllegalArgumentException("unknown account")).setRegistration(on)
    }

    // ------------------------------------------------------------------------------------------- calls

    fun makeCall(accId: Int, uri: String, video: Boolean = false): Int {
        val acc = accs[accId] ?: throw IllegalArgumentException("unknown account")
        if (!safeUri(uri)) throw IllegalArgumentException("invalid destination")
        needMic()
        if (video) needCamera()
        setCommunicationMode(true)
        val call = VCall(acc, -1)                              // -1 = PJSUA_INVALID_ID: a new outgoing call
        val p = CallOpParam(true)
        p.opt.audioCount = 1L
        p.opt.videoCount = if (video) 1L else 0L               // an audio call must not offer video
        call.makeCall(uri, p)
        val id = call.info.id
        calls[id] = call
        CallService.refresh(app)
        return id
    }

    fun onIncoming(acc: VAccount, callId: Int) {
        val call = VCall(acc, callId)
        val ci = call.info
        calls[callId] = call
        val p = CallOpParam()
        if (dnd) {
            call.silent = true
            p.statusCode = pjsip_status_code.PJSIP_SC_BUSY_HERE
            call.hangup(p)
            return
        }
        p.statusCode = pjsip_status_code.PJSIP_SC_RINGING
        call.answer(p)
        val name = displayNameOf(ci.remoteUri)
        val e = Ev()
        e["type"] = "incoming"; e["call"] = callId; e["acc"] = acc.uid; e["uri"] = ci.remoteUri; e["name"] = name
        e["video"] = ci.remVideoCount > 0
        push(e)
        // The phone stays in normal audio mode while it rings (ring volume, not the quiet call volume); it switches to
        // call mode when the call is answered.
        Notifier.incoming(app, callId, name, ci.remoteUri, ci.remVideoCount > 0)
        try { androidx.core.app.NotificationManagerCompat.from(app).cancel(Notifier.WAKE_ID) } catch (_: Throwable) {}
        ringStart("", true)                                 // always ring from here: a Flutter screen in the background cannot be trusted to
        CallService.refresh(app)
    }

    fun call(id: Int): VCall = calls[id] ?: throw IllegalArgumentException("The call no longer exists.")

    fun answer(id: Int, video: Boolean = false) {
        needMic()
        if (video) needCamera()
        val p = CallOpParam()
        p.statusCode = pjsip_status_code.PJSIP_SC_OK
        p.opt.audioCount = 1L
        p.opt.videoCount = if (video) 1L else 0L
        setCommunicationMode(true)
        call(id).answer(p)
        ringStop()
        Notifier.cancelIncoming(app)
    }

    fun hangup(id: Int, code: Int) {
        val p = CallOpParam(true)
        if (code in 200..699) try { p.statusCode = code } catch (_: Throwable) {}
        val c = calls[id] ?: return                          // already over
        c.hangup(p)
        ringStop()
        Notifier.cancelIncoming(app)
    }

    fun hold(id: Int, on: Boolean) {
        val c = call(id)
        val p = CallOpParam(true)
        p.opt.audioCount = 1L; p.opt.videoCount = if (c.videoMedIdx() >= 0) 1L else 0L   // a re-INVITE must not add or drop video
        if (on) c.setHold(p) else { p.opt.flag = pjsua_call_flag.PJSUA_CALL_UNHOLD.toLong(); c.reinvite(p) }
    }

    fun mute(id: Int, on: Boolean) { call(id).setMute(on) }

    fun dtmf(id: Int, digits: String, mode: String) { call(id).sendDtmfDigits(digits, mode) }

    fun transfer(id: Int, uri: String) {
        if (!safeUri(uri)) throw IllegalArgumentException("invalid destination")
        call(id).xfer(uri, CallOpParam(true))
    }

    fun attendedTransfer(id: Int, other: Int) { call(id).xferReplaces(call(other), CallOpParam(true)) }

    fun conference(a: Int, b2: Int, on: Boolean) {
        val ca = calls[a]; val cb = calls[b2]
        if (ca == null || cb == null || a == b2) throw IllegalArgumentException("The calls no longer exist.")
        if (on) {
            ca.confPeers.add(b2); cb.confPeers.add(a)
            for (c in listOf(ca, cb)) {
                var held = false
                val m = c.info.media
                for (k in 0 until m.size) if (m[k].type == pjmedia_type.PJMEDIA_TYPE_AUDIO && m[k].status == pjsua_call_media_status.PJSUA_CALL_MEDIA_LOCAL_HOLD) held = true
                if (held) { val p = CallOpParam(true); p.opt.audioCount = 1L; p.opt.videoCount = if (c.videoMedIdx() >= 0) 1L else 0L; p.opt.flag = pjsua_call_flag.PJSUA_CALL_UNHOLD.toLong(); c.reinvite(p) }
            }
            ca.wireAudio(); cb.wireAudio()
        } else {
            ca.confPeers.remove(b2); cb.confPeers.remove(a)
            try {
                val x = ca.getAudioMedia(-1); val y = cb.getAudioMedia(-1)
                x.stopTransmit(y); y.stopTransmit(x)
            } catch (_: Throwable) {}
        }
    }

    fun callCount(): Int = calls.size

    /** The screen closed while a call is ringing: ring from the service instead. */
    fun onScreenGone() { if (calls.values.any { it.incomingPending }) ringStart("", true) }

    fun markDead(id: Int) { synchronized(dead) { dead.add(Pair(id, System.currentTimeMillis())) } }

    // ------------------------------------------------------------------------------------------- housekeeping

    /** Once a second on the worker thread: frees finished calls, ends calls whose audio vanished, tidies the audio mode. */
    private fun housekeeping() {
        val now = System.currentTimeMillis()
        try { videoTick() } catch (_: Throwable) {}
        // A keypad tone left connected keeps the phone's audio device (and so the microphone) open: release it when idle.
        if (keyTone != null && now - keyToneAt > 1200) { freeTone(keyTone); keyTone = null }
        if (dialTone != null && calls.isEmpty() && now - dialToneAt > 60000) { freeTone(dialTone); dialTone = null }
        val free = ArrayList<VCall>()
        synchronized(dead) {
            val it = dead.iterator()
            while (it.hasNext()) {
                val d = it.next()
                if (now - d.second > 1500) { calls.remove(d.first)?.let { c -> free.add(c) }; watch.remove(d.first); it.remove() }
            }
        }
        for (c in free) try { c.delete() } catch (_: Throwable) {}
        if (free.isNotEmpty()) CallService.refresh(app)      // the calls are gone now: the notification goes back to "Running"
        if (now - lastWatch >= 1000) {
            lastWatch = now
            for ((id, c) in calls.entries.toList()) {
                try {
                    val ci = c.info
                    if (ci.state == pjsip_inv_state.PJSIP_INV_STATE_DISCONNECTED) {
                        watch.remove(id)
                        if (!c.endedSent && !c.silent) pushEnded(id, ci.lastStatusCode, ci.lastReason)
                        c.endedSent = true
                        continue
                    }
                    if (ci.state != pjsip_inv_state.PJSIP_INV_STATE_CONFIRMED) { watch.remove(id); continue }
                    var idx = 0; var found = false; var held = false
                    val m = ci.media
                    for (k in 0 until m.size) {
                        if (m[k].type != pjmedia_type.PJMEDIA_TYPE_AUDIO) continue
                        idx = m[k].index.toInt(); found = true
                        held = m[k].status == pjsua_call_media_status.PJSUA_CALL_MEDIA_LOCAL_HOLD ||
                            m[k].status == pjsua_call_media_status.PJSUA_CALL_MEDIA_REMOTE_HOLD ||
                            m[k].status == pjsua_call_media_status.PJSUA_CALL_MEDIA_NONE
                        break
                    }
                    if (!found) continue
                    val pkt = c.getStreamStat(idx.toLong()).rtcp.rxStat.pkt
                    val w = watch[id]
                    if (held || w == null || pkt != w.first) { watch[id] = Pair(pkt, now); continue }
                    if (now - w.second > 45000) {          // no audio for 45 s: the far end vanished
                        watch.remove(id)
                        val p = CallOpParam(true)
                        p.statusCode = pjsip_status_code.PJSIP_SC_REQUEST_TIMEOUT
                        p.reason = "No audio received"
                        c.hangup(p)
                    }
                } catch (_: Throwable) {
                    watch.remove(id)
                    if (!c.endedSent && !c.silent) pushEnded(id, 0, "Call ended")
                    c.endedSent = true
                }
            }
        }
        val live = calls.size
        if (live == 0) {
            setCommunicationMode(false)
            // A ringtone preview from Settings has no call behind it: leave it to the app's own timer (safety stop after 12 s).
            if (!ringPreview || System.currentTimeMillis() - ringPreviewAt > 12000) ringStop()
        }
    }

    fun pushEnded(id: Int, code: Int, reason: String) {
        val e = Ev(); e["type"] = "call"; e["call"] = id; e["state"] = "ended"; e["code"] = code; e["reason"] = reason
        push(e)
    }

    fun onCallStateChanged() {
        CallService.refresh(app)
        if (calls.values.none { c -> c.incomingPending }) { Notifier.cancelIncoming(app); ringStop() }
    }

    // ------------------------------------------------------------------------------------------- audio

    private fun audioManager() = app.getSystemService(Context.AUDIO_SERVICE) as AudioManager

    /** While calls exist the phone is in "communication" mode (echo cancellation, volume keys, Bluetooth headsets). */
    @Suppress("DEPRECATION")
    fun setCommunicationMode(on: Boolean) {
        try {
            val am = audioManager()
            val want = if (on) AudioManager.MODE_IN_COMMUNICATION else AudioManager.MODE_NORMAL
            if (am.mode != want) am.mode = want
            if (!on && speaker) { speaker = false; am.isSpeakerphoneOn = false }
        } catch (_: Throwable) {}
        if (on) takeAudioFocus() else dropAudioFocus()
    }

    // ---- a normal (mobile network) call arriving during a SIP call: hold the SIP call, resume it afterwards ----

    private val autoHeld = HashSet<Int>()                    // worker thread only: calls WE put on hold for a mobile call
    private var focusReq: Any? = null
    private val mainHandler = android.os.Handler(android.os.Looper.getMainLooper())

    private val focusListener = AudioManager.OnAudioFocusChangeListener { change ->
        when (change) {
            AudioManager.AUDIOFOCUS_LOSS, AudioManager.AUDIOFOCUS_LOSS_TRANSIENT ->
                // Other apps (music, video) also take focus; only a real phone call switches the phone to call/ring mode.
                mainHandler.postDelayed({ if (phoneCallActive()) worker.execute { onWorker { holdForPhoneCall() } } }, 400)
            AudioManager.AUDIOFOCUS_GAIN ->
                worker.execute { onWorker { resumeAfterPhoneCall() } }
        }
    }

    private fun phoneCallActive(): Boolean = try {
        val m = audioManager().mode
        m == AudioManager.MODE_IN_CALL || m == AudioManager.MODE_RINGTONE
    } catch (_: Throwable) { false }

    private fun holdForPhoneCall() {
        for (id in calls.keys.toList()) {
            val c = calls[id] ?: continue
            try {
                var already = false
                val m = c.info.media
                for (k in 0 until m.size)
                    if (m[k].type == pjmedia_type.PJMEDIA_TYPE_AUDIO && m[k].status == pjsua_call_media_status.PJSUA_CALL_MEDIA_LOCAL_HOLD) already = true
                if (!already) { hold(id, true); autoHeld.add(id) }
            } catch (_: Throwable) {}
        }
    }

    private fun resumeAfterPhoneCall() {
        if (autoHeld.isEmpty()) return
        setCommunicationMode(true)                           // the phone call reset the audio mode
        for (id in autoHeld.toList()) {
            if (calls.containsKey(id)) { try { hold(id, false) } catch (_: Throwable) {} }
        }
        autoHeld.clear()
    }

    @Suppress("DEPRECATION")
    private fun takeAudioFocus() {
        try {
            if (focusReq != null) return
            val am = audioManager()
            if (Build.VERSION.SDK_INT >= 26) {
                val r = android.media.AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
                    .setAudioAttributes(android.media.AudioAttributes.Builder()
                        .setUsage(android.media.AudioAttributes.USAGE_VOICE_COMMUNICATION)
                        .setContentType(android.media.AudioAttributes.CONTENT_TYPE_SPEECH).build())
                    .setOnAudioFocusChangeListener(focusListener, mainHandler).build()
                am.requestAudioFocus(r); focusReq = r
            } else {
                am.requestAudioFocus(focusListener, AudioManager.STREAM_VOICE_CALL, AudioManager.AUDIOFOCUS_GAIN); focusReq = true
            }
        } catch (_: Throwable) {}
    }

    @Suppress("DEPRECATION")
    private fun dropAudioFocus() {
        try {
            val r = focusReq ?: return
            focusReq = null
            val am = audioManager()
            if (Build.VERSION.SDK_INT >= 26 && r is android.media.AudioFocusRequest) am.abandonAudioFocusRequest(r)
            else am.abandonAudioFocus(focusListener)
            worker.execute { onWorker { autoHeld.clear() } }
        } catch (_: Throwable) {}
    }

    @Suppress("DEPRECATION")
    fun setSpeaker(on: Boolean) {
        speaker = on
        audioManager().isSpeakerphoneOn = on
    }


    // ------------------------------------------------------------------------------------------- video

    private fun needCamera() {
        if (androidx.core.content.ContextCompat.checkSelfPermission(app, android.Manifest.permission.CAMERA)
            != android.content.pm.PackageManager.PERMISSION_GRANTED) {
            PermissionAsker.askCamera()
            throw IllegalStateException("The camera permission is needed for video calls. Allow it, then try again.")
        }
    }

    fun cameraAllowed(): Boolean = androidx.core.content.ContextCompat.checkSelfPermission(app, android.Manifest.permission.CAMERA) ==
        android.content.pm.PackageManager.PERMISSION_GRANTED

    /** True while a call has video: the service then also declares that it uses the camera. */
    fun hasVideoCall(): Boolean = calls.values.any { it.videoActive }

    /** Picture size sent: 0 = 320x240, 1 = 640x480, 2 = 1280x720. Takes effect for the next video call. */
    @Volatile private var videoLevel = 1

    fun setVideoQuality(level: Int) {
        videoLevel = level.coerceIn(0, 2)
        ep?.let { applyVideoQuality(it) }
    }

    /** Only the two video codecs the app offers: H264 first, VP8 second. Everything else is switched off. */
    private fun setupVideoCodecs(e: Endpoint) {
        val v = e.videoCodecEnum2()
        for (k in 0 until v.size) {
            val id = v[k].codecId
            val pr = when {
                id.startsWith("H264", true) -> 200
                id.startsWith("VP8", true) -> 150
                else -> 0
            }
            try { e.videoCodecSetPriority(id, sv(pr)) } catch (_: Throwable) {}
        }
        applyVideoQuality(e)
    }

    private fun applyVideoQuality(e: Endpoint) {
        val w: Long; val h: Long; val fps: Int; val avg: Long; val max: Long
        when (videoLevel) {
            0 -> { w = 320L; h = 240L; fps = 15; avg = 300000L; max = 450000L }
            2 -> { w = 1280L; h = 720L; fps = 24; avg = 1500000L; max = 2000000L }
            else -> { w = 640L; h = 480L; fps = 20; avg = 700000L; max = 1000000L }
        }
        val v = e.videoCodecEnum2()
        for (k in 0 until v.size) {
            val id = v[k].codecId
            if (!id.startsWith("H264", true) && !id.startsWith("VP8", true)) continue
            try {
                val p = e.getVideoCodecParam(id)
                p.encFmt.width = w; p.encFmt.height = h
                p.encFmt.fpsNum = fps; p.encFmt.fpsDenum = 1
                p.encFmt.avgBps = avg; p.encFmt.maxBps = max
                e.setVideoCodecParam(id, p)
            } catch (_: Throwable) {}
        }
    }

    /** Puts the video of the visible call onto the screen surfaces (or takes it away when the screen is gone). */
    fun attachVideo() {
        val r = VideoCore.remote(); val l = VideoCore.local()
        val shown = calls.values.firstOrNull { it.videoActive }
        for (c in calls.values) c.applySurfaces(if (c === shown) r else null, if (c === shown) l else null)
    }

    private var lastOrient = -1
    private var lastOrientDev = -2

    @Suppress("DEPRECATION")
    private fun applyCaptureOrient(capDev: Int) {
        if (capDev < 0) return
        val wm = app.getSystemService(Context.WINDOW_SERVICE) as android.view.WindowManager
        val o = when (wm.defaultDisplay.rotation) {
            android.view.Surface.ROTATION_0 -> org.pjsip.pjsua2.pjmedia_orient.PJMEDIA_ORIENT_ROTATE_270DEG
            android.view.Surface.ROTATION_90 -> org.pjsip.pjsua2.pjmedia_orient.PJMEDIA_ORIENT_NATURAL
            android.view.Surface.ROTATION_180 -> org.pjsip.pjsua2.pjmedia_orient.PJMEDIA_ORIENT_ROTATE_90DEG
            else -> org.pjsip.pjsua2.pjmedia_orient.PJMEDIA_ORIENT_ROTATE_180DEG
        }
        if (o == lastOrient && capDev == lastOrientDev) return
        ep?.vidDevManager()?.setCaptureOrient(capDev, o, true)
        lastOrient = o; lastOrientDev = capDev
    }

    /** Once a second while video runs: keeps the picture upright and tells the screen when the picture size changes. */
    private fun videoTick() {
        for (c in calls.values) {
            if (!c.videoActive) continue
            try { applyCaptureOrient(c.capDev) } catch (_: Throwable) {}
            c.checkVideoSize()
            // The camera starts a moment after the call media: look again until the self view is running.
            if (c.needsPreview()) { try { c.updateVideo(); attachVideo() } catch (_: Throwable) {} }
        }
    }

    fun setCamera(id: Int, on: Boolean) {
        val c = call(id)
        val idx = c.videoMedIdx()
        if (idx < 0) return
        if (on) needCamera()
        val prm = CallVidSetStreamParam()
        prm.medIdx = idx
        c.vidSetStream(if (on) pjsua_call_vid_strm_op.PJSUA_CALL_VID_STRM_START_TRANSMIT else pjsua_call_vid_strm_op.PJSUA_CALL_VID_STRM_STOP_TRANSMIT, prm)
        c.camOn = on
        if (on && c.videoAsk) { c.videoAsk = false; try { c.updateVideo(); attachVideo() } catch (_: Throwable) {} }
        c.pushVideo()
    }

    /** Front camera <-> back camera. */
    fun switchCamera(id: Int) {
        val c = call(id)
        val idx = c.videoMedIdx()
        if (idx < 0) return
        val devs = ep!!.vidDevManager().enumDev2()
        val caps = ArrayList<Int>()
        for (k in 0 until devs.size) if ((devs[k].dir and org.pjsip.pjsua2.pjmedia_dir.PJMEDIA_DIR_CAPTURE) != 0) caps.add(devs[k].id)
        if (caps.size < 2) return
        val cur = caps.indexOf(c.capDev)
        val next = caps[(cur + 1) % caps.size]
        val prm = CallVidSetStreamParam()
        prm.medIdx = idx
        prm.capDev = next
        c.vidSetStream(pjsua_call_vid_strm_op.PJSUA_CALL_VID_STRM_CHANGE_CAP_DEV, prm)
        c.updateVideo()
        attachVideo()
    }

    /** Adds video to an audio call, or removes it again. */
    fun addVideo(id: Int, on: Boolean) {
        val c = call(id)
        val idx = c.videoMedIdx()
        val prm = CallVidSetStreamParam()
        if (on) {
            needCamera()
            c.videoOff = false
            prm.dir = org.pjsip.pjsua2.pjmedia_dir.PJMEDIA_DIR_ENCODING_DECODING
            if (idx >= 0) { prm.medIdx = idx; c.vidSetStream(pjsua_call_vid_strm_op.PJSUA_CALL_VID_STRM_CHANGE_DIR, prm) }
            else { prm.medIdx = -1; c.vidSetStream(pjsua_call_vid_strm_op.PJSUA_CALL_VID_STRM_ADD, prm) }
        } else if (idx >= 0) {
            // Nothing is coming from the other side (for example a PBX that accepted video for a phone without video):
            // do not renegotiate the call, only stop the camera and hide the video. A renegotiation can drop such a call.
            if (c.rxPackets() == 0L) {
                try { prm.medIdx = idx; c.vidSetStream(pjsua_call_vid_strm_op.PJSUA_CALL_VID_STRM_STOP_TRANSMIT, prm) } catch (_: Throwable) {}
                c.videoOff = true
                c.dropVideo()
            } else {
                prm.medIdx = idx
                c.vidSetStream(pjsua_call_vid_strm_op.PJSUA_CALL_VID_STRM_REMOVE, prm)
            }
        }
    }

    private fun needMic() {
        if (androidx.core.content.ContextCompat.checkSelfPermission(app, android.Manifest.permission.RECORD_AUDIO)
            != android.content.pm.PackageManager.PERMISSION_GRANTED) {
            if (!micAsked) { micAsked = true; PermissionAsker.ask() }
            throw IllegalStateException("The microphone permission is needed for calls. Allow it, then try again.")
        }
    }

    fun codecs(): List<Ev> {
        val out = ArrayList<Ev>()
        val v = ep!!.codecEnum2()
        for (k in 0 until v.size) {
            val c = v[k]
            val m = Ev(); m["id"] = c.codecId; m["priority"] = c.priority.toInt(); m["desc"] = c.desc
            out.add(m)
        }
        return out
    }

    fun setCodec(id: String, prio: Int) { ep!!.codecSetPriority(id, sv(prio.coerceIn(0, 255))) }

    fun audioDevices(): List<Ev> {
        val out = ArrayList<Ev>()
        try {
            val v = ep!!.audDevManager().enumDev2()
            for (k in 0 until v.size) {
                val d = v[k]
                val m = Ev(); m["index"] = k; m["name"] = d.name; m["input"] = d.inputCount > 0; m["output"] = d.outputCount > 0
                out.add(m)
            }
        } catch (_: Throwable) {}
        return out
    }

    /** The chosen devices are only remembered here. Opening a device means the microphone is in use, so that
     *  happens when a call starts (applyAudioDevices) and never while the app is idle in the background. */
    @Volatile private var wantIn = -1
    @Volatile private var wantOut = -1
    @Volatile private var appliedIn = -2
    @Volatile private var appliedOut = -2

    fun setAudioDevices(inp: Int, outp: Int) {
        wantIn = inp; wantOut = outp
        if (calls.isNotEmpty()) applyAudioDevices()
    }

    fun applyAudioDevices() {
        val mgr = ep?.audDevManager() ?: return
        if (wantIn >= 0 && wantIn != appliedIn) { mgr.setCaptureDev(wantIn); appliedIn = wantIn }
        if (wantOut >= 0 && wantOut != appliedOut) { mgr.setPlaybackDev(wantOut); appliedOut = wantOut }
    }

    fun audioStatus(): Ev {
        val granted = androidx.core.content.ContextCompat.checkSelfPermission(app, android.Manifest.permission.RECORD_AUDIO) ==
            android.content.pm.PackageManager.PERMISSION_GRANTED
        val m = Ev(); m["mic"] = granted; m["in"] = -1; m["out"] = -1
        return m
    }

    fun dialTone(on: Boolean) {
        if (!on) { try { dialTone?.stop() } catch (_: Throwable) {}; freeTone(dialTone); dialTone = null; return }
        if (dialTone != null) return
        try {
            val mgr = ep!!.audDevManager()
            val g = ToneGenerator(); g.createToneGenerator()
            val d = ToneDesc(); d.freq1 = sv(350); d.freq2 = sv(440); d.on_msec = sv(1000); d.off_msec = sv(0); d.volume = sv(0)
            val v = ToneDescVector(); v.add(d)
            g.play(v, true)
            g.startTransmit(mgr.playbackDevMedia)
            dialTone = g
            dialToneAt = System.currentTimeMillis()
        } catch (_: Throwable) { freeTone(dialTone); dialTone = null }
    }

    fun keyTone(digit: String) {
        val keys = "123A456B789C*0#D"
        val row = intArrayOf(697, 770, 852, 941); val col = intArrayOf(1209, 1336, 1477, 1633)
        if (digit.length != 1) return
        val k = keys.indexOf(digit[0]); if (k < 0) return
        try {
            val mgr = ep!!.audDevManager()
            var g = keyTone
            if (g == null) { g = ToneGenerator(); g.createToneGenerator(); g.startTransmit(mgr.playbackDevMedia); keyTone = g }
            val d = ToneDesc(); d.freq1 = sv(row[k / 4]); d.freq2 = sv(col[k % 4]); d.on_msec = sv(90); d.off_msec = sv(10); d.volume = sv(0)
            val v = ToneDescVector(); v.add(d)
            g.play(v, false)
            keyToneAt = System.currentTimeMillis()
        } catch (_: Throwable) { freeTone(keyTone); keyTone = null }
    }

    /** A tone must be freed here, on a PJSIP thread. If it is left to Android's garbage collector, the cleanup runs on a
     *  thread PJSIP does not know and PJSIP aborts the whole app (seen as a crash a few seconds into a call). */
    fun freeTone(g: ToneGenerator?) { if (g == null) return; try { g.stop() } catch (_: Throwable) {}; try { g.delete() } catch (_: Throwable) {} }

    // ------------------------------------------------------------------------------------------- ringing (when no screen is alive)

    private var ringer: android.media.MediaPlayer? = null

    /** The ringtone chosen in the app, used when a call arrives and no screen is open ('off' = silent). */
    @Volatile var ringPath = ""

    private var vibrator: android.os.Vibrator? = null

    /** Rings the phone's vibrator in the usual call pattern until ringStop(). Needs the VIBRATE permission. */
    private fun vibrateStart() {
        try {
            val v: android.os.Vibrator = if (android.os.Build.VERSION.SDK_INT >= 31)
                (app.getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as android.os.VibratorManager).defaultVibrator
            else @Suppress("DEPRECATION") (app.getSystemService(Context.VIBRATOR_SERVICE) as android.os.Vibrator)
            if (!v.hasVibrator()) return
            vibrator = v
            val pattern = longArrayOf(0, 800, 700)
            if (android.os.Build.VERSION.SDK_INT >= 26) {
                val attrs = android.media.AudioAttributes.Builder()
                    .setUsage(android.media.AudioAttributes.USAGE_NOTIFICATION_RINGTONE)
                    .setContentType(android.media.AudioAttributes.CONTENT_TYPE_SONIFICATION).build()
                @Suppress("DEPRECATION")
                v.vibrate(android.os.VibrationEffect.createWaveform(pattern, 0), attrs)
            } else {
                @Suppress("DEPRECATION") v.vibrate(pattern, 0)
            }
        } catch (_: Throwable) { vibrator = null }
    }

    @Synchronized fun ringStart(path: String, incoming: Boolean = false) {
        ringStop()
        // A real incoming call follows the phone's ring mode: normal = sound + vibration, vibrate = vibration only,
        // silent = nothing. A ringtone preview from Settings always plays.
        val real = incoming || calls.values.any { it.incomingPending }
        if (real) {
            val rm = try { audioManager().ringerMode } catch (_: Throwable) { AudioManager.RINGER_MODE_NORMAL }
            if (rm != AudioManager.RINGER_MODE_SILENT) vibrateStart()
            if (rm != AudioManager.RINGER_MODE_NORMAL) return
        }
        val chosen = if (path.isNotEmpty()) path else ringPath
        if (chosen == "off") return
        try {
            val mp = android.media.MediaPlayer()
            mp.setAudioAttributes(android.media.AudioAttributes.Builder()
                .setUsage(android.media.AudioAttributes.USAGE_NOTIFICATION_RINGTONE)
                .setContentType(android.media.AudioAttributes.CONTENT_TYPE_SONIFICATION).build())
            val f = if (chosen.isNotEmpty()) java.io.File(chosen) else null
            if (f != null && f.isFile && f.length() < 20_000_000) mp.setDataSource(f.absolutePath)
            else mp.setDataSource(app, android.media.RingtoneManager.getDefaultUri(android.media.RingtoneManager.TYPE_RINGTONE))
            mp.isLooping = true
            mp.prepare(); mp.start()
            ringer = mp
        } catch (_: Throwable) { ringer = null }
    }

    fun isRinging(): Boolean = ringer != null
    fun hasIncoming(): Boolean = calls.values.any { it.incomingPending }

    @Volatile var ringPreview = false
    @Volatile var ringPreviewAt = 0L

    @Synchronized fun ringStop() {
        ringPreview = false
        try { vibrator?.cancel() } catch (_: Throwable) {}
        vibrator = null
        try { ringer?.stop() } catch (_: Throwable) {}
        try { ringer?.release() } catch (_: Throwable) {}
        ringer = null
    }

    // ------------------------------------------------------------------------------------------- classes

    class VAccount(val uid: Int) : Account() {
        var sig = 0
        override fun onMwiInfo(prm: OnMwiInfoParam) {
            try {
                val body = prm.rdata.wholeMsg.substringAfter("\r\n\r\n", "")
                val waiting = Regex("(?i)Messages-Waiting:\\s*yes").containsMatchIn(body)
                val n = Regex("(?i)Voice-Message:\\s*(\\d+)\\s*/").find(body)?.groupValues?.get(1)?.toIntOrNull() ?: (if (waiting) 1 else 0)
                SipCore.mwi(uid, n.coerceIn(0, 999))
            } catch (_: Throwable) {}
        }

        override fun onRegState(prm: OnRegStateParam) {
            val code = prm.code
            var state = "failed"
            if (code / 100 == 2) state = try { if (info.regIsActive) "ok" else "off" } catch (_: Throwable) { "ok" }
            val e = Ev(); e["type"] = "reg"; e["acc"] = uid; e["state"] = state; e["code"] = code; e["reason"] = prm.reason
            push(e)
        }
        override fun onIncomingCall(prm: OnIncomingCallParam) {
            try { onIncoming(this, prm.callId) } catch (_: Throwable) {}
        }
    }

    class VCall(acc: Account, id: Int) : Call(acc, id) {
        @Volatile var muted = false
        val confPeers: MutableSet<Int> = java.util.concurrent.ConcurrentHashMap.newKeySet()
        @Volatile var silent = false
        @Volatile var endedSent = false
        @Volatile var remoteHeld = false
        @Volatile var incomingPending = false

        // ---- video ----
        @Volatile var videoActive = false
        @Volatile var camOn = true
        @Volatile var capDev = -1
        private var vidWin: VideoWindow? = null
        private var vidWinId = -2
        private var vidPrev: VideoPreview? = null
        private var shownRemote: android.view.Surface? = null
        private var shownLocal: android.view.Surface? = null
        private var lastW = 0
        private var lastH = 0
        private var lastRx = 0L
        /** Set when the user chose "voice only" without a video stream to remove: the video is ignored for the rest of the call. */
        @Volatile var videoOff = false
        /** The other side started video during the call: its picture is shown, the own camera stays off until the user agrees. */
        @Volatile var videoAsk = false

        /** Video packets received so far: zero means the other side sends no picture (a black screen). */
        fun rxPackets(): Long = try {
            val i = videoMedIdx()
            if (i < 0) 0L else getStreamStat(i.toLong()).rtcp.rxStat.pkt.toLong()
        } catch (_: Throwable) { 0L }

        private var previewTries = 0
        /** True (at most 20 times, once a second) while video runs but the self view has not started yet. */
        fun needsPreview(): Boolean = videoActive && vidPrev == null && !videoOff && camOn && previewTries++ < 20

        fun videoMedIdx(): Int {
            val m = info.media
            for (k in 0 until m.size) if (m[k].type == pjmedia_type.PJMEDIA_TYPE_VIDEO) return k
            return -1
        }

        @Synchronized fun dropVideo() {
            try { vidPrev?.stop() } catch (_: Throwable) {}
            try { vidPrev?.delete() } catch (_: Throwable) {}
            vidPrev = null; vidWin = null; vidWinId = -2; shownRemote = null; shownLocal = null; previewTries = 0; videoAsk = false
            val was = videoActive
            videoActive = false; lastW = 0; lastH = 0; lastRx = 0L
            if (was) pushVideo()
        }

        /** Looks at the media of this call and (re)starts what the video needs: the picture of the other person and the self view. */
        @Synchronized fun updateVideo() {
            val m = info.media
            var active = false
            var win = org.pjsip.pjsua2.pjsua2.INVALID_ID
            var cap = -1
            var sending = false
            for (k in 0 until m.size) {
                val cmi = m[k]
                if (cmi.type != pjmedia_type.PJMEDIA_TYPE_VIDEO || cmi.status != pjsua_call_media_status.PJSUA_CALL_MEDIA_ACTIVE) continue
                active = true
                win = cmi.videoIncomingWindowId
                cap = cmi.videoCapDev
                sending = (cmi.dir and pjmedia_dir.PJMEDIA_DIR_ENCODING) != 0
            }
            SipTrace.note(app, "video media: active=$active window=$win capDev=$cap sending=$sending off=$videoOff")
            if (!active || videoOff) { if (videoActive) dropVideo(); return }
            // The self view is started again every time: the camera may have been switched.
            try { vidPrev?.stop() } catch (_: Throwable) {}
            try { vidPrev?.delete() } catch (_: Throwable) {}
            vidPrev = null; shownLocal = null
            if (win != org.pjsip.pjsua2.pjsua2.INVALID_ID && win != vidWinId) { vidWin = VideoWindow(win); vidWinId = win; shownRemote = null }
            capDev = cap
            if (sending && cap >= 0 && !videoAsk) {
                try {
                    val pv = VideoPreview(cap)
                    pv.start(VideoPreviewOpParam())
                    vidPrev = pv
                } catch (t: Throwable) { vidPrev = null; SipTrace.note(app, "self view not started: $t") }
            }
            val first = !videoActive
            videoActive = true
            if (first) {
                camOn = true
                if (videoAsk) {                              // started by the other side: no picture of us until the user agrees
                    try { val sp = CallVidSetStreamParam(); sp.medIdx = videoMedIdx(); vidSetStream(pjsua_call_vid_strm_op.PJSUA_CALL_VID_STRM_STOP_TRANSMIT, sp) } catch (_: Throwable) {}
                    camOn = false
                }
            }
            pushVideo()
        }

        @Synchronized fun applySurfaces(r: android.view.Surface?, l: android.view.Surface?) {
            val w = vidWin
            if (w != null && r !== shownRemote) {
                try { val wh = VideoWindowHandle(); wh.handle.setWindow(r); w.setWindow(wh); shownRemote = r } catch (_: Throwable) {}
            }
            val p = vidPrev
            if (p != null && l !== shownLocal) {
                try { val wh = VideoWindowHandle(); wh.handle.setWindow(l); p.videoWindow.setWindow(wh); shownLocal = l } catch (_: Throwable) {}
            }
        }

        private fun remoteSize(): Pair<Int, Int> = try {
            val s = vidWin?.info?.size
            if (s == null) Pair(0, 0) else Pair(s.w.toInt(), s.h.toInt())
        } catch (_: Throwable) { Pair(0, 0) }

        @Synchronized fun checkVideoSize() {
            if (!videoActive) return
            val (w, h) = remoteSize()
            var changed = w > 0 && h > 0 && (w != lastW || h != lastH)
            val rx = rxPackets()
            if (rx > 0 && lastRx == 0L) { lastRx = rx; changed = true }
            if (changed) pushVideo()
        }

        fun pushVideo() {
            if (silent) return
            val (w, h) = remoteSize()
            if (w > 0) lastW = w
            if (h > 0) lastH = h
            val e = Ev(); e["type"] = "video"; e["call"] = id; e["active"] = videoActive; e["cam"] = camOn
            e["w"] = lastW; e["h"] = lastH; e["rx"] = lastRx; e["ask"] = videoAsk
            push(e)
            CallService.refresh(app)
        }
        private var tone: ToneGenerator? = null
        private var ringback: ToneGenerator? = null

        /** The PBX only says "ringing" and sends no sound: the phone makes the ringback tone itself. */
        private fun startRingback() {
            if (ringback != null) return
            try {
                val ci = info
                val m = ci.media
                for (k in 0 until m.size)
                    if (m[k].type == pjmedia_type.PJMEDIA_TYPE_AUDIO && m[k].status == pjsua_call_media_status.PJSUA_CALL_MEDIA_ACTIVE) return
                val mgr = Endpoint.instance().audDevManager()
                val g = ToneGenerator(); g.createToneGenerator()
                val d = ToneDesc(); d.freq1 = 440; d.freq2 = 480; d.on_msec = 2000; d.off_msec = 4000; d.volume = 0
                val v = ToneDescVector(); v.add(d)
                g.play(v, true)
                g.startTransmit(mgr.playbackDevMedia)
                ringback = g
            } catch (_: Throwable) { ringback = null }
        }
        private fun stopRingback() {
            val g = ringback ?: return
            freeTone(g)
            ringback = null
        }

        override fun onCallState(prm: OnCallStateParam) {
            val ci = info
            incomingPending = ci.role == org.pjsip.pjsua2.pjsip_role_e.PJSIP_ROLE_UAS &&
                (ci.state == pjsip_inv_state.PJSIP_INV_STATE_INCOMING || ci.state == pjsip_inv_state.PJSIP_INV_STATE_EARLY)
            if (ci.state == pjsip_inv_state.PJSIP_INV_STATE_EARLY && ci.role == org.pjsip.pjsua2.pjsip_role_e.PJSIP_ROLE_UAC) startRingback()
            if (ci.state == pjsip_inv_state.PJSIP_INV_STATE_CONFIRMED || ci.state == pjsip_inv_state.PJSIP_INV_STATE_DISCONNECTED) stopRingback()
            val st = when (ci.state) {
                pjsip_inv_state.PJSIP_INV_STATE_CALLING -> "dialing"
                pjsip_inv_state.PJSIP_INV_STATE_EARLY -> "ringing"
                pjsip_inv_state.PJSIP_INV_STATE_CONFIRMED -> "active"
                pjsip_inv_state.PJSIP_INV_STATE_DISCONNECTED -> "ended"
                else -> return
            }
            if (ci.state == pjsip_inv_state.PJSIP_INV_STATE_DISCONNECTED) endedSent = true
            if (!silent) {
                val e = Ev(); e["type"] = "call"; e["call"] = ci.id; e["state"] = st
                e["code"] = ci.lastStatusCode; e["reason"] = ci.lastReason
                push(e)
            }
            if (ci.state == pjsip_inv_state.PJSIP_INV_STATE_DISCONNECTED) {
                try { dropVideo() } catch (_: Throwable) {}
                freeTone(tone); tone = null
                for (peer in confPeers.toList()) calls[peer]?.confPeers?.remove(ci.id)
                confPeers.clear()
                markDead(ci.id)
            }
            onCallStateChanged()
        }

        /** A re-INVITE with a video line: accept it (receive first), so that "Add video" from the other side can work at all. */
        override fun onCallRxOffer(prm: OnCallRxOfferParam) {
            try {
                val sdp = prm.offer.wholeSdp
                val hasVideoLine = Regex("(?m)^m=video").containsMatchIn(sdp)
                val wantsVideo = Regex("(?m)^m=video\\s+[1-9]").containsMatchIn(sdp)
                // The engine prepares as many media lines as the call setting says, and the answer has one line per line of the
                // offer (a refused or removed video line included): if the two disagree the engine aborts. Keep them equal.
                if (hasVideoLine) {
                    prm.opt.audioCount = 1L
                    prm.opt.videoCount = 1L
                }
                if (wantsVideo && !videoOff && !videoActive) videoAsk = true
            } catch (_: Throwable) {}
        }

        override fun onCallMediaState(prm: OnCallMediaStateParam) {
            wireAudio()
            try { updateVideo(); attachVideo() } catch (_: Throwable) {}
            try {
                val ci = info
                var held = false
                val m = ci.media
                for (k in 0 until m.size)
                    if (m[k].type == pjmedia_type.PJMEDIA_TYPE_AUDIO && m[k].status == pjsua_call_media_status.PJSUA_CALL_MEDIA_REMOTE_HOLD) held = true
                if (held != remoteHeld && !silent) {
                    remoteHeld = held
                    val e = Ev(); e["type"] = "call"; e["call"] = ci.id
                    e["state"] = if (held) "remote_hold" else "remote_resume"; e["code"] = 0; e["reason"] = ""
                    push(e)
                }
            } catch (_: Throwable) {}
        }

        override fun onDtmfDigit(prm: OnDtmfDigitParam) {
            val e = Ev(); e["type"] = "dtmf"; e["call"] = id; e["digit"] = prm.digit
            push(e)
        }

        fun wireAudio() {
            try {
                val ci = info
                try { applyAudioDevices() } catch (_: Throwable) {}
                val mgr = Endpoint.instance().audDevManager()
                val m = ci.media
                for (k in 0 until m.size) {
                    if (m[k].type != pjmedia_type.PJMEDIA_TYPE_AUDIO) continue
                    if (m[k].status != pjsua_call_media_status.PJSUA_CALL_MEDIA_ACTIVE) continue
                    stopRingback()
                    val am: AudioMedia = getAudioMedia(k)
                    am.startTransmit(mgr.playbackDevMedia)
                    if (muted) { try { mgr.captureDevMedia.stopTransmit(am) } catch (_: Throwable) {} }
                    else mgr.captureDevMedia.startTransmit(am)
                }
                for (peer in confPeers.toList()) {
                    val o = calls[peer] ?: continue
                    try {
                        val mine = getAudioMedia(-1); val theirs = o.getAudioMedia(-1)
                        mine.startTransmit(theirs); theirs.startTransmit(mine)
                    } catch (_: Throwable) {}              // the other leg has no active audio yet
                }
            } catch (_: Throwable) {}
        }

        fun setMute(on: Boolean) { muted = on; wireAudio() }

        fun sendDtmfDigits(digits: String, mode: String) {
            if (mode == "inband") {
                val am = getAudioMedia(-1)
                freeTone(tone); tone = null
                val g = ToneGenerator(); g.createToneGenerator()
                val v = ToneDigitVector()
                for (c in digits) {
                    val d = ToneDigit(); d.digit = c; d.on_msec = 120; d.off_msec = 80; d.volume = 0
                    v.add(d)
                }
                g.playDigits(v)
                g.startTransmit(am)
                tone = g
                return
            }
            val p = CallSendDtmfParam()
            p.method = if (mode == "info") org.pjsip.pjsua2.pjsua_dtmf_method.PJSUA_DTMF_METHOD_SIP_INFO
                       else org.pjsip.pjsua2.pjsua_dtmf_method.PJSUA_DTMF_METHOD_RFC2833
            p.digits = digits
            sendDtmf(p)
        }
    }
}
