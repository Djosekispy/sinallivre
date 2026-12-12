package com.example.remote

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36])
class RemoteControlCommandTest {

    @Test
    fun `parseJsonLine parses tap and clamps out-of-range coordinates`() {
        val cmd = RemoteControlCommand.parseJsonLine("""{"cmd":"tap","x":0.42,"y":1.35}""")
        assertTrue(cmd is RemoteControlCommand.Tap)
        val tap = cmd as RemoteControlCommand.Tap
        assertEquals(0.42f, tap.xNorm, 0.001f)
        assertEquals(1.0f, tap.yNorm, 0.001f)
    }

    @Test
    fun `parseJsonLine parses swipe with duration bounds`() {
        val cmd = RemoteControlCommand.parseJsonLine(
            """{"cmd":"swipe","x1":0.1,"y1":0.8,"x2":0.9,"y2":0.2,"ms":30}"""
        )
        assertTrue(cmd is RemoteControlCommand.Swipe)
        val swipe = cmd as RemoteControlCommand.Swipe
        assertEquals(0.1f, swipe.x1Norm, 0.001f)
        assertEquals(0.8f, swipe.y1Norm, 0.001f)
        assertEquals(0.9f, swipe.x2Norm, 0.001f)
        assertEquals(0.2f, swipe.y2Norm, 0.001f)
        assertEquals(60L, swipe.durationMs)
    }

    @Test
    fun `parseJsonLine parses nav, text and backspace safely`() {
        assertEquals(
            RemoteControlCommand.Nav("back"),
            RemoteControlCommand.parseJsonLine("""{"cmd":"nav","action":"BACK"}""")
        )
        assertEquals(
            RemoteControlCommand.Nav("home"),
            RemoteControlCommand.parseJsonLine("""{"cmd":"nav","action":"home"}""")
        )
        assertEquals(
            RemoteControlCommand.Nav("recents"),
            RemoteControlCommand.parseJsonLine("""{"cmd":"nav","action":"recents"}""")
        )
        assertNull(RemoteControlCommand.parseJsonLine("""{"cmd":"nav","action":"reboot"}"""))

        assertEquals(
            RemoteControlCommand.TextInput("Olá mundo"),
            RemoteControlCommand.parseJsonLine("""{"cmd":"text","value":"Olá mundo"}""")
        )
        assertNull(RemoteControlCommand.parseJsonLine("""{"cmd":"text","value":""}"""))

        assertEquals(
            RemoteControlCommand.Backspace,
            RemoteControlCommand.parseJsonLine("""{"cmd":"backspace"}""")
        )
    }

    @Test
    fun `parseJsonLine rejects invalid json or missing fields`() {
        assertNull(RemoteControlCommand.parseJsonLine("not json"))
        assertNull(RemoteControlCommand.parseJsonLine("""{"cmd":"tap","x":0.5}"""))
        assertNull(RemoteControlCommand.parseJsonLine("""{"cmd":"unknown"}"""))
    }
}
