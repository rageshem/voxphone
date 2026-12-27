package com.pulse.voxphone_sip

import android.app.Activity
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Android side of the "voxphone/sip" channel used by lib/sip/sip_engine.dart (NativeSipEngine).
 * The engine itself is SipCore (PJSIP / pjsua2); this class only translates channel calls.
 * Every call into PJSIP runs on SipCore's worker thread; results go back on the main thread.
 */
class VoxphoneSipPlugin : FlutterPlugin, MethodChannel.MethodCallHandler, ActivityAware {
    private lateinit var channel: MethodChannel
    private val main = Handler(Looper.getMainLooper())

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        SipCore.app = binding.applicationContext
        Notifier.ensureChannels(binding.applicationContext)
        SipCore.flutterAttached = true
        CrashReport.capture(binding.applicationContext)
        binding.platformViewRegistry.registerViewFactory("voxphone/video", VideoViewFactory())
        channel = MethodChannel(binding.binaryMessenger, "voxphone/sip")
        channel.setMethodCallHandler(this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
        SipCore.flutterAttached = false
        SipCore.worker.execute { SipCore.onScreenGone() }
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) { PermissionAsker.activity = binding.activity; PermissionAsker.applyAwake() }
    override fun onDetachedFromActivityForConfigChanges() { PermissionAsker.activity = null }
    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) { PermissionAsker.activity = binding.activity; PermissionAsker.applyAwake() }
    override fun onDetachedFromActivity() { PermissionAsker.activity = null }

    private fun run(result: MethodChannel.Result, block: () -> Any?) {
        SipCore.worker.execute {
            try {
                val v = SipCore.onWorker(block)
                main.post { result.success(v) }
            } catch (t: Throwable) {
                // Messages are ours or PJSIP's; they never contain passwords.
                main.post { result.error("sip_error", t.message ?: t.javaClass.simpleName, null) }
            }
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val a = (call.arguments as? Map<*, *>) ?: emptyMap<Any, Any>()
        when (call.method) {
            "init" -> run(result) { SipCore.init(a); PermissionAsker.ask(); null }
            // The engine belongs to the process, not to the screen: closing the screen must not drop registrations.
            "shutdown" -> run(result) { SipCore.dialTone(false); null }
            "poll" -> result.success(SipCore.poll())
            "addAccount" -> run(result) { SipCore.addAccount(a) }
            "removeAccount" -> run(result) { SipCore.removeAccount(SipCore.i(a["id"])); null }
            "setRegistration" -> run(result) { SipCore.setRegistration(SipCore.i(a["id"]), SipCore.b(a["on"])); null }
            "makeCall" -> run(result) { SipCore.makeCall(SipCore.i(a["acc"]), SipCore.s(a["uri"]), SipCore.b(a["video"])) }
            "answer" -> run(result) { SipCore.answer(SipCore.i(a["call"]), SipCore.b(a["video"])); null }
            "setVideoQuality" -> run(result) { SipCore.setVideoQuality(SipCore.i(a["level"], 1)); null }
            "setCamera" -> run(result) { SipCore.setCamera(SipCore.i(a["call"]), SipCore.b(a["on"])); null }
            "switchCamera" -> run(result) { SipCore.switchCamera(SipCore.i(a["call"])); null }
            "addVideo" -> run(result) { SipCore.addVideo(SipCore.i(a["call"]), SipCore.b(a["on"])); null }
            "hangup" -> run(result) { SipCore.hangup(SipCore.i(a["call"]), SipCore.i(a["code"], 603)); null }
            "hold" -> run(result) { SipCore.hold(SipCore.i(a["call"]), SipCore.b(a["on"])); null }
            "mute" -> run(result) { SipCore.mute(SipCore.i(a["call"]), SipCore.b(a["on"])); null }
            "dtmf" -> run(result) { SipCore.dtmf(SipCore.i(a["call"]), SipCore.s(a["digits"]), SipCore.s(a["mode"])); null }
            "transfer" -> run(result) { SipCore.transfer(SipCore.i(a["call"]), SipCore.s(a["uri"])); null }
            "attendedTransfer" -> run(result) { SipCore.attendedTransfer(SipCore.i(a["call"]), SipCore.i(a["other"])); null }
            "conference" -> run(result) { SipCore.conference(SipCore.i(a["a"]), SipCore.i(a["b"]), SipCore.b(a["on"])); null }
            "codecs" -> run(result) { SipCore.codecs() }
            "setCodecPriority" -> run(result) { SipCore.setCodec(SipCore.s(a["id"]), SipCore.i(a["priority"])); null }
            "audioDevices" -> run(result) { SipCore.audioDevices() }
            "setAudioDevices" -> run(result) { SipCore.setAudioDevices(SipCore.i(a["input"], -1), SipCore.i(a["output"], -1)); null }
            "refreshAudioDevices" -> run(result) { null }
            "audioStatus" -> run(result) { SipCore.audioStatus() }
            "powerGet" -> result.success(mapOf("fast" to Power.fastWifi(SipCore.app), "saver" to Power.saver(SipCore.app),
                "schedOn" to Power.schedOn(SipCore.app), "schedStart" to Power.schedStart(SipCore.app), "schedEnd" to Power.schedEnd(SipCore.app), "schedDays" to Power.schedDays(SipCore.app)))
            "powerSet" -> {
                Power.set(SipCore.app, SipCore.b(a["fast"], false), SipCore.b(a["saver"], true))
                if (a.containsKey("schedOn")) Power.setSchedule(SipCore.app, SipCore.b(a["schedOn"], false), SipCore.i(a["schedStart"]), SipCore.i(a["schedEnd"]), SipCore.i(a["schedDays"]))
                Power.arm(SipCore.app); CallService.refresh(SipCore.app); CallService.reapply(); result.success(null)
            }
            "pushState" -> result.success(mapOf("available" to Push.available(SipCore.app), "enabled" to Push.enabled(SipCore.app), "token" to (Push.token(SipCore.app).isNotEmpty())))
            "pushSet" -> { Push.set(SipCore.app, SipCore.b(a["on"], false)); result.success(null) }
            "traceGet" -> result.success(mapOf("on" to SipTrace.enabled(SipCore.app), "text" to SipTrace.tail(SipCore.app, 60000)))
            "traceSet" -> { SipTrace.set(SipCore.app, SipCore.b(a["on"], false)); result.success(null) }
            "traceClear" -> { SipTrace.clear(SipCore.app); result.success(null) }
            "keepAwake" -> { PermissionAsker.keepAwake(SipCore.b(a["on"], false)); result.success(null) }
            "crashReport" -> { result.success(CrashReport.read(SipCore.app)) }
            "clearCrashReport" -> { CrashReport.clear(SipCore.app); result.success(null) }
            "setDnd" -> { SipCore.dnd = SipCore.b(a["on"]); result.success(null) }
            "ringStart" -> if (SipCore.isRinging() && SipCore.hasIncoming()) result.success(null) else { SipCore.ringStart(SipCore.s(a["path"])); SipCore.ringPreview = SipCore.callCount() == 0; SipCore.ringPreviewAt = System.currentTimeMillis(); result.success(null) }
            "ringStop" -> { SipCore.ringStop(); Notifier.cancelIncoming(SipCore.app); result.success(null) }
            "keyTone" -> run(result) { SipCore.keyTone(SipCore.s(a["digit"])); null }
            "dialTone" -> run(result) { SipCore.dialTone(SipCore.b(a["on"])); null }
            "setSpeaker" -> run(result) { SipCore.setSpeaker(SipCore.b(a["on"])); null }
            "backgroundStatus" -> result.success(PermissionAsker.status())
            "setRingPath" -> { SipCore.ringPath = SipCore.s(a["path"]); result.success(null) }
            "appDir" -> result.success(SipCore.app.filesDir.absolutePath)
            "batteryExempt" -> result.success(PermissionAsker.batteryExemption())
            "notificationSettings" -> result.success(PermissionAsker.openNotificationSettings())
            else -> result.notImplemented()
        }
    }
}

