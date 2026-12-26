package com.murmur.app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.util.Log

class MurmurForegroundService : Service() {
    companion object {
        // Database IDs are positive. Keep this separate from all reminder notifications.
        private const val NOTIFICATION_ID = -1
        const val CHANNEL_ID = "murmur_mic_channel"
        private const val STOP = "com.murmur.app.STOP"
        private const val RATE = 16000
        private const val CHUNK = 6400 // 200 ms, mono PCM16

        var isRunning = false
            private set

        fun start(context: Context, model: String) {
            context.startForegroundService(Intent(context, MurmurForegroundService::class.java)
                .putExtra("model", model))
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, MurmurForegroundService::class.java))
        }
    }

    private val main = Handler(Looper.getMainLooper())
    private var recorder: AudioRecord? = null
    private var worker: Thread? = null
    @Volatile private var capturing = false

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == STOP || AudioCaptureChannel.sink == null) {
            stopCapture()
            AudioCaptureChannel.stopped()
            stopSelf()
            return START_NOT_STICKY
        }
        try {
            val notification = listeningNotification()
            if (Build.VERSION.SDK_INT >= 30) {
                startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE)
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
            if (!capturing) {
                startCapture()
                ListeningBattery.start(this, intent?.getStringExtra("model") ?: "Whisper")
            }
            AudioCaptureChannel.started()
        } catch (error: RuntimeException) {
            Log.e("Murmur", "Microphone startup failed", error)
            stopCapture()
            AudioCaptureChannel.failed("Cannot open the microphone. Check permissions and try again.")
            stopSelf()
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        stopCapture()
        super.onDestroy()
    }

    private fun startCapture() {
        val mono = AudioFormat.CHANNEL_IN_MONO
        val pcm = AudioFormat.ENCODING_PCM_16BIT
        val minSize = AudioRecord.getMinBufferSize(RATE, mono, pcm)
        check(minSize > 0)
        val record = AudioRecord(MediaRecorder.AudioSource.MIC, RATE, mono, pcm, maxOf(minSize, CHUNK * 2))
        recorder = record
        check(record.state == AudioRecord.STATE_INITIALIZED)
        record.startRecording()
        check(record.recordingState == AudioRecord.RECORDSTATE_RECORDING)
        capturing = true
        isRunning = true
        worker = Thread({
            val buffer = ByteArray(CHUNK)
            try {
                while (capturing) {
                    val count = record.read(buffer, 0, CHUNK)
                    check(count > 0)
                    val bytes = buffer.copyOf(count)
                    main.post {
                        if (capturing) AudioCaptureChannel.sink?.success(bytes)
                    }
                }
            } catch (error: RuntimeException) {
                main.post {
                    if (capturing) {
                        stopCapture()
                        AudioCaptureChannel.failed("Microphone disconnected. Try starting again.")
                        stopSelf()
                    }
                }
            }
        }, "murmur-audio").also { it.start() }
    }

    private fun stopCapture() {
        capturing = false
        isRunning = false
        val record = recorder ?: return
        recorder = null
        ListeningBattery.stop(this)
        try {
            if (record.recordingState == AudioRecord.RECORDSTATE_RECORDING) record.stop()
            worker?.join(1000)
        } catch (error: Exception) {
            Log.w("Murmur", "Microphone shutdown interrupted", error)
        } finally {
            record.release()
            worker = null
            main.removeCallbacksAndMessages(null)
        }
    }

    private fun listeningNotification(): Notification {
        val channel = NotificationChannel(CHANNEL_ID, "Murmur listening", NotificationManager.IMPORTANCE_LOW)
        channel.setShowBadge(false)
        getSystemService(NotificationManager::class.java).createNotificationChannel(channel)
        val open = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP), PendingIntent.FLAG_IMMUTABLE)
        val stop = PendingIntent.getService(this, 1, Intent(this, MurmurForegroundService::class.java)
            .setAction(STOP), PendingIntent.FLAG_IMMUTABLE)
        return Notification.Builder(this, CHANNEL_ID)
            .setContentTitle("Murmur is listening")
            .setContentText("Processing speech on this device")
            .setSmallIcon(R.drawable.ic_notification)
            .setContentIntent(open)
            .setOngoing(true)
            .addAction(Notification.Action.Builder(null, "Stop listening", stop).build())
            .build()
    }
}
