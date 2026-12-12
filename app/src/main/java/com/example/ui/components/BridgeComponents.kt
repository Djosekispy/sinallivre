package com.example.ui.components

import android.content.ClipboardManager
import android.content.Context
import android.widget.Toast
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.CellTower
import androidx.compose.material.icons.rounded.ContentPaste
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.Stop
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextField
import androidx.compose.material3.TextFieldDefaults
import androidx.compose.material3.ripple
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.scale
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.example.ui.theme.JetBrainsMono

data class SegmentedOption<T>(
    val value: T,
    val label: String,
    val icon: ImageVector,
    val testTag: String
)

/**
 * Separadores secundários de topo em estilo "tab pura" (sem caixas/botões),
 * com indicador linear animado e linha divisória subtil para distinguir claramente
 * da navegação principal em botões na barra inferior.
 */
@Composable
fun <T> TopUnderlineTabs(
    options: List<SegmentedOption<T>>,
    selectedValue: T,
    enabled: Boolean,
    onSelect: (T) -> Unit,
    modifier: Modifier = Modifier
) {
    val selectedIndex = options.indexOfFirst { it.value == selectedValue }.coerceAtLeast(0)

    Column(
        modifier = modifier
            .fillMaxWidth()
            .alpha(if (enabled) 1f else 0.6f)
    ) {
        BoxWithConstraints(modifier = Modifier.fillMaxWidth()) {
            val tabWidth = if (options.isNotEmpty()) maxWidth / options.size else maxWidth
            val indicatorOffset by animateDpAsState(
                targetValue = tabWidth * selectedIndex,
                animationSpec = tween(durationMillis = 220, easing = FastOutSlowInEasing),
                label = "topTabIndicatorOffset"
            )

            Column(modifier = Modifier.fillMaxWidth()) {
                Row(modifier = Modifier.fillMaxWidth()) {
                    options.forEach { option ->
                        val isSelected = option.value == selectedValue
                        val contentColor by animateColorAsState(
                            targetValue = if (isSelected) {
                                MaterialTheme.colorScheme.primary
                            } else {
                                MaterialTheme.colorScheme.onSurfaceVariant
                            },
                            label = "topTabContentColor"
                        )

                        Box(
                            contentAlignment = Alignment.Center,
                            modifier = Modifier
                                .weight(1f)
                                .height(48.dp)
                                .clip(RoundedCornerShape(topStart = 8.dp, topEnd = 8.dp))
                                .clickable(
                                    enabled = enabled,
                                    interactionSource = remember { MutableInteractionSource() },
                                    indication = ripple(bounded = true)
                                ) { onSelect(option.value) }
                                .testTag(option.testTag)
                        ) {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.Center,
                                modifier = Modifier.padding(horizontal = 8.dp)
                            ) {
                                Icon(
                                    imageVector = option.icon,
                                    contentDescription = null,
                                    tint = contentColor,
                                    modifier = Modifier.size(18.dp)
                                )
                                Spacer(modifier = Modifier.width(8.dp))
                                Text(
                                    text = option.label,
                                    style = MaterialTheme.typography.labelLarge,
                                    fontWeight = if (isSelected) FontWeight.SemiBold else FontWeight.Medium,
                                    color = contentColor
                                )
                            }
                        }
                    }
                }

                // Linha base subtil + indicador activo centrado na largura da tab
                Box(modifier = Modifier.fillMaxWidth()) {
                    HorizontalDivider(
                        thickness = 1.dp,
                        color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.65f),
                        modifier = Modifier.align(Alignment.BottomCenter)
                    )
                    Box(
                        modifier = Modifier
                            .offset(x = indicatorOffset)
                            .width(tabWidth)
                            .padding(horizontal = 24.dp)
                            .height(2.5.dp)
                            .clip(RoundedCornerShape(topStart = 2.dp, topEnd = 2.dp))
                            .background(MaterialTheme.colorScheme.primary)
                    )
                }
            }
        }
    }
}

/**
 * Campo limpo para introdução de endereço IP com validação discreta e botão de colar.
 */