/** Asks for the microphone (and, on Android 13+, notification) permission; the screen must be alive for the dialog. */
object PermissionAsker {
    @Volatile var activity: Activity? = null

    fun ask() {
        android.os.Handler(Looper.getMainLooper()).post { askNow() }     // the dialog must be started on the main thread
    }

    /** Keeps the screen from locking while a video call is shown (the flag is only on the app's own window). */
    @Volatile private var wantAwake = false

    fun keepAwake(on: Boolean) {
        wantAwake = on
        applyAwake()
    }

    /** Also called when the screen (activity) is attached again, because the flag belongs to the window and is lost with it. */
    fun applyAwake() {
        android.os.Handler(Looper.getMainLooper()).post {
            val w = activity?.window
            if (w == null) { SipTrace.note(SipCore.app, "keep-awake: no window to set it on (wanted=$wantAwake)"); return@post }
            if (wantAwake) w.addFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            else w.clearFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        }
    }

    fun askCamera() {
        android.os.Handler(Looper.getMainLooper()).post {
            val act = activity ?: return@post
            androidx.core.app.ActivityCompat.requestPermissions(act, arrayOf(android.Manifest.permission.CAMERA), 4712)
        }
    }

    /** What the phone still has to allow so that calls ring while the app is closed or the screen is off. */
    fun status(): Map<String, Boolean> {
        val ctx = SipCore.app
        val pm = ctx.getSystemService(android.content.Context.POWER_SERVICE) as android.os.PowerManager
        return mapOf(
            "notifications" to androidx.core.app.NotificationManagerCompat.from(ctx).areNotificationsEnabled(),
            "battery" to pm.isIgnoringBatteryOptimizations(ctx.packageName),
            "microphone" to (androidx.core.content.ContextCompat.checkSelfPermission(ctx, android.Manifest.permission.RECORD_AUDIO) ==
                android.content.pm.PackageManager.PERMISSION_GRANTED),
        )
    }

