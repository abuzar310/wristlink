package com.abuzar.wristlink.ui.components

import androidx.annotation.DrawableRes
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.wear.compose.foundation.lazy.ScalingLazyColumn
import androidx.wear.compose.foundation.lazy.ScalingLazyListScope
import androidx.wear.compose.foundation.lazy.ScalingLazyListState
import androidx.wear.compose.foundation.lazy.rememberScalingLazyListState
import androidx.wear.compose.material.Icon
import androidx.wear.compose.material.MaterialTheme
import androidx.wear.compose.material.PositionIndicator
import androidx.wear.compose.material.Scaffold
import androidx.wear.compose.material.Text
import androidx.wear.compose.material.TimeText
import com.abuzar.wristlink.ui.theme.Sys

/*
 * The building blocks of the watch screens: rows, switches, round buttons and rings in the style of
 * Apple Watch apps, laid out for a round screen. The motion and row proportions follow what Orbital
 * measured, and the ring what WristKit draws (both MIT, see THIRD_PARTY_NOTICES.md). All drawn here.
 */

/** Starts at the top, unlike the default state, which centers the second row. */
@Composable
fun rememberWatchListState(): ScalingLazyListState = rememberScalingLazyListState(initialCenterItemIndex = 0)

/** A scrolling screen. The clock stays on top, and the list fades out before it reaches it. */
@Composable
fun WatchList(
    state: ScalingLazyListState = rememberWatchListState(),
    showTime: Boolean = true,
    content: ScalingLazyListScope.() -> Unit
) {
    Scaffold(
        timeText = { if (showTime) TimeText() },
        positionIndicator = { PositionIndicator(scalingLazyListState = state) }
    ) {
        ScalingLazyColumn(
            modifier = Modifier
                .fillMaxSize()
                .graphicsLayer { compositingStrategy = CompositingStrategy.Offscreen }
                .drawWithContent {
                    drawContent()
                    drawRect(
                        Brush.verticalGradient(
                            0f to Color.Transparent,
                            0.11f to Color.Transparent,
                            0.19f to Color.Black,
                            0.93f to Color.Black,
                            1f to Color.Black.copy(alpha = 0.4f)
                        ),
                        blendMode = BlendMode.DstIn
                    )
                },
            state = state,
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(5.dp),
            contentPadding = PaddingValues(top = 42.dp, start = 9.dp, end = 9.dp, bottom = 52.dp),
            autoCentering = null,
            content = content
        )
    }
}

@Composable
fun ScreenTitle(text: String) {
    Text(
        text = text,
        style = MaterialTheme.typography.title2,
        textAlign = TextAlign.Center,
        modifier = Modifier.fillMaxWidth().padding(bottom = 3.dp).semantics { heading() }
    )
}

@Composable
fun SectionLabel(text: String) {
    Text(
        text = text,
        style = MaterialTheme.typography.caption1,
        color = Sys.Secondary,
        modifier = Modifier.fillMaxWidth().padding(start = 14.dp, top = 10.dp, end = 14.dp).semantics { heading() }
    )
}

@Composable
fun Footnote(text: String, centered: Boolean = false) {
    Text(
        text = text,
        style = MaterialTheme.typography.caption2,
        color = Sys.Secondary,
        textAlign = if (centered) TextAlign.Center else TextAlign.Start,
        modifier = Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 2.dp)
    )
}

/** Shrinks a little under the finger and springs back. */
private fun Modifier.pressEffect(source: MutableInteractionSource): Modifier = composed {
    val pressed by source.collectIsPressedAsState()
    val scale by animateFloatAsState(if (pressed) 0.95f else 1f, spring(dampingRatio = 0.75f, stiffness = 700f), label = "press")
    val dim by animateFloatAsState(if (pressed) 0.7f else 1f, label = "dim")
    graphicsLayer {
        scaleX = scale
        scaleY = scale
        alpha = dim
    }
}

@Composable
fun IconBadge(@DrawableRes icon: Int, tint: Color, size: Dp = 32.dp) {
    Box(
        modifier = Modifier.size(size).background(tint, CircleShape),
        contentAlignment = Alignment.Center
    ) {
        Icon(painterResource(icon), contentDescription = null, tint = Color.White, modifier = Modifier.size(size * 0.56f))
    }
}

