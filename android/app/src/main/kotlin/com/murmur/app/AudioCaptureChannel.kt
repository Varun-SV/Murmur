package com.murmur.app

import android.app.NotificationManager
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

class AudioCaptureChannel(private val activity: MainActivity) : EventChannel.StreamHandler {
    private var model = "Whisper"
    companion object {
        private const val METHOD_CHANNEL = "com.murmur.audio/capture"
        private const val EVENT_CHANNEL = "com.murmur.audio/pcm_stream"

        // Accessed only from the platform thread. The service never owns an Activity.
        var sink: EventChannel.EventSink? = null
            private set
        private var starting: MethodChannel.Result? = null

        fun started() {
            starting?.success("ok")
            starting = null
        }

        fun failed(message: String) {
            val pending = starting
            starting = null
            if (pending != null) pending.error("MIC", message, null)
            else sink?.error("MIC", message, null)
        }

        fun stopped() {
            starting?.error("MIC", "Listening stopped.", null)
            starting = null
            sink?.endOfStream()
            sink = null
        }
    }

    fun register(engine: FlutterEngine) {
        val messenger = engine.dartExecutor.binaryMessenger
        MethodChannel(messenger, METHOD_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> {
                    model = call.arguments as? String ?: "Whisper"
                    activity.startListening(result)
                }
                "battery" -> result.success(ListeningBattery.summary(activity))
                "stop" -> {
                    MurmurForegroundService.stop(activity)
                    result.success("ok")
                }
                "status" -> result.success(if (MurmurForegroundService.isRunning) "recording" else "idle")
                else -> result.notImplemented()
            }
        }
        EventChannel(messenger, EVENT_CHANNEL).setStreamHandler(this)
    }

    fun start(result: MethodChannel.Result) {
        val notifications = activity.getSystemService(NotificationManager::class.java)
        if (!notifications.areNotificationsEnabled() ||
            notifications.getNotificationChannel(MurmurForegroundService.CHANNEL_ID)?.importance == NotificationManager.IMPORTANCE_NONE) {
            result.error("DENIED", "Enable Murmur’s listening notification in Android settings.", null)
            return
        }
        if (sink == null || starting != null) {
            result.error("MIC", "Audio stream is not ready. Try again.", null)
            return
        }
        starting = result
        try {
            MurmurForegroundService.start(activity, model)
        } catch (error: RuntimeException) {
            failed("Open Murmur and allow microphone access to start listening.")
        }
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        sink = events
    }

    override fun onCancel(arguments: Any?) {
        detach()
    }

    fun detach() {
        sink = null
        stopped()
        MurmurForegroundService.stop(activity)
    }
}
