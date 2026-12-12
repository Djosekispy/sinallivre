package com.example.service

import android.Manifest
import android.annotation.SuppressLint
import android.app.PendingIntent
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService
import androidx.core.content.ContextCompat
import com.example.MainActivity
import com.example.audio.AudioConstants
import com.example.utils.NetworkUtils

/**
 * Atalho no painel de Definições Rápidas (Quick Settings) do Android
 * para activar ou parar o AudioBridge com um toque.
 */
class AudioBridgeTileService : TileService() {

    override fun onStartListening() {
        super.onStartListening()
        updateTileState()
    }

    override fun onClick() {
        super.onClick()

        val isReceiving = AudioReceiverService.isReceiving.value
        val isTransmitting = AudioSenderService.isTransmitting.value

        if (isReceiving || isTransmitting) {
            if (isReceiving) {
                startService(
                    Intent(this, AudioReceiverService::class.java).apply {
                        action = AudioConstants.ACTION_STOP_RECEIVER
                    }
                )
            }
            if (isTransmitting) {
                startService(
                    Intent(this, AudioSenderService::class.java).apply {
                        action = AudioConstants.ACTION_STOP_SENDER
                    }
                )
            }
            updateTileState(forceInactive = true)
            return
        }

        val prefs = getSharedPreferences("audio_bridge_prefs", Context.MODE_PRIVATE)
        val activeMode = prefs.getString("pref_active_mode", "RECEIVER") ?: "RECEIVER"
        val receiverSource = prefs.getString("pref_receiver_source", "PHONE_NETWORK") ?: "PHONE_NETWORK"
        val pcIp = prefs.getString("pref_pc_ip", "")?.trim().orEmpty()
        val targetIp = prefs.getString("pref_target_ip", "")?.trim().orEmpty()
        val port = prefs.getInt("pref_target_port", AudioConstants.DEFAULT_PORT)

        when (activeMode) {
            "RECEIVER" -> {
                val isPcMode = receiverSource == "COMPUTER"
                if (isPcMode && !NetworkUtils.isValidIpAddress(pcIp)) {
                    openMainActivity(autoStart = false)
                    return
                }
                val startIntent = Intent(this, AudioReceiverService::class.java).apply {
                    action = AudioConstants.ACTION_START_RECEIVER
                    putExtra(AudioConstants.EXTRA_LISTEN_PORT, port)
                    if (isPcMode) {
                        putExtra(AudioConstants.EXTRA_PC_IP, pcIp)
                    }
                }
                try {
                    startForegroundService(startIntent)
                    updateTileState(forceActive = true, activeSubtitle = if (isPcMode) "A ouvir PC" else "A ouvir")
                } catch (_: Exception) {
                    openMainActivity(autoStart = true)
                }
            }
            "SENDER" -> {
                val hasMicPermission = ContextCompat.checkSelfPermission(
                    this,
                    Manifest.permission.RECORD_AUDIO
                ) == PackageManager.PERMISSION_GRANTED
                val isMicMode = AudioSenderService.audioSourceType.value == AudioSourceType.MICROPHONE
                val isAudioOnly = AudioSenderService.phoneMediaMode.value == com.example.audio.PhoneMediaMode.AUDIO

                if (isAudioOnly && isMicMode && hasMicPermission && NetworkUtils.isValidIpList(targetIp)) {
                    val startIntent = Intent(this, AudioSenderService::class.java).apply {
                        action = AudioConstants.ACTION_START_SENDER
                        putExtra(AudioConstants.EXTRA_AUDIO_SOURCE, AudioSourceType.MICROPHONE.name)
                        putExtra(AudioConstants.EXTRA_PHONE_MEDIA_MODE, com.example.audio.PhoneMediaMode.AUDIO.name)
                        putExtra(AudioConstants.EXTRA_TARGET_IP, targetIp)
                        putExtra(AudioConstants.EXTRA_TARGET_PORT, port)
                    }
                    try {
                        startForegroundService(startIntent)
                        updateTileState(forceActive = true, activeSubtitle = "Microfone activo")
                    } catch (_: Exception) {
                        openMainActivity(autoStart = true)
                    }
                } else {
                    // Captura de áudio do sistema ou partilha de ecrã requer diálogo MediaProjection
                    openMainActivity(autoStart = NetworkUtils.isValidIpList(targetIp))
                }
            }
            else -> {
                openMainActivity(autoStart = false)
            }
        }
    }

    @SuppressLint("StartActivityAndCollapseDeprecated")
    private fun openMainActivity(autoStart: Boolean) {
        val intent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
            putExtra(AudioConstants.EXTRA_TILE_AUTO_START, autoStart)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            val pendingIntent = PendingIntent.getActivity(
                this,
                301,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            startActivityAndCollapse(pendingIntent)
        } else {
            @Suppress("DEPRECATION")
            startActivityAndCollapse(intent)
        }
    }

    private fun updateTileState(
        forceActive: Boolean = false,
        forceInactive: Boolean = false,
        activeSubtitle: String? = null
    ) {
        val tile = qsTile ?: return
        val isReceiving = AudioReceiverService.isReceiving.value
        val isTransmitting = AudioSenderService.isTransmitting.value
        val isActive = when {
            forceInactive -> false
            forceActive -> true
            else -> isReceiving || isTransmitting
        }

        val prefs = getSharedPreferences("audio_bridge_prefs", Context.MODE_PRIVATE)
        val activeMode = prefs.getString("pref_active_mode", "RECEIVER") ?: "RECEIVER"

        tile.state = if (isActive) Tile.STATE_ACTIVE else Tile.STATE_INACTIVE
        tile.label = "SinalLivre"
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            tile.subtitle = when {
                activeSubtitle != null -> activeSubtitle
                isReceiving -> "A ouvir"
                isTransmitting -> "A emitir"
                activeMode == "SENDER" -> "Emissor"
                else -> "Receptor"
            }
        }
        tile.updateTile()
    }

    companion object {
        fun requestTileRefresh(context: Context) {
            try {
                requestListeningState(
                    context,
                    ComponentName(context, AudioBridgeTileService::class.java)
                )
            } catch (_: Exception) {
            }
        }
    }
}
