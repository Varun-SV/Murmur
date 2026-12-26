package com.murmur.app

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.BatteryManager
import android.os.SystemClock
import android.util.Log

/** Main thread only. Receive battery changes only while the mic service runs.
 * No timer, wake lock, audio, transcript or per-app power estimate. */
internal object ListeningBattery {
    private const val STORE = "listening_battery"
    private val filter = IntentFilter(Intent.ACTION_BATTERY_CHANGED)
    private var active = false
    private var model = ""
    private var started = 0L
    private var first = -1
    private var last = -1
    private var powered = false
    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (active) read(intent)
        }
    }

    private fun read(intent: Intent?) {
        if (intent == null) return
        val level = intent.getIntExtra(BatteryManager.EXTRA_LEVEL, -1)
        val scale = intent.getIntExtra(BatteryManager.EXTRA_SCALE, -1)
        last = if (scale > 0 && level in 0..scale) (100 * level + scale / 2) / scale else -1
        // A plugged-in but full battery also invalidates a discharge test.
        if (intent.getIntExtra(BatteryManager.EXTRA_PLUGGED, -1) != 0) powered = true
    }

    fun start(context: Context, name: String) {
        if (active) return
        started = SystemClock.elapsedRealtime()
        model = name
        powered = false
        last = -1
        try {
            read(context.applicationContext.registerReceiver(receiver, filter))
            first = last
            active = true
        } catch (e: RuntimeException) {
            Log.w("Murmur", "Battery monitoring unavailable", e)
        }
    }

    fun stop(context: Context) {
        if (!active) return
        active = false
        try {
            context.applicationContext.unregisterReceiver(receiver)
            read(context.registerReceiver(null, filter))
            context.getSharedPreferences(STORE, Context.MODE_PRIVATE).edit()
                .putString("model", model)
                .putLong("elapsed", SystemClock.elapsedRealtime() - started)
                .putInt("start", first).putInt("end", last)
                .putBoolean("powered", powered).apply()
        } catch (e: RuntimeException) {
            Log.w("Murmur", "Battery summary unavailable", e)
        }
    }

    fun summary(context: Context): Map<String, Any>? {
        if (active) return mapOf(
            "active" to true, "model" to model,
            "elapsed" to SystemClock.elapsedRealtime() - started,
            "start" to first, "end" to last, "powered" to powered
        )
        val previous = context.getSharedPreferences(STORE, Context.MODE_PRIVATE)
        if (!previous.contains("elapsed")) return null
        return mapOf(
            "active" to false, "model" to previous.getString("model", "").orEmpty(),
            "elapsed" to previous.getLong("elapsed", 0),
            "start" to previous.getInt("start", -1), "end" to previous.getInt("end", -1),
            "powered" to previous.getBoolean("powered", true)
        )
    }
}
