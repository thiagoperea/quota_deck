package com.thiagoperea.quotadeck

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.sp

/** Paleta do desktop (`app/lib/src/theme.dart`). */
internal data class QdPalette(
    val dark: Boolean,
    val bg: Color,
    /** Topo do degradê de fundo. */
    val glow: Color,
    val panel: Color,
    val panel2: Color,
    val border: Color,
    val track: Color,
    val text: Color,
    val muted: Color,
    val green: Color,
    val yellow: Color,
    val red: Color,
) {
    /** Cor de status: os mesmos limites marcados nas barras. */
    fun usage(percent: Double) = when {
        percent >= CRITICAL -> red
        percent >= WARNING -> yellow
        else -> green
    }

    companion object {
        const val WARNING = 80.0
        const val CRITICAL = 95.0
    }
}

internal val DarkPalette = QdPalette(
    dark = true,
    bg = Color(0xFF0F1115),
    glow = Color(0xFF182027),
    panel = Color(0xFF171A21),
    panel2 = Color(0xFF1F242E),
    border = Color(0xFF2A303C),
    track = Color(0xFF353C4A),
    text = Color(0xFFE8EBF2),
    muted = Color(0xFFA8B2C4),
    green = Color(0xFF3DDC97),
    yellow = Color(0xFFF5C451),
    red = Color(0xFFFF6B6B),
)

internal val LightPalette = QdPalette(
    dark = false,
    bg = Color(0xFFE9EEF5),
    glow = Color(0xFFF8FAFD),
    panel = Color(0xFFFFFFFF),
    panel2 = Color(0xFFFFFFFF),
    border = Color(0xFFD3DCE8),
    track = Color(0xFFDCE3EE),
    text = Color(0xFF121826),
    muted = Color(0xFF4E5A6B),
    green = Color(0xFF0A6B4E),
    yellow = Color(0xFF7A4E0A),
    red = Color(0xFFB42318),
)

internal val LocalPalette = staticCompositionLocalOf { DarkPalette }

/** Dígitos de largura fixa: o número não "pula" a cada atualização. */
internal fun TextStyle.tabular() = copy(fontFeatureSettings = "tnum")

private val Type = Typography().run {
    copy(
        headlineLarge = headlineLarge.copy(
            fontSize = 34.sp, lineHeight = 40.sp,
            fontWeight = FontWeight.Bold, letterSpacing = (-1).sp,
        ),
        headlineSmall = headlineSmall.copy(fontWeight = FontWeight.Bold, letterSpacing = (-0.6).sp),
        titleLarge = titleLarge.copy(fontWeight = FontWeight.Bold, letterSpacing = (-0.3).sp),
        titleMedium = titleMedium.copy(fontSize = 17.sp, fontWeight = FontWeight.SemiBold),
        labelSmall = labelSmall.copy(fontWeight = FontWeight.Bold, letterSpacing = 0.9.sp),
    )
}

@Composable
internal fun QuotaDeckTheme(content: @Composable () -> Unit) {
    val palette = if (isSystemInDarkTheme()) DarkPalette else LightPalette
    val base = if (palette.dark) darkColorScheme() else lightColorScheme()
    val colors = base.copy(
        primary = palette.green,
        onPrimary = if (palette.dark) Color(0xFF06110B) else Color.White,
        background = palette.bg,
        onBackground = palette.text,
        surface = palette.panel,
        onSurface = palette.text,
        onSurfaceVariant = palette.muted,
        surfaceContainer = palette.panel2,
        surfaceContainerHigh = palette.panel2,
        outline = palette.border,
        outlineVariant = palette.border,
        error = palette.red,
    )
    CompositionLocalProvider(LocalPalette provides palette) {
        MaterialTheme(colorScheme = colors, typography = Type, content = content)
    }
}
