package com.example.ui.components

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.view.Surface
import android.widget.Toast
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
import androidx.compose.material.icons.rounded.Computer
import androidx.compose.material.icons.rounded.ContentCopy
import androidx.compose.material.icons.rounded.QrCode2
import androidx.compose.material.icons.rounded.Smartphone
import androidx.compose.material.icons.rounded.Stop
import androidx.compose.material.icons.rounded.VolumeDown
import androidx.compose.material.icons.rounded.VolumeOff
import androidx.compose.material.icons.rounded.VolumeUp
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Slider
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextField
import androidx.compose.material3.TextFieldDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.example.audio.PcMediaMode
import com.example.ui.theme.JetBrainsMono
import com.example.utils.NetworkUtils
import com.example.viewmodel.ReceiverSourceType

@Composable
fun ReceiverScreen(
    localIp: String,
    receiverSourceType: ReceiverSourceType,
    pcIp: String,
    isReceiving: Boolean,
    isConnecting: Boolean,
    volume: Float,
    packetsCount: Int,
    errorMessage: String?,
    isPublicMode: Boolean,
    channelName: String,
    isAnnouncing: Boolean,
    isVideoReceiving: Boolean = false,
    videoWidth: Int = 0,
    videoHeight: Int = 0,
    videoFramesCount: Long = 0L,
    activePcMediaMode: PcMediaMode = PcMediaMode.AUDIO,
    onAttachVideoSurface: (Surface?) -> Unit = {},
    onDetachVideoSurface: (Surface) -> Unit = {},
    onReceiverSourceChange: (ReceiverSourceType) -> Unit,
    onPcIpChange: (String) -> Unit,
    onVolumeChange: (Float) -> Unit,
    onPublicModeToggle: (Boolean) -> Unit,
    onChannelNameChange: (String) -> Unit,
    onStartClick: () -> Unit,
    onStopClick: () -> Unit,
    modifier: Modifier = Modifier
) {
    val context = LocalContext.current
    val isComputerMode = receiverSourceType == ReceiverSourceType.COMPUTER
    val isValidPcIp = NetworkUtils.isValidIpAddress(pcIp)
    val isActionEnabled = isReceiving || !isComputerMode || isValidPcIp
    val isActuallyReceiving = isReceiving && (packetsCount > 0 || videoFramesCount > 0 || isVideoReceiving)
    val showVideoPreview = isComputerMode && isReceiving && (isVideoReceiving || activePcMediaMode != PcMediaMode.AUDIO)
    val hasAudioStream = !isComputerMode || activePcMediaMode != PcMediaMode.VIDEO
    var showQrDialog by remember { mutableStateOf(false) }
    var isVideoFullscreen by remember { mutableStateOf(false) }

    val isMuted = hasAudioStream && volume <= 0.001f

    val statusColor by animateColorAsState(
        targetValue = when {
            isActuallyReceiving && isMuted -> MaterialTheme.colorScheme.tertiary
            isActuallyReceiving -> MaterialTheme.colorScheme.secondary
            isReceiving || isConnecting -> MaterialTheme.colorScheme.tertiary
            errorMessage != null -> MaterialTheme.colorScheme.error
            else -> MaterialTheme.colorScheme.outline
        },
        label = "receiverStatusColor"
    )

    val statusText = when {
        isActuallyReceiving && isMuted -> "Som silenciado (volume a 0%)"
        isActuallyReceiving && isComputerMode && isVideoReceiving && activePcMediaMode == PcMediaMode.VIDEO ->
            "A receber vídeo do PC"
        isActuallyReceiving && isComputerMode && isVideoReceiving ->
            "A receber vídeo e áudio"
        isActuallyReceiving && isComputerMode -> "A receber do PC"
        isActuallyReceiving -> "A receber áudio"
        isConnecting -> "A ligar ao computador..."
        isReceiving && isComputerMode && activePcMediaMode == PcMediaMode.VIDEO ->
            "Aguardar vídeo do PC"
        isReceiving && isComputerMode -> "Aguardar transmissão do PC"
        isReceiving && isAnnouncing -> "Visível na rede"
        isReceiving -> "À espera de emissor"
        errorMessage != null -> "Erro de ligação"
        else -> "Inactivo"
    }

    val sourceOptions = listOf(
        SegmentedOption(
            value = ReceiverSourceType.PHONE_NETWORK,
            label = "Telemóvel",
            icon = Icons.Rounded.Smartphone,
            testTag = "receiver_source_phone"
        ),
        SegmentedOption(
            value = ReceiverSourceType.COMPUTER,
            label = "Computador",
            icon = Icons.Rounded.Computer,
            testTag = "receiver_source_pc"
        )
    )

    if (showQrDialog) {
        QrCodeDialog(
            localIp = localIp,
            channelName = channelName,
            onDismiss = { showQrDialog = false }
        )
    }

    if (isVideoFullscreen && showVideoPreview) {
        FullscreenVideoDialog(
            videoWidth = videoWidth,
            videoHeight = videoHeight,
            hasAudio = hasAudioStream,
            volume = volume,
            onVolumeChange = onVolumeChange,
            onStopClick = onStopClick,
            onAttachSurface = onAttachVideoSurface,
            onDetachSurface = onDetachVideoSurface,
            onDismiss = { isVideoFullscreen = false }
        )
    } else if (isVideoFullscreen && !showVideoPreview) {
        isVideoFullscreen = false
    }

    if (showVideoPreview) {
        Column(
            modifier = modifier
                .fillMaxSize()
                .padding(horizontal = 12.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp)
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically
            ) {
                Surface(
                    shape = RoundedCornerShape(50),
                    color = MaterialTheme.colorScheme.surfaceContainer,
                    border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant),
                    modifier = Modifier.weight(1f, fill = false)
                ) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                        modifier = Modifier.padding(horizontal = 12.dp, vertical = 8.dp)
                    ) {
                        Box(
                            modifier = Modifier
                                .size(8.dp)
                                .clip(CircleShape)
                                .background(statusColor)
                        )
                        Text(
                            text = statusText,
                            style = MaterialTheme.typography.labelLarge,
                            color = MaterialTheme.colorScheme.onSurface,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis
                        )
                        if (pcIp.isNotBlank()) {
                            Text(
                                text = pcIp,
                                style = MaterialTheme.typography.labelSmall,
                                fontFamily = JetBrainsMono,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                                maxLines = 1
                            )
                        }
                    }
                }

                Spacer(modifier = Modifier.width(8.dp))

                Surface(
                    shape = RoundedCornerShape(50),
                    color = MaterialTheme.colorScheme.errorContainer,
                    border = BorderStroke(1.dp, MaterialTheme.colorScheme.error.copy(alpha = 0.35f)),
                    modifier = Modifier
                        .defaultMinSize(minHeight = 48.dp)
                        .clip(RoundedCornerShape(50))
                        .clickable(onClick = onStopClick)
                        .testTag("stop_receiver_button")
                ) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                        modifier = Modifier.padding(horizontal = 14.dp, vertical = 10.dp)
                    ) {
                        Icon(
                            imageVector = Icons.Rounded.Stop,
                            contentDescription = "Parar transmissão",
                            tint = MaterialTheme.colorScheme.onErrorContainer,
                            modifier = Modifier.size(18.dp)
                        )
                        Text(
                            text = "Parar",
                            style = MaterialTheme.typography.labelLarge,
                            fontWeight = FontWeight.SemiBold,
                            color = MaterialTheme.colorScheme.onErrorContainer
                        )
                    }
                }
            }

            PcVideoStage(
                videoWidth = videoWidth,
                videoHeight = videoHeight,
                videoFramesCount = videoFramesCount,
                hasAudio = hasAudioStream,
                volume = volume,
                isFullscreen = isVideoFullscreen,
                onVolumeChange = onVolumeChange,
                onAttachSurface = onAttachVideoSurface,
                onDetachSurface = onDetachVideoSurface,
                onEnterFullscreen = { isVideoFullscreen = true },
                modifier = Modifier
                    .weight(1f)
                    .fillMaxWidth()
            )
        }
        return
    }

    BoxWithConstraints(modifier = modifier.fillMaxSize()) {
        val isWideScreen = maxWidth >= 600.dp

        Column(
            modifier = Modifier
                .fillMaxSize()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 24.dp),
            horizontalAlignment = Alignment.CenterHorizontally
        ) {
            TopUnderlineTabs(
                options = sourceOptions,
                selectedValue = receiverSourceType,
                enabled = !isReceiving,
                onSelect = onReceiverSourceChange,
                modifier = Modifier.widthIn(max = if (isWideScreen) 760.dp else 420.dp)
            )

            Box(
                modifier = Modifier
                    .widthIn(max = if (isWideScreen) 760.dp else 420.dp)
                    .fillMaxWidth()
                    .padding(vertical = 24.dp)
            ) {
                if (isWideScreen) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(32.dp),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Column(
                            modifier = Modifier.weight(1f),
                            horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.spacedBy(18.dp)
                        ) {
                            if (isComputerMode) {
                                IpAddressField(
                                    ip = pcIp,
                                    placeholder = "IP do computador (ex: 192.168.1.10)",
                                    isValidIp = isValidPcIp,
                                    enabled = !isReceiving,
                                    testTag = "pc_ip_input",
                                    context = context,
                                    onIpChange = onPcIpChange
                                )
                            } else {
                                LocalIpCard(
                                    localIp = localIp,
                                    context = context,
                                    onShowQrClick = { showQrDialog = true }
                                )
                            }

                            AnimatedVisibility(visible = hasAudioStream) {
                                VolumeControlRow(volume = volume, onVolumeChange = onVolumeChange)
                            }

                            if (!isComputerMode) {
                                VisibilityCard(
                                    isPublicMode = isPublicMode,
                                    channelName = channelName,
                                    onPublicModeToggle = onPublicModeToggle,
                                    onChannelNameChange = onChannelNameChange
                                )
                            }
                        }

                        Column(
                            modifier = Modifier.weight(1f),
                            horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.spacedBy(16.dp)
                        ) {
                            StudioActionButton(
                                isActive = isReceiving,
                                isEnabled = isActionEnabled,
                                idleLabel = "Ouvir",
                                pulseColor = statusColor,
                                testTag = if (isReceiving) "stop_receiver_button" else "start_receiver_button",
                                onClick = { if (isReceiving) onStopClick() else onStartClick() }
                            )
                            StatusPill(
                                statusColor = statusColor,
                                statusText = statusText,
                                errorMessage = errorMessage
                            )
                        }
                    }
                } else {
                    Column(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(20.dp)
                    ) {
                        if (isComputerMode) {
                            IpAddressField(
                                ip = pcIp,
                                placeholder = "IP do computador (ex: 192.168.1.10)",
                                isValidIp = isValidPcIp,
                                enabled = !isReceiving,
                                testTag = "pc_ip_input",
                                context = context,
                                onIpChange = onPcIpChange
                            )
                        } else {
                            LocalIpCard(
                                localIp = localIp,
                                context = context,
                                onShowQrClick = { showQrDialog = true }
                            )
                        }

                        StudioActionButton(
                            isActive = isReceiving,
                            isEnabled = isActionEnabled,
                            idleLabel = "Ouvir",
                            pulseColor = statusColor,
                            testTag = if (isReceiving) "stop_receiver_button" else "start_receiver_button",
                            onClick = { if (isReceiving) onStopClick() else onStartClick() }
                        )

                        StatusPill(
                            statusColor = statusColor,
                            statusText = statusText,
                            errorMessage = errorMessage
                        )

                        AnimatedVisibility(visible = hasAudioStream) {
                            VolumeControlRow(volume = volume, onVolumeChange = onVolumeChange)
                        }

                        if (!isComputerMode) {
                            VisibilityCard(
                                isPublicMode = isPublicMode,
                                channelName = channelName,
                                onPublicModeToggle = onPublicModeToggle,
                                onChannelNameChange = onChannelNameChange
                            )
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun LocalIpCard(
    localIp: String,
    context: Context,
    onShowQrClick: () -> Unit
) {
    Surface(
        shape = RoundedCornerShape(16.dp),
        color = MaterialTheme.colorScheme.surface,
        border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant),
        tonalElevation = 1.dp,
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(16.dp))
            .clickable {
                val clipboard = context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                val clip = ClipData.newPlainText("IP AudioBridge", localIp)
                clipboard.setPrimaryClip(clip)
                Toast.makeText(context, "IP copiado", Toast.LENGTH_SHORT).show()
            }
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(start = 18.dp, end = 6.dp, top = 10.dp, bottom = 10.dp),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically
        ) {
            Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(
                    text = "O seu IP",
                    style = MaterialTheme.typography.labelMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
                Text(
                    text = localIp,
                    fontSize = 20.sp,
                    fontWeight = FontWeight.SemiBold,
                    fontFamily = JetBrainsMono,
                    color = MaterialTheme.colorScheme.onSurface,
                    modifier = Modifier.testTag("local_ip_text")
                )
            }

            Row(verticalAlignment = Alignment.CenterVertically) {
                IconButton(
                    onClick = onShowQrClick,
                    enabled = NetworkUtils.isValidIpAddress(localIp) && localIp != "0.0.0.0",
                    modifier = Modifier
                        .size(48.dp)
                        .testTag("show_qr_button")
                ) {
                    Icon(
                        imageVector = Icons.Rounded.QrCode2,
                        contentDescription = "Mostrar QR Code",
                        tint = MaterialTheme.colorScheme.primary,
                        modifier = Modifier.size(22.dp)
                    )
                }

                Icon(
                    imageVector = Icons.Rounded.ContentCopy,
                    contentDescription = "Copiar IP",
                    tint = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier
                        .padding(end = 12.dp)
                        .size(18.dp)
                )
            }
        }
    }
}

