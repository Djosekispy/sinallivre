package com.example.ui.components

import android.Manifest
import android.content.pm.PackageManager
import android.widget.Toast
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateColorAsState
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.AccessibilityNew
import androidx.compose.material.icons.rounded.CellTower
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.GraphicEq
import androidx.compose.material.icons.rounded.Mic
import androidx.compose.material.icons.rounded.MicOff
import androidx.compose.material.icons.rounded.Mouse
import androidx.compose.material.icons.rounded.PresentToAll
import androidx.compose.material.icons.rounded.QrCodeScanner
import androidx.compose.material.icons.rounded.ScreenShare
import androidx.compose.material.icons.rounded.Speaker
import androidx.compose.material.icons.rounded.TouchApp
import androidx.compose.material.icons.rounded.VolumeOff
import androidx.compose.material.icons.rounded.VolumeUp
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.core.content.ContextCompat
import com.example.audio.PhoneMediaMode
import com.example.service.AudioSourceType
import com.example.ui.theme.JetBrainsMono
import com.example.utils.NetworkUtils
import com.example.utils.ParsedQrTarget

@Composable
fun SenderScreen(
    targetIp: String,
    isTransmitting: Boolean,
    isMuted: Boolean = false,
    audioPeakLevel: Float = 0f,
    packetsSentCount: Long = 0L,
    videoFramesSentCount: Long = 0L,
    videoQualityLabel: String = "Estável",
    activeVideoCodecLabel: String = "H.264",
    errorMessage: String?,
    audioSourceType: AudioSourceType,
    phoneMediaMode: PhoneMediaMode = PhoneMediaMode.AUDIO,
    remoteControlEnabled: Boolean = false,
    remoteControlActive: Boolean = false,
    isAccessibilityEnabled: Boolean = false,
    preferHevc: Boolean = false,
    hasHevcEncoder: Boolean = false,
    onIpChange: (String) -> Unit,
    onBroadcastClick: () -> Unit,
    onQrScanned: (ParsedQrTarget) -> Unit = {},
    onAudioSourceChange: (AudioSourceType) -> Unit,
    onPhoneMediaModeChange: (PhoneMediaMode) -> Unit = {},
    onRemoteControlToggle: (Boolean) -> Unit = {},
    onPreferHevcToggle: (Boolean) -> Unit = {},
    onOpenAccessibilitySettings: () -> Unit = {},
    onToggleMute: () -> Unit = {},
    onStartClick: () -> Unit,
    onStopClick: () -> Unit,
    modifier: Modifier = Modifier
) {
    val context = LocalContext.current
    val isValidIp = NetworkUtils.isValidIpList(targetIp)
    var showQrScanner by remember { mutableStateOf(false) }
    var showRemoteControlDialog by remember { mutableStateOf(false) }

    val cameraPermissionLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.RequestPermission()
    ) { granted ->
        if (granted) {
            showQrScanner = true
        } else {
            Toast.makeText(
                context,
                "Permissão de câmara necessária para ler o QR Code.",
                Toast.LENGTH_SHORT
            ).show()
        }
    }

    val onOpenQrScanner = {
        val granted = ContextCompat.checkSelfPermission(
            context,
            Manifest.permission.CAMERA
        ) == PackageManager.PERMISSION_GRANTED
        if (granted) {
            showQrScanner = true
        } else {
            cameraPermissionLauncher.launch(Manifest.permission.CAMERA)
        }
    }

    if (showQrScanner) {
        QrScannerDialog(
            onQrDetected = { parsed ->
                showQrScanner = false
                onQrScanned(parsed)
                Toast.makeText(context, "Dispositivo adicionado", Toast.LENGTH_SHORT).show()
            },
            onDismiss = { showQrScanner = false }
        )
    }

    if (showRemoteControlDialog) {
        RemoteControlConsentDialog(
            isAccessibilityEnabled = isAccessibilityEnabled,
            onConfirmEnable = { openSettings ->
                showRemoteControlDialog = false
                onRemoteControlToggle(true)
                if (openSettings && !isAccessibilityEnabled) {
                    onOpenAccessibilitySettings()
                }
            },
            onDismiss = { showRemoteControlDialog = false }
        )
    }

    val activeGreen = MaterialTheme.colorScheme.secondary
    val mutedAmber = MaterialTheme.colorScheme.tertiary

    val isSilentCapture = isTransmitting &&
        phoneMediaMode != PhoneMediaMode.VIDEO &&
        !isMuted &&
        packetsSentCount > 30L &&
        audioPeakLevel < 0.001f

    val statusColor by animateColorAsState(
        targetValue = when {
            isTransmitting && (isMuted || isSilentCapture) -> mutedAmber
            isTransmitting -> activeGreen
            errorMessage != null -> MaterialTheme.colorScheme.error
            else -> MaterialTheme.colorScheme.outline
        },
        label = "senderStatusColor"
    )

    val statusText = when {
        isTransmitting && phoneMediaMode == PhoneMediaMode.VIDEO ->
            if (remoteControlActive) "A partilhar ecrã • Controlo activo" else "A partilhar ecrã"
        isTransmitting && phoneMediaMode == PhoneMediaMode.AUDIO_VIDEO && isMuted ->
            "Ecrã em directo (som silenciado)"
        isTransmitting && phoneMediaMode == PhoneMediaMode.AUDIO_VIDEO ->
            if (remoteControlActive) "Ecrã e som • Controlo activo" else "A partilhar ecrã e som"
        isTransmitting && isMuted -> "Emissão silenciada"
        isSilentCapture && audioSourceType == AudioSourceType.SYSTEM_AUDIO ->
            "Sem som (reproduza música ou vídeo)"
        isSilentCapture -> "Sem som no microfone"
        isTransmitting && audioSourceType == AudioSourceType.MICROPHONE -> "A transmitir microfone"
        isTransmitting -> "A transmitir som"
        errorMessage != null -> "Não foi possível ligar"
        else -> "Pronto"
    }

    val sourceOptions = listOf(
        SegmentedOption(
            value = AudioSourceType.SYSTEM_AUDIO,
            label = "Sistema",
            icon = Icons.Rounded.Speaker,
            testTag = "source_system_option"
        ),
        SegmentedOption(
            value = AudioSourceType.MICROPHONE,
            label = "Microfone",
            icon = Icons.Rounded.Mic,
            testTag = "source_mic_option"
        )
    )

    val targetSingleIp = NetworkUtils.parseIpList(targetIp).firstOrNull()
    val isBroadcastIp = targetSingleIp?.endsWith(".255") == true || targetSingleIp == "255.255.255.255"

    BoxWithConstraints(modifier = modifier.fillMaxSize()) {
        val isWideScreen = maxWidth >= 600.dp

        Column(
            modifier = Modifier
                .fillMaxSize()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 20.dp),
            horizontalAlignment = Alignment.CenterHorizontally
        ) {
            if (phoneMediaMode != PhoneMediaMode.VIDEO) {
                TopUnderlineTabs(
                    options = sourceOptions,
                    selectedValue = audioSourceType,
                    enabled = !isTransmitting,
                    onSelect = onAudioSourceChange,
                    modifier = Modifier.widthIn(max = if (isWideScreen) 760.dp else 440.dp)
                )
            }

            Box(
                modifier = Modifier
                    .widthIn(max = if (isWideScreen) 760.dp else 440.dp)
                    .fillMaxWidth()
                    .padding(vertical = 18.dp)
            ) {
                if (isWideScreen) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(28.dp),
                        verticalAlignment = Alignment.Top
                    ) {
                        Column(
                            modifier = Modifier.weight(1f),
                            verticalArrangement = Arrangement.spacedBy(12.dp),
                            horizontalAlignment = Alignment.CenterHorizontally
                        ) {
                            PhoneMediaModeSelector(
                                selectedMode = phoneMediaMode,
                                enabled = !isTransmitting,
                                onSelectMode = onPhoneMediaModeChange
                            )

                            IpAddressField(
                                ip = targetIp,
                                placeholder = "Endereço do computador ou telemóvel",
                                isValidIp = isValidIp,
                                enabled = !isTransmitting,
                                testTag = "target_ip_input",
                                context = context,
                                onIpChange = onIpChange,
                                keyboardType = KeyboardType.Ascii
                            )

                            SenderQuickActionsRow(
                                enabled = !isTransmitting,
                                showBroadcast = phoneMediaMode == PhoneMediaMode.AUDIO,
                                onScanQrClick = onOpenQrScanner,
                                onBroadcastClick = {
                                    onBroadcastClick()
                                    Toast.makeText(context, "Partilha para toda a rede Wi-Fi", Toast.LENGTH_SHORT).show()
                                }
                            )

                            AnimatedVisibility(visible = phoneMediaMode != PhoneMediaMode.AUDIO) {
                                RemoteControlConfigCard(
                                    enabled = !isTransmitting,
                                    isRemoteControlEnabled = remoteControlEnabled,
                                    isAccessibilityEnabled = isAccessibilityEnabled,
                                    onToggle = { checked ->
                                        if (checked) {
                                            showRemoteControlDialog = true
                                        } else {
                                            onRemoteControlToggle(false)
                                        }
                                    },
                                    onOpenAccessibilitySettings = onOpenAccessibilitySettings
                                )
                            }
                            AnimatedVisibility(visible = phoneMediaMode != PhoneMediaMode.AUDIO && hasHevcEncoder) {
                                HevcOptionCard(
                                    enabled = !isTransmitting,
                                    preferHevc = preferHevc,
                                    onToggle = onPreferHevcToggle
                                )
                            }
                        }

                        Column(
                            modifier = Modifier.weight(1f),
                            verticalArrangement = Arrangement.spacedBy(16.dp),
                            horizontalAlignment = Alignment.CenterHorizontally
                        ) {
                            StudioActionButton(
                                isActive = isTransmitting,
                                isEnabled = isValidIp,
                                idleLabel = if (phoneMediaMode == PhoneMediaMode.AUDIO) "Emitir" else "Partilhar",
                                pulseColor = activeGreen,
                                testTag = if (isTransmitting) "stop_sender_button" else "start_sender_button",
                                onClick = { if (isTransmitting) onStopClick() else onStartClick() }
                            )
                            StatusPill(
                                statusColor = statusColor,
                                statusText = statusText,
                                errorMessage = errorMessage
                            )
                            if (isTransmitting) {
                                LiveStreamTelemetryCard(
                                    phoneMediaMode = phoneMediaMode,
                                    isMuted = isMuted,
                                    audioPeakLevel = audioPeakLevel,
                                    packetsSentCount = packetsSentCount,
                                    videoFramesSentCount = videoFramesSentCount,
                                    videoQualityLabel = videoQualityLabel,
                                    activeVideoCodecLabel = activeVideoCodecLabel,
                                    activeColor = activeGreen
                                )
                            }
                            if (isTransmitting && phoneMediaMode != PhoneMediaMode.VIDEO) {
                                SenderMutePill(
                                    isMuted = isMuted,
                                    isMic = audioSourceType == AudioSourceType.MICROPHONE,
                                    onClick = onToggleMute
                                )
                            }
                        }
                    }
                } else {
                    Column(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(14.dp)
                    ) {
                        PhoneMediaModeSelector(
                            selectedMode = phoneMediaMode,
                            enabled = !isTransmitting,
                            onSelectMode = onPhoneMediaModeChange
                        )

                        Column(
                            modifier = Modifier.fillMaxWidth(),
                            verticalArrangement = Arrangement.spacedBy(10.dp)
                        ) {
                            IpAddressField(
                                ip = targetIp,
                                placeholder = "Endereço do computador ou telemóvel",
                                isValidIp = isValidIp,
                                enabled = !isTransmitting,
                                testTag = "target_ip_input",
                                context = context,
                                onIpChange = onIpChange,
                                keyboardType = KeyboardType.Ascii
                            )

                            SenderQuickActionsRow(
                                enabled = !isTransmitting,
                                showBroadcast = phoneMediaMode == PhoneMediaMode.AUDIO,
                                onScanQrClick = onOpenQrScanner,
                                onBroadcastClick = {
                                    onBroadcastClick()
                                    Toast.makeText(context, "Partilha para toda a rede Wi-Fi", Toast.LENGTH_SHORT).show()
                                }
                            )
                        }

                        AnimatedVisibility(visible = phoneMediaMode != PhoneMediaMode.AUDIO) {
                            RemoteControlConfigCard(
                                enabled = !isTransmitting,
                                isRemoteControlEnabled = remoteControlEnabled,
                                isAccessibilityEnabled = isAccessibilityEnabled,
                                onToggle = { checked ->
                                    if (checked) {
                                        showRemoteControlDialog = true
                                    } else {
                                        onRemoteControlToggle(false)
                                    }
                                },
                                onOpenAccessibilitySettings = onOpenAccessibilitySettings
                            )
                        }

                        AnimatedVisibility(visible = phoneMediaMode != PhoneMediaMode.AUDIO && hasHevcEncoder) {
                            HevcOptionCard(
                                enabled = !isTransmitting,
                                preferHevc = preferHevc,
                                onToggle = onPreferHevcToggle
                            )
                        }

                        StudioActionButton(
                            isActive = isTransmitting,
                            isEnabled = isValidIp,
                            idleLabel = if (phoneMediaMode == PhoneMediaMode.AUDIO) "Emitir" else "Partilhar",
                            pulseColor = activeGreen,
                            testTag = if (isTransmitting) "stop_sender_button" else "start_sender_button",
                            onClick = { if (isTransmitting) onStopClick() else onStartClick() },
                            modifier = Modifier.padding(top = 2.dp)
                        )

                        StatusPill(
                            statusColor = statusColor,
                            statusText = statusText,
                            errorMessage = errorMessage
                        )

                        if (isTransmitting) {
                            LiveStreamTelemetryCard(
                                phoneMediaMode = phoneMediaMode,
                                isMuted = isMuted,
                                audioPeakLevel = audioPeakLevel,
                                packetsSentCount = packetsSentCount,
                                videoFramesSentCount = videoFramesSentCount,
                                videoQualityLabel = videoQualityLabel,
                                activeVideoCodecLabel = activeVideoCodecLabel,
                                activeColor = activeGreen
                            )
                        }

                        if (isTransmitting && phoneMediaMode != PhoneMediaMode.VIDEO) {
                            SenderMutePill(
                                isMuted = isMuted,
                                isMic = audioSourceType == AudioSourceType.MICROPHONE,
                                onClick = onToggleMute
                            )
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun PhoneMediaModeSelector(
    selectedMode: PhoneMediaMode,
    enabled: Boolean,
    onSelectMode: (PhoneMediaMode) -> Unit
) {
    val items = listOf(
        Triple(PhoneMediaMode.AUDIO, "Áudio", Icons.Rounded.GraphicEq),
        Triple(PhoneMediaMode.AUDIO_VIDEO, "Áudio + Ecrã", Icons.Rounded.PresentToAll),
        Triple(PhoneMediaMode.VIDEO, "Só Ecrã", Icons.Rounded.ScreenShare)
    )

    Surface(
        shape = RoundedCornerShape(16.dp),
        color = MaterialTheme.colorScheme.surfaceContainerLow,
        border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant),
        modifier = Modifier
            .fillMaxWidth()
            .alpha(if (enabled) 1f else 0.6f)
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(4.dp),
            horizontalArrangement = Arrangement.spacedBy(4.dp)
        ) {
            items.forEach { (mode, label, icon) ->
                val isSelected = mode == selectedMode
                val bgColor by animateColorAsState(
                    targetValue = if (isSelected) MaterialTheme.colorScheme.primaryContainer else MaterialTheme.colorScheme.surfaceContainerLow,
                    label = "phoneModeBg"
                )
                val fgColor by animateColorAsState(
                    targetValue = if (isSelected) MaterialTheme.colorScheme.onPrimaryContainer else MaterialTheme.colorScheme.onSurfaceVariant,
                    label = "phoneModeFg"
                )
                val tag = when (mode) {
                    PhoneMediaMode.AUDIO -> "phone_media_audio"
                    PhoneMediaMode.AUDIO_VIDEO -> "phone_media_audio_video"
                    PhoneMediaMode.VIDEO -> "phone_media_video"
                }

                Surface(
                    shape = RoundedCornerShape(12.dp),
                    color = bgColor,
                    border = if (isSelected) BorderStroke(1.dp, MaterialTheme.colorScheme.primary.copy(alpha = 0.4f)) else null,
                    modifier = Modifier
                        .weight(1f)
                        .height(48.dp)
                        .clip(RoundedCornerShape(12.dp))
                        .clickable(enabled = enabled) { onSelectMode(mode) }
                        .testTag(tag)
                ) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.Center,
                        modifier = Modifier.padding(horizontal = 6.dp)
                    ) {
                        Icon(
                            imageVector = icon,
                            contentDescription = null,
                            tint = fgColor,
                            modifier = Modifier.size(16.dp)
                        )
                        Spacer(modifier = Modifier.width(5.dp))
                        Text(
                            text = label,
                            style = MaterialTheme.typography.labelMedium,
                            fontWeight = if (isSelected) FontWeight.SemiBold else FontWeight.Medium,
                            color = fgColor,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun RemoteControlConfigCard(
    enabled: Boolean,
    isRemoteControlEnabled: Boolean,
    isAccessibilityEnabled: Boolean,
    onToggle: (Boolean) -> Unit,
    onOpenAccessibilitySettings: () -> Unit
) {
    Surface(
        shape = RoundedCornerShape(16.dp),
        color = MaterialTheme.colorScheme.surface,
        border = BorderStroke(
            width = 1.dp,
            color = if (isRemoteControlEnabled && isAccessibilityEnabled) {
                MaterialTheme.colorScheme.secondary.copy(alpha = 0.55f)
            } else {
                MaterialTheme.colorScheme.outlineVariant
            }
        ),
        tonalElevation = 1.dp,
        modifier = Modifier.fillMaxWidth()
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 14.dp, vertical = 12.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp)
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                    modifier = Modifier.weight(1f)
                ) {
                    Surface(
                        shape = CircleShape,
                        color = if (isRemoteControlEnabled && isAccessibilityEnabled) {
                            MaterialTheme.colorScheme.secondaryContainer
                        } else {
                            MaterialTheme.colorScheme.primaryContainer
                        },
                        modifier = Modifier.size(38.dp)
                    ) {
                        Box(contentAlignment = Alignment.Center) {
                            Icon(
                                imageVector = Icons.Rounded.Mouse,
                                contentDescription = null,
                                tint = if (isRemoteControlEnabled && isAccessibilityEnabled) {
                                    MaterialTheme.colorScheme.onSecondaryContainer
                                } else {
                                    MaterialTheme.colorScheme.onPrimaryContainer
                                },
                                modifier = Modifier.size(19.dp)
                            )
                        }
                    }

                    Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        Text(
                            text = "Controlar pelo computador",
                            style = MaterialTheme.typography.bodyMedium,
                            fontWeight = FontWeight.SemiBold,
                            color = MaterialTheme.colorScheme.onSurface
                        )
                        Text(
                            text = when {
                                !isRemoteControlEnabled -> "Usar o rato e o teclado do PC"
                                isAccessibilityEnabled -> "Pronto para controlar"
                                else -> "Falta activar nas definições"
                            },
                            style = MaterialTheme.typography.bodySmall,
                            color = if (isRemoteControlEnabled && !isAccessibilityEnabled) {
                                MaterialTheme.colorScheme.tertiary
                            } else {
                                MaterialTheme.colorScheme.onSurfaceVariant
                            }
                        )
                    }
                }

                Switch(
                    checked = isRemoteControlEnabled,
                    onCheckedChange = onToggle,
                    enabled = enabled,
                    modifier = Modifier.testTag("remote_control_switch")
                )
            }

            if (isRemoteControlEnabled && !isAccessibilityEnabled) {
                OutlinedButton(
                    onClick = onOpenAccessibilitySettings,
                    shape = RoundedCornerShape(12.dp),
                    modifier = Modifier
                        .fillMaxWidth()
                        .defaultMinSize(minHeight = 48.dp)
                        .testTag("open_accessibility_settings_button")
                ) {
                    Icon(
                        imageVector = Icons.Rounded.AccessibilityNew,
                        contentDescription = null,
                        modifier = Modifier.size(18.dp)
                    )
                    Spacer(modifier = Modifier.width(8.dp))
                    Text(
                        text = "Permitir nas definições",
                        style = MaterialTheme.typography.labelLarge
                    )
                }
            } else if (isRemoteControlEnabled && isAccessibilityEnabled) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp)
                ) {
                    Icon(
                        imageVector = Icons.Rounded.CheckCircle,
                        contentDescription = null,
                        tint = MaterialTheme.colorScheme.secondary,
                        modifier = Modifier.size(15.dp)
                    )
                    Text(
                        text = "Controlo remoto activo durante a partilha.",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.secondary
                    )
                }
            }
        }
    }
}

