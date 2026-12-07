package com.example.ui.components

import android.app.Activity
import android.content.pm.ActivityInfo
import android.content.res.Configuration
import android.graphics.SurfaceTexture
import android.view.Surface
import android.view.TextureView
import android.view.WindowManager
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.requiredSize
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.AspectRatio
import androidx.compose.material.icons.rounded.FitScreen
import androidx.compose.material.icons.rounded.Fullscreen
import androidx.compose.material.icons.rounded.KeyboardArrowDown
import androidx.compose.material.icons.rounded.ScreenRotation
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
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import com.example.ui.theme.JetBrainsMono
import kotlinx.coroutines.delay

enum class VideoScaleMode {
    FIT,
    FILL
}

/**
 * Reprodutor de vídeo em ecrã inteiro imersivo com ocultação automática de todos os controlos.
 * Toque simples alterna a interface; toque duplo alterna entre Ajustar e Preencher o ecrã.
 */
@Composable
fun CinemaVideoPlayer(
    pcIp: String,
    videoWidth: Int,
    videoHeight: Int,
    videoFramesCount: Long,
    hasAudio: Boolean,
    volume: Float,
    isDarkTheme: Boolean,
    onVolumeChange: (Float) -> Unit,
    onStopClick: () -> Unit,
    onMinimize: () -> Unit,
    onAttachSurface: (Surface?) -> Unit,
    onDetachSurface: (Surface) -> Unit,
    modifier: Modifier = Modifier
) {
    val context = LocalContext.current
    val activity = context as? Activity
    val view = LocalView.current
    val configuration = LocalConfiguration.current
    val isLandscape = configuration.orientation == Configuration.ORIENTATION_LANDSCAPE

    var controlsVisible by remember { mutableStateOf(true) }
    var isAdjustingVolume by remember { mutableStateOf(false) }
    var interactionTick by remember { mutableIntStateOf(0) }
    var scaleMode by remember { mutableStateOf(VideoScaleMode.FIT) }
    var scaleFeedbackText by remember { mutableStateOf<String?>(null) }

    val ratio = if (videoWidth > 0 && videoHeight > 0) {
        (videoWidth.toFloat() / videoHeight.toFloat()).coerceIn(0.4f, 2.6f)
    } else {
        16f / 9f
    }

    val isMuted = hasAudio && volume <= 0.001f

    // Mantém o ecrã ligado e restaura barras/orientação ao sair do reprodutor
    DisposableEffect(activity) {
        activity?.window?.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        onDispose {
            activity?.window?.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            activity?.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
            val window = activity?.window
            if (window != null && !view.isInEditMode) {
                val controller = WindowCompat.getInsetsController(window, view)
                controller.show(WindowInsetsCompat.Type.systemBars())
                controller.isAppearanceLightStatusBars = !isDarkTheme
                controller.isAppearanceLightNavigationBars = !isDarkTheme
            }
        }
    }

    // Modo imersivo real: esconde barras de estado e navegação quando os controlos desaparecem
    LaunchedEffect(controlsVisible, activity) {
        val window = activity?.window ?: return@LaunchedEffect
        if (view.isInEditMode) return@LaunchedEffect
        val controller = WindowCompat.getInsetsController(window, view)
        controller.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        controller.isAppearanceLightStatusBars = false
        controller.isAppearanceLightNavigationBars = false
        if (controlsVisible) {
            controller.show(WindowInsetsCompat.Type.systemBars())
        } else {
            controller.hide(WindowInsetsCompat.Type.systemBars())
        }
    }

    // Esconde automaticamente todos os botões após 3 segundos de reprodução sem interacção
    LaunchedEffect(controlsVisible, videoFramesCount, isAdjustingVolume, interactionTick) {
        if (controlsVisible && videoFramesCount > 0L && !isAdjustingVolume) {
            delay(3000L)
            controlsVisible = false
        }
    }

    // Feedback discreto ao alternar Ajustar/Preencher por toque duplo
    LaunchedEffect(scaleFeedbackText) {
        if (scaleFeedbackText != null) {
            delay(1300L)
            scaleFeedbackText = null
        }
    }

    BackHandler {
        if (controlsVisible && videoFramesCount > 0L) {
            controlsVisible = false
        } else {
            onMinimize()
        }
    }

    Box(
        modifier = modifier
            .fillMaxSize()
            .background(Color.Black)
            .clipToBounds()
            .pointerInput(Unit) {
                detectTapGestures(
                    onTap = {
                        controlsVisible = !controlsVisible
                        if (controlsVisible) {
                            interactionTick++
                        }
                    },
                    onDoubleTap = {
                        scaleMode = if (scaleMode == VideoScaleMode.FIT) {
                            VideoScaleMode.FILL
                        } else {
                            VideoScaleMode.FIT
                        }
                        scaleFeedbackText = if (scaleMode == VideoScaleMode.FILL) {
                            "Preencher ecrã"
                        } else {
                            "Ajustar ao ecrã"
                        }
                    }
                )
            }
            .testTag("pc_video_preview_card"),
        contentAlignment = Alignment.Center
    ) {
        // Superfície de vídeo a ocupar todo o espaço disponível (Fit ou Fill)
        BoxWithConstraints(
            modifier = Modifier.fillMaxSize(),
            contentAlignment = Alignment.Center
        ) {
            val containerRatio = if (maxHeight.value > 0f) {
                maxWidth.value / maxHeight.value
            } else {
                ratio
            }

            val (targetW, targetH) = when (scaleMode) {
                VideoScaleMode.FIT -> {
                    if (containerRatio > ratio) {
                        (maxHeight * ratio) to maxHeight
                    } else {
                        maxWidth to (maxWidth / ratio)
                    }
                }
                VideoScaleMode.FILL -> {
                    if (containerRatio > ratio) {
                        maxWidth to (maxWidth / ratio)
                    } else {
                        (maxHeight * ratio) to maxHeight
                    }
                }
            }

            VideoSurfaceHost(
                onAttachSurface = onAttachSurface,
                onDetachSurface = onDetachSurface,
                modifier = Modifier.requiredSize(targetW, targetH)
            )
        }

        // Indicador minimalista enquanto aguarda o primeiro frame do computador
        AnimatedVisibility(
            visible = videoFramesCount == 0L,
            enter = fadeIn(),
            exit = fadeOut()
        ) {
            Column(
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(12.dp),
                modifier = Modifier.padding(24.dp)
            ) {
                CircularProgressIndicator(
                    color = MaterialTheme.colorScheme.primary,
                    strokeWidth = 2.5.dp,
                    modifier = Modifier.size(38.dp)
                )
                Text(
                    text = "A receber vídeo do PC...",
                    style = MaterialTheme.typography.titleSmall,
                    color = Color.White.copy(alpha = 0.9f)
                )
                if (pcIp.isNotBlank()) {
                    Text(
                        text = pcIp,
                        style = MaterialTheme.typography.labelMedium,
                        fontFamily = JetBrainsMono,
                        color = Color.White.copy(alpha = 0.58f)
                    )
                }
            }
        }

        // Pílula temporária ao alternar Ajustar / Preencher
        AnimatedVisibility(
            visible = scaleFeedbackText != null,
            enter = fadeIn(),
            exit = fadeOut(),
            modifier = Modifier.align(Alignment.Center)
        ) {
            Surface(
                shape = RoundedCornerShape(50),
                color = Color(0xCC111622),
                border = BorderStroke(1.dp, Color.White.copy(alpha = 0.16f))
            ) {
                Text(
                    text = scaleFeedbackText.orEmpty(),
                    style = MaterialTheme.typography.labelLarge,
                    color = Color.White,
                    modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp)
                )
            }
        }

        // Barra superior estilo reprodutor de vídeo (auto-ocultável)
        AnimatedVisibility(
            visible = controlsVisible,
            enter = fadeIn() + slideInVertically { -it / 3 },
            exit = fadeOut() + slideOutVertically { -it / 3 },
            modifier = Modifier
                .align(Alignment.TopCenter)
                .fillMaxWidth()
        ) {
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(
                        Brush.verticalGradient(
                            colors = listOf(
                                Color.Black.copy(alpha = 0.82f),
                                Color.Black.copy(alpha = 0.36f),
                                Color.Transparent
                            )
                        )
                    )
                    .windowInsetsPadding(
                        WindowInsets.safeDrawing.only(
                            WindowInsetsSides.Top + WindowInsetsSides.Horizontal
                        )
                    )
                    .padding(horizontal = 8.dp, vertical = 8.dp)
            ) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        modifier = Modifier.weight(1f)
                    ) {
                        IconButton(
                            onClick = onMinimize,
                            modifier = Modifier
                                .size(48.dp)
                                .testTag("minimize_video_button")
                        ) {
                            Icon(
                                imageVector = Icons.Rounded.KeyboardArrowDown,
                                contentDescription = "Minimizar reprodutor",
                                tint = Color.White,
                                modifier = Modifier.size(28.dp)
                            )
                        }

                        Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(8.dp)
                            ) {
                                Surface(
                                    shape = RoundedCornerShape(50),
                                    color = Color(0xFF10B981).copy(alpha = 0.22f),
                                    border = BorderStroke(1.dp, Color(0xFF34D399).copy(alpha = 0.55f))
                                ) {
                                    Row(
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(5.dp),
                                        modifier = Modifier.padding(horizontal = 8.dp, vertical = 2.dp)
                                    ) {
                                        Box(
                                            modifier = Modifier
                                                .size(6.dp)
                                                .clip(CircleShape)
                                                .background(Color(0xFF34D399))
                                        )
                                        Text(
                                            text = "AO VIVO",
                                            style = MaterialTheme.typography.labelSmall,
                                            fontWeight = FontWeight.Bold,
                                            color = Color(0xFFD1FAE5)
                                        )
                                    }
                                }

                                Text(
                                    text = if (pcIp.isNotBlank()) "PC $pcIp" else "Ecrã do PC",
                                    style = MaterialTheme.typography.titleSmall,
                                    fontWeight = FontWeight.SemiBold,
                                    color = Color.White,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis
                                )
                            }

                            if (videoWidth > 0 && videoHeight > 0) {
                                Text(
                                    text = "${videoWidth}×${videoHeight}",
                                    style = MaterialTheme.typography.labelSmall,
                                    fontFamily = JetBrainsMono,
                                    color = Color.White.copy(alpha = 0.68f),
                                    modifier = Modifier.padding(start = 2.dp)
                                )
                            }
                        }
                    }

                    Row(verticalAlignment = Alignment.CenterVertically) {
                        IconButton(
                            onClick = {
                                interactionTick++
                                scaleMode = if (scaleMode == VideoScaleMode.FIT) {
                                    VideoScaleMode.FILL
                                } else {
                                    VideoScaleMode.FIT
                                }
                                scaleFeedbackText = if (scaleMode == VideoScaleMode.FILL) {
                                    "Preencher ecrã"
                                } else {
                                    "Ajustar ao ecrã"
                                }
                            },
                            modifier = Modifier
                                .size(48.dp)
                                .testTag("video_scale_toggle_button")
                        ) {
                            Icon(
                                imageVector = if (scaleMode == VideoScaleMode.FIT) {
                                    Icons.Rounded.FitScreen
                                } else {
                                    Icons.Rounded.AspectRatio
                                },
                                contentDescription = if (scaleMode == VideoScaleMode.FIT) {
                                    "Preencher ecrã"
                                } else {
                                    "Ajustar ao ecrã"
                                },
                                tint = Color.White,
                                modifier = Modifier.size(22.dp)
                            )
                        }

                        IconButton(
                            onClick = {
                                interactionTick++
                                activity?.requestedOrientation = if (isLandscape) {
                                    ActivityInfo.SCREEN_ORIENTATION_SENSOR_PORTRAIT
                                } else {
                                    ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
                                }
                            },
                            modifier = Modifier
                                .size(48.dp)
                                .testTag("video_rotate_button")
                        ) {
                            Icon(
                                imageVector = Icons.Rounded.ScreenRotation,
                                contentDescription = if (isLandscape) {
                                    "Mudar para vertical"
                                } else {
                                    "Mudar para horizontal"
                                },
                                tint = Color.White,
                                modifier = Modifier.size(21.dp)
                            )
                        }
                    }
                }
            }
        }

        // Barra inferior estilo reprodutor com volume e botão de parar (auto-ocultável)
        AnimatedVisibility(
            visible = controlsVisible,
            enter = fadeIn() + slideInVertically { it / 3 },
            exit = fadeOut() + slideOutVertically { it / 3 },
            modifier = Modifier
                .align(Alignment.BottomCenter)
                .fillMaxWidth()
        ) {
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(
                        Brush.verticalGradient(
                            colors = listOf(
                                Color.Transparent,
                                Color.Black.copy(alpha = 0.44f),
                                Color.Black.copy(alpha = 0.86f)
                            )
                        )
                    )
                    .windowInsetsPadding(
                        WindowInsets.safeDrawing.only(
                            WindowInsetsSides.Bottom + WindowInsetsSides.Horizontal
                        )
                    )
                    .padding(horizontal = 14.dp, vertical = 12.dp)
            ) {
                Surface(
                    shape = RoundedCornerShape(22.dp),
                    color = Color(0xBF121824),
                    border = BorderStroke(1.dp, Color.White.copy(alpha = 0.14f)),
                    modifier = Modifier.fillMaxWidth()
                ) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(start = 6.dp, end = 8.dp, top = 4.dp, bottom = 4.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        if (hasAudio) {
                            IconButton(
                                onClick = {
                                    interactionTick++
                                    onVolumeChange(if (isMuted) 1f else 0f)
                                },
                                modifier = Modifier
                                    .size(48.dp)
                                    .testTag("floating_audio_mute_button")
                            ) {
                                Icon(
                                    imageVector = when {
                                        isMuted -> Icons.Rounded.VolumeOff
                                        volume < 0.5f -> Icons.Rounded.VolumeDown
                                        else -> Icons.Rounded.VolumeUp
                                    },
                                    contentDescription = if (isMuted) "Retomar som" else "Silenciar",
                                    tint = if (isMuted) Color(0xFFFBBF24) else Color.White,
                                    modifier = Modifier.size(21.dp)
                                )
                            }

                            Slider(
                                value = volume,
                                onValueChange = { newValue ->
                                    isAdjustingVolume = true
                                    interactionTick++
                                    onVolumeChange(newValue)
                                },
                                onValueChangeFinished = {
                                    isAdjustingVolume = false
                                    interactionTick++
                                },
                                valueRange = 0f..1f,
                                colors = SliderDefaults.colors(
                                    thumbColor = Color.White,
                                    activeTrackColor = MaterialTheme.colorScheme.primary,
                                    inactiveTrackColor = Color.White.copy(alpha = 0.24f)
                                ),
                                modifier = Modifier
                                    .weight(1f)
                                    .testTag("receiver_volume_slider")
                            )

                            Text(
                                text = "${(volume * 100).toInt()}%",
                                style = MaterialTheme.typography.labelMedium,
                                fontFamily = JetBrainsMono,
                                color = Color.White.copy(alpha = 0.85f),
                                modifier = Modifier.width(38.dp)
                            )
                        } else {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                                modifier = Modifier
                                    .weight(1f)
                                    .padding(horizontal = 12.dp)
                            ) {
                                Icon(
                                    imageVector = Icons.Rounded.Videocam,
                                    contentDescription = null,
                                    tint = Color.White.copy(alpha = 0.72f),
                                    modifier = Modifier.size(18.dp)
                                )
                                Text(
                                    text = "Transmissão só de vídeo",
                                    style = MaterialTheme.typography.labelMedium,
                                    color = Color.White.copy(alpha = 0.78f),
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis
                                )
                            }
                        }

                        Surface(
                            shape = RoundedCornerShape(14.dp),
                            color = Color(0xFFDC2626).copy(alpha = 0.90f),
                            onClick = onStopClick,
                            modifier = Modifier
                                .defaultMinSize(minHeight = 40.dp)
                                .testTag("stop_receiver_button")
                        ) {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(5.dp),
                                modifier = Modifier.padding(horizontal = 14.dp, vertical = 9.dp)
                            ) {
                                Icon(
                                    imageVector = Icons.Rounded.Stop,
                                    contentDescription = "Parar transmissão",
                                    tint = Color.White,
                                    modifier = Modifier.size(16.dp)
                                )
                                Text(
                                    text = "Parar",
                                    style = MaterialTheme.typography.labelLarge,
                                    fontWeight = FontWeight.SemiBold,
                                    color = Color.White
                                )
                            }
                        }
                    }
                }
            }
        }
    }
}