@Composable
fun IpAddressField(
    ip: String,
    placeholder: String,
    isValidIp: Boolean,
    enabled: Boolean,
    testTag: String,
    context: Context,
    onIpChange: (String) -> Unit,
    onBroadcastClick: (() -> Unit)? = null,
    keyboardType: KeyboardType = KeyboardType.Number,
    modifier: Modifier = Modifier
) {
    val hasError = ip.isNotEmpty() && !isValidIp
    val borderColor by animateColorAsState(
        targetValue = when {
            hasError -> MaterialTheme.colorScheme.error.copy(alpha = 0.8f)
            ip.isNotEmpty() && isValidIp -> MaterialTheme.colorScheme.primary.copy(alpha = 0.45f)
            else -> MaterialTheme.colorScheme.outlineVariant
        },
        label = "ipBorderColor"
    )

    Column(modifier = modifier.fillMaxWidth()) {
        Surface(
            shape = RoundedCornerShape(16.dp),
            color = MaterialTheme.colorScheme.surface,
            border = BorderStroke(1.dp, borderColor),
            tonalElevation = 1.dp,
            modifier = Modifier.fillMaxWidth()
        ) {
            TextField(
                value = ip,
                onValueChange = onIpChange,
                placeholder = {
                    Text(
                        text = placeholder,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        style = MaterialTheme.typography.bodyMedium
                    )
                },
                enabled = enabled,
                isError = hasError,
                textStyle = TextStyle(
                    fontFamily = JetBrainsMono,
                    fontSize = 15.sp,
                    fontWeight = FontWeight.Medium,
                    color = if (enabled) MaterialTheme.colorScheme.onSurface else MaterialTheme.colorScheme.onSurfaceVariant
                ),
                keyboardOptions = KeyboardOptions(keyboardType = keyboardType),
                singleLine = true,
                trailingIcon = {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        if (onBroadcastClick != null) {
                            IconButton(
                                onClick = {
                                    onBroadcastClick()
                                    Toast.makeText(context, "Partilha para toda a rede Wi-Fi", Toast.LENGTH_SHORT).show()
                                },
                                enabled = enabled,
                                modifier = Modifier
                                    .size(48.dp)
                                    .testTag("broadcast_ip_button")
                            ) {
                                Icon(
                                    imageVector = Icons.Rounded.CellTower,
                                    contentDescription = "Enviar para todos na rede Wi-Fi",
                                    tint = MaterialTheme.colorScheme.primary,
                                    modifier = Modifier.size(18.dp)
                                )
                            }
                        }
                        IconButton(
                            onClick = {
                                val clipboard = context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                                val clipData = clipboard.primaryClip
                                if (clipData != null && clipData.itemCount > 0) {
                                    val pasted = clipData.getItemAt(0).text.toString().trim()
                                    onIpChange(pasted)
                                    Toast.makeText(context, "Colado", Toast.LENGTH_SHORT).show()
                                }
                            },
                            enabled = enabled,
                            modifier = Modifier.size(48.dp)
                        ) {
                            Icon(
                                imageVector = Icons.Rounded.ContentPaste,
                                contentDescription = "Colar endereço",
                                tint = MaterialTheme.colorScheme.onSurfaceVariant,
                                modifier = Modifier.size(18.dp)
                            )
                        }
                    }
                },
                colors = TextFieldDefaults.colors(
                    focusedContainerColor = Color.Transparent,
                    unfocusedContainerColor = Color.Transparent,
                    disabledContainerColor = Color.Transparent,
                    errorContainerColor = Color.Transparent,
                    focusedIndicatorColor = Color.Transparent,
                    unfocusedIndicatorColor = Color.Transparent,
                    disabledIndicatorColor = Color.Transparent,
                    errorIndicatorColor = Color.Transparent
                ),
                modifier = Modifier
                    .fillMaxWidth()
                    .testTag(testTag)
            )
        }

        if (hasError) {
            Text(
                text = "Endereço inválido",
                color = MaterialTheme.colorScheme.error,
                style = MaterialTheme.typography.bodySmall,
                modifier = Modifier.padding(start = 14.dp, top = 6.dp)
            )
        }
    }
}

/**
 * Botão circular principal de acção com anel externo subtil e animação de pulso quando activo.
 */
