package com.example

import android.Manifest
import android.app.Activity
import android.app.StatusBarManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.drawable.Icon as AndroidIcon
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.activity.viewModels
import androidx.compose.animation.Crossfade
import androidx.compose.animation.animateColorAsState
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.clickable
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Headphones
import androidx.compose.material.icons.outlined.History
import androidx.compose.material.icons.outlined.Podcasts
import androidx.compose.material.icons.outlined.WifiTethering
import androidx.compose.material.icons.rounded.DarkMode
import androidx.compose.material.icons.rounded.DashboardCustomize
import androidx.compose.material.icons.rounded.GraphicEq
import androidx.compose.material.icons.rounded.Headphones
import androidx.compose.material.icons.rounded.History
import androidx.compose.material.icons.rounded.LightMode
import androidx.compose.material.icons.rounded.Podcasts
import androidx.compose.material.icons.rounded.WifiTethering
import androidx.compose.material3.CenterAlignedTopAppBar
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.ScaffoldDefaults
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.core.content.ContextCompat
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.example.audio.AudioConstants
import com.example.audio.PcMediaMode
import com.example.audio.PhoneMediaMode
import com.example.service.AudioBridgeTileService
import com.example.service.AudioSourceType
import com.example.ui.components.ChannelsScreen
import com.example.ui.components.CinemaVideoPlayer
import com.example.ui.components.ReceiverScreen
import com.example.ui.components.RecentsScreen
import com.example.ui.components.SenderScreen
import com.example.ui.theme.AudioBridgeTheme
import com.example.viewmodel.AppMode
import com.example.viewmodel.AudioBridgeViewModel
import com.example.viewmodel.RecentConnectionType
import com.example.viewmodel.ReceiverSourceType
import com.example.viewmodel.ThemeMode

class MainActivity : ComponentActivity() {

    private val viewModel: AudioBridgeViewModel by viewModels()

    private val projectionLauncher = registerForActivityResult(
        ActivityResultContracts.StartActivityForResult()
    ) { result ->
        if (result.resultCode == Activity.RESULT_OK && result.data != null) {
            viewModel.startSender(result.resultCode, result.data)
        } else {
            Toast.makeText(
                this,
                "Precisa de autorizar a partilha de ecrã.",
                Toast.LENGTH_LONG
            ).show()
        }
    }