@Composable
private fun VolumeControlRow(
    volume: Float,
    onVolumeChange: (Float) -> Unit
) {
    Surface(
        shape = RoundedCornerShape(16.dp),
        color = MaterialTheme.colorScheme.surface,
        border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant),
        tonalElevation = 1.dp,
        modifier = Modifier.fillMaxWidth()
    ) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            modifier = Modifier
                .fillMaxWidth()
                .padding(start = 4.dp, end = 14.dp, top = 2.dp, bottom = 2.dp)
        ) {
            IconButton(
                onClick = { onVolumeChange(if (volume > 0f) 0f else 1f) },
                modifier = Modifier.size(48.dp)
            ) {
                Icon(
                    imageVector = if (volume == 0f) Icons.Rounded.VolumeOff else Icons.Rounded.VolumeDown,
                    contentDescription = "Silenciar",
                    tint = MaterialTheme.colorScheme.onSurfaceVariant
                )
            }

            Slider(
                value = volume,
                onValueChange = onVolumeChange,
                valueRange = 0f..1f,
                modifier = Modifier
                    .weight(1f)
                    .testTag("receiver_volume_slider")
            )

            Spacer(modifier = Modifier.width(8.dp))

            Icon(
                imageVector = Icons.Rounded.VolumeUp,
                contentDescription = null,
                tint = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.size(20.dp)
            )
        }
    }
}

