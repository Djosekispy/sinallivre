package com.example.ui.components

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.Computer
import androidx.compose.material.icons.rounded.Mic
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.Smartphone
import androidx.compose.material.icons.rounded.Videocam
import androidx.compose.material.icons.rounded.WifiTethering
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.example.audio.PcMediaMode
import com.example.network.ChannelSource
import com.example.network.DiscoveredChannel
import com.example.ui.theme.JetBrainsMono
import com.example.utils.NetworkUtils

@Composable
fun ChannelsScreen(
    discoveredChannels: List<DiscoveredChannel>,
    isDiscovering: Boolean,
    selectedIp: String,
    selectedPcIp: String = "",
    onSelectChannel: (DiscoveredChannel) -> Unit,
    onAddTargetChannel: ((String) -> Unit)? = null,
    onRefresh: () -> Unit,
    modifier: Modifier = Modifier
) {
    val selectedTargetIps = NetworkUtils.parseIpList(selectedIp)

    BoxWithConstraints(modifier = modifier.fillMaxSize()) {
        val isWideScreen = maxWidth >= 600.dp

        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(horizontal = 24.dp, vertical = 14.dp),
            horizontalAlignment = Alignment.CenterHorizontally
        ) {
            Box(
                modifier = Modifier
                    .widthIn(max = if (isWideScreen) 800.dp else 440.dp)
                    .fillMaxSize()
            ) {
                Column(
                    modifier = Modifier.fillMaxSize(),
                    verticalArrangement = Arrangement.spacedBy(10.dp)
                ) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                            Text(
                                text = "Disponíveis na rede",
                                style = MaterialTheme.typography.titleMedium,
                                color = MaterialTheme.colorScheme.onBackground
                            )
                            Text(
                                text = if (discoveredChannels.isEmpty()) {
                                    "A procurar dispositivos..."
                                } else {
                                    "${discoveredChannels.size} dispositivo(s)"
                                },
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant
                            )
                        }

                        Surface(
                            shape = CircleShape,
                            color = MaterialTheme.colorScheme.surfaceContainerLow,
                            border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant)
                        ) {
                            IconButton(
                                onClick = onRefresh,
                                modifier = Modifier
                                    .size(48.dp)
                                    .testTag("refresh_channels_button")
                            ) {
                                if (isDiscovering) {
                                    CircularProgressIndicator(
                                        modifier = Modifier.size(18.dp),
                                        strokeWidth = 2.dp,
                                        color = MaterialTheme.colorScheme.primary
                                    )
                                } else {
                                    Icon(
                                        imageVector = Icons.Rounded.Refresh,
                                        contentDescription = "Atualizar canais",
                                        tint = MaterialTheme.colorScheme.primary
                                    )
                                }
                            }
                        }
                    }

                    if (discoveredChannels.isEmpty()) {
                        Surface(
                            shape = RoundedCornerShape(20.dp),
                            color = MaterialTheme.colorScheme.surfaceContainerLow,
                            border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant),
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(vertical = 24.dp)
                        ) {
                            Column(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .padding(horizontal = 24.dp, vertical = 40.dp),
                                horizontalAlignment = Alignment.CenterHorizontally,
                                verticalArrangement = Arrangement.Center
                            ) {
                                Surface(
                                    shape = CircleShape,
                                    color = MaterialTheme.colorScheme.primaryContainer,
                                    modifier = Modifier.size(64.dp)
                                ) {
                                    Box(contentAlignment = Alignment.Center) {
                                        Icon(
                                            imageVector = Icons.Rounded.WifiTethering,
                                            contentDescription = null,
                                            tint = MaterialTheme.colorScheme.onPrimaryContainer,
                                            modifier = Modifier.size(30.dp)
                                        )
                                    }
                                }
                                Spacer(modifier = Modifier.height(14.dp))
                                Text(
                                    text = "Nenhum dispositivo encontrado",
                                    style = MaterialTheme.typography.titleMedium,
                                    color = MaterialTheme.colorScheme.onSurface
                                )
                                Spacer(modifier = Modifier.height(6.dp))
                                Text(
                                    text = "Confirme que os outros dispositivos estão no mesmo Wi-Fi com o SinalLivre aberto.",
                                    style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                    textAlign = TextAlign.Center
                                )
                            }
                        }
                    } else if (isWideScreen) {
                        LazyVerticalGrid(
                            columns = GridCells.Adaptive(minSize = 260.dp),
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                            verticalArrangement = Arrangement.spacedBy(10.dp),
                            contentPadding = PaddingValues(bottom = 16.dp),
                            modifier = Modifier.fillMaxSize()
                        ) {
                            items(discoveredChannels, key = { "${it.source}:${it.ip}:${it.port}" }) { channel ->
                                val isSelected = if (channel.source == ChannelSource.PC) {
                                    selectedPcIp == channel.ip
                                } else {
                                    selectedTargetIps.contains(channel.ip)
                                }
                                val canAddMulti = channel.source != ChannelSource.PC &&
                                    selectedTargetIps.isNotEmpty() &&
                                    !selectedTargetIps.contains(channel.ip)
                                ChannelListItem(
                                    channel = channel,
                                    isSelected = isSelected,
                                    canAddMulti = canAddMulti,
                                    onSelectChannel = onSelectChannel,
                                    onAddTargetChannel = onAddTargetChannel
                                )
                            }
                        }
                    } else {
                        LazyColumn(
                            verticalArrangement = Arrangement.spacedBy(10.dp),
                            contentPadding = PaddingValues(bottom = 16.dp),
                            modifier = Modifier.fillMaxSize()
                        ) {
                            items(discoveredChannels, key = { "${it.source}:${it.ip}:${it.port}" }) { channel ->
                                val isSelected = if (channel.source == ChannelSource.PC) {
                                    selectedPcIp == channel.ip
                                } else {
                                    selectedTargetIps.contains(channel.ip)
                                }
                                val canAddMulti = channel.source != ChannelSource.PC &&
                                    selectedTargetIps.isNotEmpty() &&
                                    !selectedTargetIps.contains(channel.ip)
                                ChannelListItem(
                                    channel = channel,
                                    isSelected = isSelected,
                                    canAddMulti = canAddMulti,
                                    onSelectChannel = onSelectChannel,
                                    onAddTargetChannel = onAddTargetChannel
                                )
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun ChannelListItem(
    channel: DiscoveredChannel,
    isSelected: Boolean,
    canAddMulti: Boolean,
    onSelectChannel: (DiscoveredChannel) -> Unit,
    onAddTargetChannel: ((String) -> Unit)?
) {
    val sourceLabel = when (channel.source) {
        ChannelSource.PC -> when (channel.mediaMode) {
            PcMediaMode.AUDIO -> "Computador • Áudio"
            PcMediaMode.AUDIO_VIDEO -> "Computador • Áudio + Vídeo"
            PcMediaMode.VIDEO -> "Computador • Só Vídeo"
        }
        ChannelSource.PC_MIC -> when (channel.mediaMode) {
            PcMediaMode.VIDEO -> "Ecrã para o PC"
            PcMediaMode.AUDIO_VIDEO -> "Som + Ecrã para o PC"
            PcMediaMode.AUDIO -> "Microfone no PC"
        }
        ChannelSource.PHONE -> "Telemóvel"
    }

    val icon = when (channel.source) {
        ChannelSource.PC -> when (channel.mediaMode) {
            PcMediaMode.AUDIO -> Icons.Rounded.Computer
            PcMediaMode.AUDIO_VIDEO, PcMediaMode.VIDEO -> Icons.Rounded.Videocam
        }
        ChannelSource.PC_MIC -> when (channel.mediaMode) {
            PcMediaMode.VIDEO -> Icons.Rounded.Smartphone
            PcMediaMode.AUDIO_VIDEO -> Icons.Rounded.Videocam
            PcMediaMode.AUDIO -> Icons.Rounded.Mic
        }
        ChannelSource.PHONE -> Icons.Rounded.Smartphone
    }

    val isPcStyle = channel.source == ChannelSource.PC || channel.source == ChannelSource.PC_MIC

    Surface(
        shape = RoundedCornerShape(16.dp),
        color = MaterialTheme.colorScheme.surface,
        border = BorderStroke(
            width = if (isSelected) 1.5.dp else 1.dp,
            color = if (isSelected) {
                MaterialTheme.colorScheme.primary
            } else {
                MaterialTheme.colorScheme.outlineVariant
            }
        ),
        tonalElevation = 1.dp,
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(16.dp))
            .clickable { onSelectChannel(channel) }
            .testTag("channel_item_${channel.name}")
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 14.dp, vertical = 14.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Surface(
                shape = CircleShape,
                color = if (isPcStyle) {
                    MaterialTheme.colorScheme.primaryContainer
                } else {
                    MaterialTheme.colorScheme.secondaryContainer
                },
                modifier = Modifier.size(42.dp)
            ) {
                Box(contentAlignment = Alignment.Center) {
                    Icon(
                        imageVector = icon,
                        contentDescription = sourceLabel,
                        tint = if (isPcStyle) {
                            MaterialTheme.colorScheme.onPrimaryContainer
                        } else {
                            MaterialTheme.colorScheme.onSecondaryContainer
                        },
                        modifier = Modifier.size(20.dp)
                    )
                }
            }

            Spacer(modifier = Modifier.width(12.dp))

            Column(modifier = Modifier.weight(1f)) {
                Text(
                    text = channel.name,
                    style = MaterialTheme.typography.bodyLarge,
                    fontWeight = FontWeight.SemiBold,
                    color = if (isSelected) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurface
                )
                Text(
                    text = sourceLabel,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
            }

            if (canAddMulti && onAddTargetChannel != null) {
                IconButton(
                    onClick = { onAddTargetChannel(channel.ip) },
                    modifier = Modifier.size(48.dp)
                ) {
                    Icon(
                        imageVector = Icons.Rounded.Add,
                        contentDescription = "Adicionar receptor simultâneo",
                        tint = MaterialTheme.colorScheme.primary
                    )
                }
            }

            Icon(
                imageVector = if (isSelected) Icons.Rounded.Check else Icons.AutoMirrored.Rounded.KeyboardArrowRight,
                contentDescription = "Ligar ao canal",
                tint = if (isSelected) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant
            )
        }
    }
}