    private val permissionLauncher = registerForActivityResult(
        ActivityResultContracts.RequestMultiplePermissions()
    ) { permissions ->
        val needsMic = viewModel.phoneMediaMode.value != PhoneMediaMode.VIDEO &&
            viewModel.audioSourceType.value == AudioSourceType.MICROPHONE
        val needsAudioPerm = viewModel.phoneMediaMode.value != PhoneMediaMode.VIDEO
        val recordAudioGranted = permissions[Manifest.permission.RECORD_AUDIO] ?: (
            ContextCompat.checkSelfPermission(this, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED
        )

        if (!needsAudioPerm || recordAudioGranted) {
            val needsProjection = viewModel.audioSourceType.value == AudioSourceType.SYSTEM_AUDIO ||
                viewModel.phoneMediaMode.value != PhoneMediaMode.AUDIO
            if (!needsProjection && needsMic) {
                viewModel.startSender(-1, null)
            } else {
                requestMediaProjection()
            }
        } else {
            Toast.makeText(
                this,
                "Precisa de permitir o acesso ao microfone.",
                Toast.LENGTH_LONG
            ).show()
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        handleTileLaunchIntent(intent)

        setContent {
            val themeMode by viewModel.themeMode.collectAsStateWithLifecycle()
            val systemDark = isSystemInDarkTheme()
            val isDarkTheme = when (themeMode) {
                ThemeMode.SYSTEM -> systemDark
                ThemeMode.DARK -> true
                ThemeMode.LIGHT -> false
            }

            AudioBridgeTheme(darkTheme = isDarkTheme) {
                Surface(
                    modifier = Modifier.fillMaxSize(),
                    color = MaterialTheme.colorScheme.background
                ) {
                    AudioBridgeApp(
                        viewModel = viewModel,
                        isDarkTheme = isDarkTheme,
                        onToggleTheme = { viewModel.toggleTheme(isDarkTheme) },
                        onRequestStartSender = { checkPermissionsAndStartSender() },
                        onRequestStopSender = { viewModel.stopSender() },
                        onRequestStartReceiver = { viewModel.startReceiver() },
                        onRequestStopReceiver = { viewModel.stopReceiver() },
                        onOpenAccessibilitySettings = { openAccessibilitySettings() },
                        onRequestAddQuickTile = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                            { requestAddQuickSettingsTile() }
                        } else {
                            null
                        }
                    )
                }
            }
        }
    }

    override fun onResume() {
        super.onResume()
        viewModel.refreshAccessibilityStatus()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleTileLaunchIntent(intent)
    }

    private fun openAccessibilitySettings() {
        try {
            startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS))
        } catch (_: Exception) {
            Toast.makeText(this, "Abra Definições > Acessibilidade e active o SinalLivre.", Toast.LENGTH_LONG).show()
        }
    }

    private fun handleTileLaunchIntent(intent: Intent?) {
        val autoStart = intent?.getBooleanExtra(AudioConstants.EXTRA_TILE_AUTO_START, false) == true
        if (!autoStart) return
        intent?.removeExtra(AudioConstants.EXTRA_TILE_AUTO_START)

        when (viewModel.selectedMode.value) {
            AppMode.SENDER -> checkPermissionsAndStartSender()
            AppMode.RECEIVER -> viewModel.startReceiver()
            AppMode.CHANNELS, AppMode.RECENTS -> Unit
        }
    }

    private fun requestAddQuickSettingsTile() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val statusBarManager = getSystemService(StatusBarManager::class.java)
            statusBarManager?.requestAddTileService(
                ComponentName(this, AudioBridgeTileService::class.java),
                getString(R.string.tile_label),
                AndroidIcon.createWithResource(this, R.drawable.ic_tile_audiobridge),
                ContextCompat.getMainExecutor(this)
            ) { resultCode ->
                when (resultCode) {
                    StatusBarManager.TILE_ADD_REQUEST_RESULT_TILE_ADDED ->
                        Toast.makeText(this, "Atalho adicionado ao painel rápido.", Toast.LENGTH_SHORT).show()
                    StatusBarManager.TILE_ADD_REQUEST_RESULT_TILE_ALREADY_ADDED ->
                        Toast.makeText(this, "O atalho já está no painel rápido.", Toast.LENGTH_SHORT).show()
                    else -> Unit
                }
            }
        }
    }

    private fun checkPermissionsAndStartSender() {
        val permissionsToRequest = mutableListOf<String>()
        val needsAudio = viewModel.phoneMediaMode.value != PhoneMediaMode.VIDEO

        if (needsAudio && ContextCompat.checkSelfPermission(this, Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            permissionsToRequest.add(Manifest.permission.RECORD_AUDIO)
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            if (ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
                permissionsToRequest.add(Manifest.permission.POST_NOTIFICATIONS)
            }
        }

        if (permissionsToRequest.isNotEmpty()) {
            permissionLauncher.launch(permissionsToRequest.toTypedArray())
        } else {
            val needsProjection = viewModel.audioSourceType.value == AudioSourceType.SYSTEM_AUDIO ||
                viewModel.phoneMediaMode.value != PhoneMediaMode.AUDIO
            if (!needsProjection && viewModel.audioSourceType.value == AudioSourceType.MICROPHONE) {
                viewModel.startSender(-1, null)
            } else {
                requestMediaProjection()
            }
        }
    }

    private fun requestMediaProjection() {
        val projectionManager = getSystemService(Context.MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
        val intent = projectionManager.createScreenCaptureIntent()
        projectionLauncher.launch(intent)
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun AudioBridgeApp(
    viewModel: AudioBridgeViewModel,
    isDarkTheme: Boolean,
    onToggleTheme: () -> Unit,
    onRequestStartSender: () -> Unit,
    onRequestStopSender: () -> Unit,
    onRequestStartReceiver: () -> Unit,
    onRequestStopReceiver: () -> Unit,
    onOpenAccessibilitySettings: () -> Unit = {},
    onRequestAddQuickTile: (() -> Unit)? = null
) {
    val selectedMode by viewModel.selectedMode.collectAsStateWithLifecycle()
    val targetIp by viewModel.targetIp.collectAsStateWithLifecycle()
    val pcIp by viewModel.pcIp.collectAsStateWithLifecycle()
    val receiverSourceType by viewModel.receiverSourceType.collectAsStateWithLifecycle()
    val localIp by viewModel.localIp.collectAsStateWithLifecycle()
    val recentConnections by viewModel.recentConnections.collectAsStateWithLifecycle()

    val isPublicMode by viewModel.isPublicMode.collectAsStateWithLifecycle()
    val channelName by viewModel.channelName.collectAsStateWithLifecycle()
    val discoveredChannels by viewModel.discoveredChannels.collectAsStateWithLifecycle()
    val isDiscovering by viewModel.isDiscovering.collectAsStateWithLifecycle()
    val isAnnouncing by viewModel.isAnnouncing.collectAsStateWithLifecycle()
    val audioSourceType by viewModel.audioSourceType.collectAsStateWithLifecycle()
    val phoneMediaMode by viewModel.phoneMediaMode.collectAsStateWithLifecycle()
    val videoFramesSentCount by viewModel.videoFramesSentCount.collectAsStateWithLifecycle()
    val remoteControlEnabled by viewModel.remoteControlEnabled.collectAsStateWithLifecycle()
    val remoteControlActive by viewModel.remoteControlActive.collectAsStateWithLifecycle()
    val isAccessibilityEnabled by viewModel.isAccessibilityEnabled.collectAsStateWithLifecycle()

    val isTransmitting by viewModel.isTransmitting.collectAsStateWithLifecycle()
    val isSenderMuted by viewModel.isSenderMuted.collectAsStateWithLifecycle()
    val senderPeakLevel by viewModel.senderPeakLevel.collectAsStateWithLifecycle()
    val senderPacketsCount by viewModel.senderPacketsCount.collectAsStateWithLifecycle()
    val senderError by viewModel.senderError.collectAsStateWithLifecycle()

    val isReceiving by viewModel.isReceiving.collectAsStateWithLifecycle()
    val isReceiverConnecting by viewModel.isReceiverConnecting.collectAsStateWithLifecycle()
    val receiverPackets by viewModel.receiverPacketsCount.collectAsStateWithLifecycle()
    val receiverError by viewModel.receiverError.collectAsStateWithLifecycle()
    val isVideoReceiving by viewModel.isVideoReceiving.collectAsStateWithLifecycle()
    val videoWidth by viewModel.videoWidth.collectAsStateWithLifecycle()
    val videoHeight by viewModel.videoHeight.collectAsStateWithLifecycle()
    val videoFramesCount by viewModel.videoFramesCount.collectAsStateWithLifecycle()
    val activePcMediaMode by viewModel.activePcMediaMode.collectAsStateWithLifecycle()

    val videoQualityLabel by viewModel.videoQualityLabel.collectAsStateWithLifecycle()
    val activeVideoCodecLabel by viewModel.activeVideoCodecLabel.collectAsStateWithLifecycle()
    val preferHevc by viewModel.preferHevc.collectAsStateWithLifecycle()

    var isVideoMinimized by remember { mutableStateOf(false) }

    val hasActiveVideoStream = isReceiving && (
        isVideoReceiving ||
            (receiverSourceType == ReceiverSourceType.COMPUTER && activePcMediaMode != PcMediaMode.AUDIO)
        )

    LaunchedEffect(hasActiveVideoStream) {
        if (!hasActiveVideoStream) {
            isVideoMinimized = false
        }
    }

    val videoSourceTitle = if (receiverSourceType == ReceiverSourceType.COMPUTER) {
        "Ecrã do computador"
    } else {
        "Ecrã do telemóvel"
    }

    val hasAudioInVideoPlayer = if (receiverSourceType == ReceiverSourceType.COMPUTER) {
        activePcMediaMode != PcMediaMode.VIDEO
    } else {
        true
    }

    val isImmersiveVideoPlayer = selectedMode == AppMode.RECEIVER && hasActiveVideoStream && !isVideoMinimized

    if (isImmersiveVideoPlayer) {
        CinemaVideoPlayer(
            pcIp = pcIp,
            sourceTitle = videoSourceTitle,
            videoWidth = videoWidth,
            videoHeight = videoHeight,
            videoFramesCount = videoFramesCount,
            hasAudio = hasAudioInVideoPlayer,
            isDarkTheme = isDarkTheme,
            onStopClick = onRequestStopReceiver,
            onMinimize = { isVideoMinimized = true },
            onAttachSurface = viewModel::attachVideoSurface,
            onDetachSurface = viewModel::detachVideoSurface,
            modifier = Modifier.fillMaxSize()
        )
        return
    }

    Scaffold(
        contentWindowInsets = ScaffoldDefaults.contentWindowInsets,
        topBar = {
            CenterAlignedTopAppBar(
                navigationIcon = {
                    IconButton(
                        onClick = onToggleTheme,
                        modifier = Modifier
                            .size(48.dp)
                            .testTag("theme_toggle_button")
                    ) {
                        Icon(
                            imageVector = if (isDarkTheme) Icons.Rounded.LightMode else Icons.Rounded.DarkMode,
                            contentDescription = if (isDarkTheme) "Mudar para modo claro" else "Mudar para modo escuro",
                            tint = MaterialTheme.colorScheme.onSurfaceVariant,
                            modifier = Modifier.size(20.dp)
                        )
                    }
                },
                title = {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.Center
                    ) {
                        Surface(
                            shape = RoundedCornerShape(10.dp),
                            color = MaterialTheme.colorScheme.primaryContainer,
                            modifier = Modifier.size(30.dp)
                        ) {
                            Box(contentAlignment = Alignment.Center) {
                                Icon(
                                    imageVector = Icons.Rounded.GraphicEq,
                                    contentDescription = null,
                                    tint = MaterialTheme.colorScheme.onPrimaryContainer,
                                    modifier = Modifier.size(18.dp)
                                )
                            }
                        }
                        Spacer(modifier = Modifier.width(10.dp))
                        Text(
                            text = stringResource(R.string.app_name),
                            style = MaterialTheme.typography.titleLarge,
                            color = MaterialTheme.colorScheme.onBackground
                        )
                        if (isTransmitting || isReceiving) {
                            Spacer(modifier = Modifier.width(8.dp))
                            Surface(
                                shape = RoundedCornerShape(50),
                                color = MaterialTheme.colorScheme.secondaryContainer,
                                border = BorderStroke(
                                    1.dp,
                                    MaterialTheme.colorScheme.secondary.copy(alpha = 0.45f)
                                )
                            ) {
                                Text(
                                    text = if (isTransmitting) "EMISSÃO" else "ACTIVO",
                                    style = MaterialTheme.typography.labelSmall,
                                    fontWeight = FontWeight.Bold,
                                    color = MaterialTheme.colorScheme.onSecondaryContainer,
                                    modifier = Modifier.padding(horizontal = 8.dp, vertical = 3.dp)
                                )
                            }
                        }
                    }
                },
                actions = {
                    if (onRequestAddQuickTile != null) {
                        IconButton(
                            onClick = onRequestAddQuickTile,
                            modifier = Modifier
                                .size(48.dp)
                                .testTag("add_qs_tile_button")
                        ) {
                            Icon(
                                imageVector = Icons.Rounded.DashboardCustomize,
                                contentDescription = "Adicionar atalho ao painel rápido",
                                tint = MaterialTheme.colorScheme.onSurfaceVariant,
                                modifier = Modifier.size(20.dp)
                            )
                        }
                    }
                },
                colors = TopAppBarDefaults.centerAlignedTopAppBarColors(
                    containerColor = MaterialTheme.colorScheme.background
                )
            )
        },
        bottomBar = {
            BottomNavigationButtonsBar(
                selectedMode = selectedMode,
                onSelectMode = viewModel::selectMode
            )
        }
    ) { innerPadding ->
        Crossfade(
            targetState = selectedMode,
            label = "modeCrossfade",
            modifier = Modifier
                .fillMaxSize()
                .padding(innerPadding)
        ) { mode ->
            when (mode) {
                AppMode.SENDER -> {
                    SenderScreen(
                        targetIp = targetIp,
                        isTransmitting = isTransmitting,
                        isMuted = isSenderMuted,
                        audioPeakLevel = senderPeakLevel,
                        packetsSentCount = senderPacketsCount,
                        videoFramesSentCount = videoFramesSentCount,
                        videoQualityLabel = videoQualityLabel,
                        activeVideoCodecLabel = activeVideoCodecLabel,
                        errorMessage = senderError,
                        audioSourceType = audioSourceType,
                        phoneMediaMode = phoneMediaMode,
                        remoteControlEnabled = remoteControlEnabled,
                        remoteControlActive = remoteControlActive,
                        isAccessibilityEnabled = isAccessibilityEnabled,
                        preferHevc = preferHevc,
                        hasHevcEncoder = viewModel.hasHevcEncoder,
                        onIpChange = viewModel::setTargetIp,
                        onBroadcastClick = viewModel::setBroadcastTarget,
                        onQrScanned = viewModel::applyScannedQrTarget,
                        onAudioSourceChange = viewModel::setAudioSourceType,
                        onPhoneMediaModeChange = viewModel::setPhoneMediaMode,
                        onRemoteControlToggle = viewModel::setRemoteControlEnabled,
                        onPreferHevcToggle = viewModel::setPreferHevc,
                        onOpenAccessibilitySettings = onOpenAccessibilitySettings,
                        onToggleMute = viewModel::toggleSenderMute,
                        onStartClick = onRequestStartSender,
                        onStopClick = onRequestStopSender
                    )
                }
                AppMode.RECEIVER -> {
                    ReceiverScreen(
                        localIp = localIp,
                        receiverSourceType = receiverSourceType,
                        pcIp = pcIp,
                        isReceiving = isReceiving,
                        isConnecting = isReceiverConnecting,
                        packetsCount = receiverPackets,
                        errorMessage = receiverError,
                        isPublicMode = isPublicMode,
                        channelName = channelName,
                        isAnnouncing = isAnnouncing,
                        isVideoReceiving = isVideoReceiving,
                        videoWidth = videoWidth,
                        videoHeight = videoHeight,
                        videoFramesCount = videoFramesCount,
                        activePcMediaMode = activePcMediaMode,
                        preferHevc = preferHevc,
                        hasHevcDecoder = viewModel.hasHevcDecoder,
                        onPreferHevcToggle = viewModel::setPreferHevc,
                        onAttachVideoSurface = viewModel::attachVideoSurface,
                        onDetachVideoSurface = viewModel::detachVideoSurface,
                        onExpandVideoFullscreen = { isVideoMinimized = false },
                        onReceiverSourceChange = viewModel::setReceiverSourceType,
                        onPcIpChange = viewModel::setPcIp,
                        onPublicModeToggle = viewModel::setPublicMode,
                        onChannelNameChange = viewModel::setChannelName,
                        onStartClick = onRequestStartReceiver,
                        onStopClick = onRequestStopReceiver
                    )
                }
                AppMode.CHANNELS -> {
                    ChannelsScreen(
                        discoveredChannels = discoveredChannels,
                        isDiscovering = isDiscovering,
                        selectedIp = targetIp,
                        selectedPcIp = pcIp,
                        onSelectChannel = viewModel::selectDiscoveredChannel,
                        onAddTargetChannel = viewModel::addTargetIp,
                        onRefresh = viewModel::startChannelDiscovery
                    )
                }
                AppMode.RECENTS -> {
                    RecentsScreen(
                        recentConnections = recentConnections,
                        selectedTargetIp = targetIp,
                        selectedPcIp = pcIp,
                        onSelectRecent = { item ->
                            viewModel.applyRecentConnection(item)
                            if (item.type == RecentConnectionType.PC_AUDIO) {
                                onRequestStartReceiver()
                            } else {
                                onRequestStartSender()
                            }
                        },
                        onRemoveRecent = viewModel::removeRecentConnection,
                        onClearAll = {
                            viewModel.clearRecentConnections(RecentConnectionType.entries.toSet())
                        }
                    )
                }
            }
        }
    }
}

/**
 * Barra de navegação principal inferior com botões-tab tácteis,
 * respeitando a área segura de gestos/botões do sistema.
 */
@Composable
private fun BottomNavigationButtonsBar(
    selectedMode: AppMode,
    onSelectMode: (AppMode) -> Unit
) {
    Surface(
        color = MaterialTheme.colorScheme.surface,
        tonalElevation = 1.dp
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .windowInsetsPadding(WindowInsets.navigationBars)
        ) {
            HorizontalDivider(
                thickness = 1.dp,
                color = MaterialTheme.colorScheme.outlineVariant
            )
            Box(
                contentAlignment = Alignment.Center,
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 12.dp, vertical = 10.dp)
            ) {
                Row(
                    modifier = Modifier
                        .widthIn(max = 560.dp)
                        .fillMaxWidth()
                        .testTag("mode_tab_row"),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    BottomButtonTab(
                        label = stringResource(R.string.sender_mode),
                        selectedIcon = Icons.Rounded.Podcasts,
                        unselectedIcon = Icons.Outlined.Podcasts,
                        selected = selectedMode == AppMode.SENDER,
                        onClick = { onSelectMode(AppMode.SENDER) },
                        modifier = Modifier
                            .weight(1f)
                            .testTag("sender_tab")
                    )
                    BottomButtonTab(
                        label = stringResource(R.string.receiver_mode),
                        selectedIcon = Icons.Rounded.Headphones,
                        unselectedIcon = Icons.Outlined.Headphones,
                        selected = selectedMode == AppMode.RECEIVER,
                        onClick = { onSelectMode(AppMode.RECEIVER) },
                        modifier = Modifier
                            .weight(1f)
                            .testTag("receiver_tab")
                    )
                    BottomButtonTab(
                        label = "Canais",
                        selectedIcon = Icons.Rounded.WifiTethering,
                        unselectedIcon = Icons.Outlined.WifiTethering,
                        selected = selectedMode == AppMode.CHANNELS,
                        onClick = { onSelectMode(AppMode.CHANNELS) },
                        modifier = Modifier
                            .weight(1f)
                            .testTag("channels_tab")
                    )
                    BottomButtonTab(
                        label = "Recentes",
                        selectedIcon = Icons.Rounded.History,
                        unselectedIcon = Icons.Outlined.History,
                        selected = selectedMode == AppMode.RECENTS,
                        onClick = { onSelectMode(AppMode.RECENTS) },
                        modifier = Modifier
                            .weight(1f)
                            .testTag("recents_tab")
                    )
                }
            }
        }
    }
}

