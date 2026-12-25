package com.murmur.app

import java.util.Calendar

// ACTION_SET_ALARM accepts a clock time only. Supplying weekdays would repeat
// an alarm. A different date or relative seconds must stay in Murmur.
internal fun isNextOccurrence(target: Long, now: Long): Boolean {
    if (target <= now) return false
    val date = Calendar.getInstance().apply { timeInMillis = target }
    val next = Calendar.getInstance().apply {
        timeInMillis = now
        set(Calendar.HOUR_OF_DAY, date.get(Calendar.HOUR_OF_DAY))
        set(Calendar.MINUTE, date.get(Calendar.MINUTE))
        set(Calendar.SECOND, 0)
        set(Calendar.MILLISECOND, 0)
        if (timeInMillis <= now) add(Calendar.DAY_OF_MONTH, 1)
    }
    return target == next.timeInMillis
}
