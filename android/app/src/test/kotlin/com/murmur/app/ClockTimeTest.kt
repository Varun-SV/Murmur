package com.murmur.app

import java.util.Calendar
import org.junit.Assert.*
import org.junit.Test

class ClockTimeTest {
    @Test fun clockIntentCannotExpressDatesOrSeconds() {
        val now = Calendar.getInstance().apply { clear(); set(2026, 4, 20, 14, 0) }.timeInMillis
        val hour = 3600000L
        assertTrue(isNextOccurrence(now + hour, now))
        assertTrue(isNextOccurrence(now + 19 * hour, now))
        assertFalse(isNextOccurrence(now + 25 * hour, now))
        assertFalse(isNextOccurrence(now - hour, now))
        assertFalse(isNextOccurrence(now + hour + 15000, now))
    }
}
