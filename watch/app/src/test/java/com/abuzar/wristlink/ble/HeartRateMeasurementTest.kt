package com.abuzar.wristlink.ble

import org.junit.Assert.assertArrayEquals
import org.junit.Test

class HeartRateMeasurementTest {

    private fun bytes(vararg values: Int) = ByteArray(values.size) { values[it].toByte() }

    /** As the Bluetooth Heart Rate service lays it out: what follows, then the beats a minute. */
    @Test
    fun aHeartRateIsOneByteAfterItsFlags() {
        assertArrayEquals(bytes(0x06, 146), heartRateMeasurement(146))
        assertArrayEquals(bytes(0x06, 255), heartRateMeasurement(255))
        assertArrayEquals(bytes(0x06, 0), heartRateMeasurement(-4))
    }

    @Test
    fun oneThatDoesNotFitAByteSaysSoAndTakesTwo() {
        assertArrayEquals(bytes(0x07, 0x2C, 0x01), heartRateMeasurement(300))
    }
}