@Composable
private fun RemoteControlConsentDialog(
    isAccessibilityEnabled: Boolean,
    onConfirmEnable: (openAccessibilitySettings: Boolean) -> Unit,
    onDismiss: () -> Unit
) {
    AlertDialog(
        onDismissRequest = onDismiss,
        icon = {
            Icon(
                imageVector = Icons.Rounded.TouchApp,
                contentDescription = null,
                tint = MaterialTheme.colorScheme.primary
            )
        },
        title = {
            Text(
                text = "Controlar pelo computador",
                style = MaterialTheme.typography.titleMedium,
                fontWeight = FontWeight.SemiBold
            )
        },
        text = {
            Text(
                text = "Para usar o rato e o teclado do computador no telemóvel, active o SinalLivre nas definições de Acessibilidade.",
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
        },
        confirmButton = {
            Button(
                onClick = { onConfirmEnable(!isAccessibilityEnabled) },
                modifier = Modifier.testTag("confirm_remote_control_button")
            ) {
                Text(if (isAccessibilityEnabled) "Activar" else "Abrir definições")
            }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) {
                Text("Cancelar")
            }
        }
    )
}

@Composable
private fun HevcOptionCard(
    enabled: Boolean,
    preferHevc: Boolean,
    onToggle: (Boolean) -> Unit
) {
    Surface(
        shape = RoundedCornerShape(16.dp),
        color = MaterialTheme.colorScheme.surface,
        border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant),
        tonalElevation = 1.dp,
        modifier = Modifier
            .fillMaxWidth()
            .alpha(if (enabled) 1f else 0.6f)
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 14.dp, vertical = 10.dp),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically
        ) {
            Column(
                modifier = Modifier.weight(1f),
                verticalArrangement = Arrangement.spacedBy(2.dp)
            ) {
                Text(
                    text = "Alta eficiência (HEVC)",
                    style = MaterialTheme.typography.bodyMedium,
                    fontWeight = FontWeight.SemiBold,
                    color = MaterialTheme.colorScheme.onSurface
                )
                Text(
                    text = "Menos tráfego no Wi-Fi quando disponível",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
            }
            Switch(
                checked = preferHevc,
                onCheckedChange = onToggle,
                enabled = enabled,
                modifier = Modifier.testTag("sender_hevc_switch")
            )
        }
    }
}

