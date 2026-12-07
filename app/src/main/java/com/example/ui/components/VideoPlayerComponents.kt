package com.example.ui.components

import android.graphics.SurfaceTexture
import android.view.Surface
import android.view.TextureView
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Fullscreen
import androidx.compose.material.icons.rounded.FullscreenExit
import androidx.compose.material.icons.rounded.Stop
import androidx.compose.material.icons.rounded.Videocam
import androidx.compose.material.icons.rounded.VolumeDown
import androidx.compose.material.icons.rounded.VolumeOff
import androidx.compose.material.icons.rounded.VolumeUp
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.example.ui.theme.JetBrainsMono

/**
 * Área principal de vídeo em directo que ocupa todo o espaço disponível no ecrã,
 * mantendo a proporção do computador e integrando um botão flutuante de áudio num canto.
 */
@Composable
fun PcVideoStage(
    videoWidth: Int,
    videoHeight: Int,
    videoFramesCount: Long,
    hasAudio: Boolean,
    volume: Float,
    isFullscreen: Boolean,
    onVolumeChange: (Float) -> Unit,
    onAttachSurface: (Surface?) -> Unit,
    onDetachSurface: (Surface) -> Unit,
    onEnterFullscreen: () -> Unit,
    modifier: Modifier = Modifier
) {
    val ratio = if (videoWidth > 0 && videoHeight > 0) {
        (videoWidth.toFloat() / videoHeight.toFloat()).coerceIn(0.4f, 2.6f)
    } else {
        16f / 9f
    }

    val resolutionText = if (videoWidth > 0 && videoHeight > 0) {
        "${videoWidth}×${videoHeight}"
    } else {
        "Ecrã do PC"
    }

    Surface(
        shape = RoundedCornerShape(18.dp),
        color = Color(0xFF0A0D12),
        border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant),
        tonalElevation = 2.dp,
        modifier = modifier
            .fillMaxSize()
            .clip(RoundedCornerShape(18.dp))
            .testTag("pc_video_preview_card")
    ) {
        Box(
            modifier = Modifier
                .fillMaxSize()
                .background(Color(0xFF0A0D12)),
            contentAlignment = Alignment.Center
        ) {
            if (!isFullscreen) {
                BoxWithConstraints(
                    modifier = Modifier.fillMaxSize(),
                    contentAlignment = Alignment.Center
                ) {
                    val containerRatio = if (maxHeight.value > 0f) {
                        maxWidth.value / maxHeight.value
                    } else {
                        ratio
                    }
                    val surfaceModifier = if (containerRatio > ratio) {
                        Modifier
                            .fillMaxHeight()
                            .aspectRatio(ratio)
                    } else {
                        Modifier
                            .fillMaxWidth()
                            .aspectRatio(ratio)
                    }
                    VideoSurfaceHost(
                        onAttachSurface = onAttachSurface,
                        onDetachSurface = onDetachSurface,
                        modifier = surfaceModifier
                    )
                }
            }

            if (videoFramesCount == 0L) {
                Column(
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(10.dp)
                ) {
                    CircularProgressIndicator(
                        color = MaterialTheme.colorScheme.primary,
                        strokeWidth = 2.5.dp,
                        modifier = Modifier.size(34.dp)
                    )
                    Text(
                        text = "A aguardar imagem do PC...",
                        style = MaterialTheme.typography.labelMedium,
                        color = Color.White.copy(alpha = 0.78f)
                    )
                }
            }

            // Etiqueta discreta de resolução no canto superior esquerdo
            Surface(
                shape = RoundedCornerShape(50),
                color = Color.Black.copy(alpha = 0.56f),
                border = BorderStroke(1.dp, Color.White.copy(alpha = 0.14f)),
                modifier = Modifier
                    .align(Alignment.TopStart)
                    .padding(10.dp)
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    modifier = Modifier.padding(horizontal = 10.dp, vertical = 5.dp)
                ) {
                    Box(
                        modifier = Modifier
                            .size(7.dp)
                            .clip(CircleShape)
                            .background(MaterialTheme.colorScheme.secondary)
                    )
                    Spacer(modifier = Modifier.width(6.dp))
                    Text(
                        text = resolutionText,
                        style = MaterialTheme.typography.labelMedium,
                        fontFamily = JetBrainsMono,
                        color = Color.White
                    )
                }
            }

            // Botão pequeno flutuante de áudio no canto inferior esquerdo
            if (hasAudio) {
                FloatingAudioCornerControl(
                    volume = volume,
                    onVolumeChange = onVolumeChange,
                    modifier = Modifier
                        .align(Alignment.BottomStart)
                        .padding(10.dp)
                )
            }

            // Botão flutuante de ecrã inteiro no canto inferior direito
            Surface(
                shape = CircleShape,
                color = Color.Black.copy(alpha = 0.62f),
                border = BorderStroke(1.dp, Color.White.copy(alpha = 0.18f)),
                modifier = Modifier
                    .align(Alignment.BottomEnd)
                    .padding(10.dp)
            ) {
                IconButton(
                    onClick = onEnterFullscreen,
                    modifier = Modifier
                        .size(48.dp)
                        .testTag("video_fullscreen_button")
                ) {
                    Icon(
                        imageVector = Icons.Rounded.Fullscreen,
                        contentDescription = "Ver vídeo em ecrã inteiro",
                        tint = Color.White,
                        modifier = Modifier.size(22.dp)
                    )
                }
            }
        }
    }
}

