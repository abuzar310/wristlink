package com.abuzar.wristlink.ui.theme

import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.ExperimentalTextApi
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontVariation
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.sp
import androidx.wear.compose.material.Colors
import androidx.wear.compose.material.MaterialTheme
import androidx.wear.compose.material.Typography
import com.abuzar.wristlink.R

/** Apple's documented system colors for dark backgrounds. */
object Sys {
    val Blue = Color(0xFF0A84FF)
    val Green = Color(0xFF30D158)
    val Red = Color(0xFFFF453A)
    val Orange = Color(0xFFFF9F0A)
    val Yellow = Color(0xFFFFD60A)
    val Pink = Color(0xFFFF375F)
    val Purple = Color(0xFFBF5AF2)
    val Indigo = Color(0xFF5E5CE6)
    val Teal = Color(0xFF40C8E0)
    val Gray = Color(0xFF8E8E93)

    /** Behind rows and grey buttons. */
    val Platter = Color(0xFF222224)
    val PlatterHigh = Color(0xFF3A3A3C)
    val Secondary = Color(0xFFA1A1A6)
}

@OptIn(ExperimentalTextApi::class) // Font weights inside one font file
private fun inter(weight: FontWeight) = Font(
    R.font.inter,
    weight = weight,
    variationSettings = FontVariation.Settings(FontVariation.weight(weight.weight))
)

/** Inter, an open font close to the one on Apple's devices, whose own font may not be shipped. */
val Inter = FontFamily(
    inter(FontWeight.Normal), inter(FontWeight.Medium), inter(FontWeight.SemiBold), inter(FontWeight.Bold)
)

private fun style(size: Int, weight: FontWeight, spacing: Double = 0.0) = TextStyle(
    fontFamily = Inter, fontWeight = weight, fontSize = size.sp, letterSpacing = spacing.sp
)

private val WristLinkTypography = Typography(
    defaultFontFamily = Inter,
    display1 = style(42, FontWeight.Medium, -1.0),
    display2 = style(34, FontWeight.Medium, -0.8),
    display3 = style(28, FontWeight.Medium, -0.6),
    title1 = style(24, FontWeight.SemiBold, -0.5),
    title2 = style(20, FontWeight.SemiBold, -0.4),
    title3 = style(17, FontWeight.SemiBold, -0.3),
    body1 = style(15, FontWeight.Medium, -0.2),
    body2 = style(14, FontWeight.Normal, -0.1),
    button = style(15, FontWeight.SemiBold, -0.2),
    caption1 = style(13, FontWeight.Medium),
    caption2 = style(12, FontWeight.Normal),
    caption3 = style(11, FontWeight.Normal)
)

private val WristLinkColors = Colors(
    primary = Sys.Blue,
    primaryVariant = Sys.Blue,
    secondary = Sys.Green,
    secondaryVariant = Sys.Green,
    error = Sys.Red,
    onPrimary = Color.White,
    onSecondary = Color.White,
    onError = Color.White,
    surface = Sys.Platter,
    onSurface = Color.White,
    onSurfaceVariant = Sys.Secondary,
    background = Color.Black,
    onBackground = Color.White
)

@Composable
fun WristLinkTheme(content: @Composable () -> Unit) {
    MaterialTheme(colors = WristLinkColors, typography = WristLinkTypography, content = content)
}