@Composable
private fun LiveStreamTelemetryCard(
    phoneMediaMode: PhoneMediaMode,
    isMuted: Boolean,
    audioPeakLevel: Float,
    packetsSentCount: Long,
    videoFramesSentCount: Long,
    videoQualityLabel: String,
    activeVideoCodecLabel: String,
    activeColor: androidx.compose.ui.graphics.Color
) {
    Surface(
        shape = RoundedCornerShape(16.dp),
        color = MaterialTheme.colorScheme.surfaceContainerLow,
        border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant),
        modifier = Modifier.fillMaxWidth()
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp, vertical = 12.dp),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically
        ) {
            if (phoneMediaMode != PhoneMediaMode.VIDEO) {
                AudioSignalMeter(
                    peakLevel = audioPeakLevel,
                    isActive = true,
                    isMuted = isMuted,
                    activeColor = activeColor
                )
            } else {
                Text(
                    text = "Ecrã em directo",
                    style = MaterialTheme.typography.labelLarge,
                    color = MaterialTheme.colorScheme.onSurface
                )
            }

            Surface(
                shape = RoundedCornerShape(50),
                color = MaterialTheme.colorScheme.primaryContainer
            ) {
                Text(
                    text = when {
                        phoneMediaMode != PhoneMediaMode.AUDIO && isMuted -> "Silenciado • $videoQualityLabel"
                        phoneMediaMode != PhoneMediaMode.AUDIO -> "$activeVideoCodecLabel • $videoQualityLabel"
                        isMuted -> "Silenciado"
                        else -> "Ao vivo"
                    },
                    style = MaterialTheme.typography.labelSmall,
                    fontWeight = FontWeight.SemiBold,
                    color = MaterialTheme.colorScheme.onPrimaryContainer,
                    modifier = Modifier.padding(horizontal = 10.dp, vertical = 4.dp)
                )
            }
        }
    }
}