    /** Asks Android to exempt the app from battery optimisation (the system shows its own confirmation). */
    fun batteryExemption(): String {
        val act = activity ?: return "no_screen"
        val pm = act.getSystemService(android.content.Context.POWER_SERVICE) as android.os.PowerManager
        if (pm.isIgnoringBatteryOptimizations(act.packageName)) return "granted"
        return try {
            act.startActivity(android.content.Intent(android.provider.Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                android.net.Uri.parse("package:" + act.packageName)))
            "asked"
        } catch (_: Throwable) {
            try { act.startActivity(android.content.Intent(android.provider.Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)); "list" }
            catch (_: Throwable) { "error" }
        }
    }

    fun openNotificationSettings(): Boolean {
        val act = activity ?: return false
        return try {
            act.startActivity(android.content.Intent(android.provider.Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                .putExtra(android.provider.Settings.EXTRA_APP_PACKAGE, act.packageName))
            true
        } catch (_: Throwable) { false }
    }

    private fun askNow() {
        val act = activity ?: return
        val need = ArrayList<String>()
        if (androidx.core.content.ContextCompat.checkSelfPermission(act, android.Manifest.permission.RECORD_AUDIO) !=
            android.content.pm.PackageManager.PERMISSION_GRANTED) need.add(android.Manifest.permission.RECORD_AUDIO)
        if (android.os.Build.VERSION.SDK_INT >= 33 &&
            androidx.core.content.ContextCompat.checkSelfPermission(act, android.Manifest.permission.POST_NOTIFICATIONS) !=
            android.content.pm.PackageManager.PERMISSION_GRANTED) need.add(android.Manifest.permission.POST_NOTIFICATIONS)
        if (need.isNotEmpty()) androidx.core.app.ActivityCompat.requestPermissions(act, need.toTypedArray(), 4711)
    }
}
