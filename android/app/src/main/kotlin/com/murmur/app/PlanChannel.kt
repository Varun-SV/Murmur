package com.murmur.app

import android.Manifest
import android.app.AlarmManager
import android.app.NotificationManager
import android.content.ContentValues
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.AlarmClock
import android.provider.CalendarContract.Calendars
import android.provider.CalendarContract.Events
import android.provider.Settings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.util.Calendar
import java.util.TimeZone
import java.util.concurrent.Executors

/** The only data exported on opt-in is a confirmed task title and its time. */
class PlanChannel(private val activity: MainActivity, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "com.murmur.plans")
    private val executor = Executors.newSingleThreadExecutor()
    private val permissions = arrayOf(Manifest.permission.READ_CALENDAR, Manifest.permission.WRITE_CALENDAR)
    private var waiting: MethodChannel.Result? = null
    private fun allowed() = permissions.all {
        activity.checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED
    }
    private fun foreground() = activity.hasWindowFocus() && !activity.isFinishing

    init {
        channel.setMethodCallHandler { call, result ->
            val title = call.argument<String>("title")
            val whenMs = call.argument<Number>("when")?.toLong()
            try {
                when (call.method) {
                    "calendars" -> when {
                        waiting != null -> result.error("BUSY", "Permission request in progress.", null)
                        allowed() -> list(result)
                        else -> {
                            waiting = result
                            activity.requestPermissions(permissions, 82)
                        }
                    }
                    "event" -> {
                        val id = call.argument<Number>("calendar")?.toLong()
                        val name = call.argument<String>("name")
                        if (!allowed() || id == null || title.isNullOrBlank() ||
                            whenMs == null || whenMs <= System.currentTimeMillis()) {
                            result.success(false)
                        } else {
                            executor.execute {
                                val saved = runCatching {
                                    if (writable().none { it["id"] == id && it["name"] == name }) return@runCatching false
                                    val row = ContentValues().apply {
                                        put(Events.CALENDAR_ID, id)
                                        put(Events.TITLE, title)
                                        put(Events.DTSTART, whenMs)
                                        put(Events.DTEND, whenMs + 30L * 60 * 1000)
                                        put(Events.EVENT_TIMEZONE, TimeZone.getDefault().id)
                                    }
                                    activity.contentResolver.insert(Events.CONTENT_URI, row) != null
                                }.getOrDefault(false)
                                result.success(saved)
                            }
                        }
                    }
                    "clock" -> {
                        if (whenMs == null || title.isNullOrBlank() || !foreground() ||
                            !isNextOccurrence(whenMs, System.currentTimeMillis())) {
                            result.success(false)
                        } else {
                            val date = Calendar.getInstance().apply { timeInMillis = whenMs }
                            activity.startActivity(Intent(AlarmClock.ACTION_SET_ALARM).apply {
                                putExtra(AlarmClock.EXTRA_HOUR, date.get(Calendar.HOUR_OF_DAY))
                                putExtra(AlarmClock.EXTRA_MINUTES, date.get(Calendar.MINUTE))
                                putExtra(AlarmClock.EXTRA_MESSAGE, title)
                                putExtra(AlarmClock.EXTRA_SKIP_UI, true)
                            })
                            result.success(true)
                        }
                    }
                    "status" -> {
                        val exact = Build.VERSION.SDK_INT < 31 ||
                            activity.getSystemService(AlarmManager::class.java).canScheduleExactAlarms()
                        val manager = activity.getSystemService(NotificationManager::class.java)
                        val alerts = manager.areNotificationsEnabled() &&
                            listOf("murmur_reminders","murmur_alarms").none {
                                manager.getNotificationChannel(it)?.importance == NotificationManager.IMPORTANCE_NONE
                            }
                        result.success(mapOf("exact" to exact, "alerts" to alerts))
                    }
                    "exactSettings" -> {
                        if (Build.VERSION.SDK_INT >= 31) {
                            activity.startActivity(Intent(Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM,
                                Uri.parse("package:" + activity.packageName)))
                        }
                        result.success(true)
                    }
                    "notificationSettings" -> {
                        activity.startActivity(Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                            .putExtra(Settings.EXTRA_APP_PACKAGE, activity.packageName))
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            } catch (_: Exception) {
                result.error("UNAVAILABLE", "Android could not complete this action.", null)
            }
        }
    }

    fun onPermission() {
        val result = waiting ?: return
        waiting = null
        if (allowed()) list(result) else result.error("DENIED", "Allow calendar access to choose a calendar.", null)
    }

    private fun list(result: MethodChannel.Result) {
        executor.execute {
            try { result.success(writable()) }
            catch (_: Exception) { result.error("READ", "Unable to list calendars.", null) }
        }
    }

    // Query calendar metadata only. No event or attendee reads.
    private fun writable(): List<Map<String,Any>> {
        val items = mutableListOf<Map<String,Any>>()
        val fields = arrayOf(Calendars._ID, Calendars.CALENDAR_DISPLAY_NAME, Calendars.ACCOUNT_NAME)
        activity.contentResolver.query(Calendars.CONTENT_URI, fields,
            "${Calendars.CALENDAR_ACCESS_LEVEL} >= ? AND ${Calendars.VISIBLE} = 1 AND ${Calendars.SYNC_EVENTS} = 1",
            arrayOf(Calendars.CAL_ACCESS_CONTRIBUTOR.toString()), null)?.use { cursor ->
            while (cursor.moveToNext()) {
                items.add(mapOf("id" to cursor.getLong(0),
                    "name" to listOf(cursor.getString(1),cursor.getString(2)).filterNotNull().distinct().joinToString(" · ")))
            }
        }
        return items
    }

    fun detach() {
        channel.setMethodCallHandler(null)
        waiting = null
        executor.shutdown()
    }
}