@Composable
private fun SenderQuickActionsRow(
    enabled: Boolean,
    showBroadcast: Boolean = true,
    onScanQrClick: () -> Unit,
    onBroadcastClick: () -> Unit
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .alpha(if (enabled) 1f else 0.55f),
        horizontalArrangement = Arrangement.spacedBy(10.dp)
    ) {
        QuickActionPill(
            label = "Ler código QR",
            icon = Icons.Rounded.QrCodeScanner,
            enabled = enabled,
            onClick = onScanQrClick,
            modifier = Modifier
                .weight(1f)
                .testTag("scan_qr_button")
        )
        if (showBroadcast) {
            QuickActionPill(
                label = "Todos na rede",
                icon = Icons.Rounded.CellTower,
                enabled = enabled,
                onClick = onBroadcastClick,
                modifier = Modifier
                    .weight(1f)
                    .testTag("broadcast_ip_button")
            )
        }
    }
}

@Composable
private fun QuickActionPill(
    label: String,
    icon: ImageVector,
    enabled: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier
) {
    Surface(
        shape = RoundedCornerShape(14.dp),
        color = MaterialTheme.colorScheme.surface,
        border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant),
        tonalElevation = 1.dp,
        modifier = modifier
            .height(48.dp)
            .clip(RoundedCornerShape(14.dp))
            .clickable(enabled = enabled, onClick = onClick)
    ) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.Center,
            modifier = Modifier.padding(horizontal = 12.dp)
        ) {
            Icon(
                imageVector = icon,
                contentDescription = label,
                tint = MaterialTheme.colorScheme.primary,
                modifier = Modifier.size(18.dp)
            )
            Spacer(modifier = Modifier.width(8.dp))
            Text(
                text = label,
                style = MaterialTheme.typography.labelLarge,
                fontWeight = FontWeight.Medium,
                color = MaterialTheme.colorScheme.onSurface
            )
        }
    }
}