@Composable
private fun BottomButtonTab(
    label: String,
    selectedIcon: ImageVector,
    unselectedIcon: ImageVector,
    selected: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier
) {
    val containerColor by animateColorAsState(
        targetValue = if (selected) {
            MaterialTheme.colorScheme.primaryContainer
        } else {
            MaterialTheme.colorScheme.surfaceContainer
        },
        label = "bottomTabContainer"
    )
    val contentColor by animateColorAsState(
        targetValue = if (selected) {
            MaterialTheme.colorScheme.onPrimaryContainer
        } else {
            MaterialTheme.colorScheme.onSurfaceVariant
        },
        label = "bottomTabContent"
    )
    val borderColor by animateColorAsState(
        targetValue = if (selected) {
            MaterialTheme.colorScheme.primary.copy(alpha = 0.45f)
        } else {
            Color.Transparent
        },
        label = "bottomTabBorder"
    )

    Surface(
        shape = RoundedCornerShape(14.dp),
        color = containerColor,
        border = BorderStroke(1.dp, borderColor),
        modifier = modifier
            .height(54.dp)
            .clip(RoundedCornerShape(14.dp))
            .clickable(onClick = onClick)
    ) {
        Column(
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.Center,
            modifier = Modifier.padding(horizontal = 4.dp)
        ) {
            Icon(
                imageVector = if (selected) selectedIcon else unselectedIcon,
                contentDescription = label,
                tint = contentColor,
                modifier = Modifier.size(20.dp)
            )
            Spacer(modifier = Modifier.height(2.dp))
            Text(
                text = label,
                style = MaterialTheme.typography.labelSmall,
                fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
                maxLines = 1,
                softWrap = false,
                overflow = TextOverflow.Ellipsis,
                color = contentColor
            )
        }
    }
}