@Composable
fun StudioActionButton(
    isActive: Boolean,
    isEnabled: Boolean,
    activeLabel: String = "Parar",
    idleLabel: String,
    pulseColor: Color,
    testTag: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier
) {
    val infiniteTransition = rememberInfiniteTransition(label = "studioPulse")
    val pulseScale by infiniteTransition.animateFloat(
        initialValue = 1f,
        targetValue = if (isActive) 1.14f else 1f,
        animationSpec = infiniteRepeatable(
            animation = tween(1200, easing = FastOutSlowInEasing),
            repeatMode = RepeatMode.Reverse
        ),
        label = "studioPulseScale"
    )

    val buttonBrush = when {
        isActive -> Brush.verticalGradient(
            listOf(
                MaterialTheme.colorScheme.error,
                MaterialTheme.colorScheme.error.copy(alpha = 0.88f)
            )
        )
        isEnabled -> Brush.verticalGradient(
            listOf(
                MaterialTheme.colorScheme.primary,
                MaterialTheme.colorScheme.primary.copy(alpha = 0.88f)
            )
        )
        else -> Brush.verticalGradient(
            listOf(
                MaterialTheme.colorScheme.surfaceVariant,
                MaterialTheme.colorScheme.surfaceVariant
            )
        )
    }

    val contentColor = when {
        isActive -> MaterialTheme.colorScheme.onError
        isEnabled -> MaterialTheme.colorScheme.onPrimary
        else -> MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.65f)
    }

    Box(
        contentAlignment = Alignment.Center,
        modifier = modifier.size(164.dp)
    ) {
        if (isActive) {
            Box(
                modifier = Modifier
                    .size(146.dp)
                    .scale(pulseScale)
                    .clip(CircleShape)
                    .background(pulseColor.copy(alpha = 0.14f))
            )
            Box(
                modifier = Modifier
                    .size(134.dp)
                    .clip(CircleShape)
                    .border(1.dp, pulseColor.copy(alpha = 0.28f), CircleShape)
            )
        } else if (isEnabled) {
            Box(
                modifier = Modifier
                    .size(134.dp)
                    .clip(CircleShape)
                    .border(1.dp, MaterialTheme.colorScheme.primary.copy(alpha = 0.16f), CircleShape)
            )
        }

        Surface(
            onClick = onClick,
            enabled = isEnabled || isActive,
            shape = CircleShape,
            color = Color.Transparent,
            shadowElevation = if (isActive || isEnabled) 8.dp else 0.dp,
            modifier = Modifier
                .size(116.dp)
                .testTag(testTag)
        ) {
            Box(
                contentAlignment = Alignment.Center,
                modifier = Modifier.background(buttonBrush)
            ) {
                Column(
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.Center
                ) {
                    Icon(
                        imageVector = if (isActive) Icons.Rounded.Stop else Icons.Rounded.PlayArrow,
                        contentDescription = if (isActive) activeLabel else idleLabel,
                        tint = contentColor,
                        modifier = Modifier.size(36.dp)
                    )
                    Spacer(modifier = Modifier.height(2.dp))
                    Text(
                        text = if (isActive) activeLabel else idleLabel,
                        style = MaterialTheme.typography.labelLarge,
                        fontWeight = FontWeight.SemiBold,
                        color = contentColor
                    )
                }
            }
        }
    }
}

/**
 * Indicador de estado discreto em formato de cápsula.
 */
@Composable
fun StatusPill(
    statusColor: Color,
    statusText: String,
    errorMessage: String?,
    modifier: Modifier = Modifier
) {
    Column(
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(8.dp),
        modifier = modifier
    ) {
        Surface(
            shape = RoundedCornerShape(50),
            color = MaterialTheme.colorScheme.surface,
            border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant),
            tonalElevation = 1.dp
        ) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.Center,
                modifier = Modifier.padding(horizontal = 14.dp, vertical = 7.dp)
            ) {
                Box(
                    modifier = Modifier
                        .size(8.dp)
                        .clip(CircleShape)
                        .background(statusColor)
                )
                Spacer(modifier = Modifier.width(8.dp))
                Text(
                    text = statusText,
                    style = MaterialTheme.typography.bodyMedium,
                    fontWeight = FontWeight.Medium,
                    color = MaterialTheme.colorScheme.onSurface
                )
            }
        }

        if (errorMessage != null) {
            Text(
                text = errorMessage,
                color = MaterialTheme.colorScheme.error,
                style = MaterialTheme.typography.bodySmall,
                textAlign = TextAlign.Center,
                modifier = Modifier.padding(horizontal = 16.dp)
            )
        }
    }
}

/**
 * Barra compacta de visualização do nível de sinal de áudio em tempo real (8 bandas animadas).
 */
@Composable
fun AudioSignalMeter(
    peakLevel: Float,
    isActive: Boolean,
    isMuted: Boolean,
    activeColor: Color,
    modifier: Modifier = Modifier
) {
    val barWeights = remember { listOf(0.42f, 0.70f, 0.95f, 0.85f, 1.0f, 0.78f, 0.60f, 0.38f) }
    val clamped = if (isActive && !isMuted) peakLevel.coerceIn(0f, 1f) else 0f

    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(4.dp),
        modifier = modifier.height(22.dp)
    ) {
        barWeights.forEachIndexed { index, weight ->
            val targetFraction = if (!isActive || isMuted) {
                0.18f
            } else {
                val boost = kotlin.math.sqrt(clamped.toDouble()).toFloat()
                (0.20f + boost * weight * 0.80f).coerceIn(0.18f, 1f)
            }
            val animatedFraction by androidx.compose.animation.core.animateFloatAsState(
                targetValue = targetFraction,
                animationSpec = tween(durationMillis = 90 + index * 10),
                label = "meterBar$index"
            )
            Box(
                modifier = Modifier
                    .width(4.dp)
                    .height((22f * animatedFraction).dp)
                    .clip(RoundedCornerShape(50))
                    .background(
                        if (isMuted) {
                            MaterialTheme.colorScheme.error.copy(alpha = 0.45f)
                        } else if (isActive && clamped > 0.002f) {
                            activeColor
                        } else {
                            MaterialTheme.colorScheme.outlineVariant
                        }
                    )
            )
        }
    }
}