@Composable
private fun SenderMutePill(
    isMuted: Boolean,
    isMic: Boolean,
    onClick: () -> Unit
) {
    val icon = when {
        isMuted && isMic -> Icons.Rounded.MicOff
        isMuted -> Icons.Rounded.VolumeOff
        isMic -> Icons.Rounded.Mic
        else -> Icons.Rounded.VolumeUp
    }
    Surface(
        shape = RoundedCornerShape(50),
        color = if (isMuted) {
            MaterialTheme.colorScheme.errorContainer
        } else {
            MaterialTheme.colorScheme.surface
        },
        border = BorderStroke(
            width = 1.dp,
            color = if (isMuted) {
                MaterialTheme.colorScheme.error
            } else {
                MaterialTheme.colorScheme.outlineVariant
            }
        ),
        modifier = Modifier
            .height(48.dp)
            .clip(RoundedCornerShape(50))
            .clickable(onClick = onClick)
            .testTag("sender_mute_button")
    ) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            modifier = Modifier.padding(horizontal = 18.dp)
        ) {
            Icon(
                imageVector = icon,
                contentDescription = if (isMuted) "Retomar emissão" else "Silenciar emissão",
                tint = if (isMuted) MaterialTheme.colorScheme.onErrorContainer else MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.size(18.dp)
            )
            Spacer(modifier = Modifier.width(8.dp))
            Text(
                text = if (isMuted) "Retomar emissão" else "Silenciar emissão",
                style = MaterialTheme.typography.labelLarge,
                color = if (isMuted) MaterialTheme.colorScheme.onErrorContainer else MaterialTheme.colorScheme.onSurface
            )
        }
    }
}