/**
 * Pequeno botão flutuante de áudio no canto que se expande num controlo compacto de volume/silenciar.
 */
@Composable
private fun FloatingAudioCornerControl(
    volume: Float,
    onVolumeChange: (Float) -> Unit,
    modifier: Modifier = Modifier
) {
    var expanded by remember { mutableStateOf(false) }
    val isMuted = volume <= 0.001f

    AnimatedContent(
        targetState = expanded,
        label = "floatingAudioCorner",
        modifier = modifier
    ) { isExpanded ->
        if (!isExpanded) {
            Surface(
                shape = CircleShape,
                color = Color.Black.copy(alpha = 0.64f),
                border = BorderStroke(
                    1.dp,
                    if (isMuted) MaterialTheme.colorScheme.tertiary.copy(alpha = 0.7f)
                    else Color.White.copy(alpha = 0.22f)
                )
            ) {
                IconButton(
                    onClick = { expanded = true },
                    modifier = Modifier
                        .size(48.dp)
                        .testTag("floating_audio_button")
                ) {
                    Icon(
                        imageVector = when {
                            isMuted -> Icons.Rounded.VolumeOff
                            volume < 0.5f -> Icons.Rounded.VolumeDown
                            else -> Icons.Rounded.VolumeUp
                        },
                        contentDescription = if (isMuted) "Áudio silenciado (abrir controlo)" else "Controlo de áudio",
                        tint = if (isMuted) MaterialTheme.colorScheme.tertiary else Color.White,
                        modifier = Modifier.size(20.dp)
                    )
                }
            }
        } else {
            Surface(
                shape = RoundedCornerShape(24.dp),
                color = Color.Black.copy(alpha = 0.82f),
                border = BorderStroke(1.dp, Color.White.copy(alpha = 0.2f))
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    modifier = Modifier.padding(horizontal = 4.dp, vertical = 2.dp)
                ) {
                    IconButton(
                        onClick = { onVolumeChange(if (isMuted) 1f else 0f) },
                        modifier = Modifier
                            .size(48.dp)
                            .testTag("floating_audio_mute_button")
                    ) {
                        Icon(
                            imageVector = if (isMuted) Icons.Rounded.VolumeOff else Icons.Rounded.VolumeUp,
                            contentDescription = if (isMuted) "Retomar som" else "Silenciar",
                            tint = if (isMuted) MaterialTheme.colorScheme.tertiary else Color.White,
                            modifier = Modifier.size(20.dp)
                        )
                    }

                    Slider(
                        value = volume,
                        onValueChange = onVolumeChange,
                        valueRange = 0f..1f,
                        colors = SliderDefaults.colors(
                            thumbColor = Color.White,
                            activeTrackColor = MaterialTheme.colorScheme.primary,
                            inactiveTrackColor = Color.White.copy(alpha = 0.28f)
                        ),
                        modifier = Modifier
                            .width(116.dp)
                            .testTag("receiver_volume_slider")
                    )

                    Text(
                        text = "${(volume * 100).toInt()}%",
                        style = MaterialTheme.typography.labelSmall,
                        fontFamily = JetBrainsMono,
                        color = Color.White.copy(alpha = 0.85f),
                        modifier = Modifier.padding(start = 4.dp)
                    )

                    IconButton(
                        onClick = { expanded = false },
                        modifier = Modifier.size(48.dp)
                    ) {
                        Icon(
                            imageVector = Icons.Rounded.Close,
                            contentDescription = "Fechar controlo de volume",
                            tint = Color.White.copy(alpha = 0.8f),
                            modifier = Modifier.size(18.dp)
                        )
                    }
                }
            }
        }
    }
}

/**
 * Leitor em ecrã inteiro para visualizar a transmissão de vídeo do PC com controlos sobrepostos.
 */