/**
 * Cartão compacto exibido no separador Receptor quando o utilizador minimiza o ecrã inteiro.
 */
@Composable
fun PcVideoMiniCard(
    pcIp: String,
    videoWidth: Int,
    videoHeight: Int,
    videoFramesCount: Long,
    onAttachSurface: (Surface?) -> Unit,
    onDetachSurface: (Surface) -> Unit,
    onExpandFullscreen: () -> Unit,
    modifier: Modifier = Modifier
) {
    val ratio = if (videoWidth > 0 && videoHeight > 0) {
        (videoWidth.toFloat() / videoHeight.toFloat()).coerceIn(0.6f, 2.4f)
    } else {
        16f / 9f
    }

    Surface(
        shape = RoundedCornerShape(18.dp),
        color = Color(0xFF0A0D12),
        border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant),
        tonalElevation = 2.dp,
        modifier = modifier
            .fillMaxWidth()
            .aspectRatio(ratio)
            .clip(RoundedCornerShape(18.dp))
            .testTag("pc_video_mini_card")
    ) {
        Box(
            modifier = Modifier
                .fillMaxSize()
                .background(Color.Black),
            contentAlignment = Alignment.Center
        ) {
            VideoSurfaceHost(
                onAttachSurface = onAttachSurface,
                onDetachSurface = onDetachSurface,
                modifier = Modifier.fillMaxSize()
            )

            if (videoFramesCount == 0L) {
                CircularProgressIndicator(
                    color = MaterialTheme.colorScheme.primary,
                    strokeWidth = 2.5.dp,
                    modifier = Modifier.size(32.dp)
                )
            }

            Surface(
                shape = RoundedCornerShape(50),
                color = Color.Black.copy(alpha = 0.65f),
                border = BorderStroke(1.dp, Color.White.copy(alpha = 0.16f)),
                modifier = Modifier
                    .align(Alignment.TopStart)
                    .padding(10.dp)
            ) {
                Text(
                    text = if (videoWidth > 0 && videoHeight > 0) {
                        "${videoWidth}×${videoHeight}"
                    } else if (pcIp.isNotBlank()) {
                        pcIp
                    } else {
                        "Vídeo"
                    },
                    style = MaterialTheme.typography.labelSmall,
                    fontFamily = JetBrainsMono,
                    color = Color.White,
                    modifier = Modifier.padding(horizontal = 10.dp, vertical = 4.dp)
                )
            }

            Surface(
                shape = CircleShape,
                color = Color.Black.copy(alpha = 0.72f),
                border = BorderStroke(1.dp, Color.White.copy(alpha = 0.2f)),
                modifier = Modifier
                    .align(Alignment.BottomEnd)
                    .padding(10.dp)
            ) {
                IconButton(
                    onClick = onExpandFullscreen,
                    modifier = Modifier
                        .size(48.dp)
                        .testTag("video_fullscreen_button")
                ) {
                    Icon(
                        imageVector = Icons.Rounded.Fullscreen,
                        contentDescription = "Abrir reprodutor em ecrã inteiro",
                        tint = Color.White,
                        modifier = Modifier.size(22.dp)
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
