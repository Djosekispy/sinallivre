package com.example.remote

import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.GestureDescription
import android.content.Context
import android.graphics.Path
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.util.DisplayMetrics
import android.util.Log
import android.view.WindowManager
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/**
 * Serviço de Acessibilidade do SinalLivre para executar gestos e entrada de texto
 * enviados por um computador autorizado durante a partilha de ecrã.
 */
class SinalLivreAccessibilityService : AccessibilityService() {

    private val mainHandler = Handler(Looper.getMainLooper())

    companion object {
        private const val TAG = "SinalLivreA11y"

        @Volatile
        var instance: SinalLivreAccessibilityService? = null
            private set

        private val _isServiceEnabled = MutableStateFlow(false)
        val isServiceEnabled: StateFlow<Boolean> = _isServiceEnabled.asStateFlow()

        fun refreshEnabledState(context: Context): Boolean {
            val active = instance != null && isSettingEnabled(context)
            _isServiceEnabled.value = active
            return active
        }

        fun isSettingEnabled(context: Context): Boolean {
            val enabledServices = try {
                Settings.Secure.getString(
                    context.contentResolver,
                    Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES
                )
            } catch (_: Exception) {
                null
            } ?: return false

            val expectedShort = "${context.packageName}/.remote.SinalLivreAccessibilityService"
            val expectedFull = "${context.packageName}/${SinalLivreAccessibilityService::class.java.name}"
            return enabledServices.split(':').any { entry ->
                entry.equals(expectedShort, ignoreCase = true) ||
                    entry.equals(expectedFull, ignoreCase = true)
            }
        }
    }

    override fun onServiceConnected() {
        super.onServiceConnected()
        instance = this
        _isServiceEnabled.value = true
        Log.i(TAG, "Serviço de Acessibilidade ligado")
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        // Apenas executamos gestos/acções sob demanda quando recebidos do PC autorizado.
    }

    override fun onInterrupt() {
        // Nada a interromper continuamente.
    }

    override fun onUnbind(intent: android.content.Intent?): Boolean {
        if (instance === this) {
            instance = null
        }
        _isServiceEnabled.value = false
        return super.onUnbind(intent)
    }

    override fun onDestroy() {
        if (instance === this) {
            instance = null
        }
        _isServiceEnabled.value = false
        super.onDestroy()
    }

    fun dispatchCommand(command: RemoteControlCommand) {
        mainHandler.post {
            when (command) {
                is RemoteControlCommand.Tap -> performTap(command.xNorm, command.yNorm)
                is RemoteControlCommand.Swipe -> performSwipe(
                    command.x1Norm,
                    command.y1Norm,
                    command.x2Norm,
                    command.y2Norm,
                    command.durationMs
                )
                is RemoteControlCommand.Nav -> performNav(command.action)
                is RemoteControlCommand.TextInput -> inputText(command.value)
                RemoteControlCommand.Backspace -> performBackspace()
            }
        }
    }

    private fun getScreenSizePx(): Pair<Int, Int> {
        val wm = getSystemService(Context.WINDOW_SERVICE) as WindowManager
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val bounds = wm.currentWindowMetrics.bounds
            bounds.width().coerceAtLeast(1) to bounds.height().coerceAtLeast(1)
        } else {
            val metrics = DisplayMetrics()
            @Suppress("DEPRECATION")
            wm.defaultDisplay.getRealMetrics(metrics)
            metrics.widthPixels.coerceAtLeast(1) to metrics.heightPixels.coerceAtLeast(1)
        }
    }

    private fun performTap(xNorm: Float, yNorm: Float) {
        val (w, h) = getScreenSizePx()
        val x = (xNorm.coerceIn(0f, 1f) * w).coerceIn(1f, (w - 1).toFloat())
        val y = (yNorm.coerceIn(0f, 1f) * h).coerceIn(1f, (h - 1).toFloat())

        val path = Path().apply {
            moveTo(x, y)
            lineTo(x + 0.5f, y + 0.5f)
        }
        val stroke = GestureDescription.StrokeDescription(path, 0L, 60L)
        val gesture = GestureDescription.Builder().addStroke(stroke).build()
        dispatchGesture(gesture, null, null)
    }

    private fun performSwipe(
        x1Norm: Float,
        y1Norm: Float,
        x2Norm: Float,
        y2Norm: Float,
        durationMs: Long
    ) {
        val (w, h) = getScreenSizePx()
        val x1 = (x1Norm.coerceIn(0f, 1f) * w).coerceIn(1f, (w - 1).toFloat())
        val y1 = (y1Norm.coerceIn(0f, 1f) * h).coerceIn(1f, (h - 1).toFloat())
        val x2 = (x2Norm.coerceIn(0f, 1f) * w).coerceIn(1f, (w - 1).toFloat())
        val y2 = (y2Norm.coerceIn(0f, 1f) * h).coerceIn(1f, (h - 1).toFloat())

        val path = Path().apply {
            moveTo(x1, y1)
            lineTo(x2, y2)
        }
        val stroke = GestureDescription.StrokeDescription(path, 0L, durationMs.coerceIn(60L, 1200L))
        val gesture = GestureDescription.Builder().addStroke(stroke).build()
        dispatchGesture(gesture, null, null)
    }

    private fun performNav(action: String) {
        when (action) {
            "back" -> performGlobalAction(GLOBAL_ACTION_BACK)
            "home" -> performGlobalAction(GLOBAL_ACTION_HOME)
            "recents" -> performGlobalAction(GLOBAL_ACTION_RECENTS)
            "notifications" -> performGlobalAction(GLOBAL_ACTION_NOTIFICATIONS)
        }
    }

    private fun findFocusedEditableNode(): AccessibilityNodeInfo? {
        val root = rootInActiveWindow ?: return null
        val focused = root.findFocus(AccessibilityNodeInfo.FOCUS_INPUT)
        if (focused != null && focused.isEditable) {
            return focused
        }
        return findFirstEditableNode(root)
    }

    private fun findFirstEditableNode(node: AccessibilityNodeInfo?): AccessibilityNodeInfo? {
        if (node == null) return null
        if (node.isEditable && node.isFocused) return node
        for (i in 0 until node.childCount) {
            val found = findFirstEditableNode(node.getChild(i))
            if (found != null) return found
        }
        return null
    }

    private fun inputText(value: String) {
        val node = findFocusedEditableNode() ?: return
        val existing = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && node.isShowingHintText) {
            ""
        } else {
            node.text?.toString().orEmpty()
        }
        val updated = existing + value
        val args = Bundle().apply {
            putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, updated)
        }
        node.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, args)
    }

    private fun performBackspace() {
        val node = findFocusedEditableNode() ?: return
        val existing = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && node.isShowingHintText) {
            ""
        } else {
            node.text?.toString().orEmpty()
        }
        if (existing.isEmpty()) return
        val args = Bundle().apply {
            putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, existing.dropLast(1))
        }
        node.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, args)
    }
}
