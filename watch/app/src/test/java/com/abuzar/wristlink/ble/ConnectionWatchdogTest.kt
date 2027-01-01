package com.abuzar.wristlink.ble

import com.abuzar.wristlink.ble.ConnectionStateMachine.State
import org.junit.Assert.assertEquals
import org.junit.Test

class ConnectionWatchdogTest {

    /** "Connecting…" once stayed on a real watch for five hours. Waiting for the phone may take that long; these may not. */
    @Test
    fun `only the states that should be passing can be stuck`() {
        val stuck = State.entries.filter { ConnectionStateMachine.isStuck(it, ConnectionStateMachine.STUCK_MS) }
        assertEquals(listOf(State.CONNECTING, State.CONNECTED, State.DISCONNECTED, State.RECONNECTING), stuck)
    }

    @Test
    fun `not before two minutes`() {
        assertEquals(false, ConnectionStateMachine.isStuck(State.CONNECTING, ConnectionStateMachine.STUCK_MS - 1))
        assertEquals(true, ConnectionStateMachine.isStuck(State.CONNECTED, 5 * 60 * 60_000L))
    }
}