/** A row in a list. Without [onClick] it only shows something. */
@Composable
fun ListRow(
    title: String,
    subtitle: String? = null,
    @DrawableRes icon: Int? = null,
    tint: Color = Sys.Blue,
    titleColor: Color = Color.White,
    background: Brush? = null,
    onClick: (() -> Unit)? = null,
    trailing: (@Composable () -> Unit)? = null
) {
    val source = remember { MutableInteractionSource() }
    RowPlatter(
        modifier = if (onClick != null) {
            Modifier.pressEffect(source).clickable(source, indication = null, role = Role.Button, onClick = onClick)
        } else {
            Modifier.semantics(mergeDescendants = true) { }
        },
        background = background
    ) {
        if (icon != null) IconBadge(icon, tint)
        RowText(title, subtitle, titleColor, Modifier.weight(1f))
        trailing?.invoke()
    }
}

@Composable
fun SwitchRow(
    title: String,
    checked: Boolean,
    onCheckedChange: (Boolean) -> Unit,
    subtitle: String? = null,
    @DrawableRes icon: Int? = null,
    tint: Color = Sys.Blue
) {
    val source = remember { MutableInteractionSource() }
    RowPlatter(
        modifier = Modifier.pressEffect(source).toggleable(
            value = checked, interactionSource = source, indication = null, role = Role.Switch, onValueChange = onCheckedChange
        )
    ) {
        if (icon != null) IconBadge(icon, tint, 28.dp)
        RowText(title, subtitle, Color.White, Modifier.weight(1f))
        Switch(checked)
    }
}

/** A row's value on the right, such as "Connected". */
@Composable
fun ValueRow(title: String, value: String, valueColor: Color = Sys.Secondary) {
    RowPlatter(Modifier.semantics(mergeDescendants = true) { }) {
        Text(title, style = MaterialTheme.typography.body1, modifier = Modifier.weight(1f))
        Text(value, style = MaterialTheme.typography.body2, color = valueColor, textAlign = TextAlign.End)
    }
}

@Composable
private fun RowPlatter(
    modifier: Modifier = Modifier,
    background: Brush? = null,
    content: @Composable androidx.compose.foundation.layout.RowScope.() -> Unit
) {
    Row(
        modifier = modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(24.dp))
            .background(Sys.Platter)
            .then(if (background != null) Modifier.background(background) else Modifier)
            .heightIn(min = 52.dp)
            .padding(horizontal = 12.dp, vertical = 9.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
        content = content
    )
}

@Composable
private fun RowText(title: String, subtitle: String?, color: Color, modifier: Modifier) {
    Column(modifier) {
        Text(title, style = MaterialTheme.typography.body1, color = color, maxLines = 2, overflow = TextOverflow.Ellipsis)
        if (subtitle != null) {
            Text(
                subtitle,
                style = MaterialTheme.typography.caption2,
                color = Sys.Secondary,
                maxLines = 3,
                overflow = TextOverflow.Ellipsis
            )
        }
    }
}

@Composable
private fun Switch(on: Boolean) {
    val track by animateColorAsState(if (on) Sys.Green else Sys.PlatterHigh, label = "track")
    val knob by animateDpAsState(if (on) 16.dp else 2.dp, spring(dampingRatio = 0.8f, stiffness = 500f), label = "knob")
    Box(Modifier.size(width = 38.dp, height = 24.dp).background(track, CircleShape), contentAlignment = Alignment.CenterStart) {
        Box(Modifier.offset(x = knob).size(20.dp).background(Color.White, CircleShape))
    }
}

