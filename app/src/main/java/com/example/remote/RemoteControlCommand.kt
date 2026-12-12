package com.example.remote

import org.json.JSONObject

sealed interface RemoteControlCommand {
    data class Tap(val xNorm: Float, val yNorm: Float) : RemoteControlCommand
    data class Swipe(
        val x1Norm: Float,
        val y1Norm: Float,
        val x2Norm: Float,
        val y2Norm: Float,
        val durationMs: Long
    ) : RemoteControlCommand
    data class Nav(val action: String) : RemoteControlCommand
    data class TextInput(val value: String) : RemoteControlCommand
    data object Backspace : RemoteControlCommand

    companion object {
        fun parseJsonLine(rawLine: String): RemoteControlCommand? {
            val trimmed = rawLine.trim()
            if (!trimmed.startsWith("{")) return null
            return try {
                val obj = JSONObject(trimmed)
                when (obj.optString("cmd").lowercase()) {
                    "tap" -> {
                        val x = obj.optDouble("x", Double.NaN).toFloat()
                        val y = obj.optDouble("y", Double.NaN).toFloat()
                        if (x.isNaN() || y.isNaN()) null
                        else Tap(x.coerceIn(0f, 1f), y.coerceIn(0f, 1f))
                    }
                    "swipe" -> {
                        val x1 = obj.optDouble("x1", Double.NaN).toFloat()
                        val y1 = obj.optDouble("y1", Double.NaN).toFloat()
                        val x2 = obj.optDouble("x2", Double.NaN).toFloat()
                        val y2 = obj.optDouble("y2", Double.NaN).toFloat()
                        val ms = obj.optLong("ms", 240L).coerceIn(60L, 1200L)
                        if (x1.isNaN() || y1.isNaN() || x2.isNaN() || y2.isNaN()) null
                        else Swipe(
                            x1Norm = x1.coerceIn(0f, 1f),
                            y1Norm = y1.coerceIn(0f, 1f),
                            x2Norm = x2.coerceIn(0f, 1f),
                            y2Norm = y2.coerceIn(0f, 1f),
                            durationMs = ms
                        )
                    }
                    "nav" -> {
                        val action = obj.optString("action").trim().lowercase()
                        if (action in setOf("back", "home", "recents", "notifications")) {
                            Nav(action)
                        } else {
                            null
                        }
                    }
                    "text" -> {
                        val value = obj.optString("value", "")
                        if (value.isEmpty()) null else TextInput(value)
                    }
                    "backspace" -> Backspace
                    else -> null
                }
            } catch (_: Exception) {
                null
            }
        }
    }
}
