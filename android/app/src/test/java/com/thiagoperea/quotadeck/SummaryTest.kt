package com.thiagoperea.quotadeck

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import java.time.Instant

class SummaryTest {
    private val now = Instant.parse("2026-12-22T12:00:00Z")

    private fun window(label: String, used: Double, reset: String?) =
        Window(label, null, "session", used, reset?.let(Instant::parse))

    private fun summary(vararg windows: Window) = summarize(
        Snapshot(now, listOf(Provider("claude", false, null, windows.toList()))),
        now,
    ).single().window

    @Test
    fun picksTheTightestWindowStillRunning() {
        val result = summary(
            window("vencida", 99.0, "2026-12-22T11:00:00Z"),
            window("5 horas", 10.0, "2026-12-22T13:00:00Z"),
            window("semanal", 40.0, null),
        )
        assertEquals("semanal", result?.label)
    }

    @Test
    fun badgeFollowsTheWorstRunningWindowAndTheError() {
        fun of(used: Double, code: String? = null) =
            status(Provider("claude", false, code, listOf(window("5 horas", used, null))), now)
        assertEquals(Status.OK, of(79.9))
        assertEquals(Status.WARNING, of(80.0))
        assertEquals(Status.CRITICAL, of(97.0))
        assertEquals(Status.LIMITED, of(100.0))
        assertEquals(Status.LOGIN, of(10.0, "AUTH_EXPIRED"))
        assertEquals(Status.ERROR, of(10.0, "NETWORK"))
    }

    @Test
    fun remainingNeverRoundsUp() {
        assertEquals("65,4%", remaining(34.6, 1))
        assertEquals("65%", remaining(34.6, 0))
        assertEquals("0%", remaining(99.95, 0))
        assertEquals("100%", remaining(0.0, 1))
    }

    @Test
    fun hasNoWindowWhenEverythingExpired() {
        assertNull(summary(window("vencida", 99.0, "2026-12-22T11:00:00Z")))
    }
}