/** A capsule across the screen: filled with [color] for the main act, grey for the rest. */
@Composable
fun CapsuleButton(
    text: String,
    onClick: () -> Unit,
    color: Color = Sys.Blue,
    textColor: Color = Color.White,
    @DrawableRes icon: Int? = null
) {
    val source = remember { MutableInteractionSource() }
    Row(
        modifier = Modifier
            .pressEffect(source)
            .clickable(source, indication = null, role = Role.Button, onClick = onClick)
            .fillMaxWidth()
            .background(color, CircleShape)
            .heightIn(min = 48.dp)
            .padding(horizontal = 16.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(7.dp, Alignment.CenterHorizontally)
    ) {
        if (icon != null) Icon(painterResource(icon), contentDescription = null, tint = textColor, modifier = Modifier.size(18.dp))
        Text(text, style = MaterialTheme.typography.button, color = textColor, textAlign = TextAlign.Center)
    }
}

/** A round button. The label is read aloud, not shown, unless [content] shows it. */
@Composable
fun RoundButton(
    label: String,
    onClick: () -> Unit,
    size: Dp,
    color: Color = Sys.Platter,
    enabled: Boolean = true,
    content: @Composable BoxScope.() -> Unit
) {
    val source = remember { MutableInteractionSource() }
    Box(
        modifier = Modifier
            .pressEffect(source)
            .clip(CircleShape)
            .clickable(source, indication = null, enabled = enabled, role = Role.Button, onClick = onClick)
            .semantics { contentDescription = label }
            .size(size)
            .background(color, CircleShape)
            .graphicsLayer { alpha = if (enabled) 1f else 0.35f },
        contentAlignment = Alignment.Center,
        content = content
    )
}

@Composable
fun RoundIconButton(
    @DrawableRes icon: Int,
    label: String,
    onClick: () -> Unit,
    size: Dp,
    color: Color = Sys.Platter,
    iconColor: Color = Color.White,
    enabled: Boolean = true
) = RoundButton(label, onClick, size, color, enabled) {
    Icon(painterResource(icon), contentDescription = null, tint = iconColor, modifier = Modifier.size(size * 0.5f))
}

/** A thick ring that fills clockwise from the top, with round ends and a dim track. */
@Composable
fun ProgressRing(progress: Float, color: Color, width: Dp, modifier: Modifier = Modifier) {
    Canvas(modifier) {
        val stroke = width.toPx()
        val box = Size(size.width - stroke, size.height - stroke)
        val corner = Offset(stroke / 2, stroke / 2)
        drawArc(color.copy(alpha = 0.22f), 0f, 360f, false, corner, box, style = Stroke(stroke))
        val sweep = 360f * progress.coerceIn(0f, 1f)
        if (sweep > 0f) drawArc(color, -90f, sweep, false, corner, box, style = Stroke(stroke, cap = StrokeCap.Round))
    }
}

/** Circles that spread out from behind [content], whose share of the width is [start]. */
@Composable
fun Ripple(color: Color, start: Float, modifier: Modifier = Modifier, content: @Composable BoxScope.() -> Unit) {
    val time by rememberInfiniteTransition(label = "ripple").animateFloat(
        0f, 1f, infiniteRepeatable(tween(2600, easing = LinearEasing)), label = "ripple"
    )
    Box(modifier, contentAlignment = Alignment.Center) {
        Canvas(Modifier.fillMaxSize()) {
            for (i in 0 until 3) {
                val t = (time + i / 3f) % 1f
                drawCircle(color.copy(alpha = (1f - t) * 0.5f), radius = size.minDimension / 2 * (start + (1f - start) * t))
            }
        }
        content()
    }
}

/** The spinner of fading spokes. */
@Composable
fun Spinner(size: Dp = 30.dp) {
    val time by rememberInfiniteTransition(label = "spinner").animateFloat(
        0f, 8f, infiniteRepeatable(tween(900, easing = LinearEasing)), label = "spinner"
    )
    Canvas(Modifier.size(size)) {
        val r = this.size.minDimension / 2
        for (i in 0 until 8) {
            val age = (time.toInt() - i + 8) % 8
            val angle = Math.toRadians(i * 45.0 - 90)
            val way = Offset(kotlin.math.cos(angle).toFloat(), kotlin.math.sin(angle).toFloat())
            drawLine(
                Color.White.copy(alpha = 0.9f - age * 0.1f), center + way * (r * 0.5f), center + way * (r * 0.92f),
                strokeWidth = r * 0.17f, cap = StrokeCap.Round
            )
        }
    }
}