@Composable
private fun VisibilityCard(
    isPublicMode: Boolean,
    channelName: String,
    onPublicModeToggle: (Boolean) -> Unit,
    onChannelNameChange: (String) -> Unit
) {
    Surface(
        shape = RoundedCornerShape(16.dp),
        color = MaterialTheme.colorScheme.surface,
        border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant),
        tonalElevation = 1.dp,
        modifier = Modifier.fillMaxWidth()
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp, vertical = 12.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp)
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically
            ) {
                Text(
                    text = if (isPublicMode) "Canal público" else "Canal privado",
                    style = MaterialTheme.typography.bodyMedium,
                    fontWeight = FontWeight.Medium,
                    color = MaterialTheme.colorScheme.onSurface
                )

                Switch(
                    checked = isPublicMode,
                    onCheckedChange = onPublicModeToggle,
                    modifier = Modifier.testTag("public_mode_switch")
                )
            }

            AnimatedVisibility(visible = isPublicMode) {
                TextField(
                    value = channelName,
                    onValueChange = onChannelNameChange,
                    placeholder = {
                        Text(
                            text = "Nome do canal",
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            style = MaterialTheme.typography.bodyMedium
                        )
                    },
                    singleLine = true,
                    shape = RoundedCornerShape(12.dp),
                    colors = TextFieldDefaults.colors(
                        focusedContainerColor = MaterialTheme.colorScheme.surfaceVariant,
                        unfocusedContainerColor = MaterialTheme.colorScheme.surfaceVariant,
                        focusedTextColor = MaterialTheme.colorScheme.onSurface,
                        unfocusedTextColor = MaterialTheme.colorScheme.onSurface,
                        focusedIndicatorColor = Color.Transparent,
                        unfocusedIndicatorColor = Color.Transparent
                    ),
                    modifier = Modifier.fillMaxWidth()
                )
            }
        }
    }
}