@Composable
fun FullscreenVideoDialog(
    videoWidth: Int,
    videoHeight: Int,
    hasAudio: Boolean,
    volume: Float,
    onVolumeChange: (Float) -> Unit,
    onStopClick: () -> Unit,
    onAttachSurface: (Surface?) -> Unit,
    onDetachSurface: (Surface) -> Unit,
    onDismiss: () -> Unit
) {
    var showOverlay by remember { mutableStateOf(true) }
    val ratio = if (videoWidth > 0 && videoHeight > 0) {
        (videoWidth.toFloat() / videoHeight.toFloat()).coerceIn(0.4f, 2.6f)
    } else {
        16f / 9f
    }

    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(
            usePlatformDefaultWidth = false,
            decorFitsSystemWindows = false
        )
    ) {
        BackHandler { onDismiss() }

        Box(
            modifier = Modifier
                .fillMaxSize()
                .background(Color.Black)
                .clickable(
                    interactionSource = remember { MutableInteractionSource() },
                    indication = null
                ) { showOverlay = !showOverlay },
            contentAlignment = Alignment.Center
        ) {
            BoxWithConstraints(
                modifier = Modifier.fillMaxSize(),
                contentAlignment = Alignment.Center
            ) {
                val screenRatio = if (maxHeight.value > 0f) maxWidth.value / maxHeight.value else ratio
                val surfaceModifier = if (screenRatio > ratio) {
                    Modifier
                        .fillMaxHeight()
                        .aspectRatio(ratio)
                } else {
                    Modifier
                        .fillMaxWidth()
                        .aspectRatio(ratio)
                }
                VideoSurfaceHost(
                    onAttachSurface = onAttachSurface,
                    onDetachSurface = onDetachSurface,
                    modifier = surfaceModifier
                )
            }

            AnimatedVisibility(
                visible = showOverlay,
                enter = fadeIn(),
                exit = fadeOut(),
                modifier = Modifier
                    .align(Alignment.TopCenter)
                    .fillMaxWidth()
            ) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .background(
                            Brush.verticalGradient(
                                listOf(Color.Black.copy(alpha = 0.78f), Color.Transparent)
                            )
                        )
                        .windowInsetsPadding(WindowInsets.safeDrawing)
                        .padding(horizontal = 12.dp, vertical = 10.dp),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        Icon(
                            imageVector = Icons.Rounded.Videocam,
                            contentDescription = null,
                            tint = Color.White,
                            modifier = Modifier.size(20.dp)
                        )
                        Text(
                            text = if (videoWidth > 0 && videoHeight > 0) {
                                "PC (${videoWidth}×${videoHeight})"
                            } else {
                                "Ecrã do PC"
                            },
                            style = MaterialTheme.typography.titleSmall,
                            fontWeight = FontWeight.SemiBold,
                            color = Color.White
                        )
                    }

                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(4.dp)
                    ) {
                        IconButton(
                            onClick = {
                                onStopClick()
                                onDismiss()
                            },
                            modifier = Modifier.size(48.dp)
                        ) {
                            Icon(
                                imageVector = Icons.Rounded.Stop,
                                contentDescription = "Parar transmissão",
                                tint = MaterialTheme.colorScheme.error
                            )
                        }

                        IconButton(
                            onClick = onDismiss,
                            modifier = Modifier
                                .size(48.dp)
                                .testTag("close_fullscreen_video_button")
                        ) {
                            Icon(
                                imageVector = Icons.Rounded.FullscreenExit,
                                contentDescription = "Sair de ecrã inteiro",
                                tint = Color.White
                            )
                        }
                    }
                }
            }

            if (hasAudio) {
                AnimatedVisibility(
                    visible = showOverlay,
                    enter = fadeIn(),
                    exit = fadeOut(),
                    modifier = Modifier
                        .align(Alignment.BottomStart)
                        .windowInsetsPadding(WindowInsets.safeDrawing)
                        .padding(14.dp)
                ) {
                    FloatingAudioCornerControl(
                        volume = volume,
                        onVolumeChange = onVolumeChange
                    )
                }
            }
        }
    }
}

@Composable
private fun VideoSurfaceHost(
    onAttachSurface: (Surface?) -> Unit,
    onDetachSurface: (Surface) -> Unit,
    modifier: Modifier = Modifier
) {
    AndroidView(
        factory = { ctx ->
            TextureView(ctx).apply {
                isOpaque = false
                surfaceTextureListener = object : TextureView.SurfaceTextureListener {
                    private var activeSurface: Surface? = null

                    override fun onSurfaceTextureAvailable(
                        surfaceTexture: SurfaceTexture,
                        width: Int,
                        height: Int
                    ) {
                        activeSurface?.release()
                        val surface = Surface(surfaceTexture)
                        activeSurface = surface
                        onAttachSurface(surface)
                    }

                    override fun onSurfaceTextureSizeChanged(
                        surfaceTexture: SurfaceTexture,
                        width: Int,
                        height: Int
                    ) = Unit

                    override fun onSurfaceTextureDestroyed(surfaceTexture: SurfaceTexture): Boolean {
                        activeSurface?.let {
                            onDetachSurface(it)
                            it.release()
                        }
                        activeSurface = null
                        return true
                    }

                    override fun onSurfaceTextureUpdated(surfaceTexture: SurfaceTexture) = Unit
                }
            }
        },
        modifier = modifier
    )
}
